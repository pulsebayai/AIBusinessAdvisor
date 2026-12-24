-- 03 cdm-mapping: Fixture F (spec §Test strategy 2, AC-7) and, from step 4 on, the cdm mapping of it.
--
-- Block 1 (plan step 1, fixture guards; flagged: green on 02 code): Fixture F is loaded through the real 02 pull.
--   For base and every variant: `stub_admin.load_f(variant)` at the stub, then `src_tally.run_pull('test',
--   'tally_source_dsn_ci')` gives run `ok` and F `trusted`, with the literal landing counts
--   company|masters|vouchers|ledger lines|inventory lines|sync_runs (base 1|50|25|48|10|1: 25 vouchers incl. the
--   deleted V19); the landed copy differs from base F in exactly the rows the variant names (literal key list), and
--   the planted value itself landed (literal), so no variant is lost to 02's allow-list. A final `load_f('base')`
--   restores base F exactly (no leftover of the previous variant). The base copy's raw ledger, item, group, voucher
--   type and voucher facts equal the oracle in fixtures/source/fixture-f.sql (literals, checked by hand). load_f
--   leaves the other stub companies untouched; an unknown or null variant raises 22023 and changes nothing;
--   `reset()` leaves no F row in any source table (and reloads A). PII: tests/fixtures/pii-scan.test.ts (existing)
--   scans fixture-f.sql.
-- Block 2 (plan step 4; red until M10 part 1a): on the pulled base F, as cdm_mapper: the read API counts, AC-14
--   `cdm.classify_groups(F)` and `cdm.classify_voucher_types(F)` row by row (renamed predefined group, 4-deep chain,
--   group_cycle, group_missing, reserved_unknown, no_reserved_ancestor, duplicate_group; custom type 2 deep, no_base,
--   type_parent_missing), `src_pull_finished_at`, and `cdm.src_fingerprint(F)`: equal after an unchanged pull, changed
--   by an update, an insert, a hard delete (stub DML through the admin DSN) and a consent purge; the block ends with
--   base F landed again under a fresh consent, so later blocks start from a trusted base copy.
-- Block 3 (plan step 7; red until map_link increment 2): base F mapped (cause new_link) as published by
--   `cdm.run_mapping('test')`: the 10 cdm.ledger rows with literal class, reserved group, group, opening and closing
--   (Rent's absent opening = 0, Bharat's absent closing = 0), bill-wise flag and default credit days; AC-5 provenance
--   (source_system tally, source_record_id = master guid, business and link, source_updated_at = the literal synced_at,
--   ingested_at = the landing row's); AC-13 id = md5(link_id || '|ledger|' || guid)::uuid; gstin_state null on every
--   F ledger (A1-1); no `fail` check_issue on base F (AC-7). AC-3: a forced re-run leaves every ledger row untouched
--   (id and xmin); an edit (variant a1) keeps every id and rewrites only Sales (F). AC-6 issue part for d1-d3 (C3 on
--   Rent in all 6 ledger areas, class_issue group_cycle / group_missing / reserved_unknown) and h (C1
--   unreadable_balance on Rent, area other, expected = the filed closing −3,000, actual and difference null):
--   the run's complete list of `fail` issues (every check, so later checks must stay silent on these variants) and
--   the C3 / C1 area_check rows per ledger area (A1-3). area_result is not asserted here while P2 placeholders exist
--   (step 9). The block ends with base F mapped again.
-- Expected values are literals (spec §Test strategy 2), never computed by cdm.* functions or SQL over cdm or the copy.
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last (remote writes commit
-- outside this transaction); the cdm run lock taken at session level before any mapping and released at the end;
-- tenancy rows in this rolled-back transaction; mapping history (later blocks) filtered by trigger `test`.
-- Business b6…06 (no member) → link d6…06 → stub company F (5c…06), open consent.
-- Hosted dev (`app.test_target = 'hosted'`): block 1 never touches the stub, so every case skips with the reason.
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message: libpq messages name hosts).
begin;
select plan(145);

-- Results of block 1 (filled by DO blocks, asserted afterwards) and the base copy snapshot.
create temp table f_base (k text primary key, c text) on commit drop;
create temp table f_result (ord int primary key, loaded text, pulled text, landed text, diff text, probe text) on commit drop;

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

-- Source access as replica_writer through a one-off connection from the admin DSN (never printed).
create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text; c text := current_setting('t06.admin_dsn', true);
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.load_f(p_variant text) returns text language sql as $$
  select pg_temp.src(format('select ''loaded'' from stub_admin.load_f(%L)', p_variant)) $$;

-- run_pull's result | F's status in that run.
create function pg_temp.pull() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) || '|'
      || coalesce(pg_temp.q($q$select status from src_tally.replica_company_run where link_id = 'd6000000-0000-4000-8000-000000000006'
                              and run_id = (select max(id) from src_tally.replica_run)$q$), 'NULL') $$;

-- Rows landed for F: company|masters|vouchers|ledger lines|inventory lines|sync_runs.
create function pg_temp.landed() returns text language sql as $$
  select pg_temp.q($q$select concat_ws('|',
      (select count(*) from src_tally.company where source_company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.voucher where source_company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.voucher_ledger_line where source_company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.voucher_inventory_line where source_company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from src_tally.sync_run where source_company_id = '5c000000-0000-4000-8000-000000000006'))$q$) $$;

-- F's rows at the stub (admin view), same shape.
create function pg_temp.stub_f() returns text language sql as $$
  select pg_temp.src($q$select concat_ws('|',
      (select count(*) from public.tally_companies where id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from public.tally_voucher_ledger_entries where voucher_id::text like '5e000006-%' or company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from public.tally_voucher_inventory_entries where voucher_id::text like '5e000006-%' or company_id = '5c000000-0000-4000-8000-000000000006'),
      (select count(*) from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000006'))$q$) $$;

-- F's landed content rows, keyed as kind:guid[:Lline|:Iline]; content excludes batch_id, ingested_at and synced_at.
create function pg_temp.fcopy() returns table (k text, c text) language sql as $$
  select 'master:' || m.guid, row(m.master_type, m.name, m.parent, m.is_deleted, m.data)::text
    from src_tally.master m where m.source_company_id = '5c000000-0000-4000-8000-000000000006'
  union all
  select 'voucher:' || v.guid, row(v.voucher_type, v.voucher_number, v.date, v.party_ledger, v.amount, v.is_cancelled,
                                   v.is_optional, v.is_deleted, v.data)::text
    from src_tally.voucher v where v.source_company_id = '5c000000-0000-4000-8000-000000000006'
  union all
  select 'ledger_line:' || l.voucher_guid || ':L' || l.line_no, row(l.ledger_name, l.amount, l.is_debit, l.bill_allocations)::text
    from src_tally.voucher_ledger_line l where l.source_company_id = '5c000000-0000-4000-8000-000000000006'
  union all
  select 'inventory_line:' || i.voucher_guid || ':I' || i.line_no, row(i.stock_item, i.quantity, i.unit, i.rate, i.amount, i.godown)::text
    from src_tally.voucher_inventory_line i where i.source_company_id = '5c000000-0000-4000-8000-000000000006' $$;

-- Keys whose content differs from the base snapshot (either side missing counts), sorted; 'none' if equal.
create function pg_temp.fdiff() returns text language sql as $$
  select coalesce(string_agg(coalesce(b.k, n.k), ',' order by coalesce(b.k, n.k)), 'none')
    from pg_temp.f_base b full join pg_temp.fcopy() n on n.k = b.k
   where b.c is distinct from n.c $$;

-- One landed master data key of F as jsonb text ('absent' if missing).
create function pg_temp.fm(p_guid text, p_key text) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce((data -> %L)::text, 'absent') from src_tally.master
                             where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = %L$q$, p_key, p_guid)) $$;

-- Local only: the stub admin DSN from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Setup (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no mapping runs, no run lock needed', 1)
  else is(pg_temp.x($$select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0))$$), 'ok',
          'cdm run lock taken at session level (local pg_cron cannot map during this file)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6000000-0000-4000-8000-000000000006', 'Fixture F Test (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6000000-0000-4000-8000-000000000006', 'b6000000-0000-4000-8000-000000000006', 'tally',
       '5c000000-0000-4000-8000-000000000006', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6000000-0000-4000-8000-000000000006', 'tally', 'test-v1')$$), 'ok',
    'setup: business b6…06 linked to stub company F with open consent') end;

-- ============================================================================================================
-- Block 1: Fixture F guards (plan step 1). Base F first.
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    insert into f_result (ord, loaded, pulled, landed)
    select 0, pg_temp.load_f('base'), null, null;
    update f_result set pulled = pg_temp.pull() where ord = 0;
    update f_result set landed = pg_temp.landed() where ord = 0;
    insert into f_base select * from pg_temp.fcopy();
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select loaded || '|' || pulled from f_result where ord = 0), 'loaded|ok|trusted',
          'base: load_f(''base''), then run_pull ok and F trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is((select landed from f_result where ord = 0), '1|50|25|48|10|1',
          'base landed: company 1, masters 50, vouchers 25 (incl. deleted V19), ledger lines 48, inventory lines 10, sync_runs 1') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select concat_ws('|',
            (select count(*) from public.tally_companies where id <> '5c000000-0000-4000-8000-000000000006'),
            (select count(*) from public.tally_masters where company_id <> '5c000000-0000-4000-8000-000000000006'),
            (select count(*) from public.tally_vouchers where company_id <> '5c000000-0000-4000-8000-000000000006'),
            (select count(*) from public.tally_voucher_ledger_entries where voucher_id::text not like '5e000006-%'),
            (select count(*) from public.tally_voucher_inventory_entries where voucher_id::text not like '5e000006-%'))$$),
          '5|61|24|65|17', 'load_f leaves the other stub companies (A, B, C, X, Y) as reset() loaded them') end;

-- The base copy equals the oracle (raw landed values; forms: string, {"#text"}, JSON number, absent).
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', name, '<', parent, 'open', coalesce((data -> 'OPENINGBALANCE')::text, 'absent'),
            'close', coalesce((data -> 'CLOSINGBALANCE')::text, 'absent'), 'billwise', coalesce((data -> 'ISBILLWISEON')::text, 'absent'),
            'period', coalesce((data -> 'BILLCREDITPERIOD')::text, 'absent')), E'\n' order by guid)
          from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006' and master_type = 'ledger'$q$),
     concat_ws(E'\n',
       'Sales (F) < Sales Accounts open "0" close "24000.00" billwise "No" period absent',
       'Purchase (F) < Purchase Accounts open {"#text": "0"} close {"#text": "-18000.00"} billwise "No" period absent',
       'Bank (F) < Bank Accounts open -100000 close -113000 billwise "No" period absent',
       'Cash (F) < Cash-in-Hand open "-10000.00" close {"#text": "-10500.00"} billwise "No" period absent',
       'Rent (F) < Indirect Expenses open absent close "-3000.00" billwise "No" period absent',
       'Capital (F) < Capital Account open 115000 close "118000.00" billwise "No" period absent',
       'Asha Traders (F) < Walk-in Retail (F) open "0" close {"#text": "-3000.00"} billwise "Yes" period "30 Days"',
       'Bharat Stores (F) < Customers (F) open 0 close absent billwise "Yes" period absent',
       'Chand Supplies (F) < Sundry Creditors open "0" close 13000 billwise "Yes" period "45 Days"',
       'Dev Kirana (F) < Customers (F) open {"#text": "-5000.00"} close "-7500.00" billwise "No" period absent'),
     'base: the 10 ledgers'' group, opening, closing, bill-wise flag and period as in the oracle') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', name, 'units', (data -> 'BASEUNITS')::text, 'open', (data -> 'OPENINGBALANCE')::text,
            coalesce((data -> 'OPENINGVALUE')::text, 'absent'), 'close', (data -> 'CLOSINGBALANCE')::text, (data -> 'CLOSINGVALUE')::text,
            'costing', (data -> 'COSTINGMETHOD')::text), E'\n' order by guid)
          from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006' and master_type = 'stock_item'$q$),
     concat_ws(E'\n',
       'Widget (F) units "Nos" open "5 Nos" "-9000.00" close "9 Nos" "-17357.14" costing "Avg. Cost"',
       'Gadget (F) units "Nos" open "0 Nos" absent close "4 Nos" {"#text": "-2800.00"} costing "Avg. Cost"'),
     'base: the 2 stock items (units, opening, filed closing qty and value, costing) as in the oracle') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', master_type, name, '<', coalesce(parent, 'none'),
            coalesce('reserved ' || (data -> '@RESERVEDNAME')::text, '')), E'\n' order by guid)
          from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006'
           and master_type in ('group', 'voucher_type', 'unit')$q$),
     concat_ws(E'\n',
       'group Current Assets < Primary reserved "Current Assets"',
       'group Current Liabilities < Primary reserved "Current Liabilities"',
       'group Customers (F) < Current Assets reserved "Sundry Debtors"',
       'group Sundry Creditors < Current Liabilities reserved "Sundry Creditors"',
       'group Sales Accounts < Primary reserved "Sales Accounts"',
       'group Purchase Accounts < Primary reserved "Purchase Accounts"',
       'group Bank Accounts < Current Assets reserved "Bank Accounts"',
       'group Cash-in-Hand < Current Assets reserved "Cash-in-Hand"',
       'group Indirect Expenses < Primary reserved "Indirect Expenses"',
       'group Capital Account < Primary reserved "Capital Account"',
       'group Retail Customers (F) < Customers (F) reserved ""',
       'group Walk-in Retail (F) < Retail Customers (F) reserved ""',
       'group Loop A (F) < Loop B (F) reserved ""',
       'group Loop B (F) < Loop A (F) reserved ""',
       'group Orphan Group (F) < Vanished Group (F) reserved ""',
       'group Odd Reserved (F) < Primary reserved "Imaginary Accounts"',
       'group Top Custom (F) < Primary reserved ""',
       'group Twin Group (F) < Indirect Expenses reserved ""',
       'group Twin Group (F) < Indirect Expenses reserved ""',
       'unit Nos < none ',
       'voucher_type Sales < Sales ', 'voucher_type Purchase < Purchase ', 'voucher_type Receipt < Receipt ',
       'voucher_type Payment < Payment ', 'voucher_type Contra < Contra ', 'voucher_type Journal < Journal ',
       'voucher_type Credit Note < Credit Note ', 'voucher_type Debit Note < Debit Note ',
       'voucher_type Sales Order < Sales Order ', 'voucher_type Memorandum < Memorandum ',
       'voucher_type Reversing Journal < Reversing Journal ', 'voucher_type Delivery Note < Delivery Note ',
       'voucher_type Receipt Note < Receipt Note ', 'voucher_type Stock Journal < Stock Journal ',
       'voucher_type Retail Sale (F) < Sales ', 'voucher_type Counter Sale (F) < Retail Sale (F) ',
       'voucher_type Loop Type (F) < Loop Type (F) ', 'voucher_type Lost Type (F) < Gone Type (F) '),
     'base: 19 groups (renamed Sundry Debtors, 4-deep chain, cycle, missing parent, unknown reserved, top custom, twins), unit, 18 voucher types') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', v.voucher_number, v.voucher_type, coalesce(v.data ->> 'BASEVOUCHERTYPE', 'nobase'),
            to_char(v.date, 'DD'), case when v.is_cancelled then 'cancelled' end, case when v.is_optional then 'optional' end,
            case when v.is_deleted then 'deleted' end,
            'L' || (select count(*) from src_tally.voucher_ledger_line l where l.source_company_id = v.source_company_id and l.voucher_guid = v.guid)
              || '=' || coalesce((select string_agg(l.ledger_name || ':' || l.amount::text || ':' || l.is_debit::text, ',' order by l.line_no)
                                    from src_tally.voucher_ledger_line l where l.source_company_id = v.source_company_id and l.voucher_guid = v.guid), ''),
            'I' || (select count(*) from src_tally.voucher_inventory_line i where i.source_company_id = v.source_company_id and i.voucher_guid = v.guid)
              || '=' || coalesce((select string_agg(i.stock_item || ':' || i.quantity::text || ':' || i.amount::text, ',' order by i.line_no)
                                    from src_tally.voucher_inventory_line i where i.source_company_id = v.source_company_id and i.voucher_guid = v.guid), '')),
            E'\n' order by v.guid)
          from src_tally.voucher v where v.source_company_id = '5c000000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'F/1 Sales Sales 01 L2=Asha Traders (F):-10000.0000:true,Sales (F):10000.0000:false I1=Widget (F):2:10000',
       'F/2 Sales Sales 03 L2=Asha Traders (F):-10000.0000:true,Sales (F):10000.0000:false I1=Widget (F):2:10000',
       'F/3 Receipt Receipt 05 L2=Bank (F):-12000.0000:true,Asha Traders (F):12000.0000:false I0=',
       'F/4 Receipt Receipt 06 L2=Cash (F):-3000.0000:true,Bharat Stores (F):3000.0000:false I0=',
       'F/5 Counter Sale (F) Sales 08 L2=Bharat Stores (F):-5000.0000:true,Sales (F):5000.0000:false I1=Widget (F):1:5000',
       'F/6 Receipt Receipt 09 L2=Bank (F):-2000.0000:true,Bharat Stores (F):2000.0000:false I0=',
       'F/7 Receipt Receipt 10 L2=Cash (F):-1500.0000:true,Asha Traders (F):1500.0000:false I0=',
       'F/8 Sales Sales 11 L2=Asha Traders (F):-1000.0000:true,Sales (F):1000.0000:false I0=',
       'F/9 Sales Sales 12 L2=Asha Traders (F):-500.0000:true,Sales (F):500.0000:false I0=',
       'F/10 Credit Note Credit Note 14 L2=Sales (F):-5000.0000:true,Asha Traders (F):5000.0000:false I1=Widget (F):1:-5000',
       'F/11 Debit Note Debit Note 15 L2=Chand Supplies (F):-2000.0000:true,Purchase (F):2000.0000:false I1=Widget (F):1:2000',
       'F/12 Purchase Purchase 02 L2=Purchase (F):-20000.0000:true,Chand Supplies (F):20000.0000:false I1=Widget (F):10:-20000',
       'F/13 Payment Payment 20 L2=Chand Supplies (F):-5000.0000:true,Bank (F):5000.0000:false I0=',
       'F/14 Contra Contra 16 L2=Bank (F):-4000.0000:true,Cash (F):4000.0000:false I0=',
       'F/15 Journal Journal 31 L2=Rent (F):-3000.0000:true,Capital (F):3000.0000:false I0=',
       'F/16 Sales Sales 22 L2=Dev Kirana (F):-2500.0000:true,Sales (F):2500.0000:false I0=',
       'F/17 Sales Sales 23 optional L2=Asha Traders (F):-700.0000:true,Sales (F):700.0000:false I0=',
       'F/18 Sales Sales 23 cancelled L2=Asha Traders (F):-900.0000:true,Sales (F):900.0000:false I0=',
       'F/19 Sales Sales 23 deleted L2=Bharat Stores (F):-1100.0000:true,Sales (F):1100.0000:false I0=',
       'F/20 Sales Order Sales Order 23 L2=Dev Kirana (F):-1300.0000:true,Sales (F):1300.0000:false I0=',
       'F/21 Memorandum Memorandum 23 L2=Rent (F):-400.0000:true,Cash (F):400.0000:false I0=',
       'F/22 Reversing Journal Reversing Journal 23 L2=Rent (F):-600.0000:true,Capital (F):600.0000:false I0=',
       'F/23 Delivery Note Delivery Note 18 L2=Bharat Stores (F):-1200.0000:true,Sales (F):1200.0000:false I1=Gadget (F):1:1200',
       'F/24 Receipt Note Receipt Note 17 L2=Purchase (F):-2100.0000:true,Chand Supplies (F):2100.0000:false I1=Gadget (F):3:-2100',
       'F/25 Stock Journal Stock Journal 19 L0= I2=Widget (F):1:2000,Gadget (F):2:-2000'),
     'base: the 25 vouchers (type, base, day, flags, ledger and inventory lines) as in the oracle table') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($q$select string_agg(l.voucher_guid || ':L' || l.line_no || ' ' || l.bill_allocations::text, E'\n' order by l.voucher_guid, l.line_no)
          from src_tally.voucher_ledger_line l where l.source_company_id = '5c000000-0000-4000-8000-000000000006'
           and l.bill_allocations is not null and l.bill_allocations <> '[]'::jsonb$q$),
     concat_ws(E'\n',
       'f-vch-001:L1 [{"NAME": "F-101", "AMOUNT": "-10000.00", "BILLDATE": "20261201", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "15 Days"}]',
       'f-vch-002:L1 [{"NAME": "F-102", "AMOUNT": "-10000.00", "BILLDATE": "20261203", "BILLTYPE": "New Ref"}]',
       'f-vch-003:L2 [{"NAME": "F-101", "AMOUNT": "10000.00", "BILLTYPE": "Agst Ref"}, {"NAME": "F-102", "AMOUNT": "2000.00", "BILLTYPE": "Agst Ref"}]',
       'f-vch-004:L2 [{"NAME": "F-101", "AMOUNT": "3000.00", "BILLTYPE": "Agst Ref"}]',
       'f-vch-005:L1 [{"NAME": "F-101", "AMOUNT": "-5000.00", "BILLDATE": "20261208", "BILLTYPE": "New Ref"}]',
       'f-vch-006:L2 [{"NAME": "ADV-1", "AMOUNT": {"#text": "2000.00"}, "BILLTYPE": "Advance"}]',
       'f-vch-007:L2 [{"AMOUNT": "1000.00", "BILLTYPE": "On Account"}, {"NAME": "OA-1", "AMOUNT": "500.00", "BILLTYPE": "On Account"}]',
       'f-vch-008:L1 [{"NAME": "F-103", "AMOUNT": "-1000.00", "BILLDATE": "20261211", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "10 Days"}]',
       'f-vch-009:L1 [{"NAME": "F-103", "AMOUNT": "-500.00", "BILLDATE": "20261212", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "10 Days"}]',
       'f-vch-010:L2 [{"NAME": "F-102", "AMOUNT": "5000.00", "BILLTYPE": "Agst Ref"}]',
       'f-vch-011:L1 [{"NAME": "P-501", "AMOUNT": "-2000.00", "BILLTYPE": "Agst Ref"}]',
       'f-vch-012:L2 [{"NAME": "P-501", "AMOUNT": "20000.00", "BILLTYPE": "New Ref"}]',
       'f-vch-013:L1 [{"NAME": "P-501", "AMOUNT": -5000, "BILLTYPE": "Agst Ref"}]',
       'f-vch-017:L1 [{"NAME": "F-117", "AMOUNT": "-700.00", "BILLDATE": "20261223", "BILLTYPE": "New Ref"}]',
       'f-vch-018:L1 [{"NAME": "F-118", "AMOUNT": "-900.00", "BILLDATE": "20261223", "BILLTYPE": "New Ref"}]'),
     'base: the bill allocations as in the oracle (V4''s non-array object landed wrapped in an array)') end;

-- ============================================================================================================
-- Every variant: load_f(variant) → run_pull → trusted, literal counts, exactly the named rows differ from base,
-- and the planted value landed. Last row: base again, identical to the first base copy.
-- ============================================================================================================
create temp table f_case (ord int primary key, variant text not null, landed text not null, diff text not null,
                          probe_sql text not null, probe text not null) on commit drop;
insert into f_case values
  (1, 'a1', '1|50|25|48|10|1', 'master:f-led-01', $$select pg_temp.fm('f-led-01', 'CLOSINGBALANCE')$$, '"24000.01"'),
  (2, 'a2', '1|50|25|48|10|1', 'master:f-led-02', $$select pg_temp.fm('f-led-02', 'CLOSINGBALANCE')$$, '"-17999.99"'),
  (3, 'a3', '1|50|25|48|10|1', 'master:f-led-10', $$select pg_temp.fm('f-led-10', 'CLOSINGBALANCE')$$, '"-7499.99"'),
  (4, 'a4', '1|50|25|48|10|1', 'master:f-led-03', $$select pg_temp.fm('f-led-03', 'CLOSINGBALANCE')$$, '"-112999.99"'),
  (5, 'a5', '1|50|25|48|10|1', 'master:f-led-05', $$select pg_temp.fm('f-led-05', 'CLOSINGBALANCE')$$, '"-2999.99"'),
  (6, 'a3′', '1|50|25|48|10|1', 'master:f-led-07', $$select pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-2999.99"'),
  (7, 'b', '1|50|25|48|10|1', 'ledger_line:f-vch-001:L1',
     $$select l.amount::text || ' ' || (l.bill_allocations -> 0 ->> 'AMOUNT') from src_tally.voucher_ledger_line l
        where l.source_company_id = '5c000000-0000-4000-8000-000000000006' and l.voucher_guid = 'f-vch-001' and l.line_no = 1$$,
     '-10000.0000 -9000.00'),
  (8, 'c', '1|50|25|48|10|1', 'ledger_line:f-vch-015:L2',
     $$select l.ledger_name || ' ' || l.amount::text from src_tally.voucher_ledger_line l
        where l.source_company_id = '5c000000-0000-4000-8000-000000000006' and l.voucher_guid = 'f-vch-015' and l.line_no = 2$$,
     'Missing Ledger (F) 3000.0000'),
  (9, 'd1', '1|50|25|48|10|1', 'master:f-led-05',
     $$select parent || ' ' || pg_temp.fm('f-led-05', 'PARENT') from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-05'$$, 'Loop A (F) "Loop A (F)"'),
  (10, 'd2', '1|50|25|48|10|1', 'master:f-led-05',
     $$select parent || ' ' || pg_temp.fm('f-led-05', 'PARENT') from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-05'$$, 'Orphan Group (F) "Orphan Group (F)"'),
  (11, 'd3', '1|50|25|48|10|1', 'master:f-led-05',
     $$select parent || ' ' || pg_temp.fm('f-led-05', 'PARENT') from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-05'$$, 'Odd Reserved (F) "Odd Reserved (F)"'),
  (12, 'e1', '1|50|25|48|10|1', 'voucher:f-vch-014',
     $$select voucher_type || ' ' || coalesce(data ->> 'BASEVOUCHERTYPE', 'absent') from src_tally.voucher
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-vch-014'$$, 'Mystery Type (F) absent'),
  (13, 'e2', '1|50|25|48|10|1', 'voucher:f-vch-005',
     $$select voucher_type || ' ' || coalesce(data ->> 'BASEVOUCHERTYPE', 'absent') from src_tally.voucher
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-vch-005'$$, 'Mystery Type (F) absent'),
  (14, 'e3', '1|50|25|48|10|1', 'voucher:f-vch-005',
     $$select voucher_type || ' ' || coalesce(data ->> 'BASEVOUCHERTYPE', 'absent') from src_tally.voucher
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-vch-005'$$, 'Counter Sale (F) Purchase'),
  (15, 'h', '1|50|25|48|10|1', 'master:f-led-05', $$select pg_temp.fm('f-led-05', 'OPENINGBALANCE')$$, '"1,000.00"'),
  (16, 'h′', '1|50|25|48|10|1', 'master:f-led-07', $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE')$$, '"1,000.00"'),
  (17, 'v1', '1|50|25|48|10|1', 'master:f-led-08',
     $$select pg_temp.fm('f-led-08', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-08', 'CLOSINGBALANCE')$$, '"-1000.00" "-1000.00"'),
  (18, 'v2', '1|50|25|48|10|1', 'ledger_line:f-vch-004:L2',
     $$select l.bill_allocations::text from src_tally.voucher_ledger_line l
        where l.source_company_id = '5c000000-0000-4000-8000-000000000006' and l.voucher_guid = 'f-vch-004' and l.line_no = 2$$,
     '[{"NAME": "F-999", "AMOUNT": "3000.00", "BILLTYPE": "Agst Ref"}]'),
  (19, 'v3', '1|50|25|48|10|1', 'master:f-itm-02', $$select pg_temp.fm('f-itm-02', 'BASEUNITS')$$, '"Box of 10 Nos"'),
  (20, 'v4', '1|50|25|48|10|1', 'master:f-itm-01', $$select pg_temp.fm('f-itm-01', 'COSTINGMETHOD')$$, '"FIFO"'),
  (21, 'v5', '1|50|26|48|11|1', 'inventory_line:f-vch-026:I1,voucher:f-vch-026',
     $$select concat_ws(' ', v.voucher_type, v.data ->> 'BASEVOUCHERTYPE', to_char(v.date, 'YYYY-MM-DD'), i.stock_item, i.quantity, coalesce(i.amount::text, 'null'))
         from src_tally.voucher v join src_tally.voucher_inventory_line i on i.source_company_id = v.source_company_id and i.voucher_guid = v.guid
        where v.source_company_id = '5c000000-0000-4000-8000-000000000006' and v.guid = 'f-vch-026'$$,
     'Physical Stock Physical Stock 2026-12-21 Widget (F) 9 null'),
  (22, 'v6', '1|50|25|48|11|1', 'inventory_line:f-vch-003:I1',
     $$select concat_ws(' ', i.stock_item, i.quantity, i.amount) from src_tally.voucher_inventory_line i
        where i.source_company_id = '5c000000-0000-4000-8000-000000000006' and i.voucher_guid = 'f-vch-003' and i.line_no = 1$$,
     'Widget (F) 1 2000'),
  (23, 'v7', '1|50|25|48|10|1', 'inventory_line:f-vch-023:I1',
     $$select i.stock_item from src_tally.voucher_inventory_line i
        where i.source_company_id = '5c000000-0000-4000-8000-000000000006' and i.voucher_guid = 'f-vch-023' and i.line_no = 1$$,
     'Ghost Item (F)'),
  (24, 'v8', '1|50|25|48|10|1', 'master:f-itm-01', $$select pg_temp.fm('f-itm-01', 'CLOSINGVALUE')$$, '"-17458.43"'),
  (25, 'v8x', '1|50|25|48|10|1', 'master:f-itm-01', $$select pg_temp.fm('f-itm-01', 'CLOSINGVALUE')$$, '"-17458.44"'),
  (26, 'v9', '1|50|25|48|10|1', 'ledger_line:f-vch-007:L2',
     $$select l.bill_allocations::text from src_tally.voucher_ledger_line l
        where l.source_company_id = '5c000000-0000-4000-8000-000000000006' and l.voucher_guid = 'f-vch-007' and l.line_no = 2$$,
     '[{"AMOUNT": "1,000.00", "BILLTYPE": "On Account"}, {"NAME": "OA-1", "AMOUNT": "500.00", "BILLTYPE": "On Account"}]'),
  (27, 'f', '1|50|25|48|10|1', 'inventory_line:f-vch-024:I1',
     $$select concat_ws(' ', i.stock_item, i.quantity, i.amount) from src_tally.voucher_inventory_line i
        where i.source_company_id = '5c000000-0000-4000-8000-000000000006' and i.voucher_guid = 'f-vch-024' and i.line_no = 1$$,
     'Gadget (F) 3 0'),
  (28, 'g', '1|50|25|48|10|1', 'master:f-itm-01', $$select pg_temp.fm('f-itm-01', 'CLOSINGBALANCE')$$, '"10 Nos"'),
  (29, 'base', '1|50|25|48|10|1', 'none',
     $$select pg_temp.fm('f-led-01', 'CLOSINGBALANCE') || ' ' || pg_temp.fm('f-itm-01', 'CLOSINGBALANCE')$$, '"24000.00" "9 Nos"');

do $$
declare r record; v_loaded text; v_pulled text;
begin
  if not pg_temp.hosted() then
    for r in select * from f_case order by ord loop
      v_loaded := pg_temp.load_f(r.variant);
      v_pulled := pg_temp.pull();
      insert into f_result (ord, loaded, pulled, landed, diff, probe)
      values (r.ord, v_loaded, v_pulled, pg_temp.landed(), pg_temp.fdiff(), pg_temp.q(r.probe_sql));
    end loop;
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(s.loaded || '|' || s.pulled, 'loaded|ok|trusted', format('%s: load_f, then run_pull ok and F trusted', s.variant)) end
  from (select c.ord, c.variant, r.loaded, r.pulled from f_case c left join f_result r on r.ord = c.ord order by c.ord) s;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(s.landed, s.expected, format('%s: landed counts %s', s.variant, s.expected)) end
  from (select c.ord, c.variant, r.landed, c.landed as expected from f_case c left join f_result r on r.ord = c.ord order by c.ord) s;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(s.diff || ' => ' || s.probe, s.expected, format('%s: only %s differs from base, planted value landed', s.variant, s.diff_expected)) end
  from (select c.ord, c.variant, r.diff, r.probe, c.diff as diff_expected, c.diff || ' => ' || c.probe as expected
          from f_case c left join f_result r on r.ord = c.ord order by c.ord) s;

-- ============================================================================================================
-- Block 2 (plan step 4): classification (AC-14) and change detection (spec §Change detection) on the pulled base F
-- (the last row of block 1 reloaded and pulled base F). The read API and classify_* are called as cdm_mapper, the
-- role map_link runs as. Expected rows are the oracle's literals (fixture-f.sql header):
--   groups: the 10 predefined (name = reserved name) classify by their own reserved name; Customers (F) is the
--     renamed Sundry Debtors → customer; Retail Customers (F) and Walk-in Retail (F) (the 4-deep chain) → customer
--     via Sundry Debtors; Loop A/B (F) group_cycle; Orphan Group (F) group_missing; Odd Reserved (F)
--     reserved_unknown; Top Custom (F) no_reserved_ancestor; the two Twin Group (F) one row, duplicate_group.
--   voucher types: the 14 predefined are their own base; Retail Sale (F) → Sales and Counter Sale (F) → Sales (custom,
--     2 deep); Loop Type (F) no_base (its own parent); Lost Type (F) type_parent_missing.
--   fingerprint: = (count, max batch_id) per master, voucher, ledger_line, inventory_line; equal after an unchanged
--     pull; changes on a stub update (master), insert (voucher), hard delete (voucher + its ledger lines) and purge
--     (all 4 = [0, null]); the restore and re-grant steps leave base F landed with open consent for later blocks.
-- ============================================================================================================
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

create function pg_temp.fp() returns text language sql as $$
  select pg_temp.as_role('cdm_mapper', $q$select cdm.src_fingerprint('5c000000-0000-4000-8000-000000000006')::text$q$) $$;

-- Components (sorted) whose value differs between two fingerprints; 'none' if equal; 'ERROR' if either is unreadable.
create function pg_temp.fpdiff(a text, b text) returns text language plpgsql as $$
declare r text;
begin
  select coalesce(string_agg(k, ',' order by k), 'none') into r
    from unnest(array['inventory_line', 'ledger_line', 'master', 'voucher']) k
   where (a::jsonb -> k) is distinct from (b::jsonb -> k);
  return r;
exception when others then
  return 'ERROR';
end $$;

-- '<component> <count> <batch|null>' for the 4 components in fixed order.
create function pg_temp.fpshape(a text) returns text language plpgsql as $$
declare r text;
begin
  select string_agg(k || ' ' || coalesce(a::jsonb -> k ->> 0, 'missing') || ' '
                    || case when a::jsonb -> k ->> 1 is null then 'null' else 'batch' end, ', ' order by o) into r
    from unnest(array['master', 'voucher', 'ledger_line', 'inventory_line']) with ordinality u(k, o);
  return r;
exception when others then
  return 'unreadable: ' || coalesce(a, 'NULL');
end $$;

-- The latest replica run id, for "the max batch_id is the run that just wrote".
create function pg_temp.last_run() returns text language sql as $$ select max(id)::text from src_tally.replica_run $$;

create temp table f_b2 (k text primary key, v text) on commit drop;

do $$ begin
  if not pg_temp.hosted() then
    insert into f_b2 values
      ('read', pg_temp.as_role('cdm_mapper', $q$select concat_ws('|',
          (select count(*) from cdm.src_masters('5c000000-0000-4000-8000-000000000006')),
          (select count(*) from cdm.src_vouchers('5c000000-0000-4000-8000-000000000006')),
          (select count(*) from cdm.src_ledger_lines('5c000000-0000-4000-8000-000000000006')),
          (select count(*) from cdm.src_inventory_lines('5c000000-0000-4000-8000-000000000006')),
          (select count(*) from cdm.src_masters('5c000000-0000-4000-8000-0000000000ff')))$q$)),
      ('groups', pg_temp.as_role('cdm_mapper', $q$select string_agg(concat_ws(' | ', group_name, coalesce(reserved_group, 'NULL'),
          coalesce(account_class, 'NULL'), coalesce(class_issue, 'NULL')), E'\n' order by group_name collate "C")
          from cdm.classify_groups('5c000000-0000-4000-8000-000000000006')$q$)),
      ('types', pg_temp.as_role('cdm_mapper', $q$select string_agg(concat_ws(' | ', voucher_type, coalesce(base_type, 'NULL'),
          coalesce(type_issue, 'NULL')), E'\n' order by voucher_type collate "C")
          from cdm.classify_voucher_types('5c000000-0000-4000-8000-000000000006')$q$)),
      ('finished', pg_temp.as_role('cdm_mapper', format($q$select concat_ws('|',
          cdm.src_pull_finished_at(%s, 'd6000000-0000-4000-8000-000000000006') is not distinct from %L::timestamptz,
          cdm.src_pull_finished_at(%s, 'd6000000-0000-4000-8000-000000000006') is not null,
          coalesce(cdm.src_pull_finished_at(0, 'd6000000-0000-4000-8000-000000000006')::text, 'NULL'))$q$,
          pg_temp.last_run(), (select finished_at from src_tally.replica_company_run where link_id = 'd6000000-0000-4000-8000-000000000006'
                                 and run_id = pg_temp.last_run()::bigint), pg_temp.last_run())));
    -- fingerprint: base, then an unchanged pull
    insert into f_b2 values ('fp0', pg_temp.fp());
    insert into f_b2 values ('pull1', pg_temp.pull());
    insert into f_b2 values ('fp1', pg_temp.fp());
    -- update at the stub: Sales (F) CLOSINGBALANCE
    insert into f_b2 values ('dml2', pg_temp.src($q$with u as (update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"24000.01"')
        where company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-01' returning 1) select count(*)::text from u$q$));
    insert into f_b2 values ('pull2', pg_temp.pull());
    insert into f_b2 values ('run2', pg_temp.last_run());
    insert into f_b2 values ('fp2', pg_temp.fp());
    -- insert at the stub: a voucher V26 without lines
    insert into f_b2 values ('dml3', pg_temp.src($q$with i as (insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type,
        voucher_number, date, party_ledger, amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
        values ('5e000006-0000-4000-8000-000000000026', '5c000000-0000-4000-8000-000000000006', '5b000006-0000-4000-8000-000000000000',
                'f-vch-026', 'Sales', 'F/26', date '2026-12-21', null, 100.00, null, 6026, false, false, false,
                '{"BASEVOUCHERTYPE": "Sales"}', timestamptz '2026-12-24 10:00:00+05:30') returning 1) select count(*)::text from i$q$));
    insert into f_b2 values ('pull3', pg_temp.pull());
    insert into f_b2 values ('run3', pg_temp.last_run());
    insert into f_b2 values ('fp3', pg_temp.fp());
    -- hard delete at the stub: V16 and (cascade) its 2 ledger lines
    insert into f_b2 values ('dml4', pg_temp.src($q$with d as (delete from public.tally_vouchers where id = '5e000006-0000-4000-8000-000000000016'
        returning 1) select count(*)::text from d$q$));
    insert into f_b2 values ('pull4', pg_temp.pull());
    insert into f_b2 values ('fp4', pg_temp.fp());
    -- restore base F
    insert into f_b2 values ('load5', pg_temp.load_f('base'));
    insert into f_b2 values ('pull5', pg_temp.pull());
    insert into f_b2 values ('landed5', pg_temp.landed());
    insert into f_b2 values ('fp5', pg_temp.fp());
    -- purge: consent revoked, the next pull deletes F's copy
    insert into f_b2 values ('revoke6', pg_temp.x($q$update app.source_consent set revoked_at = now()
        where business_id = 'b6000000-0000-4000-8000-000000000006' and revoked_at is null$q$));
    insert into f_b2 values ('pull6', pg_temp.pull());
    insert into f_b2 values ('landed6', pg_temp.landed());
    insert into f_b2 values ('fp6', pg_temp.fp());
    -- consent granted again: the next pull lands base F afresh (later blocks start from here)
    insert into f_b2 values ('grant7', pg_temp.x($q$insert into app.source_consent (business_id, source_system, consent_text_version)
        values ('b6000000-0000-4000-8000-000000000006', 'tally', 'test-v1')$q$));
    insert into f_b2 values ('pull7', pg_temp.pull());
    insert into f_b2 values ('landed7', pg_temp.landed());
    insert into f_b2 values ('fp7', pg_temp.fp());
  end if;
end $$;

create function pg_temp.b2(p_k text) returns text language sql stable as $$ select coalesce((select v from f_b2 where k = p_k), 'unset') $$;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.b2('read'), '50|25|48|10|0',
          'read API as cdm_mapper on base F: masters 50, vouchers 25, ledger lines 48, inventory lines 10; another company id 0') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.b2('groups'), concat_ws(E'\n',
       'Bank Accounts | Bank Accounts | bank | NULL',
       'Capital Account | Capital Account | capital | NULL',
       'Cash-in-Hand | Cash-in-Hand | cash | NULL',
       'Current Assets | Current Assets | other_asset | NULL',
       'Current Liabilities | Current Liabilities | other_liability | NULL',
       'Customers (F) | Sundry Debtors | customer | NULL',
       'Indirect Expenses | Indirect Expenses | indirect_expense | NULL',
       'Loop A (F) | NULL | NULL | group_cycle',
       'Loop B (F) | NULL | NULL | group_cycle',
       'Odd Reserved (F) | NULL | NULL | reserved_unknown',
       'Orphan Group (F) | NULL | NULL | group_missing',
       'Purchase Accounts | Purchase Accounts | purchase | NULL',
       'Retail Customers (F) | Sundry Debtors | customer | NULL',
       'Sales Accounts | Sales Accounts | sales | NULL',
       'Sundry Creditors | Sundry Creditors | supplier | NULL',
       'Top Custom (F) | NULL | NULL | no_reserved_ancestor',
       'Twin Group (F) | NULL | NULL | duplicate_group',
       'Walk-in Retail (F) | Sundry Debtors | customer | NULL'),
     'AC-14 classify_groups(F): renamed predefined by reserved name, 4-deep chain → customer, cycle, missing parent, unknown reserved, top custom, duplicate (18 names)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.b2('types'), concat_ws(E'\n',
       'Contra | Contra | NULL', 'Counter Sale (F) | Sales | NULL', 'Credit Note | Credit Note | NULL', 'Debit Note | Debit Note | NULL',
       'Delivery Note | Delivery Note | NULL', 'Journal | Journal | NULL', 'Loop Type (F) | NULL | no_base',
       'Lost Type (F) | NULL | type_parent_missing', 'Memorandum | Memorandum | NULL', 'Payment | Payment | NULL', 'Purchase | Purchase | NULL',
       'Receipt | Receipt | NULL', 'Receipt Note | Receipt Note | NULL', 'Retail Sale (F) | Sales | NULL',
       'Reversing Journal | Reversing Journal | NULL', 'Sales | Sales | NULL', 'Sales Order | Sales Order | NULL',
       'Stock Journal | Stock Journal | NULL'),
     'AC-14 classify_voucher_types(F): predefined are their own base, custom 2 deep → Sales, self-parent no_base, missing parent (18 types)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.b2('finished'), 't|t|NULL',
          'src_pull_finished_at: the finish time of F''s company run in the latest pull; null for an unknown run') end;

select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.fpshape(pg_temp.b2('fp0')), 'master 50 batch, voucher 25 batch, ledger_line 48 batch, inventory_line 10 batch',
          'src_fingerprint(F) = (count, max batch_id) for master 50, voucher 25, ledger_line 48, inventory_line 10') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.b2('pull1') || ' ' || pg_temp.fpdiff(pg_temp.b2('fp0'), pg_temp.b2('fp1')), 'ok|trusted none',
          'an unchanged pull leaves the fingerprint equal') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws(' ', pg_temp.b2('dml2'), pg_temp.b2('pull2'), pg_temp.fpdiff(pg_temp.b2('fp1'), pg_temp.b2('fp2')),
                    pg_temp.q(format($q$select (%L::jsonb -> 'master' ->> 1) = %L$q$, pg_temp.b2('fp2'), pg_temp.b2('run2')))),
          '1 ok|trusted master true', 'an update at the source changes the fingerprint (master only; its max batch_id = the run that wrote it)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws(' ', pg_temp.b2('dml3'), pg_temp.b2('pull3'), pg_temp.fpdiff(pg_temp.b2('fp2'), pg_temp.b2('fp3')),
                    pg_temp.q(format($q$select (%L::jsonb -> 'voucher' ->> 0) || ' ' || ((%L::jsonb -> 'voucher' ->> 1) = %L)::text$q$,
                                     pg_temp.b2('fp3'), pg_temp.b2('fp3'), pg_temp.b2('run3')))),
          '1 ok|trusted voucher 26 true', 'an insert at the source changes the fingerprint (voucher count 26, max batch_id = that run)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws(' ', pg_temp.b2('dml4'), pg_temp.b2('pull4'), pg_temp.fpdiff(pg_temp.b2('fp3'), pg_temp.b2('fp4')),
                    pg_temp.q(format($q$select (%L::jsonb -> 'voucher' ->> 0) || ' ' || (%L::jsonb -> 'ledger_line' ->> 0)$q$,
                                     pg_temp.b2('fp4'), pg_temp.b2('fp4')))),
          '1 ok|trusted ledger_line,voucher 25 46',
          'a hard delete at the source (V16 and its 2 lines, no write) changes the fingerprint through the counts (vouchers 25, lines 46)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws(' ', pg_temp.b2('load5'), pg_temp.b2('pull5'), pg_temp.b2('landed5'), pg_temp.fpdiff(pg_temp.b2('fp4'), pg_temp.b2('fp5'))),
          'loaded ok|trusted 1|50|25|48|10|1 ledger_line,master,voucher', 'restoring base F lands it again and changes master, voucher and ledger_line') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws(' ', pg_temp.b2('revoke6'), pg_temp.b2('pull6'), pg_temp.b2('landed6'),
                    pg_temp.q(format($q$select (%L::jsonb = '{"master": [0, null], "voucher": [0, null], "ledger_line": [0, null], "inventory_line": [0, null]}'::jsonb)::text$q$,
                                     pg_temp.b2('fp6')))),
          'ok ok|purged 0|0|0|0|0|0 true', 'a consent purge empties F''s copy: every fingerprint component is [0, null]') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws(' ', pg_temp.b2('grant7'), pg_temp.b2('pull7'), pg_temp.b2('landed7'), pg_temp.fpshape(pg_temp.b2('fp7')),
                    pg_temp.fpdiff(pg_temp.b2('fp6'), pg_temp.b2('fp7'))),
          'ok ok|trusted 1|50|25|48|10|1 master 50 batch, voucher 25 batch, ledger_line 48 batch, inventory_line 10 batch inventory_line,ledger_line,master,voucher',
          'consent granted again: base F is pulled afresh (trusted, literal counts) and the fingerprint moves off the purged value') end;

-- ============================================================================================================
-- Block 3 (plan step 7): ledgers and classification on base F, AC-3/AC-5/AC-13 for cdm.ledger, AC-6 issue part
-- for d1-d3 and h. Starts from block 2's end state: base F pulled afresh under a fresh consent, never mapped.
-- ============================================================================================================
create function pg_temp.last_map_run() returns bigint language sql stable as $$
  select coalesce(max(id), 0) from cdm.mapping_run where trigger = 'test' $$;

-- One run_mapping('test', p_force): '<returned>|<status of the run it recorded, or norun>|<link status:cause, or none>'.
create function pg_temp.map_f(p_force boolean) returns text language plpgsql as $$
declare v_before bigint := pg_temp.last_map_run(); v_after bigint; r text; st text; l text;
begin
  r := pg_temp.q(format('select cdm.run_mapping(%L, %L)', 'test', p_force));
  v_after := pg_temp.last_map_run();
  if v_after = v_before then
    return coalesce(r, 'NULL') || '|norun|none';
  end if;
  select status into st from cdm.mapping_run where id = v_after;
  select coalesce(string_agg(lr.status || ':' || lr.cause, ','), 'none') into l
    from cdm.mapping_link_run lr where lr.run_id = v_after and lr.link_id = 'd6000000-0000-4000-8000-000000000006';
  return coalesce(r, 'NULL') || '|' || st || '|' || l;
end $$;

-- F's cdm.ledger rows in guid order: name | class | reserved | group | class_issue | opening | closing | bill-wise | days | gstin.
create function pg_temp.ledgers() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', name, coalesce(account_class, 'NULL'),
      coalesce(reserved_group, 'NULL'), coalesce(group_name, 'NULL'), coalesce(class_issue, 'NULL'), coalesce(opening_balance::text, 'NULL'),
      coalesce(tally_closing_balance::text, 'NULL'), is_bill_wise::text, coalesce(default_credit_days::text, 'NULL'), coalesce(gstin_state, 'NULL')),
      E'\n' order by source_record_id), '')
    from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.base_ledgers() returns text language sql immutable as $$
  select concat_ws(E'\n', '10',
    'Sales (F) | sales | Sales Accounts | Sales Accounts | NULL | 0.0000 | 24000.0000 | false | NULL | NULL',
    'Purchase (F) | purchase | Purchase Accounts | Purchase Accounts | NULL | 0.0000 | -18000.0000 | false | NULL | NULL',
    'Bank (F) | bank | Bank Accounts | Bank Accounts | NULL | -100000.0000 | -113000.0000 | false | NULL | NULL',
    'Cash (F) | cash | Cash-in-Hand | Cash-in-Hand | NULL | -10000.0000 | -10500.0000 | false | NULL | NULL',
    'Rent (F) | indirect_expense | Indirect Expenses | Indirect Expenses | NULL | 0.0000 | -3000.0000 | false | NULL | NULL',
    'Capital (F) | capital | Capital Account | Capital Account | NULL | 115000.0000 | 118000.0000 | false | NULL | NULL',
    'Asha Traders (F) | customer | Sundry Debtors | Walk-in Retail (F) | NULL | 0.0000 | -3000.0000 | true | 30 | NULL',
    'Bharat Stores (F) | customer | Sundry Debtors | Customers (F) | NULL | 0.0000 | 0.0000 | true | NULL | NULL',
    'Chand Supplies (F) | supplier | Sundry Creditors | Sundry Creditors | NULL | 0.0000 | 13000.0000 | true | 45 | NULL',
    'Dev Kirana (F) | customer | Sundry Debtors | Customers (F) | NULL | -5000.0000 | -7500.0000 | false | NULL | NULL') $$;

-- 'guid=id:xmin' per ledger (p_xmin) or 'guid=id' (ids only).
create function pg_temp.ledger_ids(p_xmin boolean) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(source_record_id || '=' || id || case when %L then ':' || xmin::text else '' end, ',' order by source_record_id)
                             from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006'$q$, p_xmin)) $$;

-- Every `fail` check_issue of the latest test run for F: area check issue subject_kind subject_id subject_name expected actual difference;
-- 'no mapped run' unless that run mapped F (so 'none' is never vacuous).
create function pg_temp.fails() returns text language sql as $$
  select case when not exists (select from cdm.mapping_link_run lr where lr.run_id = pg_temp.last_map_run()
                                  and lr.link_id = 'd6000000-0000-4000-8000-000000000006' and lr.status = 'mapped') then 'no mapped run' else
  pg_temp.q($q$select coalesce(string_agg(concat_ws(' ', i.area, i.check_code, i.issue_code, i.subject_kind, coalesce(i.subject_record_id, 'NULL'),
      coalesce(i.subject_name, 'NULL'), coalesce(i.expected::text, 'NULL'), coalesce(i.actual::text, 'NULL'), coalesce(i.difference::text, 'NULL')),
      E'\n' order by i.area, i.check_code, i.subject_record_id, i.issue_code), 'none')
    from cdm.check_issue i where i.run_id = pg_temp.last_map_run() and i.link_id = 'd6000000-0000-4000-8000-000000000006' and i.severity = 'fail'$q$) end $$;

-- The latest test run's area_check rows of one check code for F: area:checked/failed/passed/abs_difference.
create function pg_temp.checks(p_code text) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(string_agg(area || ':' || checked_count || '/' || failed_count || '/' || passed::text || '/'
                                                      || coalesce(abs_difference::text, 'NULL'), ' ' order by area), 'none')
                             from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'
                              and check_code = %L$q$, p_code)) $$;

create function pg_temp.rent() returns text language sql as $$
  select pg_temp.q($q$select concat_ws(' | ', coalesce(account_class, 'NULL'), coalesce(class_issue, 'NULL'), coalesce(reserved_group, 'NULL'),
      coalesce(group_name, 'NULL'), coalesce(opening_balance::text, 'NULL'), coalesce(tally_closing_balance::text, 'NULL'))
    from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-led-05'$q$) $$;

create temp table f_b3 (k text primary key, v text) on commit drop;

select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map_f(false), 'ok|ok|mapped:new_link', 'block 3: base F (pulled, never mapped) is mapped by run_mapping(''test''), cause new_link') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ledgers(), pg_temp.base_ledgers(),
          'base F: 10 cdm.ledger rows with class, reserved group, group, opening, closing (Rent opening and Bharat closing absent = 0), bill-wise, credit days') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', l.source_record_id, l.source_system,
            (l.business_id = 'b6000000-0000-4000-8000-000000000006')::text, (l.link_id = 'd6000000-0000-4000-8000-000000000006')::text,
            to_char(l.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (l.ingested_at = (select m.ingested_at from src_tally.master m where m.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and m.guid = l.source_record_id))::text), E'\n' order by l.source_record_id)
          from cdm.ledger l where l.link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'f-led-01 tally true true 2026-12-23 12:30:21 true', 'f-led-02 tally true true 2026-12-23 12:30:22 true',
       'f-led-03 tally true true 2026-12-23 12:30:23 true', 'f-led-04 tally true true 2026-12-23 12:30:24 true',
       'f-led-05 tally true true 2026-12-23 12:30:25 true', 'f-led-06 tally true true 2026-12-23 12:30:26 true',
       'f-led-07 tally true true 2026-12-23 12:30:27 true', 'f-led-08 tally true true 2026-12-23 12:30:28 true',
       'f-led-09 tally true true 2026-12-23 12:30:29 true', 'f-led-10 tally true true 2026-12-23 12:30:30 true'),
     'AC-5 ledger: source_system tally, source_record_id = master guid, business and link of F, source_updated_at = the master''s synced_at, ingested_at = the landing row''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select count(*) filter (where id = md5('d6000000-0000-4000-8000-000000000006' || '|' || 'ledger' || '|' || source_record_id)::uuid)
                         || '/' || count(*) from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
          '10/10', 'AC-13 ledger: every id = md5(link_id || ''|ledger|'' || master guid)::uuid') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select count(*) filter (where gstin_state is null) || '/' || count(*) from cdm.ledger
                       where link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
          '10/10', 'A1-1: gstin_state is null on every F ledger (F has no PARTYGSTIN_STATE key)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.fails(), 'none', 'AC-7: the base F mapping raises no fail issue') end;

do $$ begin
  if not pg_temp.hosted() then insert into f_b3 values ('ids_xmin', pg_temp.ledger_ids(true)), ('ids', pg_temp.ledger_ids(false)); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map_f(true), 'ok|ok|mapped:forced', 'AC-3: a forced re-run on the unchanged copy') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is((pg_temp.ledger_ids(true) = (select v from f_b3 where k = 'ids_xmin'))::text || ' ' || pg_temp.ledgers(),
          'true ' || pg_temp.base_ledgers(), 'AC-3/AC-13: after the forced re-run every ledger keeps its id and xmin (no write) and its values') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a1') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'an edit at the source (a1: Sales (F) CLOSINGBALANCE 24000.01) is pulled and mapped, cause changed') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is((pg_temp.ledger_ids(false) = (select v from f_b3 where k = 'ids'))::text || ' '
          || pg_temp.q($q$select coalesce(string_agg(l.source_record_id, ',' order by l.source_record_id), 'none') from cdm.ledger l
                         where l.link_id = 'd6000000-0000-4000-8000-000000000006'
                           and l.source_record_id || '=' || l.id || ':' || l.xmin::text <> all (string_to_array((select v from f_b3 where k = 'ids_xmin'), ','))$q$)
          || ' ' || pg_temp.q($q$select tally_closing_balance::text from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006'
                                  and source_record_id = 'f-led-01'$q$),
          'true f-led-01 24000.0100', 'AC-13/AC-3: after the edit every id is unchanged and only Sales (F) was rewritten (closing 24,000.01)') end;

-- AC-6 issue part: d1-d3 (C3 on Rent, all 6 ledger areas) and h (C1 unreadable_balance on Rent, area other)
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('d1') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'd1 (Rent under Loop A (F)) pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.rent(), 'NULL | group_cycle | NULL | Loop A (F) | 0.0000 | -3000.0000', 'd1: Rent (F) is unclassified, class_issue group_cycle') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.fails(), concat_ws(E'\n',
            'bills C3 group_cycle ledger f-led-05 Rent (F) NULL NULL NULL', 'cash_bank C3 group_cycle ledger f-led-05 Rent (F) NULL NULL NULL',
            'other C3 group_cycle ledger f-led-05 Rent (F) NULL NULL NULL', 'party_balances C3 group_cycle ledger f-led-05 Rent (F) NULL NULL NULL',
            'purchases C3 group_cycle ledger f-led-05 Rent (F) NULL NULL NULL', 'sales C3 group_cycle ledger f-led-05 Rent (F) NULL NULL NULL'),
          'AC-6 d1: the only fail issues are C3 group_cycle naming Rent (F) in each of the 6 ledger areas (count-only: no figures)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.checks('C3'), 'bills:1/1/false/NULL cash_bank:1/1/false/NULL other:1/1/false/NULL party_balances:1/1/false/NULL '
                                'purchases:1/1/false/NULL sales:1/1/false/NULL',
          'AC-6 d1: area_check C3 in each ledger area: 1 checked, 1 failed, not passed, no rupee difference') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('d2') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'd2 (Rent under Orphan Group (F)) pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.rent(), 'NULL | group_missing | NULL | Orphan Group (F) | 0.0000 | -3000.0000', 'd2: Rent (F) is unclassified, class_issue group_missing') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.fails(), concat_ws(E'\n',
            'bills C3 group_missing ledger f-led-05 Rent (F) NULL NULL NULL', 'cash_bank C3 group_missing ledger f-led-05 Rent (F) NULL NULL NULL',
            'other C3 group_missing ledger f-led-05 Rent (F) NULL NULL NULL', 'party_balances C3 group_missing ledger f-led-05 Rent (F) NULL NULL NULL',
            'purchases C3 group_missing ledger f-led-05 Rent (F) NULL NULL NULL', 'sales C3 group_missing ledger f-led-05 Rent (F) NULL NULL NULL'),
          'AC-6 d2: the only fail issues are C3 group_missing naming Rent (F) in each of the 6 ledger areas') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.checks('C3'), 'bills:1/1/false/NULL cash_bank:1/1/false/NULL other:1/1/false/NULL party_balances:1/1/false/NULL '
                                'purchases:1/1/false/NULL sales:1/1/false/NULL',
          'AC-6 d2: area_check C3 in each ledger area: 1 checked, 1 failed') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('d3') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'd3 (Rent under Odd Reserved (F)) pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.rent(), 'NULL | reserved_unknown | NULL | Odd Reserved (F) | 0.0000 | -3000.0000', 'd3: Rent (F) is unclassified, class_issue reserved_unknown') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.fails(), concat_ws(E'\n',
            'bills C3 reserved_unknown ledger f-led-05 Rent (F) NULL NULL NULL', 'cash_bank C3 reserved_unknown ledger f-led-05 Rent (F) NULL NULL NULL',
            'other C3 reserved_unknown ledger f-led-05 Rent (F) NULL NULL NULL', 'party_balances C3 reserved_unknown ledger f-led-05 Rent (F) NULL NULL NULL',
            'purchases C3 reserved_unknown ledger f-led-05 Rent (F) NULL NULL NULL', 'sales C3 reserved_unknown ledger f-led-05 Rent (F) NULL NULL NULL'),
          'AC-6 d3: the only fail issues are C3 reserved_unknown naming Rent (F) in each of the 6 ledger areas') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.checks('C3'), 'bills:1/1/false/NULL cash_bank:1/1/false/NULL other:1/1/false/NULL party_balances:1/1/false/NULL '
                                'purchases:1/1/false/NULL sales:1/1/false/NULL',
          'AC-6 d3: area_check C3 in each ledger area: 1 checked, 1 failed') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('h') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'h (Rent OPENINGBALANCE "1,000.00") pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.rent(), 'indirect_expense | NULL | Indirect Expenses | Indirect Expenses | NULL | -3000.0000',
          'h: Rent (F) stays classified; its unreadable opening is stored as null, never 0') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.fails(), 'other C1 unreadable_balance ledger f-led-05 Rent (F) -3000.0000 NULL NULL',
          'AC-6 h: the only fail issue is C1 unreadable_balance on Rent (F) in other: expected = filed closing −3,000, actual and difference null') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.checks('C1'), 'bills:0/0/true/NULL cash_bank:2/0/true/NULL other:2/1/false/NULL party_balances:4/0/true/NULL '
                                'purchases:1/0/true/NULL sales:1/0/true/NULL',
          'AC-6 h: area_check C1 per ledger area (classified ledgers: sales 1, purchases 1, party 4, bills 0, cash_bank 2, other 2); only other fails') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'base F loaded, pulled and mapped again') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.fails() || E'\n' || pg_temp.ledgers(), 'none' || E'\n' || pg_temp.base_ledgers(),
          'back on base F: no fail issue and the 10 ledgers as in the oracle') end;

-- ============================================================================================================
-- Unknown variants; reset() leaves no F row
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('zz'), 'ERROR 22023', 'load_f(''zz''): unknown variant raises 22023') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f(null), 'ERROR 22023', 'load_f(null) raises 22023') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.stub_f(), '1|50|25|48|10|1', 'a rejected variant changes nothing: base F still at the stub') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.stub_f(), '0|0|0|0|0|0', 'reset() leaves no F row in any of the 6 source tables') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select concat_ws('|', (select count(*) from public.tally_companies), (select count(*) from public.tally_vouchers))$$),
          '5|24', 'reset() reloads A, B, C, X, Y (5 companies, 24 vouchers), never F') end;

select case when pg_temp.hosted() then skip('hosted: no run lock was taken', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released') end;

select * from finish();
rollback;
