-- Step 5 (01a): metrics.today_header(uuid default null) — the only data source for Today.
-- AC-21: signature, exact return columns/types, security invoker, search_path='',
--        EXECUTE for authenticated only; 01a values as_of NULL, freshness 'not_synced'.
-- AC-17 (RPC): a member sees only their businesses; today_header(<other id>) → 0 rows.
-- AC-19 (RPC): anon cannot execute it (42501).
-- AC-11 (DB part, C1): multi@nexa.test's first row is the name-first business
--        (Nexa Electronics (sample)), which is NOT the created-first one.
--
-- pg_temp.q(sql) returns the first value as text or 'ERROR <sqlstate>: …', so a
-- missing function fails an assertion instead of aborting the file.
begin;
select plan(23);

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate || ': ' || sqlerrm;
end $$;
grant execute on function pg_temp.q(text) to authenticated, anon;

create function pg_temp.login(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
end $$;

-- Rows of today_header() rendered as text, in returned order:
-- business_id|business_name|sector|role|as_of|freshness_status;...
create function pg_temp.header_rows() returns text language plpgsql as $$
begin
  return pg_temp.q($q$select string_agg(concat_ws('|', business_id, business_name, sector, role,
                                                 coalesce(as_of::text, 'NULL'), freshness_status), ';' order by ord)
                      from metrics.today_header()
                           with ordinality as t(business_id, business_name, sector, role, as_of, freshness_status, ord)$q$);
end $$;
grant execute on function pg_temp.header_rows() to authenticated;

-- AC-21: shape and flags ------------------------------------------------------------
select has_function('metrics', 'today_header', array['uuid'],
  'Function metrics.today_header(uuid) should exist');
select is(
  pg_get_function_result(to_regprocedure('metrics.today_header(uuid)')),
  'TABLE(business_id uuid, business_name text, sector text, role text, as_of timestamp with time zone, freshness_status text)',
  'today_header returns exactly (business_id uuid, business_name text, sector text, role text, as_of timestamptz, freshness_status text)');
select is(
  (select pronargdefaults::int from pg_proc where oid = to_regprocedure('metrics.today_header(uuid)')),
  1, 'p_business_id has a default (callable with no args)');
select isnt_definer('metrics', 'today_header', array['uuid'], 'today_header is security invoker');
select volatility_is('metrics', 'today_header', array['uuid'], 'stable', 'today_header is stable');
select is(
  (select proconfig from pg_proc where oid = to_regprocedure('metrics.today_header(uuid)')),
  array['search_path=""'], 'today_header sets search_path to empty');
select function_privs_are('metrics', 'today_header', array['uuid'], 'authenticated', array['EXECUTE'],
  'authenticated can execute today_header');
select function_privs_are('metrics', 'today_header', array['uuid'], 'anon', array[]::text[],
  'anon cannot execute today_header');
select is(
  (select array_agg(a.grantee::regrole::text order by a.grantee::regrole::text)
     from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
    where p.oid = to_regprocedure('metrics.today_header(uuid)')
      and a.privilege_type = 'EXECUTE' and a.grantee <> p.proowner),
  array['authenticated'],
  'only authenticated (besides the owner) holds EXECUTE: not PUBLIC, not anon');

-- AC-21 values + AC-17 (RPC): owner@nexa.test ------------------------------------------
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
select is(pg_temp.header_rows(),
  'b0000000-0000-4000-8000-000000000001|Nexa Electronics (sample)|electronics|owner|NULL|not_synced',
  'owner: today_header() returns only Nexa, as_of NULL, freshness not_synced');
select is(pg_temp.q($$select count(*) from metrics.today_header('b0000000-0000-4000-8000-000000000002')$$),
  '0', 'owner: today_header(<Other Traders id>) returns 0 rows');
select is(pg_temp.q($$select count(*) from metrics.today_header('b0000000-0000-4000-8000-000000000001')$$),
  '1', 'owner: today_header(<Nexa id>) returns 1 row');
select is(pg_temp.q('select count(*) from metrics.today_header(null)'),
  '1', 'owner: today_header(null) = all own businesses (1)');
reset role;

-- AC-17 (RPC): other@nexa.test ------------------------------------------------------
select pg_temp.login('a0000000-0000-4000-8000-000000000002');
set local role authenticated;
select is(pg_temp.header_rows(),
  'b0000000-0000-4000-8000-000000000002|Other Traders (test)|electronics|owner|NULL|not_synced',
  'other: today_header() returns only Other Traders');
select is(pg_temp.q($$select count(*) from metrics.today_header('b0000000-0000-4000-8000-000000000001')$$),
  '0', 'other: today_header(<Nexa id>) returns 0 rows');
reset role;

-- nomember@nexa.test: 0 rows (S8 path) --------------------------------------------------
select pg_temp.login('a0000000-0000-4000-8000-000000000004');
set local role authenticated;
select is(pg_temp.q('select count(*) from metrics.today_header()'), '0', 'nomember: today_header() returns 0 rows');
reset role;

-- AC-11 (DB part, C1): multi@nexa.test -------------------------------------------------
select is(
  pg_temp.q($$select (select created_at from app.business where id = 'b0000000-0000-4000-8000-000000000002')
                   < (select created_at from app.business where id = 'b0000000-0000-4000-8000-000000000001')$$),
  'true', 'fixture pin: Other Traders was created before Nexa (name order ≠ created order)');
select pg_temp.login('a0000000-0000-4000-8000-000000000003');
set local role authenticated;
select is(pg_temp.q('select count(*) from metrics.today_header()'), '2', 'multi: today_header() returns 2 rows');
select is(pg_temp.q('select business_id from metrics.today_header() limit 1'),
  'b0000000-0000-4000-8000-000000000001',
  'multi: first row is the name-first business Nexa Electronics (sample), not the created-first one (C1)');
select is(pg_temp.header_rows(),
  'b0000000-0000-4000-8000-000000000001|Nexa Electronics (sample)|electronics|accountant|NULL|not_synced;'
  'b0000000-0000-4000-8000-000000000002|Other Traders (test)|electronics|owner|NULL|not_synced',
  'multi: rows ordered by name A→Z, each with the member''s own role');
select is(pg_temp.q($$select count(*) from metrics.today_header('b0000000-0000-4000-8000-000000000002')$$),
  '1', 'multi: today_header(<Other Traders id>) returns that one row');
reset role;

-- AC-19 (RPC): anon cannot execute -------------------------------------------------------
set local role anon;
select throws_ok('select * from metrics.today_header()', '42501', null, 'anon cannot execute metrics.today_header()');
select throws_ok($$select * from metrics.today_header('b0000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'anon cannot execute metrics.today_header(<id>)');
reset role;

select * from finish();
rollback;
