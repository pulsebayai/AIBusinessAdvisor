-- 01c plan step 1 (AC-1 to AC-6): the release SQL scripts, read verbatim from `stub_admin.reader_script`
-- (scripts/db/source-stub.mjs stores `tally-reader-prod.sql`, `tally-reader-prod.down.sql`, `link-business.sql`,
-- `mark-staging.sql` there; pgTAP cannot read repo files).
-- AC-1/2/3/4 run on the source stub inside remote transactions of the stub admin that are rolled back (each
-- script's own `begin;`/`commit;` lines are stripped), so no role, policy or schema outlives this file. The one
-- exception is the AC-3 "changes nothing" probe, which runs the production script verbatim (it must raise and
-- commit nothing) and removes anything it left with the stored down script at the end.
-- Readers are exercised with `set role` in the admin session (the admin created both roles, so it may grant
-- itself membership inside the rolled-back transaction); never with a login.
-- AC-5 runs `link-business.sql` on the advisor DB inside this file's transaction (rolled back); AC-23 runs
-- `setup-production-sample.sql` there after emptying the tenancy tables in the same transaction.
-- AC-6 runs `mark-staging.sql` on the stub (refused while it holds the Tally tables, accepted once emptied in a
-- rolled-back transaction) and asserts its refusal on the advisor DB. AC-16 runs `project-kind.sql` in the same states.
-- Hosted (`app.test_target = 'hosted'`): everything is skipped (never touches Vault, the stub or tenancy rows).
-- Stub companies A/B/C/X/Y = 5c000000-0000-4000-8000-00000000000{1..5}; dev's list is A, C, F, X, Y (B is not on
-- it), so the production reader gets B. 5c…a7 is a synthetic id on no list. Voucher ids of company N start 5e00000N.
begin;
select plan(102);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

-- First value of p_sql as text, or 'ERROR <sqlstate>'; the message is kept in t08.msg (never printed).
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'ok');
exception when others then
  perform set_config('t08.msg', sqlerrm, true);
  return 'ERROR ' || sqlstate;
end $$;

-- Source access as replica_writer (dblink fence). p_target: 'admin' (one-off) or an open connection name.
create function pg_temp.src(p_target text, p_sql text, p_exec boolean default false) returns text
language plpgsql as $$
declare r text; c text;
begin
  c := case p_target when 'admin' then current_setting('t08.admin_dsn', true) else p_target end;
  set local role replica_writer;
  if p_exec then
    r := replica_dblink.dblink_exec(c, p_sql);
  else
    select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  end if;
  reset role;
  return r;
exception when others then
  perform set_config('t08.msg', sqlerrm, true);
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.open(p_name text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect(p_name, current_setting('t08.admin_dsn', true));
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
  select regexp_replace(coalesce(current_setting('t08.' || p_name, true), ''), '^\s*(begin|commit)\s*;\s*$', '', 'gin') $$;

-- The production reader script with a list, run in the open admin transaction.
create function pg_temp.prod(p_ids text) returns text language sql as $$
  select pg_temp.src('t08_adm', replace(pg_temp.body('prod'), '__COMPANY_IDS__', p_ids), true) $$;

-- No error, and the last message (if any) names no id.
create function pg_temp.no_id_in_msg() returns boolean language sql stable as $$
  select coalesce(current_setting('t08.msg', true), '') !~ '5c000000|5e00000|[0-9a-f]{8}-[0-9a-f]{4}-' $$;

-- 01c AC-22: the same with a declared sample company.
create function pg_temp.prod(p_ids text, p_sample text) returns text language sql as $$
  select pg_temp.src('t08_adm', replace(replace(pg_temp.body('prod'), '__SAMPLE_COMPANY_ID__', p_sample), '__COMPANY_IDS__', p_ids), true) $$;

-- link-business.sql with its 6 placeholders filled, run on the advisor DB. A null argument leaves its placeholder.
create function pg_temp.link(p_email text, p_company text, p_name text, p_type text, p_state text, p_version text)
returns text language plpgsql as $$
declare s text := pg_temp.body('link');
begin
  if s = '' then return 'ERROR script missing'; end if;
  if p_email is not null then s := replace(s, '__OWNER_EMAIL__', p_email); end if;
  if p_company is not null then s := replace(s, '__SOURCE_COMPANY_ID__', p_company); end if;
  if p_name is not null then s := replace(s, '__BUSINESS_NAME__', p_name); end if;
  if p_type is not null then s := replace(s, '__BUSINESS_TYPE__', p_type); end if;
  if p_state is not null then s := replace(s, '__STATE_CODE__', p_state); end if;
  if p_version is not null then s := replace(s, '__CONSENT_TEXT_VERSION__', p_version); end if;
  perform set_config('t08.msg', '', true);
  execute s;
  return 'ok';
exception when others then
  perform set_config('t08.msg', sqlerrm, true);
  return 'ERROR ' || sqlstate;
end $$;

-- p_result (already evaluated, so t08.msg is its message), marked when the message names any of p_vals.
create function pg_temp.clean(p_result text, variadic p_vals text[]) returns text language plpgsql stable as $$
begin
  if exists (select from unnest(p_vals) v where position(lower(v) in lower(coalesce(current_setting('t08.msg', true), ''))) > 0) then
    return p_result || ' (message names a value)';
  end if;
  return p_result;
end $$;

-- True when p_result is an error whose message holds p_phrase and names no id.
create function pg_temp.raised(p_result text, p_phrase text) returns boolean language plpgsql stable as $$
begin
  return coalesce(p_result, '') ~ '^ERROR' and position(p_phrase in coalesce(current_setting('t08.msg', true), '')) > 0
     and pg_temp.no_id_in_msg();
end $$;

do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t08.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
              where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- Remote SQL templates ---------------------------------------------------------------------------------------
-- md5 of the policies and grants (tables, columns, schemas, functions of public/auth) as sorted lines; __FILTER__ on x.
select set_config('t08.snapshot_sql', $s$
  select md5(coalesce(string_agg(x, E'\n' order by x), '')) from (
    select format('policy %s.%s %s %s %s to %s using (%s)', schemaname, tablename, policyname, permissive, cmd, roles::text, qual) as x
      from pg_policies where schemaname in ('public', 'auth')
    union all
    select format('table %s %s %s', c.relname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
      cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a left join pg_roles r on r.oid = a.grantee
     where n.nspname = 'public' and c.relkind = 'r'
    union all
    select format('column %s.%s %s %s', c.relname, att.attname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_attribute att join pg_class c on c.oid = att.attrelid join pg_namespace n on n.oid = c.relnamespace
      cross join lateral aclexplode(att.attacl) a left join pg_roles r on r.oid = a.grantee
     where n.nspname = 'public' and att.attacl is not null
    union all
    select format('schema %s %s %s', n.nspname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_namespace n cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
      left join pg_roles r on r.oid = a.grantee where n.nspname in ('public', 'auth')
    union all
    select format('function %s.%s %s %s', n.nspname, p.proname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a left join pg_roles r on r.oid = a.grantee
     where n.nspname in ('public', 'auth')
  ) s where __FILTER__ $s$, true);
select set_config('t08.not_prod', $f$x not like '%aiba_tally_reader_prod%' and x not like '%aiba_prod_reader%'$f$, true);

-- A role's shape: attributes, settings, SET/INHERIT members, schema USAGE, function EXECUTE, column and table grants.
select set_config('t08.role_sql', $s$
  select concat_ws(' | ', r.rolcanlogin, r.rolsuper, r.rolinherit, r.rolbypassrls, r.rolcreatedb, r.rolcreaterole,
           r.rolreplication, r.rolconnlimit,
           (select string_agg(c, ',' order by c) from pg_db_role_setting s cross join unnest(s.setconfig) c
             where s.setrole = r.oid and s.setdatabase = 0),
           (select count(*) from pg_auth_members m where m.roleid = r.oid and (m.set_option or m.inherit_option)),
           has_schema_privilege(r.oid, 'public', 'USAGE'),
           has_function_privilege(r.oid, 'public.portal_member_company_ids()', 'EXECUTE'),
           (select string_agg(c.relname || '.' || a.attname || '=' || x.privilege_type, ',' order by c.relname, a.attname, x.privilege_type)
              from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
              cross join lateral aclexplode(a.attacl) x where n.nspname = 'public' and x.grantee = r.oid),
           (select string_agg(c.relname || '=' || x.privilege_type, ',' order by c.relname, x.privilege_type)
              from pg_class c join pg_namespace n on n.oid = c.relnamespace
              cross join lateral aclexplode(c.relacl) x where n.nspname = 'public' and x.grantee = r.oid))
    from pg_roles r where r.rolname = '__ROLE__' $s$, true);

-- '<matching>/<all>' policies named __NAME__: SELECT, roles = {__ROLE__}, __PERM__, naming every __MUST__ id and no __MUSTNOT__ id.
select set_config('t08.pol_sql', $s$
  select (count(*) filter (where cmd = 'SELECT' and roles = '{__ROLE__}' and permissive = '__PERM__'
            and (select bool_and(position(i in qual) > 0) from unnest('__MUST__'::text[]) i)
            and not (select coalesce(bool_or(position(i in qual) > 0), false) from unnest('__MUSTNOT__'::text[]) i)))::text
         || '/' || count(*)::text
    from pg_policies where schemaname = 'public' and policyname = '__NAME__' $s$, true);

-- Rows of company B per table (> 0 as 1), and rows of any other company per table, as the current role.
select set_config('t08.b_sql', $s$
  select concat_ws('|',
    (select (count(*) > 0)::int from public.tally_companies where id = '5c000000-0000-4000-8000-000000000002'),
    (select (count(*) > 0)::int from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000002'),
    (select (count(*) > 0)::int from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000002'),
    (select (count(*) > 0)::int from public.tally_voucher_ledger_entries where voucher_id::text like '5e000002-%'),
    (select (count(*) > 0)::int from public.tally_voucher_inventory_entries where voucher_id::text like '5e000002-%'),
    (select (count(*) > 0)::int from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000002')) $s$, true);
select set_config('t08.notb_sql', $s$
  select concat_ws('|',
    (select count(*) from public.tally_companies where id <> '5c000000-0000-4000-8000-000000000002'),
    (select count(*) from public.tally_masters where company_id is distinct from '5c000000-0000-4000-8000-000000000002'),
    (select count(*) from public.tally_vouchers where company_id is distinct from '5c000000-0000-4000-8000-000000000002'),
    (select count(*) from public.tally_voucher_ledger_entries where voucher_id::text not like '5e000002-%'),
    (select count(*) from public.tally_voucher_inventory_entries where voucher_id::text not like '5e000002-%'),
    (select count(*) from public.sync_runs where company_id is distinct from '5c000000-0000-4000-8000-000000000002')) $s$, true);

create function pg_temp.pol(p_name text, p_role text, p_perm text, p_must text, p_mustnot text) returns text language sql stable as $$
  select replace(replace(replace(replace(replace(current_setting('t08.pol_sql'), '__MUSTNOT__', p_mustnot), '__MUST__', p_must),
         '__NAME__', p_name), '__ROLE__', p_role), '__PERM__', p_perm) $$;
create function pg_temp.role_sql(p_role text) returns text language sql stable as $$
  select replace(current_setting('t08.role_sql'), '__ROLE__', p_role) $$;
create function pg_temp.snap(p_filter text) returns text language sql stable as $$
  select replace(current_setting('t08.snapshot_sql'), '__FILTER__', p_filter) $$;

-- ============================================================================================================
-- Setup: stub reset, scripts read from the stub, baselines (before any remote transaction locks the tables)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

select set_config('t08.prod', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'tally-reader-prod.sql'$$), ''), true),
       set_config('t08.prod_down', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'tally-reader-prod.down.sql'$$), ''), true),
       set_config('t08.dev', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'tally-reader.sql'$$), ''), true),
       set_config('t08.link', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'link-business.sql'$$), ''), true),
       set_config('t08.sample', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'setup-production-sample.sql'$$), ''), true),
       set_config('t08.mark', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'mark-staging.sql'$$), ''), true),
       set_config('t08.kind', coalesce(pg_temp.src('admin', $$select body from stub_admin.reader_script where name = 'project-kind.sql'$$), ''), true),
       set_config('t08.base_all', pg_temp.src('admin', pg_temp.snap('true')), true),
       set_config('t08.base_notprod', pg_temp.src('admin', pg_temp.snap(current_setting('t08.not_prod'))), true),
       set_config('t08.base_dev_role', pg_temp.src('admin', pg_temp.role_sql('aiba_tally_reader')), true)
 where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 7)
  else collect_tap(
    ok(current_setting('t08.prod') ~ '__COMPANY_IDS__' and current_setting('t08.prod') ~* '^\s*(--[^\n]*\n\s*)*begin;'
         and current_setting('t08.prod') ~* '\mcommit;\s*$' and current_setting('t08.prod') ~* 'lock_timeout\s*=\s*''5s''',
       'AC-1 tally-reader-prod.sql is stored: __COMPANY_IDS__, one transaction (begin … commit), lock_timeout 5s'),
    ok(current_setting('t08.prod_down') ~* '\mcommit;\s*$' and current_setting('t08.prod_down') ~* 'drop role (if exists )?aiba_tally_reader_prod\M',
       'AC-4 tally-reader-prod.down.sql is stored: drops aiba_tally_reader_prod, ends in commit'),
    ok(current_setting('t08.link') ~ '__OWNER_EMAIL__' and current_setting('t08.link') ~ '__SOURCE_COMPANY_ID__'
         and current_setting('t08.link') ~ '__BUSINESS_NAME__' and current_setting('t08.link') ~ '__BUSINESS_TYPE__'
         and current_setting('t08.link') ~ '__STATE_CODE__' and current_setting('t08.link') ~ '__CONSENT_TEXT_VERSION__',
       'AC-5 link-business.sql is stored with its 6 placeholders'),
    ok(current_setting('t08.mark') ~ 'aiba_env_staging', 'AC-6 mark-staging.sql is stored and names aiba_env_staging'),
    ok(current_setting('t08.kind') ~* '^\s*(--[^\n]*\n\s*)*select\M' and current_setting('t08.kind') !~ ';\s*\S',
       'AC-16 project-kind.sql is stored and is one select'),
    is((select count(*) from unnest(array['t08.prod', 't08.dev']) k
         where current_setting(k) ~* 'lock table public\.tally_companies in share row exclusive mode;'
           and position('lock table public.tally_companies' in current_setting(k)) < position('from pg_policies' in current_setting(k)))::int,
       2, 'AC-3 both reader scripts lock tally_companies before reading the other list (two concurrent runs cannot miss each other)'),
    ok(current_setting('t08.base_all') ~ '^[0-9a-f]{32}$' and current_setting('t08.base_notprod') ~ '^[0-9a-f]{32}$'
         and current_setting('t08.base_dev_role') ~ '^t \| ', 'baselines read (dev reader installed, snapshots readable)')
  ) end;

-- ============================================================================================================
-- AC-1, AC-2, AC-3 (production list side of the dev script): both readers installed, in one rolled-back transaction
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 13)
  else collect_tap(
    is(pg_temp.open('t08_adm'), 'OK', 'admin session opened'),
    is(pg_temp.src('t08_adm', 'begin', true), 'BEGIN', 'admin: remote transaction begun (rolled back below)'),
    ok(coalesce(pg_temp.prod('5c000000-0000-4000-8000-000000000002'), 'ERROR null') !~ '^ERROR',
       'AC-1 tally-reader-prod.sql runs for company B'),
    is(pg_temp.src('t08_adm', pg_temp.role_sql('aiba_tally_reader_prod')),
       pg_temp.src('t08_adm', pg_temp.role_sql('aiba_tally_reader')),
       'AC-1 aiba_tally_reader_prod has exactly the attributes, settings, column grants, USAGE and EXECUTE of aiba_tally_reader'),
    is(pg_temp.src('t08_adm', pg_temp.pol('aiba_prod_reader_allow', 'aiba_tally_reader_prod', 'PERMISSIVE',
         '{5c000000-0000-4000-8000-000000000002}', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004,5c000000-0000-4000-8000-000000000005,5c000000-0000-4000-8000-000000000006}')),
       '6/6', 'AC-1 aiba_prod_reader_allow: 6 permissive SELECT policies to aiba_tally_reader_prod naming B only'),
    is(pg_temp.src('t08_adm', pg_temp.pol('aiba_prod_reader_only', 'aiba_tally_reader_prod', 'RESTRICTIVE',
         '{5c000000-0000-4000-8000-000000000002}', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004,5c000000-0000-4000-8000-000000000005,5c000000-0000-4000-8000-000000000006}')),
       '6/6', 'AC-1 aiba_prod_reader_only: 6 restrictive SELECT policies to aiba_tally_reader_prod naming B only'),
    is(pg_temp.src('t08_adm', $$select string_agg(tablename || ':' || policyname || ':' || permissive, ',' order by tablename, policyname)
         from pg_policies where schemaname = 'public' and 'aiba_tally_reader_prod' = any (roles)$$),
       'sync_runs:aiba_prod_reader_allow:PERMISSIVE,sync_runs:aiba_prod_reader_only:RESTRICTIVE,'
       'tally_companies:aiba_prod_reader_allow:PERMISSIVE,tally_companies:aiba_prod_reader_only:RESTRICTIVE,'
       'tally_masters:aiba_prod_reader_allow:PERMISSIVE,tally_masters:aiba_prod_reader_only:RESTRICTIVE,'
       'tally_voucher_inventory_entries:aiba_prod_reader_allow:PERMISSIVE,tally_voucher_inventory_entries:aiba_prod_reader_only:RESTRICTIVE,'
       'tally_voucher_ledger_entries:aiba_prod_reader_allow:PERMISSIVE,tally_voucher_ledger_entries:aiba_prod_reader_only:RESTRICTIVE,'
       'tally_vouchers:aiba_prod_reader_allow:PERMISSIVE,tally_vouchers:aiba_prod_reader_only:RESTRICTIVE',
       'AC-1 the production reader''s policies are exactly allow (permissive) + only (restrictive) on the same 6 tables'),
    is(pg_temp.src('t08_adm', pg_temp.snap(current_setting('t08.not_prod'))),
       current_setting('t08.base_notprod'),
       'AC-2 every other policy and grant (dev''s included) is unchanged by installing the production reader'),
    is(pg_temp.src('t08_adm', pg_temp.role_sql('aiba_tally_reader')), current_setting('t08.base_dev_role'),
       'AC-2 dev''s role, settings and grants are unchanged'),
    is(pg_temp.src('t08_adm', 'grant aiba_tally_reader_prod to tally_stub_admin with set true, inherit false; '
         'grant aiba_tally_reader to tally_stub_admin with set true, inherit false', true),
       'GRANT ROLE', 'admin may SET ROLE to both readers (inside the rolled-back transaction)'),
    is(pg_temp.src('t08_adm', 'set role aiba_tally_reader_prod', true) || pg_temp.src('t08_adm', current_setting('t08.b_sql'))
         || pg_temp.src('t08_adm', current_setting('t08.notb_sql')) || pg_temp.src('t08_adm', 'reset role', true),
       'SET1|1|1|1|1|10|0|0|0|0|0RESET', 'AC-2 the production reader sees B in all 6 tables and no other company'),
    is(pg_temp.src('t08_adm', 'set role aiba_tally_reader', true) || pg_temp.src('t08_adm', current_setting('t08.b_sql'))
         || pg_temp.src('t08_adm', $$select count(*)::text from public.tally_companies where id = '5c000000-0000-4000-8000-000000000001'$$)
         || pg_temp.src('t08_adm', 'reset role', true),
       'SET0|0|0|0|0|01RESET', 'AC-2 the dev reader still sees A and no row of B in any table'),
    is(pg_temp.src('t08_adm', 'savepoint s', true), 'SAVEPOINT', 'admin: savepoint before the dev script re-run')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 2)
  else collect_tap(
    ok(pg_temp.raised(pg_temp.src('t08_adm', replace(pg_temp.body('dev'), '__COMPANY_IDS__',
         '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002'), true), 'company is on the production reader list'),
       'AC-3 tally-reader.sql raises "company is on the production reader list" for B (message names no id)'),
    is(pg_temp.src('t08_adm', 'rollback to savepoint s', true), 'ROLLBACK', 'admin: back to the savepoint')
  ) end;

-- AC-1: re-running replaces only the production list
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    ok(coalesce(pg_temp.prod('5c000000-0000-4000-8000-000000000002,5c000000-0000-4000-8000-0000000000a7'), 'ERROR null') !~ '^ERROR',
       'AC-1 re-run with B and a new id'),
    is(pg_temp.src('t08_adm', pg_temp.pol('aiba_prod_reader_allow', 'aiba_tally_reader_prod', 'PERMISSIVE',
         '{5c000000-0000-4000-8000-000000000002,5c000000-0000-4000-8000-0000000000a7}', '{5c000000-0000-4000-8000-000000000001}')),
       '6/6', 'AC-1 re-run: the allow list is B and the new id'),
    ok(coalesce(pg_temp.prod('5c000000-0000-4000-8000-0000000000a7'), 'ERROR null') !~ '^ERROR', 'AC-1 re-run with the new id only'),
    is(pg_temp.src('t08_adm', pg_temp.pol('aiba_prod_reader_allow', 'aiba_tally_reader_prod', 'PERMISSIVE',
         '{5c000000-0000-4000-8000-0000000000a7}', '{5c000000-0000-4000-8000-000000000002}'))
       || ' ' || pg_temp.src('t08_adm', pg_temp.pol('aiba_prod_reader_only', 'aiba_tally_reader_prod', 'RESTRICTIVE',
         '{5c000000-0000-4000-8000-0000000000a7}', '{5c000000-0000-4000-8000-000000000002}')),
       '6/6 6/6', 'AC-1 re-run replaced both production lists (B gone)'),
    is(pg_temp.src('t08_adm', pg_temp.snap(current_setting('t08.not_prod'))),
       current_setting('t08.base_notprod'),
       'AC-1 re-runs leave dev''s list and every other policy and grant unchanged'),
    is(pg_temp.close('t08_adm'), 'closed', 'admin: transaction rolled back, session closed')
  ) end;

-- AC-1 empty list, AC-3 dev overlap (rolled back)
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 5)
  else collect_tap(
    is(pg_temp.open('t08_adm') || pg_temp.src('t08_adm', 'begin', true), 'OKBEGIN', 'admin: new remote transaction'),
    ok((select r ~ '^ERROR' and r not in ('ERROR 42601', 'ERROR 22P02', 'ERROR 25P02', 'ERROR 08006') and current_setting('t08.prod') <> ''
          from (select coalesce(pg_temp.prod(''), '') r) s),
       'AC-1 an empty list raises (not a syntax error)'),
    is(pg_temp.src('t08_adm', 'rollback; begin', true), 'BEGIN', 'admin: fresh transaction'),
    ok(pg_temp.raised(pg_temp.prod('5c000000-0000-4000-8000-000000000002,5c000000-0000-4000-8000-000000000001'), 'company is on the dev reader list'),
       'AC-3 tally-reader-prod.sql raises "company is on the dev reader list" when any id is on dev''s list (message names no id)'),
    is(pg_temp.close('t08_adm'), 'closed', 'admin: rolled back, session closed')
  ) end;

-- AC-3 "changes nothing": the verbatim script (its own transaction) for A; nothing of the production reader remains
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 2)
  else collect_tap(
    ok(pg_temp.raised(pg_temp.src('admin', replace(current_setting('t08.prod'), '__COMPANY_IDS__', '5c000000-0000-4000-8000-000000000001'), true),
         'company is on the dev reader list'),
       'AC-3 verbatim tally-reader-prod.sql for a dev company raises'),
    is(pg_temp.src('admin', $$select (select count(*) from pg_roles where rolname = 'aiba_tally_reader_prod') || '|'
         || (select count(*) from pg_policies where policyname like 'aiba_prod_reader%')$$), '0|0',
       'AC-3 the refused run changed nothing (no production role, no production policy)')
  ) end;

-- ============================================================================================================
-- AC-4: the production down script removes its own objects only (rolled back)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    is(pg_temp.open('t08_adm') || pg_temp.src('t08_adm', 'begin', true), 'OKBEGIN', 'admin: new remote transaction'),
    ok(coalesce(pg_temp.prod('5c000000-0000-4000-8000-000000000002'), 'ERROR null') !~ '^ERROR', 'AC-4 setup: production reader installed for B'),
    ok(coalesce(pg_temp.src('t08_adm', pg_temp.body('prod_down'), true), 'ERROR null') !~ '^ERROR', 'AC-4 tally-reader-prod.down.sql runs'),
    is(pg_temp.src('t08_adm', pg_temp.snap('true')), current_setting('t08.base_all'),
       'AC-4 after down: every policy and grant equals the stub before the production reader (dev''s intact)'),
    is(pg_temp.src('t08_adm', $$select (select count(*) from pg_roles where rolname = 'aiba_tally_reader_prod') || '|'
         || (select count(*) from pg_policies where policyname like 'aiba_prod_reader%') || '|'
         || (select count(*) from pg_policies where 'aiba_tally_reader' = any (roles))$$)
       || '|' || (pg_temp.src('t08_adm', pg_temp.role_sql('aiba_tally_reader')) = current_setting('t08.base_dev_role'))::text,
       '0|0|12|true', 'AC-4 after down: no production role or policy; dev''s 12 policies and role shape kept'),
    is(pg_temp.close('t08_adm'), 'closed', 'admin: rolled back, session closed')
  ) end;

-- ============================================================================================================
-- AC-6, AC-16: mark-staging.sql and project-kind.sql on the stub: with the Tally tables, emptied (as a new project),
-- with one table, with an account, with app or src_tally; all rolled back. Then on the advisor DB.
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 9)
  else collect_tap(
    is(pg_temp.open('t08_adm') || pg_temp.src('t08_adm', 'begin', true), 'OKBEGIN', 'admin: new remote transaction'),
    is(pg_temp.src('t08_adm', current_setting('t08.kind')), 'other', 'AC-16 the Tally sync database is "other"'),
    is(pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'ERROR 55000', 'AC-6 refused (55000) on the Tally sync database'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public', true), 'CREATE SCHEMA',
       'setup: the stub emptied, like a new project'),
    is(pg_temp.src('t08_adm', current_setting('t08.kind')), 'fresh', 'AC-16 an empty project is "fresh"'),
    ok(coalesce(pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'ERROR null') !~ '^ERROR',
       'AC-6 mark-staging.sql runs on an empty project'),
    is(pg_temp.src('t08_adm', current_setting('t08.kind')), 'fresh', 'AC-16 a marked, still empty project is "fresh"'),
    is(pg_temp.src('t08_adm', $$select concat_ws('|', to_regnamespace('aiba_env_staging') is not null,
         (select count(*) from pg_namespace n cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
           where n.nspname = 'aiba_env_staging'
             and (a.grantee = 0 or a.grantee in (select oid from pg_roles where rolname in ('anon', 'authenticated', 'service_role')))),
         has_schema_privilege('anon', 'aiba_env_staging', 'USAGE, CREATE'),
         has_schema_privilege('authenticated', 'aiba_env_staging', 'USAGE, CREATE'),
         has_schema_privilege('service_role', 'aiba_env_staging', 'USAGE, CREATE'),
         (select count(*) from pg_class where relnamespace = 'aiba_env_staging'::regnamespace)
         + (select count(*) from pg_proc where pronamespace = 'aiba_env_staging'::regnamespace))$$),
       't|0|f|f|f|0', 'AC-6 schema aiba_env_staging exists, empty, no grant to PUBLIC, anon, authenticated, service_role'),
    ok(set_config('t08.mark1', coalesce(pg_temp.src('t08_adm', $$select n.oid::text || ':' || coalesce(n.nspacl::text, '') || ':'
         || (select count(*) from pg_namespace) from pg_namespace n where n.nspname = 'aiba_env_staging'$$), 'none'), true) !~ '^(none|ERROR)',
       'AC-6 marker state recorded')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 2)
  else collect_tap(
    ok(coalesce(pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'ERROR null') !~ '^ERROR',
       'AC-6 running it again on the marked, still empty project succeeds'),
    is(pg_temp.src('t08_adm', $$select n.oid::text || ':' || coalesce(n.nspacl::text, '') || ':'
         || (select count(*) from pg_namespace) from pg_namespace n where n.nspname = 'aiba_env_staging'$$),
       case when current_setting('t08.mark1', true) ~ '^(none|ERROR)' then 'no marker recorded' else current_setting('t08.mark1', true) end,
       'AC-6 the second run changed nothing (same schema, same ACL, no new schema)')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 11)
  else collect_tap(
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create table public.t (id int)', true) || '|' || pg_temp.src('t08_adm', current_setting('t08.kind'))
       || '|' || pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'CREATE TABLE|other|ERROR 55000',
       'AC-6, AC-16 one table in public: "other", marking refused'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create schema shop; create table shop.t (id int)', true) || '|' || pg_temp.src('t08_adm', current_setting('t08.kind'))
       || '|' || pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'CREATE TABLE|other|ERROR 55000',
       'AC-6, AC-16 one table in an unknown schema: "other", marking refused'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create schema if not exists auth; create table if not exists auth.users (id uuid); insert into auth.users (id) values (gen_random_uuid())', true)
       || '|' || pg_temp.src('t08_adm', current_setting('t08.kind')) || '|' || pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'INSERT 0 1|other|ERROR 55000',
       'AC-6, AC-16 an account in auth.users: "other", marking refused'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create schema if not exists storage; create table storage.buckets (id int); insert into storage.buckets values (1)', true)
       || '|' || pg_temp.src('t08_adm', current_setting('t08.kind')) || '|' || pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'INSERT 0 1|other|ERROR 55000',
       'AC-6, AC-16 a row in storage.buckets: "other", marking refused'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create schema if not exists cron; create table cron.job (id int); insert into cron.job values (1)', true)
       || '|' || pg_temp.src('t08_adm', current_setting('t08.kind')) || '|' || pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'INSERT 0 1|other|ERROR 55000',
       'AC-6, AC-16 a row in cron.job: "other", marking refused'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create schema src_tally', true), 'CREATE SCHEMA', 'setup: a project with src_tally only'),
    is(pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'ERROR 55000', 'AC-6 refused (55000) when src_tally exists'),
    is(pg_temp.src('t08_adm', 'rollback; begin; drop schema public, stub_admin cascade; create schema public; create schema app', true), 'CREATE SCHEMA', 'setup: a project with app only'),
    is(pg_temp.src('t08_adm', pg_temp.body('mark'), true), 'ERROR 55000', 'AC-6 refused (55000) when app exists'),
    is(pg_temp.close('t08_adm'), 'closed', 'admin: rolled back, session closed'),
    is(pg_temp.src('admin', $$select (to_regnamespace('aiba_env_staging') is null)::text$$), 'true', 'the stub has no marker afterwards')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never runs a release script', 2)
  else collect_tap(is(pg_temp.q(current_setting('t08.kind')), 'advisor', 'AC-16 the advisor database is "advisor"'),
       is(pg_temp.q(pg_temp.body('mark')) || '|' || (to_regnamespace('aiba_env_staging') is null)::text, 'ERROR 55000|true',
          'AC-6 refused (55000) on the advisor DB (app and src_tally exist); no marker created')) end;

-- ============================================================================================================
-- AC-5: link-business.sql on the advisor DB (this file's transaction is rolled back)
-- Owner = fixture user owner@nexa.test (a…01). Companies 5c…b1 (new), 5c…b2 (given an active link below).
-- ============================================================================================================
select set_config('t08.biz_count', (select count(*)::text from app.business), true) where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.q($$with l as (insert into app.source_link (business_id, source_system, source_company_id, sector)
        values ('b0000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-0000000000b2', 'electronics') returning 1)
      select count(*)::text from l$$), '1', 'setup: company 5c…b2 already has an active link') end;

-- the script runs on a marked staging database only: a real owner gives consent in the app (setup-business.sql)
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else collect_tap(
    ok(pg_temp.raised(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers (test)', 'retailer', 'KA', 'pilot-consent-1'),
         'staging only'), 'AC-5 refused on a database without the staging marker (dev, production)')
  ) end;
do $$ begin if not pg_temp.hosted() then create schema aiba_env_staging; end if; end $$;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 8)
  else collect_tap(
    is(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers (test)', 'retailer', 'KA', null),
       'ERROR 22023', 'AC-5 a placeholder left (__CONSENT_TEXT_VERSION__) raises 22023'),
    is(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', null, 'retailer', 'KA', 'pilot-consent-1'),
       'ERROR 22023', 'AC-5 a placeholder left (__BUSINESS_NAME__) raises 22023'),
    is(pg_temp.clean(pg_temp.link('nobody-08@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers (test)', 'retailer', 'KA', 'pilot-consent-1'),
         'nobody-08@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers'), 'ERROR P0002',
       'AC-5 an unknown owner raises P0002; the message names no email, company or business name'),
    is(pg_temp.clean(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b2', 'Pilot Computers (test)', 'retailer', 'KA', 'pilot-consent-1'),
         'owner@nexa.test', '5c000000-0000-4000-8000-0000000000b2', 'Pilot Computers'), 'ERROR 23505',
       'AC-5 a company with an active link raises 23505; the message names no email, company or business name'),
    is(pg_temp.clean(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers (test)', 'retailer', 'KA', 'dev-sample-2'),
         'owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers'), 'ERROR 22023',
       'AC-5 a consent version starting dev- raises 22023'),
    is(pg_temp.clean(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot sample shop (test)', 'retailer', 'KA', 'pilot-consent-1'),
         'owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot sample shop'), 'ERROR 22023',
       'AC-5 a business name containing "sample" raises 22023; the message names no email, company or name'),
    is(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Nexa Sample Traders (test)', 'retailer', 'KA', 'pilot-consent-1'),
       'ERROR 22023', 'AC-5 "Sample" in any letter case raises 22023'),
    is((select count(*)::text from app.business), current_setting('t08.biz_count', true), 'AC-5 the refused runs created no business')
  ) end;

-- a separate statement, so the checks below see its rows
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers (test)', 'distributor', 'MH', 'pilot-consent-1'),
       'ok', 'AC-5 a filled-in script runs') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 5)
  else collect_tap(
    is((select string_agg(concat_ws('|', b.sector, b.is_sample, b.business_type, b.state_code), ',') from app.business b
         where b.name = 'Pilot Computers (test)'), 'electronics|f|distributor|MH',
       'AC-5 one business: sector electronics, is_sample false, given type and state'),
    is((select string_agg(m.user_id::text || '|' || m.role, ',') from app.membership m join app.business b on b.id = m.business_id
         where b.name = 'Pilot Computers (test)'), 'a0000000-0000-4000-8000-000000000001|owner', 'AC-5 one owner membership'),
    is((select string_agg(concat_ws('|', l.source_system, l.source_company_id, l.sector, l.unlinked_at is null), ',') from app.source_link l
         join app.business b on b.id = l.business_id where b.name = 'Pilot Computers (test)'),
       'tally|5c000000-0000-4000-8000-0000000000b1|electronics|t', 'AC-5 one active tally link for the company'),
    is((select string_agg(concat_ws('|', c.source_system, c.consent_text_version, c.granted_by, c.revoked_at is null), ',') from app.source_consent c
         join app.business b on b.id = c.business_id where b.name = 'Pilot Computers (test)'),
       'tally|pilot-consent-1|a0000000-0000-4000-8000-000000000001|t', 'AC-5 one open consent with the given version, granted by the owner'),
    is(pg_temp.link('owner@nexa.test', '5c000000-0000-4000-8000-0000000000b1', 'Pilot Computers Two (test)', 'retailer', 'KA', 'pilot-consent-1'),
       'ERROR 23505', 'AC-5 linking the same company again raises 23505')
  ) end;

-- ============================================================================================================
-- Cleanup: anything a broken production script committed is removed with its own down script; stub reset
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 2)
  else collect_tap(
    is((case when pg_temp.src('admin', $$select count(*)::text from pg_roles where rolname = 'aiba_tally_reader_prod'$$) = '0' then 'clean'
             else coalesce(pg_temp.src('admin', current_setting('t08.prod_down'), true), 'ERROR null') end)
       || '|' || pg_temp.src('admin', $$select count(*)::text from pg_roles where rolname = 'aiba_tally_reader_prod'$$),
       'clean|0', 'no production reader role is left in the cluster'),
    is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end')
  ) end;

-- ============================================================================================================
-- AC-22: the synthetic sample company may be on both readers' lists; no other company may (rolled back)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 9)
  else collect_tap(
    is(pg_temp.open('t08_adm') || pg_temp.src('t08_adm', 'begin', true), 'OKBEGIN', 'AC-22 admin: new remote transaction'),
    ok(coalesce(pg_temp.prod('5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002', '5c000000-0000-4000-8000-000000000001'), 'ERROR null') !~ '^ERROR',
       'AC-22 tally-reader-prod.sql accepts dev''s company A when it is named as the sample, beside B'),
    is(pg_temp.src('t08_adm', pg_temp.pol('aiba_prod_reader_only', 'aiba_tally_reader_prod', 'RESTRICTIVE',
         '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002}', '{5c000000-0000-4000-8000-000000000003}')),
       '6/6', 'AC-22 the production reader sees A and B only'),
    ok(coalesce(pg_temp.src('t08_adm', replace(pg_temp.body('dev'), '__COMPANY_IDS__', '5c000000-0000-4000-8000-000000000001'), true), 'ERROR null') !~ '^ERROR',
       'AC-22 dev''s script still runs for A, which was on dev''s list already'),
    is(pg_temp.src('t08_adm', 'savepoint s', true), 'SAVEPOINT', 'AC-22 savepoint'),
    ok(pg_temp.raised(pg_temp.src('t08_adm', replace(pg_temp.body('dev'), '__COMPANY_IDS__',
         '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002'), true), 'company is on the production reader list'),
       'AC-22 dev''s script still refuses B, which is on the production list only'),
    is(pg_temp.close('t08_adm') || pg_temp.open('t08_adm') || pg_temp.src('t08_adm', 'begin', true), 'closedOKBEGIN', 'AC-22 fresh transaction'),
    ok(pg_temp.raised(pg_temp.prod('5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003', '5c000000-0000-4000-8000-000000000001'), 'company is on the dev reader list'),
       'AC-22 a second dev company is refused, although the sample is named'),
    is(pg_temp.close('t08_adm'), 'closed', 'AC-22 admin: rolled back, session closed')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 2)
  else collect_tap(
    ok(pg_temp.open('t08_adm') = 'OK' and pg_temp.src('t08_adm', 'begin', true) = 'BEGIN'
         and pg_temp.raised(pg_temp.prod('5c000000-0000-4000-8000-000000000002', '5c000000-0000-4000-8000-000000000002'), 'the sample company is not on the dev reader list'),
       'AC-22 a company that dev does not hold (a real one) cannot be named as the sample'),
    is(pg_temp.close('t08_adm'), 'closed', 'AC-22 admin: session closed')
  ) end;

-- ============================================================================================================
-- AC-23: setup-production-sample.sql on the advisor DB (this file's transaction is rolled back)
-- ============================================================================================================
create function pg_temp.sample(p_email text, p_company text) returns text language plpgsql as $$
begin
  execute replace(replace(pg_temp.body('sample'), '__OWNER_EMAIL__', coalesce(p_email, '__OWNER_EMAIL__')),
                  '__SAMPLE_COMPANY_ID__', coalesce(p_company, '__SAMPLE_COMPANY_ID__'));
  return 'ok';
exception when others then
  perform set_config('t08.msg', sqlerrm, true);
  return 'ERROR ' || sqlstate;
end $$;

select case when pg_temp.hosted() then skip('hosted: never writes tenancy rows', 1)
  else collect_tap(
    ok(pg_temp.raised(pg_temp.sample('owner@nexa.test', '5c000000-0000-4000-8000-0000000000c1'), 'already holds a business'),
       'AC-23 refused where any business exists, so never beside a real one')
  ) end;

-- an empty advisor database, as production is before its first business (rolled back with the file)
do $$ begin if not pg_temp.hosted() then truncate app.business cascade; end if; end $$;

select case when pg_temp.hosted() then skip('hosted: never writes tenancy rows', 6)
  else collect_tap(
    is(pg_temp.sample(null, '5c000000-0000-4000-8000-0000000000c1'), 'ERROR 22023', 'AC-23 a placeholder left raises 22023'),
    is(pg_temp.sample('nobody-08@nexa.test', '5c000000-0000-4000-8000-0000000000c1'), 'ERROR P0002', 'AC-23 an unknown owner raises P0002'),
    is(pg_temp.q('select count(*) from app.business'), '0', 'AC-23 the refused runs created nothing'),
    is(pg_temp.sample('Owner@nexa.test', '5c000000-0000-4000-8000-0000000000c1'), 'ok', 'AC-23 runs for the first business'),
    is(pg_temp.q($$select string_agg(concat_ws('|', b.name, b.is_sample, b.sector, m.role, u.email, l.source_company_id, l.unlinked_at is null, c.consent_text_version, c.revoked_at is null), ',')
          from app.business b join app.membership m on m.business_id = b.id join auth.users u on u.id = m.user_id
          join app.source_link l on l.business_id = b.id join app.source_consent c on c.business_id = b.id$$),
       'Nexa live sample|t|electronics|owner|owner@nexa.test|5c000000-0000-4000-8000-0000000000c1|t|sample-setup-1|t',
       'AC-23 one business, marked as sample, with its owner, link and a consent version that no real owner ever gets'),
    ok(pg_temp.raised(pg_temp.sample('owner@nexa.test', '5c000000-0000-4000-8000-0000000000c2'), 'already holds a business'), 'AC-23 a second run is refused')
  ) end;

select * from finish();
rollback;
