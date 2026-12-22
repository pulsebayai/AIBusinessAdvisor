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
select plan(89);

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
  'postgres:CREATE,postgres:USAGE,replica_writer:USAGE',
  'schema replica_dblink ACL is exactly postgres USAGE+CREATE and replica_writer USAGE (no PUBLIC, no API role)');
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

select * from finish();
rollback;
