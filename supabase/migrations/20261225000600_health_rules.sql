-- 05a M1 health rules: rating method, its certification, sector ranges, daily record, read functions.
-- Applies after 04a's M1-M4. Reads figures only through metrics.metric_answer (04a), so every hiding rule there also
-- hides the rating. The method row and its certification come from the generated seed (M2).
create type metrics.health_vital as enum ('cash','margin','collections','stock');
create type metrics.health_rating as enum ('healthy','watch','act_now');

create table metrics.health_method (
  version int primary key check (version > 0),
  definition jsonb not null,                       -- points, bands, min_rated, limits and the reviewed plain-language text
  definition_sha text not null check (definition_sha ~ '^[0-9a-f]{64}$'),
  is_current boolean not null default true,
  -- A missing number would make its test never fire, so a vital would read as healthy. Refuse such a method.
  check (definition @? '$ ? (@.min_rated > 0 && @.points.healthy > 0 && @.points.watch > 0 && @.points.act_now > 0
    && @.bands.healthy > 0 && @.bands.fair > 0)'),
  check (definition @? '$.limits ? (@.cash_watch_ratio > 0 && @.no_due_date_max_pct > 0 && @.untracked_suppliers_max_pct > 0
    && @.margin_watch_points > 0 && @.margin_act_points > 0 && @.debtor_days_watch_pct > 0 && @.debtor_days_act_pct > 0
    && @.overdue_watch_pct > 0 && @.overdue_act_pct > 0 && @.stock_days_watch_pct > 0 && @.stock_days_act_pct > 0
    && @.unsold_watch_pct > 0 && @.unsold_act_pct > 0)'));
create unique index health_method_one_current on metrics.health_method (is_current) where is_current;

create table metrics.health_certification (
  version int not null references metrics.health_method, level metrics.cert_level not null,
  approved_by_ref text not null check (approved_by_ref ~ '^[A-Z]{2,10}-[0-9]{1,4}$'),
  approved_on date not null, revoked_on date check (revoked_on >= approved_on),
  primary key (version, level));

-- Shown beside a vital, never used by rate_vitals.
create table metrics.benchmark_range (
  vital metrics.health_vital not null, sector app.sector not null, business_type app.business_type not null,
  low numeric not null, high numeric not null, unit text not null check (unit in ('days','percent')),
  source text not null, source_period text not null, confidence text not null check (confidence in ('certain','likely','uncertain')),
  basis_note text not null, primary key (vital, sector, business_type),
  check (low <= high), check (business_type <> 'distributor_retailer'));

-- What was rated on each as-of date. Only the row of the current as-of date is ever rewritten.
create table metrics.health_snapshot (
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.mapping_state(link_id) on delete cascade,   -- consent withdrawn => rows go
  as_of_date date not null, vital metrics.health_vital not null,
  method_version int not null references metrics.health_method,
  status text not null check (status in ('rated','not_enough_data','not_applicable','being_checked','no_data','pending','not_certified')),
  reason text, rating metrics.health_rating, points int, test text,
  figures jsonb not null,                          -- every input of the rating
  run_id bigint not null,                          -- 04a's run; no FK, because runs are pruned after 30 days
  recorded_at timestamptz not null default clock_timestamp(),
  primary key (business_id, as_of_date, vital, method_version),
  check ((status = 'rated') = (rating is not null)), check ((rating is null) = (points is null)));

do $$ declare t text; begin
  foreach t in array array['health_method','health_certification','benchmark_range','health_snapshot'] loop
    execute format('alter table metrics.%I enable row level security', t);
    execute format('revoke all on metrics.%I from public, anon, authenticated, service_role', t);
    execute format('create policy metrics_job_all on metrics.%I for all to metrics_job using (true) with check (true)', t);
  end loop; end $$;
grant select on metrics.health_method, metrics.health_certification, metrics.benchmark_range to metrics_job;
grant select, insert, update, delete on metrics.health_snapshot to metrics_job;

-- The rules. Pure: figures in, ratings out. p_fig = { "<metric code>": {"value": n, "cmp": n|null, "basis": text}, ... }.
-- A figure that is missing or null gives no rating. The worst test that fires decides.
create function metrics.rate_vitals(p_def jsonb, p_fig jsonb)
returns table (vital metrics.health_vital, rating metrics.health_rating, test text)
language sql immutable security invoker set search_path = '' as $$
  with l as (select x.* from jsonb_to_record(p_def -> 'limits') as x(cash_watch_ratio numeric, margin_watch_points numeric,
      margin_act_points numeric, debtor_days_watch_pct numeric, debtor_days_act_pct numeric, overdue_watch_pct numeric,
      overdue_act_pct numeric, stock_days_watch_pct numeric, stock_days_act_pct numeric, unsold_watch_pct numeric, unsold_act_pct numeric)),
  v as (select
      (p_fig #>> '{cash_bank_balance,value}')::numeric as cash,
      (p_fig #>> '{payables_overdue,value}')::numeric + (p_fig #>> '{payables_due_7d,value}')::numeric as due,
      (p_fig #>> '{payables_unmatched,value}')::numeric as unmatched,
      (p_fig #>> '{gross_margin_pct_90d,value}')::numeric as gm,
      (p_fig #>> '{gross_margin_pct_90d,value}')::numeric - (p_fig #>> '{gross_margin_pct_90d,cmp}')::numeric as gm_change,
      (p_fig #>> '{debtor_days,value}')::numeric as dd,
      ((p_fig #>> '{debtor_days,value}')::numeric / nullif((p_fig #>> '{debtor_days,cmp}')::numeric, 0) - 1) * 100 as dd_change,
      case when (p_fig #>> '{receivables_ageing,value}')::numeric = 0 then (p_fig #>> '{overdue_receivables,value}')::numeric * 0   -- null stays null
           else (p_fig #>> '{overdue_receivables,value}')::numeric / (p_fig #>> '{receivables_ageing,value}')::numeric * 100 end as overdue_pct,
      (p_fig #>> '{stock_days,value}')::numeric as sd,
      ((p_fig #>> '{stock_days,value}')::numeric / nullif((p_fig #>> '{stock_days,cmp}')::numeric, 0) - 1) * 100 as sd_change,
      case when (p_fig #>> '{stock_value,value}')::numeric = 0 then (p_fig #>> '{stock_unsold_90d,value}')::numeric * 0   -- null stays null
           else (p_fig #>> '{stock_unsold_90d,value}')::numeric / (p_fig #>> '{stock_value,value}')::numeric * 100 end as unsold_pct),
  t as (
    select 'cash'::metrics.health_vital as vital, v.cash is not null and v.due is not null and v.unmatched is not null as ready,
      case when v.cash <= 0 then 'no_cash' when v.cash < v.due - v.unmatched then 'short_of_bills' end as act,
      case when v.cash < v.due * l.cash_watch_ratio then 'close_to_bills' end as watch from v, l
    union all
    select 'margin', v.gm is not null and (v.gm <= 0 or v.gm_change is not null),
      case when v.gm <= 0 then 'no_margin' when v.gm_change < -l.margin_act_points then 'margin_down' end,
      case when v.gm_change < -l.margin_watch_points then 'margin_down' end from v, l
    union all
    select 'collections', v.dd is not null and v.overdue_pct is not null,
      case when v.overdue_pct > l.overdue_act_pct then 'overdue_share' when v.dd_change > l.debtor_days_act_pct then 'debtor_days_up' end,
      case when v.overdue_pct > l.overdue_watch_pct then 'overdue_share' when v.dd_change > l.debtor_days_watch_pct then 'debtor_days_up' end from v, l
    union all
    select 'stock', v.sd is not null and v.unsold_pct is not null,
      case when v.unsold_pct > l.unsold_act_pct then 'unsold_share' when v.sd_change > l.stock_days_act_pct then 'stock_days_up' end,
      case when v.unsold_pct > l.unsold_watch_pct then 'unsold_share' when v.sd_change > l.stock_days_watch_pct then 'stock_days_up' end from v, l)
  select t.vital,
         case when not t.ready then null when t.act is not null then 'act_now' when t.watch is not null then 'watch' else 'healthy' end::metrics.health_rating,
         case when t.ready then coalesce(t.act, t.watch, 'none') end
    from t $$;

-- jit = off: compiling these short queries took seconds against about 20 ms to run them (scratch test, 2026-12-25).
-- One row per vital for the current date, with the reason when it cannot be rated. Internal.
create function metrics.vital_answer(p_business_id uuid)
returns table (vital metrics.health_vital, status text, reason text, rating metrics.health_rating, points int, test text,
               comparison_basis text, figures jsonb, method_version int, certification text, as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  with h as (select d.version, d.definition, b.is_sample,
      (select max(c.level) from metrics.health_certification c where c.version = d.version and c.revoked_on is null) as cert
      from metrics.health_method d cross join app.business b where d.is_current and b.id = p_business_id),
  need(vital, code, is_main) as (values
    ('cash'::metrics.health_vital, 'cash_bank_balance', true), ('cash', 'payables_overdue', false), ('cash', 'payables_due_7d', false),
    ('cash', 'payables_unmatched', false), ('margin', 'gross_margin_pct_90d', true), ('collections', 'debtor_days', true),
    ('collections', 'overdue_receivables', false), ('collections', 'receivables_ageing', false),
    ('stock', 'stock_days', true), ('stock', 'stock_value', false), ('stock', 'stock_unsold_90d', false)),
  a as materialized (select m.* from metrics.metric_answer(p_business_id) m where m.code in (select n.code from need n)),
  f as (select n.vital, jsonb_object_agg(n.code, jsonb_build_object('value', a.value, 'cmp', a.comparison_value,
             'basis', a.comparison_basis, 'version', a.version)) as fig,
           case when n.vital = 'cash' then 'none' else max(a.comparison_basis) filter (where n.is_main) end as basis, max(a.as_of_date) as as_of, min(a.source_as_of) as src
          from need n left join a on a.code = n.code group by n.vital),
  bad as (select distinct on (n.vital) n.vital, coalesce(a.status, 'not_certified') as st, a.reason
            from need n left join a on a.code = n.code where a.status is distinct from 'ok'
           order by n.vital, array_position(array['not_certified','no_data','being_checked','pending','off','no_value'], coalesce(a.status, 'not_certified')), a.reason),
  s as (select g.measures from metrics.data_gate_status g where g.business_id = p_business_id and g.gate = 'G2'),
  sup as (select case   -- is what we owe suppliers known well enough? Missing measures count as unknown.
      when (s.measures ->> 'pct_untracked_suppliers')::numeric is null or (s.measures ->> 'pct_without_due_date')::numeric is null then 'supplier_bills_unknown'
      when (s.measures ->> 'pct_untracked_suppliers')::numeric > (h.definition #>> '{limits,untracked_suppliers_max_pct}')::numeric then 'untracked_suppliers'
      when (s.measures ->> 'pct_without_due_date')::numeric > (h.definition #>> '{limits,no_due_date_max_pct}')::numeric then 'supplier_due_dates'
      end as reason, s.measures from h left join s on true),
  r as (select x.* from h cross join lateral metrics.rate_vitals(h.definition, (select jsonb_object_agg(k.key, k.value) from f, jsonb_each(f.fig) k)) x),
  o as (select f.vital, f.fig, f.basis, f.as_of, f.src, h.version, h.definition, h.cert, r.rating, r.test, sup.reason as sup_reason, sup.measures,
      case when h.cert is null or (h.cert = 'provisional' and not h.is_sample) then 'not_certified'
           when bad.st = 'off' and bad.reason = 'G1_no_credit_sales' then 'not_applicable'
           when bad.st in ('off','no_value') then 'not_enough_data'
           when bad.st is not null then bad.st
           when f.vital = 'cash' and sup.reason is not null then 'not_enough_data'
           when r.rating is null then 'not_enough_data' else 'rated' end as st,
      bad.st as bad_st, bad.reason as bad_reason
      from h cross join f join r on r.vital = f.vital cross join sup left join bad on bad.vital = f.vital)
  select o.vital, o.st,
         case when o.st in ('rated','not_certified','pending') then null
              else coalesce(o.bad_reason, case when o.bad_st = 'no_value' then 'no_value' when o.vital = 'cash' then o.sup_reason end, 'no_comparison') end,
         case when o.st = 'rated' then o.rating end,
         case when o.st = 'rated' then (o.definition -> 'points' ->> o.rating::text)::int end,
         case when o.st = 'rated' then o.test end, case when o.st = 'rated' then o.basis end,
         case when o.st = 'rated' then o.fig || case when o.vital = 'cash' then jsonb_build_object('supplier_checks', o.measures) else '{}'::jsonb end else '{}'::jsonb end,
         o.version, o.cert::text, case when o.st = 'rated' then o.as_of end, case when o.st = 'rated' then o.src end
    from o $$;

-- Points to a score. Fewer than min_rated ratings: no score. Any act_now: never better than 'fair'.
create function metrics.score_vitals(p_def jsonb, p_ratings metrics.health_rating[])
returns table (score int, band text, rated int) language sql immutable security invoker set search_path = '' as $$
  with p as (select count(x)::int as n, sum((p_def -> 'points' ->> x::text)::numeric) as pts, coalesce(bool_or(x = 'act_now'), false) as bad
               from unnest(p_ratings) x),
  s as (select p.n, p.bad, case when p.n >= (p_def ->> 'min_rated')::int
          then round(p.pts * 100 / (p.n * (p_def #>> '{points,healthy}')::numeric))::int end as score from p)
  select s.score, case when s.score is null then null
                       when s.score >= (p_def #>> '{bands,healthy}')::int and not s.bad then 'healthy'
                       when s.score >= (p_def #>> '{bands,fair}')::int then 'fair' else 'needs_attention' end, s.n from s $$;

-- App-facing: owner and accountant only; anyone else gets no rows.
create function metrics.health_vitals(p_business_id uuid)
returns table (vital text, status text, reason text, rating text, points int, test text, comparison_basis text, figures jsonb,
               method_version int, certification text, as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  select v.vital::text, v.status, v.reason, v.rating::text, v.points, v.test, v.comparison_basis, v.figures, v.method_version,
         v.certification, v.as_of_date, v.source_as_of
    from metrics.vital_answer(p_business_id) v
   where (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[])) order by v.vital $$;

-- The score now, and at the last month-end if the same vitals could be rated on the same comparison.
create function metrics.health_score(p_business_id uuid)
returns table (score int, band text, rated int, needed int, method_version int, previous_score int, previous_date date)
language sql stable security definer set jit = off set search_path = '' as $$
  with ok as (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]) as yes),
  v as materialized (select x.* from metrics.vital_answer(p_business_id) x where (select ok.yes from ok)),
  d as (select m.version, m.definition from metrics.health_method m where m.is_current),
  n as (select s.* from d cross join lateral metrics.score_vitals(d.definition, (select array_agg(v.rating) from v where v.rating is not null)) s),
  pd as (select (date_trunc('month', max(v.as_of_date)) - interval '1 day')::date as day from v),
  pf as (select jsonb_object_agg(s.code, jsonb_build_object('value', s.value, 'cmp', s.comparison_value)) as fig,
                jsonb_object_agg(s.code, s.comparison_basis) as basis
           from metrics.metric_snapshot s join metrics.metric_definition m on m.code = s.code and m.version = s.version and m.is_current, pd
          where s.business_id = p_business_id and s.as_of_date = pd.day and s.subject_kind = 'business'),
  pr as (select r.vital, r.rating, v.rating is not null as rated_now,
                v.comparison_basis is not distinct from pf.basis ->> (case r.vital when 'cash' then 'cash_bank_balance' when 'margin' then 'gross_margin_pct_90d'
                  when 'collections' then 'debtor_days' else 'stock_days' end) or r.vital = 'cash' as same_basis
           from d cross join pf cross join lateral metrics.rate_vitals(d.definition, pf.fig) r join v on v.vital = r.vital),
  p as (select s.score from d cross join lateral metrics.score_vitals(d.definition, (select array_agg(pr.rating) from pr where pr.rated_now)) s
         where not exists (select from pr where pr.rated_now and (pr.rating is null or not pr.same_basis)))
  select n.score, n.band, n.rated, (d.definition ->> 'min_rated')::int, d.version,
         case when n.score is not null then p.score end, case when n.score is not null and p.score is not null then pd.day end
    from n cross join d cross join pd left join p on true where (select ok.yes from ok) $$;

create function metrics.health_ranges(p_business_id uuid)
returns table (vital text, low numeric, high numeric, unit text, source text, source_period text, confidence text, basis_note text)
language sql stable security definer set search_path = '' as $$
  select r.vital::text, r.low, r.high, r.unit, r.source, r.source_period, r.confidence, r.basis_note
    from app.business b join metrics.benchmark_range r on r.sector = b.sector and r.business_type = b.business_type
   where b.id = p_business_id and (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[])) order by r.vital $$;

-- Every minute: record the ratings of each business whose current run or method is not recorded yet. Idle = no write.
create function metrics.record_health() returns int language plpgsql security definer
set lock_timeout = '5s' set search_path = '' as $$
declare v record; v_n int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('aiba.metrics.record_health', 0)) then return 0; end if;
  for v in select l.business_id, l.id as link_id, c.run_id, c.as_of_date, m.version
             from app.source_link l cross join lateral metrics.current_run(l.business_id) c cross join metrics.health_method m
            where l.unlinked_at is null and l.source_system = 'tally' and c.is_current and m.is_current
              and not exists (select from metrics.health_snapshot h where h.business_id = l.business_id and h.as_of_date = c.as_of_date
                                and h.method_version = m.version and h.run_id = c.run_id) loop
    begin
      insert into metrics.health_snapshot as h (business_id, link_id, as_of_date, vital, method_version, status, reason, rating, points, test, figures, run_id)
      select v.business_id, v.link_id, v.as_of_date, a.vital, a.method_version, a.status, a.reason, a.rating, a.points, a.test, a.figures, v.run_id
        from metrics.vital_answer(v.business_id) a join metrics.current_run(v.business_id) c   -- one snapshot: if newer figures
          on c.is_current and c.run_id = v.run_id and c.as_of_date = v.as_of_date               -- arrived meanwhile, wait a minute
      on conflict (business_id, as_of_date, vital, method_version) do update set link_id = excluded.link_id, status = excluded.status,
        reason = excluded.reason, rating = excluded.rating, points = excluded.points, test = excluded.test, figures = excluded.figures,
        run_id = excluded.run_id, recorded_at = clock_timestamp();
      if found then v_n := v_n + 1; end if;
    exception when query_canceled or others then raise warning 'health record failed: %', sqlstate;   -- SQLSTATE only; retried next minute
    end;
  end loop;
  delete from metrics.health_snapshot h where h.as_of_date < current_date - 400;
  return v_n;
end $$;

revoke execute on function metrics.rate_vitals(jsonb, jsonb), metrics.score_vitals(jsonb, metrics.health_rating[]), metrics.vital_answer(uuid),
  metrics.record_health(), metrics.health_vitals(uuid), metrics.health_score(uuid), metrics.health_ranges(uuid)
  from public, anon, authenticated, service_role;
grant execute on function metrics.health_vitals(uuid), metrics.health_score(uuid), metrics.health_ranges(uuid) to authenticated;
grant execute on function metrics.vital_answer(uuid) to metrics_job;
grant create on schema metrics to metrics_job;
alter function metrics.record_health() owner to metrics_job;   -- least privilege, as 04a's jobs
revoke create on schema metrics from metrics_job;
grant execute on function metrics.record_health() to postgres;
select cron.schedule('aiba-health-record', '* * * * *', $$select metrics.record_health()$$);
