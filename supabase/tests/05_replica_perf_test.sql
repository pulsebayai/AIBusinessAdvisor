-- 02 plan step 9: replica speed on the local source stub (thresholds from the spec; never loosened here).
-- AC-6  Nexa size (stub company X scaled ×1 by fixtures/perf/source-scale.sql: 300 masters, 1,200 vouchers,
--       ~5k lines): after the first pull, 5 unchanged runs are each `trusted` with source_queries = 5
--       (begin + Q1 + Q2 + Q3 + commit) and 0 rows written; the MEDIAN source_ms of the 5 is ≤ 500.
-- AC-17 Nexa ×20 (stub company Y scaled ×20: 6,000 masters, 24,000 vouchers, ~101k lines), on a fresh link:
--       first full load ≤ 60 s wall (run_pull, local), `trusted`, every row landed; the next unchanged run
--       ≤ 5 s wall, `trusted`, 0 rows written. `metrics.today_header(<business>)` with the link + state
--       present: mean of 20 calls < 50 ms (as 04_perf_test), and the timed call returns `fresh`.
-- Measured values are printed with diag() (milliseconds and counts only; never a DSN, host or id).
-- Wall time = clock_timestamp() around run_pull inside this transaction (the whole run: source, apply, verify).
-- Runaway guard: each timed block runs under statement_timeout 90 s (1.5 x the largest threshold), so a
-- pathological plan fails this file in minutes instead of stalling the db job; it never relaxes a threshold.
-- Source stub: reset through `tally_source_admin_dsn_ci` first and last; reset() also removes the scaled rows,
-- so later files see the plain stub. Tenancy rows are inserted here and rolled back (spec M-3):
-- b7…01 → stub X (×1), b7…02 → stub Y (×20) (owner a…01); links d7…01/02.
-- Hosted dev (`app.test_target = 'hosted'`): everything skips (stub only; hosted AC-6 is replica.hosted.ts).
begin;
select plan(17);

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

create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(current_setting('t05.admin_dsn', true), p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

-- One run, timed: '<run_pull result>|<wall ms>'.
create function pg_temp.timed_run() returns text language plpgsql as $$
declare t0 timestamptz; r text;
begin
  t0 := clock_timestamp();
  r := src_tally.run_pull('test', 'tally_source_dsn_ci');
  return r || '|' || round(extract(epoch from clock_timestamp() - t0) * 1000)::text;
exception
  when query_canceled then return 'ERROR ' || sqlstate || '|' || round(extract(epoch from clock_timestamp() - t0) * 1000)::text;
  when others then return 'ERROR ' || sqlstate;
end $$;

-- The latest company-run row of a link: status|source_queries|source_ms|masters_upserted|masters_deleted|vouchers_upserted|vouchers_deleted.
create function pg_temp.latest(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|', status, source_queries, source_ms, masters_upserted, masters_deleted,
      vouchers_upserted, vouchers_deleted) from src_tally.replica_company_run where link_id = %1$L order by run_id desc limit 1$f$, p_link)) $$;

-- Rows of one company: masters|vouchers|ledger lines|inventory lines.
create function pg_temp.landed(p_company uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from src_tally.master where source_company_id = %1$L),
      (select count(*) from src_tally.voucher where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_ledger_line where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_inventory_line where source_company_id = %1$L))$f$, p_company)) $$;

do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.x_src', coalesce(pg_temp.src($q$select stub_admin.scale('X', 1)$q$), 'NULL'), true);
    perform set_config('t05.y_src', coalesce(pg_temp.src($q$select stub_admin.scale('Y', 20)$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(split_part(current_setting('t05.x_src', true), '|', 2) || ';' || split_part(current_setting('t05.y_src', true), '|', 2),
          '1200;24000', 'setup: stub X scaled to Nexa size (1,200 vouchers), Y to ×20 (24,000 vouchers)') end;
select diag('stub X (Nexa size) masters|vouchers|ledger lines|inventory lines = ' || current_setting('t05.x_src', true)
            || '; stub Y (x20) = ' || current_setting('t05.y_src', true)) where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b7000000-0000-4000-8000-000000000001', 'Perf Test X (test)', 'electronics', 'retailer', 'KA'),
      ('b7000000-0000-4000-8000-000000000002', 'Perf Test Y (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('b7000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner'),
      ('b7000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d7000000-0000-4000-8000-000000000001', 'b7000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b7000000-0000-4000-8000-000000000001', 'tally', 'test-v1'),
      ('b7000000-0000-4000-8000-000000000002', 'tally', 'test-v1')$$), 'ok',
    'setup: business X linked to stub X (Nexa size) with consent; business Y consented, not linked yet') end;

-- ============================================================================================================
-- AC-6: Nexa size, unchanged company
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(pg_temp.timed_run(), '|', 1) || ';' || split_part(pg_temp.latest('d7000000-0000-4000-8000-000000000001'), '|', 1)
          || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000004'),
          'ok;trusted;' || pg_temp.must(current_setting('t05.x_src', true)), 'AC-6 setup: first pull of X lands every row, trusted') end;

create temp table t05_unchanged (i int, result text, company text) on commit drop;
select set_config('statement_timeout', '90s', true);  -- runaway guard (local only; 1.5 x the largest threshold)
do $$ begin
  if not pg_temp.hosted() then
    for i in 1..5 loop
      insert into t05_unchanged values (i, pg_temp.timed_run(), pg_temp.latest('d7000000-0000-4000-8000-000000000001'));
    end loop;
  end if;
end $$;
select set_config('statement_timeout', '0', true);
select diag('AC-6 Nexa size, 5 unchanged runs, source_ms = '
            || (select string_agg(split_part(company, '|', 3), ', ' order by i) from t05_unchanged)
            || '; run wall ms = ' || (select string_agg(split_part(result, '|', 2), ', ' order by i) from t05_unchanged))
  where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is((select string_agg(split_part(result, '|', 1) || ':' || split_part(company, '|', 1), ',' order by i) from t05_unchanged),
          'ok:trusted,ok:trusted,ok:trusted,ok:trusted,ok:trusted', 'AC-6: 5 unchanged runs of X, each ok and trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is((select string_agg(split_part(company, '|', 2), ',' order by i) from t05_unchanged), '5,5,5,5,5',
          'AC-6: each unchanged run issues exactly 5 source queries (begin, Q1, Q2, Q3, commit)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is((select string_agg(concat_ws('|', split_part(company, '|', 4), split_part(company, '|', 5), split_part(company, '|', 6),
                                         split_part(company, '|', 7)), ',' order by i) from t05_unchanged),
          '0|0|0|0,0|0|0|0,0|0|0|0,0|0|0|0,0|0|0|0', 'AC-6 non-vacuity: the 5 runs really are unchanged (0 rows written)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else cmp_ok((select percentile_disc(0.5) within group (order by split_part(company, '|', 3)::int) from t05_unchanged
                where split_part(company, '|', 3) ~ '^\d+$'), '<=', 500,
              'AC-6: median source_ms of 5 unchanged runs at Nexa size <= 500') end;

-- ============================================================================================================
-- AC-17: Nexa ×20 on a fresh link (X unlinked, so each run pulls only Y)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    update app.source_link set unlinked_at = now() where id = 'd7000000-0000-4000-8000-000000000001';
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d7000000-0000-4000-8000-000000000002', 'b7000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000005', 'electronics')$$),
    'ok', 'setup: X unlinked; business Y linked to stub Y (x20), never pulled') end;
select set_config('statement_timeout', '90s', true);  -- runaway guard (local only; 1.5 x the largest threshold)
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.first', pg_temp.timed_run(), true);
    perform set_config('t05.first_co', coalesce(pg_temp.latest('d7000000-0000-4000-8000-000000000002'), 'NULL'), true);
  end if;
end $$;
select set_config('statement_timeout', '0', true);
select diag('AC-17 x20 first full load: run wall ms = ' || split_part(current_setting('t05.first', true), '|', 2)
            || ', source_ms = ' || split_part(current_setting('t05.first_co', true), '|', 3)
            || ', source_queries = ' || split_part(current_setting('t05.first_co', true), '|', 2))
  where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(current_setting('t05.first', true), '|', 1) || ';' || split_part(current_setting('t05.first_co', true), '|', 1)
          || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000005'),
          'ok;trusted;' || pg_temp.must(current_setting('t05.y_src', true)),
          'AC-17: first full load of Y (x20) is trusted and lands every row') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else cmp_ok(nullif(split_part(current_setting('t05.first', true), '|', 2), '')::numeric, '<=', 60000::numeric,
              'AC-17: first full load at Nexa x20 <= 60 s (local wall time)') end;
select set_config('statement_timeout', '90s', true);  -- runaway guard (local only; 1.5 x the largest threshold)
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.second', pg_temp.timed_run(), true);
    perform set_config('t05.second_co', coalesce(pg_temp.latest('d7000000-0000-4000-8000-000000000002'), 'NULL'), true);
  end if;
end $$;
select set_config('statement_timeout', '0', true);
select diag('AC-17 x20 unchanged pull: run wall ms = ' || split_part(current_setting('t05.second', true), '|', 2)
            || ', source_ms = ' || split_part(current_setting('t05.second_co', true), '|', 3)
            || ', source_queries = ' || split_part(current_setting('t05.second_co', true), '|', 2))
  where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(current_setting('t05.second', true), '|', 1) || ';' || current_setting('t05.second_co', true),
          'ok;trusted|5|' || split_part(current_setting('t05.second_co', true), '|', 3) || '|0|0|0|0',
          'AC-17 non-vacuity: the second x20 run is unchanged (trusted, 5 source queries, 0 rows written)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else cmp_ok(nullif(split_part(current_setting('t05.second', true), '|', 2), '')::numeric, '<=', 5000::numeric,
              'AC-17: unchanged pull at Nexa x20 <= 5 s (local wall time)') end;

-- ============================================================================================================
-- AC-17: today_header gate with a link and replica_state present
-- ============================================================================================================
select set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true)
  where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: no link or state rows here', 1)
  else is(pg_temp.q($$select count(*)::text || '|' || (select last_status::text from app.replica_state
                         where link_id = 'd7000000-0000-4000-8000-000000000002') from app.replica_state
                       where business_id = 'b7000000-0000-4000-8000-000000000002'$$), '1|trusted',
          'non-vacuity: business Y has a link with a trusted replica_state row') end;
set local role authenticated;
select case when coalesce(current_setting('app.test_target', true), '') = 'hosted' then skip('hosted: no link or state rows here', 1)
  else results_eq($$select freshness_status from metrics.today_header('b7000000-0000-4000-8000-000000000002')$$,
                  array['fresh'], 'the timed today_header call goes through the link + state lookup (fresh)') end;
select case when coalesce(current_setting('app.test_target', true), '') = 'hosted' then skip('hosted: no link or state rows here', 1)
  else performs_within($$select * from metrics.today_header('b7000000-0000-4000-8000-000000000002')$$, 25, 25, 20,
                       'AC-17: today_header() with a link + state, mean of 20 calls < 50 ms') end;
reset role;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$) || '|'
          || pg_temp.src($$select count(*)::text from public.tally_vouchers$$), 'reset|24',
          'stub reset at the end: the scaled rows are gone (24 stub vouchers)') end;

select * from finish();
rollback;
