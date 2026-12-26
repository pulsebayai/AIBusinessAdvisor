-- 03 cdm-mapping, plan step 10 (M11 + cdm.purge_link): consent revoke and unlink delete a link's cdm rows in the
-- transaction that deletes its landing copy (AC-10, all clauses); isolation (AC-4); stable ids after a purge and a
-- full re-pull (AC-13). Spec §Data model M10/M11, design/m10 (purge_link), design/m11.
--   AC-10 (1) consent revoked → area_status gives no_data/no_consent for all 7 areas at once, before any job, while
--             the cdm rows are still there.
--         (2) the next run_pull purges the link: its cdm records (ledger, voucher, voucher_line, bill,
--             bill_allocation), app.mapping_state, app.area_result, cdm.area_check and cdm.check_issue rows are all
--             gone together with the landing copy; cdm.mapping_link_run keeps its rows and counters (counts only).
--             Same transaction: with a test trigger refusing the mapping_state delete, run_pull fails and BOTH the
--             landing copy and every cdm row stay (nothing half-purged); without it, both go.
--         (3) unlink → area_status gives no_data/no_link at once; maintain() removes the same rows.
--         (4) cdm.purge_link on an active link with open consent and no purge pending raises AIB22 (as postgres and
--             as replica_writer, its real caller) and deletes nothing.
--         (5) revoke and re-grant before the next pull: that pull is ok (not failed), still purges the link
--             (`purged` row, cdm rows and copy gone), another business's pull in the same run is trusted; the next
--             pull lands it afresh and the next mapping maps it (cause new_link).
--         (6) maintain() without a DSN (run_pull() returns not_configured and purges nothing) purges a revoked link.
--         (7) a purge waiting on the link lock (held by a second advisor session) fails with 55P03 under
--             lock_timeout 300 ms, both when called directly and inside maintain() (its run is recorded failed,
--             SQLSTATE 55P03).
--   AC-4  business B (stub A) keeps every cdm, check, area_result, mapping_state and link-run row (xmin) while F is
--         mapped (a changed copy) and purged, and while purge_link refuses B; authenticated reads area_result and
--         mapping_state only for its own businesses. replica_writer's privileges are in 06_cdm_shape_test STEP 10.
--   AC-13 after purge + re-pull + re-map, every record id of F equals the id before the purge (twice).
--   A1-12(d) right after the purge (F's replica_state row gone, link still active) map_link returns busy and writes
--         nothing (no mapping_state row recreated, no link run).
-- Businesses (rolled back): b64…06 → stub F (link d64…06, owner a…01), b64…01 → stub A (link d64…01, no member;
-- "B" of AC-4), b64…04 → stub X (link d64…04, owner a…01), b64…0e → no source company, unlinked (link d64…0e).
-- Expected values are literals (spec §Test strategy 2: F has 10 ledgers, 24 vouchers, 32 lines, 6 bills, 15
-- allocations; 61 area_check rows per mapped link in 03a, 70 in 03b, A1-3), never computed by cdm.* functions.
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last; the cdm run lock at
-- session level before any mapping, released at the end; history filtered by trigger `test`. The 55P03 cases come
-- first: map_link and purge_link take transaction-level link locks that this transaction then holds to its end.
-- Hosted dev (`app.test_target = 'hosted'`): the function check runs; every case that writes skips with the reason.
-- Helpers return the value as text or 'ERROR <sqlstate>', so a missing function fails each assertion by name.
begin;
select plan(51);

create temp table p_kv (k text primary key, v text) on commit drop;

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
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

create function pg_temp.put(p_k text, p_v text) returns void language sql as $$
  insert into pg_temp.p_kv values (p_k, p_v) on conflict (k) do update set v = excluded.v $$;
create function pg_temp.get(p_k text) returns text language sql stable as $$
  select coalesce((select v from pg_temp.p_kv where k = p_k), 'unset') $$;

create function pg_temp.as_role(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;

-- p_target 'admin' (one-off connection from the stub admin DSN) or the name of an open dblink connection.
create function pg_temp.src(p_target text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(
    case p_target when 'admin' then current_setting('t10.admin_dsn', true) else p_target end, p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.open_advisor(p_name text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_connect(p_name, current_setting('t10.advisor_dsn', true));
  reset role;
  return r;
exception when others then
  reset role;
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
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.load_f(p_variant text) returns text language sql as $$
  select pg_temp.src('admin', format('select ''loaded'' from stub_admin.load_f(%L)', p_variant)) $$;

-- run_pull's result | the status of each given link in that run ('-' when it has no row there), ','-joined.
create function pg_temp.pull(p_links uuid[]) returns text language plpgsql as $$
declare r text; v_run bigint; s text;
begin
  r := pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$);
  select max(id) into v_run from src_tally.replica_run;
  select string_agg(coalesce((select c.status from src_tally.replica_company_run c where c.run_id = v_run and c.link_id = l), '-'),
                    ',' order by o) into s
    from unnest(p_links) with ordinality u(l, o);
  return r || '|' || coalesce(s, '');
end $$;

-- Rows of one company in the landing copy: company|masters|vouchers|ledger lines|inventory lines|sync_runs.
create function pg_temp.landed(p_company uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from src_tally.company where source_company_id = %1$L),
      (select count(*) from src_tally.master where source_company_id = %1$L),
      (select count(*) from src_tally.voucher where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_ledger_line where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_inventory_line where source_company_id = %1$L),
      (select count(*) from src_tally.sync_run where source_company_id = %1$L))$f$, p_company)) $$;

-- A link's rows: ledger|voucher|voucher_line|bill|bill_allocation|mapping_state|area_result|area_check rows of its
-- latest run that has any (0 only when none is left)|check_issue (all runs).
create function pg_temp.rows(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from cdm.ledger where link_id = %1$L),
      (select count(*) from cdm.voucher where link_id = %1$L),
      (select count(*) from cdm.voucher_line where link_id = %1$L),
      (select count(*) from cdm.bill where link_id = %1$L),
      (select count(*) from cdm.bill_allocation where link_id = %1$L),
      (select count(*) from app.mapping_state where link_id = %1$L),
      (select count(*) from app.area_result where link_id = %1$L),
      (select count(*) from cdm.area_check where link_id = %1$L
          and run_id = (select max(run_id) from cdm.area_check where link_id = %1$L)),
      (select count(*) from cdm.check_issue where link_id = %1$L))$f$, p_link)) $$;

create function pg_temp.t_issue(p_link uuid) returns text language sql as $$
  select pg_temp.q(format('select (count(*) > 0)::text from cdm.check_issue where link_id = %L', p_link)) $$;

-- The first 8 parts of rows() for a freshly mapped F (P4: 61 area_check rows in 03a, 70 in 03b).
create function pg_temp.f_mapped() returns text language sql stable as $$
  select '10|24|32|6|15|1|7|' || case when app.cdm_mapping_version() ~ '^03[bc]\.' then '70' else '61' end $$;
create function pg_temp.first8(p text) returns text language sql immutable as $$
  select array_to_string((string_to_array(p, '|'))[1:8], '|') $$;

-- Every row of a link with its xmin, per table (AC-4 "unchanged"): md5 over keys and xmin, plus the row count.
create function pg_temp.sig(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) || ':' || md5(coalesce(string_agg(id::text || '/' || xmin::text, ',' order by id), '')) from cdm.ledger where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(id::text || '/' || xmin::text, ',' order by id), '')) from cdm.voucher where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(id::text || '/' || xmin::text, ',' order by id), '')) from cdm.voucher_line where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(id::text || '/' || xmin::text, ',' order by id), '')) from cdm.bill where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(id::text || '/' || xmin::text, ',' order by id), '')) from cdm.bill_allocation where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(link_id::text || '/' || xmin::text, ','), '')) from app.mapping_state where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(area || '/' || xmin::text, ',' order by area), '')) from app.area_result where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(run_id || area || check_code || '/' || xmin::text, ',' order by run_id, area, check_code), ''))
         from cdm.area_check where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(ctid::text || '/' || xmin::text, ',' order by ctid), '')) from cdm.check_issue where link_id = %1$L),
      (select count(*) || ':' || md5(coalesce(string_agg(run_id || '/' || xmin::text, ',' order by run_id), '')) from cdm.mapping_link_run where link_id = %1$L))$f$,
    p_link)) $$;

-- F's record ids (all 5 record tables): count and md5 of the sorted ids; plus how many follow the AC-13 expression.
create function pg_temp.f_ids() returns text language sql as $$
  select pg_temp.q($q$select count(*) || ':' || md5(string_agg(id::text, ',' order by id)) || ':'
                         || count(*) filter (where id = md5('d6400000-0000-4000-8000-000000000006' || '|' || kind || '|' || rid)::uuid)
                       from (select id, 'ledger' kind, source_record_id rid from cdm.ledger where link_id = 'd6400000-0000-4000-8000-000000000006'
                             union all select id, 'voucher', source_record_id from cdm.voucher where link_id = 'd6400000-0000-4000-8000-000000000006'
                             union all select id, 'voucher_line', source_record_id from cdm.voucher_line where link_id = 'd6400000-0000-4000-8000-000000000006'
                             union all select id, 'bill', source_record_id from cdm.bill where link_id = 'd6400000-0000-4000-8000-000000000006'
                             union all select id, 'bill_allocation', source_record_id from cdm.bill_allocation where link_id = 'd6400000-0000-4000-8000-000000000006') t$q$) $$;

-- F's link runs: count and md5 of (run, status, cause, counters), i.e. what must survive a purge.
create function pg_temp.f_link_runs() returns text language sql as $$
  select pg_temp.q($q$select count(*) || ':' || count(*) filter (where status = 'mapped' and rows_inserted is not null) || ':'
                         || md5(coalesce(string_agg(concat_ws('/', run_id, status, cause, rows_inserted, rows_updated, rows_deleted, areas_passed),
                                                    ',' order by run_id), ''))
                       from cdm.mapping_link_run where link_id = 'd6400000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.last_run() returns bigint language sql stable as $$
  select coalesce(max(id), 0) from cdm.mapping_run where trigger = 'test' $$;

-- One run_mapping('test'): '<returned>|<status:cause of each given link in that run, or none>', ','-joined.
create function pg_temp.map(p_links uuid[]) returns text language plpgsql as $$
declare v_before bigint := pg_temp.last_run(); v_after bigint; r text; l text;
begin
  r := pg_temp.q($q$select cdm.run_mapping('test')$q$);
  v_after := pg_temp.last_run();
  if v_after = v_before then
    return r || '|norun';
  end if;
  select string_agg(coalesce((select lr.status || ':' || lr.cause from cdm.mapping_link_run lr where lr.run_id = v_after and lr.link_id = k), 'none'),
                    ',' order by o) into l
    from unnest(p_links) with ordinality u(k, o);
  return r || '|' || l;
end $$;

-- area_status of a business as owner a…01: '<count> <status>/<reason>' (distinct pairs, ','-joined).
create function pg_temp.status(p_business uuid) returns text language sql as $$
  select pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
    format($f$select count(*) || ' ' || string_agg(distinct status || '/' || reason, ',') from app.area_status(%L)$f$, p_business)) $$;

-- Test trigger: refuses the purge's mapping_state delete (security definer, owner postgres, search_path '').
create function pg_temp.t10_refuse() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  raise exception using errcode = 'P0001', message = 'test: refuse the cdm purge';
end $$;

-- Local only: the stub admin and advisor DSNs from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t10.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
    perform set_config('t10.advisor_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                     where name = 'tally_advisor_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- STEP 10: the function exists (red until step 10; structure, so also on hosted)
-- ============================================================================================================
select has_function('cdm', 'purge_link', array['uuid'], 'Function cdm.purge_link(uuid) should exist');

-- ============================================================================================================
-- Setup (local): stub reset, tenancy, base F at the stub
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6400000-0000-4000-8000-000000000006', 'Purge Test F (test)', 'electronics', 'retailer', 'KA'),
      ('b6400000-0000-4000-8000-000000000001', 'Purge Test B (test)', 'electronics', 'retailer', 'KA'),
      ('b6400000-0000-4000-8000-000000000004', 'Purge Test X (test)', 'electronics', 'retailer', 'KA'),
      ('b6400000-0000-4000-8000-00000000000e', 'Purge Test Lock (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('b6400000-0000-4000-8000-000000000006', 'a0000000-0000-4000-8000-000000000001', 'owner'),
      ('b6400000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector, unlinked_at) values
      ('d6400000-0000-4000-8000-000000000006', 'b6400000-0000-4000-8000-000000000006', 'tally', '5c000000-0000-4000-8000-000000000006', 'electronics', null),
      ('d6400000-0000-4000-8000-000000000001', 'b6400000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics', null),
      ('d6400000-0000-4000-8000-000000000004', 'b6400000-0000-4000-8000-000000000004', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics', null),
      ('d6400000-0000-4000-8000-00000000000e', 'b6400000-0000-4000-8000-00000000000e', 'tally', '5c000000-0000-4000-8000-0000000000ee', 'electronics', now());
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6400000-0000-4000-8000-000000000006', 'tally', 'test-v1'),
      ('b6400000-0000-4000-8000-000000000001', 'tally', 'test-v1'),
      ('b6400000-0000-4000-8000-000000000004', 'tally', 'test-v1'),
      ('b6400000-0000-4000-8000-00000000000e', 'tally', 'test-v1')$$), 'ok',
    'setup: F (owner a…01), B = stub A (no member), X (owner a…01) linked with open consent; a 4th link already unlinked') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base'), 'loaded', 'base F loaded at the stub') end;

-- ============================================================================================================
-- AC-10 (7): a purge waiting on the link lock fails with 55P03 under lock_timeout 300 ms (first: this
-- transaction must not hold that link lock itself)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.open_advisor('t10_lock') || '|'
          || pg_temp.src('t10_lock', $$select pg_try_advisory_lock(hashtextextended('aiba.cdm.link:d6400000-0000-4000-8000-00000000000e', 0))::text$$),
          'OK|true', 'AC-10: a second advisor session holds the link lock of the unlinked link (as a running mapping would)') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.q($$select set_config('lock_timeout', '300ms', true)$$) || '|'
          || pg_temp.q($$select cdm.purge_link('d6400000-0000-4000-8000-00000000000e')::text$$),
          '300ms|ERROR 55P03', 'AC-10: cdm.purge_link of that link waits for the link lock and fails with 55P03 under lock_timeout 300 ms') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.x('select src_tally.maintain()') || '|'
          || pg_temp.q($$select status || '|' || coalesce(error_sqlstate, 'null') from src_tally.replica_run
                         where id = (select max(id) from src_tally.replica_run where trigger = 'cron')$$),
          'ok|failed|55P03', 'AC-10/M11: maintain() purges unlinked links through cdm.purge_link: it waits, its run is recorded failed with 55P03, it never raises') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.q($$select set_config('lock_timeout', '0', true)$$) || '|'
          || pg_temp.src('t10_lock', $$select pg_advisory_unlock(hashtextextended('aiba.cdm.link:d6400000-0000-4000-8000-00000000000e', 0))::text$$) || '|'
          || pg_temp.close('t10_lock'), '0|true|closed', 'the second session releases the link lock and closes; lock_timeout back to 0') end;

-- ============================================================================================================
-- First pull and mapping of F, B and X
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no mapping runs, no run lock needed', 1)
  else is(pg_temp.x($$select set_config('lock_timeout', '10s', true); select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0));
                      select set_config('lock_timeout', '0', true)$$), 'ok',
          'cdm run lock taken at session level (local pg_cron cannot map during this file)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.pull(array['d6400000-0000-4000-8000-000000000006', 'd6400000-0000-4000-8000-000000000001', 'd6400000-0000-4000-8000-000000000004']::uuid[]),
          'ok|trusted,trusted,trusted', 'first pull: F, B (stub A) and X trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(array['d6400000-0000-4000-8000-000000000006', 'd6400000-0000-4000-8000-000000000001', 'd6400000-0000-4000-8000-000000000004']::uuid[]),
          'ok|mapped:new_link,mapped:new_link,mapped:new_link', 'first mapping: F, B and X mapped (new_link)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.first8(pg_temp.rows('d6400000-0000-4000-8000-000000000006')) || ' issues>0 '
          || pg_temp.t_issue('d6400000-0000-4000-8000-000000000006'),
          pg_temp.f_mapped() || ' issues>0 true',
          'non-vacuity: F holds 10 ledgers, 24 vouchers, 32 lines, 6 bills, 15 allocations, mapping_state, 7 area results, all area_check rows and check_issue rows') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', (select count(*) > 0 from cdm.ledger where link_id = 'd6400000-0000-4000-8000-000000000004'),
                         (select count(*) > 0 from cdm.voucher where link_id = 'd6400000-0000-4000-8000-000000000004'),
                         (select count(*) from app.area_result where link_id = 'd6400000-0000-4000-8000-000000000004'),
                         (select count(*) from app.mapping_state where link_id = 'd6400000-0000-4000-8000-000000000004'),
                         (select count(*) > 0 from cdm.area_check where link_id = 'd6400000-0000-4000-8000-000000000004'),
                         (select count(*) > 0 from cdm.ledger where link_id = 'd6400000-0000-4000-8000-000000000001'),
                         (select count(*) > 0 from cdm.voucher where link_id = 'd6400000-0000-4000-8000-000000000001'),
                         (select count(*) from app.area_result where link_id = 'd6400000-0000-4000-8000-000000000001'))$$),
          't|t|7|1|t|t|t|7', 'non-vacuity: X and B hold ledgers, vouchers, 7 area results (and X a mapping_state and area_check rows)') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('f_ids', pg_temp.f_ids());
    perform pg_temp.put('b_sig', pg_temp.sig('d6400000-0000-4000-8000-000000000001'));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('f_ids') ~ '^87:[0-9a-f]{32}:87$', true, 'AC-13 baseline: F''s 87 record ids (10 + 24 + 32 + 6 + 15) all follow the md5 expression') end;

-- AC-4: member-only reads on real mapped rows (owner a…01 is a member of F and X, not of B)
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select concat_ws(';',
              (select string_agg(business_id || '=' || n, ',' order by business_id) from (select business_id, count(*) n from app.area_result
                 where business_id in ('b6400000-0000-4000-8000-000000000006', 'b6400000-0000-4000-8000-000000000001', 'b6400000-0000-4000-8000-000000000004')
                 group by business_id) t),
              (select count(*) from app.mapping_state where business_id in ('b6400000-0000-4000-8000-000000000006', 'b6400000-0000-4000-8000-000000000001',
                                                                            'b6400000-0000-4000-8000-000000000004')))$$) || ' / '
          || pg_temp.as_user('a0000000-0000-4000-8000-000000000004', $$select (select count(*) from app.area_result where business_id::text like 'b6400000-%')
                                                                              || ';' || (select count(*) from app.mapping_state where business_id::text like 'b6400000-%')$$),
          'b6400000-0000-4000-8000-000000000004=7,b6400000-0000-4000-8000-000000000006=7;2 / 0;0',
          'AC-4: a member reads area_result and mapping_state of its own 2 businesses only (not B''s); a non-member reads none') end;

-- ============================================================================================================
-- AC-10 (4): purge_link refuses a live link (AIB22) and deletes nothing
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.q($$select cdm.purge_link('d6400000-0000-4000-8000-000000000001')::text$$) || '|'
          || pg_temp.as_role('replica_writer', $$select cdm.purge_link('d6400000-0000-4000-8000-000000000001')::text$$),
          'ERROR AIB22|ERROR AIB22', 'AC-10: cdm.purge_link on B (active, open consent, no purge pending) raises AIB22, as postgres and as replica_writer') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.sig('d6400000-0000-4000-8000-000000000001'), pg_temp.get('b_sig'), 'AC-10/AC-4: the refused purge deleted or touched none of B''s rows (xmin)') end;

-- ============================================================================================================
-- AC-4: B unchanged while F is mapped (a changed copy, variant a1)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.load_f('a1') || '|' || pg_temp.pull(array['d6400000-0000-4000-8000-000000000006', 'd6400000-0000-4000-8000-000000000001']::uuid[]),
          'loaded|ok|trusted,trusted', 'variant a1 (Sales closing 24,000.01) loaded and pulled: F and B trusted') end;
select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.x($$insert into cdm.mapping_run (trigger, status) values ('test', 'running')$$), 'ok',
          'a running test run for mapping F alone (run_mapping would also refresh B''s mapping_state after its pull)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q(format($q$select cdm.map_link(%s, 'd6400000-0000-4000-8000-000000000006', 'changed')$q$, pg_temp.last_run())) || '|'
          || pg_temp.q($$select tally_closing_balance::text from cdm.ledger where link_id = 'd6400000-0000-4000-8000-000000000006' and source_record_id = 'f-led-01'$$),
          'mapped|24000.0100', 'F mapped on its changed copy (Sales closing now 24,000.01)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.sig('d6400000-0000-4000-8000-000000000001'), pg_temp.get('b_sig'), 'AC-4: mapping F left every row of B unchanged (xmin)') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('f_runs', pg_temp.f_link_runs());
  end if;
end $$;

-- ============================================================================================================
-- AC-10 (1): consent revoked → no_consent at once
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_consent set revoked_at = now(), revoked_by = 'a0000000-0000-4000-8000-000000000001'
                       where business_id = 'b6400000-0000-4000-8000-000000000006' and revoked_at is null$$) || ' '
          || pg_temp.status('b6400000-0000-4000-8000-000000000006'),
          'ok 7 no_data/no_consent', 'AC-10: consent revoked → area_status gives no_data/no_consent for all 7 areas at once') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.first8(pg_temp.rows('d6400000-0000-4000-8000-000000000006')), pg_temp.f_mapped(),
          'AC-10: before any job the cdm rows are still there (the status comes from consent, not from a purge)') end;

-- ============================================================================================================
-- AC-10 (2): the next run_pull purges, in the same transaction as the landing delete
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no trigger is created', 1)
  else is(pg_temp.x($$create trigger t10_refuse before delete on app.mapping_state for each row execute function pg_temp.t10_refuse()$$) || '|'
          || pg_temp.pull(array['d6400000-0000-4000-8000-000000000006']::uuid[]),
          'ok|failed|-', 'same transaction: with the mapping_state delete refused, run_pull fails (failed, no company row for F)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000006') || ';' || pg_temp.first8(pg_temp.rows('d6400000-0000-4000-8000-000000000006')) || ';'
          || pg_temp.q($$select count(*) filter (where purged_at is null)::text from app.source_consent
                         where business_id = 'b6400000-0000-4000-8000-000000000006' and revoked_at is not null$$),
          '1|50|25|48|10|1;' || pg_temp.f_mapped() || ';1',
          'same transaction: after the failed run both F''s landing copy and every cdm row are still there, and the consent is not marked purged') end;
select case when pg_temp.hosted() then skip('hosted: no trigger is created', 1)
  else is(pg_temp.x('drop trigger t10_refuse on app.mapping_state'), 'ok', 'the refusing trigger is dropped') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.pull(array['d6400000-0000-4000-8000-000000000006', 'd6400000-0000-4000-8000-000000000001']::uuid[]),
          'ok|purged,trusted', 'AC-10: the next run_pull purges F (purged) and pulls B (trusted)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000006') || ';' || pg_temp.rows('d6400000-0000-4000-8000-000000000006'),
          '0|0|0|0|0|0;0|0|0|0|0|0|0|0|0',
          'AC-10: F''s landing copy and its cdm ledgers, vouchers, lines, bills, allocations, mapping_state, area_result, area_check and check_issue rows are all gone') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.f_link_runs(), pg_temp.get('f_runs'),
          'AC-10: cdm.mapping_link_run keeps F''s rows and their counters (counts only)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(pg_temp.get('f_runs'), ':', 1) || ':' || split_part(pg_temp.get('f_runs'), ':', 2), '2:2',
          'non-vacuity: F has 2 mapped link runs with counters (first mapping, a1)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.status('b6400000-0000-4000-8000-000000000006') || '|'
          || pg_temp.q($$select count(*) filter (where purged_at is not null)::text from app.source_consent
                         where business_id = 'b6400000-0000-4000-8000-000000000006'$$),
          '7 no_data/no_consent|1', 'AC-10: after the purge F still reads no_consent; its consent is marked purged') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.sig('d6400000-0000-4000-8000-000000000001'), pg_temp.get('b_sig'),
          'AC-4/AC-10: purging F left every row of B unchanged (xmin); B''s pull in the purging run was trusted') end;

-- ============================================================================================================
-- A1-12(d) (PR-1 review): a purge has just committed (F's app.replica_state row is gone; its source_link is still
-- active) when map_link reads R0 → map_link returns busy and writes nothing: no mapping_state row comes back, no
-- link run, no area_check row (as A1-10). Called directly with a hand-made running test run, as in 06_cdm_job_test.
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('d_run', pg_temp.q($q$with r as (insert into cdm.mapping_run (trigger, status) values ('test', 'running') returning id)
                                              select id::text from r$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select count(*)::text from app.replica_state where link_id = 'd6400000-0000-4000-8000-000000000006'$$) || '|'
          || pg_temp.q($$select count(*)::text from app.source_link where id = 'd6400000-0000-4000-8000-000000000006' and unlinked_at is null$$) || '|'
          || (pg_temp.get('d_run') ~ '^[0-9]+$')::text || '|'
          || pg_temp.q(format($q$select cdm.map_link(%s, 'd6400000-0000-4000-8000-000000000006', 'changed')$q$, pg_temp.get('d_run'))),
          '0|1|true|busy', 'A1-12(d): after the purge F has no replica_state row but an active link; map_link returns busy and raises nothing') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.rows('d6400000-0000-4000-8000-000000000006') || ';' || pg_temp.t_issue('d6400000-0000-4000-8000-000000000006') || ';'
          || (pg_temp.f_link_runs() = pg_temp.get('f_runs'))::text || ';'
          || pg_temp.q(format($q$select count(*)::text from cdm.mapping_link_run where run_id = %s$q$, pg_temp.get('d_run'))),
          '0|0|0|0|0|0|0|0|0;false;true;0',
          'A1-12(d): busy wrote nothing: no cdm, mapping_state, area_result, area_check or check_issue row for F; its link runs unchanged; none in that run') end;

-- ============================================================================================================
-- AC-13: re-grant, re-pull, re-map → the same ids
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$insert into app.source_consent (business_id, source_system, consent_text_version) values
                       ('b6400000-0000-4000-8000-000000000006', 'tally', 'test-v2')$$) || '|'
          || pg_temp.pull(array['d6400000-0000-4000-8000-000000000006']::uuid[]) || '|'
          || pg_temp.landed('5c000000-0000-4000-8000-000000000006'),
          'ok|ok|trusted|1|50|25|48|10|1', 'consent granted again; the next pull lands F afresh (trusted)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(array['d6400000-0000-4000-8000-000000000006']::uuid[]) || ' ' || pg_temp.first8(pg_temp.rows('d6400000-0000-4000-8000-000000000006')),
          'ok|mapped:new_link ' || pg_temp.f_mapped(), 'F is mapped afresh (cause new_link: its mapping_state was purged)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.f_ids(), pg_temp.get('f_ids'), 'AC-13: after purge + re-pull + re-map every F record id equals the id before the purge') end;

-- ============================================================================================================
-- AC-10 (5): revoke and re-grant before the next pull → that pull still purges; B unaffected; re-pulled, re-mapped
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_consent set revoked_at = now() where business_id = 'b6400000-0000-4000-8000-000000000006' and revoked_at is null;
                       insert into app.source_consent (business_id, source_system, consent_text_version) values
                       ('b6400000-0000-4000-8000-000000000006', 'tally', 'test-v3')$$) || '|'
          || pg_temp.q($$select count(*) filter (where revoked_at is null) || '/' || count(*) filter (where revoked_at is not null and purged_at is null)
                         from app.source_consent where business_id = 'b6400000-0000-4000-8000-000000000006'$$),
          'ok|1/1', 'setup: F revokes and grants again before the next pull (1 open consent, 1 revoked awaiting its purge)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.pull(array['d6400000-0000-4000-8000-000000000006', 'd6400000-0000-4000-8000-000000000001']::uuid[]),
          'ok|purged,trusted', 'AC-10: that pull is ok (purge_link does not refuse), purges F, and B''s pull in the same run is trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000006') || ';' || pg_temp.rows('d6400000-0000-4000-8000-000000000006'),
          '0|0|0|0|0|0;0|0|0|0|0|0|0|0|0', 'AC-10: the re-granted link''s copy and all its cdm, state and check rows were purged') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.pull(array['d6400000-0000-4000-8000-000000000006']::uuid[]) || ' '
          || pg_temp.map(array['d6400000-0000-4000-8000-000000000006']::uuid[]) || ' ' || pg_temp.first8(pg_temp.rows('d6400000-0000-4000-8000-000000000006')),
          'ok|trusted ok|mapped:new_link ' || pg_temp.f_mapped(), 'AC-10: the next pull lands F afresh and the next mapping maps it (new_link)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.f_ids(), pg_temp.get('f_ids'), 'AC-13: after the second purge + re-pull + re-map the ids are still the same') end;

-- ============================================================================================================
-- AC-10 (6): maintain() without a DSN purges a revoked link
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: the dev secret may exist', 1)
  else is(pg_temp.q($$select count(*)::text from vault.secrets where name = 'tally_source_dsn'$$), '0',
          'precondition: no Vault secret tally_source_dsn on the local stack') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_consent set revoked_at = now() where business_id = 'b6400000-0000-4000-8000-000000000006' and revoked_at is null$$) || '|'
          || pg_temp.q('select src_tally.run_pull()') || '|' || pg_temp.first8(pg_temp.rows('d6400000-0000-4000-8000-000000000006')),
          'ok|not_configured|' || pg_temp.f_mapped(), 'F revokes; run_pull() without a DSN returns not_configured and purges nothing') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.x('select src_tally.maintain()') || '|'
          || pg_temp.q($$select status from src_tally.replica_run where id = (select max(id) from src_tally.replica_run where trigger = 'cron')$$) || ';'
          || pg_temp.landed('5c000000-0000-4000-8000-000000000006') || ';' || pg_temp.rows('d6400000-0000-4000-8000-000000000006'),
          'ok|ok;0|0|0|0|0|0;0|0|0|0|0|0|0|0|0', 'AC-10: maintain() without a DSN purges F: copy and all cdm, state and check rows gone') end;

-- ============================================================================================================
-- AC-10 (3): unlink → no_link at once; maintain() removes the same rows
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('x_runs', pg_temp.q($q$select count(*)::text from cdm.mapping_link_run where link_id = 'd6400000-0000-4000-8000-000000000004'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd6400000-0000-4000-8000-000000000004'$$) || ' '
          || pg_temp.status('b6400000-0000-4000-8000-000000000004') || ' '
          || pg_temp.q($$select (count(*) > 0)::text from cdm.ledger where link_id = 'd6400000-0000-4000-8000-000000000004'$$),
          'ok 7 no_data/no_link true', 'AC-10: X unlinked → area_status gives no_data/no_link for all 7 areas at once; its cdm rows are still there') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.x('select src_tally.maintain()') || '|'
          || pg_temp.q($$select status from src_tally.replica_run where id = (select max(id) from src_tally.replica_run where trigger = 'cron')$$) || ';'
          || pg_temp.landed('5c000000-0000-4000-8000-000000000004') || ';' || pg_temp.rows('d6400000-0000-4000-8000-000000000004'),
          'ok|ok;0|0|0|0|0|0;0|0|0|0|0|0|0|0|0', 'AC-10: maintain() removes X''s copy and all its cdm, state and check rows') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select count(*)::text from cdm.mapping_link_run where link_id = 'd6400000-0000-4000-8000-000000000004'$$) || '/' || pg_temp.get('x_runs'),
          '1/1', 'AC-10: X''s link run (counts only) is kept') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select (count(*) > 0)::text || '|' || (select count(*) from app.area_result where link_id = 'd6400000-0000-4000-8000-000000000001')
                       from cdm.ledger where link_id = 'd6400000-0000-4000-8000-000000000001'$$),
          'true|7', 'B, active with open consent, keeps its cdm rows and area results through both maintain() runs') end;

-- ============================================================================================================
-- End (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;
select case when pg_temp.hosted() then skip('hosted: no run lock was taken', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released (session level)') end;

select * from finish();
rollback;
