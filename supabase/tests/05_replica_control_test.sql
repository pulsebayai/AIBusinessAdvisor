-- 02 plan step 7 (M5, table part): shape and privileges of the src_tally landing tables and the dblink fence.
-- Step 8 appends the function part (AC-10, 12, 13, AC-14 functions + 3 cron jobs) as an additive block, with
-- the stub reset first and last; this part touches neither the stub nor Vault, so it has no reset.
-- Existence: the 8 M5 tables (design/m5-src_tally_tables.sql) with their primary keys, the 2 history indexes,
--       and 6 foreign keys, all `on delete cascade` (lines keyed by voucher guid, not the source line id);
--       `batch_id` not null on the 6 data tables.
-- AC-14 (tables) every src_tally table has RLS on, exactly one policy `replica_writer_all` (ALL, to
--       replica_writer, using/check true), replica_writer holds SELECT/INSERT/UPDATE/DELETE, and anon,
--       authenticated and service_role hold no privilege at all (exact empty lists).
-- AC-14 (A1) extension dblink lives in schema `replica_dblink`, owned by postgres, whose ACL is exactly
--       {postgres USAGE, postgres CREATE, replica_writer USAGE}; replica_writer can call
--       `replica_dblink.dblink_get_connections()` and cannot execute or run `dblink_connect_u` (42501).
--       Never asserted (A1): the PUBLIC EXECUTE on dblink's other functions; the fence is schema USAGE.
-- AC-15 (structure) the replica has none of narration, user_id, connection_id, last_error, cost_allocations,
--       batch_allocations: hasnt_column × 6 on the tables that would carry them, plus a schema-wide scan.
--       hasnt_column is vacuously true while a table is missing, so the has_table guards above it are the
--       red before M5, and the scan requires src_tally to have columns at all.
-- Hosted dev (`app.test_target = 'hosted'`): everything here is structure or privilege, so it all runs there.
-- Helpers return the first value as text or 'ERROR <sqlstate>', so a missing object fails its own assertion.
begin;
select plan(125);

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.as_role(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- '<policy> <cmd> <roles> <using> <check>' for every policy on a src_tally table, ';'-joined.
create function pg_temp.policies(p_table text) returns text language sql stable as $$
  select coalesce(string_agg(format('%s %s %s %s %s', policyname, cmd, roles::text, qual, with_check), ';'
                             order by policyname), 'none')
    from pg_policies where schemaname = 'src_tally' and tablename = p_table $$;

-- ============================================================================================================
-- M5 objects exist
-- ============================================================================================================
select has_table('src_tally', 'replica_run', 'Table src_tally.replica_run should exist');
select has_table('src_tally', 'replica_company_run', 'Table src_tally.replica_company_run should exist');
select has_table('src_tally', 'company', 'Table src_tally.company should exist');
select has_table('src_tally', 'master', 'Table src_tally.master should exist');
select has_table('src_tally', 'voucher', 'Table src_tally.voucher should exist');
select has_table('src_tally', 'voucher_ledger_line', 'Table src_tally.voucher_ledger_line should exist');
select has_table('src_tally', 'voucher_inventory_line', 'Table src_tally.voucher_inventory_line should exist');
select has_table('src_tally', 'sync_run', 'Table src_tally.sync_run should exist');

select col_is_pk('src_tally', 'replica_run', array['id'], 'replica_run PK (id)');
select col_is_pk('src_tally', 'replica_company_run', array['run_id', 'link_id'], 'replica_company_run PK (run_id, link_id)');
select col_is_pk('src_tally', 'company', array['source_company_id'], 'company PK (source_company_id)');
select col_is_pk('src_tally', 'master', array['source_company_id', 'guid'], 'master PK (source_company_id, guid)');
select col_is_pk('src_tally', 'voucher', array['source_company_id', 'guid'], 'voucher PK (source_company_id, guid)');
select col_is_pk('src_tally', 'voucher_ledger_line', array['source_company_id', 'voucher_guid', 'line_no'],
  'voucher_ledger_line PK (source_company_id, voucher_guid, line_no): keyed by voucher guid');
select col_is_pk('src_tally', 'voucher_inventory_line', array['source_company_id', 'voucher_guid', 'line_no'],
  'voucher_inventory_line PK (source_company_id, voucher_guid, line_no): keyed by voucher guid');
select col_is_pk('src_tally', 'sync_run', array['source_id'], 'sync_run PK (source_id)');

select has_index('src_tally', 'replica_company_run', 'replica_company_run_company_idx',
  array['source_company_id', 'finished_at'], 'index replica_company_run (source_company_id, finished_at)');
select has_index('src_tally', 'sync_run', 'sync_run_company_idx',
  array['source_company_id', 'finished_at'], 'index sync_run (source_company_id, finished_at)');

select fk_ok('src_tally', 'voucher_ledger_line', array['source_company_id', 'voucher_guid'],
             'src_tally', 'voucher', array['source_company_id', 'guid'],
  'ledger lines reference their voucher by (source_company_id, guid)');
select fk_ok('src_tally', 'voucher_inventory_line', array['source_company_id', 'voucher_guid'],
             'src_tally', 'voucher', array['source_company_id', 'guid'],
  'inventory lines reference their voucher by (source_company_id, guid)');
select is(pg_temp.q($$
  select string_agg(format('%s>%s:%s', c.conrelid::regclass, c.confrelid::regclass, c.confdeltype), ','
                    order by c.conrelid::regclass::text)
    from pg_constraint c join pg_namespace n on n.oid = c.connamespace
   where n.nspname = 'src_tally' and c.contype = 'f'$$),
  'src_tally.master>src_tally.company:c,'
  'src_tally.replica_company_run>src_tally.replica_run:c,'
  'src_tally.sync_run>src_tally.company:c,'
  'src_tally.voucher>src_tally.company:c,'
  'src_tally.voucher_inventory_line>src_tally.voucher:c,'
  'src_tally.voucher_ledger_line>src_tally.voucher:c',
  'exactly 6 foreign keys in src_tally, all on delete cascade (run history has none to links)');

select col_not_null('src_tally', 'company', 'batch_id', 'company.batch_id is not null');
select col_not_null('src_tally', 'master', 'batch_id', 'master.batch_id is not null');
select col_not_null('src_tally', 'voucher', 'batch_id', 'voucher.batch_id is not null');
select col_not_null('src_tally', 'voucher_ledger_line', 'batch_id', 'voucher_ledger_line.batch_id is not null');
select col_not_null('src_tally', 'voucher_inventory_line', 'batch_id', 'voucher_inventory_line.batch_id is not null');
select col_not_null('src_tally', 'sync_run', 'batch_id', 'sync_run.batch_id is not null');

-- ============================================================================================================
-- AC-14: RLS on, one writer policy, writer privileges, no API-role privilege (per table)
-- ============================================================================================================
select is(pg_temp.q(format($$select relrowsecurity::text from pg_class where oid = to_regclass('src_tally.%I')$$, t)),
          'true', format('src_tally.%s has row level security enabled', t))
  from unnest(array['replica_run', 'replica_company_run', 'company', 'master', 'voucher', 'voucher_ledger_line',
                    'voucher_inventory_line', 'sync_run']) with ordinality u(t, o) order by o;

select is(pg_temp.policies(t), 'replica_writer_all ALL {replica_writer} true true',
          format('src_tally.%s has exactly one policy: replica_writer_all, ALL, to replica_writer', t))
  from unnest(array['replica_run', 'replica_company_run', 'company', 'master', 'voucher', 'voucher_ledger_line',
                    'voucher_inventory_line', 'sync_run']) with ordinality u(t, o) order by o;

select table_privs_are('src_tally', t, 'replica_writer', array['DELETE', 'INSERT', 'SELECT', 'UPDATE'],
                       format('replica_writer has SELECT, INSERT, UPDATE, DELETE on src_tally.%s', t))
  from unnest(array['replica_run', 'replica_company_run', 'company', 'master', 'voucher', 'voucher_ledger_line',
                    'voucher_inventory_line', 'sync_run']) with ordinality u(t, o) order by o;

select table_privs_are('src_tally', t, r, array[]::text[], format('%s has no privilege on src_tally.%s', r, t))
  from unnest(array['replica_run', 'replica_company_run', 'company', 'master', 'voucher', 'voucher_ledger_line',
                    'voucher_inventory_line', 'sync_run']) with ordinality u(t, o)
 cross join unnest(array['anon', 'authenticated', 'service_role']) with ordinality v(r, p)
 order by o, p;

-- ============================================================================================================
-- AC-14 (A1): the dblink fence
-- ============================================================================================================
select is(pg_temp.q($$select extnamespace::regnamespace::text from pg_extension where extname = 'dblink'$$),
  'replica_dblink', 'extension dblink is installed in schema replica_dblink');
select is(pg_temp.q($$select nspowner::regrole::text from pg_namespace where nspname = 'replica_dblink'$$),
  'postgres', 'schema replica_dblink is owned by postgres');
select is(pg_temp.q($$
  select string_agg(coalesce(r.rolname, 'PUBLIC') || ':' || a.privilege_type, ','
                    order by coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
    from pg_namespace n cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
    left join pg_roles r on r.oid = a.grantee
   where n.nspname = 'replica_dblink'$$),
  'access_admin:USAGE,postgres:CREATE,postgres:USAGE,replica_writer:USAGE',
  'schema replica_dblink ACL is exactly postgres USAGE+CREATE and USAGE for replica_writer and access_admin (09) (no PUBLIC, no API role)');
select is(pg_temp.as_role('replica_writer', $$select 'ok' from (select replica_dblink.dblink_get_connections()) s$$),
  'ok', 'replica_writer can call replica_dblink.dblink_get_connections()');
select is(pg_temp.q($$select has_function_privilege('replica_writer',
    'replica_dblink.dblink_connect_u(text)', 'EXECUTE')::text
  || '/' || has_function_privilege('replica_writer', 'replica_dblink.dblink_connect_u(text, text)', 'EXECUTE')::text$$),
  'false/false', 'replica_writer cannot EXECUTE dblink_connect_u (both overloads)');
-- The connect string is unusable on purpose: with EXECUTE the call would fail with 08001, not 42501.
select is(pg_temp.as_role('replica_writer',
    $$select replica_dblink.dblink_connect_u('t05_u', 'host=invalid.invalid dbname=none connect_timeout=1')$$),
  'ERROR 42501', 'replica_writer running dblink_connect_u raises 42501');
select is(pg_temp.as_role('replica_writer',
    $$select replica_dblink.dblink_connect_u('host=invalid.invalid dbname=none connect_timeout=1')$$),
  'ERROR 42501', 'replica_writer running dblink_connect_u (1-arg) raises 42501');

-- ============================================================================================================
-- AC-15: minimisation (structure)
-- ============================================================================================================
select hasnt_column('src_tally', 'voucher', 'narration', 'src_tally.voucher has no narration');
select hasnt_column('src_tally', 'voucher', 'user_id', 'src_tally.voucher has no user_id');
select hasnt_column('src_tally', 'company', 'connection_id', 'src_tally.company has no connection_id');
select hasnt_column('src_tally', 'company', 'last_error', 'src_tally.company has no last_error');
select hasnt_column('src_tally', 'voucher_ledger_line', 'cost_allocations',
  'src_tally.voucher_ledger_line has no cost_allocations');
select hasnt_column('src_tally', 'voucher_inventory_line', 'batch_allocations',
  'src_tally.voucher_inventory_line has no batch_allocations');
select is(pg_temp.q($$
  select (count(*) > 0 and count(*) filter (where a.attname in ('narration', 'user_id', 'connection_id', 'last_error',
            'cost_allocations', 'batch_allocations')) = 0)::text
    from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'src_tally' and c.relkind in ('r', 'p', 'v', 'm', 'f') and a.attnum > 0 and not a.attisdropped$$),
  'true', 'no src_tally table or view has any of the 6 excluded columns (and src_tally has columns)');

-- ============================================================================================================
-- Step 8 (M6) additive block: the job functions and cron (AC-14), overlap (AC-10), inert by default (AC-13),
-- secrets (AC-12). The stub is reset first and last in this block (the bad-DSN run only fails to log in, but
-- the reset keeps every 05 file independent of the others' leftovers).
-- AC-14 per function: exact arguments (with defaults) and result, `security definer`, `search_path=""`,
--       volatility where specified, owner, and EXECUTE granted to exactly the owner plus the listed roles
--       (no PUBLIC, no API role); `source_dsn` reads only `tally_%` secrets (the `_` is literal). The 3 cron
--       jobs exist, are active, run as postgres in this database and have the exact schedule and command.
-- AC-10 a second advisor session (dblink via `tally_advisor_dsn_ci`) holds the run lock
--       (pg_try_advisory_lock(hashtextextended('aiba.src_tally.run_pull', 0))) ⇒ run_pull returns `skipped`,
--       records a finished `skipped` run with no company rows, and lands nothing; after the unlock it runs.
--       Ordered before any run that takes the lock: this transaction then holds it until the rollback.
-- AC-13 with no Vault secret `tally_source_dsn` (local precondition), `run_pull()` and a missing secret name
--       return `not_configured` and write nothing (run history, company runs, data tables, replica_state),
--       even with an active consented link.
-- AC-12 a wrong-password DSN (Vault secret created in this transaction) ⇒ run_pull does not raise, the company
--       is `failed` with 28P01 or 08001, no dblink connection stays open, and no text of src_tally.* or
--       app.replica_state contains `password`, `host=` or `postgres://`.
-- Hosted: AC-14 runs there (structure); AC-10, 12, 13 never touch Vault, run_pull or the stub there.
-- ============================================================================================================
create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.x(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- p_target 'admin' (one-off connection from the stub admin DSN) or the name of an open dblink connection.
create function pg_temp.src(p_target text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(
    case p_target when 'admin' then current_setting('t05.admin_dsn', true) else p_target end, p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.open_advisor(p_name text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect(p_name, current_setting('t05.advisor_dsn', true));
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.close(p_name text) returns text language plpgsql as $$
begin
  set local role replica_writer;
  if p_name = any (coalesce(replica_dblink.dblink_get_connections(), '{}')) then
    perform replica_dblink.dblink_disconnect(p_name);
  end if;
  reset role;
  return 'closed';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Rows in run history, company runs, the 6 data tables and replica_state: 'runs|company_runs|data|state'.
create function pg_temp.footprint() returns text language sql as $$
  select pg_temp.q($q$select concat_ws('|', (select count(*) from src_tally.replica_run),
      (select count(*) from src_tally.replica_company_run),
      (select count(*) from src_tally.company) + (select count(*) from src_tally.master) + (select count(*) from src_tally.voucher)
        + (select count(*) from src_tally.voucher_ledger_line) + (select count(*) from src_tally.voucher_inventory_line)
        + (select count(*) from src_tally.sync_run),
      (select count(*) from app.replica_state))$q$) $$;

-- One function's shape:
-- '<arguments> -> <result>|<definer|invoker>|<search_path="" set: sp ok|sp missing>|<owner>|<PUBLIC: no PUBLIC|PUBLIC>
--  |<API roles with EXECUTE: api none|api …>|<explicit grantees beyond owner + p_allowed: extra none|extra …>
--  |<effective EXECUTE of postgres and replica_writer: pg t/f rw t/f>'.
-- postgres is a member of replica_writer (M4), so its EXECUTE on replica_writer-owned functions may come from that
-- membership instead of an explicit grant; both readings of "EXECUTE to postgres" pass, nothing else does.
create function pg_temp.fn(p_sig text, p_allowed text[]) returns text language sql as $$
  select pg_temp.q(format($q$select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid),
      case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end,
      p.proowner::regrole::text,
      case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                         where a.grantee = 0 and a.privilege_type = 'EXECUTE') then 'PUBLIC' else 'no PUBLIC' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'),
      'extra ' || coalesce((select string_agg(distinct a.grantee::regrole::text, ',') from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                             where a.privilege_type = 'EXECUTE' and a.grantee <> 0 and a.grantee <> p.proowner
                               and not a.grantee::regrole::text = any (%L::text[])), 'none'),
      'pg ' || has_function_privilege('postgres', p.oid, 'EXECUTE') || ' rw ' || has_function_privilege('replica_writer', p.oid, 'EXECUTE'))
    from pg_proc p where p.oid = to_regprocedure(%L)$q$, p_allowed, p_sig)) $$;

create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

-- Local only: DSNs from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
    perform set_config('t05.advisor_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                     where name = 'tally_advisor_dsn_ci'), ''), true);
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start of the function block') end;

-- AC-14: the 8 functions (also on hosted)
select has_function('src_tally', 'run_pull', array['text', 'text'], 'src_tally.run_pull(text, text) should exist');
select is(pg_temp.fn('src_tally.source_dsn(text)', array['replica_writer']),
  'p_name text -> text|definer|sp ok|postgres|no PUBLIC|api none|extra none|pg true rw true',
  'source_dsn: signature, security definer, search_path '''', owner postgres, EXECUTE replica_writer (+ owner), no PUBLIC or API role');
select is(pg_temp.fn('src_tally.data_keys(text)', array[]::text[]),
  'p_kind text -> text[]|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'data_keys: signature, definer, search_path '''', owner replica_writer, EXECUTE replica_writer only');
select is(pg_temp.fn('src_tally.source_sql(text,uuid,text[])', array[]::text[]),
  'p_kind text, p_company uuid, p_guids text[] DEFAULT NULL::text[] -> text|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'source_sql: signature (p_guids default null), definer, search_path '''', owner and EXECUTE replica_writer');
select is(pg_temp.fn('src_tally.local_hashes(uuid)', array[]::text[]),
  'p_company uuid -> TABLE(kind text, guid text, h text)|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'local_hashes: signature, definer, search_path '''', owner and EXECUTE replica_writer');
select is(pg_temp.fn('src_tally.pull_company(bigint,uuid,text)', array[]::text[]),
  'p_run_id bigint, p_link_id uuid, p_dsn text -> text|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'pull_company: signature, definer, search_path '''', owner and EXECUTE replica_writer');
select is(pg_temp.fn('src_tally.purge(bigint)', array['postgres']),
  'p_run_id bigint -> integer|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'purge: signature, definer, search_path '''', owner replica_writer, EXECUTE replica_writer + postgres');
select is(pg_temp.fn('src_tally.run_pull(text,text)', array['postgres']),
  'p_trigger text DEFAULT ''cron''::text, p_secret_name text DEFAULT ''tally_source_dsn''::text -> text|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'run_pull: signature with defaults, definer, search_path '''', owner replica_writer, EXECUTE postgres (+ owner)');
select is(pg_temp.fn('src_tally.maintain()', array['postgres']),
  ' -> void|definer|sp ok|replica_writer|no PUBLIC|api none|extra none|pg true rw true',
  'maintain: signature, definer, search_path '''', owner replica_writer, EXECUTE postgres (+ owner)');
select is(pg_temp.q($$select string_agg(p.proname || ':' || p.provolatile::text, ',' order by p.proname) from pg_proc p
                     where p.pronamespace = 'src_tally'::regnamespace and p.proname in ('source_dsn', 'data_keys', 'source_sql', 'local_hashes')$$),
  'data_keys:i,local_hashes:s,source_dsn:s,source_sql:i', 'volatility: data_keys and source_sql immutable, source_dsn and local_hashes stable');
select is(pg_temp.q($$select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.pronamespace = 'src_tally'::regnamespace$$),
  'data_keys,local_hashes,maintain,pull_company,purge,run_pull,source_dsn,source_sql', 'src_tally holds exactly the 8 job functions');
select is(pg_temp.q($$select has_schema_privilege('replica_writer', 'src_tally', 'CREATE')::text$$), 'false',
  'replica_writer keeps no CREATE on schema src_tally after taking ownership');
select is(pg_temp.q($$select has_function_privilege('authenticated', 'src_tally.run_pull(text,text)', 'EXECUTE')::text$$) || '|'
          || pg_temp.as_role('authenticated', $$select src_tally.run_pull('test', 'tally_t05_none')$$), 'false|ERROR 42501',
  'authenticated has no EXECUTE on src_tally.run_pull and a call raises 42501');

-- AC-14: cron (also on hosted)
select is(pg_temp.q($$select concat_ws('|', schedule, command, active, username, database = current_database()) from cron.job
                     where jobname = 'aiba-tally-replica-pull'$$),
  '2-59/5 * * * *|select src_tally.run_pull()|t|postgres|t', 'cron aiba-tally-replica-pull: every 5 min from minute 2, exact command, active');
select is(pg_temp.q($$select concat_ws('|', schedule, command, active, username, database = current_database()) from cron.job
                     where jobname = 'aiba-tally-replica-maintain'$$),
  '17 20 * * *|select src_tally.maintain()|t|postgres|t', 'cron aiba-tally-replica-maintain: 20:17 UTC daily, exact command, active');
select is(pg_temp.q($$select concat_ws('|', schedule, command, active, username, database = current_database()) from cron.job
                     where jobname = 'aiba-cron-history-prune'$$),
  '27 20 * * *|delete from cron.job_run_details where end_time < now() - interval ''7 days''|t|postgres|t',
  'cron aiba-cron-history-prune: 20:27 UTC daily, exact command, active');
select is(pg_temp.q($$select count(*)::text || ' ' || coalesce(string_agg(jobname, ',' order by jobname), 'none') from cron.job
                     where jobname in ('aiba-tally-replica-pull', 'aiba-tally-replica-maintain', 'aiba-cron-history-prune')$$),
  '3 aiba-cron-history-prune,aiba-tally-replica-maintain,aiba-tally-replica-pull',
  'the 3 replica cron jobs by name (03 pins its 2 aiba-cdm-* jobs and rejects any other aiba-* job in 06_cdm_shape_test, D3(b))');

-- AC-14: source_dsn reads only tally_% secrets (local: secrets created in this transaction)
select case when pg_temp.hosted() then skip('hosted: never touches Vault', 1)
  else is(pg_temp.x($$select vault.create_secret('t05-probe-value', 'tally_t05_probe');
                      select vault.create_secret('t05-other-value', 'other_t05_probe');
                      select vault.create_secret('t05-like-value', 'tallyxt05_probe')$$), 'ok',
          'setup: 3 probe secrets (tally_t05_probe, other_t05_probe, tallyxt05_probe)') end;
select case when pg_temp.hosted() then skip('hosted: never touches Vault', 1)
  else is(pg_temp.as_role('replica_writer', $$select concat_ws('|', coalesce(src_tally.source_dsn('tally_t05_probe'), 'NULL'),
            coalesce(src_tally.source_dsn('other_t05_probe'), 'NULL'), coalesce(src_tally.source_dsn('tallyxt05_probe'), 'NULL'))$$),
          't05-probe-value|NULL|NULL', 'source_dsn as replica_writer: tally_ secrets only (other names and tallyx… give null)') end;

-- AC-10: overlap
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.open_advisor('t05_lock'), 'OK', 'second advisor session opened') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.src('t05_lock', $$select pg_try_advisory_lock(hashtextextended('aiba.src_tally.run_pull', 0))::text$$), 'true',
          'the second session holds the run lock') end;
do $$ begin
  if not pg_temp.hosted() then perform set_config('t05.foot', pg_temp.footprint(), true); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select src_tally.run_pull('test', 'tally_source_dsn_ci')$$), 'skipped', 'AC-10: run_pull returns skipped') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', r.status, r.trigger, r.finished_at is not null,
                         (select count(*) from src_tally.replica_company_run c where c.run_id = r.id))
                       from src_tally.replica_run r order by r.id desc limit 1$$) || ';' || pg_temp.footprint(),
          'skipped|test|t|0;' || (split_part(pg_temp.must(current_setting('t05.foot', true)), '|', 1)::int + 1)::text || '|'
            || split_part(current_setting('t05.foot', true), '|', 2) || '|' || split_part(current_setting('t05.foot', true), '|', 3)
            || '|' || split_part(current_setting('t05.foot', true), '|', 4),
          'AC-10: one finished skipped run recorded, no company runs, nothing else written') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.src('t05_lock', $$select pg_advisory_unlock(hashtextextended('aiba.src_tally.run_pull', 0))::text$$) || '|'
          || pg_temp.close('t05_lock'), 'true|closed', 'the second session releases the lock and closes') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select src_tally.run_pull('test', 'tally_source_dsn_ci')$$) || '|'
          || pg_temp.q('select status from src_tally.replica_run order by id desc limit 1'),
          'ok|ok', 'AC-10 non-vacuity: with the lock free, the run proceeds (no links: ok)') end;

-- AC-13: inert by default
select case when pg_temp.hosted() then skip('hosted: the dev secret may exist', 1)
  else is(pg_temp.q($$select count(*)::text from vault.secrets where name = 'tally_source_dsn'$$), '0',
          'precondition: no Vault secret tally_source_dsn on the local stack') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('ba000000-0000-4000-8000-000000000001', 'Control Test A (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('da000000-0000-4000-8000-000000000001', 'ba000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('ba000000-0000-4000-8000-000000000001', 'tally', 'test-v1')$$), 'ok',
    'setup: an active, consented link to stub company A') end;
do $$ begin
  if not pg_temp.hosted() then perform set_config('t05.foot', pg_temp.footprint(), true); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q('select src_tally.run_pull()') || ';' || pg_temp.footprint(),
          'not_configured;' || pg_temp.must(current_setting('t05.foot', true)), 'AC-13: run_pull() without the secret: not_configured, writes nothing') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select src_tally.run_pull('cron', 'tally_t05_missing')$$) || ';' || pg_temp.footprint(),
          'not_configured;' || pg_temp.must(current_setting('t05.foot', true)), 'AC-13: a missing secret name: not_configured, writes nothing') end;

-- AC-12: wrong password
do $$ begin
  if not pg_temp.hosted() then
    perform vault.create_secret(regexp_replace(coalesce((select decrypted_secret from vault.decrypted_secrets
                                                          where name = 'tally_source_dsn_ci'), ''),
                                               'password=\S+', 'password=t05-wrong-password'), 'tally_t05_bad_dsn');
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text from vault.decrypted_secrets where name = 'tally_t05_bad_dsn'
                       and decrypted_secret ~ 'password=t05-wrong-password' and decrypted_secret ~ 'host='$$), '1',
          'setup: Vault secret tally_t05_bad_dsn = the reader DSN with a wrong password') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select src_tally.run_pull('test', 'tally_t05_bad_dsn')$$), 'failed', 'AC-12: run_pull does not raise; the run is failed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', status, error_sqlstate in ('08001', '28P01')) from src_tally.replica_company_run
                       where link_id = 'da000000-0000-4000-8000-000000000001' order by run_id desc limit 1$$),
          'failed|t', 'AC-12: the company is failed with SQLSTATE 08001 or 28P01') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.as_role('replica_writer', $$select coalesce(array_length(replica_dblink.dblink_get_connections(), 1), 0)::text$$),
          '0', 'AC-12: no dblink connection left open') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text from (
            select row_to_json(t)::text j from src_tally.replica_run t union all select row_to_json(t)::text from src_tally.replica_company_run t
            union all select row_to_json(t)::text from src_tally.company t union all select row_to_json(t)::text from src_tally.master t
            union all select row_to_json(t)::text from src_tally.voucher t union all select row_to_json(t)::text from src_tally.voucher_ledger_line t
            union all select row_to_json(t)::text from src_tally.voucher_inventory_line t union all select row_to_json(t)::text from src_tally.sync_run t
            union all select row_to_json(t)::text from app.replica_state t) s
          where j ~* '(password|host=|postgres://)'$$) || '|'
          || pg_temp.q($$select count(*)::text from src_tally.replica_company_run where link_id = 'da000000-0000-4000-8000-000000000001'$$),
          '0|1', 'AC-12: no text in src_tally.* or app.replica_state contains password, host= or postgres:// (1 failed row scanned)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;

select * from finish();
rollback;
