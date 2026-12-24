-- 03 cdm-mapping, plan step 11: mapping speed on the local source stub (AC-19, AC-1 local; thresholds from the spec,
-- never loosened here) and the check_issue cap (spec §Mapping job step 8) at volume.
--   AC-19 / AC-1 local: Fixture F and stub company A each: first mapping ≤ 10 s, forced re-run on the unchanged copy
--         ≤ 10 s (wall time of run_mapping with only that link eligible).
--   AC-19 Nexa ×20 (stub company Y scaled ×20 by fixtures/perf/source-scale.sql: 6,000 masters, 24,000 vouchers,
--         78,000 ledger lines, 23,000 inventory lines): first mapping ≤ 60 s, forced re-run ≤ 60 s.
--   AC-19 an idle tick (run_mapping, nothing due) ≤ 50 ms: the median of 5 ticks, each `idle` and writing no run.
--   AC-19 `metrics.today_checks` and `metrics.data_status` as the member (owner a…01) of the ×20 business:
--         server-side p95 of 200 calls (after 20 warm-up calls) < 50 ms (01b gate; hosted: cdm-perf.hosted.ts).
--   Cap: at most 200 check_issue rows per (run, link, area, check code), while area_check.failed_count counts every
--         failing subject. Hand count on the ×20 copy: its 3,000 ledgers (150 per 300 masters × 20) name groups that
--         have no master in the copy ("Sundry Debtors", "Sales Accounts"), so each is unclassified (C3,
--         group_missing) and counts in all 6 ledger areas: C3 checked 3,000 and failed 3,000 in each, 200 issues
--         stored in each.
-- Measured values are printed with diag() (milliseconds and counts only; never a DSN, host or id).
-- Runaway guard: each timed block runs under statement_timeout 90 s (1.5 × the largest threshold), so a pathological
-- plan fails this file in minutes instead of stalling the db job; it never relaxes a threshold.
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last (reset() also removes
-- the scaled rows); the cdm run lock at session level before any mapping, released at the end; history filtered by
-- trigger `test`. Tenancy rows are rolled back: b65…06 → F, b65…01 → stub A, b65…05 → stub Y ×20 (owner a…01 of
-- Y's business); links d65…05/06/01, each linked only while it is measured, in that order (×20 first: the cleanest
-- state of this one transaction, closest to the job's own fresh transaction per tick).
-- Hosted dev (`app.test_target = 'hosted'`): every case skips with the reason (P6; hosted perf is cdm-perf.hosted.ts).
begin;
select plan(26);

create temp table pf_kv (k text primary key, v text) on commit drop;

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
  insert into pg_temp.pf_kv values (p_k, p_v) on conflict (k) do update set v = excluded.v $$;
create function pg_temp.get(p_k text) returns text language sql stable as $$
  select coalesce((select v from pg_temp.pf_kv where k = p_k), 'unset') $$;

create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(current_setting('t06p.admin_dsn', true), p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.pull() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) $$;

create function pg_temp.last_run() returns bigint language sql stable as $$
  select coalesce(max(id), 0) from cdm.mapping_run where trigger = 'test' $$;

-- Timing without a wrapper: run_mapping is called as cron calls it, as its own top-level statement (no plpgsql
-- exception block, so no extra subtransaction level around it that the job does not have in production).
-- t_start() records the clock and the last test run; the caller then runs `select pg_temp.put(<k>, cdm.run_mapping(…))`;
-- t_end(<k>, link) returns '<returned>|<wall ms>|<status:cause of the link, or none>|<link runs in that run>'.
-- A call that exceeds the runaway guard aborts this transaction: the rest of the file then fails (never green).
create function pg_temp.t_start() returns void language sql as $$
  select pg_temp.put('t0', clock_timestamp()::text), pg_temp.put('run0', pg_temp.last_run()::text) $$;
create function pg_temp.t_end(p_k text, p_link uuid) returns text language plpgsql as $$
declare ms text; v_after bigint := pg_temp.last_run(); l text; n text;
begin
  ms := round(extract(epoch from clock_timestamp() - pg_temp.get('t0')::timestamptz) * 1000)::text;
  if v_after = pg_temp.get('run0')::bigint then
    return pg_temp.get(p_k) || '|' || ms || '|none|0';
  end if;
  select coalesce((select status || ':' || cause from cdm.mapping_link_run where run_id = v_after and link_id = p_link), 'none'),
         (select count(*)::text from cdm.mapping_link_run where run_id = v_after)
    into l, n;
  return pg_temp.get(p_k) || '|' || ms || '|' || l || '|' || n;
end $$;

-- The mapped run's write counters for a link: 'inserted|updated|deleted' (cdm record tables).
create function pg_temp.writes(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($q$select concat_ws('|', rows_inserted, rows_updated, rows_deleted) from cdm.mapping_link_run
                             where link_id = %L and run_id = (select max(run_id) from cdm.mapping_link_run where link_id = %L)$q$, p_link, p_link)) $$;

create function pg_temp.ms(p text) returns numeric language sql immutable as $$
  select nullif(split_part(p, '|', 2), '')::numeric $$;

-- Local only: the stub admin DSN from Vault (never printed).
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06p.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                    where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Setup (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$) || '|' || pg_temp.src($$select 'loaded' from stub_admin.load_f('base')$$),
          'reset|loaded', 'stub reset at the start; base F loaded') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written (P6)', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6500000-0000-4000-8000-000000000006', 'Perf Test F (test)', 'electronics', 'retailer', 'KA'),
      ('b6500000-0000-4000-8000-000000000001', 'Perf Test A (test)', 'electronics', 'retailer', 'KA'),
      ('b6500000-0000-4000-8000-000000000005', 'Perf Test Y20 (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('b6500000-0000-4000-8000-000000000005', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6500000-0000-4000-8000-000000000006', 'tally', 'test-v1'),
      ('b6500000-0000-4000-8000-000000000001', 'tally', 'test-v1'),
      ('b6500000-0000-4000-8000-000000000005', 'tally', 'test-v1')$$),
    'ok', 'setup: 3 businesses with consent (owner a…01 of the ×20 one); none linked yet') end;
select case when pg_temp.hosted() then skip('hosted: no mapping runs, no run lock needed (P6)', 1)
  else is(pg_temp.x($$select set_config('lock_timeout', '10s', true); select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0));
                      select set_config('lock_timeout', '0', true)$$), 'ok',
          'cdm run lock taken at session level (local pg_cron cannot map during this file)') end;

-- ============================================================================================================
-- AC-19: Nexa ×20 (stub Y scaled ×20, the only link; measured first, in the cleanest state of this transaction)
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('y_src', coalesce(pg_temp.src($q$select stub_admin.scale('Y', 20)$q$), 'NULL'));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.get('y_src'), '6000|24000|78000|23000', 'setup: stub Y scaled ×20 (6,000 masters, 24,000 vouchers, 78,000 ledger lines, 23,000 inventory lines)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written (P6)', 1)
  else is(pg_temp.x($$insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
                        ('d6500000-0000-4000-8000-000000000005', 'b6500000-0000-4000-8000-000000000005', 'tally', '5c000000-0000-4000-8000-000000000005', 'electronics')$$)
          || '|' || pg_temp.pull() || '|'
          || pg_temp.q($$select status from src_tally.replica_company_run where link_id = 'd6500000-0000-4000-8000-000000000005' order by run_id desc limit 1$$),
          'ok|ok|trusted', 'stub Y ×20 linked (the only link) and pulled (trusted)') end;
select set_config('statement_timeout', '90s', true) where not pg_temp.hosted();  -- runaway guard (local only)
select pg_temp.t_start() where not pg_temp.hosted();
select pg_temp.put('y1_ret', cdm.run_mapping('test', false)) where not pg_temp.hosted();
select pg_temp.put('y1', pg_temp.t_end('y1_ret', 'd6500000-0000-4000-8000-000000000005')) where not pg_temp.hosted();
select pg_temp.put('y1_run', pg_temp.q($q$select max(run_id)::text from cdm.mapping_link_run where link_id = 'd6500000-0000-4000-8000-000000000005'$q$))
 where not pg_temp.hosted();
select pg_temp.t_start() where not pg_temp.hosted();
select pg_temp.put('y2_ret', cdm.run_mapping('test', true)) where not pg_temp.hosted();
select pg_temp.put('y2', pg_temp.t_end('y2_ret', 'd6500000-0000-4000-8000-000000000005')) where not pg_temp.hosted();
select pg_temp.put('y2w', pg_temp.writes('d6500000-0000-4000-8000-000000000005')) where not pg_temp.hosted();
select set_config('statement_timeout', '0', true) where not pg_temp.hosted();
select diag('AC-19 Nexa x20: first mapping wall ms = ' || split_part(pg_temp.get('y1'), '|', 2)
            || ', forced re-run wall ms = ' || split_part(pg_temp.get('y2'), '|', 2)) where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(split_part(pg_temp.get('y1'), '|', 1) || '|' || split_part(pg_temp.get('y1'), '|', 3) || '|' || split_part(pg_temp.get('y1'), '|', 4) || ';'
          || split_part(pg_temp.get('y2'), '|', 1) || '|' || split_part(pg_temp.get('y2'), '|', 3) || '|' || split_part(pg_temp.get('y2'), '|', 4) || '|'
          || pg_temp.get('y2w'),
          'ok|mapped:new_link|1;ok|mapped:forced|1|0|0|0', 'non-vacuity: Y ×20 alone first mapped (new_link), then forced on the unchanged copy (0 writes)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.q($$select (select count(*) from cdm.ledger where link_id = 'd6500000-0000-4000-8000-000000000005') || '|'
                       || (select count(*) from cdm.voucher where link_id = 'd6500000-0000-4000-8000-000000000005')$$),
          '3000|23763', 'non-vacuity: the ×20 copy is mapped in full: 3,000 ledgers, 23,763 vouchers (24,000 less the 237 soft-deleted, n % 101 = 0)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok(pg_temp.ms(pg_temp.get('y1')), '<=', 60000::numeric, 'AC-19: first mapping at Nexa ×20 <= 60 s (local wall time)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok(pg_temp.ms(pg_temp.get('y2')), '<=', 60000::numeric, 'AC-19: forced re-run at Nexa ×20 on the unchanged copy <= 60 s') end;

-- ============================================================================================================
-- Cap: ≤ 200 check_issue rows per (run, link, area, check code); failed_count counts all (first ×20 run)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.q(format($q$select string_agg(area || ':' || checked_count || '/' || failed_count || '/' || passed::text, ',' order by area collate "C")
                               from cdm.area_check where run_id = %s and link_id = 'd6500000-0000-4000-8000-000000000005' and check_code = 'C3'$q$,
                           pg_temp.get('y1_run'))),
          'bills:3000/3000/false,cash_bank:3000/3000/false,other:3000/3000/false,party_balances:3000/3000/false,purchases:3000/3000/false,sales:3000/3000/false',
          'cap: C3 on the ×20 copy: 3,000 ledgers checked and 3,000 failing in each of the 6 ledger areas (failed_count counts all)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(pg_temp.q(format($q$select string_agg(area || ':' || n, ',' order by area collate "C") from (
                                 select area, count(*) n from cdm.check_issue where run_id = %s and link_id = 'd6500000-0000-4000-8000-000000000005'
                                    and check_code = 'C3' group by area) t$q$, pg_temp.get('y1_run'))) || ';'
          || pg_temp.q($$select coalesce(max(n), 0)::text from (select count(*) n from cdm.check_issue
                          where link_id = 'd6500000-0000-4000-8000-000000000005' group by run_id, link_id, area, check_code) t$$),
          'bills:200,cash_bank:200,other:200,party_balances:200,purchases:200,sales:200;200',
          'cap: exactly 200 C3 check_issue rows stored per ledger area, and no (run, link, area, check code) holds more than 200') end;

-- ============================================================================================================
-- AC-19: idle tick (median of 5; each idle and writing no run)
-- ============================================================================================================
create temp table pf_idle (i int, result text) on commit drop;
select set_config('statement_timeout', '90s', true) where not pg_temp.hosted();  -- runaway guard (local only)
do $$
declare r text; t0 timestamptz; v_before bigint;
begin
  if not pg_temp.hosted() then
    for i in 1..5 loop
      v_before := pg_temp.last_run();
      t0 := clock_timestamp();
      r := cdm.run_mapping('test', false);   -- no exception block around it (see t_start)
      insert into pf_idle values (i, r || '|' || round(extract(epoch from clock_timestamp() - t0) * 1000, 1)::text || '|'
                                     || case when pg_temp.last_run() = v_before then 'none' else 'run' end);
      exit when r <> 'idle';   -- a call that maps (link not published) ends the loop: no runaway
    end loop;
  end if;
end $$;
select set_config('statement_timeout', '0', true) where not pg_temp.hosted();
select diag('AC-19 idle tick wall ms = ' || (select string_agg(split_part(result, '|', 2), ', ' order by i) from pf_idle)) where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is((select string_agg(split_part(result, '|', 1) || '|' || split_part(result, '|', 3), ',' order by i) from pf_idle),
          'idle|none,idle|none,idle|none,idle|none,idle|none', 'non-vacuity: 5 unforced calls with nothing due, each idle and recording no run') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok((select percentile_disc(0.5) within group (order by split_part(result, '|', 2)::numeric) from pf_idle), '<=', 50::numeric,
              'AC-19: an idle tick <= 50 ms (median of 5)') end;

-- ============================================================================================================
-- AC-19: today_checks and data_status p95 of 200 calls < 50 ms (owner a…01, the ×20 business)
-- ============================================================================================================
create temp table pf_rpc (rpc text, ms double precision) on commit drop;
grant insert, select on pf_rpc to authenticated;
do $$
declare i int; t0 timestamptz; n1 int; n2 int;
begin
  if not pg_temp.hosted() then
    perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
    execute 'set local role authenticated';
    select count(*) into n1 from metrics.today_checks('b6500000-0000-4000-8000-000000000005');
    select count(*) into n2 from metrics.data_status('b6500000-0000-4000-8000-000000000005');
    for i in 1..220 loop
      t0 := clock_timestamp();
      perform * from metrics.today_checks('b6500000-0000-4000-8000-000000000005');
      if i > 20 then
        insert into pf_rpc values ('today_checks', extract(epoch from clock_timestamp() - t0) * 1000);
      end if;
    end loop;
    for i in 1..220 loop
      t0 := clock_timestamp();
      perform * from metrics.data_status('b6500000-0000-4000-8000-000000000005');
      if i > 20 then
        insert into pf_rpc values ('data_status', extract(epoch from clock_timestamp() - t0) * 1000);
      end if;
    end loop;
    execute 'reset role';
    perform set_config('request.jwt.claims', '', true);
    perform pg_temp.put('rpc_rows', n1 || '|' || n2);
  end if;
end $$;
select diag('AC-19 RPC p95 ms (200 calls): ' || string_agg(rpc || ' ' || round(p95::numeric, 3), ', ' order by rpc)) from (
  select rpc, percentile_cont(0.95) within group (order by ms) p95 from pf_rpc group by rpc) t where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: no local rows (P6; hosted p95 is cdm-perf.hosted.ts)', 1)
  else is(pg_temp.get('rpc_rows') || '|' || (select string_agg(rpc || ':' || n, ',' order by rpc) from (select rpc, count(*) n from pf_rpc group by rpc) t),
          '1|7|data_status:200,today_checks:200', 'non-vacuity: as the member, today_checks returns 1 row and data_status 7; 200 timed calls each') end;
select case when pg_temp.hosted() then skip('hosted: no local rows (P6; hosted p95 is cdm-perf.hosted.ts)', 1)
  else cmp_ok((select percentile_cont(0.95) within group (order by ms) from pf_rpc where rpc = 'today_checks')::numeric, '<', 50::numeric,
              'AC-19: metrics.today_checks server-side p95 of 200 calls < 50 ms') end;
select case when pg_temp.hosted() then skip('hosted: no local rows (P6; hosted p95 is cdm-perf.hosted.ts)', 1)
  else cmp_ok((select percentile_cont(0.95) within group (order by ms) from pf_rpc where rpc = 'data_status')::numeric, '<', 50::numeric,
              'AC-19: metrics.data_status server-side p95 of 200 calls < 50 ms') end;

-- ============================================================================================================
-- AC-19 / AC-1 local: Fixture F (Y unlinked, so only F is mapped and forced)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written (P6)', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd6500000-0000-4000-8000-000000000005';
                      insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
                        ('d6500000-0000-4000-8000-000000000006', 'b6500000-0000-4000-8000-000000000006', 'tally', '5c000000-0000-4000-8000-000000000006', 'electronics')$$)
          || '|' || pg_temp.pull(), 'ok|ok', 'Y unlinked; F linked and pulled') end;
select set_config('statement_timeout', '90s', true) where not pg_temp.hosted();  -- runaway guard (local only)
-- one statement per timed call, so the guard bounds each call alone
select pg_temp.t_start() where not pg_temp.hosted();
select pg_temp.put('f1_ret', cdm.run_mapping('test', false)) where not pg_temp.hosted();
select pg_temp.put('f1', pg_temp.t_end('f1_ret', 'd6500000-0000-4000-8000-000000000006')) where not pg_temp.hosted();
select pg_temp.t_start() where not pg_temp.hosted();
select pg_temp.put('f2_ret', cdm.run_mapping('test', true)) where not pg_temp.hosted();
select pg_temp.put('f2', pg_temp.t_end('f2_ret', 'd6500000-0000-4000-8000-000000000006')) where not pg_temp.hosted();
select pg_temp.put('f2w', pg_temp.writes('d6500000-0000-4000-8000-000000000006')) where not pg_temp.hosted();
select set_config('statement_timeout', '0', true) where not pg_temp.hosted();
select diag('AC-19 Fixture F: first mapping wall ms = ' || split_part(pg_temp.get('f1'), '|', 2)
            || ', forced re-run wall ms = ' || split_part(pg_temp.get('f2'), '|', 2)) where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(split_part(pg_temp.get('f1'), '|', 1) || '|' || split_part(pg_temp.get('f1'), '|', 3) || ';'
          || split_part(pg_temp.get('f2'), '|', 1) || '|' || split_part(pg_temp.get('f2'), '|', 3) || '|' || pg_temp.get('f2w'),
          'ok|mapped:new_link;ok|mapped:forced|0|0|0', 'non-vacuity: F first mapped (new_link), then forced on the unchanged copy (0 writes)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok(pg_temp.ms(pg_temp.get('f1')), '<=', 10000::numeric, 'AC-19/AC-1: first mapping of Fixture F <= 10 s (local wall time)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok(pg_temp.ms(pg_temp.get('f2')), '<=', 10000::numeric, 'AC-19: forced re-run of Fixture F on the unchanged copy <= 10 s') end;

-- ============================================================================================================
-- AC-19 / AC-1 local: stub company A (F unlinked, so only A is mapped and forced)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written (P6)', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd6500000-0000-4000-8000-000000000006';
                      insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
                        ('d6500000-0000-4000-8000-000000000001', 'b6500000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics')$$)
          || '|' || pg_temp.pull(), 'ok|ok', 'F unlinked; stub A linked and pulled') end;
select set_config('statement_timeout', '90s', true) where not pg_temp.hosted();  -- runaway guard (local only)
select pg_temp.t_start() where not pg_temp.hosted();
select pg_temp.put('a1_ret', cdm.run_mapping('test', false)) where not pg_temp.hosted();
select pg_temp.put('a1', pg_temp.t_end('a1_ret', 'd6500000-0000-4000-8000-000000000001')) where not pg_temp.hosted();
select pg_temp.t_start() where not pg_temp.hosted();
select pg_temp.put('a2_ret', cdm.run_mapping('test', true)) where not pg_temp.hosted();
select pg_temp.put('a2', pg_temp.t_end('a2_ret', 'd6500000-0000-4000-8000-000000000001')) where not pg_temp.hosted();
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('a2w', pg_temp.writes('d6500000-0000-4000-8000-000000000001'));
    perform pg_temp.put('a_rows', pg_temp.q($q$select (select count(*) from cdm.ledger where link_id = 'd6500000-0000-4000-8000-000000000001') || '|'
                                                    || (select count(*) from cdm.voucher where link_id = 'd6500000-0000-4000-8000-000000000001')$q$));
  end if;
end $$;
select set_config('statement_timeout', '0', true) where not pg_temp.hosted();
select diag('AC-19 stub A (ledgers|vouchers ' || pg_temp.get('a_rows') || '): first mapping wall ms = ' || split_part(pg_temp.get('a1'), '|', 2)
            || ', forced re-run wall ms = ' || split_part(pg_temp.get('a2'), '|', 2)) where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else is(split_part(pg_temp.get('a1'), '|', 1) || '|' || split_part(pg_temp.get('a1'), '|', 3) || '|' || split_part(pg_temp.get('a1'), '|', 4) || ';'
          || split_part(pg_temp.get('a2'), '|', 1) || '|' || split_part(pg_temp.get('a2'), '|', 3) || '|' || split_part(pg_temp.get('a2'), '|', 4) || '|'
          || pg_temp.get('a2w') || ';' || (split_part(pg_temp.get('a_rows'), '|', 1)::int > 0 and split_part(pg_temp.get('a_rows'), '|', 2)::int > 0)::text,
          'ok|mapped:new_link|1;ok|mapped:forced|1|0|0|0;true',
          'non-vacuity: A alone first mapped (new_link), then forced (0 writes); A has ledgers and vouchers') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok(pg_temp.ms(pg_temp.get('a1')), '<=', 10000::numeric, 'AC-19/AC-1: first mapping of stub A <= 10 s (local wall time)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping (P6)', 1)
  else cmp_ok(pg_temp.ms(pg_temp.get('a2')), '<=', 10000::numeric, 'AC-19: forced re-run of stub A on the unchanged copy <= 10 s') end;

-- ============================================================================================================
-- End (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub (P6)', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$) || '|' || pg_temp.src($$select count(*)::text from public.tally_vouchers$$),
          'reset|24', 'stub reset at the end: the scaled rows are gone (24 stub vouchers)') end;
select case when pg_temp.hosted() then skip('hosted: no run lock was taken (P6)', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released (session level)') end;

select * from finish();
rollback;
