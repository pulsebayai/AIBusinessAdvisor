-- 03 cdm-mapping: Fixture F (spec §Test strategy 2, AC-7) and, from step 4 on, the cdm mapping of it.
--
-- Block 1 (plan step 1, fixture guards; flagged: green on 02 code): Fixture F is loaded through the real 02 pull.
--   03c (03c plan step 1, flagged: green on 03b code): the 03c variants o1-o10, o7a-o7e, r1-r5, p1a-p1c, p2-p11 and pt
--   (fixture-f.sql header, "03c opening bills") join the same loop before the final base row, with literal counts,
--   the differing keys and one planted value each; they must stay green once M-03c-1 lands the opening bills.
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
-- Block 4 (plan step 8; red until map_link increment 3): vouchers, voucher lines and the C-checks on base F: the 24
--   cdm.voucher rows (V19 deleted, not mapped; party_ledger_id, A1-4) and the 32 voucher_line rows with literal
--   class, ledger, sign and own-transfer flag (14/6/1/1/1/7/1/1); AC-14 voucher rules (optional, cancelled, order,
--   memorandum, reversing journal, delivery and receipt notes post no lines); AC-5/AC-13 for voucher and
--   voucher_line; area_check C1-C9 on base (A1-3 zero rows; C9 = groups + 1 = 16 in all 7 areas, A1-4); AC-3
--   forced re-run writes no voucher or line. AC-6 issue part for a1, a2, a4, a5 (C1 exact to ₹0.01), c (C2 in the 6
--   ledger areas + C1 Capital) and e1 (C4 cash_bank + C1 Bank and Cash); v5's Physical Stock voucher posts no line;
--   AC-12(a) a hard-deleted V16 leaves no voucher or line; C5-C8 each fail once through an in-test source edit on
--   base F (V16 Sales +100; V15 Rent is_debit flipped; V13 Bank amount null; V12 date null); AC-11(d) a test trigger
--   on cdm.voucher raising P0001 for F → F failed + P0001, published state intact, a second link (stub X) maps in
--   the same run, F retried only after 5 min. Issue lists exclude area stock (03b adds stock issues; its own file).
-- Block 5 (plan step 9; red until map_link increment 4): bills on base F: the 6 bills (origin, bill date, credit_days
--   (A1-2), due date and origin, original, open), open at 7 and 14 Dec, the 15 allocations (Asha's 2 On Account
--   rows: bill_id null), B1 by hand, the warn (duplicate_new_ref, F-103) and info (no_bill_detail, Dev −7,500)
--   issues, B1-B6 area_check, 61 area_check rows (A1-3; 70 under 03b), AC-5/AC-13 for bill and bill_allocation;
--   AC-7 base F answers (area_result, area_status, today_checks for a member) keyed on the mapping version (P4);
--   AC-3 forced re-run: 0 writes (xmin and pg_stat_xact_user_tables) on the 5 record tables and area_result;
--   AC-12(a) allocation part (V3 hard-deleted); AC-6 exact area_result failing set for every 03a variant (a1-a5, a3′,
--   b, c, d1-d3, e1-e3, h, h′, v1, v2, v9, v5) with every other area usable, plus issue rows and differences for the
--   variants first covered here (a3, a3′, b, e2, e3, h′, v1 = AC-15 B2, v2, v9). Stock keyed on the version (P4).
-- Expected values are literals (spec §Test strategy 2), never computed by cdm.* functions or SQL over cdm or the copy.
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last (remote writes commit
-- outside this transaction); the cdm run lock taken at session level before any mapping and released at the end;
-- tenancy rows in this rolled-back transaction; mapping history (later blocks) filtered by trigger `test`.
-- Business b6…06 (no member) → link d6…06 → stub company F (5c…06), open consent.
-- Hosted dev (`app.test_target = 'hosted'`): block 1 never touches the stub, so every case skips with the reason.
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message: libpq messages name hosts).
begin;
select plan(336);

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
  -- 03c (opening bills, Profit & Loss A/c): fixture-f.sql header, "03c opening bills"
  (29, 'o1', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (30, 'o2', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-03,master:f-led-07,voucher:f-vch-027',
     $$select concat_ws(' ', v.date, coalesce(l.bill_allocations::text, 'null')) from src_tally.voucher v
        join src_tally.voucher_ledger_line l on l.source_company_id = v.source_company_id and l.voucher_guid = v.guid and l.line_no = 2
        where v.source_company_id = '5c000000-0000-4000-8000-000000000006' and v.guid = 'f-vch-027'$$,
     '2026-12-21 [{"NAME": "OB-1", "AMOUNT": "3000.00", "BILLTYPE": "Agst Ref"}]'),
  (31, 'o3', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-03,master:f-led-07,voucher:f-vch-027',
     $$select concat_ws(' ', v.date, coalesce(l.bill_allocations::text, 'null')) from src_tally.voucher v
        join src_tally.voucher_ledger_line l on l.source_company_id = v.source_company_id and l.voucher_guid = v.guid and l.line_no = 2
        where v.source_company_id = '5c000000-0000-4000-8000-000000000006' and v.guid = 'f-vch-027'$$,
     '2026-12-21 [{"NAME": "OB-9", "AMOUNT": "3000.00", "BILLTYPE": "Agst Ref"}]'),
  (32, 'o4', '1|50|25|48|10|1', 'master:f-led-08',
     $$select pg_temp.fm('f-led-08', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-08', 'CLOSINGBALANCE')$$, '"-2500.00" "-2500.00"'),
  (33, 'o5', '1|50|25|48|10|1', 'master:f-led-09',
     $$select pg_temp.fm('f-led-09', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-09', 'CLOSINGBALANCE')$$, '"8000.00" "21000.00"'),
  (34, 'o6', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (35, 'o7a', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (36, 'o7b', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (37, 'o7c', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (38, 'o7d', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (39, 'o7e', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (40, 'o8', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-7000.00" "-10000.00"'),
  (41, 'o9', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-01,master:f-led-07,master:f-led-08,voucher:f-vch-027',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-08', 'CLOSINGBALANCE')$$, '"-7000.00" "-800.00"'),
  (42, 'r1', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-01,master:f-led-08,voucher:f-vch-027',
     $$select concat_ws(' ', v.date, coalesce(l.bill_allocations::text, 'null')) from src_tally.voucher v
        join src_tally.voucher_ledger_line l on l.source_company_id = v.source_company_id and l.voucher_guid = v.guid and l.line_no = 1
        where v.source_company_id = '5c000000-0000-4000-8000-000000000006' and v.guid = 'f-vch-027'$$, '2026-12-02 null'),
  (43, 'r2', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-01,master:f-led-08,voucher:f-vch-027',
     $$select concat_ws(' ', v.date, coalesce(l.bill_allocations::text, 'null')) from src_tally.voucher v
        join src_tally.voucher_ledger_line l on l.source_company_id = v.source_company_id and l.voucher_guid = v.guid and l.line_no = 1
        where v.source_company_id = '5c000000-0000-4000-8000-000000000006' and v.guid = 'f-vch-027'$$, '2026-12-06 null'),
  (44, 'r3', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-01,master:f-led-08,master:f-led-10,voucher:f-vch-027',
     $$select concat_ws(' ', v.date, coalesce(l.bill_allocations::text, 'null')) || ' ' || pg_temp.fm('f-led-10', 'ISBILLWISEON') from src_tally.voucher v
        join src_tally.voucher_ledger_line l on l.source_company_id = v.source_company_id and l.voucher_guid = v.guid and l.line_no = 1
        where v.source_company_id = '5c000000-0000-4000-8000-000000000006' and v.guid = 'f-vch-027'$$,
     '2026-12-02 [{"NAME": "F-201", "AMOUNT": "-500.00", "BILLDATE": "20261202", "BILLTYPE": "New Ref"}] "Yes"'),
  (45, 'r4', '1|50|26|50|10|1', 'ledger_line:f-vch-027:L1,ledger_line:f-vch-027:L2,master:f-led-01,master:f-led-08,voucher:f-vch-027',
     $$select pg_temp.fm('f-led-08', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-08', 'CLOSINGBALANCE')$$, '"-1000.00" "-1800.00"'),
  (46, 'r5', '1|50|25|48|10|1', 'ledger_line:f-vch-003:L2',
     $$select coalesce(l.bill_allocations::text, 'null') || ' ' || l.amount from src_tally.voucher_ledger_line l
        where l.source_company_id = '5c000000-0000-4000-8000-000000000006' and l.voucher_guid = 'f-vch-003' and l.line_no = 2$$, 'null 12000.0000'),
  (47, 'p1a', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|null|absent|"25000.00"'),
  (48, 'p1b', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c||""|"25000.00"'),
  (49, 'p1c', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|Primary|"Primary"|"25000.00"'),
  (50, 'p2', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|null|absent|"26000.00"'),
  (51, 'p3', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|null|absent|absent'),
  (52, 'p4', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit and Loss A/c|null|absent|"25000.00"'),
  (53, 'p5', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c |null|absent|"25000.00"'),
  (54, 'p6', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|Vanished Group (F)|"Vanished Group (F)"|"25000.00"'),
  (55, 'p7', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Rent (P7)|null|absent|"25000.00"'),
  (56, 'p8', '1|52|25|48|10|1', 'master:f-led-11,master:f-led-12',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|null|absent|"25000.00",Profit & Loss A/c|null|absent|"25000.00"'),
  (57, 'p9', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|Capital Account|"Capital Account"|"25000.00"'),
  (58, 'pt', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Retained Profit (F)|Capital Account|"Capital Account"|"25000.00"'),
  (60, 'p10', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|null|absent|"Not Available (F)"'),
  (61, 'p11', '1|51|25|48|10|1', 'master:f-led-11',
     $$select string_agg(concat_ws('|', name, coalesce(parent, 'null'), coalesce((data -> 'PARENT')::text, 'absent'),
        coalesce((data -> 'CLOSINGBALANCE')::text, 'absent')), ',' order by guid) from src_tally.master
        where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-led-11', 'f-led-12')$$, 'Profit & Loss A/c|Capital Account|"Capital Account"|"26000.00"'),
  (59, 'o10', '1|50|25|48|10|1', 'master:f-led-07',
     $$select pg_temp.fm('f-led-07', 'OPENINGBALANCE') || ' ' || pg_temp.fm('f-led-07', 'CLOSINGBALANCE')$$, '"-2000.00" "-5000.00"'),
  (99, 'base', '1|50|25|48|10|1', 'none',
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
-- Block 4 (plan step 8): vouchers, voucher lines and the C-checks (C1 full, C2, C4-C9). Starts from block 3's
-- end state: base F mapped. Nothing here asserts app.area_result, the B-checks or the area_check total (step 9).
-- Issue lists exclude area `stock` (03b adds stock issues and C4/C8 stock rows; 06_cdm_stock_test owns them).
-- ============================================================================================================
-- F's cdm.voucher rows in guid order: guid | type | base | number | date | party name | party ledger guid (via
-- party_ledger_id) | amount | cancelled | optional | posts_ledgers | voucher_line rows.
create function pg_temp.vouchers() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', v.source_record_id, coalesce(v.voucher_type, 'NULL'),
      coalesce(v.base_type, 'NULL'), coalesce(v.voucher_number, 'NULL'), coalesce(v.date::text, 'NULL'), coalesce(v.party_ledger_name, 'NULL'),
      coalesce((select l.source_record_id from cdm.ledger l where l.id = v.party_ledger_id),
               case when v.party_ledger_id is null then 'NULL' else 'unknown id' end),
      coalesce(v.amount::text, 'NULL'), v.is_cancelled::text, v.is_optional::text, v.posts_ledgers::text,
      (select count(*) from cdm.voucher_line x where x.voucher_id = v.id)::text), E'\n' order by v.source_record_id collate "C"), '')
    from cdm.voucher v where v.link_id = 'd6000000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.base_vouchers() returns text language sql immutable as $$
  select concat_ws(E'\n', '24',
       'f-vch-001 | Sales | Sales | F/1 | 2026-12-01 | Asha Traders (F) | f-led-07 | 10000.0000 | false | false | true | 2',
       'f-vch-002 | Sales | Sales | F/2 | 2026-12-03 | Asha Traders (F) | f-led-07 | 10000.0000 | false | false | true | 2',
       'f-vch-003 | Receipt | Receipt | F/3 | 2026-12-05 | Asha Traders (F) | f-led-07 | 12000.0000 | false | false | true | 2',
       'f-vch-004 | Receipt | Receipt | F/4 | 2026-12-06 | Bharat Stores (F) | f-led-08 | 3000.0000 | false | false | true | 2',
       'f-vch-005 | Counter Sale (F) | Sales | F/5 | 2026-12-08 | Bharat Stores (F) | f-led-08 | 5000.0000 | false | false | true | 2',
       'f-vch-006 | Receipt | Receipt | F/6 | 2026-12-09 | Bharat Stores (F) | f-led-08 | 2000.0000 | false | false | true | 2',
       'f-vch-007 | Receipt | Receipt | F/7 | 2026-12-10 | Asha Traders (F) | f-led-07 | 1500.0000 | false | false | true | 2',
       'f-vch-008 | Sales | Sales | F/8 | 2026-12-11 | Asha Traders (F) | f-led-07 | 1000.0000 | false | false | true | 2',
       'f-vch-009 | Sales | Sales | F/9 | 2026-12-12 | Asha Traders (F) | f-led-07 | 500.0000 | false | false | true | 2',
       'f-vch-010 | Credit Note | Credit Note | F/10 | 2026-12-14 | Asha Traders (F) | f-led-07 | 5000.0000 | false | false | true | 2',
       'f-vch-011 | Debit Note | Debit Note | F/11 | 2026-12-15 | Chand Supplies (F) | f-led-09 | 2000.0000 | false | false | true | 2',
       'f-vch-012 | Purchase | Purchase | F/12 | 2026-12-02 | Chand Supplies (F) | f-led-09 | 20000.0000 | false | false | true | 2',
       'f-vch-013 | Payment | Payment | F/13 | 2026-12-20 | Chand Supplies (F) | f-led-09 | 5000.0000 | false | false | true | 2',
       'f-vch-014 | Contra | Contra | F/14 | 2026-12-16 | NULL | NULL | 4000.0000 | false | false | true | 2',
       'f-vch-015 | Journal | Journal | F/15 | 2026-12-31 | NULL | NULL | 3000.0000 | false | false | true | 2',
       'f-vch-016 | Sales | Sales | F/16 | 2026-12-22 | Dev Kirana (F) | f-led-10 | 2500.0000 | false | false | true | 2',
       'f-vch-017 | Sales | Sales | F/17 | 2026-12-23 | Asha Traders (F) | f-led-07 | 700.0000 | false | true | false | 0',
       'f-vch-018 | Sales | Sales | F/18 | 2026-12-23 | Asha Traders (F) | f-led-07 | 900.0000 | true | false | false | 0',
       'f-vch-020 | Sales Order | Sales Order | F/20 | 2026-12-23 | Dev Kirana (F) | f-led-10 | 1300.0000 | false | false | false | 0',
       'f-vch-021 | Memorandum | Memorandum | F/21 | 2026-12-23 | NULL | NULL | 400.0000 | false | false | false | 0',
       'f-vch-022 | Reversing Journal | Reversing Journal | F/22 | 2026-12-23 | NULL | NULL | 600.0000 | false | false | false | 0',
       'f-vch-023 | Delivery Note | Delivery Note | F/23 | 2026-12-18 | Bharat Stores (F) | f-led-08 | 1200.0000 | false | false | false | 0',
       'f-vch-024 | Receipt Note | Receipt Note | F/24 | 2026-12-17 | Chand Supplies (F) | f-led-09 | 2100.0000 | false | false | false | 0',
       'f-vch-025 | Stock Journal | Stock Journal | F/25 | 2026-12-19 | NULL | NULL | 2000.0000 | false | false | false | 0') $$;

-- F's cdm.voucher_line rows: id | ledger name | ledger guid (via ledger_id) | amount | is_debit | class | own transfer |
-- date | voucher guid (via voucher_id) | line_no.
create function pg_temp.vlines() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', x.source_record_id, coalesce(x.ledger_name, 'NULL'),
      coalesce((select l.source_record_id from cdm.ledger l where l.id = x.ledger_id),
               case when x.ledger_id is null then 'NULL' else 'unknown id' end),
      x.amount::text, coalesce(x.is_debit::text, 'NULL'), coalesce(x.line_class, 'NULL'), x.is_own_transfer::text,
      coalesce(x.date::text, 'NULL'), coalesce((select v.source_record_id from cdm.voucher v where v.id = x.voucher_id), 'unknown id'),
      x.line_no::text), E'\n' order by x.source_record_id collate "C"), '')
    from cdm.voucher_line x where x.link_id = 'd6000000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.base_vlines() returns text language sql immutable as $$
  select concat_ws(E'\n', '32',
       'f-vch-001:L1 | Asha Traders (F) | f-led-07 | -10000.0000 | true | party | false | 2026-12-01 | f-vch-001 | 1',
       'f-vch-001:L2 | Sales (F) | f-led-01 | 10000.0000 | false | sales | false | 2026-12-01 | f-vch-001 | 2',
       'f-vch-002:L1 | Asha Traders (F) | f-led-07 | -10000.0000 | true | party | false | 2026-12-03 | f-vch-002 | 1',
       'f-vch-002:L2 | Sales (F) | f-led-01 | 10000.0000 | false | sales | false | 2026-12-03 | f-vch-002 | 2',
       'f-vch-003:L1 | Bank (F) | f-led-03 | -12000.0000 | true | bank_cash | false | 2026-12-05 | f-vch-003 | 1',
       'f-vch-003:L2 | Asha Traders (F) | f-led-07 | 12000.0000 | false | party | false | 2026-12-05 | f-vch-003 | 2',
       'f-vch-004:L1 | Cash (F) | f-led-04 | -3000.0000 | true | bank_cash | false | 2026-12-06 | f-vch-004 | 1',
       'f-vch-004:L2 | Bharat Stores (F) | f-led-08 | 3000.0000 | false | party | false | 2026-12-06 | f-vch-004 | 2',
       'f-vch-005:L1 | Bharat Stores (F) | f-led-08 | -5000.0000 | true | party | false | 2026-12-08 | f-vch-005 | 1',
       'f-vch-005:L2 | Sales (F) | f-led-01 | 5000.0000 | false | sales | false | 2026-12-08 | f-vch-005 | 2',
       'f-vch-006:L1 | Bank (F) | f-led-03 | -2000.0000 | true | bank_cash | false | 2026-12-09 | f-vch-006 | 1',
       'f-vch-006:L2 | Bharat Stores (F) | f-led-08 | 2000.0000 | false | party | false | 2026-12-09 | f-vch-006 | 2',
       'f-vch-007:L1 | Cash (F) | f-led-04 | -1500.0000 | true | bank_cash | false | 2026-12-10 | f-vch-007 | 1',
       'f-vch-007:L2 | Asha Traders (F) | f-led-07 | 1500.0000 | false | party | false | 2026-12-10 | f-vch-007 | 2',
       'f-vch-008:L1 | Asha Traders (F) | f-led-07 | -1000.0000 | true | party | false | 2026-12-11 | f-vch-008 | 1',
       'f-vch-008:L2 | Sales (F) | f-led-01 | 1000.0000 | false | sales | false | 2026-12-11 | f-vch-008 | 2',
       'f-vch-009:L1 | Asha Traders (F) | f-led-07 | -500.0000 | true | party | false | 2026-12-12 | f-vch-009 | 1',
       'f-vch-009:L2 | Sales (F) | f-led-01 | 500.0000 | false | sales | false | 2026-12-12 | f-vch-009 | 2',
       'f-vch-010:L1 | Sales (F) | f-led-01 | -5000.0000 | true | sales_return | false | 2026-12-14 | f-vch-010 | 1',
       'f-vch-010:L2 | Asha Traders (F) | f-led-07 | 5000.0000 | false | party | false | 2026-12-14 | f-vch-010 | 2',
       'f-vch-011:L1 | Chand Supplies (F) | f-led-09 | -2000.0000 | true | party | false | 2026-12-15 | f-vch-011 | 1',
       'f-vch-011:L2 | Purchase (F) | f-led-02 | 2000.0000 | false | purchase_return | false | 2026-12-15 | f-vch-011 | 2',
       'f-vch-012:L1 | Purchase (F) | f-led-02 | -20000.0000 | true | purchase | false | 2026-12-02 | f-vch-012 | 1',
       'f-vch-012:L2 | Chand Supplies (F) | f-led-09 | 20000.0000 | false | party | false | 2026-12-02 | f-vch-012 | 2',
       'f-vch-013:L1 | Chand Supplies (F) | f-led-09 | -5000.0000 | true | party | false | 2026-12-20 | f-vch-013 | 1',
       'f-vch-013:L2 | Bank (F) | f-led-03 | 5000.0000 | false | bank_cash | false | 2026-12-20 | f-vch-013 | 2',
       'f-vch-014:L1 | Bank (F) | f-led-03 | -4000.0000 | true | bank_cash | true | 2026-12-16 | f-vch-014 | 1',
       'f-vch-014:L2 | Cash (F) | f-led-04 | 4000.0000 | false | bank_cash | true | 2026-12-16 | f-vch-014 | 2',
       'f-vch-015:L1 | Rent (F) | f-led-05 | -3000.0000 | true | indirect_expense | false | 2026-12-31 | f-vch-015 | 1',
       'f-vch-015:L2 | Capital (F) | f-led-06 | 3000.0000 | false | other | false | 2026-12-31 | f-vch-015 | 2',
       'f-vch-016:L1 | Dev Kirana (F) | f-led-10 | -2500.0000 | true | party | false | 2026-12-22 | f-vch-016 | 1',
       'f-vch-016:L2 | Sales (F) | f-led-01 | 2500.0000 | false | sales | false | 2026-12-22 | f-vch-016 | 2') $$;

-- Every `fail` issue of the latest test run for F outside area stock (optionally only some check codes):
-- area check issue subject_kind subject_id [subject_name: ledger/party subjects only] expected actual difference.
create function pg_temp.lfails(p_codes text[]) returns text language sql as $$
  select case when not exists (select from cdm.mapping_link_run lr where lr.run_id = pg_temp.last_map_run()
                                  and lr.link_id = 'd6000000-0000-4000-8000-000000000006' and lr.status = 'mapped') then 'no mapped run' else
  pg_temp.q(format($q$select coalesce(string_agg(concat_ws(' ', i.area, i.check_code, i.issue_code, i.subject_kind, coalesce(i.subject_record_id, 'NULL'),
      case when i.subject_kind in ('ledger', 'party') then coalesce(i.subject_name, 'NULL') end,
      coalesce(i.expected::text, 'NULL'), coalesce(i.actual::text, 'NULL'), coalesce(i.difference::text, 'NULL')),
      E'\n' order by i.area collate "C", i.check_code collate "C", i.subject_record_id collate "C", i.issue_code collate "C"), 'none')
    from cdm.check_issue i where i.run_id = pg_temp.last_map_run() and i.link_id = 'd6000000-0000-4000-8000-000000000006'
     and i.severity = 'fail' and i.area <> 'stock' and (%L::text[] is null or i.check_code = any (%L::text[]))$q$, p_codes, p_codes)) end $$;

-- The latest test run's area_check rows of one check code for F in the 6 ledger areas: area:checked/failed/passed/abs_difference.
create function pg_temp.lchecks(p_code text) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(string_agg(area || ':' || checked_count || '/' || failed_count || '/' || passed::text || '/'
                                                      || coalesce(abs_difference::text, 'NULL'), ' ' order by area collate "C"), 'none')
                             from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'
                              and check_code = %L and area <> 'stock'$q$, p_code)) $$;

-- One DML statement at the stub (admin DSN; commits there): the number of rows it touched.
create function pg_temp.edit(p_sql text) returns text language sql as $$
  select pg_temp.src(format('with e as (%s returning 1) select count(*)::text from e', p_sql)) $$;

-- load_f(base) + one edit at the stub, then pull and map: 'loaded <rows> <pull> <map>'.
create function pg_temp.base_edit_map(p_sql text) returns text language sql as $$
  select concat_ws(' ', pg_temp.load_f('base'), pg_temp.edit(p_sql), pg_temp.pull(), pg_temp.map_f(false)) $$;

-- 'guid=id:xmin' of F's vouchers and voucher lines.
create function pg_temp.vx() returns text language sql as $$
  select pg_temp.q($q$select (select string_agg(source_record_id || '=' || id || ':' || xmin::text, ',' order by source_record_id collate "C")
                               from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006') || ';'
                          || (select string_agg(source_record_id || '=' || id || ':' || xmin::text, ',' order by source_record_id collate "C")
                               from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006')$q$) $$;

create temp table f_b4 (k text primary key, v text) on commit drop;

-- ---- base F (published by block 3) --------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.vouchers(), pg_temp.base_vouchers(),
          'base F: 24 cdm.voucher rows (V19 deleted, not mapped) with type, base, number, date, party name and party_ledger_id, amount, flags, posts_ledgers and line count; only V1-V16 post') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.vlines(), pg_temp.base_vlines(),
          'base F: 32 cdm.voucher_line rows (V1-V16) with ledger and ledger_id, amount, is_debit, line_class, own transfer, date, voucher, line_no') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(c || ' ' || n, ', ' order by c collate "C") from (select coalesce(line_class, 'NULL') c, count(*) n
                         from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006' group by 1) t$q$) || ' / own: '
          || pg_temp.q($q$select coalesce(string_agg(source_record_id, ',' order by source_record_id collate "C"), 'none') from cdm.voucher_line
                         where link_id = 'd6000000-0000-4000-8000-000000000006' and is_own_transfer$q$),
          'bank_cash 7, indirect_expense 1, other 1, party 14, purchase 1, purchase_return 1, sales 6, sales_return 1 / own: f-vch-014:L1,f-vch-014:L2',
          'line classes 14 party, 6 sales, 1 sales_return, 1 purchase, 1 purchase_return, 7 bank_cash, 1 indirect_expense, 1 other; only V14''s 2 lines are own transfers') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', v.source_record_id, v.source_system,
            (v.business_id = 'b6000000-0000-4000-8000-000000000006')::text, (v.link_id = 'd6000000-0000-4000-8000-000000000006')::text,
            to_char(v.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (v.ingested_at = (select s.ingested_at from src_tally.voucher s where s.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and s.guid = v.source_record_id))::text), E'\n' order by v.source_record_id collate "C")
          from cdm.voucher v where v.link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'f-vch-001 tally true true 2026-12-23 12:31:00 true',
       'f-vch-002 tally true true 2026-12-23 12:32:00 true',
       'f-vch-003 tally true true 2026-12-23 12:33:00 true',
       'f-vch-004 tally true true 2026-12-23 12:34:00 true',
       'f-vch-005 tally true true 2026-12-23 12:35:00 true',
       'f-vch-006 tally true true 2026-12-23 12:36:00 true',
       'f-vch-007 tally true true 2026-12-23 12:37:00 true',
       'f-vch-008 tally true true 2026-12-23 12:38:00 true',
       'f-vch-009 tally true true 2026-12-23 12:39:00 true',
       'f-vch-010 tally true true 2026-12-23 12:40:00 true',
       'f-vch-011 tally true true 2026-12-23 12:41:00 true',
       'f-vch-012 tally true true 2026-12-23 12:42:00 true',
       'f-vch-013 tally true true 2026-12-23 12:43:00 true',
       'f-vch-014 tally true true 2026-12-23 12:44:00 true',
       'f-vch-015 tally true true 2026-12-23 12:45:00 true',
       'f-vch-016 tally true true 2026-12-23 12:46:00 true',
       'f-vch-017 tally true true 2026-12-23 12:47:00 true',
       'f-vch-018 tally true true 2026-12-23 12:48:00 true',
       'f-vch-020 tally true true 2026-12-23 12:50:00 true',
       'f-vch-021 tally true true 2026-12-23 12:51:00 true',
       'f-vch-022 tally true true 2026-12-23 12:52:00 true',
       'f-vch-023 tally true true 2026-12-23 12:53:00 true',
       'f-vch-024 tally true true 2026-12-23 12:54:00 true',
       'f-vch-025 tally true true 2026-12-23 12:55:00 true'),
     'AC-5 voucher: source_system tally, source_record_id = voucher guid, business and link of F, source_updated_at = the voucher''s synced_at, ingested_at = the landing row''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', x.source_record_id, x.source_system,
            (x.business_id = 'b6000000-0000-4000-8000-000000000006')::text, (x.link_id = 'd6000000-0000-4000-8000-000000000006')::text,
            to_char(x.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (x.ingested_at = (select s.ingested_at from src_tally.voucher s where s.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and s.guid = split_part(x.source_record_id, ':', 1)))::text), E'\n' order by x.source_record_id collate "C")
          from cdm.voucher_line x where x.link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'f-vch-001:L1 tally true true 2026-12-23 12:31:00 true',
       'f-vch-001:L2 tally true true 2026-12-23 12:31:00 true',
       'f-vch-002:L1 tally true true 2026-12-23 12:32:00 true',
       'f-vch-002:L2 tally true true 2026-12-23 12:32:00 true',
       'f-vch-003:L1 tally true true 2026-12-23 12:33:00 true',
       'f-vch-003:L2 tally true true 2026-12-23 12:33:00 true',
       'f-vch-004:L1 tally true true 2026-12-23 12:34:00 true',
       'f-vch-004:L2 tally true true 2026-12-23 12:34:00 true',
       'f-vch-005:L1 tally true true 2026-12-23 12:35:00 true',
       'f-vch-005:L2 tally true true 2026-12-23 12:35:00 true',
       'f-vch-006:L1 tally true true 2026-12-23 12:36:00 true',
       'f-vch-006:L2 tally true true 2026-12-23 12:36:00 true',
       'f-vch-007:L1 tally true true 2026-12-23 12:37:00 true',
       'f-vch-007:L2 tally true true 2026-12-23 12:37:00 true',
       'f-vch-008:L1 tally true true 2026-12-23 12:38:00 true',
       'f-vch-008:L2 tally true true 2026-12-23 12:38:00 true',
       'f-vch-009:L1 tally true true 2026-12-23 12:39:00 true',
       'f-vch-009:L2 tally true true 2026-12-23 12:39:00 true',
       'f-vch-010:L1 tally true true 2026-12-23 12:40:00 true',
       'f-vch-010:L2 tally true true 2026-12-23 12:40:00 true',
       'f-vch-011:L1 tally true true 2026-12-23 12:41:00 true',
       'f-vch-011:L2 tally true true 2026-12-23 12:41:00 true',
       'f-vch-012:L1 tally true true 2026-12-23 12:42:00 true',
       'f-vch-012:L2 tally true true 2026-12-23 12:42:00 true',
       'f-vch-013:L1 tally true true 2026-12-23 12:43:00 true',
       'f-vch-013:L2 tally true true 2026-12-23 12:43:00 true',
       'f-vch-014:L1 tally true true 2026-12-23 12:44:00 true',
       'f-vch-014:L2 tally true true 2026-12-23 12:44:00 true',
       'f-vch-015:L1 tally true true 2026-12-23 12:45:00 true',
       'f-vch-015:L2 tally true true 2026-12-23 12:45:00 true',
       'f-vch-016:L1 tally true true 2026-12-23 12:46:00 true',
       'f-vch-016:L2 tally true true 2026-12-23 12:46:00 true'),
     'AC-5 voucher_line: source_record_id = <voucher guid>:L<line_no>; source_updated_at = its voucher''s synced_at, ingested_at = its voucher''s landing ingested_at') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select (select count(*) filter (where id = md5('d6000000-0000-4000-8000-000000000006' || '|' || 'voucher' || '|' || source_record_id)::uuid)
                                 || '/' || count(*) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006') || ' '
                         || (select count(*) filter (where id = md5('d6000000-0000-4000-8000-000000000006' || '|' || 'voucher_line' || '|' || source_record_id)::uuid
                                                       and voucher_id = md5('d6000000-0000-4000-8000-000000000006' || '|' || 'voucher' || '|' || split_part(source_record_id, ':', 1))::uuid)
                                 || '/' || count(*) from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006')$q$),
          '24/24 32/32', 'AC-13 voucher and voucher_line: id = md5(link_id || ''|voucher|'' or ''|voucher_line|'' || source_record_id)::uuid; voucher_id = its voucher''s id') end;

-- C-check area_check rows on base F (A1-3: one row per area x check, 0/0 rows included; C9 in all 7 areas; checked
-- counts by the area sets of spec §Reconciliation checks; C5 and C8: + bills for each voucher with a party line).
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C1'), 'bills:0/0/true/NULL cash_bank:2/0/true/NULL other:2/0/true/NULL party_balances:4/0/true/NULL purchases:1/0/true/NULL sales:1/0/true/NULL',
          'base F C1 (full: Σ lines): every classified ledger passes; checked per area sales 1, purchases 1, party 4, bills 0, cash_bank 2, other 2') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C2') || ' | ' || pg_temp.lchecks('C4') || ' | ' || pg_temp.lchecks('C7'),
          'bills:0/0/true/NULL cash_bank:0/0/true/NULL other:0/0/true/NULL party_balances:0/0/true/NULL purchases:0/0/true/NULL sales:0/0/true/NULL | '
          'bills:0/0/true/NULL cash_bank:0/0/true/NULL other:0/0/true/NULL party_balances:0/0/true/NULL purchases:0/0/true/NULL sales:0/0/true/NULL | '
          'bills:0/0/true/NULL cash_bank:0/0/true/NULL other:0/0/true/NULL party_balances:0/0/true/NULL purchases:0/0/true/NULL sales:0/0/true/NULL',
          'base F C2, C4, C7: no subject (every line resolves, every voucher type is known, every amount present): 0/0 passing rows in the 6 ledger areas') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C5'), 'bills:14/0/true/NULL cash_bank:6/0/true/NULL other:1/0/true/NULL party_balances:14/0/true/NULL purchases:2/0/true/NULL sales:7/0/true/NULL',
          'base F C5: the 16 posting vouchers balance; checked per area = vouchers with a line there (bills: the 14 with a party line)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C6'), 'bills:0/0/true/NULL cash_bank:7/0/true/NULL other:2/0/true/NULL party_balances:14/0/true/NULL purchases:2/0/true/NULL sales:7/0/true/NULL',
          'base F C6: the 32 posting lines have the sign of is_debit; checked per area of the line''s ledger') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C8'), 'bills:14/0/true/NULL cash_bank:6/0/true/NULL other:1/0/true/NULL party_balances:14/0/true/NULL purchases:2/0/true/NULL sales:7/0/true/NULL',
          'base F C8: every posting voucher has a date; area sets as C5 (stock-only vouchers V23-V25 touch no ledger area)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.checks('C9'), 'bills:16/0/true/NULL cash_bank:16/0/true/NULL other:16/0/true/NULL party_balances:16/0/true/NULL purchases:16/0/true/NULL sales:16/0/true/NULL stock:16/0/true/NULL',
          'base F C9 (A1-4): 15 (voucher_type, month) groups + 1 line-count subject = 16 checked in each of the 7 areas, all equal to the copy') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select coalesce(string_agg(distinct check_code, ',' order by check_code), 'none') from cdm.check_issue
                       where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006' and severity = 'fail'$q$),
          'none', 'base F: no fail issue from any check in any area (AC-7)') end;

-- AC-3: a forced re-run writes no voucher or voucher_line row
do $$ begin
  if not pg_temp.hosted() then insert into f_b4 values ('vx', pg_temp.vx()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map_f(true) || ' ' || (pg_temp.vx() = (select v from f_b4 where k = 'vx'))::text, 'ok|ok|mapped:forced true',
          'AC-3/AC-13: a forced re-run keeps every voucher and voucher_line id and xmin (no write)') end;

-- ---- AC-6 issue part (C1 exact to ₹0.01, difference stored): a1, a2, a4, a5 ----------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a1') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'a1 pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C1'),
          'sales C1 ledger_closing ledger f-led-01 Sales (F) 24000.0100 24000.0000 0.0100' || E'\n'
          'bills:0/0/true/NULL cash_bank:2/0/true/NULL other:2/0/true/NULL party_balances:4/0/true/NULL purchases:1/0/true/NULL sales:1/1/false/0.0100',
          'AC-6 a1: the only fail issue is C1 on Sales (F) in sales: expected 24,000.01 (filed), actual 24,000 (opening + Σ lines), difference 0.01') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a2') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'a2 pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C1'),
          'purchases C1 ledger_closing ledger f-led-02 Purchase (F) -17999.9900 -18000.0000 0.0100' || E'\n'
          'bills:0/0/true/NULL cash_bank:2/0/true/NULL other:2/0/true/NULL party_balances:4/0/true/NULL purchases:1/1/false/0.0100 sales:1/0/true/NULL',
          'AC-6 a2: the only fail issue is C1 on Purchase (F) in purchases: expected −17,999.99, actual −18,000, difference 0.01') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a4') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'a4 pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C1'),
          'cash_bank C1 ledger_closing ledger f-led-03 Bank (F) -112999.9900 -113000.0000 0.0100' || E'\n'
          'bills:0/0/true/NULL cash_bank:2/1/false/0.0100 other:2/0/true/NULL party_balances:4/0/true/NULL purchases:1/0/true/NULL sales:1/0/true/NULL',
          'AC-6 a4: the only fail issue is C1 on Bank (F) in cash_bank: expected −1,12,999.99, actual −1,13,000, difference 0.01') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('a5') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'a5 pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C1'),
          'other C1 ledger_closing ledger f-led-05 Rent (F) -2999.9900 -3000.0000 0.0100' || E'\n'
          'bills:0/0/true/NULL cash_bank:2/0/true/NULL other:2/1/false/0.0100 party_balances:4/0/true/NULL purchases:1/0/true/NULL sales:1/0/true/NULL',
          'AC-6 a5: the only fail issue is C1 on Rent (F) in other: expected −2,999.99, actual −3,000 (absent opening = 0), difference 0.01') end;

-- ---- AC-6 c: a line naming a missing ledger → C2 in all 6 ledger areas, C1 on Capital ---------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('c') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'c pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null), concat_ws(E'\n',
            'bills C2 ledger_missing voucher_line f-vch-015:L2 0.0000 3000.0000 -3000.0000',
            'cash_bank C2 ledger_missing voucher_line f-vch-015:L2 0.0000 3000.0000 -3000.0000',
            'other C1 ledger_closing ledger f-led-06 Capital (F) 118000.0000 115000.0000 3000.0000',
            'other C2 ledger_missing voucher_line f-vch-015:L2 0.0000 3000.0000 -3000.0000',
            'party_balances C2 ledger_missing voucher_line f-vch-015:L2 0.0000 3000.0000 -3000.0000',
            'purchases C2 ledger_missing voucher_line f-vch-015:L2 0.0000 3000.0000 -3000.0000',
            'sales C2 ledger_missing voucher_line f-vch-015:L2 0.0000 3000.0000 -3000.0000'),
          'AC-6 c: C2 ledger_missing on V15 line 2 in each of the 6 ledger areas (expected 0, actual = amount 3,000), and C1 on Capital (F) (expected 1,18,000, actual 1,15,000, difference 3,000)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C2') || ' | ' || pg_temp.q($q$select concat_ws(' | ', ledger_name, coalesce(ledger_id::text, 'NULL'), coalesce(line_class, 'NULL'), amount, is_own_transfer::text)
                                                         from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-015:L2'$q$),
          'bills:1/1/false/3000.0000 cash_bank:1/1/false/3000.0000 other:1/1/false/3000.0000 party_balances:1/1/false/3000.0000 purchases:1/1/false/3000.0000 sales:1/1/false/3000.0000'
          ' | Missing Ledger (F) | NULL | NULL | 3000.0000 | false',
          'AC-6 c: area_check C2 1/1 in each ledger area (abs difference 3,000); the line is stored with ledger_id and line_class null (the orphan line, AC-7)') end;

-- ---- AC-6 e1: an unknown voucher type → C4 in cash_bank (its ledgers' area), C1 on Bank and Cash ----------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('e1') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'e1 pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null), concat_ws(E'\n',
            'cash_bank C1 ledger_closing ledger f-led-03 Bank (F) -113000.0000 -109000.0000 -4000.0000',
            'cash_bank C1 ledger_closing ledger f-led-04 Cash (F) -10500.0000 -14500.0000 4000.0000',
            'cash_bank C4 type_missing voucher f-vch-014 NULL NULL NULL'),
          'AC-6 e1: C4 type_missing on V14 in cash_bank only (no bill-wise party line), and C1 on Bank (F) (−4,000) and Cash (F) (+4,000), whose V14 lines are not posted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lchecks('C4') || ' | ' || pg_temp.q($q$select concat_ws(' | ', voucher_type, coalesce(base_type, 'NULL'), posts_ledgers::text,
                                                            (select count(*) from cdm.voucher_line x where x.voucher_id = v.id),
                                                            (select count(*) from cdm.voucher_line x where x.link_id = v.link_id))
                                                         from cdm.voucher v where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-014'$q$),
          'bills:0/0/true/NULL cash_bank:1/1/false/NULL other:0/0/true/NULL party_balances:0/0/true/NULL purchases:0/0/true/NULL sales:0/0/true/NULL'
          ' | Mystery Type (F) | NULL | false | 0 | 30',
          'AC-6 e1: area_check C4 1/1 in cash_bank only; V14 is mapped unclassified (base null), posts no lines (30 lines left)') end;

-- ---- v5: a Physical Stock voucher is mapped without lines and fails nothing in the ledger areas ------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('v5') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'v5 pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || ' | ' || pg_temp.q($q$select concat_ws(' | ', count(*), (select concat_ws(' | ', voucher_type, coalesce(base_type, 'NULL'),
                                         coalesce(date::text, 'NULL'), coalesce(amount::text, 'NULL'), posts_ledgers::text, (select count(*) from cdm.voucher_line x where x.voucher_id = v.id))
                                       from cdm.voucher v where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-026'),
                                     (select count(*) from cdm.voucher_line x where x.link_id = 'd6000000-0000-4000-8000-000000000006'))
                       from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
          'none | 25 | Physical Stock | Physical Stock | 2026-12-21 | NULL | false | 0 | 32',
          'v5: V26 Physical Stock is mapped (base Physical Stock, posts_ledgers false, no lines; 25 vouchers, 32 lines) and raises no fail issue in the ledger areas') end;

-- ---- AC-12(a): a hard-deleted voucher → the voucher and its lines are gone ------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed', 'base F loaded, pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(' ', pg_temp.edit($q$delete from public.tally_vouchers where id = '5e000006-0000-4000-8000-000000000016'$q$), pg_temp.pull(), pg_temp.map_f(false)),
          '1 ok|trusted ok|ok|mapped:changed', 'AC-12(a): V16 hard-deleted at the source (its lines cascade); pulled and mapped, cause changed') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select concat_ws(' ', (select count(*) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006'),
                         (select count(*) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-016'),
                         (select count(*) from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006'),
                         (select count(*) from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id like 'f-vch-016:%'),
                         (select count(*) from cdm.voucher_line where id in (md5('d6000000-0000-4000-8000-000000000006|voucher_line|f-vch-016:L1')::uuid,
                                                                             md5('d6000000-0000-4000-8000-000000000006|voucher_line|f-vch-016:L2')::uuid)))$q$),
          '23 0 30 0 0', 'AC-12(a): V16 and its 2 lines are gone from cdm (23 vouchers, 30 lines)') end;

-- ---- C5-C8 each fail once through an in-test source edit on base F ---------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.base_edit_map($q$update public.tally_voucher_ledger_entries set amount = 2600.00
                                    where voucher_id = '5e000006-0000-4000-8000-000000000016' and line_no = 2$q$),
          'loaded 1 ok|trusted ok|ok|mapped:changed', 'C5 edit: V16''s Sales line +100 (2,600), pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C5'), concat_ws(E'\n',
            'bills C5 voucher_balanced voucher f-vch-016 0.0000 100.0000 -100.0000',
            'party_balances C5 voucher_balanced voucher f-vch-016 0.0000 100.0000 -100.0000',
            'sales C1 ledger_closing ledger f-led-01 Sales (F) 24000.0000 24100.0000 -100.0000',
            'sales C5 voucher_balanced voucher f-vch-016 0.0000 100.0000 -100.0000',
            'bills:14/1/false/100.0000 cash_bank:6/0/true/NULL other:1/0/true/NULL party_balances:14/1/false/100.0000 purchases:2/0/true/NULL sales:7/1/false/100.0000'),
          'C5: V16 does not balance (expected 0, actual Σ lines 100) in its lines'' areas sales, party_balances + bills (party line); C1 on Sales (F) follows (−100)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.base_edit_map($q$update public.tally_voucher_ledger_entries set is_debit = false
                                    where voucher_id = '5e000006-0000-4000-8000-000000000015' and line_no = 1$q$),
          'loaded 1 ok|trusted ok|ok|mapped:changed', 'C6 edit: V15''s Rent line is_debit flipped to false (amount stays −3,000), pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C6'), concat_ws(E'\n',
            'other C6 line_sign voucher_line f-vch-015:L1 NULL NULL NULL',
            'bills:0/0/true/NULL cash_bank:7/0/true/NULL other:2/1/false/NULL party_balances:14/0/true/NULL purchases:2/0/true/NULL sales:7/0/true/NULL'),
          'C6: the only fail issue is line_sign on V15 line 1 in other (Rent''s area; count-only, no figures)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.base_edit_map($q$update public.tally_voucher_ledger_entries set amount = null
                                    where voucher_id = '5e000006-0000-4000-8000-000000000013' and line_no = 2$q$),
          'loaded 1 ok|trusted ok|ok|mapped:changed', 'C7 edit: V13''s Bank line amount null, pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(array['C1', 'C7']) || E'\n' || pg_temp.lchecks('C7') || E'\n'
          || pg_temp.q($q$select coalesce(string_agg(distinct concat_ws(' ', check_code, issue_code, subject_kind, subject_record_id, expected, actual, difference), ','), 'none')
                         from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'
                          and severity = 'fail' and check_code = 'C5'$q$) || E'\n'
          || pg_temp.q($q$select count(*) || ' ' || count(*) filter (where source_record_id = 'f-vch-013:L2') from cdm.voucher_line
                         where link_id = 'd6000000-0000-4000-8000-000000000006'$q$), concat_ws(E'\n',
            'cash_bank C1 ledger_closing ledger f-led-03 Bank (F) -113000.0000 -118000.0000 5000.0000',
            'cash_bank C7 line_amount_present voucher_line f-vch-013:L2 NULL NULL NULL',
            'bills:0/0/true/NULL cash_bank:1/1/false/NULL other:0/0/true/NULL party_balances:0/0/true/NULL purchases:0/0/true/NULL sales:0/0/true/NULL',
            'C5 voucher_balanced voucher f-vch-013 0.0000 -5000.0000 5000.0000',
            '31 0'),
          'C7: line_amount_present on V13 line 2 in cash_bank (Bank''s area), the line is not stored (31 lines); C1 on Bank (F) (+5,000) and C5 on V13 (Σ −5,000) follow') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.base_edit_map($q$update public.tally_vouchers set date = null where id = '5e000006-0000-4000-8000-000000000012'$q$),
          'loaded 1 ok|trusted ok|ok|mapped:changed', 'C8 edit: V12''s date null, pulled and mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.lchecks('C8') || E'\n'
          || pg_temp.q($q$select concat_ws(' ', coalesce(v.date::text, 'NULL'), (select string_agg(coalesce(x.date::text, 'NULL'), ',') from cdm.voucher_line x where x.voucher_id = v.id))
                         from cdm.voucher v where v.link_id = 'd6000000-0000-4000-8000-000000000006' and v.source_record_id = 'f-vch-012'$q$), concat_ws(E'\n',
            'bills C8 voucher_date_present voucher f-vch-012 NULL NULL NULL',
            'party_balances C8 voucher_date_present voucher f-vch-012 NULL NULL NULL',
            'purchases C8 voucher_date_present voucher f-vch-012 NULL NULL NULL',
            'bills:14/1/false/NULL cash_bank:6/0/true/NULL other:1/0/true/NULL party_balances:14/1/false/NULL purchases:2/1/false/NULL sales:7/0/true/NULL',
            'NULL NULL,NULL'),
          'C8: the only fail issues are voucher_date_present on V12 in purchases, party_balances and bills (Chand bill-wise); V12 and its lines are stored with a null date') end;

-- ---- AC-11(d): a mapping error on one link (test trigger on cdm.voucher raising P0001) -------------------------
-- A second link (business b6…16 → stub company X) is due in the same run (new_link) and maps; F fails and keeps
-- its published state; F is skipped for 5 minutes, then retried. X is unlinked afterwards.
create function pg_temp.t08_refuse() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(new.link_id, old.link_id) = 'd6000000-0000-4000-8000-000000000006' then
    raise exception using errcode = 'P0001', message = 't08 planted voucher failure';
  end if;
  return coalesce(new, old);
end $$;

-- F's published state: published run | area_result (with xmin) | V14's type | voucher count.
create function pg_temp.f_pub() returns text language sql as $$
  select pg_temp.q($q$select concat_ws(' | ', (select published_run_id from app.mapping_state where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select string_agg(concat_ws(',', area, passed, coalesce(reason, 'null'), issue_count, run_id, xmin), ';' order by area collate "C")
         from app.area_result where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select voucher_type from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-014'),
      (select count(*) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006'))$q$) $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'AC-11(d) setup: base F loaded, pulled and mapped (published)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6000000-0000-4000-8000-000000000016', 'Fixture F Second (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6000000-0000-4000-8000-000000000016', 'b6000000-0000-4000-8000-000000000016', 'tally',
       '5c000000-0000-4000-8000-000000000004', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6000000-0000-4000-8000-000000000016', 'tally', 'test-v1')$$)
    || ' ' || pg_temp.load_f('e1') || '|' || pg_temp.pull()
    || ' ' || pg_temp.q($q$select status from src_tally.replica_company_run where link_id = 'd6000000-0000-4000-8000-000000000016'
                           and run_id = (select max(id) from src_tally.replica_run)$q$),
    'ok loaded|ok|trusted trusted', 'AC-11(d) setup: a second link (b6…16 → stub X, open consent); e1 loaded (V14 changes); both pulled trusted') end;
do $$ begin
  if not pg_temp.hosted() then insert into f_b4 values ('pub', pg_temp.f_pub()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x($$create trigger t08_refuse before insert or update or delete on cdm.voucher
                        for each row execute function pg_temp.t08_refuse()$$), 'ok',
          'AC-11(d) setup: a test trigger on cdm.voucher raising P0001 for F''s rows') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map_f(false) || ' ' || pg_temp.q($q$select string_agg(status || ':' || cause || ':' || coalesce(error_sqlstate, 'null'), ',')
                                                     from cdm.mapping_link_run where run_id = pg_temp.last_map_run()
                                                      and link_id = 'd6000000-0000-4000-8000-000000000016'$q$),
          'partial|partial|failed:changed mapped:new_link:null',
          'AC-11(d): F''s link fails (run partial) while the other link in the same run maps (new_link)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select concat_ws('|', lr.error_sqlstate, coalesce(lr.rows_inserted::text, 'null'), m.last_status, m.last_error_sqlstate)
                       from cdm.mapping_link_run lr join app.mapping_state m on m.link_id = lr.link_id
                      where lr.run_id = pg_temp.last_map_run() and lr.link_id = 'd6000000-0000-4000-8000-000000000006'$q$)
          || ' ' || (pg_temp.f_pub() = (select v from f_b4 where k = 'pub'))::text || ' ' || split_part(pg_temp.f_pub(), ' | ', 3),
          'P0001|null|failed|P0001 true Contra',
          'AC-11(d): F''s link run and mapping_state carry SQLSTATE P0001; the published state is intact (run, area_result xmin, V14 still Contra, voucher count)') end;
select case when pg_temp.hosted() then skip('hosted: no test trigger is created', 1)
  else is(pg_temp.x('drop trigger t08_refuse on cdm.voucher') || ' ' || pg_temp.map_f(false), 'ok idle|norun|none',
          'AC-11(d): with the trigger dropped, F is not retried within 5 minutes of its attempt (idle; X is not due)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.x($$update app.mapping_state set last_attempt_at = clock_timestamp() - interval '5 minutes 1 second'
                       where link_id = 'd6000000-0000-4000-8000-000000000006'$$) || ' ' || pg_temp.map_f(false) || ' '
          || split_part(pg_temp.f_pub(), ' | ', 3),
          'ok ok|ok|mapped:retry Mystery Type (F)', 'AC-11(d): 5:01 after the attempt F is retried and mapped (cause retry); V14 now carries the e1 type') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd6000000-0000-4000-8000-000000000016'$$), 'ok',
          'AC-11(d) cleanup: the second link is unlinked (no longer eligible)') end;

-- ---- back to base F ----------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'block 4 end: base F loaded, pulled and mapped again') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.lfails(null) || E'\n' || pg_temp.vouchers() || E'\n' || pg_temp.vlines(),
          'none' || E'\n' || pg_temp.base_vouchers() || E'\n' || pg_temp.base_vlines(),
          'block 4 end: no fail issue; vouchers and lines as in the oracle') end;

-- ============================================================================================================
-- Block 5 (plan step 9): bills, bill allocations, B1-B6 and the real area answers. Starts from block 4's end
-- state: base F mapped. Stock and today_checks are keyed on app.cdm_mapping_version() (P4): '03a.*' → stock
-- not_built, today_checks partial [stock]; '03b.*' → the 03b answers (stock usable unless the variant breaks it).
-- ============================================================================================================
create function pg_temp.v03() returns text language sql stable as $$
  select case when app.cdm_mapping_version() like '03a.%' then '03a' when app.cdm_mapping_version() ~ '^03[bc]\.' then '03b'
              else 'unknown version ' || app.cdm_mapping_version() end $$;

-- Expected stock answer in app.area_result (P4): 03a not_built; 03b passes unless the variant fails stock there.
create function pg_temp.stock_ar(p_fails_in_03b boolean) returns text language sql stable as $$
  select case pg_temp.v03() when '03a' then 'stock=f/not_built' when '03b' then case when p_fails_in_03b then 'stock=f' else 'stock=t' end
              else 'stock=? (' || pg_temp.v03() || ')' end $$;

-- F's 7 area_result rows: '<count> area=t|f[/reason] …'.
create function pg_temp.ar() returns text language sql as $$
  select pg_temp.q($q$select count(*) || ' ' || string_agg(area || '=' || case when passed then 't' else 'f' end || coalesce('/' || reason, ''), ' '
                                                            order by area collate "C")
                       from app.area_result where link_id = 'd6000000-0000-4000-8000-000000000006'$q$) $$;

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

-- F's cdm.bill rows: id | party ledger guid (via party_ledger_id) | name | origin | bill date | credit days | due date |
-- due origin | original | open.
create function pg_temp.bills() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', b.source_record_id,
      coalesce((select l.source_record_id from cdm.ledger l where l.id = b.party_ledger_id), 'unknown id'), b.bill_name, b.origin,
      coalesce(b.bill_date::text, 'NULL'), coalesce(b.credit_days::text, 'NULL'), coalesce(b.due_date::text, 'NULL'), b.due_date_origin,
      b.original_amount::text, b.open_amount::text), E'\n' order by b.source_record_id collate "C"), '')
    from cdm.bill b where b.link_id = 'd6000000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.base_bills() returns text language sql immutable as $$
  select concat_ws(E'\n', '6',
    'f-led-07:B:F-101 | f-led-07 | F-101 | new_ref | 2026-12-01 | 15 | 2026-12-16 | bill | -10000.0000 | 0.0000',
    'f-led-07:B:F-102 | f-led-07 | F-102 | new_ref | 2026-12-03 | 30 | 2027-01-02 | party_default | -10000.0000 | -3000.0000',
    'f-led-07:B:F-103 | f-led-07 | F-103 | new_ref | 2026-12-11 | NULL | NULL | none | -1500.0000 | -1500.0000',
    'f-led-08:B:ADV-1 | f-led-08 | ADV-1 | advance | 2026-12-09 | NULL | NULL | none | 2000.0000 | 2000.0000',
    'f-led-08:B:F-101 | f-led-08 | F-101 | new_ref | 2026-12-08 | NULL | NULL | none | -5000.0000 | -2000.0000',
    'f-led-09:B:P-501 | f-led-09 | P-501 | new_ref | 2026-12-02 | 45 | 2027-01-16 | party_default | 20000.0000 | 13000.0000') $$;

-- Open amount of each bill at a past date D = Σ its allocations dated ≤ D (read from cdm.bill_allocation).
create function pg_temp.open_at(p_date date) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(b.source_record_id || '=' || coalesce((select sum(a.amount) from cdm.bill_allocation a
                                                                                       where a.bill_id = b.id and a.date <= %L::date), 0)::numeric(20,4)::text,
                                              ' ' order by b.source_record_id collate "C")
                             from cdm.bill b where b.link_id = 'd6000000-0000-4000-8000-000000000006'$q$, p_date)) $$;

-- F's cdm.bill_allocation rows: id | voucher guid | line id | party guid | bill id (NULL = on account) | kind | name |
-- date | amount | alloc_no.
create function pg_temp.allocs() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', a.source_record_id,
      coalesce((select v.source_record_id from cdm.voucher v where v.id = a.voucher_id), 'unknown id'),
      coalesce((select x.source_record_id from cdm.voucher_line x where x.id = a.voucher_line_id), 'unknown id'),
      coalesce((select l.source_record_id from cdm.ledger l where l.id = a.party_ledger_id), 'unknown id'),
      coalesce((select b.source_record_id from cdm.bill b where b.id = a.bill_id), case when a.bill_id is null then 'NULL' else 'unknown id' end),
      a.kind, coalesce(a.bill_name, 'NULL'), coalesce(a.date::text, 'NULL'), a.amount::text, a.alloc_no::text), E'\n' order by a.source_record_id collate "C"), '')
    from cdm.bill_allocation a where a.link_id = 'd6000000-0000-4000-8000-000000000006'$q$) $$;

-- warn and info issues of the latest test run outside area stock: area check severity issue kind id [name] [actual: info only].
create function pg_temp.nonfails() returns text language sql as $$
  select pg_temp.q($q$select coalesce(string_agg(concat_ws(' ', i.area, i.check_code, i.severity, i.issue_code, i.subject_kind, coalesce(i.subject_record_id, 'NULL'),
      case when i.subject_kind in ('ledger', 'party') then coalesce(i.subject_name, 'NULL') end,
      case when i.severity = 'info' then coalesce(i.actual::text, 'NULL') end),
      E'\n' order by i.area collate "C", i.check_code collate "C", i.subject_record_id collate "C", i.issue_code collate "C"), 'none')
    from cdm.check_issue i where i.run_id = pg_temp.last_map_run() and i.link_id = 'd6000000-0000-4000-8000-000000000006'
     and i.severity <> 'fail' and i.area <> 'stock'$q$) $$;

-- id:xmin of F's rows in the 5 record tables and area_result; the transaction's write counters on them.
create function pg_temp.allx() returns text language sql as $$
  select pg_temp.q($q$select concat_ws(';',
      (select string_agg(id || ':' || xmin::text, ',' order by id) from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select string_agg(id || ':' || xmin::text, ',' order by id) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select string_agg(id || ':' || xmin::text, ',' order by id) from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select string_agg(id || ':' || xmin::text, ',' order by id) from cdm.bill where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select string_agg(id || ':' || xmin::text, ',' order by id) from cdm.bill_allocation where link_id = 'd6000000-0000-4000-8000-000000000006'),
      (select string_agg(area || ':' || xmin::text, ',' order by area) from app.area_result where link_id = 'd6000000-0000-4000-8000-000000000006'))$q$) $$;
create function pg_temp.wstats() returns text language sql as $$
  select pg_temp.q($q$select string_agg(schemaname || '.' || relname || '=' || n_tup_ins || '/' || n_tup_upd || '/' || n_tup_del, ' ' order by schemaname, relname)
                       from pg_stat_xact_user_tables
                      where (schemaname = 'cdm' and relname in ('ledger', 'voucher', 'voucher_line', 'bill', 'bill_allocation'))
                         or (schemaname = 'app' and relname = 'area_result')$q$) $$;

create temp table f_b5 (k text primary key, v text) on commit drop;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$insert into app.membership (business_id, user_id, role)
                      values ('b6000000-0000-4000-8000-000000000006', 'a0000000-0000-4000-8000-000000000001', 'owner')$$), 'ok',
          'block 5 setup: Nexa owner a…01 (seeded, .test) is made a member of b6…06, so today_checks answers for it') end;

-- ---- base F: bills, allocations, B-checks ------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.bills(), pg_temp.base_bills(),
          'AC-15 base F: the 6 bills with party, origin, bill date (P-501 = voucher date), credit_days (A1-2), due date and its origin, original and open amounts (F-103 duplicate New Ref: no due date)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.open_at('2026-12-07') || E'\n' || pg_temp.open_at('2026-12-14'),
          'f-led-07:B:F-101=0.0000 f-led-07:B:F-102=-8000.0000 f-led-07:B:F-103=0.0000 f-led-08:B:ADV-1=0.0000 f-led-08:B:F-101=3000.0000 f-led-09:B:P-501=20000.0000' || E'\n'
          'f-led-07:B:F-101=0.0000 f-led-07:B:F-102=-3000.0000 f-led-07:B:F-103=-1500.0000 f-led-08:B:ADV-1=2000.0000 f-led-08:B:F-101=-2000.0000 f-led-09:B:P-501=20000.0000',
          'AC-15: open amount at 7 Dec and at 14 Dec (Σ dated allocations); Bharat F-101 is +3,000 before its bill date (settled first)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.allocs(), concat_ws(E'\n', '15',
       'f-vch-001:L1:A1 | f-vch-001 | f-vch-001:L1 | f-led-07 | f-led-07:B:F-101 | new_ref | F-101 | 2026-12-01 | -10000.0000 | 1',
       'f-vch-002:L1:A1 | f-vch-002 | f-vch-002:L1 | f-led-07 | f-led-07:B:F-102 | new_ref | F-102 | 2026-12-03 | -10000.0000 | 1',
       'f-vch-003:L2:A1 | f-vch-003 | f-vch-003:L2 | f-led-07 | f-led-07:B:F-101 | agst_ref | F-101 | 2026-12-05 | 10000.0000 | 1',
       'f-vch-003:L2:A2 | f-vch-003 | f-vch-003:L2 | f-led-07 | f-led-07:B:F-102 | agst_ref | F-102 | 2026-12-05 | 2000.0000 | 2',
       'f-vch-004:L2:A1 | f-vch-004 | f-vch-004:L2 | f-led-08 | f-led-08:B:F-101 | agst_ref | F-101 | 2026-12-06 | 3000.0000 | 1',
       'f-vch-005:L1:A1 | f-vch-005 | f-vch-005:L1 | f-led-08 | f-led-08:B:F-101 | new_ref | F-101 | 2026-12-08 | -5000.0000 | 1',
       'f-vch-006:L2:A1 | f-vch-006 | f-vch-006:L2 | f-led-08 | f-led-08:B:ADV-1 | advance | ADV-1 | 2026-12-09 | 2000.0000 | 1',
       'f-vch-007:L2:A1 | f-vch-007 | f-vch-007:L2 | f-led-07 | NULL | on_account | NULL | 2026-12-10 | 1000.0000 | 1',
       'f-vch-007:L2:A2 | f-vch-007 | f-vch-007:L2 | f-led-07 | NULL | on_account | OA-1 | 2026-12-10 | 500.0000 | 2',
       'f-vch-008:L1:A1 | f-vch-008 | f-vch-008:L1 | f-led-07 | f-led-07:B:F-103 | new_ref | F-103 | 2026-12-11 | -1000.0000 | 1',
       'f-vch-009:L1:A1 | f-vch-009 | f-vch-009:L1 | f-led-07 | f-led-07:B:F-103 | new_ref | F-103 | 2026-12-12 | -500.0000 | 1',
       'f-vch-010:L2:A1 | f-vch-010 | f-vch-010:L2 | f-led-07 | f-led-07:B:F-102 | agst_ref | F-102 | 2026-12-14 | 5000.0000 | 1',
       'f-vch-011:L1:A1 | f-vch-011 | f-vch-011:L1 | f-led-09 | f-led-09:B:P-501 | agst_ref | P-501 | 2026-12-15 | -2000.0000 | 1',
       'f-vch-012:L2:A1 | f-vch-012 | f-vch-012:L2 | f-led-09 | f-led-09:B:P-501 | new_ref | P-501 | 2026-12-02 | 20000.0000 | 1',
       'f-vch-013:L1:A1 | f-vch-013 | f-vch-013:L1 | f-led-09 | f-led-09:B:P-501 | agst_ref | P-501 | 2026-12-20 | -5000.0000 | 1'),
     'base F: 15 bill_allocation rows from posting lines of bill-wise parties (V17/V18 New Refs and Dev excluded); Asha''s 2 On Account rows (unnamed and OA-1) have bill_id null') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(l.source_record_id || '=' || ((select coalesce(sum(b.open_amount), 0) from cdm.bill b where b.party_ledger_id = l.id)
                                                                 + (select coalesce(sum(a.amount), 0) from cdm.bill_allocation a
                                                                     where a.party_ledger_id = l.id and a.kind = 'on_account'))::numeric(20,4)::text,
                                          ' ' order by l.source_record_id collate "C")
                       from cdm.ledger l where l.link_id = 'd6000000-0000-4000-8000-000000000006' and l.is_bill_wise$q$),
          'f-led-07=-3000.0000 f-led-08=0.0000 f-led-09=13000.0000',
          'B1 by hand: Σ open bills + Σ on account per bill-wise party: Asha −4,500 + 1,500 = −3,000; Bharat −2,000 + 2,000 = 0; Chand 13,000 (each = its filed closing)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.nonfails(), concat_ws(E'\n',
            'bills B5 warn duplicate_new_ref bill f-led-07:B:F-103',
            'bills B6 info no_bill_detail party f-led-10 Dev Kirana (F) -7500.0000'),
          'base F: warn duplicate_new_ref on Asha F-103 (B5) and info no_bill_detail on Dev Kirana (F) with actual = its closing −7,500 (B6); nothing else') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(area || '/' || check_code || ':' || checked_count || '/' || failed_count || '/' || passed::text || '/'
                                         || coalesce(abs_difference::text, 'NULL'), ' ' order by check_code collate "C", area collate "C")
                       from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006' and check_code like 'B%'$q$),
          'bills/B1:3/0/true/NULL bills/B2:3/0/true/NULL bills/B3:15/0/true/NULL bills/B4:13/0/true/NULL bills/B5:6/0/true/NULL bills/B6:1/0/true/NULL',
          'base F B1-B6 (A1-3): bills only; checked 3 bill-wise parties, 3, 15 allocations, 13 party lines, 6 bills, 1 non-bill-wise party; warn and info never fail') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select count(*) || ' ' || count(*) filter (where not passed) from cdm.area_check
                       where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
          case pg_temp.v03() when '03a' then '61 0' when '03b' then '70 0' else pg_temp.v03() end,
          'A1-3: a mapped link writes 61 area_check rows in 03a (70 in 03b), all passing on base F') end;

-- AC-5 / AC-13 for bill and bill_allocation
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', b.source_record_id, b.source_system,
            (b.business_id = 'b6000000-0000-4000-8000-000000000006')::text, (b.link_id = 'd6000000-0000-4000-8000-000000000006')::text,
            to_char(b.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (b.ingested_at = (select max(s.ingested_at) from src_tally.voucher s where s.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and s.guid = any (w.guids)))::text), E'\n' order by b.source_record_id collate "C")
          from cdm.bill b join (values ('f-led-07:B:F-101', array['f-vch-001', 'f-vch-003']), ('f-led-07:B:F-102', array['f-vch-002', 'f-vch-003', 'f-vch-010']),
                                       ('f-led-07:B:F-103', array['f-vch-008', 'f-vch-009']), ('f-led-08:B:ADV-1', array['f-vch-006']),
                                       ('f-led-08:B:F-101', array['f-vch-004', 'f-vch-005']), ('f-led-09:B:P-501', array['f-vch-011', 'f-vch-012', 'f-vch-013'])) w(k, guids)
            on w.k = b.source_record_id
         where b.link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'f-led-07:B:F-101 tally true true 2026-12-23 12:33:00 true', 'f-led-07:B:F-102 tally true true 2026-12-23 12:40:00 true',
       'f-led-07:B:F-103 tally true true 2026-12-23 12:39:00 true', 'f-led-08:B:ADV-1 tally true true 2026-12-23 12:36:00 true',
       'f-led-08:B:F-101 tally true true 2026-12-23 12:35:00 true', 'f-led-09:B:P-501 tally true true 2026-12-23 12:43:00 true'),
     'AC-5 bill: source_record_id = <party guid>:B:<name>; source_updated_at = the newest synced_at among its allocations'' vouchers, ingested_at = the newest of theirs') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', a.source_record_id, a.source_system,
            (a.business_id = 'b6000000-0000-4000-8000-000000000006')::text, (a.link_id = 'd6000000-0000-4000-8000-000000000006')::text,
            to_char(a.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (a.ingested_at = (select s.ingested_at from src_tally.voucher s where s.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and s.guid = split_part(a.source_record_id, ':', 1)))::text), E'\n' order by a.source_record_id collate "C")
          from cdm.bill_allocation a where a.link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'f-vch-001:L1:A1 tally true true 2026-12-23 12:31:00 true',
       'f-vch-002:L1:A1 tally true true 2026-12-23 12:32:00 true',
       'f-vch-003:L2:A1 tally true true 2026-12-23 12:33:00 true',
       'f-vch-003:L2:A2 tally true true 2026-12-23 12:33:00 true',
       'f-vch-004:L2:A1 tally true true 2026-12-23 12:34:00 true',
       'f-vch-005:L1:A1 tally true true 2026-12-23 12:35:00 true',
       'f-vch-006:L2:A1 tally true true 2026-12-23 12:36:00 true',
       'f-vch-007:L2:A1 tally true true 2026-12-23 12:37:00 true',
       'f-vch-007:L2:A2 tally true true 2026-12-23 12:37:00 true',
       'f-vch-008:L1:A1 tally true true 2026-12-23 12:38:00 true',
       'f-vch-009:L1:A1 tally true true 2026-12-23 12:39:00 true',
       'f-vch-010:L2:A1 tally true true 2026-12-23 12:40:00 true',
       'f-vch-011:L1:A1 tally true true 2026-12-23 12:41:00 true',
       'f-vch-012:L2:A1 tally true true 2026-12-23 12:42:00 true',
       'f-vch-013:L1:A1 tally true true 2026-12-23 12:43:00 true'),
     'AC-5 bill_allocation: source_record_id = <voucher guid>:L<line>:A<ordinal>; source_updated_at and ingested_at = its voucher''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select (select count(*) filter (where id = md5('d6000000-0000-4000-8000-000000000006' || '|' || 'bill' || '|' || source_record_id)::uuid)
                                 || '/' || count(*) from cdm.bill where link_id = 'd6000000-0000-4000-8000-000000000006') || ' '
                         || (select count(*) filter (where id = md5('d6000000-0000-4000-8000-000000000006' || '|' || 'bill_allocation' || '|' || source_record_id)::uuid)
                                 || '/' || count(*) from cdm.bill_allocation where link_id = 'd6000000-0000-4000-8000-000000000006')$q$),
          '6/6 15/15', 'AC-13 bill and bill_allocation: id = md5(link_id || ''|bill|'' or ''|bill_allocation|'' || source_record_id)::uuid') end;

-- AC-7 base F: the real area answers (keyed on the mapping version, P4)
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ar() || ' | ' || pg_temp.q($q$select areas_passed::text from cdm.mapping_link_run where run_id = pg_temp.last_map_run()
                                                and link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
          '7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false) || ' | '
          || case pg_temp.v03() when '03a' then '6' when '03b' then '7' else pg_temp.v03() end,
          'AC-7 base F: area_result passes the 6 ledger areas (no P2 placeholder left); stock not_built in 03a; areas_passed 6 (03a) / 7 (03b)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(area || '=' || status || '/' || reason, ' ' order by area collate "C")
                       from app.area_status('b6000000-0000-4000-8000-000000000006')$q$),
          'bills=usable/ok cash_bank=usable/ok other=usable/ok party_balances=usable/ok purchases=usable/ok sales=usable/ok '
          || case pg_temp.v03() when '03a' then 'stock=being_checked/not_built' when '03b' then 'stock=usable/ok' else pg_temp.v03() end,
          'AC-7 base F: area_status gives the 6 ledger areas usable; stock being_checked / not_built (03a) or usable (03b)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $q$select string_agg(checks_status || '|' || coalesce(reason, 'NULL') || '|'
                                                                     || coalesce(areas_checking::text, 'NULL'), ';')
                                                                   from metrics.today_checks('b6000000-0000-4000-8000-000000000006')$q$),
          case pg_temp.v03() when '03a' then 'partial|not_built|{stock}' when '03b' then 'passed|NULL|{}' else pg_temp.v03() end,
          'AC-7 base F: today_checks for the member = partial, not_built, [stock] (03a) / passed (03b)') end;

-- AC-3: a forced re-run on the unchanged copy writes no record row and no area_result row
do $$ begin
  if not pg_temp.hosted() then insert into f_b5 values ('x', pg_temp.allx()), ('w', pg_temp.wstats()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map_f(true), 'ok|ok|mapped:forced', 'AC-3: a forced re-run on the unchanged base F copy') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(concat_ws(' ', (pg_temp.allx() = (select v from f_b5 where k = 'x'))::text, (pg_temp.wstats() = (select v from f_b5 where k = 'w'))::text,
                    pg_temp.q($q$select concat_ws(',', rows_inserted, rows_updated, rows_deleted) from cdm.mapping_link_run
                                 where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
                    pg_temp.q($q$select concat_ws('/', (select count(*) from cdm.ledger where link_id = 'd6000000-0000-4000-8000-000000000006'),
                                   (select count(*) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006'),
                                   (select count(*) from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006'),
                                   (select count(*) from cdm.bill where link_id = 'd6000000-0000-4000-8000-000000000006'),
                                   (select count(*) from cdm.bill_allocation where link_id = 'd6000000-0000-4000-8000-000000000006'),
                                   (select count(*) from app.area_result where link_id = 'd6000000-0000-4000-8000-000000000006'))$q$)),
          'true true 0,0,0 10/24/32/6/15/7',
          'AC-3: ledger, voucher, voucher_line, bill, bill_allocation and area_result (10/24/32/6/15/7 rows) keep every xmin; 0 inserts, updates, deletes (pg_stat_xact_user_tables); link run counters 0') end;

-- AC-12(a) allocation part: a hard-deleted V3 leaves no bill_allocation row
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(' ', pg_temp.edit($q$delete from public.tally_vouchers where id = '5e000006-0000-4000-8000-000000000003'$q$), pg_temp.pull(), pg_temp.map_f(false)),
          '1 ok|trusted ok|ok|mapped:changed', 'AC-12(a): V3 hard-deleted at the source; pulled and mapped, cause changed') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select concat_ws(' ', count(*), count(*) filter (where source_record_id like 'f-vch-003:%'),
                         (select count(*) from cdm.voucher where link_id = 'd6000000-0000-4000-8000-000000000006'),
                         (select count(*) from cdm.voucher_line where link_id = 'd6000000-0000-4000-8000-000000000006'))
                       from cdm.bill_allocation where link_id = 'd6000000-0000-4000-8000-000000000006'$q$),
          '13 0 23 30', 'AC-12(a): V3''s 2 allocations are gone with it (13 left; 23 vouchers, 30 lines)') end;

-- ---- AC-6: every 03a variant from a clean base: the exact failing set, every other area usable -------------
do $$
declare v text;
begin
  if pg_temp.hosted() then return; end if;
  foreach v in array array['a1', 'a2', 'a3', 'a4', 'a5', 'a3′', 'b', 'c', 'd1', 'd2', 'd3', 'e1', 'e2', 'e3', 'h', 'h′', 'v1', 'v2', 'v9', 'v5'] loop
    insert into f_b5 values ('map:' || v, pg_temp.load_f(v) || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false));
    insert into f_b5 values ('ar:' || v, pg_temp.ar());
    insert into f_b5 values ('fails:' || v, pg_temp.lfails(null));
    if v = 'b' then
      insert into f_b5 values ('bill:b', pg_temp.q($q$select concat_ws(' | ', origin, original_amount, open_amount) from cdm.bill
                                                     where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-led-07:B:F-101'$q$));
    elsif v = 'v2' then
      insert into f_b5 values ('bill:v2', pg_temp.q($q$select count(*) || ' | ' || (select concat_ws(' | ', origin, original_amount, open_amount, due_date_origin)
                                                       from cdm.bill where link_id = 'd6000000-0000-4000-8000-000000000006' and source_record_id = 'f-led-08:B:F-999')
                                                     from cdm.bill where link_id = 'd6000000-0000-4000-8000-000000000006'$q$));
    elsif v = 'h′' then
      insert into f_b5 values ('b2:h′', pg_temp.q($q$select coalesce(string_agg(concat_ws(' ', area, check_code, subject_kind, subject_record_id, subject_name,
                                                       coalesce(expected::text, 'NULL'), coalesce(actual::text, 'NULL'), coalesce(difference::text, 'NULL')), E'\n'), 'none')
                                                     from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'
                                                      and severity = 'fail' and check_code = 'B2'$q$));
      insert into f_b5 values ('c1:h′', pg_temp.lfails(array['C1']));
      insert into f_b5 values ('codes:h′', pg_temp.q($q$select coalesce(string_agg(distinct area || ':' || check_code, ',' order by area || ':' || check_code), 'none') from cdm.check_issue
                                                        where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'
                                                         and severity = 'fail' and area <> 'stock'$q$));
    elsif v = 'v9' then
      insert into f_b5 values ('b34:v9', pg_temp.q($q$select concat_ws(' | ',
            (select count(*) from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006'
                and severity = 'fail' and area not in ('bills', 'stock')),
            (select coalesce(string_agg(distinct concat_ws(' ', check_code, subject_kind, subject_record_id), ',' order by concat_ws(' ', check_code, subject_kind, subject_record_id)), 'none') from cdm.check_issue
              where run_id = pg_temp.last_map_run() and link_id = 'd6000000-0000-4000-8000-000000000006' and severity = 'fail' and check_code in ('B3', 'B4')))$q$));
    end if;
  end loop;
end $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:a1') || ' ' || (select v from f_b5 where k = 'ar:a1'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=f ' || pg_temp.stock_ar(false),
          'AC-6 a1 (Sales closing +0.01): only sales fails') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:a2') || ' ' || (select v from f_b5 where k = 'ar:a2'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=t other=t party_balances=t purchases=f sales=t ' || pg_temp.stock_ar(false),
          'AC-6 a2 (Purchase closing +0.01): only purchases fails') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:a3') || ' ' || (select v from f_b5 where k = 'ar:a3') || E'\n' || (select v from f_b5 where k = 'fails:a3'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=t other=t party_balances=f purchases=t sales=t ' || pg_temp.stock_ar(false) || E'\n'
          'party_balances C1 ledger_closing ledger f-led-10 Dev Kirana (F) -7499.9900 -7500.0000 0.0100',
          'AC-6 a3 (Dev, not bill-wise, closing +0.01): only party_balances fails, C1 on Dev Kirana (F) difference 0.01; bills stays usable') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:a4') || ' ' || (select v from f_b5 where k = 'ar:a4'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=f other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false),
          'AC-6 a4 (Bank closing +0.01): only cash_bank fails') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:a5') || ' ' || (select v from f_b5 where k = 'ar:a5'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=t other=f party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false),
          'AC-6 a5 (Rent closing +0.01): only other fails') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:a3′') || ' ' || (select v from f_b5 where k = 'ar:a3′') || E'\n' || (select v from f_b5 where k = 'fails:a3′'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=f purchases=t sales=t ' || pg_temp.stock_ar(false) || E'\n'
          'bills B1 bills_vs_balance party f-led-07 Asha Traders (F) -2999.9900 -3000.0000 0.0100' || E'\n'
          'party_balances C1 ledger_closing ledger f-led-07 Asha Traders (F) -2999.9900 -3000.0000 0.0100',
          'AC-6 a3′ (Asha, bill-wise, closing +0.01): party_balances (C1) and bills (B1 uses the same balance) fail, each difference 0.01') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:b') || ' ' || (select v from f_b5 where k = 'ar:b') || E'\n' || (select v from f_b5 where k = 'fails:b')
          || E'\n' || (select v from f_b5 where k = 'bill:b'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false) || E'\n'
          'bills B1 bills_vs_balance party f-led-07 Asha Traders (F) -3000.0000 -2000.0000 -1000.0000' || E'\n'
          'bills B4 allocation_sum voucher_line f-vch-001:L1 -9000.0000 -10000.0000 1000.0000' || E'\n'
          'new_ref | -9000.0000 | 1000.0000',
          'AC-6 b (V1 New Ref −9,000, line −10,000): only bills fails: B4 on V1 line 1 (Σ allocations −9,000 vs line −10,000) and B1 on Asha (−3,000 vs −2,000); F-101 original −9,000, open +1,000') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:c') || ' ' || (select v from f_b5 where k = 'ar:c'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=f other=f party_balances=f purchases=f sales=f ' || pg_temp.stock_ar(false),
          'AC-6 c (orphan line): all 6 ledger areas fail, stock not affected') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:d1') || ' ' || (select v from f_b5 where k = 'ar:d1'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=f other=f party_balances=f purchases=f sales=f ' || pg_temp.stock_ar(false),
          'AC-6 d1 (group cycle): all 6 ledger areas fail, stock not affected') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:d2') || ' ' || (select v from f_b5 where k = 'ar:d2'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=f other=f party_balances=f purchases=f sales=f ' || pg_temp.stock_ar(false),
          'AC-6 d2 (missing parent): all 6 ledger areas fail, stock not affected') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:d3') || ' ' || (select v from f_b5 where k = 'ar:d3'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=f other=f party_balances=f purchases=f sales=f ' || pg_temp.stock_ar(false),
          'AC-6 d3 (unknown reserved name): all 6 ledger areas fail, stock not affected') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:e1') || ' ' || (select v from f_b5 where k = 'ar:e1'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=f other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false),
          'AC-6 e1 (unknown type on the Contra): only cash_bank fails') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:e2') || ' ' || (select v from f_b5 where k = 'ar:e2') || E'\n' || (select v from f_b5 where k = 'fails:e2'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=f purchases=t sales=f ' || pg_temp.stock_ar(true) || E'\n'
          || concat_ws(E'\n',
            'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) 0.0000 5000.0000 -5000.0000',
            'bills B5 agst_ref_matched bill f-led-08:B:F-101 3000.0000 0.0000 3000.0000',
            'bills C4 type_missing voucher f-vch-005 NULL NULL NULL',
            'party_balances C1 ledger_closing ledger f-led-08 Bharat Stores (F) 0.0000 5000.0000 -5000.0000',
            'party_balances C4 type_missing voucher f-vch-005 NULL NULL NULL',
            'sales C1 ledger_closing ledger f-led-01 Sales (F) 24000.0000 19000.0000 5000.0000',
            'sales C4 type_missing voucher f-vch-005 NULL NULL NULL'),
          'AC-6 e2 (unknown type on V5, bill-wise party line): sales, party_balances and bills fail (C4; C1 Sales and Bharat; Bharat F-101 left Agst-only → B5; B1 Bharat); stock fails in 03b') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:e3') || ' ' || (select v from f_b5 where k = 'ar:e3') || E'\n' || (select v from f_b5 where k = 'fails:e3'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=f purchases=t sales=f ' || pg_temp.stock_ar(true) || E'\n'
          || concat_ws(E'\n',
            'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) 0.0000 5000.0000 -5000.0000',
            'bills B5 agst_ref_matched bill f-led-08:B:F-101 3000.0000 0.0000 3000.0000',
            'bills C4 base_conflict voucher f-vch-005 NULL NULL NULL',
            'party_balances C1 ledger_closing ledger f-led-08 Bharat Stores (F) 0.0000 5000.0000 -5000.0000',
            'party_balances C4 base_conflict voucher f-vch-005 NULL NULL NULL',
            'sales C1 ledger_closing ledger f-led-01 Sales (F) 24000.0000 19000.0000 5000.0000',
            'sales C4 base_conflict voucher f-vch-005 NULL NULL NULL'),
          'AC-6 e3 (V5 BASEVOUCHERTYPE Purchase vs walked Sales → base_conflict): as e2 with issue base_conflict') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:h') || ' ' || (select v from f_b5 where k = 'ar:h'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=t other=f party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false),
          'AC-6 h (Rent opening unreadable): only other fails') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', (select v from f_b5 where k = 'map:h′') || ' ' || (select v from f_b5 where k = 'ar:h′'),
                    (select v from f_b5 where k = 'codes:h′'), (select v from f_b5 where k = 'b2:h′')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=f purchases=t sales=t ' || pg_temp.stock_ar(false),
            'bills:B2,party_balances:C1',
            'bills B2 party f-led-07 Asha Traders (F) 0.0000 NULL NULL'),
          'AC-6 h′ (Asha opening unreadable): party_balances (C1) and bills (B2: expected 0, unreadable actual and difference null) fail; nothing else') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is((select v from f_b5 where k = 'c1:h′'),
          'party_balances C1 unreadable_balance ledger f-led-07 Asha Traders (F) -3000.0000 NULL NULL',
          'AC-6 h′: C1 unreadable_balance on Asha (expected = filed −3,000; actual and difference null), one C1 issue only (A1-9); B2''s issue code is not pinned (two readings)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:v1') || ' ' || (select v from f_b5 where k = 'ar:v1') || E'\n' || (select v from f_b5 where k = 'fails:v1'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false) || E'\n'
          'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) -1000.0000 0.0000 -1000.0000' || E'\n'
          'bills B2 opening_bills_missing party f-led-08 Bharat Stores (F) 0.0000 -1000.0000 1000.0000',
          'AC-15/AC-6 v1 (bill-wise Bharat, opening = closing = −1,000): only bills fails: B2 (opening −1,000 ≠ 0) and B1 (−1,000 vs bills 0); C1 passes') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:v2') || ' ' || (select v from f_b5 where k = 'ar:v2') || E'\n' || (select v from f_b5 where k = 'fails:v2')
          || E'\n' || (select v from f_b5 where k = 'bill:v2'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false) || E'\n'
          'bills B5 agst_ref_matched bill f-led-08:B:F-999 3000.0000 0.0000 3000.0000' || E'\n'
          '7 | none | 0.0000 | 3000.0000 | none',
          'AC-6 v2 (V4 Agst Ref F-999): only bills fails: B5 on the Agst-only bill Bharat F-999 (difference = open 3,000); 7 bills') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:v9') || ' ' || (select v from f_b5 where k = 'ar:v9') || E'\n' || (select v from f_b5 where k = 'b34:v9'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=f cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false) || E'\n'
          '0 | B3 bill_allocation f-vch-007:L2:A1,B4 voucher_line f-vch-007:L2',
          'AC-6 v9 (V7 On Account AMOUNT "1,000.00"): only bills fails, with B3 on that allocation and B4 on its line (codes and figures not pinned)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is((select v from f_b5 where k = 'map:v5') || ' ' || (select v from f_b5 where k = 'ar:v5') || E'\n' || (select v from f_b5 where k = 'fails:v5'),
          'loaded|ok|trusted ok|ok|mapped:changed 7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(true) || E'\n' || 'none',
          'AC-6 v5 (Physical Stock voucher): fails nothing in 03a (all 6 ledger areas usable); stock fails in 03b (S5)') end;

-- ---- back to base F ----------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:changed',
          'block 5 end: base F loaded, pulled and mapped again') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(concat_ws(E'\n', pg_temp.ar(), pg_temp.lfails(null), pg_temp.bills()),
          concat_ws(E'\n', '7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t ' || pg_temp.stock_ar(false), 'none', pg_temp.base_bills()),
          'block 5 end: back on base F every ledger area passes, no fail issue, the 6 bills as in the oracle') end;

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
