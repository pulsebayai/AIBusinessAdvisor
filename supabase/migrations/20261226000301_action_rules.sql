-- 06a M1 action rules: card method and its certification, stored actions, weekly plan, read and tap functions.
-- Applies after 05a's M1-M2. Reads figures only through metrics.metric_answer (04a) and ratings only through
-- metrics.vital_answer (05a), so every hiding rule there also hides a card.
create type metrics.action_rule as enum ('supplier_bills','overdue_collections','unsold_stock','margin_fall','sales_fall');
create type metrics.action_state as enum ('open','held','done','dismissed','closed');
create type metrics.dismiss_reason as enum ('already_handled','figure_looks_wrong','not_relevant');

create table metrics.action_method (
  version int primary key check (version > 0),
  definition jsonb not null,                       -- limits, weights, holidays and the reviewed plain-language text
  definition_sha text not null check (definition_sha ~ '^[0-9a-f]{64}$'),
  is_current boolean not null default true,
  -- A missing number would make its test never fire or never stop. Refuse such a method.
  check (definition @? '$.limits ? (@.min_amount_pct >= 0 && @.sales_fall_pct > 0 && @.max_per_week > 0 && @.day_gap > 0
    && @.wait_days > 0 && @.not_relevant_days > 0 && @.reopen_days > 0)'),
  check (definition @? '$.weights ? (@.high > 0 && @.medium > 0)'),
  check (coalesce(jsonb_typeof(definition -> 'holidays') = 'array', false)));   -- a missing list would read as "never a working day"
create unique index action_method_one_current on metrics.action_method (is_current) where is_current;

create table metrics.action_certification (
  version int not null references metrics.action_method, level metrics.cert_level not null,
  approved_by_ref text not null check (approved_by_ref ~ '^[A-Z]{2,10}-[0-9]{1,4}$'),
  approved_on date not null, revoked_on date check (revoked_on >= approved_on),
  primary key (version, level));

-- One problem of one business. It keeps its row while it lasts, however often it leaves and returns to Today.
create table metrics.action (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.mapping_state(link_id) on delete cascade,   -- consent withdrawn => rows go
  rule metrics.action_rule not null, state metrics.action_state not null,
  method_version int not null references metrics.action_method,   -- the version that last fired it
  first_on date not null,                          -- IST day the rule first fired: the age shown on the card
  week_start date,                                 -- Monday of the last week it held one of the places on Today
  due_on date, cycle int not null default 0,       -- how many times it was put on Today
  acted_at timestamptz, acted_amount numeric, dismiss_reason metrics.dismiss_reason,
  quiet_until date,                                -- done or dismissed: may return from this day; null = not before a check
  closed_on date, close_reason text check (close_reason in ('cleared','confirmed')),
  check ((state = 'open') <= (due_on is not null and week_start is not null)),
  -- A closed action keeps the owner's answer, so that it still counts if the problem comes back.
  check (case when state in ('done','dismissed') then acted_at is not null when state in ('open','held') then acted_at is null else true end),
  check (case state when 'dismissed' then dismiss_reason is not null when 'closed' then true else dismiss_reason is null end),
  check ((state = 'closed') = (closed_on is not null)), check ((closed_on is null) = (close_reason is null)));
create unique index action_one_live on metrics.action (link_id, rule) where state <> 'closed';
create index action_business_idx on metrics.action (business_id, state);

-- What happened, in order. Never updated. The product metrics are counted from here.
create table metrics.action_event (
  id bigint generated always as identity primary key,
  action_id uuid not null references metrics.action(id) on delete cascade,
  kind text not null check (kind in ('found','shown','held','done','dismissed','undone','cleared','confirmed','checked_right','checked_wrong')),
  at timestamptz not null default clock_timestamp(), on_day date not null,
  cycle int not null, due_on date, amount numeric, reason metrics.dismiss_reason, check_ref text,
  actor uuid references auth.users(id) on delete set null);
create index action_event_action_idx on metrics.action_event (action_id, id);

-- The card's figures on each as-of date, with every input. Only the current date's row is ever rewritten.
create table metrics.action_record (
  action_id uuid not null references metrics.action(id) on delete cascade, as_of_date date not null,
  method_version int not null references metrics.action_method, rating metrics.health_rating not null,
  amount numeric not null, amount_soon numeric, figures jsonb not null,
  run_id bigint not null,                          -- 04a's run; no FK, because runs are pruned after 30 days
  primary key (action_id, as_of_date));

-- Who or what makes up the amount, for the current run only. Ids, never names.
create table metrics.action_driver (
  action_id uuid not null references metrics.action(id) on delete cascade, run_id bigint not null,
  subject_kind text not null check (subject_kind in ('party','item')), subject_id uuid not null,
  amount numeric not null, details jsonb not null, primary key (action_id, subject_kind, subject_id));

create table metrics.action_plan_state (
  link_id uuid primary key references app.mapping_state(link_id) on delete cascade,
  run_id bigint not null, planned_on date not null, method_version int not null, week_planned date,
  some_hidden boolean not null, seen text not null,   -- which rules were firing, quiet or hidden
  planned_at timestamptz not null);

do $$ declare t text; begin
  foreach t in array array['action_method','action_certification','action','action_event','action_record','action_driver','action_plan_state'] loop
    execute format('alter table metrics.%I enable row level security', t);
    execute format('revoke all on metrics.%I from public, anon, authenticated, service_role', t);
    execute format('create policy metrics_job_all on metrics.%I for all to metrics_job using (true) with check (true)', t);
  end loop; end $$;
grant select on metrics.action_method, metrics.action_certification to metrics_job;
grant select, insert, update, delete on metrics.action, metrics.action_event, metrics.action_record, metrics.action_driver,
  metrics.action_plan_state to metrics_job;

-- The rules. Pure: ratings and figures in, one row per rule out. A figure that is missing is hidden: state 'unknown'.
-- p_vit = { "<vital>": {"status": text, "rating": text|null}, ... }; p_fig = { "<code>": {"value": n, "cmp": n|null}, ... }.
create function metrics.judge_actions(p_def jsonb, p_vit jsonb, p_fig jsonb)
returns table (rule metrics.action_rule, vital metrics.health_vital, state text, rating metrics.health_rating,
               amount numeric, amount_soon numeric, kind text, confidence text, rank_value numeric)
language sql immutable security invoker set search_path = '' as $$
  with l as (select (p_def #>> '{limits,min_amount_pct}')::numeric as min_pct, (p_def #>> '{limits,sales_fall_pct}')::numeric as fall_pct,
      (p_def #>> '{weights,high}')::numeric as high, (p_def #>> '{weights,medium}')::numeric as medium),
  f as (select (p_fig #>> '{payables_overdue,value}')::numeric as sup, (p_fig #>> '{payables_due_7d,value}')::numeric as soon,
      (p_fig #>> '{overdue_receivables,value}')::numeric as cust, (p_fig #>> '{stock_unsold_90d,value}')::numeric as unsold,
      (p_fig #>> '{gross_margin_pct_90d,value}')::numeric as gm, (p_fig #>> '{gross_margin_pct_90d,cmp}')::numeric as gm_cmp,
      (p_fig #>> '{net_sales_90d,value}')::numeric as sales, (p_fig #>> '{net_sales_90d,cmp}')::numeric as sales_cmp),
  c(rule, vital, a, s, kind, conf, known) as (
    select x.* from f cross join lateral (values
      ('supplier_bills'::metrics.action_rule, 'cash'::metrics.health_vital, f.sup, f.soon, 'to_pay', 'high', f.sup is not null and f.soon is not null),
      ('overdue_collections', 'collections', f.cust, null::numeric, 'to_collect', 'high', f.cust is not null),
      ('unsold_stock', 'stock', f.unsold, null, 'in_stock', 'high', f.unsold is not null),
      -- A margin at zero or below is Act now with or without a comparison: the loss is counted from zero, or from a higher comparison.
      ('margin_fall', 'margin', round((case when f.gm <= 0 then greatest(f.gm_cmp, 0) else coalesce(f.gm_cmp, f.gm) end - f.gm) / 100 * f.sales / 3, 2), null, 'profit_month', 'medium', f.gm is not null and f.sales is not null),
      -- No vital: a fall in sales is always at the level of Watch. No comparison, or no margin to lose: nothing to show.
      ('sales_fall', null, case when f.gm > 0 and f.sales < f.sales_cmp * (1 - (select l.fall_pct from l) / 100)
                                then round((f.sales_cmp - f.sales) / 3 * f.gm / 100, 2) else 0 end, null, 'profit_month', 'medium',
       f.sales is not null and (f.sales_cmp is null or f.gm is not null))) x),
  j as (select c.*, p_vit -> c.vital::text ->> 'status' as st, (p_vit -> c.vital::text ->> 'rating')::metrics.health_rating as r from c),
  q as (select j.*, case
      when j.vital is not null and j.st is not distinct from 'not_applicable' then 'quiet'
      when j.vital is not null and j.st is distinct from 'rated' or not j.known then 'unknown'
      when j.vital is not null and j.r = 'healthy' then 'quiet'
      when coalesce(j.a, 0) + coalesce(j.s, 0) <= 0 then 'quiet'
      -- The smallest amount applies to one-off sums. A monthly profit has its own limit, and a hidden sales figure sets none.
      when j.kind <> 'profit_month' and j.a + coalesce(j.s, 0) < f.sales * l.min_pct / 100 then 'quiet'
      else 'fires' end as state, case j.conf when 'high' then l.high else l.medium end as w
      from j cross join f cross join l)
  select q.rule, q.vital, q.state, case when q.state = 'fires' then coalesce(q.r, 'watch') end,
         case when q.state = 'fires' then q.a end, case when q.state = 'fires' then q.s end, q.kind, q.conf,
         case when q.state = 'fires' then (q.a + coalesce(q.s, 0)) * q.w end from q $$;

-- jit = off, as 05a's vital_answer. One row per rule for the current figures. Internal.
create function metrics.action_answer(p_business_id uuid)
returns table (rule metrics.action_rule, vital metrics.health_vital, state text, hidden_reason text, rating metrics.health_rating,
               amount numeric, amount_soon numeric, kind text, confidence text, rank_value numeric, figures jsonb, method_version int,
               as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  with d as (select m.version, m.definition, b.is_sample,
      (select max(c.level) from metrics.action_certification c where c.version = m.version and c.revoked_on is null) as cert
      from metrics.action_method m cross join app.business b where m.is_current and b.id = p_business_id),
  need(rule, code) as (values ('supplier_bills'::metrics.action_rule, 'payables_overdue'), ('supplier_bills', 'payables_due_7d'),
    ('supplier_bills', 'payables_unmatched'), ('supplier_bills', 'cash_bank_balance'), ('overdue_collections', 'overdue_receivables'),
    ('overdue_collections', 'receivables_ageing'), ('overdue_collections', 'debtor_days'), ('unsold_stock', 'stock_unsold_90d'),
    ('unsold_stock', 'stock_value'), ('unsold_stock', 'stock_days'), ('margin_fall', 'gross_margin_pct_90d'), ('margin_fall', 'net_sales_90d'),
    ('sales_fall', 'net_sales_90d'), ('sales_fall', 'gross_margin_pct_90d')),
  a as materialized (select m.* from metrics.metric_answer(p_business_id) m where m.code in (select n.code from need n)),
  v as materialized (select x.vital, x.status, x.reason, x.rating, x.method_version from metrics.vital_answer(p_business_id) x),
  vj as (select coalesce(jsonb_object_agg(v.vital, jsonb_build_object('status', v.status, 'rating', v.rating)), '{}'::jsonb) as j from v),
  aj as (select coalesce(jsonb_object_agg(a.code, jsonb_build_object('value', a.value, 'cmp', a.comparison_value, 'basis', a.comparison_basis,
           'version', a.version)) filter (where a.status = 'ok'), '{}'::jsonb) as j, max(a.as_of_date) as as_of, min(a.source_as_of) as src from a),
  j as (select x.* from d cross join vj cross join aj cross join lateral metrics.judge_actions(d.definition, vj.j, aj.j) x),
  bad as (select distinct on (n.rule) n.rule, coalesce(a.reason, a.status, 'not_certified') as reason from need n left join a on a.code = n.code
           where a.status is distinct from 'ok' order by n.rule, array_position(array['not_certified','no_data','being_checked','pending','off','no_value'], coalesce(a.status, 'not_certified')), a.reason)
  select j.rule, j.vital, case when o.ok then j.state else 'unknown' end,
         case when not o.ok then 'not_certified' when j.state = 'unknown' then coalesce(bad.reason, v.reason, v.status, 'hidden') end,
         case when o.ok then j.rating end, case when o.ok then j.amount end, case when o.ok then j.amount_soon end, j.kind, j.confidence,
         case when o.ok then j.rank_value end,
         case when o.ok and j.state = 'fires' then (select jsonb_object_agg(n.code, aj.j -> n.code) from need n
              where n.rule = j.rule or (n.code = 'net_sales_90d' and j.kind <> 'profit_month')) || jsonb_build_object('rating_method', v.method_version) end,
         d.version, aj.as_of, aj.src
    from j cross join d cross join aj
    cross join lateral (select d.cert is not null and (d.cert <> 'provisional' or d.is_sample) as ok) o
    left join v on v.vital = j.vital left join bad on bad.rule = j.rule $$;

-- Who or what makes up a rule's amount at D. The rows of the two profit rules leave a remainder, shown as "other".
create function metrics.calc_drivers(p_link_id uuid, p_at date, p_rule metrics.action_rule, p_figures jsonb)
returns table (subject_kind text, subject_id uuid, amount numeric, details jsonb)
language plpgsql stable security definer set jit = off set search_path = '' set enable_nestloop = off as $$
#variable_conflict use_column
declare
  v_basis text := p_figures #>> array[case p_rule when 'sales_fall' then 'net_sales_90d' else 'gross_margin_pct_90d' end, 'basis'];
  v_sales numeric := (p_figures #>> '{net_sales_90d,value}')::numeric;
  v_gm numeric := (p_figures #>> '{gross_margin_pct_90d,value}')::numeric;
  v_prev date[] := case v_basis when 'last_year' then array[(p_at - interval '1 year')::date]
                     when 'prev_3m' then array[(p_at - interval '1 month')::date, (p_at - interval '2 months')::date, (p_at - interval '3 months')::date]
                     else '{}'::date[] end;
begin
  if p_rule in ('supplier_bills','overdue_collections') then
    return query
    with ob as (   -- open bills at D in the owed direction, as metrics.calc_bills
      select b.party_ledger_id as pid, b.due_date, case when g.account_class = 'customer' then -s.s else s.s end as owed
        from (select x.bill_id, sum(x.amount) as s from cdm.bill_allocation x
               where x.link_id = p_link_id and x.date <= p_at and x.bill_id is not null group by x.bill_id) s
        join cdm.bill b on b.id = s.bill_id and b.link_id = p_link_id
        join cdm.ledger g on g.id = b.party_ledger_id and g.link_id = p_link_id
         and g.account_class = case p_rule when 'supplier_bills' then 'supplier' else 'customer' end)
    select 'party'::text, ob.pid, round(coalesce(sum(ob.owed) filter (where ob.due_date < p_at), 0), 2),
           jsonb_build_object('bills', count(*) filter (where ob.due_date < p_at), 'oldest_due', min(ob.due_date) filter (where ob.due_date < p_at))
             || case when p_rule = 'supplier_bills' then jsonb_build_object('due_soon', round(coalesce(sum(ob.owed) filter (where ob.due_date >= p_at), 0), 2)) else '{}'::jsonb end
      from ob where ob.owed > 0 and ob.due_date < p_at + case when p_rule = 'supplier_bills' then 7 else 0 end
     group by ob.pid;
  elsif p_rule = 'unsold_stock' then
    return query
    select 'item'::text, s.subject_id::uuid, s.value, s.inputs || jsonb_build_object('last_sold',
           (select max(m.date) from cdm.stock_movement m where m.link_id = p_link_id and m.item_id = s.subject_id::uuid
               and m.movement_kind in ('sales','delivery_note') and m.date <= p_at))
      from metrics.metric_snapshot s join metrics.metric_definition d on d.code = s.code and d.version = s.version and d.is_current
     where s.business_id = (select l.business_id from app.source_link l where l.id = p_link_id)
       and s.code = 'stock_unsold_90d' and s.subject_kind = 'item' and s.as_of_date = p_at and s.value is not null;
  elsif p_rule = 'sales_fall' then
    return query
    with w as (select p_at as d, true as now union all select x, false from unnest(v_prev) x),
    s as (select w.now, v.party_ledger_id as pid, sum(x.amount) as ns
            from w join cdm.voucher_line x on x.date > w.d - 90 and x.date <= w.d
            join cdm.voucher v on v.id = x.voucher_id and v.link_id = p_link_id
            join cdm.ledger g on g.id = v.party_ledger_id and g.link_id = p_link_id and g.account_class = 'customer'
           where x.link_id = p_link_id and x.line_class in ('sales','sales_return') group by w.now, v.party_ledger_id),
    p as (select s.pid, coalesce(sum(s.ns) filter (where not s.now), 0) / greatest(cardinality(v_prev), 1) as was,
                 coalesce(sum(s.ns) filter (where s.now), 0) as is_now from s group by s.pid)
    select 'party'::text, p.pid, round((p.was - p.is_now) / 3 * v_gm / 100, 2),
           jsonb_build_object('sales_before', round(p.was, 2), 'sales_now', round(p.is_now, 2)) from p where p.was <> p.is_now;
  else
    -- Each item's part of the margin: (its sales - its cost) / all sales, now and in each window compared with.
    -- Cost = opening stock + purchases - closing stock, valued by cdm.item_valuation, as metrics.calc_stock.
    return query
    with w as (select p_at as d, true as now union all select x, false from unnest(v_prev) x),
    t as (select w.d, sum(x.amount) as ns from w join cdm.voucher_line x on x.date > w.d - 90 and x.date <= w.d
           where x.link_id = p_link_id and x.line_class in ('sales','sales_return') group by w.d),
    m as (select w.d, x.item_id, coalesce(-sum(x.value) filter (where x.movement_kind in ('sales','sales_return')), 0) as sold,
                 coalesce(sum(x.value) filter (where x.movement_kind in ('purchase','purchase_return')), 0) as bought
            from w join cdm.stock_movement x on x.date > w.d - 90 and x.date <= w.d
           where x.link_id = p_link_id and x.item_id is not null group by w.d, x.item_id),
    g as (select w.d, w.now, o.item_id, (coalesce(m.sold, 0) - (coalesce(o.value, 0) + coalesce(m.bought, 0) - coalesce(c.value, 0))) / nullif(t.ns, 0) as part,
                 coalesce(m.sold, 0) as sold
            from w join t on t.d = w.d cross join lateral cdm.item_valuation(p_link_id, w.d - 90) o
            join lateral cdm.item_valuation(p_link_id, w.d) c on c.item_id = o.item_id
            left join m on m.d = w.d and m.item_id = o.item_id),
    p as (select g.item_id, coalesce(sum(g.part) filter (where not g.now), 0) / greatest(cardinality(v_prev), 1) as was,
                 coalesce(sum(g.part) filter (where g.now), 0) as is_now, coalesce(sum(g.sold) filter (where g.now), 0) as sold from g group by g.item_id)
    select 'item'::text, p.item_id, round((p.was - p.is_now) * v_sales / 3, 2),
           jsonb_build_object('points', round((p.was - p.is_now) * 100, 4), 'sales_now', round(p.sold, 2)) from p where round((p.was - p.is_now) * v_sales / 3, 2) <> 0;
  end if;
end $$;

create function metrics.is_working_day(p_def jsonb, p_day date) returns boolean language sql immutable security invoker set search_path = '' as $$
  select extract(isodow from p_day) <> 7 and not (p_def -> 'holidays') ? to_char(p_day, 'MM-DD') $$;

create function metrics.states_seen(p_states text[]) returns text language sql immutable security invoker set search_path = '' as $$
  select string_agg(x, ',' order by x) from unnest(p_states) x $$;

-- One business on one IST day: close what Tally shows as gone, choose this week's actions, set due days, store the figures.
create function metrics.plan_actions(p_link_id uuid, p_run_id bigint, p_today date) returns void
language plpgsql security definer set jit = off set search_path = '' as $$
declare
  v_business uuid; v_def jsonb; v_ver int; v_week date := date_trunc('week', p_today)::date; v_done_week date;
  v_max int; v_gap int; v_fresh boolean; v_used int; v_new int := 0; v_cand jsonb; v_as_of date; v_due date; v_known boolean;
  c record; a metrics.action; v_seen text;
begin
  select l.business_id into v_business from app.source_link l where l.id = p_link_id;
  perform pg_advisory_xact_lock(hashtextextended('aiba.action.' || v_business, 0));   -- the owner's taps wait for the same lock
  select m.definition, m.version into v_def, v_ver from metrics.action_method m where m.is_current;
  v_max := (v_def #>> '{limits,max_per_week}')::int; v_gap := (v_def #>> '{limits,day_gap}')::int;
  select s.week_planned into v_done_week from metrics.action_plan_state s where s.link_id = p_link_id;
  -- One reading for the whole pass.
  select jsonb_agg(to_jsonb(x) order by (x.rating = 'act_now') desc nulls last, x.rank_value desc nulls last, x.rule), max(x.as_of_date), bool_or(x.state <> 'unknown'), metrics.states_seen(array_agg(x.rule || ':' || x.state))
    into v_cand, v_as_of, v_known, v_seen from metrics.action_answer(v_business) x;

  -- 1. A rule that no longer fires closes its action. A hidden figure proves nothing, so 'unknown' changes nothing.
  for a in select z.* from metrics.action z where z.link_id = p_link_id and z.state <> 'closed'
              and exists (select from jsonb_array_elements(v_cand) e where e ->> 'rule' = z.rule::text and e ->> 'state' = 'quiet') loop
    update metrics.action z set state = 'closed', closed_on = p_today, close_reason = case a.state when 'done' then 'confirmed' else 'cleared' end where z.id = a.id;
    insert into metrics.action_event (action_id, kind, on_day, cycle, due_on) values (a.id, case a.state when 'done' then 'confirmed' else 'cleared' end, p_today, a.cycle, a.due_on);
  end loop;

  -- 2. Every firing rule has a live row. One that closed lately, or that the owner answered and is still quiet, is the
  --    same problem coming back. While it is quiet it goes back to the owner's answer, not to Today.
  for c in select * from jsonb_to_recordset(v_cand) as x(rule metrics.action_rule, state text, amount numeric, amount_soon numeric) where x.state = 'fires' loop
    continue when exists (select from metrics.action z where z.link_id = p_link_id and z.rule = c.rule and z.state <> 'closed');
    select z.* into a from metrics.action z where z.link_id = p_link_id and z.rule = c.rule
       and (z.closed_on >= p_today - (v_def #>> '{limits,reopen_days}')::int or z.quiet_until > p_today or (z.dismiss_reason = 'figure_looks_wrong' and z.quiet_until is null))
     order by z.closed_on desc, z.first_on desc limit 1;
    if found then
      if a.acted_at is not null and (a.quiet_until is null or a.quiet_until > p_today) then
        update metrics.action z set state = case when a.dismiss_reason is null then 'done' else 'dismissed' end::metrics.action_state, due_on = null,
          closed_on = null, close_reason = null, method_version = v_ver where z.id = a.id;
      else
        update metrics.action z set state = 'held', due_on = null, acted_at = null, dismiss_reason = null, quiet_until = null,
          closed_on = null, close_reason = null, method_version = v_ver where z.id = a.id;
      end if;
    else
      insert into metrics.action (business_id, link_id, rule, state, method_version, first_on)
        values (v_business, p_link_id, c.rule, 'held', v_ver, p_today) returning * into a;
    end if;
    insert into metrics.action_event (action_id, kind, on_day, cycle, amount) values (a.id, 'found', p_today, a.cycle, c.amount + coalesce(c.amount_soon, 0));
  end loop;

  -- 3. The week's places. The first working day with readable figures chooses again; an open action whose figure is
  --    hidden keeps its place. Later in the week only places never used are filled, so finishing early brings nothing new.
  if v_known and metrics.is_working_day(v_def, p_today) then
    v_fresh := v_done_week is distinct from v_week;
    select count(*) into v_new from metrics.action_event e join metrics.action z on z.id = e.action_id
      where z.link_id = p_link_id and e.kind = 'shown' and e.on_day = p_today;   -- an earlier pass today
    if v_fresh then
      select count(*) into v_used from metrics.action z where z.link_id = p_link_id and z.state = 'open'
        and exists (select from jsonb_array_elements(v_cand) e where e ->> 'rule' = z.rule::text and e ->> 'state' = 'unknown');
      update metrics.action z set week_start = v_week where z.link_id = p_link_id and z.state = 'open'
        and exists (select from jsonb_array_elements(v_cand) e where e ->> 'rule' = z.rule::text and e ->> 'state' = 'unknown');
    else
      select count(*) into v_used from metrics.action z where z.link_id = p_link_id and z.week_start = v_week;
    end if;
    for c in select (e ->> 'rule')::metrics.action_rule as rule, (e ->> 'amount')::numeric as amount, (e ->> 'amount_soon')::numeric as amount_soon
               from jsonb_array_elements(v_cand) with ordinality x(e, n) where e ->> 'state' = 'fires' order by n loop
      select z.* into a from metrics.action z where z.link_id = p_link_id and z.rule = c.rule and z.state <> 'closed';
      continue when a.state in ('done','dismissed') and (a.quiet_until is null or a.quiet_until > p_today);
      continue when a.state = 'open' and not v_fresh;
      if v_used >= v_max and a.week_start is distinct from v_week then
        if a.state = 'open' then
          update metrics.action z set state = 'held', due_on = null where z.id = a.id;
          insert into metrics.action_event (action_id, kind, on_day, cycle, due_on) values (a.id, 'held', p_today, a.cycle, a.due_on);
        end if;
        continue;
      end if;
      if a.state = 'open' then   -- it continues: same due day, so an overdue one stays overdue
        update metrics.action z set week_start = v_week, method_version = v_ver where z.id = a.id;
        v_used := v_used + 1;
        continue;
      end if;
      -- Due today, then every second day, on a working day of this week with nothing else newly due. None left: next week.
      select g.d into v_due from (select t.d::date as d from generate_series(p_today::timestamp, (v_week + 5)::timestamp, interval '1 day') t(d)) g
       where metrics.is_working_day(v_def, g.d) and not exists (select from metrics.action z where z.link_id = p_link_id and z.due_on = g.d and z.state = 'open')
         and not exists (select from metrics.action_event e join metrics.action z on z.id = e.action_id
                          where z.link_id = p_link_id and e.kind = 'shown' and e.on_day >= v_week and e.due_on = g.d)
       order by (g.d < p_today + v_new * v_gap), case when g.d < p_today + v_new * v_gap then p_today - g.d else g.d - p_today end limit 1;
      continue when v_due is null;
      if a.week_start is distinct from v_week then v_used := v_used + 1; end if;
      v_new := v_new + 1;
      update metrics.action z set state = 'open', week_start = v_week, due_on = v_due, cycle = z.cycle + 1, method_version = v_ver,
        acted_at = null, dismiss_reason = null, quiet_until = null where z.id = a.id;   -- acted_amount stays: "was X when you marked it done"
      insert into metrics.action_event (action_id, kind, on_day, cycle, due_on, amount)
        values (a.id, 'shown', p_today, a.cycle + 1, v_due, c.amount + coalesce(c.amount_soon, 0));
    end loop;
    v_done_week := v_week;
  end if;
  insert into metrics.action_event (action_id, kind, on_day, cycle)   -- found, but no place for it
    select z.id, 'held', p_today, z.cycle from metrics.action z where z.link_id = p_link_id and z.state = 'held'
       and (select e.kind from metrics.action_event e where e.action_id = z.id order by e.id desc limit 1) = 'found';

  -- 4. The figures behind each live card, for tracing and for "Why?".
  insert into metrics.action_record as r (action_id, as_of_date, method_version, rating, amount, amount_soon, figures, run_id)
    select z.id, v_as_of, v_ver, x.rating, x.amount, x.amount_soon, x.figures, p_run_id
      from jsonb_to_recordset(v_cand) as x(rule metrics.action_rule, state text, rating metrics.health_rating, amount numeric, amount_soon numeric, figures jsonb)
      join metrics.action z on z.link_id = p_link_id and z.rule = x.rule and z.state <> 'closed' where x.state = 'fires'
    on conflict (action_id, as_of_date) do update set method_version = excluded.method_version, rating = excluded.rating, amount = excluded.amount,
      amount_soon = excluded.amount_soon, figures = excluded.figures, run_id = excluded.run_id
      where (r.method_version, r.rating, r.amount, r.amount_soon, r.figures, r.run_id)
        is distinct from (excluded.method_version, excluded.rating, excluded.amount, excluded.amount_soon, excluded.figures, excluded.run_id);
  delete from metrics.action_driver d using metrics.action z where z.id = d.action_id and z.link_id = p_link_id and d.run_id <> p_run_id;
  insert into metrics.action_driver (action_id, run_id, subject_kind, subject_id, amount, details)
    select z.id, p_run_id, k.subject_kind, k.subject_id, k.amount, k.details
      from metrics.action z join metrics.action_record r on r.action_id = z.id and r.as_of_date = v_as_of and r.run_id = p_run_id
      cross join lateral metrics.calc_drivers(p_link_id, v_as_of, z.rule, r.figures) k
     where z.link_id = p_link_id and z.state <> 'closed' and not exists (select from metrics.action_driver o where o.action_id = z.id)
    on conflict do nothing;

  insert into metrics.action_plan_state as s (link_id, run_id, planned_on, method_version, week_planned, some_hidden, seen, planned_at)
    values (p_link_id, p_run_id, p_today, v_ver, v_done_week,
      coalesce((select bool_or(e ->> 'state' = 'unknown') from jsonb_array_elements(v_cand) e), true), coalesce(v_seen, ''), clock_timestamp())
    on conflict (link_id) do update set run_id = excluded.run_id, planned_on = excluded.planned_on, method_version = excluded.method_version,
      week_planned = excluded.week_planned, some_hidden = excluded.some_hidden, seen = excluded.seen, planned_at = excluded.planned_at
      where (s.run_id, s.planned_on, s.method_version, s.week_planned, s.some_hidden, s.seen)
        is distinct from (excluded.run_id, excluded.planned_on, excluded.method_version, excluded.week_planned, excluded.some_hidden, excluded.seen);
end $$;

-- Every minute: each business with a new calculation, a new day or a new method. While something is hidden it is looked at
-- again every 10 minutes, and planned only if that changed. Short, because the owner's taps wait until the whole run ends.
create function metrics.run_actions() returns int language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
declare v record; v_n int := 0; v_today date := (clock_timestamp() at time zone 'Asia/Kolkata')::date; v_start timestamptz := clock_timestamp();
begin
  if not pg_try_advisory_xact_lock(hashtextextended('aiba.metrics.run_actions', 0)) then return 0; end if;
  for v in select l.id as link_id, c.run_id from app.source_link l cross join lateral metrics.current_run(l.business_id) c
             cross join metrics.action_method m left join metrics.action_plan_state s on s.link_id = l.id
            where l.unlinked_at is null and l.source_system = 'tally' and c.is_current and m.is_current and coalesce(app.consent_open(l.business_id), false)
              and (s.link_id is null or (s.run_id, s.planned_on, s.method_version) is distinct from (c.run_id, v_today, m.version)
                   or (s.some_hidden and extract(minute from clock_timestamp())::int % 10 = 0
                       and s.seen is distinct from (select metrics.states_seen(array_agg(x.rule || ':' || x.state)) from metrics.action_answer(l.business_id) x)))
            order by random() loop   -- so a business that fails slowly every minute cannot keep the others waiting
    exit when clock_timestamp() - v_start > interval '5 seconds';
    begin
      perform metrics.plan_actions(v.link_id, v.run_id, v_today);
      v_n := v_n + 1;
    exception when query_canceled or others then raise warning 'action plan failed: %', sqlstate;   -- SQLSTATE only; retried next minute
    end;
  end loop;
  delete from metrics.action a where a.closed_on < v_today - 400;
  delete from metrics.action_record r where r.as_of_date < v_today - 400;
  return v_n;
end $$;

-- App-facing: owner and accountant only, with open consent. The figures are live; a hidden one leaves the card with no amount and the reason.
create function metrics.actions(p_business_id uuid)
returns table (id uuid, rule text, vital text, state text, figure_status text, hidden_reason text, rating text, amount numeric, amount_soon numeric,
               kind text, confidence text, due_on date, overdue boolean, first_on date, cycle int, acted_at timestamptz, acted_amount numeric,
               dismiss_reason text, returns_on date, closed_on date, close_reason text, rank int, figures jsonb, method_version int,
               as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  with ok as (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]) and coalesce(app.consent_open(p_business_id), false) as yes),
  t as (select (now() at time zone 'Asia/Kolkata')::date as today),
  c as materialized (select x.* from metrics.action_answer(p_business_id) x where (select ok.yes from ok)),
  r as (select a.*, c.vital, c.state as cs, c.hidden_reason, c.rating, c.amount, c.amount_soon, c.kind, c.confidence, c.rank_value, c.figures, c.method_version as ver,
               c.as_of_date, c.source_as_of, a.state = 'open' and a.due_on < t.today as late, a.state <> 'closed' and c.state = 'fires' as good
          from metrics.action a join c on c.rule = a.rule cross join t
         where a.business_id = p_business_id and (a.state <> 'closed' or a.closed_on > t.today - 7)
           and exists (select from app.source_link l where l.id = a.link_id and l.unlinked_at is null))
  select r.id, r.rule::text, r.vital::text, r.state::text, case when r.state = 'closed' then 'none' when r.good then 'ok' when r.cs = 'unknown' then 'hidden' else 'updating' end,
         case when r.state <> 'closed' and r.cs = 'unknown' then r.hidden_reason end, case when r.good then r.rating::text end,
         case when r.good then r.amount end, case when r.good then r.amount_soon end, r.kind, r.confidence, r.due_on, r.late, r.first_on, r.cycle, r.acted_at,
         case when r.good or (r.state = 'closed' and r.cs <> 'unknown') then r.acted_amount end, r.dismiss_reason::text, r.quiet_until, r.closed_on, r.close_reason,
         (row_number() over (order by (r.state = 'open') desc, r.late desc, (r.good and r.rating = 'act_now') desc, r.rank_value desc nulls last, r.rule))::int,
         case when r.good then r.figures end, r.ver, case when r.good then r.as_of_date end, case when r.good then r.source_as_of end
    from r order by 22 $$;

-- May this caller read this card's figures now? One place for "Why?" and the entries.
create function metrics.readable_action(p_action_id uuid)
returns table (id uuid, business_id uuid, link_id uuid, rule metrics.action_rule, amount numeric, amount_soon numeric, as_of_date date)
language sql stable security definer set jit = off set search_path = '' as $$
  select a.id, a.business_id, a.link_id, a.rule, c.amount, c.amount_soon, c.as_of_date
    from metrics.action a cross join lateral metrics.action_answer(a.business_id) c
   where a.id = p_action_id and a.state <> 'closed' and c.rule = a.rule and c.state = 'fires'
     and app.is_member(a.business_id, array['owner','accountant']::app.member_role[]) and coalesce(app.consent_open(a.business_id), false)
     and exists (select from app.source_link l where l.id = a.link_id and l.unlinked_at is null) $$;

-- "Why?": the rows add up to the card's amount. The last row, without a subject, is everything else.
create function metrics.action_why(p_action_id uuid, p_limit int default 20)
returns table (subject_kind text, subject_id uuid, name text, amount numeric, details jsonb)
language sql stable security definer set jit = off set search_path = '' as $$
  with r as materialized (select x.* from metrics.readable_action(p_action_id) x),
  d as (select k.*, row_number() over (order by k.amount desc, (k.details ->> 'due_soon')::numeric desc nulls last, k.subject_id) as n
          from r join metrics.action_driver k on k.action_id = r.id
         where k.run_id = (select c.run_id from metrics.current_run(r.business_id) c where c.is_current)),
  top as (select d.* from d where d.n <= least(greatest(p_limit, 1), 100))
  select z.subject_kind, z.subject_id, z.name, z.amount, z.details from (
    select top.n, top.subject_kind, top.subject_id, coalesce(g.name, i.name) as name, top.amount, top.details
      from top left join cdm.ledger g on top.subject_kind = 'party' and g.id = top.subject_id
               left join cdm.item i on top.subject_kind = 'item' and i.id = top.subject_id
    union all
    select 1000, 'other', null, null, r.amount - coalesce((select sum(top.amount) from top), 0),
           jsonb_build_object('count', (select count(*) from d) - (select count(*) from top))
             || case when r.rule = 'supplier_bills' then jsonb_build_object('due_soon', r.amount_soon - coalesce((select sum((top.details ->> 'due_soon')::numeric) from top), 0)) else '{}'::jsonb end
      from r where exists (select from metrics.action_record o where o.action_id = r.id and o.as_of_date = r.as_of_date
                        and o.run_id = (select c.run_id from metrics.current_run(r.business_id) c where c.is_current)) and (r.amount <> coalesce((select sum(top.amount) from top), 0) or exists (select from d where d.n > least(greatest(p_limit, 1), 100)))) z
   order by z.n $$;

-- The Tally entries behind one row of "Why?": bills for the bill cards, stock movements for items, sales for customers.
create function metrics.action_entries(p_action_id uuid, p_subject_id uuid, p_limit int default 50, p_offset int default 0)
returns table (entry_date date, voucher_type text, voucher_number text, bill_name text, due_date date, quantity numeric, amount numeric, total int)
language sql stable security definer set jit = off set search_path = '' as $$
  with r as materialized (select x.* from metrics.readable_action(p_action_id) x),
  e as (
    select b.bill_date as entry_date, o.voucher_type, o.voucher_number, b.bill_name, b.due_date, null::numeric as quantity, abs(s.s) as amount, b.due_date as k, b.id
      from r join cdm.bill b on b.link_id = r.link_id and b.party_ledger_id = p_subject_id
      cross join lateral (select sum(x.amount) as s from cdm.bill_allocation x where x.bill_id = b.id and x.date <= r.as_of_date) s
      left join lateral (select v.voucher_type, v.voucher_number from cdm.bill_allocation x join cdm.voucher v on v.id = x.voucher_id
                          where x.bill_id = b.id and x.kind = 'new_ref' order by x.date, x.id limit 1) o on true
     where r.rule in ('supplier_bills','overdue_collections') and (case r.rule when 'supplier_bills' then s.s else -s.s end) > 0
       and b.due_date < r.as_of_date + case r.rule when 'supplier_bills' then 7 else 0 end
    union all
    select m.date, v.voucher_type, v.voucher_number, null, null, m.quantity, m.value, null, m.id
      from r join cdm.stock_movement m on m.link_id = r.link_id and m.item_id = p_subject_id join cdm.voucher v on v.id = m.voucher_id
     where r.rule in ('unsold_stock','margin_fall') and m.date <= r.as_of_date and (r.rule = 'unsold_stock' or m.date > r.as_of_date - 90)
    union all
    select v.date, v.voucher_type, v.voucher_number, null, null, null, sum(x.amount), null, v.id
      from r join cdm.voucher v on v.link_id = r.link_id and v.party_ledger_id = p_subject_id join cdm.voucher_line x on x.voucher_id = v.id
     where r.rule = 'sales_fall' and x.line_class in ('sales','sales_return') and v.date <= r.as_of_date and v.date > r.as_of_date - 180 group by v.id)
  select e.entry_date, e.voucher_type, e.voucher_number, e.bill_name, e.due_date, e.quantity, e.amount, (count(*) over ())::int
    from e where exists (select from metrics.action_driver k where k.action_id = p_action_id and k.subject_id = p_subject_id)
   order by e.k, e.entry_date desc, e.id limit least(greatest(p_limit, 1), 100) offset greatest(p_offset, 0) $$;

-- The owner's taps. p_tap: done | dismiss | undo. A repeated tap changes nothing. Returns the new state.
-- 55P03 = the plan is being made right now: the app tries again.
create function metrics.tap_action(p_action_id uuid, p_tap text, p_reason text default null) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '3s' as $$
declare a metrics.action; v_def jsonb; v_today date; v_amount numeric; v_reason metrics.dismiss_reason; v_to metrics.action_state;
begin
  select z.* into a from metrics.action z where z.id = p_action_id;
  if not found or not app.is_member(a.business_id, array['owner']::app.member_role[]) or not coalesce(app.consent_open(a.business_id), false) then
    raise exception using errcode = '42501', message = 'action: not allowed';   -- the same answer for "not yours" and "not there"
  end if;
  if p_tap is null or p_tap not in ('done','dismiss','undo') or (p_tap = 'dismiss') <> (p_reason is not null)
     or (p_reason is not null and p_reason not in ('already_handled','figure_looks_wrong','not_relevant')) then
    raise exception using errcode = '22023', message = 'action: unknown tap';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.action.' || a.business_id, 0));
  select z.* into a from metrics.action z where z.id = p_action_id for update;
  if not found then raise exception using errcode = '42501', message = 'action: not allowed'; end if;
  v_today := (clock_timestamp() at time zone 'Asia/Kolkata')::date; v_reason := p_reason::metrics.dismiss_reason;
  -- Undo goes back to where it was: a card held back from Today had no due day.
  v_to := case p_tap when 'done' then 'done' when 'dismiss' then 'dismissed' when 'undo' then case when a.due_on is null then 'held' else 'open' end end;
  if a.state = v_to and a.dismiss_reason is not distinct from v_reason then return a.state::text; end if;
  if p_tap = 'undo' then   -- only in the week it held a place; later it returns by itself
    if a.state not in ('done','dismissed') or (a.due_on is not null and a.week_start is distinct from date_trunc('week', v_today)::date) then
      raise exception using errcode = 'AIB61', message = 'action: too late to undo'; end if;
    update metrics.action z set state = v_to, acted_at = null, acted_amount = null, dismiss_reason = null, quiet_until = null where z.id = a.id;
  else
    if a.state not in ('open','held') then raise exception using errcode = 'AIB62', message = 'action: not open'; end if;
    select m.definition into v_def from metrics.action_method m where m.is_current;
    select c.amount + coalesce(c.amount_soon, 0) into v_amount from metrics.action_answer(a.business_id) c where c.rule = a.rule;
    update metrics.action z set state = v_to, acted_at = clock_timestamp(), acted_amount = v_amount, dismiss_reason = v_reason,
      quiet_until = case when v_reason = 'figure_looks_wrong' then null
                         when v_reason = 'not_relevant' then v_today + (v_def #>> '{limits,not_relevant_days}')::int
                         else v_today + (v_def #>> '{limits,wait_days}')::int end where z.id = a.id;
  end if;
  insert into metrics.action_event (action_id, kind, on_day, cycle, due_on, amount, reason, actor)
    values (a.id, case p_tap when 'dismiss' then 'dismissed' when 'undo' then 'undone' else 'done' end, v_today, a.cycle, a.due_on, v_amount, v_reason, (select auth.uid()));
  return v_to::text;
end $$;

-- Run by hand after a "Figure looks wrong" has been investigated. Right: the card may return. Wrong: it stays away until a later call says right.
create function metrics.record_figure_check(p_action_id uuid, p_right boolean, p_ref text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare a metrics.action; v_today date := (clock_timestamp() at time zone 'Asia/Kolkata')::date;
begin
  select z.* into a from metrics.action z where z.id = p_action_id for update;
  if not found or p_right is null or a.dismiss_reason is distinct from 'figure_looks_wrong' or p_ref is null or p_ref !~ '^[A-Z]{2,10}-[0-9]{1,4}$' then
    raise exception using errcode = '22023', message = 'action: nothing to check'; end if;
  update metrics.action z set quiet_until = case when p_right then v_today end where z.id = a.id;
  insert into metrics.action_event (action_id, kind, on_day, cycle, reason, check_ref)
    values (a.id, case when p_right then 'checked_right' else 'checked_wrong' end, v_today, a.cycle, a.dismiss_reason, p_ref);
end $$;

revoke execute on function metrics.judge_actions(jsonb, jsonb, jsonb), metrics.action_answer(uuid), metrics.calc_drivers(uuid, date, metrics.action_rule, jsonb),
  metrics.is_working_day(jsonb, date), metrics.states_seen(text[]), metrics.plan_actions(uuid, bigint, date), metrics.run_actions(), metrics.actions(uuid), metrics.readable_action(uuid),
  metrics.action_why(uuid, int), metrics.action_entries(uuid, uuid, int, int), metrics.tap_action(uuid, text, text), metrics.record_figure_check(uuid, boolean, text)
  from public, anon, authenticated, service_role;
grant execute on function metrics.actions(uuid), metrics.action_why(uuid, int), metrics.action_entries(uuid, uuid, int, int),
  metrics.tap_action(uuid, text, text) to authenticated;
grant execute on function metrics.action_answer(uuid), metrics.is_working_day(jsonb, date), metrics.states_seen(text[]) to metrics_job;
grant create on schema metrics to metrics_job;
alter function metrics.calc_drivers(uuid, date, metrics.action_rule, jsonb) owner to metrics_job;
alter function metrics.plan_actions(uuid, bigint, date) owner to metrics_job;
alter function metrics.run_actions() owner to metrics_job;
revoke create on schema metrics from metrics_job;
grant execute on function metrics.run_actions() to postgres;
select cron.schedule('aiba-action-plan', '* * * * *', $$select metrics.run_actions()$$);
