-- 06c M1 insight rules: the method and its certification, the pure rules, the internal answer and the app read.
-- Applies after 06a's M1-M2 and 05b's M3. Reads figures only through metrics.metric_answer (04a), ratings only through
-- metrics.vital_answer (05a) and card states only through metrics.action_answer (06a), so every hiding rule there also
-- hides an insight. Nothing is stored: an insight is worked out at each read. The method row comes from the seed (M2).
create table metrics.insight_method (
  version int primary key check (version > 0),
  definition jsonb not null,                       -- limits, health limit names and the reviewed plain-language text
  definition_sha text not null check (definition_sha ~ '^[0-9a-f]{64}$'),
  is_current boolean not null default true,
  -- A missing number would make its test never fire, and a day of the month after the 28th would skip February.
  check (definition @? '$.limits ? (@.share_pct > 0 && @.share_up_points > 0 && @.ahead_points > 0 && @.expenses_up_pct > 0
    && @.sales_up_pct > 0 && @.expenses_from_day >= 1 && @.expenses_from_day <= 28)'),
  check (definition @? '$.health_limits ? (@.buying_ahead.type() == "string" && @.margin_up.type() == "string"
    && @.collections_faster.type() == "string" && @.stock_faster.type() == "string")'));
create unique index insight_method_one_current on metrics.insight_method (is_current) where is_current;

create table metrics.insight_certification (
  version int not null references metrics.insight_method, level metrics.cert_level not null,
  approved_by_ref text not null check (approved_by_ref ~ '^[A-Z]{2,10}-[0-9]{1,4}$'),
  approved_on date not null, revoked_on date check (revoked_on >= approved_on),
  primary key (version, level));

do $$ declare t text; begin
  foreach t in array array['insight_method','insight_certification'] loop
    execute format('alter table metrics.%I enable row level security', t);
    execute format('revoke all on metrics.%I from public, anon, authenticated, service_role', t);
    execute format('create policy metrics_job_all on metrics.%I for all to metrics_job using (true) with check (true)', t);
  end loop; end $$;
grant select on metrics.insight_method, metrics.insight_certification to metrics_job;

-- The rules. Pure: one row per item, in the method's order. state: shows | quiet | unknown.
-- p_def    = the insight method's definition.
-- p_health = {"version": n, "usable": bool, "limits": {...}}: the current health method; usable = certified for this business.
-- p_vit    = {"<vital>": {"status", "reason", "rating"}}            (vital_answer)
-- p_fig    = {"<code>": {"status", "reason", "value", "cmp", "basis", "version", "as_of"}}   (metric_answer, every status)
-- p_cards  = {"<rule>": {"state", "reason"}}                         (action_answer)
-- Order of decision per item: (1) an input without a value, or whose check does not apply to the business: quiet;
-- (2) a rating or card that rules it out: quiet (a rating not applicable, or not enough data for a reason in q.vital;
-- a good-news rating that is not Healthy; a card that fires); (3) anything hidden, including a rating with not enough
-- data for any other reason (a failing or missing data check): unknown, with the first reason; (4) the test.
-- Every test is exact: no division, no rounding. Rounded numbers appear only under figures.shown, for the text.
create function metrics.judge_insights(p_def jsonb, p_health jsonb, p_vit jsonb, p_fig jsonb, p_cards jsonb)
returns table (rank int, code text, kind text, state text, hidden_reason text, figures jsonb)
language sql immutable security invoker set search_path = '' as $$
  with l as (select (p_def #>> '{limits,share_pct}')::numeric as share, (p_def #>> '{limits,share_up_points}')::numeric as share_up,
      (p_def #>> '{limits,ahead_points}')::numeric as ahead, (p_def #>> '{limits,expenses_up_pct}')::numeric as exp_up,
      (p_def #>> '{limits,expenses_from_day}')::int as exp_day, (p_def #>> '{limits,sales_up_pct}')::numeric as sales_up,
      coalesce((p_health ->> 'usable')::boolean, false) as h_ok),
  -- Items in the method's order. needs = metric codes; hl = key under health_limits.
  i(rank, code, kind, needs, vital, card, hl) as (values
    (1, 'supplier_share', 'watch', array['top_supplier_share_pct'], null, null, null),
    (2, 'customer_share', 'watch', array['top3_customer_share_pct'], null, null, null),
    (3, 'buying_ahead', 'watch', array['net_purchases_90d','net_sales_90d','stock_days'], null, null, 'buying_ahead'),
    (4, 'expenses_up', 'watch', array['expenses_mtd'], null, null, null),
    (5, 'unsold_stock', 'watch', array['stock_unsold_90d'], 'stock', 'unsold_stock', null),
    (6, 'sales_up', 'good', array['net_sales_90d'], null, null, null),
    (7, 'margin_up', 'good', array['gross_margin_pct_90d'], 'margin', null, 'margin_up'),
    (8, 'collections_faster', 'good', array['debtor_days'], 'collections', null, 'collections_faster'),
    (9, 'stock_faster', 'good', array['stock_days'], 'stock', null, 'stock_faster')),
  -- A gate that does not apply to the business (no credit sales, no stock items, no recent sales) hides nothing: there is nothing to judge.
  -- q.vital = the reasons of a vital `not_enough_data` that mean the same: such a gate, a figure without a value, or no comparison
  -- (vital_answer's reasons). Any other reason of `not_enough_data` is a failing or unknown data check (e.g. G4_cost_coverage_low,
  -- G3_negative_stock, G3_not_checked): the item is hidden with that reason, so the page says something is being checked.
  q(gate, vital) as (select array['G1_no_credit_sales','G3_no_stock_items','G4_no_stock_items','G4_no_recent_sales'],
      array['G1_no_credit_sales','G3_no_stock_items','G4_no_stock_items','G4_no_recent_sales','no_value','no_comparison']),
  n(code, st, reason) as (select x.key, case when x.value ->> 'status' = 'off' and x.value ->> 'reason' = any(q.gate)
      then 'does_not_apply' else coalesce(x.value ->> 'status', 'not_certified') end, x.value ->> 'reason'
      from q cross join jsonb_each(coalesce(p_fig, '{}')) x),
  x as (select
      (p_fig #>> '{top_supplier_share_pct,value}')::numeric as sup, (p_fig #>> '{top_supplier_share_pct,cmp}')::numeric as sup_c,
      (p_fig #>> '{top3_customer_share_pct,value}')::numeric as cus, (p_fig #>> '{top3_customer_share_pct,cmp}')::numeric as cus_c,
      (p_fig #>> '{net_purchases_90d,value}')::numeric as p, (p_fig #>> '{net_purchases_90d,cmp}')::numeric as p_c,
      (p_fig #>> '{net_sales_90d,value}')::numeric as s, (p_fig #>> '{net_sales_90d,cmp}')::numeric as s_c,
      (p_fig #>> '{stock_days,value}')::numeric as sd, (p_fig #>> '{stock_days,cmp}')::numeric as sd_c,
      (p_fig #>> '{expenses_mtd,value}')::numeric as e, (p_fig #>> '{expenses_mtd,cmp}')::numeric as e_c,
      extract(day from (p_fig #>> '{expenses_mtd,as_of}')::date)::int as e_day,
      (p_fig #>> '{stock_unsold_90d,value}')::numeric as u,
      (p_fig #>> '{gross_margin_pct_90d,value}')::numeric as gm, (p_fig #>> '{gross_margin_pct_90d,cmp}')::numeric as gm_c,
      (p_fig #>> '{debtor_days,value}')::numeric as dd, (p_fig #>> '{debtor_days,cmp}')::numeric as dd_c,
      p_fig #>> '{net_purchases_90d,basis}' is not distinct from p_fig #>> '{net_sales_90d,basis}' as same_basis),
  j as (select i.*, p_vit -> i.vital ->> 'status' as vst, p_vit -> i.vital ->> 'reason' as vreason, p_vit -> i.vital ->> 'rating' as vrating,
      p_cards -> i.card ->> 'state' as cst, p_cards -> i.card ->> 'reason' as creason,
      -- The vital rules the item out: not applicable, or not enough data for a reason that means nothing to judge.
      coalesce(p_vit -> i.vital ->> 'status' = 'not_applicable' or (p_vit -> i.vital ->> 'status' = 'not_enough_data'
        and p_vit -> i.vital ->> 'reason' = any(q.vital)), false) as v_quiet,
      (p_health -> 'limits' ->> (p_def #>> array['health_limits', i.hl]))::numeric as hlim,
      exists (select from unnest(i.needs) c join n on n.code = c where n.st in ('no_value','does_not_apply')) as no_value,
      -- The first reason it is hidden: certification first, then the figures' own reasons, then the rating's, then the card's.
      (select z.r from (
          select case coalesce(n.st, 'not_certified') when 'not_certified' then 2 when 'no_data' then 5 when 'being_checked' then 6 when 'pending' then 7 else 8 end as k,
                 case when coalesce(n.st, 'not_certified') = 'not_certified' then 'figure_not_certified' else coalesce(n.reason, n.st) end as r
            from unnest(i.needs) c left join n on n.code = c where coalesce(n.st, 'not_certified') not in ('ok','no_value','does_not_apply')
          union all select 3, 'rating_not_certified' where (i.hl is not null and not l.h_ok)
             or (i.vital is not null and coalesce(p_vit -> i.vital ->> 'status', 'not_certified') = 'not_certified')
          union all select 3, 'rating_limit_missing' where i.hl is not null and l.h_ok
             and not coalesce((p_health -> 'limits' ->> (p_def #>> array['health_limits', i.hl]))::numeric > 0, false)
          -- The rating's reason: being checked, no data, pending, or not enough data because a data check fails or is not done.
          union all select 9, coalesce(p_vit -> i.vital ->> 'reason', p_vit -> i.vital ->> 'status') where i.vital is not null
             and p_vit -> i.vital ->> 'status' not in ('rated','not_applicable','not_certified')
             and not (p_vit -> i.vital ->> 'status' = 'not_enough_data' and coalesce(p_vit -> i.vital ->> 'reason' = any(q.vital), false))
          union all select case when p_cards -> i.card ->> 'state' is null or p_cards -> i.card ->> 'reason' = 'not_certified' then 4 else 10 end,
                 case when p_cards -> i.card ->> 'state' is null or p_cards -> i.card ->> 'reason' = 'not_certified' then 'card_not_certified'
                      else coalesce(p_cards -> i.card ->> 'reason', 'hidden') end
           where i.card is not null and coalesce(p_cards -> i.card ->> 'state', 'unknown') not in ('fires','quiet')) z
        order by z.k, z.r limit 1) as hidden
      from i cross join l cross join q),
  t as (select j.*, case j.code
      when 'supplier_share' then x.sup > l.share or x.sup - x.sup_c > l.share_up
      when 'customer_share' then x.cus > l.share or x.cus - x.cus_c > l.share_up
      -- (p - p_c)/p_c - (s - s_c)/s_c > ahead/100, multiplied out by p_c * s_c > 0; stock days as rate_vitals' stock_days_up test.
      when 'buying_ahead' then x.p_c > 0 and x.s_c > 0 and x.sd_c > 0 and x.same_basis
        and (x.p - x.p_c) * x.s_c * 100 - (x.s - x.s_c) * x.p_c * 100 > l.ahead * x.p_c * x.s_c and x.sd * 100 > x.sd_c * (100 + j.hlim)
      when 'expenses_up' then x.e_day >= l.exp_day and x.e_c > 0 and x.e * 100 > x.e_c * (100 + l.exp_up)
      when 'unsold_stock' then x.u > 0
      when 'sales_up' then x.s_c > 0 and x.s * 100 > x.s_c * (100 + l.sales_up)
      when 'margin_up' then x.gm - x.gm_c > j.hlim
      when 'collections_faster' then x.dd > 0 and x.dd_c > 0 and x.dd * 100 < x.dd_c * (100 - j.hlim)
      when 'stock_faster' then x.sd > 0 and x.sd_c > 0 and x.sd * 100 < x.sd_c * (100 - j.hlim) end as hit
      from j cross join x cross join l),
  s as (select t.*, case
      when t.no_value then 'quiet'
      when t.v_quiet then 'quiet'
      when t.kind = 'good' and t.vst = 'rated' and t.vrating is distinct from 'healthy' then 'quiet'
      when t.cst = 'fires' then 'quiet'                  -- the card applies: open, held, done or dismissed, it is the card's
      when t.hidden is not null then 'unknown'
      when t.hit then 'shows' else 'quiet' end as state from t)
  select s.rank, s.code, s.kind, s.state, case when s.state = 'unknown' then s.hidden end,
    case when s.state = 'shows' then
      (select jsonb_object_agg(c, jsonb_build_object('value', p_fig -> c -> 'value', 'cmp', p_fig -> c -> 'cmp', 'basis', p_fig -> c -> 'basis',
                                                     'version', p_fig -> c -> 'version')) from unnest(s.needs) c)
      || jsonb_build_object('shown', jsonb_strip_nulls(case s.code   -- for the text only; rounded to 1 decimal, half away from zero
          when 'supplier_share' then jsonb_build_object('share_pct', round(x.sup, 1), 'cmp_pct', round(x.sup_c, 1), 'change_points', round(x.sup - x.sup_c, 1))
          when 'customer_share' then jsonb_build_object('share_pct', round(x.cus, 1), 'cmp_pct', round(x.cus_c, 1), 'change_points', round(x.cus - x.cus_c, 1))
          when 'buying_ahead' then jsonb_build_object('purchases_change_pct', round((x.p / x.p_c - 1) * 100, 1),
              'sales_change_pct', round((x.s / x.s_c - 1) * 100, 1), 'stock_days_change_pct', round((x.sd / x.sd_c - 1) * 100, 1))
          when 'expenses_up' then jsonb_build_object('change_pct', round((x.e / x.e_c - 1) * 100, 1))
          when 'sales_up' then jsonb_build_object('change_pct', round((x.s / x.s_c - 1) * 100, 1))
          when 'margin_up' then jsonb_build_object('margin_pct', round(x.gm, 1), 'change_points', round(x.gm - x.gm_c, 1))
          when 'collections_faster' then jsonb_build_object('down_pct', round((1 - x.dd / x.dd_c) * 100, 1))
          when 'stock_faster' then jsonb_build_object('down_pct', round((1 - x.sd / x.sd_c) * 100, 1))
          else '{}'::jsonb end))
      || case when s.hl is not null or s.vital is not null then jsonb_build_object('health_method', p_health -> 'version') else '{}'::jsonb end
    end
    from s cross join x order by s.rank $$;

-- jit = off, as 05a's vital_answer. One row per item for the current figures. Internal: no API role may call it.
create function metrics.insight_answer(p_business_id uuid)
returns table (rank int, code text, kind text, state text, hidden_reason text, figures jsonb, method_version int, provisional boolean,
               as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  with d as (select m.version, m.definition, b.is_sample,
      (select max(c.level) from metrics.insight_certification c where c.version = m.version and c.revoked_on is null) as cert
      from metrics.insight_method m cross join app.business b where m.is_current and b.id = p_business_id),
  h as (select jsonb_build_object('version', m.version, 'limits', m.definition -> 'limits', 'usable', c.cert is not null and (c.cert <> 'provisional' or b.is_sample)) as j
      from metrics.health_method m cross join app.business b
      cross join lateral (select max(x.level) as cert from metrics.health_certification x where x.version = m.version and x.revoked_on is null) c
     where m.is_current and b.id = p_business_id),
  a as materialized (select m.* from metrics.metric_answer(p_business_id) m where m.code in ('top_supplier_share_pct','top3_customer_share_pct',
      'net_purchases_90d','net_sales_90d','stock_days','expenses_mtd','stock_unsold_90d','gross_margin_pct_90d','debtor_days')),
  aj as (select coalesce(jsonb_object_agg(a.code, jsonb_build_object('status', a.status, 'reason', a.reason, 'value', a.value, 'cmp', a.comparison_value,
           'basis', a.comparison_basis, 'version', a.version, 'as_of', a.as_of_date)), '{}'::jsonb) as j, max(a.as_of_date) as as_of, min(a.source_as_of) as src from a),
  vj as (select coalesce(jsonb_object_agg(v.vital, jsonb_build_object('status', v.status, 'reason', v.reason, 'rating', v.rating)), '{}'::jsonb) as j
           from metrics.vital_answer(p_business_id) v),
  cj as (select coalesce(jsonb_object_agg(c.rule, jsonb_build_object('state', c.state, 'reason', c.hidden_reason)), '{}'::jsonb) as j
           from metrics.action_answer(p_business_id) c where c.rule = 'unsold_stock'),
  o as (select d.cert is not null and (d.cert <> 'provisional' or d.is_sample) as ok from d)
  select x.rank, x.code, x.kind, case when o.ok then x.state else 'unknown' end, case when o.ok then x.hidden_reason else 'not_certified' end,
         case when o.ok then x.figures end, d.version, d.cert = 'provisional', aj.as_of, aj.src
    from d cross join o cross join aj cross join vj cross join cj left join h on true
    cross join lateral metrics.judge_insights(d.definition, h.j, vj.j, aj.j, cj.j) x
   order by x.rank $$;

-- App-facing: owner and accountant only, with open consent; anyone else gets no rows. Quiet items are left out.
-- The membership test has no column of x, so the planner makes it a one-time filter: for anyone else insight_answer is
-- never run (EXPLAIN ANALYZE on Postgres 16: "One-Time Filter", "never executed"). No separate guard.
-- figures are given for shown items only, and never hold a name.
create function metrics.insights(p_business_id uuid)
returns table (rank int, code text, kind text, state text, hidden_reason text, figures jsonb, method_version int, provisional boolean,
               as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  select x.rank, x.code, x.kind, x.state, x.hidden_reason, x.figures, x.method_version, x.provisional, x.as_of_date, x.source_as_of
    from metrics.insight_answer(p_business_id) x
   where x.state <> 'quiet'
     and (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]) and coalesce(app.consent_open(p_business_id), false))
   order by x.rank $$;

revoke execute on function metrics.judge_insights(jsonb, jsonb, jsonb, jsonb, jsonb), metrics.insight_answer(uuid), metrics.insights(uuid)
  from public, anon, authenticated, service_role;
grant execute on function metrics.insights(uuid) to authenticated;
