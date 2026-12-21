-- Step 4 (01a): the synthetic Nexa fixture (fixtures/nexa/seed.sql) is loaded.
-- AC-24 (FR-7): 4 users, all `.test`; 2 businesses; multi@nexa.test has 2
-- memberships, nomember@nexa.test has 0; name order ≠ created order (pins C1).
--
-- pg_temp.q(sql) runs a query and returns its first value as text, or
-- 'ERROR <sqlstate>: <message>' — so a missing table FAILS an assertion with a
-- readable `have:` instead of aborting the file.
--
-- 01b AC-19: on hosted dev (set in the session: `set app.test_target = 'hosted'`, A10) the assertions that need a
-- database holding ONLY the fixture are skipped with a reason; locally (setting unset) they run
-- unchanged. Dev also holds internal testers (D8), the SES simulator user (D2) and per-run e2e
-- users, and the hosted `db` job runs in parallel with e2e.
begin;
select plan(16);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate || ': ' || sqlerrm;
end $$;

-- Users (auth.users + auth.identities) ------------------------------------
select is(
  (select count(*)::int from auth.users
    where id in ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002',
                 'a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000004')),
  4, 'fixture loads 4 auth.users rows with the fixed ids');
select case when pg_temp.hosted()
  then skip('hosted: dev auth.users also holds testers (D8), the SES simulator user and per-run e2e users', 1)
  else set_eq(
  'select email::text from auth.users',
  array['owner@nexa.test', 'other@nexa.test', 'multi@nexa.test', 'nomember@nexa.test'],
  'auth.users holds exactly the 4 fixture emails') end;
select case when pg_temp.hosted()
  then skip('hosted: dev holds internal testers (D8) and the SES simulator address (D2), not only .test emails', 1)
  else is(
  (select count(*)::int from auth.users where email is null or email not like '%.test'),
  0, 'every auth.users email ends in .test') end;
select case when pg_temp.hosted()
  then skip('hosted: per-run e2e users (e2e-*@nexa.test) exist on dev while e2e runs in parallel', 1)
  else is(
  (select count(*)::int from auth.identities i join auth.users u on u.id = i.user_id
    where i.provider = 'email' and u.email like '%@nexa.test'),
  4, 'each fixture user has an email identity') end;
select case when pg_temp.hosted()
  then skip('hosted: counts every dev user, not only fixture users', 1)
  else is(
  (select count(*)::int from auth.users where phone is not null),
  0, 'no fixture user has a phone number') end;

-- Businesses ----------------------------------------------------------------
select has_table('app', 'business', 'Table app.business should exist');
select has_table('app', 'membership', 'Table app.membership should exist');
select case when pg_temp.hosted()
  then skip('hosted: counts every dev business, not only the fixture ones', 1)
  else is(pg_temp.q('select count(*) from app.business'), '2', 'fixture loads 2 businesses') end;
select is(
  pg_temp.q($$select name || '|' || sector || '|' || business_type || '|' || state_code
              from app.business where id = 'b0000000-0000-4000-8000-000000000001'$$),
  'Nexa Electronics (sample)|electronics|distributor|KA',
  'Nexa Electronics (sample): electronics, distributor, KA (FR-7)');
select is(
  pg_temp.q($$select name from app.business where id = 'b0000000-0000-4000-8000-000000000002'$$),
  'Other Traders (test)', 'second business is "Other Traders (test)"');

-- Memberships ---------------------------------------------------------------
select is(
  pg_temp.q($$select string_agg(business_id || ':' || role, ',' order by business_id)
              from app.membership where user_id = 'a0000000-0000-4000-8000-000000000001'$$),
  'b0000000-0000-4000-8000-000000000001:owner', 'owner@nexa.test owns only Nexa');
select is(
  pg_temp.q($$select string_agg(business_id || ':' || role, ',' order by business_id)
              from app.membership where user_id = 'a0000000-0000-4000-8000-000000000002'$$),
  'b0000000-0000-4000-8000-000000000002:owner', 'other@nexa.test owns only Other Traders');
select is(
  pg_temp.q($$select count(*) from app.membership where user_id = 'a0000000-0000-4000-8000-000000000003'$$),
  '2', 'multi@nexa.test has 2 memberships');
select is(
  pg_temp.q($$select count(*) from app.membership where user_id = 'a0000000-0000-4000-8000-000000000004'$$),
  '0', 'nomember@nexa.test has 0 memberships');

-- C1 pin: name order ≠ created order -----------------------------------------
select case when pg_temp.hosted()
  then skip('hosted: orders every dev business, not only the fixture ones', 1)
  else is(
  pg_temp.q('select id from app.business order by name, created_at, id limit 1'),
  'b0000000-0000-4000-8000-000000000001', 'name-first business (A→Z) is Nexa Electronics (sample)') end;
select case when pg_temp.hosted()
  then skip('hosted: orders every dev business, not only the fixture ones', 1)
  else is(
  pg_temp.q('select id from app.business order by created_at, id limit 1'),
  'b0000000-0000-4000-8000-000000000002', 'created-first business is Other Traders (test), so C1 is pinned') end;

select * from finish();
rollback;
