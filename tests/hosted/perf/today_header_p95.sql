-- 01b AC-17: server-side p95 of metrics.today_header() on the D5 dataset, in ONE transaction that
-- ends in `rollback` (nothing persists on dev). Tester-owned. Run by tests/hosted/perf.hosted.ts:
--   psql "$SUPABASE_DB_URL" -X -q -At -v ON_ERROR_STOP=1 --single-transaction \
--        -f tests/hosted/perf/today_header_p95.sql
-- Steps: load fixtures/perf/scale.sql; analyze the touched tables; then for owner@nexa.test (1
-- business) and perf-multi@nexa.test (20 memberships), as `authenticated` with that user's JWT
-- claims: 20 warm-up calls, then 200 calls each timed with clock_timestamp() deltas.
-- Output: one line `PERF_JSON {formula, dataset, results:[{rpc, user, n, p50_ms, p95_ms, max_ms,
-- threshold_ms, pass}]}` (p95 = percentile_cont(0.95)); no other rows (psql -q -At).
\set ON_ERROR_STOP 1
-- Explicit begin as well: under --single-transaction psql only warns; without it this still
-- keeps everything in one transaction that the final `rollback` undoes.
begin;
select set_config('perf.in_txn', 'on', true) \g /dev/null

\ir ../../../fixtures/perf/scale.sql

analyze app.business;
analyze app.membership;
analyze app.source_link;
analyze app.replica_state;

create temp table perf_samples (usr text not null, ms double precision not null) on commit drop;

do $$
declare
  u record;
  i int;
  t0 timestamptz;
  samples double precision[];
  rows_seen int;
begin
  for u in
    select * from (values
      ('owner@nexa.test', 'a0000000-0000-4000-8000-000000000001', 1),
      ('perf-multi@nexa.test', 'c1000000-0000-4000-8000-999999999999', 20)
    ) as v(email, id, expect_rows)
  loop
    samples := '{}';
    perform set_config('request.jwt.claims',
      json_build_object('sub', u.id, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    -- non-vacuity: the timed call really returns this user's businesses
    select count(*) into rows_seen from metrics.today_header();
    if rows_seen <> u.expect_rows then
      raise exception 'perf: % sees % rows, expected %', u.email, rows_seen, u.expect_rows;
    end if;
    for i in 1..220 loop
      t0 := clock_timestamp();
      perform * from metrics.today_header();
      if i > 20 then
        samples := samples || (extract(epoch from (clock_timestamp() - t0)) * 1000)::double precision;
      end if;
    end loop;
    execute 'reset role';
    insert into perf_samples select u.email, unnest(samples);
  end loop;
end $$;

select 'PERF_JSON ' || json_build_object(
  'formula', 'p95 of 200 server-side calls after 20 warm-up',
  'dataset', 'D5-v1: 1000 businesses / 5000 users / perf-multi x 20 memberships',
  'results', json_agg(r order by r."user")
)::text
from (
  select 'today_header' as rpc,
         usr as "user",
         count(*)::int as n,
         round(percentile_cont(0.5) within group (order by ms)::numeric, 3) as p50_ms,
         round(percentile_cont(0.95) within group (order by ms)::numeric, 3) as p95_ms,
         round(max(ms)::numeric, 3) as max_ms,
         50 as threshold_ms,
         percentile_cont(0.95) within group (order by ms) < 50 as pass
  from perf_samples
  group by usr
) as r;

rollback;
