-- Spike 02 (step 1d): can advisor-core DEV reach the Tally sync source through dblink?
-- Run ONLY on the dev project, by the orchestrator, through the Supabase connector's execute_sql
-- (one multi-statement string; runs as `postgres`, not a superuser). Never on prod or on the source.
--
-- Output: exactly one row, one column `result` (jsonb) holding numbers, booleans, SQLSTATEs, role names
-- and Tally key/type names only. Never an error message (libpq messages name host and user), the DSN,
-- a company id, or a company/party/ledger/item name.
--
-- Leaves nothing behind, and the JSON is still the last result set:
--   1. The DO block does all work inside an inner BEGIN ... EXCEPTION sub-block that always ends by raising
--      the private SQLSTATE ZZ001. That rolls back the sub-transaction: schema `replica_dblink` and
--      `create extension dblink` in it (spec A1; both only if absent), pg_cron (if absent), the two temporary
--      roles, every grant. PL/pgSQL variables are not transactional, so the collected numbers survive the rollback.
--   2. The remote connection is closed inside the sub-block on every path (remote `rollback`, then
--      `dblink_disconnect`) before ZZ001, because after the rollback the dblink functions may no longer exist.
--      The remote side also ends idle sessions after 60 s (reader role setting).
--   3. After the sub-block, the JSON is parked in the session setting `aiba.spike02` (is_local = false, so
--      it survives whether the connector runs the string as one transaction or statement by statement).
--   4. The final SELECT returns it and clears the setting in the same statement, so the pooled session keeps
--      no value. An explicit trailing ROLLBACK is not used: it would become the last (empty) result set.
-- Remote reads use one REPEATABLE READ READ ONLY transaction; the write probes are zero-row inserts
-- (`... where false`), so even a mis-granted role could not change a row.
-- Expected side effects elsewhere: the source's Postgres log records the 5 refused probe statements
-- (permission denied / read-only) under aiba_tally_reader; a wrong password logs an auth failure there.
-- If the connector runs in read-only mode, `create extension` fails: errors.create_extension = 25006.
-- Reading the result (plan step 1): go.G1..G4 as defined there. G4 is the spec A1 schema fence: dblink lives
-- in `replica_dblink` (created here as M4 does), the writer has USAGE and can call it, PUBLIC and the API
-- roles have no USAGE and get 42501 on a call. dblink's own function ACLs keep PUBLIC EXECUTE (owned by
-- supabase_admin; postgres can neither revoke nor grant there), so no per-function revoke or grant is tried.
-- dblink already installed in another schema => m4_would_fail_42710 = true and G4 false (M4 fails loudly).
-- errors.connect: 08001 = unreachable or wrong password, 2F003 = server did not ask for a password.
-- Tested 2026-12-22 on scratch PG 16 (superuser and non-superuser callers, superuser-owned dblink,
-- good / wrong-password / unreachable / trust / missing-secret / no-Vault cases; pg_cron absent there).
-- A1 version re-tested 2026-12-22 on local Supabase (PG 17, supautils, dblink owned by supabase_admin):
-- scratch source DB + real reader script, good / missing-secret / dblink-preexisting cases.

do $spike$
declare
  r      jsonb := jsonb_build_object('spike', '02-dev', 'v', 2);
  err    jsonb := '{}';          -- stage -> SQLSTATE
  stage  text;
  s      text;                   -- schema holding dblink
  fence  constant text := 'replica_dblink';        -- spec A1: the schema M4 creates for dblink
  cn     constant text := 'aiba_spike02';
  wr     constant text := 'aiba_spike02_writer';   -- stands in for replica_writer (nologin, non-owner)
  pr     constant text := 'aiba_spike02_probe';    -- holds PUBLIC privileges only
  dsn    text;
  conn_open boolean := false;
  remote_as text;
  t0     timestamptz;
  n      bigint;
  txt    text;
  rl     text;
  st     text;
  calls  jsonb := '{}';          -- role -> 'ok' | SQLSTATE | 'not_tested' (dblink_get_connections() as that role)
  q_counts text;
  q2     text;
  q3     text;
  ledger_keys text[] := array['PARENT','OPENINGBALANCE','CLOSINGBALANCE','ISBILLWISEON','BILLCREDITPERIOD','PARTYGSTIN'];
  stock_keys  text[] := array['PARENT','BASEUNITS','OPENINGBALANCE','OPENINGRATE','OPENINGVALUE','CLOSINGBALANCE',
                              'CLOSINGVALUE','HSNDETAILS.LIST','GSTDETAILS.LIST','COSTINGMETHOD','VALUATIONMETHOD'];
begin
  begin  -- sub-transaction: always rolled back by ZZ001 at the end
    -- L1 local facts
    r := r || jsonb_build_object(
      'local_is_superuser', (select rolsuper from pg_roles where rolname = current_user),
      'pg_version_num', current_setting('server_version_num')::int,
      'pg_cron_available', exists (select from pg_available_extensions where name = 'pg_cron'),
      'pg_cron_installed', exists (select from pg_extension where extname = 'pg_cron'),
      'vault_available', to_regclass('vault.decrypted_secrets') is not null,
      'dblink_preexisting', exists (select from pg_extension where extname = 'dblink'),
      'dblink_preexisting_schema', (select extnamespace::regnamespace::text from pg_extension where extname = 'dblink'),
      'fence_schema_preexisting', exists (select from pg_namespace where nspname = fence));

    -- L1b pg_cron can be created by this user as M4 does (rolled back; no job is scheduled)
    stage := 'create_pg_cron';
    begin
      if not exists (select from pg_extension where extname = 'pg_cron') then
        create extension pg_cron with schema pg_catalog;
      end if;
      r := r || jsonb_build_object('pg_cron_create_ok', true);
    exception when others then
      err := err || jsonb_build_object(stage, sqlstate); r := r || jsonb_build_object('pg_cron_create_ok', false);
    end;

    -- L2 dblink present: created as M4 does (spec A1) if absent; rolled back with the sub-transaction.
    -- If it already exists elsewhere, that schema is used for G1-G3 and G4 is false (M4 would raise 42710).
    stage := 'create_extension';
    begin
      if not exists (select from pg_extension where extname = 'dblink') then
        execute format('create schema if not exists %I', fence);
        execute format('revoke all on schema %I from public', fence);
        execute format('create extension dblink with schema %I', fence);
      end if;
      select e.extnamespace::regnamespace::text into s from pg_extension e where e.extname = 'dblink';
      r := r || jsonb_build_object('m4_would_fail_42710', (r ->> 'dblink_preexisting')::boolean and s is distinct from fence);
    exception when others then err := err || jsonb_build_object(stage, sqlstate);
    end;

    if s is not null then
      -- L3 ownership and the A1 schema fence (M4: USAGE on the dblink schema for the writer only)
      stage := 'privileges';
      begin
        r := r || jsonb_build_object('dblink_schema', s,
          'dblink_owners', (select jsonb_agg(distinct pg_get_userbyid(p.proowner)) from pg_depend d join pg_proc p on p.oid = d.objid
                             where d.classid = 'pg_proc'::regclass and d.deptype = 'e'
                               and d.refobjid = (select oid from pg_extension where extname = 'dblink')),
          'dblink_owner_is_current_user', (select bool_and(p.proowner = (select oid from pg_roles where rolname = current_user))
                             from pg_depend d join pg_proc p on p.oid = d.objid
                             where d.classid = 'pg_proc'::regclass and d.deptype = 'e'
                               and d.refobjid = (select oid from pg_extension where extname = 'dblink')),
          'schema_owner', (select pg_get_userbyid(nspowner) from pg_namespace where nspname = s),
          -- informational: can the current user GRANT EXECUTE on the 5 job functions? (false = M4 must not try)
          'fn_grant_option_current_user', (select bool_and(has_function_privilege(current_user, p.oid, 'EXECUTE WITH GRANT OPTION'))
                             from pg_proc p where p.oid in (format('%I.dblink_connect(text,text)', s)::regprocedure,
                               format('%I.dblink(text,text)', s)::regprocedure, format('%I.dblink_exec(text,text)', s)::regprocedure,
                               format('%I.dblink_disconnect(text)', s)::regprocedure, format('%I.dblink_get_connections()', s)::regprocedure)));
        if not exists (select from pg_roles where rolname = wr) then
          execute format('create role %I nologin noinherit', wr); end if;
        if not exists (select from pg_roles where rolname = pr) then
          execute format('create role %I nologin noinherit', pr); end if;
        -- function-level PUBLIC EXECUTE (expected > 0 and harmless behind the fence; has_function_privilege ignores schema USAGE)
        r := r || jsonb_build_object('fns_public_execute_fn_level',
          (select count(*) from pg_depend d where d.classid = 'pg_proc'::regclass and d.deptype = 'e'
             and d.refobjid = (select oid from pg_extension where extname = 'dblink')
             and has_function_privilege(pr, d.objid, 'EXECUTE')));
        execute format('grant usage on schema %I to %I', s, wr);
        r := r || jsonb_build_object(
          'schema_usage_to_writer', has_schema_privilege(wr, s, 'USAGE'),
          'schema_usage_public', has_schema_privilege(pr, s, 'USAGE'),
          'api_roles_with_schema_usage', (select coalesce(jsonb_agg(rolname order by rolname), '[]') from pg_roles
             where rolname in ('anon','authenticated','service_role','authenticator') and has_schema_privilege(oid, s, 'USAGE')),
          'schema_usage_roles', (select coalesce(jsonb_agg(rolname order by rolname), '[]') from pg_roles
             where rolname not in (wr, pr) and has_schema_privilege(oid, s, 'USAGE')));
        stage := 'grant_role_to_self';
        execute format('grant %I to %I', wr, current_user);
        execute format('grant %I to %I', pr, current_user);
        r := r || jsonb_build_object('grant_role_to_self_ok', true);
      exception when others then err := err || jsonb_build_object(stage, sqlstate);
      end;

      -- L3b call dblink_get_connections() as the writer, the PUBLIC-only probe and each API role
      stage := 'calls';
      foreach rl in array array[wr, pr, 'anon', 'authenticated', 'service_role'] loop
        st := 'not_tested';
        if exists (select from pg_roles where rolname = rl) then
          begin
            execute format('set local role %I', rl);
            begin
              execute format('select %I.dblink_get_connections()', s);
              st := 'ok';
            exception when others then st := sqlstate;
            end;
            execute 'reset role';
          exception when others then st := 'not_tested';   -- this user may not switch to that role
          end;
        end if;
        calls := calls || jsonb_build_object(case rl when wr then 'writer' when pr then 'public' else rl end, st);
      end loop;
      r := r || jsonb_build_object('calls', calls, 'writer_call_ok', calls ->> 'writer' = 'ok');

      -- L4 DSN from Vault (read as the current user, before any role switch); shape only, never the value
      stage := 'secret';
      begin
        if to_regclass('vault.decrypted_secrets') is not null then
          execute 'select decrypted_secret from vault.decrypted_secrets where name = $1' into dsn using 'tally_source_dsn';
        end if;
        r := r || jsonb_build_object('secret_present', dsn is not null and dsn <> '');
        if dsn is not null then
          r := r || jsonb_build_object('dsn_host_kind',
              case when dsn ~* 'pooler\.supabase\.com' then 'pooler'
                   when dsn ~* '(^|[@=/])db\.[a-z0-9]+\.supabase\.co' then 'direct'
                   else 'other' end,
            'dsn_format', case when dsn ~* '^postgres(ql)?://' then 'uri' else 'keyword' end,
            'dsn_sslmode_require', dsn ~* 'sslmode=(require|verify-ca|verify-full)');
        end if;
      exception when others then err := err || jsonb_build_object(stage, sqlstate);
      end;

      if dsn is not null and dsn <> '' then
        begin  -- R: every remote step; the handler records the failing stage only
          -- R1 connect, as the writer role when it may call dblink, else as the current user
          stage := 'set_role';
          if coalesce((r ->> 'writer_call_ok')::boolean and (r ->> 'grant_role_to_self_ok')::boolean, false) then
            execute format('set local role %I', wr); remote_as := 'writer_role';
          else
            remote_as := 'current_user';
          end if;
          r := r || jsonb_build_object('remote_as', remote_as);
          stage := 'connect';
          t0 := clock_timestamp();
          execute format('select %I.dblink_connect(%L, %L)', s, cn, dsn);
          conn_open := true;
          dsn := null;
          r := r || jsonb_build_object('connect_ok', true,
                    'connect_ms', round(extract(epoch from clock_timestamp() - t0) * 1000));

          -- R2 one repeatable-read read-only remote transaction, session settings as M-4
          stage := 'remote_begin';
          execute format('select %I.dblink_exec(%L, %L)', s, cn, 'begin isolation level repeatable read read only');
          execute format('select %I.dblink_exec(%L, %L)', s, cn,
            'set local timezone = ''UTC''; set local datestyle = ''ISO, YMD''; set local intervalstyle = ''postgres''; set local extra_float_digits = 1');
          execute format('select j from %I.dblink(%L, %L) as t(j text)', s, cn,
            $q$select jsonb_build_object('isolation', current_setting('transaction_isolation'),
                 'read_only', current_setting('transaction_read_only')::boolean,
                 'remote_superuser', (select rolsuper from pg_roles where rolname = current_user),
                 'remote_bypassrls', (select rolbypassrls from pg_roles where rolname = current_user),
                 'remote_is_reader', current_user = 'aiba_tally_reader',
                 'remote_pg_version_num', current_setting('server_version_num')::int)::text$q$) into txt;
          r := r || jsonb_build_object('remote_txn', txt::jsonb);

          -- R3 counts and shape (numbers and Tally tag names only)
          stage := 'remote_counts';
          q_counts := format($q$
            with ba as (
              select case jsonb_typeof(e.bill_allocations) when 'array' then e.bill_allocations
                          when 'object' then jsonb_build_array(e.bill_allocations) else '[]'::jsonb end as arr
              from public.tally_voucher_ledger_entries e where e.bill_allocations is not null),
            bak as (
              select distinct k from ba, jsonb_array_elements(ba.arr) x,
                lateral jsonb_object_keys(case when jsonb_typeof(x) = 'object' then x else '{}'::jsonb end) k),
            runs as (select status from public.sync_runs where started_at > now() - interval '30 days')
            select jsonb_build_object(
              'companies', (select count(*) from public.tally_companies),
              'masters', (select count(*) from public.tally_masters),
              'vouchers', (select count(*) from public.tally_vouchers),
              'ledger_lines', (select count(*) from public.tally_voucher_ledger_entries),
              'inventory_lines', (select count(*) from public.tally_voucher_inventory_entries),
              'sync_runs', (select count(*) from public.sync_runs),
              'master_types', (select jsonb_object_agg(t, c) from (select case when master_type ~ '^[A-Za-z_]{1,30}$' then master_type
                                 else '?other' end t, count(*) c from public.tally_masters group by 1) m),
              'voucher_types_n', (select count(distinct voucher_type) from public.tally_vouchers),
              'ledger_dup_line_no', (select count(*) from (select 1 from public.tally_voucher_ledger_entries
                                       group by voucher_id, line_no having count(*) > 1) d),
              'ledger_null_line_no', (select count(*) from public.tally_voucher_ledger_entries where line_no is null),
              'inventory_dup_line_no', (select count(*) from (select 1 from public.tally_voucher_inventory_entries
                                       group by voucher_id, line_no having count(*) > 1) d),
              'inventory_null_line_no', (select count(*) from public.tally_voucher_inventory_entries where line_no is null),
              'bill_alloc_shapes', (select jsonb_object_agg(t, c) from (select coalesce(jsonb_typeof(bill_allocations), 'null') t, count(*) c
                                      from public.tally_voucher_ledger_entries group by 1) b),
              'bill_alloc_keys', (select coalesce(jsonb_agg(k order by k), '[]') from bak where k ~ '^[A-Z0-9_.@#]{1,40}$'),
              'bill_alloc_keys_other', (select count(*) from bak where k !~ '^[A-Z0-9_.@#]{1,40}$'),
              'ledger_masters', (select count(*) from public.tally_masters where master_type = 'ledger'),
              'ledger_key_present', (select jsonb_object_agg(k, (select count(*) from public.tally_masters m
                                       where m.master_type = 'ledger' and m.data ? k)) from unnest(%L::text[]) k),
              'stock_item_masters', (select count(*) from public.tally_masters where master_type = 'stock_item'),
              'stock_item_key_present', (select jsonb_object_agg(k, (select count(*) from public.tally_masters m
                                       where m.master_type = 'stock_item' and m.data ? k)) from unnest(%L::text[]) k),
              'voucher_basevouchertype_present', (select count(*) from public.tally_vouchers where data ? 'BASEVOUCHERTYPE'),
              'company_last_synced_at_set', (select count(*) from public.tally_companies where last_synced_at is not null),
              'sync_runs_30d', (select count(*) from runs),
              'sync_success_30d', (select count(*) from runs where status = 'success'),
              'sync_running_now', (select count(*) from public.sync_runs where status = 'running'),
              'hours_since_newest_synced_at', (select round(extract(epoch from now() - greatest(
                    (select max(synced_at) from public.tally_vouchers), (select max(synced_at) from public.tally_masters))) / 3600, 1)),
              'ledger_voucher_id_indexed', exists (select from pg_index i join pg_attribute a on a.attrelid = i.indrelid
                   and a.attnum = i.indkey[0] where i.indrelid = 'public.tally_voucher_ledger_entries'::regclass and a.attname = 'voucher_id'),
              'inventory_voucher_id_indexed', exists (select from pg_index i join pg_attribute a on a.attrelid = i.indrelid
                   and a.attnum = i.indkey[0] where i.indrelid = 'public.tally_voucher_inventory_entries'::regclass and a.attname = 'voucher_id'),
              'public_definer_fns_executable', (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                       where n.nspname = 'public' and p.prosecdef and has_function_privilege(p.oid, 'EXECUTE')),
              'public_definer_fns_executable_volatile', (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                       where n.nspname = 'public' and p.prosecdef and p.provolatile = 'v'
                                         and has_function_privilege(p.oid, 'EXECUTE')))::text $q$,
            ledger_keys, stock_keys);
          execute format('select j from %I.dblink(%L, %L) as t(j text)', s, cn, q_counts) into txt;
          r := r || jsonb_build_object('remote', txt::jsonb);

          -- R4 Q2-shaped pass: every master's guid + filtered-projection hash crosses the wire
          stage := 'q2';
          q2 := $q$select m.guid, m.master_type, m.is_deleted,
                   md5(concat_ws('|', m.master_type, m.name, m.parent, m.alter_id, m.is_deleted, m.synced_at,
                     (select jsonb_object_agg(k, v) from jsonb_each(case when jsonb_typeof(m.data) = 'object' then m.data else '{}' end) x(k, v)
                       where k = any (array['PARENT','OPENINGBALANCE','CLOSINGBALANCE','ISBILLWISEON','BILLCREDITPERIOD','PARTYGSTIN',
                         'ISDEEMEDPOSITIVE','AFFECTSSTOCK','@RESERVEDNAME','BASEUNITS','OPENINGRATE','OPENINGVALUE','CLOSINGVALUE',
                         'HSNDETAILS.LIST','GSTDETAILS.LIST','COSTINGMETHOD','VALUATIONMETHOD','NUMBERINGSTYLE']))))
                 from public.tally_masters m$q$;
          t0 := clock_timestamp();
          execute format('select count(*) from %I.dblink(%L, %L) as t(guid text, mt text, del boolean, h text)', s, cn, q2) into n;
          r := r || jsonb_build_object('q2_rows', n, 'q2_ms', round(extract(epoch from clock_timestamp() - t0) * 1000));

          -- R5 Q3-shaped pass: voucher + ordered ledger and inventory lines folded into one hash per voucher
          stage := 'q3';
          q3 := $q$select v.guid, v.voucher_type, v.amount, v.is_cancelled, v.is_optional, v.is_deleted,
                   l.n, l.s, i.n, i.s, i.q,
                   md5(concat_ws('|', v.voucher_type, v.voucher_number, v.date, v.party_ledger, v.amount, v.alter_id,
                         v.is_cancelled, v.is_optional, v.is_deleted, v.synced_at, v.data -> 'BASEVOUCHERTYPE')
                       || '|L' || coalesce(l.t, '') || '|I' || coalesce(i.t, ''))
                 from public.tally_vouchers v
                 left join lateral (select count(*) n, sum(e.amount) s,
                     string_agg(concat_ws('|', e.line_no, e.ledger_name, e.amount, e.is_debit, e.bill_allocations), '#' order by e.line_no) t
                   from public.tally_voucher_ledger_entries e where e.voucher_id = v.id) l on true
                 left join lateral (select count(*) n, sum(e.amount) s, sum(e.quantity) q,
                     string_agg(concat_ws('|', e.line_no, e.stock_item, e.quantity, e.unit, e.rate, e.amount, e.godown), '#' order by e.line_no) t
                   from public.tally_voucher_inventory_entries e where e.voucher_id = v.id) i on true$q$;
          t0 := clock_timestamp();
          execute format('select count(*) from %I.dblink(%L, %L) as t(guid text, vt text, amount numeric, c boolean, o boolean, d boolean, '
                         'ln bigint, ls numeric, inn bigint, ins numeric, inq numeric, h text)', s, cn, q3) into n;
          r := r || jsonb_build_object('q3_rows', n, 'q3_ms', round(extract(epoch from clock_timestamp() - t0) * 1000));

          -- R6 denial probes inside the read-only transaction, each behind a remote savepoint
          foreach txt in array array[
            'narration|select narration::text from public.tally_vouchers limit 0',
            'user_id|select user_id::text from public.tally_vouchers limit 0',
            'cost_allocations|select cost_allocations::text from public.tally_voucher_ledger_entries limit 0',
            'write_ro|insert into public.tally_companies (name) select name from public.tally_companies where false returning name::text'] loop
            stage := 'probe_' || split_part(txt, '|', 1);
            execute format('select %I.dblink_exec(%L, %L)', s, cn, 'savepoint p');
            begin
              execute format('select count(*) from %I.dblink(%L, %L) as t(x text)', s, cn, split_part(txt, '|', 2)) into n;
              r := r || jsonb_build_object(split_part(txt, '|', 1) || '_sqlstate', 'allowed');
            exception when others then
              r := r || jsonb_build_object(split_part(txt, '|', 1) || '_sqlstate', sqlstate);
            end;
            execute format('select %I.dblink_exec(%L, %L)', s, cn, 'rollback to savepoint p');
          end loop;
          stage := 'remote_end';
          execute format('select %I.dblink_exec(%L, %L)', s, cn, 'rollback');

          -- R7 a second remote transaction switched to read write: the column grants must still refuse
          stage := 'probe_write_rw';
          execute format('select %I.dblink_exec(%L, %L)', s, cn, 'begin');
          execute format('select %I.dblink_exec(%L, %L)', s, cn, 'set transaction read write');
          begin
            execute format('select count(*) from %I.dblink(%L, %L) as t(x text)', s, cn,
              'insert into public.tally_companies (name) select name from public.tally_companies where false returning name::text') into n;
            r := r || jsonb_build_object('write_rw_sqlstate', 'allowed');
          exception when others then
            r := r || jsonb_build_object('write_rw_sqlstate', sqlstate);
          end;
          execute format('select %I.dblink_exec(%L, %L)', s, cn, 'rollback');
        exception when others then
          err := err || jsonb_build_object(stage, sqlstate);
          if stage = 'connect' then r := r || jsonb_build_object('connect_ok', false); end if;
        end;

        -- always close the connection before the sub-transaction is rolled back
        begin
          execute format('select coalesce(%L = any (%I.dblink_get_connections()), false)', cn, s) into conn_open;
          if conn_open then
            begin execute format('select %I.dblink_exec(%L, %L)', s, cn, 'rollback');
            exception when others then null; end;
            execute format('select %I.dblink_disconnect(%L)', s, cn);
          end if;
          r := r || jsonb_build_object('disconnected', true);
        exception when others then
          err := err || jsonb_build_object('disconnect', sqlstate);
          r := r || jsonb_build_object('disconnected', false);
        end;
      end if;
    end if;
    dsn := null;
    execute 'reset role';
    raise exception using errcode = 'ZZ001';
  exception
    when sqlstate 'ZZ001' then null;
    when others then err := err || jsonb_build_object('unexpected', sqlstate);
  end;

  -- go/no-go summary (plan step 1)
  r := r || jsonb_build_object('errors', err, 'go', jsonb_build_object(
    'G1_connect', coalesce((r ->> 'connect_ok')::boolean
                   and (r ->> 'remote_as' = 'writer_role' or not (r ->> 'local_is_superuser')::boolean), false),
    'G2_ro_rr', coalesce(r #>> '{remote_txn,isolation}' = 'repeatable read' and (r #>> '{remote_txn,read_only}')::boolean
                   and r ->> 'write_ro_sqlstate' = '25006'
                   and r ->> 'write_rw_sqlstate' = '42501' and r ->> 'narration_sqlstate' = '42501', false),
    'G3_one_company', coalesce((r #>> '{remote,companies}')::int = 1 and (r #>> '{remote,masters}')::int > 0
                   and (r #>> '{remote,vouchers}')::int > 0 and (r #>> '{remote,ledger_lines}')::int > 0, false),
    'G4_privileges', coalesce(r ->> 'dblink_schema' = fence and not (r ->> 'm4_would_fail_42710')::boolean
                   and (r ->> 'schema_usage_to_writer')::boolean and (r ->> 'writer_call_ok')::boolean
                   and not (r ->> 'schema_usage_public')::boolean and r -> 'api_roles_with_schema_usage' = '[]'::jsonb
                   and r #>> '{calls,public}' = '42501' and r #>> '{calls,anon}' = '42501'
                   and r #>> '{calls,authenticated}' = '42501' and r #>> '{calls,service_role}' = '42501'
                   and (r ->> 'pg_cron_create_ok')::boolean and (r ->> 'vault_available')::boolean, false)));
  perform set_config('aiba.spike02', r::text, false);
end
$spike$;

with v as materialized (select current_setting('aiba.spike02', true) as j)
select nullif(j, '')::jsonb as result from v where set_config('aiba.spike02', '', false) is not null;
