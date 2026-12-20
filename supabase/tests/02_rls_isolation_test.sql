-- Step 4 (01a): tenancy isolation and lock-down of app.business / app.membership.
-- AC-17 (table part): a member sees only their own businesses/memberships.
-- AC-18: authenticated cannot INSERT/UPDATE/DELETE; service_role can.
-- AC-19 (table part): anon cannot select any app table.
-- AC-22: RLS on every app table; no write policy for authenticated;
--        app.is_member is security definer with search_path=''.
--
-- Impersonation: `set local role` + `request.jwt.claims` (auth.uid() reads `sub`).
-- Denials pin SQLSTATE 42501, so a missing table (42P01) cannot pass.
-- pg_temp.q(sql) returns the first value as text or 'ERROR <sqlstate>: …', so a
-- missing table fails an assertion instead of aborting the file. Fixture ids:
--   owner a…01 (Nexa), other a…02 (Other), multi a…03 (both), nomember a…04
--   Nexa b…01, Other Traders b…02
begin;
select plan(40);

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate || ': ' || sqlerrm;
end $$;
-- A1 removes PUBLIC EXECUTE from new functions; the impersonated roles need it.
grant execute on function pg_temp.q(text) to authenticated, anon, service_role;

create function pg_temp.login(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
end $$;

-- Guards --------------------------------------------------------------------
select has_table('app', 'business', 'Table app.business should exist');
select has_table('app', 'membership', 'Table app.membership should exist');

-- AC-17: owner@nexa.test sees only Nexa --------------------------------------
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
select is(pg_temp.q('select string_agg(id::text, '','' order by id) from app.business'),
  'b0000000-0000-4000-8000-000000000001', 'owner: app.business shows only Nexa');
select is(pg_temp.q($$select count(*) from app.business where id = 'b0000000-0000-4000-8000-000000000002'$$),
  '0', 'owner: 0 rows of Other Traders in app.business');
select is(pg_temp.q($$select string_agg(business_id || ':' || user_id, ',' order by business_id, user_id) from app.membership$$),
  'b0000000-0000-4000-8000-000000000001:a0000000-0000-4000-8000-000000000001',
  'owner: app.membership shows only their own row');
select is(pg_temp.q($$select count(*) from app.membership where business_id = 'b0000000-0000-4000-8000-000000000002'$$),
  '0', 'owner: 0 membership rows of Other Traders');
reset role;

-- AC-17: other@nexa.test sees only Other Traders ------------------------------
select pg_temp.login('a0000000-0000-4000-8000-000000000002');
set local role authenticated;
select is(pg_temp.q('select string_agg(id::text, '','' order by id) from app.business'),
  'b0000000-0000-4000-8000-000000000002', 'other: app.business shows only Other Traders');
select is(pg_temp.q($$select string_agg(business_id || ':' || user_id, ',' order by business_id, user_id) from app.membership$$),
  'b0000000-0000-4000-8000-000000000002:a0000000-0000-4000-8000-000000000002',
  'other: app.membership shows only their own row (not multi''s row in the same business)');
reset role;

-- AC-17: multi@nexa.test sees both businesses but only their own memberships ---
select pg_temp.login('a0000000-0000-4000-8000-000000000003');
set local role authenticated;
select is(pg_temp.q('select string_agg(id::text, '','' order by id) from app.business'),
  'b0000000-0000-4000-8000-000000000001,b0000000-0000-4000-8000-000000000002',
  'multi: app.business shows both of their businesses');
select is(pg_temp.q($$select string_agg(business_id || ':' || user_id, ',' order by business_id, user_id) from app.membership$$),
  'b0000000-0000-4000-8000-000000000001:a0000000-0000-4000-8000-000000000003,b0000000-0000-4000-8000-000000000002:a0000000-0000-4000-8000-000000000003',
  'multi: app.membership shows only their own 2 rows');
reset role;

-- AC-17: nomember@nexa.test sees nothing ---------------------------------------
select pg_temp.login('a0000000-0000-4000-8000-000000000004');
set local role authenticated;
select is(pg_temp.q('select count(*) from app.business'), '0', 'nomember: 0 rows in app.business');
select is(pg_temp.q('select count(*) from app.membership'), '0', 'nomember: 0 rows in app.membership');
reset role;

-- AC-18: authenticated cannot write (as owner@nexa.test, on their own business) --
select pg_temp.login('a0000000-0000-4000-8000-000000000001');
set local role authenticated;
select throws_ok(
  $$insert into app.business (id, name, sector, business_type, state_code)
    values ('b0000000-0000-4000-8000-0000000000f1', 'Probe (test)', 'electronics', 'retailer', 'KA')$$,
  '42501', null, 'authenticated cannot INSERT into app.business');
select throws_ok(
  $$update app.business set name = 'Renamed (test)' where id = 'b0000000-0000-4000-8000-000000000001'$$,
  '42501', null, 'authenticated cannot UPDATE app.business (own business)');
select throws_ok(
  $$delete from app.business where id = 'b0000000-0000-4000-8000-000000000001'$$,
  '42501', null, 'authenticated cannot DELETE from app.business (own business)');
select throws_ok(
  $$insert into app.membership (business_id, user_id, role)
    values ('b0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'owner')$$,
  '42501', null, 'authenticated cannot INSERT into app.membership (cannot join another business)');
select throws_ok(
  $$update app.membership set role = 'accountant' where user_id = 'a0000000-0000-4000-8000-000000000001'$$,
  '42501', null, 'authenticated cannot UPDATE app.membership (own row)');
select throws_ok(
  $$delete from app.membership where user_id = 'a0000000-0000-4000-8000-000000000001'$$,
  '42501', null, 'authenticated cannot DELETE from app.membership (own row)');
reset role;

-- AC-18: service_role can write -------------------------------------------------
set local role service_role;
select lives_ok(
  $$insert into app.business (id, name, sector, business_type, state_code)
    values ('b0000000-0000-4000-8000-0000000000f1', 'Probe (test)', 'electronics', 'retailer', 'KA')$$,
  'service_role can INSERT into app.business');
select lives_ok(
  $$update app.business set name = 'Probe renamed (test)' where id = 'b0000000-0000-4000-8000-0000000000f1'$$,
  'service_role can UPDATE app.business');
select lives_ok(
  $$insert into app.membership (business_id, user_id, role)
    values ('b0000000-0000-4000-8000-0000000000f1', 'a0000000-0000-4000-8000-000000000004', 'owner')$$,
  'service_role can INSERT into app.membership');
select lives_ok(
  $$update app.membership set role = 'accountant'
     where business_id = 'b0000000-0000-4000-8000-0000000000f1' and user_id = 'a0000000-0000-4000-8000-000000000004'$$,
  'service_role can UPDATE app.membership');
select lives_ok(
  $$delete from app.membership
     where business_id = 'b0000000-0000-4000-8000-0000000000f1' and user_id = 'a0000000-0000-4000-8000-000000000004'$$,
  'service_role can DELETE from app.membership');
select lives_ok(
  $$delete from app.business where id = 'b0000000-0000-4000-8000-0000000000f1'$$,
  'service_role can DELETE from app.business');
reset role;
select is(pg_temp.q($$select count(*) from app.business where id = 'b0000000-0000-4000-8000-0000000000f1'$$),
  '0', 'service_role writes took effect (probe business inserted, then deleted)');

-- AC-19 (tables): anon cannot read app tables ------------------------------------
set local role anon;
select throws_ok('select * from app.business', '42501', null, 'anon cannot select app.business');
select throws_ok('select * from app.membership', '42501', null, 'anon cannot select app.membership');
reset role;

-- AC-22: RLS and policies ----------------------------------------------------------
select ok(
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'app' and c.relkind in ('r', 'p')) >= 2,
  'schema app has at least the 2 tenancy tables');
select is(
  (select array_agg(c.relname::text order by c.relname) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'app' and c.relkind in ('r', 'p') and not c.relrowsecurity),
  null, 'every table in schema app has RLS enabled');
select is(pg_temp.q($$select relrowsecurity from pg_class where oid = to_regclass('app.business')$$),
  'true', 'app.business has RLS enabled');
select is(pg_temp.q($$select relrowsecurity from pg_class where oid = to_regclass('app.membership')$$),
  'true', 'app.membership has RLS enabled');
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'app' and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
      and (roles && array['authenticated', 'public', 'anon']::name[])),
  0, 'no INSERT/UPDATE/DELETE/ALL policy in app for authenticated, anon or public');
select ok(
  exists (select 1 from pg_policies where schemaname = 'app' and tablename = 'business'
            and cmd = 'SELECT' and roles @> array['authenticated']::name[]),
  'app.business has a SELECT policy for authenticated');
select ok(
  exists (select 1 from pg_policies where schemaname = 'app' and tablename = 'membership'
            and cmd = 'SELECT' and roles @> array['authenticated']::name[]),
  'app.membership has a SELECT policy for authenticated');
select table_privs_are('app', 'business', 'authenticated', array['SELECT'],
  'authenticated holds only SELECT on app.business');
select table_privs_are('app', 'membership', 'authenticated', array['SELECT'],
  'authenticated holds only SELECT on app.membership');

-- AC-22: app.is_member --------------------------------------------------------------
select has_function('app', 'is_member', array['uuid', 'app.member_role[]'],
  'Function app.is_member(uuid, app.member_role[]) should exist');
select is_definer('app', 'is_member', array['uuid', 'app.member_role[]'],
  'app.is_member is security definer');
select is(
  (select proconfig from pg_proc
    where oid = to_regprocedure('app.is_member(uuid, app.member_role[])')),
  array['search_path=""'], 'app.is_member sets search_path to empty');
select function_privs_are('app', 'is_member', array['uuid', 'app.member_role[]'], 'anon', array[]::text[],
  'anon cannot execute app.is_member');

select * from finish();
rollback;
