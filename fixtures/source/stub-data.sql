-- Source stub data (02, spec §Test strategy "Source stub"). Tester-owned fixture; synthetic only.
-- Loaded after `fixtures/source/tally-sync-schema.sql` into `tally_source_stub` (local cluster only), by the
-- stub admin role. Ends with `select stub_admin.reset();`, so loading the file also loads the rows.
--
-- What `scripts/db/source-stub.mjs` (builder) relies on:
--   * `stub_admin.stub_company`: the 6 companies and their fixed ids. The reader allow-list = the ids with
--     `allow_listed` (A, C, F, X, Y; B is left out), comma separated, in place of `__COMPANY_IDS__`:
--       select string_agg(id::text, ',' order by code) from stub_admin.stub_company where allow_listed;
--   * `stub_admin.reader_script`: after loading, the stub script stores the UNMODIFIED text of
--     `scripts/source/tally-reader.sql` and `scripts/source/tally-reader.down.sql` here (names = file names,
--     placeholder intact). pgTAP cannot read repo files, so 05_replica_isolation_test reads the real scripts
--     from here for AC-16 (re-run replaces the list; down restores policies and grants). reset() keeps it.
--   * `stub_admin.reset()`: truncate + reload the 6 source tables; idempotent. Every 05 pgTAP file calls it
--     through `tally_source_admin_dsn_ci` first and last (remote writes commit outside the test transaction).
--     reset() loads A, B, C, X, Y only: F's rows are truncated with the rest and never reloaded.
--
-- Companies (ids `5c000000-0000-4000-8000-00000000000N`; voucher ids start `5e00000N`):
--   A (1) "Nexa Sample Computers (stub)": Nexa-shaped computer/IT retail. Groups, ledgers, stock groups,
--         stock items, units, godowns, voucher types; 16 vouchers (Sales, Purchase, Receipt, Payment, Journal)
--         with CGST/SGST/IGST lines, inventory lines and bill allocations (one non-array object, one key outside
--         the allow-list). Exactly one cancelled (S-004), one optional (S-005), one soft-deleted (S-006) voucher.
--         Known orphan ledger lines (AC-8) = 3: P-003's party line (its ledger master is soft-deleted),
--         J-001 "Electricity Payable (stub)" and J-002 "Round Off" (no master). The soft-deleted S-006's
--         "Ghost Ledger (stub)" line is NOT counted (deleted voucher). R-001's lines have `company_id` null.
--         sync_runs: success 40 d ago (outside 30 d), failed 2 d ago, success 1 d ago, success ending now()-2 h.
--         AC-1 case 1: T = latest successful sync_runs.finished_at.
--   B (2) "Other Stub Traders": NOT allow-listed; rows in all 6 tables (AC-4: invisible to the reader).
--   C (3) "Consentless Stub Co": allow-listed; tests give it a link but no consent (AC-4 `no_consent`).
--   X (4) "Stub Partial X": allow-listed, clean (AC-11 adds a duplicate line_no by mutation); no sync_runs,
--         last_synced_at = now()-3 h. AC-1 case 2: T = tally_companies.last_synced_at.
--   Y (5) "Stub Partial Y": allow-listed, clean; no sync_runs, last_synced_at null.
--         AC-1 case 3: T = newest synced_at over masters and vouchers (= now()-4 h, voucher Y-S-2).
--   F (6) "Fixture F Traders (stub)": allow-listed; 03's hand-computed Fixture F (fixtures/source/fixture-f.sql,
--         `\ir` below). Loaded only on demand by `stub_admin.load_f(variant)`, so the reader normally sees no F
--         row (05_replica_isolation_test's reader list A, C, X, Y stays true).
-- Leak markers (must never reach the replica, AC-15): narration, user_id, connection_id, last_error,
-- cost_allocations, batch_allocations, sync_runs.counts/error, and data keys outside `data_keys`
-- (EMAIL, LEDGERCONTACT, LEDGERMOBILE, ADDRESS.LIST, INCOMETAXNUMBER, DESCRIPTION, SORTPOSITION, PREFIXLIST,
-- BASICBUYERNAME, …). PARTYGSTIN values are format-invalid placeholders ("29-STUB-GSTIN-A1"): only the first
-- 2 characters may land (PARTYGSTIN_STATE). Contacts use `.test` domains. Every id and timestamp is
-- deterministic per reset (timestamps relative to the reset transaction's now()).

create schema if not exists stub_admin;
revoke all on schema stub_admin from public;

create table if not exists stub_admin.stub_company (
  code text primary key check (code in ('A', 'B', 'C', 'F', 'X', 'Y')),
  id uuid not null unique,
  name text not null,
  allow_listed boolean not null
);
insert into stub_admin.stub_company (code, id, name, allow_listed) values
  ('A', '5c000000-0000-4000-8000-000000000001', 'Nexa Sample Computers (stub)', true),
  ('B', '5c000000-0000-4000-8000-000000000002', 'Other Stub Traders', false),
  ('C', '5c000000-0000-4000-8000-000000000003', 'Consentless Stub Co', true),
  ('X', '5c000000-0000-4000-8000-000000000004', 'Stub Partial X', true),
  ('Y', '5c000000-0000-4000-8000-000000000005', 'Stub Partial Y', true),
  ('F', '5c000000-0000-4000-8000-000000000006', 'Fixture F Traders (stub)', true)
on conflict (code) do nothing;

-- Portal members (spec A4): one active member of B, user 5d000002-0000-4000-8000-000000000001 (B's owner is
-- user 5b000002-0000-4000-8000-000000000000). Static: reset() does not touch company_members.
insert into public.company_members (id, company_id, email, role, status, member_user_id, invited_by) values
  ('5f000002-0000-4000-8000-000000000001', '5c000000-0000-4000-8000-000000000002', 'member-b@stub-traders.test',
   'viewer', 'active', '5d000002-0000-4000-8000-000000000001', '5b000002-0000-4000-8000-000000000000')
on conflict (id) do nothing;

create table if not exists stub_admin.reader_script (
  -- 01c: also the production reader scripts and the release admin scripts (08_release_scripts_test)
  name text primary key check (name in ('tally-reader.sql', 'tally-reader.down.sql', 'tally-reader-prod.sql',
                                        'tally-reader-prod.down.sql', 'link-business.sql', 'mark-staging.sql', 'project-kind.sql',
                                        'setup-production-sample.sql',
                                        'company-access.sql', 'company-access.down.sql')),  -- 09 (13_company_access_test)
  body text not null
);

create or replace function stub_admin.reset() returns void
language plpgsql set search_path = '' as $fn$
declare
  t0 constant timestamptz := date_trunc('second', now());
  c record;
  v_up text;
  v_stmt text;
begin
  truncate public.tally_voucher_ledger_entries, public.tally_voucher_inventory_entries, public.sync_runs,
           public.tally_vouchers, public.tally_masters, public.tally_companies restart identity cascade;

  -- companies --------------------------------------------------------------------------------------------
  insert into public.tally_companies (id, connection_id, user_id, name, tally_guid, books_from,
      last_master_alter_id, last_voucher_alter_id, last_synced_at, last_status, last_error,
      created_at, updated_at, needs_full_resync)
  select s.id,
         ('5a00000' || i || '-0000-4000-8000-000000000000')::uuid,
         ('5b00000' || i || '-0000-4000-8000-000000000000')::uuid,
         s.name, 'stub-guid-' || lower(s.code), date '2026-04-01',
         case s.code when 'A' then 1100 else 20 end,
         case s.code when 'A' then 2100 else 40 end,
         case s.code when 'A' then t0 - interval '2 hours' when 'Y' then null else t0 - interval '3 hours' end,
         case s.code when 'Y' then null else 'success' end,
         case s.code when 'A' then 'connector note: write to support@tally-connector-stub.test' end,
         t0 - interval '60 days', t0 - interval '1 day', false
  from stub_admin.stub_company s
  join (values ('A', 1), ('B', 2), ('C', 3), ('X', 4), ('Y', 5)) k(code, i) on k.code = s.code;

  -- A: masters -------------------------------------------------------------------------------------------
  insert into public.tally_masters (id, company_id, user_id, master_type, guid, name, parent, alter_id,
      is_deleted, data, synced_at)
  select md5('A:m:' || m.guid)::uuid, '5c000000-0000-4000-8000-000000000001',
         '5b000001-0000-4000-8000-000000000000', m.mt, m.guid, m.name, m.parent, 1000 + m.ord,
         m.del, m.data::jsonb, t0 - interval '1 day' + m.ord * interval '1 second'
  from (values
    -- groups
    (1, 'group', 'a-grp-001', 'Current Assets', 'Primary', false,
       '{"PARENT": "Primary", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Current Assets", "SORTPOSITION": "100"}'),
    (2, 'group', 'a-grp-002', 'Current Liabilities', 'Primary', false,
       '{"PARENT": "Primary", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Current Liabilities", "SORTPOSITION": "200"}'),
    (3, 'group', 'a-grp-003', 'Sundry Debtors', 'Current Assets', false,
       '{"PARENT": "Current Assets", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Sundry Debtors", "SORTPOSITION": "110"}'),
    (4, 'group', 'a-grp-004', 'Sundry Creditors', 'Current Liabilities', false,
       '{"PARENT": "Current Liabilities", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Sundry Creditors", "SORTPOSITION": "210"}'),
    (5, 'group', 'a-grp-005', 'Sales Accounts', 'Primary', false,
       '{"PARENT": "Primary", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "Yes", "@RESERVEDNAME": "Sales Accounts", "SORTPOSITION": "300"}'),
    (6, 'group', 'a-grp-006', 'Purchase Accounts', 'Primary', false,
       '{"PARENT": "Primary", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "Yes", "@RESERVEDNAME": "Purchase Accounts", "SORTPOSITION": "310"}'),
    (7, 'group', 'a-grp-007', 'Duties & Taxes', 'Current Liabilities', false,
       '{"PARENT": "Current Liabilities", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Duties & Taxes", "SORTPOSITION": "220"}'),
    (8, 'group', 'a-grp-008', 'Bank Accounts', 'Current Assets', false,
       '{"PARENT": "Current Assets", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Bank Accounts", "SORTPOSITION": "120"}'),
    (9, 'group', 'a-grp-009', 'Cash-in-Hand', 'Current Assets', false,
       '{"PARENT": "Current Assets", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Cash-in-Hand", "SORTPOSITION": "130"}'),
    (10, 'group', 'a-grp-010', 'Indirect Expenses', 'Primary', false,
       '{"PARENT": "Primary", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Indirect Expenses", "SORTPOSITION": "400"}'),
    -- ledgers: parties (excluded keys carry .test contacts and placeholders)
    (11, 'ledger', 'a-led-001', 'Sharma Computer World (stub)', 'Sundry Debtors', false,
       '{"PARENT": "Sundry Debtors", "OPENINGBALANCE": {"#text": "-25000.00"}, "CLOSINGBALANCE": {"#text": "-25000.00"}, "ISBILLWISEON": "Yes", "BILLCREDITPERIOD": "30 Days", "PARTYGSTIN": "29-STUB-GSTIN-A1", "EMAIL": "accounts@sharma-computers-stub.test", "LEDGERCONTACT": "Stub Contact A", "LEDGERMOBILE": "stub-mobile-001", "INCOMETAXNUMBER": "STUB-NOT-A-PAN", "ADDRESS.LIST": {"ADDRESS": ["12 Stub Road", "Bengaluru"]}}'),
    (12, 'ledger', 'a-led-002', 'Gupta Infotech (stub)', 'Sundry Debtors', false,
       '{"PARENT": "Sundry Debtors", "OPENINGBALANCE": "0", "ISBILLWISEON": "Yes", "BILLCREDITPERIOD": "15 Days", "PARTYGSTIN": "29-STUB-GSTIN-B2", "EMAIL": "billing@gupta-infotech-stub.test", "LEDGERMOBILE": "stub-mobile-002"}'),
    (13, 'ledger', 'a-led-003', 'Patel Systems (stub)', 'Sundry Debtors', false,
       '{"PARENT": "Sundry Debtors", "OPENINGBALANCE": "0", "CLOSINGBALANCE": "-15339.60", "ISBILLWISEON": "Yes", "PARTYGSTIN": "27-STUB-GSTIN-C3", "EMAIL": "ap@patel-systems-stub.test"}'),
    (14, 'ledger', 'a-led-004', 'Metro IT Distributors (stub)', 'Sundry Creditors', false,
       '{"PARENT": "Sundry Creditors", "OPENINGBALANCE": {"#text": "80000.00"}, "ISBILLWISEON": "Yes", "BILLCREDITPERIOD": "45 Days", "PARTYGSTIN": "29-STUB-GSTIN-D4", "EMAIL": "sales@metro-it-stub.test", "LEDGERCONTACT": "Stub Contact D"}'),
    (15, 'ledger', 'a-led-005', 'Sunrise Peripherals (stub)', 'Sundry Creditors', false,
       '{"PARENT": "Sundry Creditors", "OPENINGBALANCE": "0", "ISBILLWISEON": "Yes", "PARTYGSTIN": "33-STUB-GSTIN-E5", "EMAIL": "orders@sunrise-peripherals-stub.test"}'),
    (16, 'ledger', 'a-led-006', 'Old Supplier (stub)', 'Sundry Creditors', true,
       '{"PARENT": "Sundry Creditors", "OPENINGBALANCE": "0", "ISBILLWISEON": "Yes", "PARTYGSTIN": "29-STUB-GSTIN-F6"}'),
    -- ledgers: accounts
    (17, 'ledger', 'a-led-007', 'Sales GST 18%', 'Sales Accounts', false,
       '{"PARENT": "Sales Accounts", "OPENINGBALANCE": "0", "ISBILLWISEON": "No", "GSTAPPLICABLE": "Applicable"}'),
    (18, 'ledger', 'a-led-008', 'Purchase GST 18%', 'Purchase Accounts', false,
       '{"PARENT": "Purchase Accounts", "OPENINGBALANCE": "0", "ISBILLWISEON": "No", "GSTAPPLICABLE": "Applicable"}'),
    (19, 'ledger', 'a-led-009', 'CGST', 'Duties & Taxes', false,
       '{"PARENT": "Duties & Taxes", "OPENINGBALANCE": "0", "TAXTYPE": "GST", "GSTDUTYHEAD": "Central Tax"}'),
    (20, 'ledger', 'a-led-010', 'SGST', 'Duties & Taxes', false,
       '{"PARENT": "Duties & Taxes", "OPENINGBALANCE": "0", "TAXTYPE": "GST", "GSTDUTYHEAD": "State Tax"}'),
    (21, 'ledger', 'a-led-011', 'IGST', 'Duties & Taxes', false,
       '{"PARENT": "Duties & Taxes", "OPENINGBALANCE": "0", "TAXTYPE": "GST", "GSTDUTYHEAD": "Integrated Tax"}'),
    (22, 'ledger', 'a-led-012', 'Stub Bank Current A/c', 'Bank Accounts', false,
       '{"PARENT": "Bank Accounts", "OPENINGBALANCE": {"#text": "-500000.00"}, "BANKACCHOLDERNAME": "Nexa Sample Computers (stub)", "ACCOUNTNUMBER": "STUB-ACCOUNT-0001"}'),
    (23, 'ledger', 'a-led-013', 'Cash', 'Cash-in-Hand', false,
       '{"PARENT": "Cash-in-Hand", "OPENINGBALANCE": "-40000.00"}'),
    (24, 'ledger', 'a-led-014', 'Shop Rent', 'Indirect Expenses', false,
       '{"PARENT": "Indirect Expenses", "OPENINGBALANCE": "0"}'),
    (25, 'ledger', 'a-led-015', 'Electricity Charges', 'Indirect Expenses', false,
       '{"PARENT": "Indirect Expenses", "OPENINGBALANCE": "0"}'),
    -- stock groups
    (26, 'stock_group', 'a-sgr-001', 'Laptops', 'Primary', false, '{"PARENT": "Primary", "ISADDABLE": "Yes"}'),
    (27, 'stock_group', 'a-sgr-002', 'Monitors', 'Primary', false, '{"PARENT": "Primary", "ISADDABLE": "Yes"}'),
    (28, 'stock_group', 'a-sgr-003', 'Accessories', 'Primary', false, '{"PARENT": "Primary", "ISADDABLE": "Yes"}'),
    (29, 'stock_group', 'a-sgr-004', 'Networking', 'Primary', false, '{"PARENT": "Primary", "ISADDABLE": "Yes"}'),
    (30, 'stock_group', 'a-sgr-005', 'Storage', 'Primary', false, '{"PARENT": "Primary", "ISADDABLE": "Yes"}'),
    -- stock items
    (31, 'stock_item', 'a-itm-001', 'Laptop 14in i5 8GB (stub)', 'Laptops', false,
       '{"PARENT": "Laptops", "BASEUNITS": "Nos", "OPENINGBALANCE": "4 Nos", "OPENINGRATE": "45000.00/Nos", "OPENINGVALUE": "-180000.00", "CLOSINGBALANCE": "12 Nos", "CLOSINGVALUE": "-540000.00", "HSNDETAILS.LIST": [{"HSNCODE": "8471", "APPLICABLEFROM": "20260401"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price", "DESCRIPTION": "Ask sales@metro-it-stub.test for stock", "MAILINGNAME.LIST": {"MAILINGNAME": "Laptop 14"}}'),
    (32, 'stock_item', 'a-itm-002', 'Laptop 15in i7 16GB (stub)', 'Laptops', false,
       '{"PARENT": "Laptops", "BASEUNITS": "Nos", "OPENINGBALANCE": "2 Nos", "OPENINGRATE": "70000.00/Nos", "OPENINGVALUE": "-140000.00", "HSNDETAILS.LIST": [{"HSNCODE": "8471"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price"}'),
    (33, 'stock_item', 'a-itm-003', 'Monitor 24in IPS (stub)', 'Monitors', false,
       '{"PARENT": "Monitors", "BASEUNITS": "Nos", "OPENINGBALANCE": "6 Nos", "OPENINGRATE": "9800.00/Nos", "OPENINGVALUE": "-58800.00", "HSNDETAILS.LIST": [{"HSNCODE": "8528"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price"}'),
    (34, 'stock_item', 'a-itm-004', 'Keyboard USB (stub)', 'Accessories', false,
       '{"PARENT": "Accessories", "BASEUNITS": "Nos", "OPENINGBALANCE": "10 Nos", "HSNDETAILS.LIST": [{"HSNCODE": "8471"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "FIFO", "VALUATIONMETHOD": "Avg. Price"}'),
    (35, 'stock_item', 'a-itm-005', 'Mouse Wireless (stub)', 'Accessories', false,
       '{"PARENT": "Accessories", "BASEUNITS": "Nos", "OPENINGBALANCE": "0 Nos", "HSNDETAILS.LIST": [{"HSNCODE": "8471"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "FIFO", "VALUATIONMETHOD": "Avg. Price"}'),
    (36, 'stock_item', 'a-itm-006', 'Router Dual Band (stub)', 'Networking', false,
       '{"PARENT": "Networking", "BASEUNITS": "Nos", "OPENINGBALANCE": "8 Nos", "HSNDETAILS.LIST": [{"HSNCODE": "8517"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price"}'),
    (37, 'stock_item', 'a-itm-007', 'SSD 512GB NVMe (stub)', 'Storage', false,
       '{"PARENT": "Storage", "BASEUNITS": "Nos", "OPENINGBALANCE": "3 Nos", "HSNDETAILS.LIST": [{"HSNCODE": "8523"}], "GSTDETAILS.LIST": [{"TAXABILITY": "Taxable", "RATE": "18"}], "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price"}'),
    -- units, godowns, voucher types
    (38, 'unit', 'a-unt-001', 'Nos', null, false, '{"PARENT": "", "DECIMALPLACES": "0", "ORIGINALNAME": "Numbers"}'),
    (39, 'godown', 'a-gdn-001', 'Main Location', null, false, '{"PARENT": "", "ADDRESS.LIST": {"ADDRESS": ["12 Stub Road"]}}'),
    (40, 'godown', 'a-gdn-002', 'Back Store', 'Main Location', false, '{"PARENT": "Main Location"}'),
    (41, 'voucher_type', 'a-vty-001', 'Sales', 'Sales', false, '{"PARENT": "Sales", "NUMBERINGSTYLE": "Manual", "PREFIXLIST": [{"PREFIX": "S-"}]}'),
    (42, 'voucher_type', 'a-vty-002', 'Purchase', 'Purchase', false, '{"PARENT": "Purchase", "NUMBERINGSTYLE": "Manual"}'),
    (43, 'voucher_type', 'a-vty-003', 'Receipt', 'Receipt', false, '{"PARENT": "Receipt", "NUMBERINGSTYLE": "Automatic"}'),
    (44, 'voucher_type', 'a-vty-004', 'Payment', 'Payment', false, '{"PARENT": "Payment", "NUMBERINGSTYLE": "Automatic"}'),
    (45, 'voucher_type', 'a-vty-005', 'Journal', 'Journal', false, '{"PARENT": "Journal", "NUMBERINGSTYLE": "Automatic"}')
  ) m(ord, mt, guid, name, parent, del, data);

  -- A: vouchers (k = sequence in the id; amounts in rupees; Tally sign: debit lines negative) ---------------
  insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date,
      party_ledger, amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
  select ('5e000001-0000-4000-8000-' || lpad(v.k::text, 12, '0'))::uuid, '5c000000-0000-4000-8000-000000000001',
         '5b000001-0000-4000-8000-000000000000', 'a-vch-' || lpad(v.k::text, 3, '0'), v.vt, v.num,
         date '2026-12-01' + v.k, v.party, v.amount, v.narration, 2000 + v.k, v.cancelled, v.optional, v.deleted,
         jsonb_build_object('BASEVOUCHERTYPE', v.vt, 'BASICBUYERNAME', v.party, 'VOUCHERKEY', 'stub-key-' || v.k)
           || case when v.vt = 'Sales' then '{"PARTYGSTIN": "29-STUB-GSTIN-A1", "BUYEREMAIL": "buyer@sharma-computers-stub.test"}'::jsonb
                   else '{}'::jsonb end,
         t0 - interval '2 hours' - (20 - v.k) * interval '1 minute'
  from (values
    (1, 'Sales', 'S-001', 'Sharma Computer World (stub)', 122720.00, 'Delivered; call stub-buyer@sharma-computers-stub.test', false, false, false),
    (2, 'Sales', 'S-002', 'Gupta Infotech (stub)', 43542.00, 'Monitors + keyboards', false, false, false),
    (3, 'Sales', 'S-003', 'Patel Systems (stub)', 15340.00, 'Inter-state, routers', false, false, false),
    (4, 'Sales', 'S-004', 'Sharma Computer World (stub)', 826.00, 'Cancelled by customer', true, false, false),
    (5, 'Sales', 'S-005', 'Gupta Infotech (stub)', 4956.00, 'Quotation (optional)', false, true, false),
    (6, 'Sales', 'S-006', 'Patel Systems (stub)', 1180.00, 'Entered twice, deleted', false, false, true),
    (7, 'Purchase', 'MIT/7781', 'Metro IT Distributors (stub)', 551650.00, 'Laptops and SSDs', false, false, false),
    (8, 'Purchase', 'SP/0412', 'Sunrise Peripherals (stub)', 16756.00, null, false, false, false),
    (9, 'Purchase', 'OS/0099', 'Old Supplier (stub)', 23128.00, 'Last order from a closed supplier', false, false, false),
    (10, 'Receipt', 'R-001', 'Sharma Computer World (stub)', 122720.00, 'NEFT received', false, false, false),
    (11, 'Receipt', 'R-002', 'Gupta Infotech (stub)', 20000.00, 'Part payment in cash', false, false, false),
    (12, 'Payment', 'PY-001', 'Metro IT Distributors (stub)', 300000.00, 'RTGS part payment', false, false, false),
    (13, 'Payment', 'PY-002', null, 35000.00, 'December rent', false, false, false),
    (14, 'Journal', 'J-001', null, 6400.00, 'Electricity provision', false, false, false),
    (15, 'Journal', 'J-002', null, 0.40, 'Round off on S-003', false, false, false),
    (16, 'Sales', 'S-007', 'Gupta Infotech (stub)', 92040.00, null, false, false, false)
  ) v(k, vt, num, party, amount, narration, cancelled, optional, deleted);

  insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
      bill_allocations, cost_allocations, company_id)
  select ('5e000001-0000-4000-8000-' || lpad(l.k::text, 12, '0'))::uuid, '5b000001-0000-4000-8000-000000000000',
         l.line_no, l.ledger, l.amount, l.amount < 0, l.bills::jsonb, l.costs::jsonb,
         case when l.k = 10 then null else '5c000000-0000-4000-8000-000000000001'::uuid end
  from (values
    (1, 1, 'Sharma Computer World (stub)', -122720.00,
       '[{"NAME": "S-001", "AMOUNT": "-122720.00", "BILLDATE": "20261202", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "30 Days", "INTERESTCOLLECTION.LIST": ""}]', null),
    (1, 2, 'Sales GST 18%', 104000.00, null, '[{"CATEGORY": "Primary Cost Category", "NAME": "Counter sales"}]'),
    (1, 3, 'CGST', 9360.00, null, null),
    (1, 4, 'SGST', 9360.00, null, null),
    (2, 1, 'Gupta Infotech (stub)', -43542.00,
       '[{"NAME": "S-002", "AMOUNT": "-43542.00", "BILLDATE": "20261203", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "15 Days"}]', null),
    (2, 2, 'Sales GST 18%', 36900.00, null, null),
    (2, 3, 'CGST', 3321.00, null, null),
    (2, 4, 'SGST', 3321.00, null, null),
    (3, 1, 'Patel Systems (stub)', -15340.00,
       '[{"NAME": "S-003", "AMOUNT": "-15340.00", "BILLDATE": "20261204", "BILLTYPE": "New Ref"}]', null),
    (3, 2, 'Sales GST 18%', 13000.00, null, null),
    (3, 3, 'IGST', 2340.00, null, null),
    (4, 1, 'Sharma Computer World (stub)', -826.00, null, null),
    (4, 2, 'Sales GST 18%', 700.00, null, null),
    (4, 3, 'CGST', 63.00, null, null),
    (4, 4, 'SGST', 63.00, null, null),
    (5, 1, 'Gupta Infotech (stub)', -4956.00, null, null),
    (5, 2, 'Sales GST 18%', 4200.00, null, null),
    (5, 3, 'CGST', 378.00, null, null),
    (5, 4, 'SGST', 378.00, null, null),
    (6, 1, 'Patel Systems (stub)', -1180.00, null, null),
    (6, 2, 'Ghost Ledger (stub)', 1000.00, null, null),
    (6, 3, 'IGST', 180.00, null, null),
    (7, 1, 'Purchase GST 18%', -467500.00, null, '[{"CATEGORY": "Primary Cost Category", "NAME": "Stock"}]'),
    (7, 2, 'CGST', -42075.00, null, null),
    (7, 3, 'SGST', -42075.00, null, null),
    (7, 4, 'Metro IT Distributors (stub)', 551650.00,
       '[{"NAME": "MIT/7781", "AMOUNT": "551650.00", "BILLDATE": "20261208", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "45 Days"}]', null),
    (8, 1, 'Purchase GST 18%', -14200.00, null, null),
    (8, 2, 'CGST', -1278.00, null, null),
    (8, 3, 'SGST', -1278.00, null, null),
    (8, 4, 'Sunrise Peripherals (stub)', 16756.00,
       '[{"NAME": "SP/0412", "AMOUNT": "16756.00", "BILLDATE": "20261209", "BILLTYPE": "New Ref"}]', null),
    (9, 1, 'Purchase GST 18%', -19600.00, null, null),
    (9, 2, 'IGST', -3528.00, null, null),
    (9, 3, 'Old Supplier (stub)', 23128.00,
       '[{"NAME": "OS/0099", "AMOUNT": "23128.00", "BILLTYPE": "New Ref"}]', null),
    (10, 1, 'Stub Bank Current A/c', -122720.00, null, null),
    (10, 2, 'Sharma Computer World (stub)', 122720.00,
       '{"NAME": "S-001", "AMOUNT": "122720.00", "BILLDATE": "20261202", "BILLTYPE": "Agst Ref"}', null),
    (11, 1, 'Cash', -20000.00, null, null),
    (11, 2, 'Gupta Infotech (stub)', 20000.00,
       '[{"NAME": "S-002", "AMOUNT": "20000.00", "BILLTYPE": "Agst Ref"}]', null),
    (12, 1, 'Metro IT Distributors (stub)', -300000.00,
       '[{"NAME": "MIT/7781", "AMOUNT": "-300000.00", "BILLTYPE": "Agst Ref"}]', null),
    (12, 2, 'Stub Bank Current A/c', 300000.00, null, null),
    (13, 1, 'Shop Rent', -35000.00, null, '[{"CATEGORY": "Primary Cost Category", "NAME": "Shop"}]'),
    (13, 2, 'Cash', 35000.00, null, null),
    (14, 1, 'Electricity Charges', -6400.00, null, null),
    (14, 2, 'Electricity Payable (stub)', 6400.00, null, null),
    (15, 1, 'Patel Systems (stub)', -0.40, null, null),
    (15, 2, 'Round Off', 0.40, null, null),
    (16, 1, 'Gupta Infotech (stub)', -92040.00,
       '[{"NAME": "S-007", "AMOUNT": "-92040.00", "BILLDATE": "20261217", "BILLTYPE": "New Ref", "BILLCREDITPERIOD": "15 Days"}]', null),
    (16, 2, 'Sales GST 18%', 78000.00, null, null),
    (16, 3, 'CGST', 7020.00, null, null),
    (16, 4, 'SGST', 7020.00, null, null)
  ) l(k, line_no, ledger, amount, bills, costs)
  order by l.k, l.line_no;

  insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit,
      rate, amount, godown, batch_allocations, company_id)
  select ('5e000001-0000-4000-8000-' || lpad(i.k::text, 12, '0'))::uuid, '5b000001-0000-4000-8000-000000000000',
         i.line_no, i.item, i.qty, 'Nos', i.rate, i.amount, i.godown, i.batches::jsonb,
         '5c000000-0000-4000-8000-000000000001'
  from (values
    (1, 1, 'Laptop 14in i5 8GB (stub)', 2, 52000, 104000, 'Main Location',
       '[{"BATCHNAME": "Primary Batch", "GODOWNNAME": "Main Location", "TRACKINGNUMBER": "STUB-TRK-1"}]'),
    (2, 1, 'Monitor 24in IPS (stub)', 3, 11500, 34500, 'Main Location', null),
    (2, 2, 'Keyboard USB (stub)', 3, 800, 2400, 'Back Store', null),
    (3, 1, 'Router Dual Band (stub)', 5, 2600, 13000, 'Main Location', null),
    (4, 1, 'Mouse Wireless (stub)', 1, 700, 700, 'Back Store', null),
    (5, 1, 'SSD 512GB NVMe (stub)', 1, 4200, 4200, 'Main Location', null),
    (6, 1, 'Router Dual Band (stub)', 1, 1000, 1000, 'Main Location', null),
    (7, 1, 'Laptop 14in i5 8GB (stub)', 10, 45000, 450000, 'Main Location',
       '[{"BATCHNAME": "Primary Batch", "GODOWNNAME": "Main Location", "ORDERNO": "STUB-PO-7781"}]'),
    (7, 2, 'SSD 512GB NVMe (stub)', 5, 3500, 17500, 'Main Location', null),
    (8, 1, 'Mouse Wireless (stub)', 20, 450, 9000, 'Back Store', null),
    (8, 2, 'Keyboard USB (stub)', 10, 520, 5200, 'Back Store', null),
    (9, 1, 'Monitor 24in IPS (stub)', 2, 9800, 19600, 'Main Location', null),
    (16, 1, 'Laptop 15in i7 16GB (stub)', 1, 78000, 78000, 'Main Location', null)
  ) i(k, line_no, item, qty, rate, amount, godown, batches)
  order by i.k, i.line_no;

  insert into public.sync_runs (id, company_id, connection_id, user_id, trigger, status, started_at, finished_at, counts, error)
  select md5('A:run:' || r.n)::uuid, '5c000000-0000-4000-8000-000000000001', '5a000001-0000-4000-8000-000000000000',
         '5b000001-0000-4000-8000-000000000000', r.trig, r.status, t0 - r.started, t0 - r.finished, r.counts::jsonb, r.error
  from (values
    (1, 'auto', 'success', interval '40 days 5 minutes', interval '40 days', '{"masters": 45, "vouchers": 10}', null),
    (2, 'auto', 'failed', interval '2 days 5 minutes', interval '2 days 4 minutes', null,
       'stub timeout; contact help@tally-connector-stub.test'),
    (3, 'manual', 'success', interval '1 day 5 minutes', interval '1 day', '{"masters": 45, "vouchers": 15}', null),
    (4, 'auto', 'success', interval '2 hours 5 minutes', interval '2 hours', '{"masters": 45, "vouchers": 16}', null)
  ) r(n, trig, status, started, finished, counts, error);

  -- B, C, X, Y: small companies with rows in all tables they need ----------------------------------------
  for c in select s.code, s.id, k.i from stub_admin.stub_company s
           join (values ('B', 2), ('C', 3), ('X', 4), ('Y', 5)) k(code, i) on k.code = s.code order by k.i loop
    insert into public.tally_masters (id, company_id, user_id, master_type, guid, name, parent, alter_id,
        is_deleted, data, synced_at)
    select md5(c.code || ':m:' || m.guid)::uuid, c.id, ('5b00000' || c.i || '-0000-4000-8000-000000000000')::uuid,
           m.mt, lower(c.code) || m.guid, c.code || ' ' || m.name, m.parent, 10 + m.ord, false,
           m.data::jsonb || case when m.mt = 'ledger' and m.parent = 'Sundry Debtors'
             then jsonb_build_object('PARTYGSTIN', '2' || c.i || '-STUB-GSTIN-' || c.code || '9',
                                     'EMAIL', 'party-' || lower(c.code) || '@stub-traders.test') else '{}'::jsonb end,
           t0 - interval '5 hours' + m.ord * interval '1 second'
    from (values
      (1, 'group', '-grp-001', 'Sundry Debtors', 'Current Assets', '{"PARENT": "Current Assets", "ISDEEMEDPOSITIVE": "Yes"}'),
      (2, 'ledger', '-led-001', 'Stub Customer', 'Sundry Debtors', '{"PARENT": "Sundry Debtors", "OPENINGBALANCE": "0"}'),
      (3, 'ledger', '-led-002', 'Stub Sales', 'Sales Accounts', '{"PARENT": "Sales Accounts", "OPENINGBALANCE": "0"}'),
      (4, 'stock_item', '-itm-001', 'Stub Item', 'Primary', '{"PARENT": "Primary", "BASEUNITS": "Nos", "DESCRIPTION": "stub only"}')
    ) m(ord, mt, guid, name, parent, data);

    insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date,
        party_ledger, amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
    select ('5e00000' || c.i || '-0000-4000-8000-' || lpad(v.k::text, 12, '0'))::uuid, c.id,
           ('5b00000' || c.i || '-0000-4000-8000-000000000000')::uuid, lower(c.code) || '-vch-00' || v.k, v.vt,
           c.code || '-' || v.num, date '2026-12-10' + v.k, c.code || ' Stub Customer', v.amount,
           'private note ' || lower(c.code), 30 + v.k, false, false, false,
           jsonb_build_object('BASEVOUCHERTYPE', v.vt, 'BASICBUYERNAME', c.code || ' Stub Customer'),
           -- Y-S-2 (k = 2) is the newest synced_at of Y: now() - 4 h (AC-1 case 3)
           t0 - interval '6 hours' + v.k * interval '1 hour'
    from (values (1, 'Sales', 'S-1', 1180.00), (2, 'Receipt', 'R-1', 1180.00)) v(k, vt, num, amount);

    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
        bill_allocations, cost_allocations, company_id)
    select ('5e00000' || c.i || '-0000-4000-8000-' || lpad(l.k::text, 12, '0'))::uuid,
           ('5b00000' || c.i || '-0000-4000-8000-000000000000')::uuid, l.line_no, c.code || ' ' || l.ledger,
           l.amount, l.amount < 0, l.bills::jsonb, null, c.id
    from (values
      (1, 1, 'Stub Customer', -1180.00, '[{"NAME": "S-1", "AMOUNT": "-1180.00", "BILLTYPE": "New Ref"}]'),
      (1, 2, 'Stub Sales', 1180.00, null),
      (2, 1, 'Stub Sales', -1180.00, null),
      (2, 2, 'Stub Customer', 1180.00, '[{"NAME": "S-1", "AMOUNT": "1180.00", "BILLTYPE": "Agst Ref"}]')
    ) l(k, line_no, ledger, amount, bills)
    order by l.k, l.line_no;

    insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit,
        rate, amount, godown, batch_allocations, company_id)
    values (('5e00000' || c.i || '-0000-4000-8000-000000000001')::uuid,
            ('5b00000' || c.i || '-0000-4000-8000-000000000000')::uuid, 1, c.code || ' Stub Item', 1, 'Nos',
            1180, 1180, 'Main Location', null, c.id);

    if c.code in ('B', 'C') then
      insert into public.sync_runs (id, company_id, connection_id, user_id, trigger, status, started_at, finished_at, counts, error)
      values (md5(c.code || ':run:1')::uuid, c.id, ('5a00000' || c.i || '-0000-4000-8000-000000000000')::uuid,
              ('5b00000' || c.i || '-0000-4000-8000-000000000000')::uuid, 'auto', 'success',
              t0 - interval '3 hours 5 minutes', t0 - interval '3 hours', '{"vouchers": 2}', null);
    end if;
  end loop;

  -- reader role (review N-7): a test that changes the reader's role settings or column grants and then aborts
  -- must not poison later files, so reset() puts both back as the stored reader script sets them. Only the
  -- script's own `alter role aiba_tally_reader set …` and `grant usage|select …` statements are replayed
  -- (comments stripped); a table-level revoke first removes every column grant. Policies (the allow-list)
  -- are not touched. Skipped before the stub script has created the role or stored the script.
  select r.body into v_up from stub_admin.reader_script r where r.name = 'tally-reader.sql';
  if v_up is not null and exists (select from pg_catalog.pg_roles where rolname = 'aiba_tally_reader') then
    execute 'alter role aiba_tally_reader reset all';
    execute 'revoke all on public.tally_companies, public.tally_masters, public.tally_vouchers,
             public.tally_voucher_ledger_entries, public.tally_voucher_inventory_entries, public.sync_runs
             from aiba_tally_reader';
    for v_stmt in
      select m[1] from regexp_matches(regexp_replace(v_up, '--[^\n]*', '', 'g'),
                                      '((?:alter\s+role\s+aiba_tally_reader\s+set|grant\s+(?:usage|select))\M[^;]*);', 'gi') m
    loop
      execute v_stmt;
    end loop;
  end if;
end
$fn$;

revoke all on function stub_admin.reset() from public;

select stub_admin.reset();

-- 02 step 9 (AC-6, AC-17): the Nexa-size / ×20 scaler `stub_admin.scale(code, factor)` (defines a function only;
-- no rows until a perf test calls it; reset() undoes it). Loaded here so the stub script needs no change.
\ir ../perf/source-scale.sql

-- 03 step 1 (AC-7): Fixture F, `stub_admin.load_f(variant)` (defines a function only; no rows until a test calls it;
-- reset() removes F's rows and never reloads them).
\ir fixture-f.sql
