-- 09 plan step 2 (AC-1 to AC-6): the Tally side of company setup. `scripts/source/company-access.sql` and its rollback,
-- read verbatim from `stub_admin.reader_script`, run on the source stub inside remote transactions of the stub admin that
-- are rolled back, so no role, policy, schema or row outlives this file. Roles are exercised with `set role`, never a login.
-- The production reader starts with B (not on dev's list) and A (the sample, on both lists). C1 to C6 and T are companies
-- made here: C1 is the one being set up, T is C1's twin (same Tally company under another row).
-- Hosted (`app.test_target = 'hosted'`): everything is skipped.
begin;
select plan(92);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

-- First value of p_sql as text, or 'ERROR <sqlstate>'; the message is kept in t13.msg (never printed).
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'ok');
exception when others then
  perform set_config('t13.msg', sqlerrm, true);
  return 'ERROR ' || sqlstate;
end $$;

-- Source access as replica_writer (dblink fence). p_target: 'admin' (one-off) or an open connection name.
create function pg_temp.src(p_target text, p_sql text, p_exec boolean default false) returns text
language plpgsql as $$
declare r text; c text;
begin
  c := case p_target when 'admin' then current_setting('t13.admin_dsn', true) else p_target end;
  set local role replica_writer;
  if p_exec then
    r := replica_dblink.dblink_exec(c, p_sql);
  else
    select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  end if;
  reset role;
  return r;
exception when others then
  perform set_config('t13.msg', sqlerrm, true);
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.open(p_name text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect(p_name, current_setting('t13.admin_dsn', true));
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.close(p_name text) returns text language plpgsql as $$
begin
  set local role replica_writer;
  if p_name = any (coalesce(replica_dblink.dblink_get_connections(), '{}')) then
    begin perform replica_dblink.dblink_exec(p_name, 'rollback'); exception when others then null; end;
    perform replica_dblink.dblink_disconnect(p_name);
  end if;
  reset role;
  return 'closed';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- A stored script's text without its own transaction lines (run inside the caller's transaction).
create function pg_temp.body(p_name text) returns text language sql stable as $$
  select regexp_replace(coalesce(current_setting('t13.' || p_name, true), ''), '^\s*(begin|commit)\s*;\s*$', '', 'gin') $$;


-- Runs one statement and undoes a failure, so the remote transaction goes on. An error reads 'ERROR <sqlstate> <message>'.
create function pg_temp.try(p_sql text, p_exec boolean default false) returns text language plpgsql as $$
declare r text;
begin
  perform pg_temp.src('t13_adm', 'savepoint t', true);
  r := pg_temp.src('t13_adm', p_sql, p_exec);
  if r ~ '^ERROR' then
    r := r || ' ' || coalesce(current_setting('t13.msg', true), '');
    perform pg_temp.src('t13_adm', 'rollback to savepoint t', true);
  end if;
  return r;
end $$;
-- The same as another role.
create function pg_temp.as_role(p_role text, p_sql text, p_exec boolean default false) returns text language plpgsql as $$
declare r text;
begin
  if pg_temp.src('t13_adm', 'set role ' || p_role, true) <> 'SET' then return 'no such role to act as: ' || p_role; end if;
  r := pg_temp.try(p_sql, p_exec);
  perform pg_temp.src('t13_adm', 'reset role', true);
  return r;
end $$;
create function pg_temp.access(p_sql text) returns text language sql as $$ select pg_temp.as_role('aiba_company_access', p_sql) $$;
create function pg_temp.id(p text) returns text language sql immutable as $$
  select '5c000000-0000-4000-8000-0000000000' || p $$;
-- A sync run of company p_id, p_ago before now.
create function pg_temp.sync(p_id text, p_trigger text, p_ago text) returns text language sql as $$
  select pg_temp.src('t13_adm', format('insert into public.sync_runs (company_id, trigger, status, started_at) values (%L, %L, ''running'', clock_timestamp() - %L::interval)',
    p_id, p_trigger, p_ago), true) $$;
create function pg_temp.verify(p_id text, p_since text default '1 minute') returns text language sql as $$
  select pg_temp.access(format('select aiba_access.verify(%L, clock_timestamp() - %L::interval)::text', p_id, p_since)) $$;
create function pg_temp.open_co(p_id text) returns text language sql as $$
  select pg_temp.access(format('select ''done'' from aiba_access.open(%L)', p_id)) $$;
create function pg_temp.close_co(p_id text, p_forget boolean) returns text language sql as $$
  select pg_temp.access(format('select ''done'' from aiba_access.close(%L, %L)', p_id, p_forget)) $$;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t13.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
              where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- What the current role sees: rows and a digest of their ids, per table.
select set_config('t13.seen', $s$
  select concat_ws('|',
    (select count(*) || ':' || md5(coalesce(string_agg(id::text, ',' order by id::text), '')) from public.tally_companies),
    (select count(*) || ':' || md5(coalesce(string_agg(id::text, ',' order by id::text), '')) from public.tally_masters),
    (select count(*) || ':' || md5(coalesce(string_agg(id::text, ',' order by id::text), '')) from public.tally_vouchers),
    (select count(*) || ':' || md5(coalesce(string_agg(id::text, ',' order by id::text), '')) from public.tally_voucher_ledger_entries),
    (select count(*) || ':' || md5(coalesce(string_agg(id::text, ',' order by id::text), '')) from public.tally_voucher_inventory_entries),
    (select count(*) || ':' || md5(coalesce(string_agg(id::text, ',' order by id::text), '')) from public.sync_runs)) $s$, true),
  set_config('t13.companies', $s$ select coalesce(string_agg(right(id::text, 2), ',' order by id), '') from public.tally_companies $s$, true);

-- Setup ------------------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;
-- company-access.sql ends with a read-only list after its commit; that part is checked on its own (t13.list).
select set_config('t13.' || k, coalesce(pg_temp.src('admin', format('select body from stub_admin.reader_script where name = %L', f)), ''), true)
  from (values ('up', 'company-access.sql'), ('down', 'company-access.down.sql'), ('prod', 'tally-reader-prod.sql'),
               ('prod_down', 'tally-reader-prod.down.sql'), ('dev', 'tally-reader.sql')) v(k, f)
 where not pg_temp.hosted();
select set_config('t13.list', substring(current_setting('t13.up') from '\ncommit;\n(.*)$'), true),
       set_config('t13.up', substring(current_setting('t13.up') from '^(.*\ncommit;)\n'), true)
 where not pg_temp.hosted();
create function pg_temp.reader(p_which text, p_ids text, p_sample text default '__SAMPLE_COMPANY_ID__') returns text language sql as $$
  select pg_temp.try(replace(replace(pg_temp.body(p_which), '__SAMPLE_COMPANY_ID__', p_sample), '__COMPANY_IDS__', p_ids), true) $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 13)
  else collect_tap(
    is(pg_temp.open('t13_adm') || pg_temp.src('t13_adm', 'begin', true), 'OKBEGIN', 'admin: remote transaction begun (rolled back at the end)'),
    ok(pg_temp.body('up') <> '' and pg_temp.body('down') <> '' and current_setting('t13.up') ~* 'lock_timeout\s*=\s*''5s'''
         and current_setting('t13.down') ~* 'lock_timeout\s*=\s*''5s''', 'both scripts are stored and wait at most 5 seconds for a lock'),
    is((select count(*) from unnest(array['up', 'down']) k where current_setting('t13.' || k) ~* 'in access exclusive mode nowait;'
         and position('lock table' in current_setting('t13.' || k)) < position('polic' in regexp_replace(current_setting('t13.' || k), '--[^\n]*', '', 'g')))::int, 2,
       'both take every table lock first and without waiting, so a running sync is never cancelled'),
    ok(pg_temp.try(pg_temp.body('up'), true) ~ '^ERROR', 'AC-1 refused while there is no production reader'),
    is(pg_temp.src('t13_adm', $$insert into public.tally_companies (id, name, tally_guid, books_from, last_synced_at)
         select ('5c000000-0000-4000-8000-0000000000' || v.i)::uuid, v.n, v.g, date '2026-04-01', now() - interval '3 hours'
           from (values ('c1', 'Zebra Mobiles (stub)', 'g-c1'), ('c2', 'Zebra Mobiles (stub)', 'g-c1'), ('c3', 'Yak 3 (stub)', 'g-c3'),
                        ('c4', 'Yak 4 (stub)', 'g-c4'), ('c5', 'Yak 5 (stub)', 'g-c5'), ('c6', 'Yak 6 (stub)', 'g-c6'),
                        ('c7', '100%_Yak (stub)', 'g-c7')) v(i, n, g)$$, true),
       'INSERT 0 7', 'setup: seven new companies'),
    is(pg_temp.src('t13_adm', $$insert into public.tally_vouchers (id, company_id, guid, voucher_type, date)
         values ('5e0000c1-0000-4000-8000-000000000001', '5c000000-0000-4000-8000-0000000000c1', 'v-c1', 'Sales', date '2026-12-01')$$, true),
       'INSERT 0 1', 'setup: C1 has a voucher'),
    is(pg_temp.src('t13_adm', $$insert into public.tally_voucher_ledger_entries (voucher_id, line_no, ledger_name, amount)
         values ('5e0000c1-0000-4000-8000-000000000001', 1, 'Cash', 1)$$, true),
       'INSERT 0 1', 'setup: with a line'),
    ok(pg_temp.reader('prod', '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002', '5c000000-0000-4000-8000-000000000001') !~ '^ERROR',
       'setup: production reader for B and the sample A'),
    is(pg_temp.src('t13_adm', 'grant aiba_tally_reader_prod, aiba_tally_reader to tally_stub_admin with set true, inherit false', true), 'GRANT ROLE',
       'admin may act as both readers'),
    ok(set_config('t13.before', pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.seen')), true) !~ 'ERROR', 'AC-1 what the production reader sees before'),
    ok(set_config('t13.dev_before', pg_temp.as_role('aiba_tally_reader', current_setting('t13.seen')), true) !~ 'ERROR', 'AC-1 what the dev reader sees before'),
    ok(pg_temp.try(pg_temp.body('up'), true) !~ '^ERROR', 'AC-1 company-access.sql runs'),
    is(pg_temp.src('t13_adm', 'grant aiba_company_access to tally_stub_admin with set true, inherit false', true), 'GRANT ROLE', 'admin may act as the new login')
  ) end;

-- AC-1, AC-2 --------------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 17)
  else collect_tap(
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.companies')), '01,02', 'AC-1 the production reader still sees A and B only'),
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.seen')), current_setting('t13.before'), 'AC-1 exactly the same rows in all 6 tables'),
    is(pg_temp.as_role('aiba_tally_reader', current_setting('t13.seen')), current_setting('t13.dev_before'), 'AC-1 the dev reader sees exactly the same rows'),
    is(pg_temp.src('t13_adm', $$select string_agg(action || right(company_id::text, 2), ',' order by company_id) from aiba_access.log$$), 'taken_over01,taken_over02',
       'AC-1, AC-5 both take-overs are logged'),
    is(pg_temp.src('t13_adm', $$select count(*) || '|' || count(*) filter (where permissive = 'RESTRICTIVE') || '|' || count(*) filter (where qual ~ '[0-9a-f]{8}-')
         from pg_policies where 'aiba_tally_reader_prod' = any (roles)$$), '12|6|0', 'AC-1 6 permissive and 6 restrictive policies, none naming a company'),
    ok(pg_temp.try(pg_temp.body('up'), true) ~ '^ERROR', 'AC-1 a second run is refused'),
    is(pg_temp.src('t13_adm', $$select string_agg(p.proname || '=' || coalesce(r.rolname, 'PUBLIC'), ',' order by p.proname, r.rolname)
         from pg_proc p cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a left join pg_roles r on r.oid = a.grantee
        where p.pronamespace = 'aiba_access'::regnamespace and a.grantee <> p.proowner$$),
       'close=aiba_company_access,find=aiba_company_access,open=aiba_company_access,open_companies=aiba_tally_reader_prod,verify=aiba_company_access',
       'AC-2 the new login may run find, verify, open and close; the reader only open_companies'),
    is(pg_temp.src('t13_adm', $$select count(*)::text from pg_class c cross join lateral aclexplode(c.relacl) a
         join pg_roles r on r.oid = a.grantee where r.rolname = 'aiba_company_access'$$), '0', 'AC-2 the new login has no right on any table'),
    is(pg_temp.src('t13_adm', $$select concat_ws('|', rolcanlogin, rolsuper, rolinherit, rolbypassrls, rolcreatedb, rolcreaterole, rolreplication, rolconnlimit)
         from pg_roles where rolname = 'aiba_company_access'$$), 't|f|f|f|f|f|f|3', 'AC-2 a plain login, at most 3 connections'),
    is(pg_temp.src('t13_adm', format('select coalesce(string_agg("schema" || ''.'' || "function", '','' order by "function"), ''none'') from (%s) x', rtrim(current_setting('t13.list'), E';\n '))),
       pg_temp.src('t13_adm', $$select coalesce(string_agg('public.' || proname, ',' order by proname), 'none') from pg_proc where pronamespace = 'public'::regnamespace and prosecdef
         and has_function_privilege('aiba_company_access', oid, 'EXECUTE')$$), 'AC-2 the script lists the other functions the login could run'),
    is(pg_temp.src('t13_adm', 'create function public.t13_open() returns int language sql security definer as ''select 1''', true) || '|'
       || (pg_temp.src('t13_adm', format('select string_agg("function", '','') from (%s) x', rtrim(current_setting('t13.list'), E';\n '))) ~ 't13_open')::text
       || '|' || pg_temp.src('t13_adm', 'drop function public.t13_open()', true),
       'CREATE FUNCTION|true|DROP FUNCTION', 'AC-2 a function left open to everyone is on that list'),
    ok(pg_temp.access('select name from public.tally_companies') ~ '^ERROR 42501', 'AC-2 it cannot read the companies'),
    ok(pg_temp.access('select count(*)::text from aiba_access.company') ~ '^ERROR 42501', 'AC-2 it cannot read the list'),
    ok(pg_temp.access('select count(*)::text from aiba_access.log') ~ '^ERROR 42501', 'AC-2 it cannot read the log'),
    ok(pg_temp.as_role('aiba_tally_reader_prod', 'select ''x'' from aiba_access.open(''5c000000-0000-4000-8000-0000000000c1'')') ~ '^ERROR 42501', 'AC-2 the reader cannot open a company'),
    ok(pg_temp.as_role('aiba_tally_reader_prod', 'insert into aiba_access.company (company_id, opened_at) values (''5c000000-0000-4000-8000-0000000000c1'', now())', true) ~ '^ERROR 42501',
       'AC-2 the reader cannot write the list'),
    is(pg_temp.src('t13_adm', $$select string_agg(has_schema_privilege(r, 'aiba_access', 'USAGE')::text, ',') from unnest(array['anon', 'authenticated', 'service_role']) r$$),
       'false,false,false', 'AC-2 the source''s own app users cannot reach the list')
  ) end;

-- Search ------------------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    is(pg_temp.access($$select string_agg(right(company_id::text, 2) || twin::text || is_open::text, ',' order by company_id) from aiba_access.find(' zebra ')$$),
       'c1truefalse,c2truefalse', 'search ignores case and spaces; a company synced twice is marked'),
    is(pg_temp.access($$select count(*)::text from aiba_access.find('stub')$$), '8', 'dev''s five companies are never found'),
    is(pg_temp.access($$select string_agg(right(company_id::text, 2) || is_open::text, ',') from aiba_access.find('other stub')$$), '02true', 'an open company is marked'),
    is(pg_temp.access($$select string_agg(right(company_id::text, 2), ',') from aiba_access.find('%_y')$$), 'c7', '% and _ are ordinary letters'),
    ok(pg_temp.access($$select name from aiba_access.find(' ze ')$$) ~ '^ERROR 22023 .*search_too_short', 'fewer than 3 letters is refused'),
    ok(pg_temp.access($$select name from aiba_access.find(null)$$) ~ '^ERROR 22023 .*search_too_short', 'an empty search is refused')
  ) end;

-- AC-3 --------------------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 16)
  else collect_tap(
    is(pg_temp.verify(pg_temp.id('c1')), 'false', 'AC-3 no run: not verified'),
    is(pg_temp.sync(pg_temp.id('c1'), 'manual', '5 minutes') || pg_temp.verify(pg_temp.id('c1')), 'INSERT 0 1false', 'AC-3 a manual run before the check does not count'),
    is(pg_temp.sync(pg_temp.id('c1'), 'schedule', '10 seconds') || pg_temp.verify(pg_temp.id('c1')), 'INSERT 0 1false', 'AC-3 an automatic run does not count'),
    is(pg_temp.sync(pg_temp.id('c1'), 'initial', '10 seconds') || pg_temp.verify(pg_temp.id('c1')), 'INSERT 0 1false', 'AC-3 a first sync does not count'),
    is(pg_temp.sync(pg_temp.id('c2'), 'manual', '10 seconds') || pg_temp.verify(pg_temp.id('c1')), 'INSERT 0 1false', 'AC-3 another company''s run does not count, not even its twin''s'),
    is(pg_temp.src('t13_adm', $$select count(*)::text from aiba_access.company where company_id = '5c000000-0000-4000-8000-0000000000c1'$$), '0', 'AC-3 a check that did not pass leaves nothing'),
    is(pg_temp.sync(pg_temp.id('c1'), 'manual', '10 seconds') || pg_temp.verify(pg_temp.id('c1')), 'INSERT 0 1true', 'AC-3 a manual run after the check began verifies'),
    ok(pg_temp.verify(pg_temp.id('c1'), '16 minutes') ~ '^ERROR 22023 .*check_expired', 'AC-3 a check older than 15 minutes is refused'),
    ok(pg_temp.verify(pg_temp.id('c1'), '-5 minutes') ~ '^ERROR 22023 .*check_expired', 'AC-3 a check that begins later is refused'),
    ok(pg_temp.access($$select aiba_access.verify('5c000000-0000-4000-8000-0000000000c1', null)::text$$) ~ '^ERROR 22023 .*check_expired', 'AC-3 a check without a start is refused'),
    ok(pg_temp.sync('5c000000-0000-4000-8000-000000000003', 'manual', '10 seconds') || pg_temp.verify('5c000000-0000-4000-8000-000000000003') ~ 'ERROR 42501 .*dev_company',
       'AC-4 a company on dev''s list cannot be verified'),
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.companies')), '01,02', 'AC-3 verifying opens nothing'),
    is(pg_temp.src('t13_adm', $$select count(*)::text from aiba_access.log where action = 'checked' and company_id = '5c000000-0000-4000-8000-0000000000c1'$$), '1',
       'AC-5 repeated checks of one company are logged once an hour, passed or not'),
    is(pg_temp.src('t13_adm', $$insert into aiba_access.log (company_id, action) select gen_random_uuid(), 'checked' from generate_series(1, 10)$$, true), 'INSERT 0 10', 'setup: ten other companies checked today'),
    ok(pg_temp.verify(pg_temp.id('c1')) ~ '^ERROR 54000 .*daily_limit', 'AC-3 an eleventh company in 24 hours cannot be checked'),
    is(pg_temp.src('t13_adm', $$delete from aiba_access.log where company_id not in (select id from public.tally_companies)$$, true), 'DELETE 10', 'setup: undone')
  ) end;

-- AC-4, AC-5 --------------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 26)
  else collect_tap(
    ok(pg_temp.open_co(pg_temp.id('c3')) ~ '^ERROR 42501 .*not_verified', 'AC-4 a company that was never verified cannot be opened'),
    ok(pg_temp.open_co('5c000000-0000-4000-8000-000000000003') ~ '^ERROR 42501 .*dev_company', 'AC-4 nor one on dev''s list'),
    is(pg_temp.src('t13_adm', $$insert into aiba_access.company (company_id, verified_at) values ('5c000000-0000-4000-8000-000000000003', now())$$, true), 'INSERT 0 1', 'setup: a dev company marked verified'),
    ok(pg_temp.open_co('5c000000-0000-4000-8000-000000000003') ~ '^ERROR 42501 .*dev_company', 'AC-4 even then a company on dev''s list does not open'),
    is(pg_temp.src('t13_adm', $$delete from aiba_access.company where company_id = '5c000000-0000-4000-8000-000000000003'$$, true), 'DELETE 1', 'setup: undone'),
    is(pg_temp.open_co(pg_temp.id('c1')), 'done', 'AC-4 a verified company opens'),
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.companies')), '01,02,c1', 'AC-4 the reader sees it at once'),
    is(pg_temp.as_role('aiba_tally_reader_prod', $$select count(*)::text || (select count(*)::text from public.tally_voucher_ledger_entries where voucher_id = v.id)
         from public.tally_vouchers v where v.company_id = '5c000000-0000-4000-8000-0000000000c1' group by v.id$$), '11', 'AC-4 with its vouchers and lines'),
    is(pg_temp.open_co(pg_temp.id('c1')), 'done', 'AC-4 opening an open company changes nothing'),
    is(pg_temp.close_co(pg_temp.id('c1'), false), 'done', 'AC-4 closing after a withdrawal'),
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.companies')), '01,02', 'AC-4 the reader no longer sees it'),
    is(pg_temp.as_role('aiba_tally_reader_prod', $$select count(*)::text from public.tally_voucher_ledger_entries where voucher_id::text like '5e0000c1-%'$$), '0', 'AC-4 nor its lines'),
    is(pg_temp.src('t13_adm', $$update aiba_access.company set verified_at = now() - interval '400 days' where company_id = '5c000000-0000-4000-8000-0000000000c1'$$, true), 'UPDATE 1', 'setup: verified long ago'),
    is(pg_temp.open_co(pg_temp.id('c1')), 'done', 'AC-4 it opens again without a new check (04b AC-6)'),
    is(pg_temp.close_co(pg_temp.id('c1'), true) || pg_temp.close_co(pg_temp.id('c1'), true), 'donedone', 'AC-4 closing after unlinking; a repeat is harmless'),
    ok(pg_temp.open_co(pg_temp.id('c1')) ~ '^ERROR 42501 .*not_verified', 'AC-4 an unlinked company needs a new check'),
    is(pg_temp.sync(pg_temp.id('c1'), 'manual', '1 second') || pg_temp.verify(pg_temp.id('c1')), 'INSERT 0 1true', 'AC-4 which it can pass'),
    is(pg_temp.src('t13_adm', $$update aiba_access.company set verified_at = now() - interval '16 days' where company_id = '5c000000-0000-4000-8000-0000000000c1'$$, true), 'UPDATE 1', 'setup: verified 16 days ago'),
    ok(pg_temp.open_co(pg_temp.id('c1')) ~ '^ERROR 42501 .*not_verified', 'AC-4 a check from 16 days ago no longer opens a company'),
    is((select string_agg(pg_temp.sync(pg_temp.id(c), 'manual', '1 second') || pg_temp.verify(pg_temp.id(c)), ',' order by c) from unnest(array['c3','c4','c5','c6']) c),
       'INSERT 0 1true,INSERT 0 1true,INSERT 0 1true,INSERT 0 1true', 'setup: four more verified'),
    is(pg_temp.open_co(pg_temp.id('c3')) || pg_temp.open_co(pg_temp.id('c4')) || pg_temp.open_co(pg_temp.id('c5')), 'donedonedone', 'AC-4 the third, fourth and fifth opening of the day'),
    ok(pg_temp.open_co(pg_temp.id('c6')) ~ '^ERROR 54000 .*daily_limit', 'AC-4 the sixth in 24 hours is refused'),
    is(pg_temp.src('t13_adm', $$update aiba_access.log set at = at - interval '25 hours' where action = 'opened'$$, true) || pg_temp.open_co(pg_temp.id('c6')), 'UPDATE 5done', 'AC-4 a day later it opens'),
    is(pg_temp.src('t13_adm', $$select string_agg(action, ',' order by id) from aiba_access.log where company_id = '5c000000-0000-4000-8000-0000000000c1'$$),
       'checked,verified,opened,closed,opened,closed,forgotten,verified', 'AC-5 every verification, opening and closing is logged once'),
    is(pg_temp.close_co('5c000000-0000-4000-8000-000000000001', false) || pg_temp.open_co('5c000000-0000-4000-8000-000000000001'), 'donedone', 'AC-4 the taken-over sample company can close and reopen'),
    is(pg_temp.src('t13_adm', $$delete from public.tally_companies where id = '5c000000-0000-4000-8000-0000000000c6'$$, true)
       || pg_temp.src('t13_adm', $$select count(*)::text from aiba_access.log where company_id = '5c000000-0000-4000-8000-0000000000c6'$$), 'DELETE 13', 'AC-5 the log outlives the company')
  ) end;

-- AC-6 and the rollback ----------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 13)
  else collect_tap(
    ok(pg_temp.reader('prod', '5c000000-0000-4000-8000-000000000002') ~ '^ERROR 55000 .*company-access', 'AC-6 tally-reader-prod.sql refuses while the list exists'),
    ok(pg_temp.try(pg_temp.body('prod_down'), true) ~ '^ERROR 55000 .*company-access', 'AC-6 so does its down script'),
    ok(pg_temp.reader('dev', '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-0000000000c3') ~ '^ERROR 22023 .*company is on the production reader list',
       'AC-6 tally-reader.sql refuses a company that is open on the list'),
    is(pg_temp.close_co(pg_temp.id('c3'), false), 'done', 'setup: closed by a withdrawal'),
    ok(pg_temp.reader('dev', '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-0000000000c3') ~ '^ERROR 22023 .*company is on the production reader list',
       'AC-6 and one that is closed but could reopen'),
    ok(pg_temp.reader('dev', '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003') !~ '^ERROR', 'AC-6 it still runs for dev''s own companies, the shared sample included'),
    ok(pg_temp.try(pg_temp.body('down'), true) !~ '^ERROR', 'company-access.down.sql runs'),
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.companies')), '', 'after it the production reader sees nothing'),
    is(pg_temp.src('t13_adm', $$select (select count(*) from pg_roles where rolname = 'aiba_company_access') || '|' || (select count(*) from pg_namespace where nspname = 'aiba_access')$$), '0|0', 'no login and no schema left'),
    ok(pg_temp.reader('prod', '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002', '5c000000-0000-4000-8000-000000000001') !~ '^ERROR', 'tally-reader-prod.sql runs again'),
    is(pg_temp.as_role('aiba_tally_reader_prod', current_setting('t13.companies')), '01,02', 'and the reader sees its companies again'),
    is(pg_temp.close('t13_adm'), 'closed', 'admin: rolled back, session closed'),
    is(pg_temp.src('admin', $$select (select count(*) from pg_roles where rolname in ('aiba_company_access', 'aiba_tally_reader_prod')) || '|' || (select count(*) from pg_namespace where nspname = 'aiba_access')$$), '0|0',
       'nothing outlives this file')
  ) end;
select * from finish();
rollback;
