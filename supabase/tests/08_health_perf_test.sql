-- 05a health-score, plan step 6: speed at Nexa x20 (AC-16, local part; threshold from the spec, never loosened).
--   One large company of 24,000 vouchers (480 copies of Company M, fixtures/metrics/metrics-scale.psql as in
--   07_metrics_perf_test), with M's dates moved to today first (fixtures/health/company-m-today.psql), so its figures
--   are fresh and the ratings are really worked out (old data would hide everything and skip the work).
--   Its G2 measures are hand-set within 10% so cash is rated too, and a score is given (3 vitals):
--     cash: 140,110 x 480 against bills (79,800 + 70,800) x 480 less unmatched 5,000 x 480 = 145,600 x 480 -> Act now
--     margin: no comparison -> not rated · collections 19.88% overdue -> Healthy · stock 8.59% unsold -> Healthy
--     5 + 25 + 25 = 55 x 100 / 75 = 73.33 -> 73, fair.
--   AC-16 health_score and health_vitals as the owner: p95 of 200 calls (after 20 warm-ups) < 50 ms.
-- Times are printed with diag(). Runaway guard: statement_timeout 60 s. Hosted dev: skipped (no rows are written;
-- the hosted lag check is health.hosted.ts).
begin;
select plan(4);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written; hosted lag is health.hosted.ts', 4);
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
select is((select count(*)::text from cdm.voucher where link_id = '14c00000-0000-4000-8000-000000000001') || ' '
          || (select metrics.refresh_link('14c00000-0000-4000-8000-000000000001')), '24000 ok',
  'setup: the large company has 24,000 vouchers (Nexa x20) and 04a calculates it');
update metrics.data_gate_status set measures = measures || '{"pct_without_due_date": 5, "pct_untracked_suppliers": 0}'
 where business_id = 'b4c00000-0000-4000-8000-000000000001' and gate = 'G2';

create function pg_temp.owner_read(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
select is(pg_temp.owner_read($$select string_agg(vital || ':' || status || '/' || coalesce(rating, reason), ' ' order by array_position(array['cash','margin','collections','stock'], vital))
                                 || ' # ' || (select concat_ws('|', score, band, rated) from metrics.health_score('b4c00000-0000-4000-8000-000000000001'))
                               from metrics.health_vitals('b4c00000-0000-4000-8000-000000000001')$$),
  'cash:rated/act_now margin:not_enough_data/no_comparison collections:rated/healthy stock:rated/healthy # 73|fair|3',
  'the owner reads the large company''s real ratings (hand-worked above): the timed calls do the full work');

do $$
declare t0 timestamptz;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.health_score('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then execute 'reset role'; insert into pg_temp.ms values ('health_score', extract(epoch from clock_timestamp() - t0) * 1000); execute 'set local role authenticated'; end if;
    t0 := clock_timestamp();
    perform * from metrics.health_vitals('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then execute 'reset role'; insert into pg_temp.ms values ('health_vitals', extract(epoch from clock_timestamp() - t0) * 1000); execute 'set local role authenticated'; end if;
  end loop;
  execute 'reset role';
exception when others then
  execute 'reset role';
  insert into pg_temp.ms values ('error ' || sqlstate, null);
end $$;
select diag('AC-16 p95 ms: ' || string_agg(k || ' ' || coalesce(p::text, 'none'), ', ' order by k))
  from (select k, round(percentile_cont(0.95) within group (order by v)::numeric, 2) p from ms group by k) x;
select is((select string_agg(k || ' ' || n, ', ' order by k) || ' | ' || (max(p) < 50)::text
             from (select k, count(v) n, percentile_cont(0.95) within group (order by v) p from ms group by k) x),
  'health_score 200, health_vitals 200 | true',
  'AC-16: health_score and health_vitals, 200 timed calls each as the owner, p95 < 50 ms');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0)), pg_advisory_unlock(hashtextextended('aiba.metrics.record_health', 0));
\endif
select * from finish();
rollback;
