-- 02 spec amendment A2 items 1 (null voucher_type), 17 and 20, plus review nit N-7 (stub reset restores the
-- reader role). Added after the steps 6–10 review (2026-12-22).
-- N-7   stub_admin.reset() also restores the reader role's settings and column grants (from the reader script
--       stored in stub_admin.reader_script), so a faults file that aborts mid-way cannot poison later files:
--       the reader's statement_timeout is set to 300 ms and its SELECT on tally_companies.last_status revoked,
--       then reset() alone must bring both back. A manual restore follows (checked), so a red run leaves the
--       stub clean.
-- A2-17 connection bounds. (a) A URI-form DSN (built from the reader DSN, and proven to connect on its own) is
--       refused: every pulled company `failed` with 22023, 0 source queries, nothing landed, no dblink
--       connection left. (b) The bounds are APPENDED, so they override the caller's DSN: each of the six
--       keywords set to an invalid value on the reader DSN makes a plain dblink_connect fail (08001, checked
--       per keyword), yet run_pull with all six invalid values lands every company `trusted`, because the
--       later valid keywords win. This proves all six keywords are appended after the DSN; their VALUES are
--       checked only in the function source (c, flagged: last resort, the client socket options cannot be
--       observed from the server). (d) A closed port at the source: each company `failed` 08001, run_pull
--       returns `failed` well within 15 s and records its run finished, no connection left open, earlier
--       trusted state kept. The run lock is a transaction lock, so its release is at commit and cannot be
--       seen inside this (rolled back) transaction; "released" is shown as "run_pull returned and finished
--       its run". Not tested here: a black-holed address (the local docker network answers unknown hosts at
--       once or after ~3 s of ARP, so no address hangs reliably here or in CI; the 10 s connect_timeout is
--       in (c)). (e) maintain()'s lock wait is bounded at 15 min: function source or proconfig names
--       lock_timeout with 15 min (flagged: source text, waiting 15 min is not an option). The existing A2-15
--       case in 05_replica_faults_test sets lock_timeout = 300 ms and still expects 55P03, so a caller's
--       shorter lock_timeout must keep working (a `set lock_timeout = '15min'` clause on the function would
--       override it and make that case wait 15 min).
-- A2-1  a voucher with a null voucher_type at the source (seeded on stub Y with one ledger and one inventory
--       line, then the stub is reset) is keyed "(none)" in recon.source and recon.replica, in the vouchers,
--       ledger_lines and inventory_lines sections, and no section has an empty-string key; Y stays trusted.
-- A2-20 a link that vanishes during a run does not discard the other companies' results. A test-only trigger
--       on src_tally.replica_company_run (created and rolled back here) fires when link 1's row is written:
--       (a) it deletes link 2's app.source_link row (consent still open) ⇒ links 1 and 3 trusted, link 2
--       skipped (no row), run `ok`, finished, no error; (b) it deletes business 3 (its consent first: the
--       consent FK is ON DELETE RESTRICT, so a business with consent cannot be deleted) ⇒ links 1 and 2
--       trusted, link 3 has no row, run `ok`.
-- A3    T when no sync has succeeded (2026-12-23): stub C linked as be…04 / de…04 (see that section's header).
-- Tenancy rows are inserted here and rolled back (spec M-3): be…01 → stub A, be…02 → Y, be…03 → X (owner
-- a…01); links de…01/02/03 (pulled in id order). Vault secrets `tally_t05r_*` are created in this
-- transaction and rolled back. The stub is reset first and last (remote writes commit outside this transaction).
-- Hosted dev (`app.test_target = 'hosted'`): only the two function-source checks run.
-- Helpers return the first value as text or 'ERROR <sqlstate>' / 'RAISED <sqlstate>' (never a message, never a DSN).
begin;
select plan(34);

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

-- Also catches query_canceled, so a 57014 cannot abort the whole file.
create function pg_temp.xc(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(nullif(r, ''), 'ok');
exception
  when query_canceled then return 'RAISED ' || sqlstate;
  when others then return 'RAISED ' || sqlstate;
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

create function pg_temp.src_exec(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_exec(current_setting('t05.admin_dsn', true), p_sql);
  reset role;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Connect as the writer with a DSN kept in a setting (never printed), then disconnect: 'OK' or 'ERROR <sqlstate>'.
create function pg_temp.try_connect(p_dsn_setting text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect('t05r_try', current_setting(p_dsn_setting, true));
  perform replica_dblink.dblink_disconnect('t05r_try');
  reset role;
  return r;
exception when others then
  begin
    if 't05r_try' = any (coalesce(replica_dblink.dblink_get_connections(), '{}')) then
      perform replica_dblink.dblink_disconnect('t05r_try');
    end if;
  exception when others then null;
  end;
  return 'ERROR ' || sqlstate;
end $$;

-- This session's open dblink connections, sorted, or 'none'.
create function pg_temp.conns() returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select coalesce((select string_agg(c, ',' order by c) from unnest(replica_dblink.dblink_get_connections()) c), 'none') into r;
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.run(p_secret text) returns text language sql as $$
  select pg_temp.xc(format('select src_tally.run_pull(%L, %L)', 'test', p_secret)) $$;

-- The latest run: '<status>|<finished>|<error_sqlstate or ->' and per link of this file
-- '<status>|<sqlstate or ->|<source_queries>' in link order (absent links are left out).
create function pg_temp.last_run() returns text language sql as $$
  select pg_temp.q($q$select r.status || '|' || (r.finished_at is not null)::text || '|' || coalesce(r.error_sqlstate, '-') || ';'
     || coalesce((select string_agg(right(c.link_id::text, 1) || ':' || c.status || '|' || coalesce(c.error_sqlstate, '-') || '|'
                                    || coalesce(c.source_queries::text, 'null'), ',' order by c.link_id)
        from src_tally.replica_company_run c
       where c.run_id = r.id and c.link_id::text like 'de000000-%'), 'none')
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

-- One keyword's value from a keyword/value DSN (quoted values unquoted). Never printed.
create function pg_temp.kv(p_dsn text, p_key text) returns text language sql immutable as $$
  select case when m[1] ~ '^''.*''$' then replace(replace(substr(m[1], 2, length(m[1]) - 2), '\''', ''''), '\\', '\')
              else m[1] end
    from regexp_matches(p_dsn, '(?:^|\s)' || p_key || '\s*=\s*(''(?:[^''\\]|\\.)*''|\S+)') m $$;

-- Percent-encoding for a URI component (every byte outside the unreserved set).
create function pg_temp.pct(p text) returns text language sql immutable as $$
  select coalesce(string_agg(case when c ~ '^[A-Za-z0-9_.~-]$' then c
                                  else regexp_replace(upper(encode(convert_to(c, 'UTF8'), 'hex')), '(..)', '%\1', 'g') end,
                             '' order by i), '')
    from regexp_split_to_table(p, '') with ordinality t(c, i) $$;

-- Local only: DSNs from Vault, read as postgres before any role switch, parked in settings. Never printed.
do $$
declare d text;
begin
  if not pg_temp.hosted() then
    perform set_config('t05.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
    d := coalesce((select decrypted_secret from vault.decrypted_secrets where name = 'tally_source_dsn_ci'), '');
    perform set_config('t05.reader_dsn', d, true);
    perform set_config('t05.uri_dsn', 'postgresql://' || pg_temp.pct(pg_temp.kv(d, 'user')) || ':'
      || pg_temp.pct(coalesce(pg_temp.kv(d, 'password'), '')) || '@' || coalesce(pg_temp.kv(d, 'host'), '') || ':'
      || coalesce(pg_temp.kv(d, 'port'), '5432') || '/' || pg_temp.pct(pg_temp.kv(d, 'dbname')), true);
    perform set_config('t05.bad_keepalives', d || ' keepalives=bogus', true);
    perform set_config('t05.bad_keepalives_idle', d || ' keepalives_idle=bogus', true);
    perform set_config('t05.bad_keepalives_interval', d || ' keepalives_interval=bogus', true);
    perform set_config('t05.bad_keepalives_count', d || ' keepalives_count=bogus', true);
    perform set_config('t05.bad_tcp_user_timeout', d || ' tcp_user_timeout=bogus', true);
    perform set_config('t05.bad_all', d || ' keepalives=bogus keepalives_idle=bogus'
      || ' keepalives_interval=bogus keepalives_count=bogus tcp_user_timeout=bogus', true);
    perform set_config('t05.closed_dsn', d || ' port=1', true);
  end if;
end $$;

-- ============================================================================================================
-- Stub reset at the start; N-7 reset() restores the reader role
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.reader_cfg', coalesce(pg_temp.src('admin',
      $q$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec($$alter role aiba_tally_reader set statement_timeout = '300ms'$$) || '|'
          || pg_temp.src_exec('revoke select (last_status) on public.tally_companies from aiba_tally_reader') || '|'
          || pg_temp.src('admin', $$select ((select rolconfig::text from pg_roles where rolname = 'aiba_tally_reader') <> $$
                                  || quote_literal(pg_temp.must(current_setting('t05.reader_cfg', true)))
                                  || $$ and not has_column_privilege('aiba_tally_reader', 'public.tally_companies', 'last_status', 'SELECT'))::text$$),
          'ok|ok|true', 'setup N-7: the reader''s statement_timeout changed and its last_status grant revoked at the stub') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$) || ';'
          || pg_temp.src('admin', $$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$$) || ';'
          || pg_temp.src('admin', $$select has_column_privilege('aiba_tally_reader', 'public.tally_companies', 'last_status', 'SELECT')::text$$),
          'reset;' || pg_temp.must(current_setting('t05.reader_cfg', true)) || ';true',
          'N-7: stub_admin.reset() alone restores the reader''s role settings and column grants') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec($$alter role aiba_tally_reader set statement_timeout = '30s'$$) || '|'
          || pg_temp.src_exec('grant select (last_status) on public.tally_companies to aiba_tally_reader') || '|'
          || pg_temp.src('admin', $$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$$) || '|'
          || pg_temp.src('admin', $$select has_column_privilege('aiba_tally_reader', 'public.tally_companies', 'last_status', 'SELECT')::text$$),
          'ok|ok|' || pg_temp.must(current_setting('t05.reader_cfg', true)) || '|true',
          'restore (manual, in case reset() did not): reader settings and grant as saved') end;

-- ============================================================================================================
-- Setup: tenancy rows and test-only Vault secrets (rolled back)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('be000000-0000-4000-8000-000000000001', 'Review Test A (test)', 'electronics', 'retailer', 'KA'),
      ('be000000-0000-4000-8000-000000000002', 'Review Test Y (test)', 'electronics', 'retailer', 'KA'),
      ('be000000-0000-4000-8000-000000000003', 'Review Test X (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('be000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('de000000-0000-4000-8000-000000000001', 'be000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics'),
      ('de000000-0000-4000-8000-000000000002', 'be000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000005', 'electronics'),
      ('de000000-0000-4000-8000-000000000003', 'be000000-0000-4000-8000-000000000003', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version, granted_at) values
      ('be000000-0000-4000-8000-000000000001', 'tally', 'test-v1', now() - interval '10 days'),
      ('be000000-0000-4000-8000-000000000002', 'tally', 'test-v1', now() - interval '10 days'),
      ('be000000-0000-4000-8000-000000000003', 'tally', 'test-v1', now() - interval '10 days');
    select vault.create_secret(current_setting('t05.uri_dsn'), 'tally_t05r_uri');
    select vault.create_secret(current_setting('t05.bad_all'), 'tally_t05r_bad_all');
    select vault.create_secret(current_setting('t05.closed_dsn'), 'tally_t05r_closed')$$), 'ok',
    'setup: A, Y, X linked with open consent; 3 test-only Vault secrets (uri, bad_all, closed)') end;

-- ============================================================================================================
-- A2-17 (a): a URI-form DSN is refused (22023), no connection made
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.try_connect('t05.uri_dsn'), 'OK',
          'precondition: the URI-form DSN reaches the stub (a plain dblink_connect with it works)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_t05r_uri') || ';' || pg_temp.last_run(),
          'failed;failed|true|-;1:failed|22023|0,2:failed|22023|0,3:failed|22023|0',
          'A2-17: a URI-form DSN is refused: each company failed with 22023 and 0 source queries, the run failed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000001') || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000005')
          || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000004') || ';' || pg_temp.conns(),
          '0|0|0|0|0|0;0|0|0|0|0|0;0|0|0|0|0|0;none',
          'A2-17: after the URI-form DSN nothing landed and no dblink connection is open') end;

-- ============================================================================================================
-- A2-17 (b): the six bounds are appended after the DSN (they override the caller's values)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(',', pg_temp.try_connect('t05.reader_dsn'),
                    pg_temp.try_connect('t05.bad_keepalives'), pg_temp.try_connect('t05.bad_keepalives_idle'),
                    pg_temp.try_connect('t05.bad_keepalives_interval'), pg_temp.try_connect('t05.bad_keepalives_count'),
                    pg_temp.try_connect('t05.bad_tcp_user_timeout')),
          'OK,ERROR 08001,ERROR 08001,ERROR 08001,ERROR 08001,ERROR 08001',
          'precondition: the reader DSN connects, and each of the 5 socket keywords set to an invalid value breaks it (08001)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_t05r_bad_all') || ';' || regexp_replace(pg_temp.last_run(), '\|[0-9]+(,|$)', '|n\1', 'g'),
          'ok;ok|true|-;1:trusted|-|n,2:trusted|-|n,3:trusted|-|n',
          'A2-17: with the 5 socket keywords invalid in the stored DSN every company is trusted: pull_company appends them after it') end;

-- ============================================================================================================
-- A2-17 (c): the bound values (function source; flagged: last resort)
-- ============================================================================================================
select ok(coalesce(position(' connect_timeout=10 keepalives=1 keepalives_idle=30 keepalives_interval=10 keepalives_count=3 tcp_user_timeout=60000'
                            in pg_get_functiondef('src_tally.pull_company(bigint, uuid, text)'::regprocedure)) > 0, false),
          'A2-17 (source text): pull_company appends exactly '' connect_timeout=10 keepalives=1 keepalives_idle=30 keepalives_interval=10 keepalives_count=3 tcp_user_timeout=60000''');

-- ============================================================================================================
-- A2-17 (d): a closed port at the source fails each company with 08001 at once; run_pull returns
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.a_trusted', coalesce(pg_temp.q($q$select last_trusted_at::text || '|' || trusted_as_of::text
      from app.replica_state where link_id = 'de000000-0000-4000-8000-000000000001'$q$), 'NULL'), true);
    perform set_config('t05.a', pg_temp.landed('5c000000-0000-4000-8000-000000000001'), true);
    perform set_config('t05.t0', clock_timestamp()::text, true);
    perform set_config('t05.closed', pg_temp.run('tally_t05r_closed'), true);
    perform set_config('t05.closed_s', extract(epoch from clock_timestamp() - current_setting('t05.t0')::timestamptz)::text, true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(current_setting('t05.closed', true) || ';' || regexp_replace(pg_temp.last_run(), '\|[0-9]+(,|$)', '|n\1', 'g') || ';'
          || (current_setting('t05.closed_s', true)::numeric < 15)::text,
          'failed;failed|true|-;1:failed|08001|n,2:failed|08001|n,3:failed|08001|n;true',
          'A2-17: a closed port: each company failed 08001, run_pull returns failed (run finished) within 15 s') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.conns() || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000001') || ';'
          || coalesce(pg_temp.q($$select last_status || '|' || last_trusted_at::text || '|' || trusted_as_of::text
                                  from app.replica_state where link_id = 'de000000-0000-4000-8000-000000000001'$$), 'NULL'),
          'none;' || pg_temp.must(current_setting('t05.a', true)) || ';failed|' || pg_temp.must(current_setting('t05.a_trusted', true)),
          'A2-17: after the closed port no connection is open and A keeps its trusted snapshot and last_trusted_at') end;

-- ============================================================================================================
-- A2-17 (e): maintain()'s lock wait is bounded at 15 min (source text or proconfig; flagged)
-- ============================================================================================================
select ok(coalesce((select coalesce(array_to_string(p.proconfig, ' '), '') || ' ' || pg_get_functiondef(p.oid)
                      from pg_proc p where p.oid = 'src_tally.maintain()'::regprocedure)
                   ~* 'lock_timeout[^;]*(15\s*min|900\s*s\M|900000)', false),
          'A2-17 (source text): maintain() bounds its run-lock wait with lock_timeout = 15 min');

-- ============================================================================================================
-- A2-1: a null voucher_type is keyed "(none)" on both sides
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec($$
    insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger, amount,
        narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
    values ('5e000005-0000-4000-8000-000000000099', '5c000000-0000-4000-8000-000000000005', '5b000005-0000-4000-8000-000000000000',
            'y-vch-null-type', null, 'Y-N-1', date '2026-12-15', 'Y Stub Customer', 250.00, 'private note y', 99, false, false, false,
            '{}', now() - interval '5 hours');
    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit, bill_allocations,
        cost_allocations, company_id)
    values ('5e000005-0000-4000-8000-000000000099', '5b000005-0000-4000-8000-000000000000', 1, 'Y Stub Sales', 250.00, false, null, null,
            '5c000000-0000-4000-8000-000000000005');
    insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate, amount, godown,
        batch_allocations, company_id)
    values ('5e000005-0000-4000-8000-000000000099', '5b000005-0000-4000-8000-000000000000', 1, 'Y Stub Item', 2, 'Nos', 125, 250,
            'Main Location', null, '5c000000-0000-4000-8000-000000000005')$$), 'ok',
    'setup A2-1: stub Y gets a voucher with a null voucher_type, one ledger line and one inventory line') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_source_dsn_ci') || ';' || regexp_replace(pg_temp.last_run(), '\|[0-9]+(,|$)', '|n\1', 'g'),
          'ok;ok|true|-;1:trusted|-|n,2:trusted|-|n,3:trusted|-|n', 'A2-1: with the null-type voucher Y is still trusted (run ok)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|',
            coalesce(recon #> '{source,vouchers,(none)}' = '{"count": 1, "amount": 250, "deleted": 0, "optional": 0, "cancelled": 0}', false),
            coalesce(recon #> '{replica,vouchers,(none)}' = '{"count": 1, "amount": 250, "deleted": 0, "optional": 0, "cancelled": 0}', false),
            coalesce(recon #> '{source,ledger_lines,(none)}' = '{"count": 1, "amount": 250}', false),
            coalesce(recon #> '{replica,ledger_lines,(none)}' = '{"count": 1, "amount": 250}', false),
            coalesce(recon #> '{source,inventory_lines,(none)}' = '{"count": 1, "amount": 250, "quantity": 2}', false),
            coalesce(recon #> '{replica,inventory_lines,(none)}' = '{"count": 1, "amount": 250, "quantity": 2}', false))
         from src_tally.replica_company_run
        where link_id = 'de000000-0000-4000-8000-000000000002' and run_id = (select max(id) from src_tally.replica_run)$$),
          't|t|t|t|t|t',
          'A2-1: the null voucher_type is keyed "(none)" in vouchers, ledger_lines and inventory_lines, on both sides') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text from src_tally.replica_company_run c,
                       lateral (values ('source'), ('replica')) s(side),
                       lateral (values ('masters'), ('vouchers'), ('ledger_lines'), ('inventory_lines')) k(section)
                      where c.link_id = 'de000000-0000-4000-8000-000000000002' and c.run_id = (select max(id) from src_tally.replica_run)
                        and c.recon #> array[s.side, k.section] ? ''$$),
          '0', 'A2-1: no recon section has an empty-string key') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$) || '|'
          || pg_temp.src('admin', $$select count(*)::text from public.tally_vouchers where voucher_type is null$$), 'reset|0',
          'restore: stub reset after A2-1 (no null-type voucher left)') end;

-- ============================================================================================================
-- A2-20: a link that vanishes during a run (test-only trigger, rolled back)
-- ============================================================================================================
create function pg_temp.t05_vanish() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_setting('t05.vanish', true) = 'link' then
    delete from app.source_link where id = 'de000000-0000-4000-8000-000000000002';
  elsif current_setting('t05.vanish', true) = 'business' then
    delete from app.source_consent where business_id = 'be000000-0000-4000-8000-000000000003';
    delete from app.business where id = 'be000000-0000-4000-8000-000000000003';
  end if;
  perform set_config('t05.vanish', '', true);
  return null;
end $$;
select case when pg_temp.hosted() then skip('hosted: no trigger is created', 1)
  else is(pg_temp.x($$create trigger t05_vanish after insert on src_tally.replica_company_run for each row
                       when (new.link_id = 'de000000-0000-4000-8000-000000000001') execute function pg_temp.t05_vanish()$$), 'ok',
          'setup A2-20: test-only trigger: when link 1''s row is written it deletes the target named in t05.vanish') end;

do $$ begin if not pg_temp.hosted() then perform set_config('t05.vanish', 'link', true); end if; end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_source_dsn_ci') || ';' || regexp_replace(pg_temp.last_run(), '\|[0-9]+(,|$)', '|n\1', 'g') || ';'
          || pg_temp.q($$select count(*)::text from app.source_link where id = 'de000000-0000-4000-8000-000000000002'$$),
          'ok;ok|true|-;1:trusted|-|n,3:trusted|-|n;0',
          'A2-20: link 2 deleted during the run (consent open): links 1 and 3 keep their trusted results, link 2 skipped, run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.conns(), 'none', 'A2-20: no dblink connection stays open after the vanished link') end;

do $$ begin if not pg_temp.hosted() then perform set_config('t05.vanish', 'business', true); end if; end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_source_dsn_ci') || ';' || pg_temp.q($$select concat_ws('|', r.status, r.finished_at is not null,
              coalesce(r.error_sqlstate, '-'),
              (select c.status from src_tally.replica_company_run c where c.run_id = r.id and c.link_id = 'de000000-0000-4000-8000-000000000001'),
              (select count(*) from src_tally.replica_company_run c where c.run_id = r.id and c.link_id = 'de000000-0000-4000-8000-000000000003'),
              (select count(*) from app.business where id = 'be000000-0000-4000-8000-000000000003'))
            from src_tally.replica_run r order by r.id desc limit 1$$),
          'ok;ok|t|-|trusted|0|0',
          'A2-20: business 3 deleted during the run: link 1 keeps its trusted result, link 3 skipped, run ok') end;

-- ============================================================================================================
-- A3: T when no sync has succeeded (stub C, linked here as be…04 / de…04, owner a…01; rolled back)
-- (1) C has sync_runs but none successful (one failed, one running; its success run deleted) plus a recent
--     tally_companies.last_synced_at and a recent voucher synced_at: the copy is `trusted`, but T is null:
--     run row source_last_sync_at null, lag null; replica_state trusted_as_of and source_last_sync_at null;
--     header `not_synced` with a null as_of (not "synced 10 min ago" from the fallbacks).
-- (2) a success run then lands: T = its finished_at (run row and trusted_as_of), header `fresh`, as_of = T.
--     lag stays null: the previous trusted_as_of was null, so this is a "first T" (A2 item 3).
-- (3) the source then loses its success runs (only failed/running left): T null again ⇒ trusted_as_of null,
--     header back to `not_synced`, as_of null. replica_state.source_last_sync_at keeps the old T (the upsert
--     coalesces it), so it disagrees with trusted_as_of: reported (diag), not asserted (flagged to the architect).
-- A company with NO sync_runs at all keeps the two fallbacks: 05_replica_pull_test AC-1 cases X
-- (last_synced_at) and Y (newest synced_at), runs 1–4.
-- ============================================================================================================
create function pg_temp.c_run() returns text language sql as $$
  select coalesce(pg_temp.q($q$select concat_ws('|', c.status,
              coalesce(to_char(c.source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'NULL'),
              coalesce(c.lag_seconds::text, 'NULL'), c.source_sync_running)
         from src_tally.replica_company_run c
        where c.link_id = 'de000000-0000-4000-8000-000000000004' and c.run_id = (select max(id) from src_tally.replica_run)$q$),
         'no row') $$;
create function pg_temp.c_state() returns text language sql as $$
  select coalesce(pg_temp.q($q$select concat_ws('|', s.last_status, s.last_trusted_at is not null,
              coalesce(to_char(s.trusted_as_of at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'NULL'),
              coalesce(to_char(s.source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'NULL'))
         from app.replica_state s where s.link_id = 'de000000-0000-4000-8000-000000000004'$q$), 'no row') $$;
-- Header for be…04 as its owner: '<freshness_status>|<as_of UTC or NULL>'.
create function pg_temp.c_hdr() returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-4000-8000-000000000001',
                     'role', 'authenticated')::text, true);
  set local role authenticated;
  select h.freshness_status || '|' || coalesce(to_char(h.as_of at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'NULL')
    into r from metrics.today_header('be000000-0000-4000-8000-000000000004') h;
  reset role;
  return coalesce(r, 'no row');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
-- C's latest successful finished_at at the stub (UTC text) or 'NULL'.
create function pg_temp.c_success() returns text language sql as $$
  select coalesce(pg_temp.src('admin', $q$select coalesce(to_char(max(finished_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'NULL')
                                 from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000003'
                                  and status = 'success'$q$), 'NULL') $$;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('be000000-0000-4000-8000-000000000004', 'Review Test C (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('be000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('de000000-0000-4000-8000-000000000004', 'be000000-0000-4000-8000-000000000004', 'tally', '5c000000-0000-4000-8000-000000000003', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version, granted_at) values
      ('be000000-0000-4000-8000-000000000004', 'tally', 'test-v1', now() - interval '10 days')$$), 'ok',
    'setup A3: business be…04 (owner a…01) linked to stub C with open consent') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec($$
    delete from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000003';
    insert into public.sync_runs (company_id, trigger, status, started_at, finished_at) values
      ('5c000000-0000-4000-8000-000000000003', 'auto', 'failed', now() - interval '65 minutes', now() - interval '60 minutes'),
      ('5c000000-0000-4000-8000-000000000003', 'auto', 'running', now() - interval '5 minutes', null);
    update public.tally_companies set last_synced_at = now() - interval '10 minutes' where id = '5c000000-0000-4000-8000-000000000003';
    update public.tally_vouchers set synced_at = now() - interval '5 minutes' where company_id = '5c000000-0000-4000-8000-000000000003'$$)
          || '|' || pg_temp.src('admin', $$select concat_ws('|',
               (select count(*) from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000003'),
               (select count(*) from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000003' and status = 'success'),
               (select last_synced_at > now() - interval '15 minutes' from public.tally_companies where id = '5c000000-0000-4000-8000-000000000003'),
               (select max(synced_at) > now() - interval '15 minutes' from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000003'))$$),
          'ok|2|0|t|t',
          'setup A3 (1): stub C has 2 sync_runs (failed, running), none successful, and recent last_synced_at and synced_at') end;

-- (1) runs exist, none succeeded
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_source_dsn_ci') || ';' || pg_temp.c_run(), 'ok;trusted|NULL|NULL|t',
          'A3 (1): C with only failed/running runs is trusted, but T (source_last_sync_at) is null, lag null, sync running') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.c_state(), 'trusted|t|NULL|NULL',
          'A3 (1): replica_state trusted with last_trusted_at set, trusted_as_of and source_last_sync_at null (no fallback)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.c_hdr(), 'not_synced|NULL',
          'A3 (1): header not_synced with a null as_of (not "synced" from last_synced_at or synced_at)') end;

-- (2) a success run lands
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec($$insert into public.sync_runs (company_id, trigger, status, started_at, finished_at) values
            ('5c000000-0000-4000-8000-000000000003', 'manual', 'success', now() - interval '95 seconds', now() - interval '90 seconds')$$)
          || '|' || (pg_temp.c_success() <> 'NULL')::text,
          'ok|true', 'setup A3 (2): stub C gets a success run (finished clock − 90 s)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_source_dsn_ci') || ';' || pg_temp.c_run(),
          'ok;trusted|' || pg_temp.c_success() || '|NULL|t',
          'A3 (2): after a success run T = its finished_at; lag null (the previous trusted_as_of was null)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(pg_temp.c_state(), '|', 3) || ';' || pg_temp.c_hdr(),
          pg_temp.c_success() || ';fresh|' || pg_temp.c_success(),
          'A3 (2): trusted_as_of = the success run''s finished_at; header fresh with as_of = that time') end;

-- (3) the source loses its success runs
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src_exec($$delete from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000003'
                               and status = 'success'$$) || '|' || pg_temp.c_success(),
          'ok|NULL', 'setup A3 (3): stub C loses its success run (failed and running runs left)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run('tally_source_dsn_ci') || ';' || pg_temp.c_run() || ';' || split_part(pg_temp.c_state(), '|', 3)
          || ';' || pg_temp.c_hdr(),
          'ok;trusted|NULL|NULL|t;NULL;not_synced|NULL',
          'A3 (3): success runs gone at the source: T null, trusted_as_of null, header back to not_synced with no as_of') end;
select diag('A3 (3) flagged, not asserted: replica_state after losing T = ' || pg_temp.c_state()
            || ' (last_status|last_trusted|trusted_as_of|source_last_sync_at; the upsert coalesces source_last_sync_at)')
 where not pg_temp.hosted();

-- ============================================================================================================
-- The stub is as before
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$) || ';'
          || pg_temp.src('admin', $$select coalesce(rolconfig::text, 'NULL') from pg_roles where rolname = 'aiba_tally_reader'$$) || ';'
          || pg_temp.src('admin', $$select has_column_privilege('aiba_tally_reader', 'public.tally_companies', 'last_status', 'SELECT')::text$$),
          'reset;' || pg_temp.must(current_setting('t05.reader_cfg', true)) || ';true', 'stub reset at the end; reader role as saved') end;

select * from finish();
rollback;
