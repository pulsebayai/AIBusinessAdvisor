-- 03 cdm-mapping, plan step 11: concurrency across sessions (spec §Test strategy 3).
--   AC-2  atomic publish: session S2 (dblink, `tally_advisor_dsn_ci`) runs `begin; run_pull; run_mapping('test')` on a
--         changed copy (variant a1) and leaves its transaction open. This session (S1) then reads F's cdm counts and
--         sums, the Sales closing, app.area_result, app.mapping_state.published_run_id and F's link runs: all exactly the
--         previous published state (base F). After S2 commits, S1 reads the new state in full (Sales 24,000.01, sales
--         fails), and the run id, the area results and the row counts agree (published_run_id = the run's mapped link
--         run = the run_id of the changed sales answer; that run's area_check rows are all there; counts unchanged).
--   AC-11(c) across sessions: S2 maps a changed copy (back to base) with a test trigger on cdm.ledger (created inside
--         S2's transaction, so no other session ever sees it) that commits a bump of app.replica_state.last_run_id
--         through a THIRD session mid-mapping → the guard raises AIB21: link `retry`, run `partial`, nothing published
--         (published_run_id, Sales closing, area_result unchanged); the next run maps it (cause retry, published).
-- Committed rows (the only 07 file, sorted last): S2 commits fixed-id tenancy rows (business b67…06 → link d67…06
-- → stub company F, open consent), F's landing copy and the history rows of its own runs. They are deleted FIRST and
-- LAST (checked: 0 rows left), by id or by a link run of d67…06 only, so other files' rows and runs are never touched.
-- Run lock: S2 holds the cdm run lock at SESSION level from before the first commit to after the last mapping, so
-- local pg_cron cannot map d67…06 meanwhile, and S2's own run_mapping calls take it re-entrantly; S1 never maps.
-- No polling and no sleep: every step is a synchronous dblink call. Lock waits are bounded (lock_timeout 10 s).
-- Expected values are literals (spec §Test strategy 2: F has 10 ledgers, 24 vouchers, 32 lines, 6 bills, 15
-- allocations; Sales closing 24,000.00; a1 = 24,000.01 fails sales only; 61 area_check rows per mapped run in 03a,
-- 70 in 03b; stock not_built in 03a, P4).
-- Hosted dev (`app.test_target = 'hosted'`): every case skips with the reason (P6: this file commits rows).
begin;
select plan(29);

create temp table c_kv (k text primary key, v text) on commit drop;

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.put(p_k text, p_v text) returns void language sql as $$
  insert into pg_temp.c_kv values (p_k, p_v) on conflict (k) do update set v = excluded.v $$;
create function pg_temp.get(p_k text) returns text language sql stable as $$
  select coalesce((select v from pg_temp.c_kv where k = p_k), 'unset') $$;

-- One statement through a one-off connection: 'admin' = the stub admin DSN, 'advisor' = a new advisor session
-- (autocommit). Returns the first column of the rows, '\n'-joined.
create function pg_temp.once(p_target text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(
    current_setting(case p_target when 'admin' then 't07.admin_dsn' else 't07.advisor_dsn' end, true), p_sql) as t(x text);
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

-- A read of committed data through a fresh advisor session (autocommit). S1 reads this way, so this transaction
-- never holds a lock on a cdm or app table (S2's DROP TRIGGER needs ACCESS EXCLUSIVE on cdm.ledger).
create function pg_temp.r(p_sql text) returns text language sql as $$ select pg_temp.once('advisor', p_sql) $$;

-- S2: the named connection t07_s2 (one advisor session for the whole file).
create function pg_temp.s2(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink('t07_s2', p_sql) as t(x text);
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.s2x(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  r := replica_dblink.dblink_exec('t07_s2', p_sql);
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.close_s2() returns text language plpgsql as $$
begin
  set local role replica_writer;
  if 't07_s2' = any (coalesce(replica_dblink.dblink_get_connections(), '{}')) then
    perform replica_dblink.dblink_disconnect('t07_s2');
  end if;
  reset role;
  return 'closed';
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

-- Deletes every committed row of this file (fixed ids; history only where a run touched link d67…06), then
-- returns what is left: business|link|consent|cdm rows|state rows|mapping runs|replica runs|landing company F.
create function pg_temp.cleanup() returns text language sql as $f$
  select pg_temp.once('advisor', $c$
    set lock_timeout = '10s';
    delete from cdm.mapping_run r where exists (select from cdm.mapping_link_run lr where lr.run_id = r.id
                                                  and lr.link_id = 'd6700000-0000-4000-8000-000000000006');
    delete from cdm.mapping_link_run where link_id = 'd6700000-0000-4000-8000-000000000006';
    delete from src_tally.replica_run r where exists (select from src_tally.replica_company_run c where c.run_id = r.id
                                                        and c.link_id = 'd6700000-0000-4000-8000-000000000006');
    delete from app.source_consent where business_id = 'b6700000-0000-4000-8000-000000000006';
    delete from app.business where id = 'b6700000-0000-4000-8000-000000000006';
    delete from src_tally.company c where c.source_company_id = '5c000000-0000-4000-8000-000000000006'
      and not exists (select from app.source_link l where l.source_company_id = c.source_company_id and l.unlinked_at is null);
    select concat_ws('|',
      (select count(*) from app.business where id = 'b6700000-0000-4000-8000-000000000006'),
      (select count(*) from app.source_link where id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from app.source_consent where business_id = 'b6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.ledger where link_id = 'd6700000-0000-4000-8000-000000000006')
        + (select count(*) from cdm.voucher where link_id = 'd6700000-0000-4000-8000-000000000006')
        + (select count(*) from cdm.bill where link_id = 'd6700000-0000-4000-8000-000000000006')
        + (select count(*) from cdm.area_check where link_id = 'd6700000-0000-4000-8000-000000000006')
        + (select count(*) from cdm.check_issue where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from app.mapping_state where link_id = 'd6700000-0000-4000-8000-000000000006')
        + (select count(*) from app.area_result where link_id = 'd6700000-0000-4000-8000-000000000006')
        + (select count(*) from app.replica_state where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.mapping_link_run where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.replica_company_run where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.company where source_company_id = '5c000000-0000-4000-8000-000000000006'))
  $c$) $f$;

-- What S1 sees of F's published state (committed data only):
-- 'ledger|voucher|voucher_line|bill|bill_allocation|Σ closing|Sales closing|area_result|published_run_id|link runs'.
create function pg_temp.state() returns text language sql as $$
  select pg_temp.r($q$select concat_ws('|',
      (select count(*) from cdm.ledger where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.voucher where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.voucher_line where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.bill where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.bill_allocation where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select coalesce(sum(tally_closing_balance), 0) from cdm.ledger where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select tally_closing_balance from cdm.ledger where link_id = 'd6700000-0000-4000-8000-000000000006' and source_record_id = 'f-led-01'),
      (select string_agg(area || '=' || case when passed then 't' else 'f' end, ',' order by area collate "C")
         from app.area_result where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select published_run_id from app.mapping_state where link_id = 'd6700000-0000-4000-8000-000000000006'),
      (select count(*) from cdm.mapping_link_run where link_id = 'd6700000-0000-4000-8000-000000000006'))$q$) $$;

-- Field n of state().
create function pg_temp.sf(p_state text, p_n int) returns text language sql immutable as $$
  select split_part(p_state, '|', p_n) $$;

-- Expected area_result string (P4): base F all six ledger areas pass; stock not_built in 03a, passes in 03b.
create function pg_temp.areas(p_sales boolean) returns text language sql stable as $$
  select 'bills=t,cash_bank=t,other=t,party_balances=t,purchases=t,sales=' || case when p_sales then 't' else 'f' end
         || ',stock=' || case when app.cdm_mapping_version() ~ '^03[bc]\.' then 't' else 'f' end $$;
create function pg_temp.checks_per_run() returns text language sql stable as $$
  select case when app.cdm_mapping_version() ~ '^03[bc]\.' then '70' else '61' end $$;

-- The latest link run of d67…06: 'status:cause:error' (S1 view).
create function pg_temp.last_link_run() returns text language sql as $$
  select pg_temp.r($q$select status || ':' || cause || ':' || coalesce(error_sqlstate, 'null') from cdm.mapping_link_run
                       where link_id = 'd6700000-0000-4000-8000-000000000006' order by run_id desc limit 1$q$) $$;

-- Local only: DSNs from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t07.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
    perform set_config('t07.advisor_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                     where name = 'tally_advisor_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Cleanup first, stub, S2
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is(pg_temp.cleanup(), '0|0|0|0|0|0|0|0', 'cleanup first: no committed row of this file is left (tenancy, cdm, state, history, F''s copy)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.once('admin', $$select 'reset' from stub_admin.reset()$$) || '|'
          || pg_temp.once('admin', $$select 'loaded' from stub_admin.load_f('base')$$), 'reset|loaded', 'stub reset; base F loaded at the stub') end;
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is((select (set_config('lock_timeout', '10s', true) is not null)::text) || '|'
          || (select replica_dblink.dblink_connect('t07_s2', current_setting('t07.advisor_dsn', true))) || '|'
          || pg_temp.s2($$select set_config('lock_timeout', '10s', false) || '|' || pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0))::text || 'locked|'
                         || (set_config('t07.dsn', (select decrypted_secret from vault.decrypted_secrets where name = 'tally_advisor_dsn_ci'), false) is not null)::text$$),
          'true|OK|10s|locked|true', 'S2 connected; it holds the cdm run lock at session level (local pg_cron cannot map meanwhile)') end;
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is(pg_temp.s2x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6700000-0000-4000-8000-000000000006', 'Concurrency Test F (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6700000-0000-4000-8000-000000000006', 'b6700000-0000-4000-8000-000000000006', 'tally', '5c000000-0000-4000-8000-000000000006', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6700000-0000-4000-8000-000000000006', 'tally', 'test-v1')$$) || '|'
          || pg_temp.r($$select count(*)::text from app.source_link where id = 'd6700000-0000-4000-8000-000000000006'$$),
          'INSERT 0 1|1', 'S2 commits the tenancy rows (business b67…06 → link d67…06 → stub F, open consent); S1 sees the link') end;

-- ============================================================================================================
-- First publish (committed by S2): base F
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull (P6)', 1)
  else is(pg_temp.s2($$select src_tally.run_pull('test', 'tally_source_dsn_ci')$$) || '|' || pg_temp.s2($$select cdm.run_mapping('test')$$)
          || '|' || pg_temp.last_link_run(), 'ok|ok|mapped:new_link:null', 'S2 pulls and maps base F (autocommit): mapped, cause new_link') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('st1', pg_temp.state());
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(array_to_string((string_to_array(pg_temp.get('st1'), '|'))[1:5], '|') || '|' || pg_temp.sf(pg_temp.get('st1'), 7) || '|'
          || pg_temp.sf(pg_temp.get('st1'), 8) || '|' || pg_temp.sf(pg_temp.get('st1'), 10),
          '10|24|32|6|15|24000.0000|' || pg_temp.areas(true) || '|1',
          'S1 sees the first publish: 10 ledgers, 24 vouchers, 32 lines, 6 bills, 15 allocations, Sales 24,000.00, all six ledger areas pass, 1 link run') end;

-- ============================================================================================================
-- AC-2: S2 maps a changed copy and holds its transaction open
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.once('admin', $$select 'loaded' from stub_admin.load_f('a1')$$), 'loaded', 'variant a1 (Sales closing 24,000.01) loaded at the stub') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.s2x('begin') || '|' || pg_temp.s2($$select src_tally.run_pull('test', 'tally_source_dsn_ci')$$) || '|'
          || pg_temp.s2($$select cdm.run_mapping('test')$$) || '|'
          || pg_temp.s2(format($f$select tally_closing_balance::text || '|' || (select (published_run_id > %s)::text from app.mapping_state
                                     where link_id = 'd6700000-0000-4000-8000-000000000006')
                                   from cdm.ledger where link_id = 'd6700000-0000-4000-8000-000000000006' and source_record_id = 'f-led-01'$f$,
                                 pg_temp.sf(pg_temp.get('st1'), 9)))
          || '|' || pg_temp.s2($$select txid_current_if_assigned() is not null$$),
          'BEGIN|ok|ok|24000.0100|true|t',
          'AC-2: S2 began, pulled a1 and mapped it (run ok, inside S2 Sales is 24,000.01 and a new run is published); its transaction is still open') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.state(), pg_temp.get('st1'),
          'AC-2: while S2 is open, S1 sees the previous state in full: counts, sums, Sales closing, area_result, published_run_id, link runs') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.r($$select count(*)::text from cdm.mapping_run r where r.id > $$ || pg_temp.sf(pg_temp.get('st1'), 9)
                    || $$ and exists (select from cdm.mapping_link_run lr where lr.run_id = r.id and lr.link_id = 'd6700000-0000-4000-8000-000000000006')$$),
          '0', 'AC-2: S1 sees neither S2''s new mapping run nor its link run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.s2x('commit'), 'COMMIT', 'AC-2: S2 commits') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('st2', pg_temp.state());
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(array_to_string((string_to_array(pg_temp.get('st2'), '|'))[1:5], '|') || '|' || pg_temp.sf(pg_temp.get('st2'), 7) || '|'
          || pg_temp.sf(pg_temp.get('st2'), 8) || '|' || pg_temp.sf(pg_temp.get('st2'), 10),
          '10|24|32|6|15|24000.0100|' || pg_temp.areas(false) || '|2',
          'AC-2: after the commit S1 sees the new state in full: same counts, Sales 24,000.01, sales fails (a1), 2 link runs') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is((pg_temp.sf(pg_temp.get('st2'), 6)::numeric - pg_temp.sf(pg_temp.get('st1'), 6)::numeric)::text || '|'
          || (pg_temp.sf(pg_temp.get('st2'), 9)::bigint > pg_temp.sf(pg_temp.get('st1'), 9)::bigint)::text,
          '0.0100|true', 'AC-2: Σ closing moved by exactly 0.01 and published_run_id is a newer run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.r($$select concat_ws('|',
              (select (m.published_run_id = lr.run_id)::text from app.mapping_state m, cdm.mapping_link_run lr
                where m.link_id = 'd6700000-0000-4000-8000-000000000006' and lr.link_id = m.link_id
                  and lr.run_id = (select max(run_id) from cdm.mapping_link_run where link_id = m.link_id)),
              (select status || ':' || cause from cdm.mapping_link_run where link_id = 'd6700000-0000-4000-8000-000000000006'
                order by run_id desc limit 1),
              (select (r.run_id = m.published_run_id)::text from app.area_result r join app.mapping_state m on m.link_id = r.link_id
                where r.link_id = 'd6700000-0000-4000-8000-000000000006' and r.area = 'sales'),
              (select count(*) from app.area_result r join app.mapping_state m on m.link_id = r.link_id
                where r.link_id = 'd6700000-0000-4000-8000-000000000006' and r.run_id > m.published_run_id),
              (select count(*) from cdm.area_check c join app.mapping_state m on m.link_id = c.link_id and c.run_id = m.published_run_id
                where c.link_id = 'd6700000-0000-4000-8000-000000000006'),
              (select status from cdm.mapping_run where id = (select published_run_id from app.mapping_state
                                                               where link_id = 'd6700000-0000-4000-8000-000000000006')))$$),
          'true|mapped:changed|true|0|' || pg_temp.checks_per_run() || '|ok',
          'AC-2: run id, results and counts agree: published_run_id = the latest (mapped, changed) link run = the changed sales answer''s run_id, no answer from a later run, all its area_check rows, the run ok') end;

-- ============================================================================================================
-- AC-11(c) across sessions: a third session commits a replica_state bump mid-mapping → retry, nothing published
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.once('admin', $$select 'loaded' from stub_admin.load_f('base')$$) || '|'
          || pg_temp.s2($$select src_tally.run_pull('test', 'tally_source_dsn_ci')$$),
          'loaded|ok', 'base F loaded again and pulled by S2 (committed): the copy changed back') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('rs_before', pg_temp.r($q$select last_run_id::text from app.replica_state where link_id = 'd6700000-0000-4000-8000-000000000006'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.s2x('begin') || '|'
          || pg_temp.s2x($t$create function pg_temp.t07_bump() returns trigger language plpgsql security definer set search_path = '' as $b$
                begin
                  perform replica_dblink.dblink_exec(current_setting('t07.dsn'),
                    'set lock_timeout = ''10s''; update app.replica_state set last_run_id = last_run_id + 1 where link_id = ''d6700000-0000-4000-8000-000000000006''');
                  return null;
                end $b$$t$) || '|'
          || pg_temp.s2x($t$create trigger t07_bump after insert or update on cdm.ledger for each row
                            when (new.link_id = 'd6700000-0000-4000-8000-000000000006') execute function pg_temp.t07_bump()$t$),
          'BEGIN|CREATE FUNCTION|CREATE TRIGGER', 'AC-11(c): S2 begins and creates (uncommitted) a trigger on cdm.ledger that commits a replica_state bump through a third session') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.s2($$select cdm.run_mapping('test')$$) || '|' || pg_temp.s2x('drop trigger t07_bump on cdm.ledger') || '|' || pg_temp.s2x('commit'),
          'partial|DROP TRIGGER|COMMIT', 'AC-11(c): S2''s mapping ends partial; the trigger is dropped before S2 commits') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.r($$select (last_run_id - $$ || pg_temp.get('rs_before') || $$)::text from app.replica_state where link_id = 'd6700000-0000-4000-8000-000000000006'$$),
          '1', 'AC-11(c): the third session''s bump was committed mid-mapping (replica_state.last_run_id + 1)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.last_link_run() || '|' || pg_temp.r($$select last_status || '|' || coalesce(last_error_sqlstate, 'null') from app.mapping_state
                                                       where link_id = 'd6700000-0000-4000-8000-000000000006'$$),
          'retry:changed:AIB21|retry|AIB21', 'AC-11(c): the link ends retry (AIB21 in the link run and in mapping_state)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(array_to_string((string_to_array(pg_temp.state(), '|'))[1:9], '|'),
          array_to_string((string_to_array(pg_temp.get('st2'), '|'))[1:9], '|'),
          'AC-11(c): nothing published: counts, sums, Sales closing (24,000.01), area_result and published_run_id are those of the a1 publish') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.r($$select count(*)::text from cdm.area_check where run_id = (select max(run_id) from cdm.mapping_link_run
                                                                               where link_id = 'd6700000-0000-4000-8000-000000000006')$$),
          '0', 'AC-11(c): the retry run wrote no area_check row (A1-3)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.s2($$select cdm.run_mapping('test')$$) || '|' || pg_temp.last_link_run(), 'ok|mapped:retry:null',
          'AC-11(c): the next run maps the link (cause retry)') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('st4', pg_temp.state());
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(array_to_string((string_to_array(pg_temp.get('st4'), '|'))[1:5], '|') || '|' || pg_temp.sf(pg_temp.get('st4'), 7) || '|'
          || pg_temp.sf(pg_temp.get('st4'), 8) || '|' || (pg_temp.sf(pg_temp.get('st4'), 9)::bigint > pg_temp.sf(pg_temp.get('st2'), 9)::bigint)::text,
          '10|24|32|6|15|24000.0000|' || pg_temp.areas(true) || '|true',
          'AC-11(c): published: Sales back to 24,000.00, every ledger area passes, a newer published_run_id') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.r($$select (m.mapped_replica_run_id = s.last_run_id and m.seen_replica_run_id = s.last_run_id and m.mapped_as_of = s.trusted_as_of)::text
                       from app.mapping_state m join app.replica_state s on s.link_id = m.link_id
                      where m.link_id = 'd6700000-0000-4000-8000-000000000006'$$),
          'true', 'AC-11(c): the published state records the replica run it read (the bumped last_run_id) and its as-of') end;

-- ============================================================================================================
-- End: S2 releases the lock; cleanup last; stub reset
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is(pg_temp.s2($$select pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0))::text$$) || '|' || pg_temp.close_s2(),
          'true|closed', 'S2 releases the cdm run lock and closes') end;
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is(pg_temp.r($$select count(*)::text from cdm.mapping_link_run where link_id = 'd6700000-0000-4000-8000-000000000006'$$), '4',
          'non-vacuity before cleanup: 4 committed link runs of d67…06 (new_link, changed, retry, retry)') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('runs_before', pg_temp.r($q$select (select count(*) from cdm.mapping_run where trigger = 'test') || '|'
                                                       || (select count(*) from src_tally.replica_run where trigger = 'test')$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is(pg_temp.cleanup(), '0|0|0|0|0|0|0|0', 'cleanup last: no committed row of this file is left') end;
select case when pg_temp.hosted() then skip('hosted: this file commits rows; never on hosted (P6)', 1)
  else is(pg_temp.r($$select ((select count(*) from cdm.mapping_run where trigger = 'test') + 4) || '|'
                       || ((select count(*) from src_tally.replica_run where trigger = 'test') + 3)$$), pg_temp.get('runs_before'),
          'cleanup deleted exactly this file''s 4 mapping runs and 3 replica runs (other runs are untouched)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.once('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;

select * from finish();
rollback;
