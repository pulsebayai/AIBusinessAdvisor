-- 03 cdm-mapping: the mapping job (spec §Mapping job: run_mapping, map_link frame, change detection; AC-1, AC-3,
-- AC-11, AC-12, AC-21). One section per plan step:
--   Step 6 (map_link increment 1, job frame), on stub company F (base, then variant a1) through the real 02 pull:
--     AC-11(a) the run lock held by a second advisor session (dblink, `tally_advisor_dsn_ci`) → run_mapping returns
--       `skipped` and records a `skipped` run with no link run. Ordered FIRST: every later run_mapping takes the
--       transaction-level run lock, which this transaction then holds until its rollback (as 05_replica_control).
--     idle before any trusted pull; the cron command text, run by hand, is idle.
--     AC-11(b) the link lock `aiba.cdm.link:<id>` held by the second session → link `busy` (no link run, no
--       mapping_state row), run `partial`; the next call maps it (cause `new_link`). Ordered before the link is ever
--       mapped in this transaction, for the same reason (map_link holds the link lock to commit).
--     first publish: run `ok`; the link run (mapped, new_link, version, replica run, as-of, no lag); mapping_state
--       (published_*, seen = mapped replica run = replica_state.last_run_id, mapped_as_of = trusted_as_of, the
--       fingerprint); the 7 area_result rows (stock = not_built, 0 issues; the six ledger areas carry no reason;
--       their `passed` is NOT asserted: P2 placeholders until step 9). AC-12(d) area_status = not_yet_mapped before.
--     AC-3 an unforced call with nothing to do: `idle`, no row written (mapping_state and area_result xmin equal).
--     AC-12(b) unchanged pull → no run, no link run; refresh: seen = mapped replica run = the new last_run_id.
--     AC-12(c) only the Tally sync time moves (a new successful sync run at the stub, +10 min) → no run, no link run,
--       mapped_as_of = the new trusted_as_of (= old + 10 min), published_run_id unchanged.
--     AC-1 a changing pull (variant a1) → mapped in the next call, cause `changed`, lag_seconds = finished_at − P
--       (P = the pull's replica_company_run.finished_at) within 1 s; a forced re-run on that copy leaves
--       area_result untouched (xmin) while mapping_state records the run.
--     AC-12(d) version change (app.cdm_mapping_version() replaced in this transaction, then restored from its own
--       definition) → cause `version`, the link run carries the new version; cause order forced → new_link →
--       version → retry → changed, each pair once; `retry` status is retried at once.
--     failure: a test trigger on app.area_result raising P0001 → link `failed` + P0001, run `failed`, published
--       state intact; failed < 5 min skipped whatever the cause (here `changed`), no refresh; 4:59 still skipped,
--       5:01 → mapped with cause `retry` (retry before changed). The outer handler: a test trigger on
--       cdm.mapping_run refusing a test run's final ok/partial → run_mapping returns `failed`, never raises, and
--       a failed test run with P0001 is recorded.
--     AC-21 cdm.maintain() deletes a run started 31 days ago with its link run, area_check and check_issue rows;
--       a 29-day-old run and its rows stay.
--   Step 7 (map_link increment 2): AC-11(c) in one session: a test trigger on cdm.ledger bumps
--     app.replica_state.last_run_id while the mapping writes a changed ledger (variant a1 again after base) → guard
--     AIB21 → link `retry`, run `partial`; published_run_id, area_result and cdm.ledger unchanged; mapped (cause
--     retry) at the next call. Red at step 6: no ledger row is written, so the trigger never fires.
--   A1-13 / A1-12 (PR-1 review), after A1-10: check_issue's cap of 200 keeps fail rows ahead of warn rows (B3 in
--     bills, 202 issues on an edited copy); with two more links (d62…07 → stub A, d62…08 → stub X): (b) due links in
--     last_attempt_at order, nulls first, then link id; (a) aiba.cdm_run_budget_ms = 200 and a 0.3 s sleep in a test
--     trigger on cdm.mapping_link_run → no further link started, run partial, the rest mapped next call; forced runs
--     and an unset budget map all; the default 30000 is checked in the definition (not timed); (c) a real
--     statement_timeout (400 ms, set as its own statement so it is armed for the next) cancels d62…08's mapping →
--     link failed 57014, published state intact, no further link, others mapped next call, 5-minute wait; and
--     maintain() keeps a 40-day-old run that is still some link's published_run_id. A1-12(d) is in 06_cdm_purge_test.
-- Test triggers are `security definer`, owned by postgres, `search_path = ''` (cdm_mapper cannot write
-- app.replica_state); they and every other object live only in this rolled-back transaction.
-- Expected values are literals (spec); state fields are compared with the replica_state/run rows they must copy.
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last; the cdm run lock at
-- session level (after AC-11(a)) and released at the end; history filtered by trigger `test` (a real local pg_cron
-- tick records `skipped` cron runs meanwhile). Hosted dev (`app.test_target = 'hosted'`): the function-existence
-- checks run; every case that writes skips with the reason.
-- Business b62…06 (no member) → link d62…06 → stub company F (5c…06), open consent.
-- Helpers return the value as text or 'ERROR <sqlstate>', so a missing function fails each assertion by name.
begin;
select plan(97);

create temp table j_kv (k text primary key, v text) on commit drop;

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
  insert into pg_temp.j_kv values (p_k, p_v) on conflict (k) do update set v = excluded.v $$;
create function pg_temp.get(p_k text) returns text language sql stable as $$
  select coalesce((select v from pg_temp.j_kv where k = p_k), 'unset') $$;

-- p_target 'admin' (one-off connection from the stub admin DSN) or the name of an open dblink connection.
create function pg_temp.src(p_target text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(
    case p_target when 'admin' then current_setting('t06.admin_dsn', true) else p_target end, p_sql) as t(x text);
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
  r := replica_dblink.dblink_connect(p_name, current_setting('t06.advisor_dsn', true));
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

-- run_pull's result | F's status in that run.
create function pg_temp.pull() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) || '|'
      || coalesce(pg_temp.q($q$select status from src_tally.replica_company_run where link_id = 'd6200000-0000-4000-8000-000000000006'
                              and run_id = (select max(id) from src_tally.replica_run)$q$), 'NULL') $$;

create function pg_temp.last_run() returns bigint language sql stable as $$
  select coalesce(max(id), 0) from cdm.mapping_run where trigger = 'test' $$;

-- One run_mapping('test', p_force): '<returned>|<status of the run it recorded, or norun>|<link status:cause, or none>'.
create function pg_temp.map(p_force boolean) returns text language plpgsql as $$
declare v_before bigint := pg_temp.last_run(); v_after bigint; r text; s text; l text;
begin
  r := pg_temp.q(format('select cdm.run_mapping(%L, %L)', 'test', p_force));
  v_after := pg_temp.last_run();
  if v_after = v_before then
    return r || '|norun|none';
  end if;
  select status into s from cdm.mapping_run where id = v_after;
  select coalesce(string_agg(lr.status || ':' || lr.cause, ','), 'none') into l
    from cdm.mapping_link_run lr where lr.run_id = v_after and lr.link_id = 'd6200000-0000-4000-8000-000000000006';
  return r || '|' || s || '|' || l;
end $$;

-- coalesce(bool::text, 'null') for compact comparisons.
create function pg_temp.t(p boolean) returns text language sql immutable as $$ select coalesce(p::text, 'null') $$;

-- mapping_state of the link compared with app.replica_state and a run id:
-- 'last_status|last_run_id=R|error|published_run_id=P|published_version=version|seen=last_run_id|mapped=last_run_id|mapped_as_of=trusted_as_of'.
create function pg_temp.ms(p_last bigint, p_published bigint) returns text language sql as $$
  select pg_temp.q(format($q$select concat_ws('|', coalesce(m.last_status, 'null'), pg_temp.t(m.last_run_id = %s),
      coalesce(m.last_error_sqlstate, 'null'), pg_temp.t(m.published_run_id = %s),
      pg_temp.t(m.published_version = app.cdm_mapping_version()),
      pg_temp.t(m.seen_replica_run_id = s.last_run_id), pg_temp.t(m.mapped_replica_run_id = s.last_run_id),
      pg_temp.t(m.mapped_as_of = s.trusted_as_of))
    from app.mapping_state m left join app.replica_state s on s.link_id = m.link_id
   where m.link_id = 'd6200000-0000-4000-8000-000000000006'$q$, p_last, p_published)) $$;

create function pg_temp.ms_xmin() returns text language sql as $$
  select pg_temp.q($q$select xmin::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$q$) $$;
create function pg_temp.ar_xmin() returns text language sql as $$
  select pg_temp.q($q$select count(*) || ':' || coalesce(string_agg(area || '=' || xmin::text, ',' order by area), '')
                     from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006'$q$) $$;
create function pg_temp.link_runs() returns text language sql as $$
  select pg_temp.q($q$select count(*)::text from cdm.mapping_link_run where link_id = 'd6200000-0000-4000-8000-000000000006'$q$) $$;
create function pg_temp.published() returns text language sql as $$
  select pg_temp.q($q$select published_run_id::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$q$) $$;

-- Restores app.cdm_mapping_version() from the definition saved before it was replaced (03a or 03b body alike).
create function pg_temp.set_version(p_version text) returns text language sql as $fn$
  select pg_temp.x(format($q$create or replace function app.cdm_mapping_version() returns text language sql immutable
                             security invoker set search_path = '' as $b$ select %L::text $b$ $q$, p_version)) $fn$;
create function pg_temp.restore_version() returns text language sql as $$
  select pg_temp.x(pg_temp.get('version_def')) $$;

-- Local only: the stub admin and advisor DSNs from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
    perform set_config('t06.advisor_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                     where name = 'tally_advisor_dsn_ci'), ''), true);
    perform pg_temp.put('version_def', pg_get_functiondef('app.cdm_mapping_version()'::regprocedure));
  end if;
end $$;

-- ============================================================================================================
-- STEP 6: the functions exist (red until step 6; structure, so also on hosted)
-- ============================================================================================================
select has_function('cdm', 'run_mapping', array['text', 'boolean'], 'Function cdm.run_mapping(text, boolean) should exist');
select has_function('cdm', 'map_link', array['bigint', 'uuid', 'text'], 'Function cdm.map_link(bigint, uuid, text) should exist');
select has_function('cdm', 'maintain', array[]::text[], 'Function cdm.maintain() should exist');

-- ============================================================================================================
-- STEP 6 setup (local): stub reset, tenancy, base F at the stub
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6200000-0000-4000-8000-000000000006', 'Job Test F (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6200000-0000-4000-8000-000000000006', 'b6200000-0000-4000-8000-000000000006', 'tally',
       '5c000000-0000-4000-8000-000000000006', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6200000-0000-4000-8000-000000000006', 'tally', 'test-v1')$$), 'ok',
    'setup: business b62…06 linked to stub company F with open consent') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base'), 'loaded', 'base F loaded at the stub (not pulled yet)') end;

-- ============================================================================================================
-- STEP 6 AC-11(a): run lock held by another session → skipped (first: no run lock is held by this transaction yet)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.open_advisor('t06_lock') || '|'
          || pg_temp.src('t06_lock', $$select set_config('lock_timeout', '10s', false) || '|'
                                        || pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0))::text || 'locked'$$),
          'OK|10s|locked', 'AC-11(a): a second advisor session holds the cdm run lock') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(true), 'skipped|skipped|none', 'AC-11(a): run_mapping (forced) returns skipped and records a skipped run with no link run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', count(*), count(*) filter (where status = 'skipped' and error_sqlstate is null))
                       from cdm.mapping_run where trigger = 'test'$$) || '|' || pg_temp.link_runs() || '|'
          || pg_temp.q($$select count(*)::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          '1|1|0|0', 'AC-11(a): exactly one test run (skipped, no SQLSTATE), no link run, no mapping_state row') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.src('t06_lock', $$select pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0))::text$$) || '|'
          || pg_temp.close('t06_lock'), 'true|closed', 'AC-11(a): the second session releases the run lock and closes') end;

select case when pg_temp.hosted() then skip('hosted: no mapping runs, no run lock needed', 1)
  else is(pg_temp.x($$select set_config('lock_timeout', '10s', true); select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0));
                      select set_config('lock_timeout', '0', true)$$), 'ok',
          'cdm run lock taken at session level (local pg_cron cannot map during this file)') end;

-- ============================================================================================================
-- STEP 6: idle before any trusted pull; the cron command by hand
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'idle|norun|none', 'no trusted pull yet: the link is not eligible, run_mapping is idle and records no run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select command from cron.job where jobname = 'aiba-cdm-map'$$) || ' => '
          || pg_temp.q((select command from cron.job where jobname = 'aiba-cdm-map')),
          'select cdm.run_mapping() => idle', 'the aiba-cdm-map command text, executed by hand with nothing due, returns idle') end;

-- ============================================================================================================
-- STEP 6 AC-11(b): link lock held → busy, partial; mapped at the next call (cause new_link)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.pull(), 'ok|trusted', 'base F pulled: run ok, F trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select string_agg(distinct reason, ',') || ' ' || count(*) from app.area_status('b6200000-0000-4000-8000-000000000006')$$),
          'not_yet_mapped 7', 'AC-12(d): trusted but never mapped: area_status gives not_yet_mapped for all 7 areas') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.open_advisor('t06_link') || '|'
          || pg_temp.src('t06_link', $$select pg_try_advisory_lock(hashtextextended('aiba.cdm.link:d6200000-0000-4000-8000-000000000006', 0))::text$$),
          'OK|true', 'AC-11(b): a second session holds the link lock aiba.cdm.link:<link id> (as a purge would)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'partial|partial|none', 'AC-11(b): the link is busy: run partial, no link run written') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select count(*)::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || '|'
          || pg_temp.q($$select count(*)::text from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || '|'
          || pg_temp.link_runs() || '|'
          || pg_temp.q($$select concat_ws(',', finished_at is not null, coalesce(error_sqlstate, 'null')) from cdm.mapping_run where id = pg_temp.last_run()$$),
          '0|0|0|t,null', 'AC-11(b): busy writes no mapping_state, area_result or link run; the partial run is finished, no SQLSTATE') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.src('t06_link', $$select pg_advisory_unlock(hashtextextended('aiba.cdm.link:d6200000-0000-4000-8000-000000000006', 0))::text$$)
          || '|' || pg_temp.close('t06_link'), 'true|closed', 'AC-11(b): the second session releases the link lock') end;

select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'ok|ok|mapped:new_link', 'AC-11(b): the next call maps the link (cause new_link), run ok') end;
do $$ begin
  if not pg_temp.hosted() then perform pg_temp.put('run1', pg_temp.last_run()::text); end if;
end $$;

-- First publish: run, link run, mapping_state, area_result
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', status, finished_at is not null, finished_at >= started_at, coalesce(error_sqlstate, 'null'))
                       from cdm.mapping_run where id = pg_temp.last_run()$$),
          'ok|t|t|null', 'first publish: the run is ok, finished, no SQLSTATE') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', lr.status, lr.cause, pg_temp.t(lr.business_id = 'b6200000-0000-4000-8000-000000000006'),
                         pg_temp.t(lr.mapping_version = app.cdm_mapping_version()), pg_temp.t(lr.replica_run_id = s.last_run_id),
                         pg_temp.t(lr.mapped_as_of = s.trusted_as_of), coalesce(lr.lag_seconds::text, 'null'),
                         pg_temp.t(lr.duration_ms >= 0), coalesce(lr.error_sqlstate, 'null'))
                       from cdm.mapping_link_run lr join app.replica_state s on s.link_id = lr.link_id
                      where lr.run_id = pg_temp.last_run() and lr.link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'mapped|new_link|true|true|true|true|null|true|null',
          'first publish: link run mapped, new_link, current version, replica run and as-of of the snapshot, no lag (not changed), duration, no SQLSTATE') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ms(pg_temp.last_run(), pg_temp.last_run()), 'mapped|true|null|true|true|true|true|true',
          'first publish: mapping_state mapped, last and published run = this run, version, seen = mapped replica run = last_run_id, mapped_as_of = trusted_as_of') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', pg_temp.t(m.business_id = 'b6200000-0000-4000-8000-000000000006'), pg_temp.t(m.published_at is not null),
                         pg_temp.t(m.last_attempt_at is not null), pg_temp.t(m.src_fingerprint = cdm.src_fingerprint('5c000000-0000-4000-8000-000000000006')))
                       from app.mapping_state m where m.link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'true|true|true|true', 'first publish: mapping_state business, published_at, last_attempt_at and the fingerprint of the mapped copy') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select string_agg(area || ':' || case when area = 'stock' then concat_ws(',', passed, coalesce(reason, 'null'), issue_count)
                                                          else coalesce(reason, 'null') end
                                         || ':' || pg_temp.t(run_id = pg_temp.last_run()) || ':' || pg_temp.t(published_at is not null)
                                         || ':' || pg_temp.t(business_id = 'b6200000-0000-4000-8000-000000000006'), ' ' order by area)
                       from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'bills:null:true:true:true cash_bank:null:true:true:true other:null:true:true:true party_balances:null:true:true:true '
          'purchases:null:true:true:true sales:null:true:true:true stock:'
          || case when app.cdm_mapping_version() ~ '^03[bc]\.' then 't,null,0' else 'f,not_built,0' end || ':true:true:true',
          'first publish: 7 area_result rows; stock not_built (passed false, 0 issues), the six ledger areas carry no reason; run_id = this run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select string_agg(reason, ',' order by area) filter (where area = 'stock') || ' '
                         || count(*) filter (where reason = 'not_yet_mapped')
                       from app.area_status('b6200000-0000-4000-8000-000000000006')$$),
          case when app.cdm_mapping_version() ~ '^03[bc]\.' then 'ok 0' else 'not_built 0' end, 'AC-12(d): once mapped, no area says not_yet_mapped; stock says not_built') end;

-- ============================================================================================================
-- STEP 6 AC-3 idle; AC-12(b) unchanged pull; AC-12(c) sync time only
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('ms_xmin', pg_temp.ms_xmin());
    perform pg_temp.put('ar_xmin', pg_temp.ar_xmin());
    perform pg_temp.put('link_runs', pg_temp.link_runs());
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'idle|norun|none', 'AC-3: an unforced call with nothing to do returns idle and records no run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(concat_ws(' ', pg_temp.t(pg_temp.ms_xmin() = pg_temp.get('ms_xmin') and pg_temp.ms_xmin() <> 'NULL'),
                    pg_temp.t(pg_temp.ar_xmin() = pg_temp.get('ar_xmin') and pg_temp.ar_xmin() like '7:%'),
                    pg_temp.t(pg_temp.link_runs() = pg_temp.get('link_runs') and pg_temp.link_runs() = '1')),
          'true true true', 'AC-3: the idle call wrote nothing (the published mapping_state and 7 area_result rows keep their xmin; still 1 link run)') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.pull(), 'ok|trusted', 'AC-12(b): an unchanged pull (trusted, new replica run)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'idle|norun|none', 'AC-12(b): after an unchanged pull run_mapping is idle: no mapping run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.link_runs() || ' ' || pg_temp.ms(pg_temp.get('run1')::bigint, pg_temp.get('run1')::bigint),
          pg_temp.get('link_runs') || ' mapped|true|null|true|true|true|true|true',
          'AC-12(b): no link run; refresh: seen = mapped replica run = the new last_run_id, published run unchanged, mapped_as_of = trusted_as_of') end;

do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('as_of_before', pg_temp.q($q$select mapped_as_of::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$with i as (insert into public.sync_runs (id, company_id, connection_id, user_id, trigger, status, started_at,
              finished_at, counts, error)
            select md5('F:run:t06')::uuid, r.company_id, r.connection_id, r.user_id, 'auto', 'success', r.finished_at + interval '5 minutes',
                   r.finished_at + interval '10 minutes', r.counts, null
              from public.sync_runs r where r.company_id = '5c000000-0000-4000-8000-000000000006' and r.id = md5('F:run:1')::uuid
            returning 1) select count(*)::text from i$$) || '|' || pg_temp.pull(),
          '1|ok|trusted', 'AC-12(c): a new successful Tally sync at the stub (10 min after the last), no master or voucher change; pulled trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'idle|norun|none', 'AC-12(c): only the Tally sync time moved: no mapping run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.link_runs() || ' ' || pg_temp.ms(pg_temp.get('run1')::bigint, pg_temp.get('run1')::bigint) || ' '
          || pg_temp.q(format($q$select (mapped_as_of - %L::timestamptz)::text from app.mapping_state
                                 where link_id = 'd6200000-0000-4000-8000-000000000006'$q$, pg_temp.get('as_of_before'))),
          pg_temp.get('link_runs') || ' mapped|true|null|true|true|true|true|true 00:10:00',
          'AC-12(c): no link run; mapped_as_of = the new trusted_as_of (10 min later), published run unchanged') end;

-- ============================================================================================================
-- STEP 6 AC-1: a changing pull is mapped in the next call (cause changed, lag)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a1') || '|' || pg_temp.pull(), 'loaded|ok|trusted', 'AC-1: variant a1 (a ledger master changed) pulled trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'ok|ok|mapped:changed', 'AC-1: the first run_mapping after the changing pull maps the link, cause changed') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', pg_temp.t(lr.lag_seconds is not null), pg_temp.t(lr.lag_seconds >= 0),
                         pg_temp.t(abs(lr.lag_seconds - extract(epoch from lr.finished_at - c.finished_at)) <= 1),
                         pg_temp.t(lr.replica_run_id = s.last_run_id))
                       from cdm.mapping_link_run lr join app.replica_state s on s.link_id = lr.link_id
                       join src_tally.replica_company_run c on c.run_id = s.last_run_id and c.link_id = lr.link_id
                      where lr.run_id = pg_temp.last_run() and lr.link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'true|true|true|true', 'AC-1: lag_seconds = link run finished_at − the pull''s finished_at P, within 1 s (replica run = the pull)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ms(pg_temp.last_run(), pg_temp.last_run()), 'mapped|true|null|true|true|true|true|true',
          'AC-1: mapping_state published this run; seen = mapped replica run = the pull; mapped_as_of = its trusted_as_of') end;

do $$ begin
  if not pg_temp.hosted() then perform pg_temp.put('ar_xmin', pg_temp.ar_xmin()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(true), 'ok|ok|mapped:forced', 'AC-3: a forced re-run on the unchanged copy maps (cause forced)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.t(pg_temp.ar_xmin() = pg_temp.get('ar_xmin')) || ' ' || pg_temp.ms(pg_temp.last_run(), pg_temp.last_run()),
          'true mapped|true|null|true|true|true|true|true',
          'AC-3: the forced re-run leaves area_result untouched (xmin) while mapping_state records the run') end;

-- ============================================================================================================
-- STEP 6 AC-12(d) version; cause order forced → new_link → version → retry (→ changed below)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.set_version('99z.9') || ' ' || pg_temp.q($$select string_agg(distinct reason, ',') || ' ' || count(*)
                                                              from app.area_status('b6200000-0000-4000-8000-000000000006')$$),
          'ok not_yet_mapped 7', 'AC-12(d): mapping version replaced (99z.9): until remapped every area says not_yet_mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'ok|ok|mapped:version', 'AC-12(d): every eligible link is remapped, cause version') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', lr.mapping_version, m.published_version) from cdm.mapping_link_run lr
                       join app.mapping_state m on m.link_id = lr.link_id
                      where lr.run_id = pg_temp.last_run() and lr.link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' '
          || pg_temp.q($$select count(*) filter (where reason = 'not_yet_mapped')::text from app.area_status('b6200000-0000-4000-8000-000000000006')$$),
          '99z.9|99z.9 0', 'AC-12(d): the link run and mapping_state carry the new version; no area says not_yet_mapped') end;

select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.mapping_state set last_status = 'retry', last_attempt_at = clock_timestamp()
                       where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' ' || pg_temp.restore_version() || ' '
          || pg_temp.map(false), 'ok ok ok|ok|mapped:version', 'cause order: version (original restored) before retry') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.set_version('99z.8') || ' ' || pg_temp.x($$update app.mapping_state set published_run_id = null
                       where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' ' || pg_temp.map(false),
          'ok ok ok|ok|mapped:new_link', 'cause order: new_link (published_run_id null) before version') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.restore_version() || ' ' || pg_temp.x($$delete from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$$)
          || ' ' || pg_temp.map(true), 'ok ok ok|ok|mapped:forced', 'cause order: forced before new_link (no mapping_state row) and version') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ms(pg_temp.last_run(), pg_temp.last_run()) || ' ' || pg_temp.q($$select count(*)::text from app.area_result
                                                                                    where link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'mapped|true|null|true|true|true|true|true 7', 'after the forced run mapping_state is whole again (original version) with 7 area rows') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.mapping_state set last_status = 'retry', last_attempt_at = clock_timestamp()
                       where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' ' || pg_temp.map(false),
          'ok ok|ok|mapped:retry', 'a link left in retry (AIB21) is retried at once, cause retry') end;

-- ============================================================================================================
-- STEP 6 failure, the 5-minute rule, retry before changed; the outer handler
-- ============================================================================================================
create function pg_temp.t06_refuse() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  raise exception using errcode = 'P0001', message = 't06 planted failure';
end $$;

do $$ begin
  if not pg_temp.hosted() then perform pg_temp.put('published', pg_temp.published()); perform pg_temp.put('seen',
    pg_temp.q($q$select seen_replica_run_id::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$q$)); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x($$delete from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006';
                      create trigger t06_refuse before insert or update on app.area_result
                        for each row execute function pg_temp.t06_refuse()$$), 'ok',
          'setup: the link''s area_result rows removed and a test trigger on app.area_result raising P0001') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(true), 'failed|failed|failed:forced', 'a mapping error: link failed, run failed (none mapped, one failed), run_mapping does not raise') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', coalesce(lr.error_sqlstate, 'null'), coalesce(lr.rows_inserted::text, 'null'),
                         coalesce(lr.rows_updated::text, 'null'), coalesce(lr.rows_deleted::text, 'null'), coalesce(lr.lag_seconds::text, 'null'))
                       from cdm.mapping_link_run lr where lr.run_id = pg_temp.last_run() and lr.link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'P0001|null|null|null|null', 'the failed link run keeps SQLSTATE P0001 only; counters null') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', m.last_status, coalesce(m.last_error_sqlstate, 'null'), pg_temp.t(m.last_run_id = pg_temp.last_run()),
                         pg_temp.t(m.last_attempt_at is not null), coalesce(m.published_run_id::text, 'null'),
                         coalesce(m.seen_replica_run_id::text, 'null'))
                       from app.mapping_state m where m.link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' '
          || pg_temp.q($$select count(*)::text from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'failed|P0001|true|true|' || pg_temp.get('published') || '|' || pg_temp.get('seen') || ' 0',
          'the failure is booked outside the rolled-back work: mapping_state failed + P0001; published run and seen replica run kept; nothing published') end;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x('drop trigger t06_refuse on app.area_result'), 'ok', 'the test trigger on app.area_result is dropped') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull(), 'loaded|ok|trusted', 'a changing pull (base F after a1) while the link failed just now') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false) || ' ' || pg_temp.q($$select seen_replica_run_id::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'idle|norun|none ' || pg_temp.get('seen'), 'failed < 5 min ago: skipped although the copy changed (idle, no run), and not refreshed') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.mapping_state set last_attempt_at = clock_timestamp() - interval '4 minutes 59 seconds'
                       where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' ' || pg_temp.map(false),
          'ok idle|norun|none', 'failed 4:59 ago: still skipped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.mapping_state set last_attempt_at = clock_timestamp() - interval '5 minutes 1 second'
                       where link_id = 'd6200000-0000-4000-8000-000000000006'$$) || ' ' || pg_temp.map(false),
          'ok ok|ok|mapped:retry', 'failed 5:01 ago: retried and mapped; cause retry comes before changed') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ms(pg_temp.last_run(), pg_temp.last_run()) || ' ' || pg_temp.q($$select count(*)::text from app.area_result
                                                                                    where link_id = 'd6200000-0000-4000-8000-000000000006'$$),
          'mapped|true|null|true|true|true|true|true 7', 'after the retry: mapping_state mapped, SQLSTATE cleared, 7 area rows published') end;

select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x($$create function pg_temp.t06_refuse_run() returns trigger language plpgsql security definer set search_path = '' as $f$
                      begin
                        if new.trigger = 'test' and new.status in ('ok', 'partial') then
                          raise exception using errcode = 'P0001', message = 't06 planted run failure';
                        end if;
                        return new;
                      end $f$;
                      create trigger t06_refuse_run before insert or update on cdm.mapping_run
                        for each row execute function pg_temp.t06_refuse_run()$$), 'ok',
          'setup: a test trigger on cdm.mapping_run refusing a test run''s final ok/partial status (P0001)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select cdm.run_mapping('test', true)$$) || ' '
          || pg_temp.q($$select concat_ws('|', status, coalesce(error_sqlstate, 'null'), finished_at is not null) from cdm.mapping_run
                         where id = pg_temp.last_run()$$),
          'failed failed|P0001|t', 'outer handler: run_mapping returns failed without raising and records a failed test run with P0001') end;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x('drop trigger t06_refuse_run on cdm.mapping_run') || ' ' || pg_temp.map(true), 'ok ok|ok|mapped:forced',
          'with the trigger dropped, a forced run maps again') end;

-- ============================================================================================================
-- STEP 6 AC-21: maintain prunes runs started more than 30 days ago with their link runs, checks and issues
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.x($$
    with r as (insert into cdm.mapping_run (trigger, started_at, finished_at, status) values
                 ('test', now() - interval '31 days', now() - interval '31 days', 'ok'),
                 ('test', now() - interval '29 days', now() - interval '29 days', 'ok') returning id, started_at),
    lr as (insert into cdm.mapping_link_run (run_id, link_id, business_id, status, cause, mapping_version)
             select id, 'd6200000-0000-4000-8000-0000000000aa', 'b6200000-0000-4000-8000-000000000006', 'mapped', 'changed', 't06' from r
           returning run_id),
    ac as (insert into cdm.area_check (run_id, link_id, business_id, area, check_code, formula_version, passed, checked_count, failed_count)
             select id, 'd6200000-0000-4000-8000-0000000000aa', 'b6200000-0000-4000-8000-000000000006', 'sales', 'C1', 'C1.v1', true, 0, 0 from r
           returning run_id)
    insert into cdm.check_issue (run_id, link_id, business_id, area, check_code, severity, issue_code, subject_kind)
      select id, 'd6200000-0000-4000-8000-0000000000aa', 'b6200000-0000-4000-8000-000000000006', 'sales', 'C1', 'fail', 'ledger_closing', 'ledger' from r$$),
    'ok', 'setup: runs started 31 and 29 days ago, each with a link run, an area_check and a check_issue row (link d62…aa)') end;
create function pg_temp.aged() returns text language sql as $$
  select pg_temp.q($q$select string_agg(d || ':' || (select count(*) from cdm.mapping_run r where r.trigger = 'test' and r.started_at = now() - (d || ' days')::interval)
      || ',' || (select count(*) from cdm.mapping_link_run x where x.link_id = 'd6200000-0000-4000-8000-0000000000aa'
                   and x.run_id in (select r.id from cdm.mapping_run r where r.started_at = now() - (d || ' days')::interval))
      || ',' || (select count(*) from cdm.area_check x where x.link_id = 'd6200000-0000-4000-8000-0000000000aa'
                   and x.run_id in (select r.id from cdm.mapping_run r where r.started_at = now() - (d || ' days')::interval))
      || ',' || (select count(*) from cdm.check_issue x where x.link_id = 'd6200000-0000-4000-8000-0000000000aa'
                   and x.run_id in (select r.id from cdm.mapping_run r where r.started_at = now() - (d || ' days')::interval)), ' ' order by d)
    from unnest(array['29', '31']) d$q$) $$;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('recent', pg_temp.q($q$select count(*)::text from cdm.mapping_run where trigger = 'test' and started_at > now() - interval '1 day'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.aged(), '29:1,1,1,1 31:1,1,1,1', 'before maintain: both aged runs with their link run, check and issue') end;
select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.q($$select cdm.maintain()::text$$) || ' ' || pg_temp.aged() || ' '
          || pg_temp.t(pg_temp.q($$select count(*)::text from cdm.mapping_run where trigger = 'test' and started_at > now() - interval '1 day'$$) = pg_temp.get('recent')),
          ' 29:1,1,1,1 31:0,0,0,0 true',
          'AC-21: maintain() deletes the 31-day-old run with its link run, check and issue; keeps the 29-day-old run and every recent run') end;

-- ============================================================================================================
-- STEP 7 AC-11(c), one session: the replica moves while the mapping writes → AIB21 → retry, nothing published
-- (base F is published now; variant a1 changes Sales (F)'s closing, so the mapping must update one cdm.ledger row)
-- ============================================================================================================
create function pg_temp.t06_bump() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update app.replica_state set last_run_id = last_run_id + 1 where link_id = 'd6200000-0000-4000-8000-000000000006';
  return null;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a1') || '|' || pg_temp.pull(), 'loaded|ok|trusted', 'AC-11(c): variant a1 pulled (Sales (F) closing changed)') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('c_published', pg_temp.published());
    perform pg_temp.put('c_seen', pg_temp.q($q$select seen_replica_run_id::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000006'$q$));
    perform pg_temp.put('c_ar', pg_temp.q($q$select string_agg(concat_ws(',', area, passed, coalesce(reason, 'null'), issue_count, run_id, published_at, xmin), ';' order by area)
                                             from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006'$q$));
    perform pg_temp.put('c_ledger', pg_temp.q($q$select count(*) || ':' || coalesce(string_agg(source_record_id || '=' || coalesce(tally_closing_balance::text, 'null'), ',' order by source_record_id), '')
                                                 from cdm.ledger where link_id = 'd6200000-0000-4000-8000-000000000006'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x($$create trigger t06_bump after insert or update or delete on cdm.ledger
                        for each row execute function pg_temp.t06_bump()$$), 'ok',
          'setup: a test trigger on cdm.ledger bumps app.replica_state.last_run_id (a pull landing mid-mapping)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'partial|partial|retry:changed', 'AC-11(c): the guard raises AIB21: link retry, run partial') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(concat_ws(' ', pg_temp.t(pg_temp.published() = pg_temp.get('c_published')),
            pg_temp.t(pg_temp.q($$select string_agg(concat_ws(',', area, passed, coalesce(reason, 'null'), issue_count, run_id, published_at, xmin), ';' order by area)
                         from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000006'$$) = pg_temp.get('c_ar')),
            pg_temp.t(pg_temp.q($$select count(*) || ':' || coalesce(string_agg(source_record_id || '=' || coalesce(tally_closing_balance::text, 'null'), ',' order by source_record_id), '')
                         from cdm.ledger where link_id = 'd6200000-0000-4000-8000-000000000006'$$) = pg_temp.get('c_ledger')),
            pg_temp.t(pg_temp.q($$select concat_ws(',', last_status, pg_temp.t(last_run_id = pg_temp.last_run()), seen_replica_run_id) from app.mapping_state
                         where link_id = 'd6200000-0000-4000-8000-000000000006'$$) = 'retry,true,' || pg_temp.get('c_seen')),
            pg_temp.q($$select concat_ws(',', rows_inserted, rows_updated, rows_deleted, areas_passed) from cdm.mapping_link_run
                         where run_id = pg_temp.last_run() and link_id = 'd6200000-0000-4000-8000-000000000006'$$)),
          'true true true true ',
          'AC-11(c): nothing published: published_run_id, area_result and cdm.ledger unchanged; mapping_state retry, seen replica run kept; link run counters null') end;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x('drop trigger t06_bump on cdm.ledger') || ' ' || pg_temp.map(false), 'ok ok|ok|mapped:retry',
          'AC-11(c): with the replica settled, the next call maps the link (cause retry)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select tally_closing_balance::text from cdm.ledger where link_id = 'd6200000-0000-4000-8000-000000000006' and source_record_id = 'f-led-01'$$)
          || ' ' || pg_temp.ms(pg_temp.last_run(), pg_temp.last_run()),
          '24000.0100 mapped|true|null|true|true|true|true|true', 'AC-11(c): now published: Sales (F) closing 24,000.01; mapping_state mapped') end;

-- ============================================================================================================
-- STEP 8 A1-10: cdm.map_link called directly for a link whose app.source_link row is unlinked, or gone, returns
-- `busy`, writes nothing and raises nothing (one vanished link can never roll back the other links of a run).
-- Placed last: the direct calls use a hand-made `running` test run, which would otherwise become pg_temp.last_run().
-- ============================================================================================================
create function pg_temp.f_state() returns text language sql as $$
  select concat_ws(' | ', pg_temp.ms_xmin(), pg_temp.ar_xmin(), pg_temp.link_runs(),
                   pg_temp.q($q$select count(*) || ':' || coalesce(string_agg(id || '=' || xmin::text, ',' order by id), '')
                                from cdm.ledger where link_id = 'd6200000-0000-4000-8000-000000000006'$q$)) $$;
create function pg_temp.gone_rows() returns text language sql as $$
  select pg_temp.q($q$select concat_ws(',',
      (select count(*) from app.mapping_state where link_id = 'd6200000-0000-4000-8000-0000000000ff'),
      (select count(*) from app.area_result where link_id = 'd6200000-0000-4000-8000-0000000000ff'),
      (select count(*) from cdm.mapping_link_run where link_id = 'd6200000-0000-4000-8000-0000000000ff'),
      (select count(*) from cdm.area_check where link_id = 'd6200000-0000-4000-8000-0000000000ff'),
      (select count(*) from cdm.check_issue where link_id = 'd6200000-0000-4000-8000-0000000000ff'),
      (select count(*) from cdm.ledger where link_id = 'd6200000-0000-4000-8000-0000000000ff'))$q$) $$;

select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.x($$insert into cdm.mapping_run (trigger, status) values ('test', 'running')$$) || ' '
          || pg_temp.q($$select count(*)::text from cdm.mapping_link_run where run_id = pg_temp.last_run()$$),
          'ok 0', 'A1-10 setup: a running test run for the direct map_link calls (no link run yet)') end;
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('direct_run', pg_temp.last_run()::text);
    perform pg_temp.put('f_state', pg_temp.f_state());
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd6200000-0000-4000-8000-000000000006'$$) || ' '
          || pg_temp.q(format($q$select cdm.map_link(%s, 'd6200000-0000-4000-8000-000000000006', 'forced')$q$, pg_temp.get('direct_run'))),
          'ok busy', 'A1-10: map_link on a link that is unlinked (source_link.unlinked_at set) returns busy and raises nothing') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.t(pg_temp.f_state() = pg_temp.get('f_state') and pg_temp.get('f_state') not like 'NULL%') || ' '
          || pg_temp.q(format($q$select count(*)::text from cdm.mapping_link_run where run_id = %s$q$, pg_temp.get('direct_run'))) || ' '
          || pg_temp.q(format($q$select count(*)::text from cdm.area_check where run_id = %s$q$, pg_temp.get('direct_run'))),
          'true 0 0', 'A1-10 unlinked: nothing written (mapping_state, area_result and cdm.ledger keep their xmin; no link run, no area_check row)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q(format($q$select cdm.map_link(%s, 'd6200000-0000-4000-8000-0000000000ff', 'forced')$q$, pg_temp.get('direct_run'))) || ' '
          || pg_temp.gone_rows(),
          'busy 0,0,0,0,0,0', 'A1-10: map_link on a link with no app.source_link row returns busy, raises nothing and writes no row for it') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = null where id = 'd6200000-0000-4000-8000-000000000006'$$) || ' '
          || pg_temp.t(pg_temp.f_state() = pg_temp.get('f_state')),
          'ok true', 'A1-10 cleanup: the link is active again; its published state is unchanged') end;

-- ============================================================================================================
-- A1-13 (PR-1 review): check_issue's cap of 200 keeps `fail` rows first, then `warn` (then `info`); inside each,
-- largest |difference| first, then subject name. In-test source edit on the copy (variant a1 at the stub): V16's
-- Sales (F) line (not a party) carries 201 allocation elements named AA-001 (F) … AA-201 (F) (201 B3 `warn`
-- allocation_on_non_party, difference null); V1's Asha line gains one element with an unknown BILLTYPE named
-- ZZ-FAIL (F) (one B3 `fail`, difference null). By name alone the fail row would be the 202nd and fall off the cap.
-- `warn` before `info` cannot be reached in 03a (no check emits both; B6 alone is info), so it is not asserted.
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$with a as (update public.tally_voucher_ledger_entries set bill_allocations =
               (select jsonb_agg(jsonb_build_object('BILLTYPE', 'New Ref', 'NAME', format('AA-%s (F)', lpad(i::text, 3, '0')),
                                                    'AMOUNT', '-1.00') order by i) from generate_series(1, 201) i)
             where voucher_id = '5e000006-0000-4000-8000-000000000016' and line_no = 2 returning 1),
           b as (update public.tally_voucher_ledger_entries
                    set bill_allocations = bill_allocations || '[{"BILLTYPE": "Bogus (F)", "NAME": "ZZ-FAIL (F)", "AMOUNT": "0.00"}]'::jsonb
                  where voucher_id = '5e000006-0000-4000-8000-000000000001' and line_no = 1 returning 1)
           select (select count(*) from a) || '|' || (select count(*) from b)$$) || '|' || pg_temp.pull(),
          '1|1|ok|trusted', 'A1-13 setup: 201 allocation elements on V16''s Sales line and one unknown-BILLTYPE element on V1''s Asha line; pulled trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map(false), 'ok|ok|mapped:changed', 'A1-13: the changed copy is mapped (cause changed)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', pg_temp.t(ac.passed), ac.failed_count,
                         (select count(*) from cdm.check_issue i where i.run_id = ac.run_id and i.link_id = ac.link_id and i.area = 'bills' and i.check_code = 'B3'))
                       from cdm.area_check ac where ac.run_id = pg_temp.last_run() and ac.link_id = 'd6200000-0000-4000-8000-000000000006'
                        and ac.area = 'bills' and ac.check_code = 'B3'$$),
          'false|1|200', 'A1-13 non-vacuity: B3 in bills fails with 1 failing subject, and the cap stores exactly 200 of its 202 issues') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', count(*) filter (where severity = 'fail'),
                         string_agg(subject_name || ':' || issue_code, ',') filter (where severity = 'fail'),
                         count(*) filter (where severity = 'warn'),
                         min(subject_name) filter (where severity = 'warn'), max(subject_name) filter (where severity = 'warn'),
                         count(*) filter (where severity not in ('fail', 'warn')))
                       from cdm.check_issue where run_id = pg_temp.last_run() and link_id = 'd6200000-0000-4000-8000-000000000006'
                        and area = 'bills' and check_code = 'B3'$$),
          '1|ZZ-FAIL (F):bill_ref_readable|199|AA-001 (F)|AA-199 (F)|0',
          'A1-13: the cap keeps the fail row first (ZZ-FAIL (F)), then the 199 warn rows first by name (AA-001 … AA-199); AA-200 and AA-201 fall off') end;

-- ============================================================================================================
-- A1-12 (PR-1 review): limits on one run. Two more businesses with open consent: b62…07 → link d62…07 → stub
-- company A (Nexa sample), b62…08 → link d62…08 → stub company X (an active company has one active link, so not F).
-- Link runs of a run are listed in the order they finished: '<last 2 digits of the link id>=<status>:<cause>'.
--   (b) due links are taken by mapping_state.last_attempt_at nulls first, then link id (not link id alone).
--   (a) aiba.cdm_run_budget_ms lowered to 200 and a test trigger sleeping 0.3 s while d62…08's link run is written
--       (inside map_link): once the budget is spent no further link starts, the run is `partial`, the others stay
--       due and the next call maps them; a forced run ignores the budget; unset ('' or never set) = 30000.
--   (c) a real statement_timeout (armed at the start of its own statement, 400 ms; the trigger sleeps 2 s) cancels
--       d62…08's mapping: map_link catches query_canceled → link `failed` with 57014, its published state intact,
--       no further link started in that run (run `failed`), the other links mapped at the next call, d62…08 left
--       alone for 5 minutes, then retried.
-- ============================================================================================================
create function pg_temp.mapall(p_force boolean) returns text language plpgsql as $$
declare v_before bigint := pg_temp.last_run(); v_after bigint; r text; s text; l text;
begin
  begin
    r := cdm.run_mapping('test', p_force);
  exception
    when query_canceled then r := 'ERROR ' || sqlstate;
    when others then r := 'ERROR ' || sqlstate;
  end;
  v_after := pg_temp.last_run();
  if v_after = v_before then
    return r || '|norun|none';
  end if;
  select status into s from cdm.mapping_run where id = v_after;
  select coalesce(string_agg(right(lr.link_id::text, 2) || '=' || lr.status || ':' || lr.cause, ',' order by lr.finished_at, lr.link_id), 'none')
    into l from cdm.mapping_link_run lr where lr.run_id = v_after;
  return r || '|' || s || '|' || l;
end $$;
-- The same run's link runs sorted by link id (for cases where only the set matters).
create function pg_temp.sorted(p text) returns text language sql immutable as $$
  select split_part(p, '|', 1) || '|' || split_part(p, '|', 2) || '|'
         || coalesce((select string_agg(x, ',' order by x) from unnest(string_to_array(split_part(p, '|', 3), ',')) x), '') $$;
-- Puts the three links in `retry` with last_attempt_at = now − the given intervals; returns the number updated.
create function pg_temp.due3(p06 text, p07 text, p08 text) returns text language sql as $$
  select pg_temp.q(format($q$with u as (update app.mapping_state m set last_status = 'retry', last_error_sqlstate = 'AIB21',
                                               last_attempt_at = clock_timestamp() - v.a::interval
                            from (values ('d6200000-0000-4000-8000-000000000006'::uuid, %L), ('d6200000-0000-4000-8000-000000000007'::uuid, %L),
                                         ('d6200000-0000-4000-8000-000000000008'::uuid, %L)) v(l, a)
                           where m.link_id = v.l returning 1) select count(*)::text from u$q$, p06, p07, p08)) $$;
-- mapping_state of the three links: '<nn>=<last_status>:<last_error_sqlstate>' sorted by link id.
create function pg_temp.ms3() returns text language sql as $$
  select pg_temp.q($q$select string_agg(right(link_id::text, 2) || '=' || coalesce(last_status, 'null') || ':' || coalesce(last_error_sqlstate, 'null'), ',' order by link_id)
                       from app.mapping_state where link_id in ('d6200000-0000-4000-8000-000000000006', 'd6200000-0000-4000-8000-000000000007',
                                                                'd6200000-0000-4000-8000-000000000008')$q$) $$;
create function pg_temp.t06_slow() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.link_id = 'd6200000-0000-4000-8000-000000000008' and new.status = 'mapped' then
    perform pg_catalog.pg_sleep(coalesce(nullif(pg_catalog.current_setting('t06.sleep', true), ''), '0')::float8);
  end if;
  return new;
end $$;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6200000-0000-4000-8000-000000000007', 'Job Test F7 (test)', 'electronics', 'retailer', 'KA'),
      ('b6200000-0000-4000-8000-000000000008', 'Job Test F8 (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6200000-0000-4000-8000-000000000007', 'b6200000-0000-4000-8000-000000000007', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics'),
      ('d6200000-0000-4000-8000-000000000008', 'b6200000-0000-4000-8000-000000000008', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6200000-0000-4000-8000-000000000007', 'tally', 'test-v1'), ('b6200000-0000-4000-8000-000000000008', 'tally', 'test-v1')$$)
          || ' ' || pg_temp.pull() || ' '
          || pg_temp.q($$select count(*)::text from app.replica_state where last_trusted_at is not null
                          and link_id in ('d6200000-0000-4000-8000-000000000007', 'd6200000-0000-4000-8000-000000000008')$$),
          'ok ok|trusted 2', 'A1-12 setup: links d62…07 (stub A) and d62…08 (stub X), open consent, both pulled trusted') end;

-- (b) order
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$with u as (update app.mapping_state set last_status = 'retry', last_attempt_at = clock_timestamp() - interval '1 minute'
                                  where link_id = 'd6200000-0000-4000-8000-000000000006' returning 1) select count(*)::text from u$$)
          || ' ' || pg_temp.mapall(false),
          '1 ok|ok|07=mapped:new_link,08=mapped:new_link,06=mapped:retry',
          'A1-12(b): last_attempt_at nulls first (d62…07, d62…08 never attempted, then by link id) before d62…06 (attempted 1 min ago), not link id order') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.due3('3 minutes', '1 minute', '2 minutes') || ' ' || pg_temp.mapall(false),
          '3 ok|ok|06=mapped:retry,08=mapped:retry,07=mapped:retry',
          'A1-12(b): oldest last_attempt_at first (d62…06 3 min, d62…08 2 min, d62…07 1 min ago)') end;

-- (a) budget
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x($$create trigger t06_slow before insert on cdm.mapping_link_run for each row execute function pg_temp.t06_slow();
                      select set_config('t06.sleep', '0.3', true), set_config('aiba.cdm_run_budget_ms', '200', true)$$)
          || ' ' || pg_temp.due3('2 minutes', '1 minute', '3 minutes'),
          'ok 3', 'A1-12(a) setup: a test trigger sleeps 0.3 s while d62…08 is mapped; budget 200 ms; all 3 due, d62…08 first') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.mapall(false) || ' ' || pg_temp.ms3(),
          'partial|partial|08=mapped:retry 06=retry:AIB21,07=retry:AIB21,08=mapped:null',
          'A1-12(a): the budget is spent while d62…08 maps: no further link starts, run partial; d62…06 and d62…07 stay due (retry, untouched)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$select set_config('aiba.cdm_run_budget_ms', '', true)$$) || ' ' || pg_temp.mapall(false),
          'ok ok|ok|06=mapped:retry,07=mapped:retry',
          'A1-12(a): the next call maps the links left over (causes come from state); d62…08 is not due') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$select set_config('aiba.cdm_run_budget_ms', '200', true)$$) || ' ' || pg_temp.due3('2 minutes', '1 minute', '3 minutes')
          || ' ' || pg_temp.sorted(pg_temp.mapall(true)),
          'ok 3 ok|ok|06=mapped:forced,07=mapped:forced,08=mapped:forced',
          'A1-12(a): a forced run has no budget: with 200 ms and d62…08 slow, all 3 links are mapped (cause forced), run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$select set_config('aiba.cdm_run_budget_ms', '', true)$$) || ' ' || pg_temp.due3('2 minutes', '1 minute', '3 minutes')
          || ' ' || pg_temp.sorted(pg_temp.mapall(false)),
          'ok 3 ok|ok|06=mapped:retry,07=mapped:retry,08=mapped:retry',
          'A1-12(a): budget unset ('''') with d62…08 slow: all 3 links are mapped in one unforced run (the default is not small)') end;
select case when pg_temp.hosted() then skip('hosted: the definition check runs locally only', 1)
  else is(pg_temp.q($$select concat_ws('|', pg_temp.t(prosrc ~ 'current_setting\(''aiba\.cdm_run_budget_ms'', true\)'), pg_temp.t(prosrc ~ '30000'))
                       from pg_proc where oid = 'cdm.run_mapping(text, boolean)'::regprocedure$$),
          'true|true',
          'A1-12(a): the default 30000 cannot be timed cheaply (30 s); structural check: run_mapping reads current_setting(''aiba.cdm_run_budget_ms'', true) and carries 30000') end;

-- (c) a real statement_timeout cancel inside map_link
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06.sleep', '2', true);
    perform pg_temp.put('c8_pub', pg_temp.q($q$select published_run_id::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000008'$q$));
    perform pg_temp.put('c8_ar', pg_temp.q($q$select count(*) || ':' || string_agg(area || '=' || xmin::text, ',' order by area)
                                              from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000008'$q$));
    perform pg_temp.put('c8_led', pg_temp.q($q$select count(*) || ':' || md5(string_agg(id::text || '/' || xmin::text, ',' order by id))
                                               from cdm.ledger where link_id = 'd6200000-0000-4000-8000-000000000008'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.due3('2 minutes', '1 minute', '3 minutes') || ' ' || pg_temp.get('c8_ar'),
          '3 ' || pg_temp.get('c8_ar'), 'A1-12(c) setup: all 3 due, d62…08 first; its trigger now sleeps 2 s; its published state saved') end;
set local statement_timeout = '400ms';
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.mapall(false), 'failed|failed|08=failed:retry',
          'A1-12(c): statement_timeout cancels d62…08''s mapping: map_link catches 57014 (link failed), no further link starts, run failed, run_mapping returns') end;
reset statement_timeout;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws('|', coalesce(error_sqlstate, 'null'), coalesce(rows_inserted::text, 'null'), coalesce(areas_passed::text, 'null'))
                       from cdm.mapping_link_run where run_id = pg_temp.last_run() and link_id = 'd6200000-0000-4000-8000-000000000008'$$)
          || ' ' || pg_temp.ms3() || ' '
          || pg_temp.t(pg_temp.q($$select published_run_id::text from app.mapping_state where link_id = 'd6200000-0000-4000-8000-000000000008'$$) = pg_temp.get('c8_pub'))
          || ' ' || pg_temp.t(pg_temp.q($$select count(*) || ':' || string_agg(area || '=' || xmin::text, ',' order by area)
                                         from app.area_result where link_id = 'd6200000-0000-4000-8000-000000000008'$$) = pg_temp.get('c8_ar'))
          || ' ' || pg_temp.t(pg_temp.q($$select count(*) || ':' || md5(string_agg(id::text || '/' || xmin::text, ',' order by id))
                                         from cdm.ledger where link_id = 'd6200000-0000-4000-8000-000000000008'$$) = pg_temp.get('c8_led')),
          '57014|null|null 06=retry:AIB21,07=retry:AIB21,08=failed:57014 true true true',
          'A1-12(c): link run failed 57014 (counters null); mapping_state failed 57014; published run, area_result and cdm.ledger of d62…08 unchanged; d62…06/07 untouched') end;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x('drop trigger t06_slow on cdm.mapping_link_run') || ' ' || pg_temp.mapall(false),
          'ok ok|ok|06=mapped:retry,07=mapped:retry',
          'A1-12(c): the next call maps the other links; d62…08 (failed < 5 min ago) is left alone') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.mapping_state set last_attempt_at = clock_timestamp() - interval '5 minutes 1 second'
                       where link_id = 'd6200000-0000-4000-8000-000000000008'$$) || ' ' || pg_temp.mapall(false) || ' ' || pg_temp.ms3(),
          'ok ok|ok|08=mapped:retry 06=mapped:null,07=mapped:null,08=mapped:null',
          'A1-12(c): 5 min 1 s after the cancel d62…08 is retried and mapped') end;

-- ============================================================================================================
-- A1-13 (PR-1 review): maintain never deletes a run that is some link's published_run_id. Two runs started 40 and
-- 41 days ago (link runs, area_check and check_issue for d62…08); d62…08's published_run_id is set to the 40-day run.
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.x($$
    with r as (insert into cdm.mapping_run (trigger, started_at, finished_at, status) values
                 ('test', now() - interval '40 days', now() - interval '40 days', 'ok'),
                 ('test', now() - interval '41 days', now() - interval '41 days', 'ok') returning id),
    lr as (insert into cdm.mapping_link_run (run_id, link_id, business_id, status, cause, mapping_version)
             select id, 'd6200000-0000-4000-8000-000000000008', 'b6200000-0000-4000-8000-000000000008', 'mapped', 'changed', 't06' from r
           returning run_id),
    ac as (insert into cdm.area_check (run_id, link_id, business_id, area, check_code, formula_version, passed, checked_count, failed_count)
             select id, 'd6200000-0000-4000-8000-000000000008', 'b6200000-0000-4000-8000-000000000008', 'sales', 'C1', 'C1.v1', true, 0, 0 from r
           returning run_id)
    insert into cdm.check_issue (run_id, link_id, business_id, area, check_code, severity, issue_code, subject_kind)
      select id, 'd6200000-0000-4000-8000-000000000008', 'b6200000-0000-4000-8000-000000000008', 'sales', 'C1', 'fail', 'ledger_closing', 'ledger' from r;
    update app.mapping_state set published_run_id = (select id from cdm.mapping_run where trigger = 'test' and started_at = now() - interval '40 days')
     where link_id = 'd6200000-0000-4000-8000-000000000008'$$),
    'ok', 'A1-13 setup: runs started 40 and 41 days ago with their rows (d62…08); the 40-day run is d62…08''s published run') end;
create function pg_temp.aged8() returns text language sql as $$
  select pg_temp.q($q$select string_agg(d || ':' || (select count(*) from cdm.mapping_run r where r.trigger = 'test' and r.started_at = now() - (d || ' days')::interval)
      || ',' || (select count(*) from cdm.mapping_link_run x where x.link_id = 'd6200000-0000-4000-8000-000000000008'
                   and x.run_id in (select r.id from cdm.mapping_run r where r.started_at = now() - (d || ' days')::interval))
      || ',' || (select count(*) from cdm.area_check x where x.link_id = 'd6200000-0000-4000-8000-000000000008'
                   and x.run_id in (select r.id from cdm.mapping_run r where r.started_at = now() - (d || ' days')::interval))
      || ',' || (select count(*) from cdm.check_issue x where x.link_id = 'd6200000-0000-4000-8000-000000000008'
                   and x.run_id in (select r.id from cdm.mapping_run r where r.started_at = now() - (d || ' days')::interval)), ' ' order by d)
    from unnest(array['40', '41']) d$q$) $$;
select case when pg_temp.hosted() then skip('hosted: no history rows are written', 1)
  else is(pg_temp.aged8() || ' ' || pg_temp.q($$select cdm.maintain()::text$$) || ' ' || pg_temp.aged8(),
          '40:1,1,1,1 41:1,1,1,1  40:1,1,1,1 41:0,0,0,0',
          'A1-13: maintain() keeps the 40-day-old run that is still published (with its link run, check and issue) and deletes the 41-day-old one') end;

-- ============================================================================================================
-- End (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src('admin', $$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;
select case when pg_temp.hosted() then skip('hosted: no run lock was taken', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released (session level)') end;

select * from finish();
rollback;
