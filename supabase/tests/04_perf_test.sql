-- Step 5 (01a): AC-23 (NFR-Perf, C7) — metrics.today_header() for the fixture
-- owner: mean of 20 calls < 50 ms locally. True p95 on scaled data → 01b nightly.
-- has_function comes first: before M3 it is the failing line (the perf call then
-- aborts with 42883, which is expected and not the counted red).
begin;
select plan(3);

select has_function('metrics', 'today_header', array['uuid'],
  'Function metrics.today_header(uuid) should exist');

-- as owner@nexa.test
select set_config('request.jwt.claims',
  '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
set local role authenticated;

-- non-vacuity: the timed call really returns the owner's row
select results_eq(
  'select business_name from metrics.today_header()',
  array['Nexa Electronics (sample)'],
  'timed call returns the fixture owner''s business');

-- performs_within(sql, avg_ms, within_ms, iterations): mean of 20 in [0, 50] ms
select performs_within(
  'select * from metrics.today_header()', 25, 25, 20,
  'today_header() mean of 20 calls as the fixture owner is < 50 ms');
reset role;

select * from finish();
rollback;
