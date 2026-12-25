-- 03 AC-19 (hosted): server-side p95 of metrics.today_checks() and metrics.data_status() on the D5 dataset plus
-- 03 mapping state, in ONE transaction that ends in `rollback` (nothing persists on dev). Tester-owned. Run by
-- tests/hosted/cdm-perf.hosted.ts:
--   psql "$SUPABASE_DB_URL" -X -q -At -v ON_ERROR_STOP=1 --single-transaction \
--        -f tests/hosted/perf/today_checks_p95.sql
-- Steps: load fixtures/perf/scale.sql (01b D5 + 02 D4: 1,000 businesses, 5,000 users, perf-multi with 20
-- memberships, one Tally link each, replica_state for n % 10 <> 0); add, inside this transaction, the 03 rows the
-- two RPCs read for every scaled link with a replica_state row: app.mapping_state (published at the current
-- mapping version, as of 1 hour ago) and the 7 app.area_result rows (n % 4 = 0: bills fails; otherwise every
-- ledger area passes; stock not_built under 03a, passing under 03b); analyze the touched tables; then for
-- owner@nexa.test (1 business) and perf-multi@nexa.test (20 memberships), as `authenticated` with that user's JWT
-- claims, per RPC: 20 warm-up calls, then 200 calls each timed with clock_timestamp() deltas.
-- Output: one line `PERF_JSON {formula, dataset, results:[{rpc, user, n, p50_ms, p95_ms, max_ms, threshold_ms,
-- pass}]}` (p95 = percentile_cont(0.95)); no other rows (psql -q -At). No id or name value is printed.
\set ON_ERROR_STOP 1
-- Explicit begin as well: under --single-transaction psql only warns; without it this still keeps everything in
-- one transaction that the final `rollback` undoes.
begin;
select set_config('perf.in_txn', 'on', true) \g /dev/null

\ir ../../../fixtures/perf/scale.sql

insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status,
                               published_run_id, published_version, published_at, mapped_replica_run_id, mapped_as_of)
select s.link_id, s.business_id, s.last_run_id, 900000 + row_number() over (order by s.link_id), now() - interval '1 hour', 'mapped',
       900000 + row_number() over (order by s.link_id), app.cdm_mapping_version(), now() - interval '1 hour', s.last_run_id,
       now() - interval '1 hour'
  from app.replica_state s
 where s.link_id::text like 'e1000000-0000-4000-8000-%';

insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
select m.link_id, m.business_id, a.area,
       case when a.area = 'stock' then app.cdm_mapping_version() like '03b.%'
            when a.area = 'bills' then right(m.link_id::text, 12)::bigint % 4 <> 0
            else true end,
       case when a.area = 'stock' and app.cdm_mapping_version() not like '03b.%' then 'not_built' end,
       case when a.area = 'bills' and right(m.link_id::text, 12)::bigint % 4 = 0 then 3 else 0 end,
       m.published_run_id, m.published_at
  from app.mapping_state m
 cross join unnest(array['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'other', 'stock']) as a(area)
 where m.link_id::text like 'e1000000-0000-4000-8000-%';

analyze app.business;
analyze app.membership;
analyze app.source_link;
analyze app.source_consent;
analyze app.replica_state;
analyze app.mapping_state;
analyze app.area_result;

create temp table perf_samples (rpc text not null, usr text not null, ms double precision not null) on commit drop;

do $$
declare
  u record;
  f record;
  i int;
  t0 timestamptz;
  samples double precision[];
  rows_seen int;
begin
  for u in
    select * from (values
      ('owner@nexa.test', 'a0000000-0000-4000-8000-000000000001', 1),
      ('perf-multi@nexa.test', 'c1000000-0000-4000-8000-999999999999', 20)
    ) as v(email, id, businesses)
  loop
    for f in
      select * from (values ('today_checks', 1), ('data_status', 7)) as w(rpc, rows_per_business)
    loop
      samples := '{}';
      perform set_config('request.jwt.claims', json_build_object('sub', u.id, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      -- non-vacuity: the timed call really returns this user's businesses (1 row each, or 7 areas each)
      execute format('select count(*) from metrics.%I()', f.rpc) into rows_seen;
      if rows_seen <> u.businesses * f.rows_per_business then
        raise exception 'perf: % sees % rows of %, expected %', u.email, rows_seen, f.rpc, u.businesses * f.rows_per_business;
      end if;
      for i in 1..220 loop
        t0 := clock_timestamp();
        if f.rpc = 'today_checks' then
          perform * from metrics.today_checks();
        else
          perform * from metrics.data_status();
        end if;
        if i > 20 then
          samples := samples || (extract(epoch from (clock_timestamp() - t0)) * 1000)::double precision;
        end if;
      end loop;
      execute 'reset role';
      insert into perf_samples select f.rpc, u.email, unnest(samples);
    end loop;
  end loop;
end $$;

select 'PERF_JSON ' || json_build_object(
  'formula', 'p95 of 200 server-side calls after 20 warm-up',
  'dataset', 'D5-v1 + 03 mapping state: 1000 businesses / 5000 users / perf-multi x 20 memberships; 900 published links x 7 areas',
  'results', json_agg(r order by r.rpc, r."user")
)::text
from (
  select rpc,
         usr as "user",
         count(*)::int as n,
         round(percentile_cont(0.5) within group (order by ms)::numeric, 3) as p50_ms,
         round(percentile_cont(0.95) within group (order by ms)::numeric, 3) as p95_ms,
         round(max(ms)::numeric, 3) as max_ms,
         50 as threshold_ms,
         percentile_cont(0.95) within group (order by ms) < 50 as pass
  from perf_samples
  group by rpc, usr
) as r;

rollback;
