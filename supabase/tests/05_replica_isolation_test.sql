-- 02 plan step 6 (M4 + source stub + reader script). Isolation of the replica's control tables, the dblink
-- fence (spec A1) and the source reader role.
-- AC-4  (step 6 parts) reader isolation: stub company B (not allow-listed) is invisible to `aiba_tally_reader`
--       in all 6 source tables; anon/authenticated/service_role hold no privilege on any `src_tally` object;
--       (A1) none of them nor `authenticator` has USAGE on `replica_dblink`, and a dblink call as each of the
--       three raises 42501 (the writer's call works); `authenticated` cannot read `app.source_consent` and
--       reads `app.source_link` / `app.replica_state` only for its own businesses; no API-role writes.
--       The run-level parts (B linked + consented ⇒ `disconnected`, 0 rows; C ⇒ `no_consent`, 0 queries)
--       need `src_tally.run_pull` (M6): step 8 additive block near the end of this file.
-- A2-19 service_role holds exactly SELECT, INSERT, UPDATE on `app.source_consent` (no DELETE: a deleted row
--       would leave landed data with no revoke record for purge to see); its DELETE is refused (42501).
-- AC-15 (source part) the reader is refused `narration`, `user_id` and every other excluded column (42501).
-- AC-16 the real `scripts/source/tally-reader.sql`, as applied by `scripts/db/source-stub.mjs`: role shape and
--       settings, read-only (25006; after `set transaction read write` 42501), allow-list only, re-run replaces
--       the list, and `tally-reader.down.sql` leaves the source's other policies and grants exactly as before.
-- A4    the stub carries the source's own permissive `public` policies ("own … read", calling the security-definer
--       `public.portal_member_company_ids()`, no PUBLIC EXECUTE); with them present the reader still reads its
--       allow-list (the current script gives 42501, the live failure). The script adds 6 RESTRICTIVE
--       `aiba_reader_only` policies (same ids as the 6 permissive `aiba_reader_allow`) and EXECUTE on the function
--       for the reader; a reader session that sets `request.jwt.claim.sub` / `request.jwt.claims` to B's owner or
--       to an active member of B still sees 0 rows of B in all 6 tables. Re-run replaces both lists; down restores
--       policies, grants and the function ACL (the snapshot below includes function ACLs of schema public).
-- Never asserted (A1): dblink function ACLs. Their PUBLIC EXECUTE stays (owned by supabase_admin); the fence
-- is schema USAGE. The exact `replica_dblink` ACL (AC-14) is in 05_replica_control_test (step 7).
--
-- Source stub (spec §Test strategy): database `tally_source_stub` built by `scripts/db/source-stub.mjs`, with
-- Vault secrets `tally_source_dsn_ci` (reader) and `tally_source_admin_dsn_ci` (stub admin = the role that
-- loaded `fixtures/source/*` and applied the reader script). The DSNs are read here as postgres, parked in
-- transaction-local settings `t05.*`, and every dblink call runs under `set local role replica_writer`.
-- AC-16's re-run and down run inside a remote transaction that is rolled back (the scripts' final `commit;`
-- is stripped), so the stub is unchanged; the script text comes from `stub_admin.reader_script`, where the
-- stub script stores both files verbatim (pgTAP cannot read repo files). The stub is reset first and last.
-- Hosted dev (`app.test_target = 'hosted'`): structure and privilege checks only; nothing touches Vault,
-- the stub or the tenancy tables' rows (spec: never `source_dsn` or the stub on hosted).
--
-- Helpers return the first value as text, or 'ERROR <sqlstate>' (never the message: libpq messages name hosts),
-- so a missing object fails its own assertion instead of aborting the file.
-- Fixture ids: users a…01 owner (Nexa), a…02 other (Other Traders), a…03 multi (both), a…04 nomember;
-- businesses b…01 Nexa, b…02 Other Traders. Stub companies A/B/C/X/Y = 5c000000-0000-4000-8000-00000000000{1..5}.
begin;
select plan(120);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- p_sql's first value, run as p_role (set local inside a sub-transaction, so a failure also undoes the switch).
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

create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  return pg_temp.as_role('authenticated', p_sql);
end $$;

-- Source access as replica_writer. p_target: 'reader' | 'admin' (one-off connection from the Vault DSN) or the
-- name of an open dblink connection. Query results: one text column, rows joined by newlines.
create function pg_temp.src(p_target text, p_sql text, p_exec boolean default false) returns text
language plpgsql as $$
declare r text; c text;
begin
  c := case p_target when 'reader' then current_setting('t05.reader_dsn', true)
                     when 'admin' then current_setting('t05.admin_dsn', true) else p_target end;
  set local role replica_writer;
  if p_exec then
    r := replica_dblink.dblink_exec(c, p_sql);
  else
    select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  end if;
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.open(p_name text, p_which text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect(p_name, current_setting('t05.' || p_which || '_dsn', true));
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

-- One write probe in the open read-write remote transaction `t05_rw`, behind a remote savepoint.
create function pg_temp.rw_probe(p_sql text) returns text language plpgsql as $$
declare st text := 'allowed';
begin
  set local role replica_writer;
  perform replica_dblink.dblink_exec('t05_rw', 'savepoint p');
  begin
    perform t.x from replica_dblink.dblink('t05_rw', p_sql) as t(x text);
  exception when others then st := 'ERROR ' || sqlstate;
  end;
  perform replica_dblink.dblink_exec('t05_rw', 'rollback to savepoint p');
  reset role;
  return st;
exception when others then
  return 'SETUP ' || sqlstate;
end $$;

-- An expected value computed at run time must itself be real: an error there never matches an error in 'have'.
create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

-- Local only: DSNs from Vault (read as postgres, before any role switch). Set inside a DO block so no DSN is
-- ever printed into the TAP output (a bare `select set_config(...)` echoes its value).
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.reader_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
              where name = 'tally_source_dsn_ci'), ''), true);
    perform set_config('t05.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
              where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- Remote snapshot of the source's policies and grants (tables, columns, schemas public/auth), one line each.
select set_config('t05.snapshot_sql', $s$
  select coalesce(string_agg(x, E'\n' order by x), '') from (
    select format('policy %s.%s %s %s to %s using (%s) check (%s)', schemaname, tablename, policyname, cmd,
                  roles::text, qual, with_check) as x
      from pg_policies where schemaname in ('public', 'auth')
    union all
    select format('table %s %s %s', c.relname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
      cross join lateral aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
      left join pg_roles r on r.oid = a.grantee
     where n.nspname = 'public' and c.relkind = 'r'
    union all
    select format('column %s.%s %s %s', c.relname, att.attname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_attribute att join pg_class c on c.oid = att.attrelid join pg_namespace n on n.oid = c.relnamespace
      cross join lateral aclexplode(att.attacl) a
      left join pg_roles r on r.oid = a.grantee
     where n.nspname = 'public' and att.attacl is not null
    union all
    select format('schema %s %s %s', n.nspname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_namespace n cross join lateral aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
      left join pg_roles r on r.oid = a.grantee
     where n.nspname in ('public', 'auth')
    union all
    select format('function %s.%s %s %s', n.nspname, p.proname, coalesce(r.rolname, 'PUBLIC'), a.privilege_type)
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      left join pg_roles r on r.oid = a.grantee
     where n.nspname in ('public', 'auth')
  ) s where __FILTER__ $s$, true);

-- Remote: '<policies matching>/<all aiba_reader_allow policies>' for an allow-list check.
-- __MUST__ = ids that must appear, __MUSTNOT__ = ids that must not (text[] literals).
select set_config('t05.allow_sql', $s$
  select (count(*) filter (where cmd = 'SELECT' and roles = '{aiba_tally_reader}'
            and (select bool_and(position(i in qual) > 0) from unnest('__MUST__'::text[]) i)
            and not (select coalesce(bool_or(position(i in qual) > 0), false) from unnest('__MUSTNOT__'::text[]) i)))::text
         || '/' || count(*)::text
    from pg_policies where schemaname = 'public' and policyname = 'aiba_reader_allow' $s$, true);

-- A4, remote: '<policies matching>/<all aiba_reader_only policies>'; same placeholders, RESTRICTIVE only.
select set_config('t05.only_sql', $s$
  select (count(*) filter (where cmd = 'SELECT' and roles = '{aiba_tally_reader}' and permissive = 'RESTRICTIVE'
            and (select bool_and(position(i in qual) > 0) from unnest('__MUST__'::text[]) i)
            and not (select coalesce(bool_or(position(i in qual) > 0), false) from unnest('__MUSTNOT__'::text[]) i)))::text
         || '/' || count(*)::text
    from pg_policies where schemaname = 'public' and policyname = 'aiba_reader_only' $s$, true);

-- A4, remote: the reader's policies as '<table>:<name>:<permissive>', sorted.
select set_config('t05.reader_pol_sql', $s$
  select string_agg(tablename || ':' || policyname || ':' || permissive, ',' order by tablename, policyname)
    from pg_policies where schemaname = 'public' and 'aiba_tally_reader' = any (roles) $s$, true);

-- ============================================================================================================
-- Guards (red before M4)
-- ============================================================================================================
select has_role('replica_writer', 'Role replica_writer should exist');
select has_table('app', 'source_link', 'Table app.source_link should exist');
select has_table('app', 'source_consent', 'Table app.source_consent should exist');
select has_table('app', 'replica_state', 'Table app.replica_state should exist');
select is(pg_temp.q($$select extnamespace::regnamespace::text from pg_extension where extname = 'dblink'$$),
  'replica_dblink', 'extension dblink is installed in schema replica_dblink (A1)');

-- Local stub secrets (step 6: source-stub.mjs stores all three) ------------------------------------------
select case when pg_temp.hosted() then skip('hosted: CI stub secrets exist only on the local stack', 1)
  else ok(exists (select from vault.secrets where name = 'tally_source_dsn_ci'),
          'Vault secret tally_source_dsn_ci (reader DSN) exists') end;
select case when pg_temp.hosted() then skip('hosted: CI stub secrets exist only on the local stack', 1)
  else ok(exists (select from vault.secrets where name = 'tally_source_admin_dsn_ci'),
          'Vault secret tally_source_admin_dsn_ci (stub admin DSN) exists') end;
select case when pg_temp.hosted() then skip('hosted: CI stub secrets exist only on the local stack', 1)
  else ok(exists (select from vault.secrets where name = 'tally_advisor_dsn_ci'),
          'Vault secret tally_advisor_dsn_ci (second advisor session, AC-10) exists') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset',
          'stub reset at the start (stub_admin.reset() via the admin DSN)') end;

-- ============================================================================================================
-- AC-4 (A1): the dblink fence is schema USAGE
-- ============================================================================================================
select is(pg_temp.q($$select has_schema_privilege('anon', 'replica_dblink', 'USAGE')::text$$), 'false',
  'anon has no USAGE on schema replica_dblink');
select is(pg_temp.q($$select has_schema_privilege('authenticated', 'replica_dblink', 'USAGE')::text$$), 'false',
  'authenticated has no USAGE on schema replica_dblink');
select is(pg_temp.q($$select has_schema_privilege('service_role', 'replica_dblink', 'USAGE')::text$$), 'false',
  'service_role has no USAGE on schema replica_dblink');
select is(pg_temp.q($$select has_schema_privilege('authenticator', 'replica_dblink', 'USAGE')::text$$), 'false',
  'authenticator has no USAGE on schema replica_dblink');
select is(pg_temp.as_role('anon', 'select replica_dblink.dblink_get_connections()::text'), 'ERROR 42501',
  'a dblink call as anon raises 42501');
select is(pg_temp.as_role('authenticated', 'select replica_dblink.dblink_get_connections()::text'), 'ERROR 42501',
  'a dblink call as authenticated raises 42501');
select is(pg_temp.as_role('service_role', 'select replica_dblink.dblink_get_connections()::text'), 'ERROR 42501',
  'a dblink call as service_role raises 42501');
select is(pg_temp.as_role('replica_writer', $$select 'ok' from (select replica_dblink.dblink_get_connections()) s$$),
  'ok', 'non-vacuity: the same dblink call as replica_writer works');

-- ============================================================================================================
-- AC-4: privileges on the control tables and on src_tally
-- ============================================================================================================
select table_privs_are('app', 'source_link', 'anon', array[]::text[], 'anon has no privilege on app.source_link');
select table_privs_are('app', 'source_consent', 'anon', array[]::text[], 'anon has no privilege on app.source_consent');
select table_privs_are('app', 'replica_state', 'anon', array[]::text[], 'anon has no privilege on app.replica_state');
select table_privs_are('app', 'source_link', 'authenticated', array['SELECT'],
  'authenticated has only SELECT on app.source_link');
select table_privs_are('app', 'source_consent', 'authenticated', array[]::text[],
  'authenticated has no privilege on app.source_consent');
select table_privs_are('app', 'replica_state', 'authenticated', array['SELECT'],
  'authenticated has only SELECT on app.replica_state');
select table_privs_are('app', 'source_link', 'replica_writer', array['SELECT'],
  'replica_writer has only SELECT on app.source_link');
select table_privs_are('app', 'source_consent', 'replica_writer', array['SELECT'],
  'replica_writer has only SELECT on app.source_consent (table level)');
select column_privs_are('app', 'source_consent', 'purged_at', 'replica_writer', array['SELECT', 'UPDATE'],
  'replica_writer may UPDATE app.source_consent.purged_at only');
select column_privs_are('app', 'source_consent', 'revoked_at', 'replica_writer', array['SELECT'],
  'replica_writer cannot UPDATE app.source_consent.revoked_at');
select table_privs_are('app', 'source_consent', 'service_role', array['INSERT', 'SELECT', 'UPDATE'],
  'A2-19: service_role has exactly SELECT, INSERT, UPDATE on app.source_consent (no DELETE, TRUNCATE, REFERENCES, TRIGGER)');
select is(pg_temp.as_role('service_role', 'with d as (delete from app.source_consent where false returning 1) select count(*)::text from d'),
  'ERROR 42501', 'A2-19: a DELETE on app.source_consent as service_role is refused (42501)');
select table_privs_are('app', 'replica_state', 'replica_writer', array['DELETE', 'INSERT', 'SELECT', 'UPDATE'],
  'replica_writer has SELECT, INSERT, UPDATE, DELETE on app.replica_state');
-- Green before code by design (src_tally is empty until M5/M6; 05_replica_control_test asserts the objects exist).
select is(pg_temp.q($$
  select count(*)::text from (
    select c.oid from pg_class c join pg_namespace n on n.oid = c.relnamespace
      cross join unnest(array['anon', 'authenticated', 'service_role']) r(r)
     where n.nspname = 'src_tally' and c.relkind in ('r', 'p', 'v', 'm', 'f')
       and (has_table_privilege(r.r, c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
            or has_any_column_privilege(r.r, c.oid, 'SELECT, INSERT, UPDATE, REFERENCES'))
    union all
    select c.oid from pg_class c join pg_namespace n on n.oid = c.relnamespace
      cross join unnest(array['anon', 'authenticated', 'service_role']) r(r)
     where n.nspname = 'src_tally' and c.relkind = 'S' and has_sequence_privilege(r.r, c.oid, 'USAGE, SELECT, UPDATE')
    union all
    select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      cross join unnest(array['anon', 'authenticated', 'service_role']) r(r)
     where n.nspname = 'src_tally' and has_function_privilege(r.r, p.oid, 'EXECUTE')) s$$),
  '0', 'anon/authenticated/service_role hold no privilege on any src_tally table, view, sequence or function');

-- authenticated is refused app.source_consent outright (privilege check; no rows needed). anon has no USAGE on
-- schema app since 01a (02_rls_isolation_test), so its table privileges are covered by table_privs_are above.
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', 'select count(*)::text from app.source_consent'),
  'ERROR 42501', 'authenticated (owner) cannot read app.source_consent');

-- ============================================================================================================
-- AC-4: RLS on app.source_link / app.replica_state (rows inserted in this rolled-back transaction; local only)
-- Links: d5…01 Nexa (company A), d5…02 Other Traders (company X).
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: structure and privileges only (no tenancy rows)', 3)
  else collect_tap(
    is(pg_temp.q($$with i as (insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
        ('d5000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics'),
        ('d5000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics')
        returning 1) select count(*)::text from i$$), '2', 'setup: 2 links (Nexa, Other Traders)'),
    is(pg_temp.q($$with i as (insert into app.source_consent (business_id, source_system, consent_text_version, granted_by) values
        ('b0000000-0000-4000-8000-000000000001', 'tally', 'test-v1', 'a0000000-0000-4000-8000-000000000001'),
        ('b0000000-0000-4000-8000-000000000002', 'tally', 'test-v1', 'a0000000-0000-4000-8000-000000000002')
        returning 1) select count(*)::text from i$$), '2', 'setup: 2 open consents'),
    is(pg_temp.q($$with i as (insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status,
          source_last_sync_at, last_trusted_at, trusted_as_of) values
        ('d5000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001', 1, now(), 'trusted', now() - interval '1 hour', now(), now() - interval '1 hour'),
        ('d5000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000002', 1, now(), 'trusted', now() - interval '1 hour', now(), now() - interval '1 hour')
        returning 1) select count(*)::text from i$$), '2', 'setup: 2 replica_state rows')
  ) end;

select case when pg_temp.hosted() then skip('hosted: structure and privileges only (no tenancy rows)', 11)
  else collect_tap(
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
         'select string_agg(id::text, '','' order by id) from app.source_link'),
       'd5000000-0000-4000-8000-000000000001', 'owner: app.source_link shows only Nexa''s link'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
         'select string_agg(link_id::text, '','' order by link_id) from app.replica_state'),
       'd5000000-0000-4000-8000-000000000001', 'owner: app.replica_state shows only Nexa''s state'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000002',
         'select string_agg(id::text, '','' order by id) from app.source_link'),
       'd5000000-0000-4000-8000-000000000002', 'other: app.source_link shows only Other Traders'' link'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000002',
         'select string_agg(link_id::text, '','' order by link_id) from app.replica_state'),
       'd5000000-0000-4000-8000-000000000002', 'other: app.replica_state shows only Other Traders'' state'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000003',
         'select string_agg(id::text, '','' order by id) from app.source_link'),
       'd5000000-0000-4000-8000-000000000001,d5000000-0000-4000-8000-000000000002',
       'multi: app.source_link shows both of their businesses'' links'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000003',
         'select string_agg(link_id::text, '','' order by link_id) from app.replica_state'),
       'd5000000-0000-4000-8000-000000000001,d5000000-0000-4000-8000-000000000002',
       'multi: app.replica_state shows both states'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000004',
         'select count(*)::text || ''/'' || (select count(*) from app.replica_state)::text from app.source_link'),
       '0/0', 'nomember: 0 links and 0 states'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
         $$insert into app.source_link (business_id, source_system, source_company_id, sector)
           values ('b0000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000003', 'electronics')
           returning id::text$$),
       'ERROR 42501', 'authenticated cannot INSERT into app.source_link (own business)'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
         $$update app.replica_state set last_status = 'untrusted' returning link_id::text$$),
       'ERROR 42501', 'authenticated cannot UPDATE app.replica_state (own row)'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
         $$delete from app.source_link returning id::text$$),
       'ERROR 42501', 'authenticated cannot DELETE from app.source_link (own row)'),
    is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
         $$update app.source_consent set revoked_at = now() returning id::text$$),
       'ERROR 42501', 'authenticated cannot revoke consent directly (UPDATE app.source_consent)')
  ) end;

-- ============================================================================================================
-- AC-4 / AC-15: what the reader sees at the source (local stub only)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 2)
  else collect_tap(
    is(pg_temp.src('admin', $$select (
         (select count(*) > 0 from public.tally_companies where id = '5c000000-0000-4000-8000-000000000002')::int
       + (select count(*) > 0 from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000002')::int
       + (select count(*) > 0 from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000002')::int
       + (select count(*) > 0 from public.tally_voucher_ledger_entries where voucher_id::text like '5e000002-%')::int
       + (select count(*) > 0 from public.tally_voucher_inventory_entries where voucher_id::text like '5e000002-%')::int
       + (select count(*) > 0 from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000002')::int)::text$$),
       '6', 'non-vacuity: stub company B has rows in all 6 source tables (admin view)'),
    is(pg_temp.src('reader', 'select string_agg(id::text, '','' order by id) from public.tally_companies'),
       '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003,'
       '5c000000-0000-4000-8000-000000000004,5c000000-0000-4000-8000-000000000005',
       'reader sees exactly the allow-listed companies A, C, X, Y')
  ) end;

-- Per table: the reader reads every granted column, and sees exactly the allow-listed companies' rows.
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    is(pg_temp.src('reader', $$select count(*)::text from (select id, name, tally_guid, books_from, last_master_alter_id,
         last_voucher_alter_id, last_synced_at, last_status, created_at, updated_at, needs_full_resync
         from public.tally_companies) s$$),
       pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.tally_companies
         where id in (select id from stub_admin.stub_company where allow_listed)$$)),
       'reader: tally_companies granted columns readable, rows = allow-listed companies'),
    is(pg_temp.src('reader', $$select count(*)::text from (select id, company_id, master_type, guid, name, parent,
         alter_id, is_deleted, data, synced_at from public.tally_masters) s$$),
       pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.tally_masters
         where company_id in (select id from stub_admin.stub_company where allow_listed)$$)),
       'reader: tally_masters granted columns readable, rows = allow-listed companies'),
    is(pg_temp.src('reader', $$select count(*)::text from (select id, company_id, guid, voucher_type, voucher_number,
         date, party_ledger, amount, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at
         from public.tally_vouchers) s$$),
       pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.tally_vouchers
         where company_id in (select id from stub_admin.stub_company where allow_listed)$$)),
       'reader: tally_vouchers granted columns readable, rows = allow-listed companies'),
    is(pg_temp.src('reader', $$select count(*)::text from (select id, voucher_id, line_no, ledger_name, amount, is_debit,
         bill_allocations from public.tally_voucher_ledger_entries) s$$),
       pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.tally_voucher_ledger_entries e
         join public.tally_vouchers v on v.id = e.voucher_id
         where v.company_id in (select id from stub_admin.stub_company where allow_listed)$$)),
       'reader: ledger lines granted columns readable, rows = allow-listed companies (incl. null company_id)'),
    is(pg_temp.src('reader', $$select count(*)::text from (select id, voucher_id, line_no, stock_item, quantity, unit,
         rate, amount, godown from public.tally_voucher_inventory_entries) s$$),
       pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.tally_voucher_inventory_entries e
         join public.tally_vouchers v on v.id = e.voucher_id
         where v.company_id in (select id from stub_admin.stub_company where allow_listed)$$)),
       'reader: inventory lines granted columns readable, rows = allow-listed companies'),
    is(pg_temp.src('reader', $$select count(*)::text from (select id, company_id, trigger, status, started_at,
         finished_at from public.sync_runs) s$$),
       pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.sync_runs
         where company_id in (select id from stub_admin.stub_company where allow_listed)$$)),
       'reader: sync_runs granted columns readable, rows = allow-listed companies')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    is(pg_temp.src('reader', $$select count(*)::text from public.tally_companies
         where id = '5c000000-0000-4000-8000-000000000002'$$), '0', 'reader: 0 rows of B in tally_companies'),
    is(pg_temp.src('reader', $$select count(*)::text from public.tally_masters
         where company_id = '5c000000-0000-4000-8000-000000000002'$$), '0', 'reader: 0 rows of B in tally_masters'),
    is(pg_temp.src('reader', $$select count(*)::text from public.tally_vouchers
         where company_id = '5c000000-0000-4000-8000-000000000002'$$), '0', 'reader: 0 rows of B in tally_vouchers'),
    is(pg_temp.src('reader', $$select count(*)::text from public.tally_voucher_ledger_entries
         where voucher_id::text like '5e000002-%'$$), '0', 'reader: 0 rows of B in tally_voucher_ledger_entries'),
    is(pg_temp.src('reader', $$select count(*)::text from public.tally_voucher_inventory_entries
         where voucher_id::text like '5e000002-%'$$), '0', 'reader: 0 rows of B in tally_voucher_inventory_entries'),
    is(pg_temp.src('reader', $$select count(*)::text from public.sync_runs
         where company_id = '5c000000-0000-4000-8000-000000000002'$$), '0', 'reader: 0 rows of B in sync_runs')
  ) end;

-- AC-15: excluded columns are refused at the source
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    is(pg_temp.src('reader', 'select narration from public.tally_vouchers limit 1'), 'ERROR 42501',
       'reader: select tally_vouchers.narration raises 42501'),
    is(pg_temp.src('reader', 'select user_id::text from public.tally_vouchers limit 1'), 'ERROR 42501',
       'reader: select tally_vouchers.user_id raises 42501'),
    is(pg_temp.src('reader', 'select cost_allocations::text from public.tally_voucher_ledger_entries limit 1'), 'ERROR 42501',
       'reader: select ledger cost_allocations raises 42501'),
    is(pg_temp.src('reader', 'select batch_allocations::text from public.tally_voucher_inventory_entries limit 1'), 'ERROR 42501',
       'reader: select inventory batch_allocations raises 42501'),
    is(pg_temp.src('reader', 'select last_error from public.tally_companies limit 1'), 'ERROR 42501',
       'reader: select tally_companies.last_error raises 42501'),
    is(pg_temp.src('reader', 'select connection_id::text from public.tally_companies limit 1'), 'ERROR 42501',
       'reader: select tally_companies.connection_id raises 42501')
  ) end;

-- ============================================================================================================
-- A4: the source's own policies are present in the stub (fixture guards, admin view)
-- B's owner = user 5b000002-…; an active member of B = user 5d000002-…-000000000001 (company_members).
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 5)
  else collect_tap(
    is(pg_temp.src('admin', $$select (count(*) filter (where permissive = 'PERMISSIVE' and cmd = 'SELECT' and roles = '{public}'
           and qual like '%auth.uid()%' and qual like '%portal_member_company_ids()%'
           and (tablename, policyname) in (('tally_companies', 'own companies read'), ('tally_masters', 'own masters read'),
             ('tally_vouchers', 'own vouchers read'), ('tally_voucher_ledger_entries', 'own vle read'),
             ('tally_voucher_inventory_entries', 'own vie read'), ('sync_runs', 'own runs read'))))::text
         from pg_policies where schemaname = 'public'$$),
       '6', 'A4 stub: the 6 source tables carry the source''s permissive "own … read" SELECT policies for public'),
    is(pg_temp.src('admin', $$select concat_ws('|', p.prosecdef, p.provolatile, array_to_string(p.proconfig, ','),
           exists (select from aclexplode(p.proacl) a where a.grantee = 0),
           has_function_privilege('authenticated', p.oid, 'EXECUTE'), has_function_privilege('service_role', p.oid, 'EXECUTE'))
         from pg_proc p where p.oid = 'public.portal_member_company_ids()'::regprocedure$$),
       't|s|search_path=public|f|t|t',
       'A4 stub: portal_member_company_ids() is security definer, stable, search_path public, no PUBLIC EXECUTE'),
    is(pg_temp.open('t05_auth', 'admin'), 'OK', 'A4 stub: admin session opened for auth.uid() checks'),
    is(pg_temp.src('t05_auth', $$select set_config('request.jwt.claims', '', false) || '|'
           || set_config('request.jwt.claim.sub', '5b000002-0000-4000-8000-000000000000', false)$$) || '>'
         || pg_temp.src('t05_auth', $$select auth.uid()::text || '|' || (select count(*) from public.tally_vouchers
           where (user_id = auth.uid()) or (company_id = any (public.portal_member_company_ids())))::text$$) || '>'
         || pg_temp.src('t05_auth', $$select set_config('request.jwt.claim.sub', '', false) || '|'
           || set_config('request.jwt.claims', '{"sub": "5d000002-0000-4000-8000-000000000001", "role": "authenticated"}', false)$$) || '>'
         || pg_temp.src('t05_auth', $$select auth.uid()::text || '|' || public.portal_member_company_ids()::text || '|'
           || (select count(*) from public.tally_vouchers
           where (user_id = auth.uid()) or (company_id = any (public.portal_member_company_ids())))::text$$),
       '|5b000002-0000-4000-8000-000000000000>5b000002-0000-4000-8000-000000000000|2>'
       '|{"sub": "5d000002-0000-4000-8000-000000000001", "role": "authenticated"}>'
       '5d000002-0000-4000-8000-000000000001|{5c000000-0000-4000-8000-000000000002}|2',
       'A4 stub non-vacuity: auth.uid() reads claim.sub and claims; the policy test admits B''s owner and B''s member'),
    is(pg_temp.close('t05_auth'), 'closed', 'A4 stub: admin session closed')
  ) end;

-- ============================================================================================================
-- A4 (AC-4): a reader session that claims to be B's owner or an active member of B still sees nothing of B
-- ============================================================================================================
select set_config('t05.b_sql', $s$select concat_ws('|',
    (select count(*) from public.tally_companies where id = '5c000000-0000-4000-8000-000000000002'),
    (select count(*) from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000002'),
    (select count(*) from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000002'),
    (select count(*) from public.tally_voucher_ledger_entries where voucher_id::text like '5e000002-%'),
    (select count(*) from public.tally_voucher_inventory_entries where voucher_id::text like '5e000002-%'),
    (select count(*) from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000002'))
  || ' A=' || (select count(*) from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000001')$s$, true)
 where not pg_temp.hosted();
select set_config('t05.a_vouchers', pg_temp.must(pg_temp.src('admin', $$select count(*)::text from public.tally_vouchers
         where company_id = '5c000000-0000-4000-8000-000000000001'$$)), true)
 where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 10)
  else collect_tap(
    is(pg_temp.open('t05_jwt', 'reader'), 'OK', 'A4: reader session opened for the claim cases'),
    is(pg_temp.src('t05_jwt', $$select set_config('request.jwt.claims', '', false) || '|'
         || set_config('request.jwt.claim.sub', '5b000002-0000-4000-8000-000000000000', false)$$),
       '|5b000002-0000-4000-8000-000000000000', 'A4: reader sets request.jwt.claim.sub = B''s owner'),
    is(pg_temp.src('t05_jwt', current_setting('t05.b_sql')), '0|0|0|0|0|0 A=' || current_setting('t05.a_vouchers'),
       'A4: claim.sub = B''s owner: 0 rows of B in all 6 tables, A still read'),
    is(pg_temp.src('t05_jwt', $$select set_config('request.jwt.claim.sub', '', false) || '|'
         || set_config('request.jwt.claims', '{"sub": "5b000002-0000-4000-8000-000000000000", "role": "authenticated"}', false)$$),
       '|{"sub": "5b000002-0000-4000-8000-000000000000", "role": "authenticated"}', 'A4: reader sets request.jwt.claims sub = B''s owner'),
    is(pg_temp.src('t05_jwt', current_setting('t05.b_sql')), '0|0|0|0|0|0 A=' || current_setting('t05.a_vouchers'),
       'A4: claims sub = B''s owner: 0 rows of B in all 6 tables, A still read'),
    is(pg_temp.src('t05_jwt', $$select set_config('request.jwt.claims', '', false) || '|'
         || set_config('request.jwt.claim.sub', '5d000002-0000-4000-8000-000000000001', false)$$),
       '|5d000002-0000-4000-8000-000000000001', 'A4: reader sets request.jwt.claim.sub = an active member of B'),
    is(pg_temp.src('t05_jwt', current_setting('t05.b_sql')), '0|0|0|0|0|0 A=' || current_setting('t05.a_vouchers'),
       'A4: claim.sub = B''s member: 0 rows of B in all 6 tables, A still read'),
    is(pg_temp.src('t05_jwt', $$select set_config('request.jwt.claim.sub', '', false) || '|'
         || set_config('request.jwt.claims', '{"sub": "5d000002-0000-4000-8000-000000000001", "role": "authenticated"}', false)$$),
       '|{"sub": "5d000002-0000-4000-8000-000000000001", "role": "authenticated"}', 'A4: reader sets request.jwt.claims sub = an active member of B'),
    is(pg_temp.src('t05_jwt', current_setting('t05.b_sql')), '0|0|0|0|0|0 A=' || current_setting('t05.a_vouchers'),
       'A4: claims sub = B''s member: 0 rows of B in all 6 tables, A still read'),
    is(pg_temp.close('t05_jwt'), 'closed', 'A4: reader claim session closed')
  ) end;

-- ============================================================================================================
-- AC-16: the reader role as the real script made it
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 9)
  else collect_tap(
    is(pg_temp.src('reader', $$insert into public.tally_companies (name) select name from public.tally_companies
         where false returning name$$), 'ERROR 25006', 'reader: a write in its default transaction raises 25006 (read only)'),
    is(pg_temp.open('t05_rw', 'reader'), 'OK', 'reader: second session opened'),
    is(pg_temp.src('t05_rw', $$select current_user::text$$), 'aiba_tally_reader',
       'reader: second session answers as aiba_tally_reader'),
    is(pg_temp.src('t05_rw', 'begin; set transaction read write', true) || '|'
         || pg_temp.src('t05_rw', 'select current_setting(''transaction_read_only'')'),
       'SET|off', 'reader: remote transaction switched to read write'),
    is(pg_temp.rw_probe($$insert into public.tally_companies (name) select name from public.tally_companies
         where false returning name$$), 'ERROR 42501', 'reader, read write: INSERT raises 42501'),
    is(pg_temp.rw_probe($$update public.tally_vouchers set amount = amount where false returning guid$$),
       'ERROR 42501', 'reader, read write: UPDATE raises 42501'),
    is(pg_temp.rw_probe($$delete from public.tally_masters where false returning guid$$),
       'ERROR 42501', 'reader, read write: DELETE raises 42501'),
    is(pg_temp.close('t05_rw'), 'closed', 'reader: second session closed'),
    is(pg_temp.src('admin', $$select concat_ws('|', rolcanlogin::text, rolsuper::text, rolinherit::text, rolbypassrls::text,
         rolcreatedb::text, rolcreaterole::text, rolreplication::text, rolconnlimit) from pg_roles where rolname = 'aiba_tally_reader'$$),
       'true|false|false|false|false|false|false|3',
       'aiba_tally_reader: login, noinherit, nobypassrls, no create/replication, connection limit 3')
  ) end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 6)
  else collect_tap(
    is(pg_temp.src('admin', $$select string_agg(c, ',' order by c) from pg_db_role_setting s
         cross join unnest(s.setconfig) c
         where s.setrole = 'aiba_tally_reader'::regrole and s.setdatabase = 0$$),
       'default_transaction_read_only=on,idle_in_transaction_session_timeout=60s,statement_timeout=30s',
       'aiba_tally_reader settings: read only by default, 30 s statement and 60 s idle-in-transaction timeouts'),
    is(pg_temp.src('admin', $$select count(*)::text from pg_auth_members m
         where m.roleid = 'aiba_tally_reader'::regrole
           and (m.set_option or m.inherit_option or m.member = 'authenticator'::regrole)$$),
       '0', 'no role (authenticator included) can SET ROLE to or inherit aiba_tally_reader'),
    is(pg_temp.src('admin', replace(replace(current_setting('t05.allow_sql'), '__MUSTNOT__', '{5c000000-0000-4000-8000-000000000002}'), '__MUST__', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004,5c000000-0000-4000-8000-000000000005}')),
       '6/6', 'aiba_reader_allow: 6 SELECT policies to aiba_tally_reader, each naming A, C, X, Y and not B'),
    is(pg_temp.src('admin', replace(replace(current_setting('t05.only_sql'), '__MUSTNOT__', '{5c000000-0000-4000-8000-000000000002}'), '__MUST__', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004,5c000000-0000-4000-8000-000000000005}')),
       '6/6', 'A4 aiba_reader_only: 6 RESTRICTIVE SELECT policies to aiba_tally_reader, each naming A, C, X, Y and not B'),
    is(pg_temp.src('admin', current_setting('t05.reader_pol_sql')),
       'sync_runs:aiba_reader_allow:PERMISSIVE,sync_runs:aiba_reader_only:RESTRICTIVE,'
       'tally_companies:aiba_reader_allow:PERMISSIVE,tally_companies:aiba_reader_only:RESTRICTIVE,'
       'tally_masters:aiba_reader_allow:PERMISSIVE,tally_masters:aiba_reader_only:RESTRICTIVE,'
       'tally_voucher_inventory_entries:aiba_reader_allow:PERMISSIVE,tally_voucher_inventory_entries:aiba_reader_only:RESTRICTIVE,'
       'tally_voucher_ledger_entries:aiba_reader_allow:PERMISSIVE,tally_voucher_ledger_entries:aiba_reader_only:RESTRICTIVE,'
       'tally_vouchers:aiba_reader_allow:PERMISSIVE,tally_vouchers:aiba_reader_only:RESTRICTIVE',
       'A4: the reader''s policies are exactly aiba_reader_allow (permissive) + aiba_reader_only (restrictive) on each of the 6 tables'),
    is(pg_temp.src('admin', $$select string_agg(coalesce(r.rolname, 'PUBLIC') || '=' || a.privilege_type, ','
           order by coalesce(r.rolname, 'PUBLIC') || '=' || a.privilege_type)
         from pg_proc p cross join lateral aclexplode(p.proacl) a left join pg_roles r on r.oid = a.grantee
         where p.oid = 'public.portal_member_company_ids()'::regprocedure$$),
       'aiba_tally_reader=EXECUTE,authenticated=EXECUTE,service_role=EXECUTE,tally_stub_admin=EXECUTE',
       'A4: the reader may EXECUTE portal_member_company_ids(); the rest of its ACL is the source''s (no PUBLIC)')
  ) end;

-- AC-16: re-run replaces the list; down removes only what the script added (remote transaction, rolled back)
select set_config('t05.up', coalesce(pg_temp.src('admin',
         $$select body from stub_admin.reader_script where name = 'tally-reader.sql'$$), ''), true),
       set_config('t05.down', coalesce(pg_temp.src('admin',
         $$select body from stub_admin.reader_script where name = 'tally-reader.down.sql'$$), ''), true),
       -- baseline taken before the remote transaction below: its uncommitted DDL locks the tables
       set_config('t05.base', pg_temp.must(pg_temp.src('admin', replace(current_setting('t05.snapshot_sql'), '__FILTER__',
         $$x not like '%aiba_tally_reader%' and x not like '%aiba_reader_allow%'$$))), true)
 where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 14)
  else collect_tap(
    ok(position('__COMPANY_IDS__' in current_setting('t05.up')) > 0
         and current_setting('t05.up') ~ '\mcommit;\s*$' and current_setting('t05.down') ~ '\mcommit;\s*$'
         and position('drop role aiba_tally_reader' in current_setting('t05.down')) > 0,
       'stub_admin.reader_script holds both reader scripts verbatim (placeholder intact, ending in commit)'),
    is(pg_temp.open('t05_adm', 'admin'), 'OK', 'admin session opened'),
    is(pg_temp.src('t05_adm', 'begin', true), 'BEGIN', 'admin: remote transaction begun (rolled back below)'),
    is(pg_temp.src('t05_adm', regexp_replace(replace(current_setting('t05.up'), '__COMPANY_IDS__',
         '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000005'), '\mcommit;\s*$', ''), true),
       'DO', 'tally-reader.sql re-runs on the stub with a new list (A, Y)'),
    is(pg_temp.src('t05_adm', replace(replace(current_setting('t05.allow_sql'), '__MUSTNOT__', '{5c000000-0000-4000-8000-000000000002,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004}'), '__MUST__', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000005}')),
       '6/6', 're-run replaced the list: all 6 policies name A and Y only'),
    is(pg_temp.src('t05_adm', replace(replace(current_setting('t05.only_sql'), '__MUSTNOT__', '{5c000000-0000-4000-8000-000000000002,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004}'), '__MUST__', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000005}')),
       '6/6', 'A4 re-run replaced the restrictive list too: all 6 aiba_reader_only policies name A and Y only'),
    is(pg_temp.src('t05_adm', $$select count(*)::text || '/' || has_function_privilege('aiba_tally_reader',
           'public.portal_member_company_ids()', 'EXECUTE')::text
         from pg_policies where schemaname = 'public' and 'aiba_tally_reader' = any (roles)$$),
       '12/true', 'A4 re-run: still exactly 12 reader policies, EXECUTE on the function kept'),
    is(pg_temp.src('t05_adm', replace(current_setting('t05.snapshot_sql'), '__FILTER__', $$x not like '%aiba_tally_reader%' and x not like '%aiba_reader_allow%'$$)),
       current_setting('t05.base'),
       're-run leaves every other policy and grant unchanged'),
    is(pg_temp.src('t05_adm', 'rollback; begin', true), 'BEGIN', 'admin: re-run rolled back, new remote transaction'),
    is(pg_temp.src('t05_adm', regexp_replace(current_setting('t05.down'), '\mcommit;\s*$', ''), true),
       'DROP ROLE', 'tally-reader.down.sql runs on the stub'),
    is(pg_temp.src('t05_adm', replace(current_setting('t05.snapshot_sql'), '__FILTER__', 'true')),
       current_setting('t05.base'),
       'after down: policies and grants equal the source without the reader script'),
    is(pg_temp.src('t05_adm', $$select (select count(*) from pg_roles where rolname = 'aiba_tally_reader')::text || '/'
         || (select count(*) from pg_policies where policyname = 'aiba_reader_allow')::text$$),
       '0/0', 'after down: role aiba_tally_reader and its 6 policies are gone'),
    is(pg_temp.src('t05_adm', $$select count(*)::text from pg_policies where policyname in ('aiba_reader_allow', 'aiba_reader_only')$$),
       '0', 'A4 after down: no aiba_reader_allow or aiba_reader_only policy remains'),
    is(pg_temp.close('t05_adm'), 'closed', 'admin: down rolled back, session closed')
  ) end;

-- ============================================================================================================
-- Step 8 (M6) additive block, AC-4 run level: B (not on the reader allow-list) is linked and consented ⇒
-- `disconnected`, 0 rows of B in the 6 src_tally data tables, B's header `being_checked`; C (allow-listed, no
-- consent) ⇒ `no_consent` with 0 source queries and 0 rows of C. Businesses bb…01 → B (owner a…01),
-- bb…02 → C; links db…01/02 (rolled back). The run also pulls the links set up above (d5…01 → A, d5…02 → X).
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.q($$with b as (insert into app.business (id, name, sector, business_type, state_code) values
        ('bb000000-0000-4000-8000-000000000001', 'Isolation Test B (test)', 'electronics', 'retailer', 'KA'),
        ('bb000000-0000-4000-8000-000000000002', 'Isolation Test C (test)', 'electronics', 'retailer', 'KA') returning id),
      m as (insert into app.membership (business_id, user_id, role)
        select 'bb000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner' from b
         where b.id = 'bb000000-0000-4000-8000-000000000001' returning 1),
      l as (insert into app.source_link (id, business_id, source_system, source_company_id, sector)
        select v.id::uuid, v.b::uuid, 'tally', v.c::uuid, 'electronics' from b join (values
          ('db000000-0000-4000-8000-000000000001', 'bb000000-0000-4000-8000-000000000001', '5c000000-0000-4000-8000-000000000002'),
          ('db000000-0000-4000-8000-000000000002', 'bb000000-0000-4000-8000-000000000002', '5c000000-0000-4000-8000-000000000003')) v(id, b, c)
          on v.b::uuid = b.id returning 1),
      c as (insert into app.source_consent (business_id, source_system, consent_text_version)
        select id, 'tally', 'test-v1' from b where id = 'bb000000-0000-4000-8000-000000000001' returning 1)
      select concat_ws('|', (select count(*) from b), (select count(*) from m), (select count(*) from l), (select count(*) from c))$$),
    '2|1|2|1', 'setup: B linked with consent, C linked without consent') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else ok(pg_temp.q($$select src_tally.run_pull('test', 'tally_source_dsn_ci')$$) in ('ok', 'partial', 'failed'),
          'AC-4: run_pull completes (no raise, not skipped or unconfigured)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select status from src_tally.replica_company_run where link_id = 'db000000-0000-4000-8000-000000000001'
                       and run_id = (select max(id) from src_tally.replica_run)$$),
          'disconnected', 'AC-4: B (not on the allow-list) ends disconnected') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|',
            (select count(*) from src_tally.company where source_company_id = '5c000000-0000-4000-8000-000000000002'),
            (select count(*) from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000002'),
            (select count(*) from src_tally.voucher where source_company_id = '5c000000-0000-4000-8000-000000000002'),
            (select count(*) from src_tally.voucher_ledger_line where source_company_id = '5c000000-0000-4000-8000-000000000002'),
            (select count(*) from src_tally.voucher_inventory_line where source_company_id = '5c000000-0000-4000-8000-000000000002'),
            (select count(*) from src_tally.sync_run where source_company_id = '5c000000-0000-4000-8000-000000000002'))$$),
          '0|0|0|0|0|0', 'AC-4: 0 rows of B landed in the 6 data tables') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select last_status::text from app.replica_state where link_id = 'db000000-0000-4000-8000-000000000001'$$)
          || '|' || pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
               $$select freshness_status from metrics.today_header('bb000000-0000-4000-8000-000000000001')$$),
          'disconnected|being_checked', 'AC-4: B''s replica_state disconnected, header being_checked') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select status || '|' || coalesce(source_queries, 0) from src_tally.replica_company_run
                       where link_id = 'db000000-0000-4000-8000-000000000002' and run_id = (select max(id) from src_tally.replica_run)$$),
          'no_consent|0', 'AC-4: C (no consent) ends no_consent with source_queries 0') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|',
            (select count(*) from src_tally.company where source_company_id = '5c000000-0000-4000-8000-000000000003'),
            (select count(*) from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000003'),
            (select count(*) from src_tally.voucher where source_company_id = '5c000000-0000-4000-8000-000000000003'),
            (select count(*) from src_tally.voucher_ledger_line where source_company_id = '5c000000-0000-4000-8000-000000000003'),
            (select count(*) from src_tally.voucher_inventory_line where source_company_id = '5c000000-0000-4000-8000-000000000003'),
            (select count(*) from src_tally.sync_run where source_company_id = '5c000000-0000-4000-8000-000000000003'))$$),
          '0|0|0|0|0|0', 'AC-4: 0 rows of C landed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select string_agg(status, ',' order by link_id) from src_tally.replica_company_run
                       where link_id in ('d5000000-0000-4000-8000-000000000001', 'd5000000-0000-4000-8000-000000000002')
                         and run_id = (select max(id) from src_tally.replica_run)$$),
          'trusted,trusted', 'non-vacuity: the same run pulled the allow-listed, consented A and X (trusted)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', replace(replace(current_setting('t05.allow_sql'), '__MUSTNOT__', '{5c000000-0000-4000-8000-000000000002}'), '__MUST__', '{5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000003,5c000000-0000-4000-8000-000000000004,5c000000-0000-4000-8000-000000000005}')),
       '6/6', 'the stub is unchanged afterwards: the allow-list is A, C, X, Y again') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset',
          'stub reset at the end') end;

select * from finish();
rollback;
