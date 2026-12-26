-- 03c opening-bills, plan step 2: AC-13 pull speed after smaller companies (spec R8, the scoped plan_cache_mode in
-- src_tally.pull_company), and the caller's plan_cache_mode after a trusted, an untrusted and a failed company.
-- Why its own file (spec §Test strategy names 05_replica_perf_test.sql): the 03 reproduction needs the src_tally
-- tables vacuumed (empty files truncated) and a fresh session whose plan cache has not seen a large company yet.
-- VACUUM cannot run inside the pgTAP transaction, and 05_replica_perf_test lands X and Y before any slot where this
-- case could go, so it runs here, first, before `begin`. Nothing in 05_replica_perf_test changes.
-- AC-13 (03 plan, tester step 11 note: "vacuumed F, A, Y x20 in one transaction: the Y pull takes 110-146 s"):
--   links in id order A, B, C, F, X (x1, Nexa size), Y (x20), all consented, one `run_pull` (one transaction):
--   the 5 smaller companies first (B is off the reader's allow-list: `disconnected`, as 05_replica_isolation_test),
--   then Y. Y's own pull time = its replica_company_run.finished_at - the previous company's (X) finished_at in that
--   run, <= 30 s (spec [Uncertain number]; a miss is `Blocked - needs architect`, never a looser test).
--   Runaway guard: statement_timeout 45 s (1.5 x 30 s) around that run, so the red run ends in 45 s (57014).
-- R8: the caller's plan_cache_mode is unchanged by run_pull: `auto` (default) after run 1 (all trusted);
--   `force_generic_plan` (set by the caller) after run 2 (F untrusted: a test-only trigger damages its landed ledger
--   master) and after run 3 (X failed: duplicate line_no at the stub, 23505; F healed, trusted).
--   Green on 03b code (no setting is touched today): flagged; the planted-defect proof is in plan.md's session log.
-- Source stub: reset through `tally_source_admin_dsn_ci` first and last. Tenancy rows are inserted here and rolled
-- back: b7…11-16 (owner a…01) → links d7…11 (A), 12 (B), 13 (C), 14 (F), 15 (X x1), 16 (Y x20).
-- Hosted dev (`app.test_target = 'hosted'`): no VACUUM and every case skips (stub only).
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message: libpq messages name hosts).
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
\else
vacuum src_tally.company, src_tally.master, src_tally.voucher, src_tally.voucher_ledger_line,
       src_tally.voucher_inventory_line, src_tally.sync_run;
\endif
begin;
select plan(14);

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

create function pg_temp.src(p_sql text, p_exec boolean default false) returns text language plpgsql as $$
declare r text; c text := current_setting('t05c.admin_dsn', true);
begin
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

create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

-- One run: '<run_pull result>|<wall ms>|<plan_cache_mode right after run_pull returned>'.
create function pg_temp.run() returns text language plpgsql as $$
declare t0 timestamptz; r text;
begin
  t0 := clock_timestamp();
  r := src_tally.run_pull('test', 'tally_source_dsn_ci');
  return r || '|' || round(extract(epoch from clock_timestamp() - t0) * 1000)::text || '|' || current_setting('plan_cache_mode');
exception
  when query_canceled then return 'ERROR ' || sqlstate || '|' || round(extract(epoch from clock_timestamp() - t0) * 1000)::text || '|-';
  when others then return 'ERROR ' || sqlstate || '||-';
end $$;

-- Status per link (in link order) in the latest run: 'A:trusted,B:disconnected,...'.
create function pg_temp.statuses() returns text language sql as $$
  select pg_temp.q($q$select string_agg(x.code || ':' || coalesce(c.status, 'none') || coalesce(':' || c.error_sqlstate, ''), ',' order by x.link)
      from (values ('d7000000-0000-4000-8000-000000000011'::uuid, 'A'), ('d7000000-0000-4000-8000-000000000012', 'B'),
                   ('d7000000-0000-4000-8000-000000000013', 'C'), ('d7000000-0000-4000-8000-000000000014', 'F'),
                   ('d7000000-0000-4000-8000-000000000015', 'X'), ('d7000000-0000-4000-8000-000000000016', 'Y')) x(link, code)
      left join src_tally.replica_company_run c on c.link_id = x.link and c.run_id = (select max(id) from src_tally.replica_run)
     where c.link_id is not null$q$) $$;

do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05c.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                    where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05c.x_src', coalesce(pg_temp.src($q$select stub_admin.scale('X', 1)$q$), 'NULL'), true);
    perform set_config('t05c.y_src', coalesce(pg_temp.src($q$select stub_admin.scale('Y', 20)$q$), 'NULL'), true);
    perform set_config('t05c.f', coalesce(pg_temp.src($q$select 'loaded' from stub_admin.load_f('base')$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(split_part(current_setting('t05c.x_src', true), '|', 2) || ';' || split_part(current_setting('t05c.y_src', true), '|', 2)
          || ';' || current_setting('t05c.f', true),
          '1200;24000;loaded', 'setup: stub X scaled to Nexa size (1,200 vouchers), Y to x20 (24,000 vouchers), Fixture F loaded') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code)
    select ('b7000000-0000-4000-8000-0000000000' || n)::uuid, 'Pull Cache ' || n || ' (test)', 'electronics', 'retailer', 'KA'
      from unnest(array['11', '12', '13', '14', '15', '16']) n;
    insert into app.membership (business_id, user_id, role)
    select ('b7000000-0000-4000-8000-0000000000' || n)::uuid, 'a0000000-0000-4000-8000-000000000001', 'owner'
      from unnest(array['11', '12', '13', '14', '15', '16']) n;
    insert into app.source_link (id, business_id, source_system, source_company_id, sector)
    select ('d7000000-0000-4000-8000-0000000000' || x.n)::uuid, ('b7000000-0000-4000-8000-0000000000' || x.n)::uuid, 'tally',
           ('5c000000-0000-4000-8000-00000000000' || x.c)::uuid, 'electronics'
      from (values ('11', '1'), ('12', '2'), ('13', '3'), ('14', '6'), ('15', '4'), ('16', '5')) x(n, c);
    insert into app.source_consent (business_id, source_system, consent_text_version)
    select ('b7000000-0000-4000-8000-0000000000' || n)::uuid, 'tally', 'test-v1'
      from unnest(array['11', '12', '13', '14', '15', '16']) n$$), 'ok',
    'setup: 6 businesses linked (in id order) to stubs A, B, C, F, X (x1) and Y (x20), each consented') end;

-- ============================================================================================================
-- AC-13: Y x20 after 5 smaller companies, one run_pull (one transaction), vacuumed tables, fresh session
-- ============================================================================================================
select set_config('statement_timeout', '45s', true) where not pg_temp.hosted();  -- runaway guard: 1.5 x 30 s
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05c.run1', pg_temp.run(), true);
  end if;
end $$;
select set_config('statement_timeout', '0', true) where not pg_temp.hosted();
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05c.y_ms', coalesce(pg_temp.q($q$
      select round(extract(epoch from y.finished_at - (select max(c.finished_at) from src_tally.replica_company_run c
                                                         where c.run_id = y.run_id and c.link_id <> y.link_id)) * 1000)::text
        from src_tally.replica_company_run y
       where y.link_id = 'd7000000-0000-4000-8000-000000000016' and y.run_id = (select max(id) from src_tally.replica_run)$q$), 'NULL'), true);
  end if;
end $$;
select diag('AC-13 run 1 (A, B, C, F, X x1, then Y x20): run wall ms = ' || split_part(current_setting('t05c.run1', true), '|', 2)
            || ', Y pull ms = ' || current_setting('t05c.y_ms', true))
  where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(current_setting('t05c.run1', true), '|', 1) || ';' || pg_temp.statuses(),
          'partial;A:trusted,B:disconnected,C:trusted,F:trusted,X:trusted,Y:trusted',
          'AC-13 run 1: partial (B disconnected: off the allow-list); A, C, F, X trusted, then Y (x20) trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text from src_tally.voucher where source_company_id = '5c000000-0000-4000-8000-000000000005'$$),
          split_part(current_setting('t05c.y_src', true), '|', 2), 'AC-13 non-vacuity: every Y (x20) voucher landed in that run') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else cmp_ok(nullif(current_setting('t05c.y_ms', true), 'NULL')::numeric, '<=', 30000::numeric,
              'AC-13: Y (x20) pulled after 5 smaller companies in one transaction, vacuumed tables: Y''s own pull <= 30 s') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(current_setting('t05c.run1', true), '|', 3), 'auto',
          'R8: after run 1 (trusted companies) the caller''s plan_cache_mode is still auto') end;

-- ============================================================================================================
-- R8: the caller's value survives an untrusted company (run 2) and a failed company (run 3)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no test objects are created', 1)
  else is(pg_temp.x($$
    update app.source_link set unlinked_at = now()
     where id in ('d7000000-0000-4000-8000-000000000011', 'd7000000-0000-4000-8000-000000000012',
                  'd7000000-0000-4000-8000-000000000013', 'd7000000-0000-4000-8000-000000000016');
    create schema t05c;
    create function t05c.damage() returns trigger language plpgsql as $f$
      begin new.data := new.data || '{"CLOSINGBALANCE": "1.00"}'::jsonb; return new; end $f$;
    create trigger t05c_damage before insert or update on src_tally.master
      for each row when (new.guid = 'f-led-01') execute function t05c.damage()$$), 'ok',
    'setup: A, B, C and Y unlinked (F and X stay); a test-only trigger damages F''s landed Sales (F) ledger') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'loaded' from stub_admin.load_f('a1')$$), 'loaded',
          'stub: F reloaded as variant a1 (Sales (F) closing changed), so the next pull re-fetches that ledger') end;
select set_config('plan_cache_mode', 'force_generic_plan', true) where not pg_temp.hosted();
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(pg_temp.run(), '|', 1) || ';' || pg_temp.statuses() || ';' || current_setting('plan_cache_mode'),
          'partial;F:untrusted,X:trusted;force_generic_plan',
          'R8 run 2: F untrusted, X trusted; the caller''s plan_cache_mode (force_generic_plan) is unchanged') end;

select case when pg_temp.hosted() then skip('hosted: no test objects are created', 1)
  else is(pg_temp.x('drop trigger t05c_damage on src_tally.master'), 'ok', 'setup: damage trigger removed') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$with v as (
        select t.id, t.user_id, t.company_id from public.tally_vouchers t
         where t.company_id = '5c000000-0000-4000-8000-000000000004' and t.amount is not null
           and exists (select from public.tally_voucher_ledger_entries e where e.voucher_id = t.id and e.line_no = 1)
         order by t.guid limit 1),
      u as (update public.tally_vouchers t set amount = t.amount + 5 from v where t.id = v.id)
    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit, company_id)
    select v.id, v.user_id, 1, 'X Duplicate Line (test)', 5, false, v.company_id from v$$, true),
    'INSERT 0 1', 'stub: one scaled X voucher gets an amount edit + a duplicate line_no 1') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(split_part(pg_temp.run(), '|', 1) || ';' || pg_temp.statuses() || ';' || current_setting('plan_cache_mode'),
          'partial;F:trusted,X:failed:23505;force_generic_plan',
          'R8 run 3: X failed (23505), F healed and trusted; the caller''s plan_cache_mode (force_generic_plan) is unchanged') end;
select set_config('plan_cache_mode', 'auto', true) where not pg_temp.hosted();

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$) || '|'
          || pg_temp.src($$select count(*)::text from public.tally_vouchers$$), 'reset|24',
          'stub reset at the end: the scaled rows and Fixture F are gone (24 stub vouchers)') end;

select * from finish();
rollback;
