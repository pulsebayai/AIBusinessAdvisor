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
-- Expected values are literals (spec §Test strategy 2), never computed by cdm.* functions or SQL over cdm or the copy.
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last (remote writes commit
-- outside this transaction); the cdm run lock taken at session level before any mapping and released at the end;
-- tenancy rows in this rolled-back transaction; mapping history (later blocks) filtered by trigger `test`.
-- Business b6…06 (no member) → link d6…06 → stub company F (5c…06), open consent.
-- Hosted dev (`app.test_target = 'hosted'`): block 1 never touches the stub, so every case skips with the reason.
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message: libpq messages name hosts).
begin;
select plan(105);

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
