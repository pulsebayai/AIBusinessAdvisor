-- 05b health-score screens, plan step 4: speed of metrics.health_detail at Nexa x20 (AC-18; threshold from the spec,
-- never loosened). Same large company and setup as 08_health_perf_test: one company of 24,000 vouchers (480 copies of
-- Company M, fixtures/metrics/metrics-scale.psql) with M's dates moved to today first (fixtures/health/company-m-today.psql),
-- so its figures are fresh and the ratings are really worked out. G2 measures hand-set within 10%, so cash is rated.
-- Hand-worked ratings (08_health_perf_test's header):
--   cash: 140,110 x 480 against bills (79,800 + 70,800) x 480 less unmatched 5,000 x 480 = 145,600 x 480 -> Act now
--   margin: no comparison -> not rated (no_comparison) · collections 19.88% overdue -> Healthy · stock 8.59% unsold -> Healthy
-- So the timed calls cover both paths: three rated vitals (history, range, answer read) and one not rated.
-- The owner has answered on stock (Healthy), so the answer lookup finds a row.
-- AC-18: health_detail as the owner, each of the four vitals: p95 of 200 calls (after 20 warm-ups) < 50 ms.
-- Times are printed with diag(). Runaway guard: statement_timeout 60 s. Hosted dev: skipped (no rows are written).
begin;
select plan(4);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 4);
\else
set local client_min_messages = warning;
set local statement_timeout = '60s';
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0)), pg_advisory_lock(hashtextextended('aiba.metrics.record_health', 0));
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/metrics-scale.psql
\ir fixtures/health/company-m-today.psql

select is(concat_ws(' ', left(pg_temp.m_today(), 7), pg_temp.scale_company(1, 480), pg_temp.m_sync_now('14c00000-0000-4000-8000-000000000001')),
  'shifted large1 synced', 'setup: M moved to today, then one large company copied from it 480 times, synced a minute ago');
update app.business set is_sample = true where id = 'b4c00000-0000-4000-8000-000000000001';
create temp table ms (k text, v numeric);
create temp table seen (k text, v text);
select is((select count(*)::text from cdm.voucher where link_id = '14c00000-0000-4000-8000-000000000001') || ' '
          || (select metrics.refresh_link('14c00000-0000-4000-8000-000000000001')), '24000 ok',
  'setup: the large company has 24,000 vouchers (Nexa x20) and 04a calculates it');
update metrics.data_gate_status set measures = measures || '{"pct_without_due_date": 5, "pct_untracked_suppliers": 0}'
 where business_id = 'b4c00000-0000-4000-8000-000000000001' and gate = 'G2';

do $$
declare t0 timestamptz; v text; j jsonb;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  perform metrics.save_health_feedback('b4c00000-0000-4000-8000-000000000001', 'stock', 'healthy', 'right');
  foreach v in array array['cash', 'margin', 'collections', 'stock'] loop
    j := metrics.health_detail('b4c00000-0000-4000-8000-000000000001', v::metrics.health_vital);
    execute 'reset role';
    -- '<status>/<rating or reason>/<history length>/<last history date = as-of date>/<range set>/<answer>'
    insert into pg_temp.seen values (v, concat_ws('/', j->>'status', coalesce(j->>'rating', j->>'reason'), jsonb_array_length(j->'history'),
      coalesce(((j->'history'->-1->>'date')::date = (j->>'as_of_date')::date)::text, 'none'), jsonb_typeof(j->'range'), coalesce(j->>'answer', 'null'),
      -- the history is every stored business value of the vital's main figure up to the as-of date
      jsonb_array_length(j->'history') = (select count(*) from metrics.metric_snapshot s
         where s.business_id = 'b4c00000-0000-4000-8000-000000000001' and s.subject_kind = 'business' and s.value is not null
           and s.as_of_date <= (j->>'as_of_date')::date
           and s.code = case v when 'cash' then 'cash_bank_balance' when 'margin' then 'gross_margin_pct_90d' when 'collections' then 'debtor_days' else 'stock_days' end)));
    execute 'set local role authenticated';
  end loop;
  for i in 1..220 loop
    foreach v in array array['cash', 'margin', 'collections', 'stock'] loop
      t0 := clock_timestamp();
      perform metrics.health_detail('b4c00000-0000-4000-8000-000000000001', v::metrics.health_vital);
      if i > 20 then execute 'reset role'; insert into pg_temp.ms values (v, extract(epoch from clock_timestamp() - t0) * 1000); execute 'set local role authenticated'; end if;
    end loop;
  end loop;
  execute 'reset role';
exception when others then
  execute 'reset role';
  insert into pg_temp.ms values ('error ' || sqlstate, null);
end $$;
-- History length is not fixed (the month-ends inside M's books depend on today's date), so it is checked against the
-- stored rows ('n' = one or more; the last flag); a rated vital has at least D. Margin is not rated: history 0, no
-- range, no answer (its as-of date is null, so its stored-row count is 0 too).
select is((select string_agg(k || ':' || regexp_replace(v, '^([a-z_]+/[a-z_]+)/[1-9][0-9]*/', '\1/n/'), ' ' order by array_position(array['cash', 'margin', 'collections', 'stock'], k)) from seen)
          || ' | ' || coalesce((select bool_and(split_part(v, '/', 3)::int >= 1) from seen where k <> 'margin')::text, 'none'),
  'cash:rated/act_now/n/true/null/null/t margin:not_enough_data/no_comparison/0/none/null/null/t '
  'collections:rated/healthy/n/true/object/null/t stock:rated/healthy/n/true/object/right/t | true',
  'the timed call does the full work: three rated vitals with history ending at the as-of date, ranges for collections and stock, the stored answer; margin not rated');
select diag('AC-18 p95 ms: ' || string_agg(k || ' ' || coalesce(p::text, 'none'), ', ' order by k))
  from (select k, round(percentile_cont(0.95) within group (order by v)::numeric, 2) p from ms group by k) x;
select is((select string_agg(k || ' ' || n, ', ' order by k) || ' | ' || (max(p) < 50)::text
             from (select k, count(v) n, percentile_cont(0.95) within group (order by v) p from ms group by k) x),
  'cash 200, collections 200, margin 200, stock 200 | true',
  'AC-18: health_detail, 200 timed calls for each vital as the owner, p95 < 50 ms');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0)), pg_advisory_unlock(hashtextextended('aiba.metrics.record_health', 0));
\endif
select * from finish();
rollback;
