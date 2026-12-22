-- 02 spec amendment A2 items 15 and 16 (added after step 8): the run lock in maintain() and faults at the source.
-- A2-15 maintain() waits for the run lock. A second advisor session (dblink via `tally_advisor_dsn_ci`) holds
--       pg_advisory_lock(hashtextextended('aiba.src_tally.run_pull', 0)); maintain() under a short lock_timeout
--       then times out on that lock (55P03, either raised or recorded on its own `failed` run) and purges
--       nothing: the revoking business's landed rows, replica_state and purged_at (null) stay. Once the lock
--       is free, the same maintain() purges (non-vacuity). A try-lock that gives up at once would not show
--       55P03, so the assertion also pins "waits".
-- A2-16 a timeout AT THE SOURCE fails the company, not the run: the reader role's statement_timeout is set to
--       300 ms at the stub (admin DSN) while a second stub-admin session holds an ACCESS EXCLUSIVE lock on
--       public.tally_companies, so the reader's Q1 is cancelled by the source (57014, reported through dblink).
--       run_pull then returns (does not raise), records each pulled company `failed` with 57014, records its
--       own run (`failed`, finished), keeps A's last trusted snapshot and replica_state.last_trusted_at, and
--       leaves no dblink connection open. Deterministic: the lock, not the clock, makes Q1 wait.
--       Not tested: A2-16's last sentence (a LOCAL cancel or statement timeout re-raises). A local
--       statement_timeout is not honoured while dblink waits on the source (probe 2026-12-22: local 500 ms,
--       source 5 s -> the wait ended after 5 s with 57014), so that branch cannot be reached by a wait at the
--       source; it is reported to the architect instead of asserted.
-- Source error: with the reader's SELECT on tally_companies.last_status revoked at the stub, Q1 fails at the
--       source (42501): each company `failed` 42501, the run returns, and no dblink connection stays open.
-- Every stub change is undone in this file and checked: the reader's role settings equal the saved ones, the
-- column grant is back, the lock session is rolled back and closed; afterwards a run is `trusted` again. The
-- stub is reset first and last (remote writes commit outside this transaction).
-- Tenancy rows are inserted here and rolled back (spec M-3): bf…01 → stub A, bf…02 → Y, bf…03 → X (owner a…01);
-- links df…01/02/03 (pulled in id order). X's business revokes consent and has hand-landed rows (no pull), so
-- the A2-15 block runs before any run_pull in this session (run_pull keeps the xact lock until the rollback).
-- Hosted dev (`app.test_target = 'hosted'`): everything skips (behaviour against the stub only).
-- Helpers return the first value as text or 'ERROR <sqlstate>' / 'RAISED <sqlstate>' (never a message).
begin;
select plan(28);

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

create function pg_temp.x(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Like x(), but also catches query_canceled (OTHERS does not), so a 57014 cannot abort the whole file.
create function pg_temp.xc(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(nullif(r, ''), 'ok');
exception
  when query_canceled then return 'RAISED ' || sqlstate;
  when others then return 'RAISED ' || sqlstate;
end $$;

create function pg_temp.as_rw(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  execute p_sql into r;
  reset role;
  return r;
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

-- A command (no result set) at the stub: 'admin' (one-off) or an open connection name.
create function pg_temp.src_exec(p_target text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_exec(
    case p_target when 'admin' then current_setting('t05.admin_dsn', true) else p_target end, p_sql);
  reset role;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- p_dsn_setting: 't05.admin_dsn' (stub admin) or 't05.advisor_dsn' (second advisor session).
create function pg_temp.open(p_name text, p_dsn_setting text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect(p_name, current_setting(p_dsn_setting, true));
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

-- This session's open dblink connections, sorted, or 'none'.
create function pg_temp.conns() returns text language sql as $$
  select pg_temp.as_rw($q$select coalesce((select string_agg(c, ',' order by c)
                                             from unnest(replica_dblink.dblink_get_connections()) c), 'none')$q$) $$;

create function pg_temp.run() returns text language sql as $$
  select pg_temp.xc($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) $$;

-- The latest run: '<status>|<finished>' and per link of this file '<status>|<sqlstate>' in link order.
create function pg_temp.last_run() returns text language sql as $$
  select pg_temp.q($q$select r.status || '|' || (r.finished_at is not null)::text || ';' || coalesce((
      select string_agg(c.status || '|' || coalesce(c.error_sqlstate, '-'), ',' order by c.link_id)
        from src_tally.replica_company_run c
       where c.run_id = r.id and c.link_id in ('df000000-0000-4000-8000-000000000001', 'df000000-0000-4000-8000-000000000002')), 'none')
     from src_tally.replica_run r order by r.id desc limit 1$q$) $$;

-- Rows of one company: company|masters|vouchers|ledger lines|inventory lines|sync_runs.
create function pg_temp.landed(p_company uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from src_tally.company where source_company_id = %1$L),
      (select count(*) from src_tally.master where source_company_id = %1$L),
      (select count(*) from src_tally.voucher where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_ledger_line where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_inventory_line where source_company_id = %1$L),
      (select count(*) from src_tally.sync_run where source_company_id = %1$L))$f$, p_company)) $$;

create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|RAISED|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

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
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;
-- The reader's role settings as the reader script left them (restored and compared at the end).
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.reader_cfg', coalesce(pg_temp.src('admin',
      $q$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.must(current_setting('t05.reader_cfg', true)) ~ 'statement_timeout=30s', true,
          'precondition: the reader role carries statement_timeout=30s from the reader script') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('bf000000-0000-4000-8000-000000000001', 'Faults Test A (test)', 'electronics', 'retailer', 'KA'),
      ('bf000000-0000-4000-8000-000000000002', 'Faults Test Y (test)', 'electronics', 'retailer', 'KA'),
      ('bf000000-0000-4000-8000-000000000003', 'Faults Test X (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('bf000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner'),
      ('bf000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('df000000-0000-4000-8000-000000000001', 'bf000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics'),
      ('df000000-0000-4000-8000-000000000002', 'bf000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000005', 'electronics'),
      ('df000000-0000-4000-8000-000000000003', 'bf000000-0000-4000-8000-000000000003', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version, granted_at, revoked_at) values
      ('bf000000-0000-4000-8000-000000000001', 'tally', 'test-v1', now() - interval '10 days', null),
      ('bf000000-0000-4000-8000-000000000002', 'tally', 'test-v1', now() - interval '10 days', null),
      ('bf000000-0000-4000-8000-000000000003', 'tally', 'test-v1', now() - interval '10 days', now());
    -- X's business: hand-landed rows + state (no pull in this session yet, so the run lock is free)
    insert into src_tally.company (source_company_id, name, batch_id) values
      ('5c000000-0000-4000-8000-000000000004', 'Stub Partial X', 1);
    insert into src_tally.master (source_company_id, guid, source_id, master_type, name, is_deleted, data, batch_id) values
      ('5c000000-0000-4000-8000-000000000004', 'x-grp-001', '5d000000-0000-4000-8000-000000000001', 'group', 'X Sundry Debtors', false, '{}', 1);
    insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
                                   last_trusted_at, trusted_as_of) values
      ('df000000-0000-4000-8000-000000000003', 'bf000000-0000-4000-8000-000000000003', 1, now(), 'trusted',
       now() - interval '3 hours', now(), now() - interval '3 hours')$$), 'ok',
    'setup: A and Y linked with consent; X linked, consent revoked, with landed rows and a trusted state') end;

-- ============================================================================================================
-- A2-15: maintain() waits for the run lock
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.open('t05f_lock', 't05.advisor_dsn'), 'OK', 'second advisor session opened') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.src('t05f_lock', $$select pg_try_advisory_lock(hashtextextended('aiba.src_tally.run_pull', 0))::text$$), 'true',
          'the second session holds the run lock') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000004') || ';'
          || pg_temp.q($$select count(*)::text from app.replica_state where business_id = 'bf000000-0000-4000-8000-000000000003'$$),
          '1|1|0|0|0|0;1', 'non-vacuity: X''s business has landed rows and a state row to purge') end;
select set_config('lock_timeout', '300ms', true) where not pg_temp.hosted();
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.m1', pg_temp.xc('select src_tally.maintain()::text'), true);
    perform set_config('t05.m1', current_setting('t05.m1') || ';' || coalesce(pg_temp.q($q$select status || '|' || coalesce(error_sqlstate, '-')
      from src_tally.replica_run where trigger = 'cron' order by id desc limit 1$q$), 'no cron run'), true);
  end if;
end $$;
select set_config('lock_timeout', '0', true) where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else matches(current_setting('t05.m1', true), '55P03',
               'A2-15: maintain() waits for the run lock held by another session (lock wait timed out: 55P03, raised or recorded)') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000004'), '1|1|0|0|0|0',
          'A2-15: while another session holds the run lock, maintain() deletes none of the revoking business''s rows') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select count(*)::text from app.replica_state where business_id = 'bf000000-0000-4000-8000-000000000003'$$)
          || '|' || pg_temp.q($$select (purged_at is null)::text from app.source_consent where business_id = 'bf000000-0000-4000-8000-000000000003'$$),
          '1|true', 'A2-15: replica_state kept and purged_at still null (nothing purged under the lock)') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.src('t05f_lock', $$select pg_advisory_unlock(hashtextextended('aiba.src_tally.run_pull', 0))::text$$) || '|'
          || pg_temp.close('t05f_lock'), 'true|closed', 'the second session releases the lock and closes') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.xc('select src_tally.maintain()::text') || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000004') || ';'
          || pg_temp.q($$select count(*)::text from app.replica_state where business_id = 'bf000000-0000-4000-8000-000000000003'$$) || ';'
          || pg_temp.q($$select (purged_at is not null)::text from app.source_consent where business_id = 'bf000000-0000-4000-8000-000000000003'$$),
          'ok;0|0|0|0|0|0;0;true', 'A2-15 non-vacuity: with the lock free, maintain() purges X''s business') end;

-- ============================================================================================================
-- First pull (unblocked): A and Y trusted
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || ';' || pg_temp.last_run(), 'ok;ok|true;trusted|-,trusted|-', 'first pull: A and Y trusted, run ok') end;

-- ============================================================================================================
-- Error at the source: the reader's column grant on tally_companies.last_status revoked, then restored
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec('admin', 'revoke select (last_status) on public.tally_companies from aiba_tally_reader'), 'ok',
          'setup: the reader''s SELECT on tally_companies.last_status revoked at the stub') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || ';' || pg_temp.last_run(), 'failed;failed|true;failed|42501,failed|42501',
          'source error (42501 at the source): run_pull returns failed, each company failed with 42501') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.conns(), 'none', 'no dblink connection stays open after an error at the source') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec('admin', 'grant select (last_status) on public.tally_companies to aiba_tally_reader') || '|'
          || pg_temp.src('admin', $$select has_column_privilege('aiba_tally_reader', 'public.tally_companies', 'last_status', 'SELECT')::text$$),
          'ok|true', 'restore: the reader''s column grant is back') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || ';' || pg_temp.last_run(), 'ok;ok|true;trusted|-,trusted|-',
          'with the grant back a run is trusted again (A and Y): A''s state is trusted before the timeout case') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.a', pg_temp.landed('5c000000-0000-4000-8000-000000000001'), true);
    perform set_config('t05.a_trusted', coalesce(pg_temp.q($q$select last_trusted_at::text || '|' || trusted_as_of::text
      from app.replica_state where link_id = 'df000000-0000-4000-8000-000000000001'$q$), 'NULL'), true);
  end if;
end $$;

-- ============================================================================================================
-- A2-16: statement timeout at the source (reader statement_timeout 300 ms + a lock that makes Q1 wait)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec('admin', $$alter role aiba_tally_reader set statement_timeout = '300ms'$$), 'ok',
          'setup: the reader''s statement_timeout set to 300 ms at the stub') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.open('t05f_block', 't05.admin_dsn') || '|' || pg_temp.src_exec('t05f_block', 'begin') || '|'
          || pg_temp.src_exec('t05f_block', 'lock table public.tally_companies in access exclusive mode'), 'OK|ok|ok',
          'setup: a stub-admin session holds an ACCESS EXCLUSIVE lock on tally_companies (Q1 must wait)') end;
do $$ begin
  if not pg_temp.hosted() then perform set_config('t05.r16', pg_temp.run(), true); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec('t05f_block', 'rollback') || '|' || pg_temp.close('t05f_block'), 'ok|closed',
          'restore: the lock session rolls back and closes') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(current_setting('t05.r16', true), 'failed',
          'A2-16: a statement timeout at the source does not raise out of run_pull (returns failed)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.last_run(), 'failed|true;failed|57014,failed|57014',
          'A2-16: the run is recorded (failed, finished) and each company is failed with 57014') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.q($$select last_status || '|' || last_trusted_at::text || '|' || trusted_as_of::text
                         from app.replica_state where link_id = 'df000000-0000-4000-8000-000000000001'$$),
          pg_temp.must(current_setting('t05.a', true)) || ';failed|' || pg_temp.must(current_setting('t05.a_trusted', true)),
          'A2-16: A keeps its last trusted snapshot and last_trusted_at; its state is failed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.conns(), 'none', 'A2-16: no dblink connection stays open after a timeout at the source') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec('admin', $$alter role aiba_tally_reader set statement_timeout = '30s'$$) || '|'
          || pg_temp.src('admin', $$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$$),
          'ok|' || pg_temp.must(current_setting('t05.reader_cfg', true)),
          'restore: the reader''s role settings equal the saved ones (statement_timeout 30s)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || ';' || pg_temp.last_run(), 'ok;ok|true;trusted|-,trusted|-',
          'after the restores a run is trusted again (A and Y)') end;

-- ============================================================================================================
-- The stub is as before
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$$)
          || ';' || pg_temp.src('admin', $$select has_column_privilege('aiba_tally_reader', 'public.tally_companies', 'last_status', 'SELECT')::text$$)
          || ';' || pg_temp.src('admin', $$select count(*)::text from pg_locks l join pg_class c on c.oid = l.relation
                                           where c.relname = 'tally_companies' and l.mode = 'AccessExclusiveLock'$$),
          pg_temp.must(current_setting('t05.reader_cfg', true)) || ';true;0',
          'stub restored: reader role settings, column grant, no lock left on tally_companies') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;

select * from finish();
rollback;
