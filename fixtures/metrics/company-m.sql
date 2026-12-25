-- Company M (04a plan step 6, Decision 1): a small, made-up electronics trader written straight into app + cdm,
-- so 04a's metric and gate tests have hand-worked answers (fixtures/metrics/company-m.answers.sql).
-- Tester-owned (fixtures/**). Synthetic only: every name ends "(M)"; no GSTIN, PAN, phone, email or Tally data.
--
-- How to load: inside the test's own transaction (this file has no begin/commit), e.g. from a pgTAP file
--   \ir ../../fixtures/metrics/company-m.sql
-- It needs auth user a0000000-0000-4000-8000-000000000001 (fixtures/nexa/seed.sql, loaded by `supabase db reset`).
-- Idempotent: every insert is `on conflict do nothing` and every id is fixed, so loading it twice changes nothing.
--
-- Dates. Books start 2026-01-15 (earliest posting voucher). Main as-of date D1 = 2026-05-31.
--   mapping_state.mapped_as_of = 2026-05-31 18:30 IST (a fixed instant), so the as-of date is 2026-05-31.
--   app.area_status() judges the 48 h limit against p_at (default now()), so with the default every area reads
--   `too_old`. Tests must call it with the instant given:  app.area_status(<business>, '2026-05-31 19:00+05:30').
--   Calculations take the date as a parameter (metrics.calc_values(<link>, date '2026-05-31')), so they do not
--   depend on now(). A test that reads through a function which calls area_status() with its default now()
--   (metrics.metric_answer, and calc_gates if it asks area_status for usability) must first move the sync time
--   in its own transaction: update app.mapping_state set mapped_as_of = now() where link_id = <link>; and then
--   pass explicit dates to calc_*. mapped_as_of moves the IST as-of date, so values for the new date are not in
--   the answers file.
--
-- Fixed ids (hex only):
--   business      b4a00000-0000-4000-8000-00000000004d   "Company M Electronics (M)"
--   source_link   14a00000-0000-4000-8000-00000000004d   (source company c4a00000-0000-4000-8000-00000000004d)
--   consent       d4a00000-0000-4000-8000-00000000004d
--   ledger        4a100000-0000-4000-8000-0000000000NN   NN = 01 CAP .. 33 S3 (table below)
--   item          4a200000-0000-4000-8000-0000000000NN   NN = 01 I1 .. 04 I4 (variants: 05, 06)
--   voucher       4a300000-0000-4000-8000-0000000000VV   VV = voucher number 01..50 (variants: 51..)
--   voucher_line  4a400000-0000-4000-8000-000000000VVL   (VV*10 + line)
--   bill          4a500000-0000-4000-8000-0000000000NN
--   bill_alloc.   4a600000-0000-4000-8000-00000000VVLO   (VV*100 + line*10 + ordinal)
--   stock_mvmt    4a700000-0000-4000-8000-000000000VVL   (VV*10 + line)
-- Signs as in cdm: ledger amounts credit +, debit -; stock quantity and value + = into stock.
-- GST is 18% throughout, so a sale of 10,000 is a party debit of 11,800.

-- ---- Tenancy and step 3's published state ------------------------------------------------------------------------
insert into app.business (id, name, sector, business_type, state_code, created_at, updated_at) values
  ('b4a00000-0000-4000-8000-00000000004d', 'Company M Electronics (M)', 'electronics', 'distributor', 'KA',
   '2026-01-01 10:00:00+05:30', '2026-01-01 10:00:00+05:30')
on conflict do nothing;

insert into app.membership (business_id, user_id, role, created_at) values
  ('b4a00000-0000-4000-8000-00000000004d', 'a0000000-0000-4000-8000-000000000001', 'owner', '2026-01-01 10:00:00+05:30')
on conflict do nothing;

insert into app.source_link (id, business_id, source_system, source_company_id, sector, linked_at) values
  ('14a00000-0000-4000-8000-00000000004d', 'b4a00000-0000-4000-8000-00000000004d', 'tally',
   'c4a00000-0000-4000-8000-00000000004d', 'electronics', '2026-01-10 10:00:00+05:30')
on conflict do nothing;

insert into app.source_consent (id, business_id, source_system, consent_text_version, granted_at, granted_by) values
  ('d4a00000-0000-4000-8000-00000000004d', 'b4a00000-0000-4000-8000-00000000004d', 'tally', 'test-v1',
   '2026-01-10 10:00:00+05:30', 'a0000000-0000-4000-8000-000000000001')
on conflict do nothing;

insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
                               last_trusted_at, trusted_as_of) values
  ('14a00000-0000-4000-8000-00000000004d', 'b4a00000-0000-4000-8000-00000000004d', 3001,
   '2026-05-31 18:35:00+05:30', 'trusted', '2026-05-31 18:30:00+05:30', '2026-05-31 18:35:00+05:30',
   '2026-05-31 18:30:00+05:30')
on conflict do nothing;

insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status,
                               src_fingerprint, published_run_id, published_version, published_at,
                               mapped_replica_run_id, mapped_as_of) values
  ('14a00000-0000-4000-8000-00000000004d', 'b4a00000-0000-4000-8000-00000000004d', 3001, 4001,
   '2026-05-31 18:36:00+05:30', 'mapped', '{}'::jsonb, 4001, app.cdm_mapping_version(), '2026-05-31 18:36:00+05:30',
   3001, '2026-05-31 18:30:00+05:30')
on conflict do nothing;

insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
select '14a00000-0000-4000-8000-00000000004d', 'b4a00000-0000-4000-8000-00000000004d', a, true, null, 0, 4001,
       '2026-05-31 18:36:00+05:30'
  from unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) a
on conflict do nothing;

-- ---- Ledgers ------------------------------------------------------------------------------------------------------
-- opening = balance at the start of the books; closing = Tally's closing (opening + every line below).
--  NN code   name                       class             bill-wise credit days  opening    closing
insert into cdm.ledger (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                        name, group_name, reserved_group, account_class, class_issue, opening_balance,
                        tally_closing_balance, is_bill_wise, default_credit_days, gstin_state)
select ('4a100000-0000-4000-8000-' || lpad(x.nn::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-L-' || x.code,
       '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       x.name, x.grp, x.grp, x.cls, null, x.opening, x.closing, x.bw, x.days, null
  from (values
    ( 1, 'CAP',   'Capital (M)',                'Capital Account',      'capital',           250000.00,  251000.00, false, null),
    ( 2, 'CASH',  'Cash (M)',                   'Cash-in-Hand',         'cash',              -50000.00,  -40200.00, false, null),
    ( 3, 'BANK',  'City Bank Current (M)',      'Bank Accounts',        'bank',             -200000.00, -149910.00, false, null),
    ( 4, 'OD',    'City Bank Overdraft (M)',    'Bank OD A/c',          'bank_od',                0.00,   50000.00, false, null),
    ( 5, 'SALES', 'Sales 18% (M)',              'Sales Accounts',       'sales',                  0.00,  191000.00, false, null),
    ( 6, 'PURCH', 'Purchases 18% (M)',          'Purchase Accounts',    'purchase',               0.00, -266000.00, false, null),
    ( 7, 'OGST',  'Output GST (M)',             'Duties & Taxes',       'tax',                    0.00,   34380.00, false, null),
    ( 8, 'IGST',  'Input GST (M)',              'Duties & Taxes',       'tax',                    0.00,  -47880.00, false, null),
    ( 9, 'FRT',   'Freight Inward (M)',         'Direct Expenses',      'direct_expense',         0.00,   -5000.00, false, null),
    (10, 'SCRAP', 'Scrap Sales (M)',            'Direct Incomes',       'direct_income',          0.00,     500.00, false, null),
    (11, 'RENT',  'Shop Rent (M)',              'Indirect Expenses',    'indirect_expense',       0.00,  -60000.00, false, null),
    (12, 'ELEC',  'Electricity (M)',            'Indirect Expenses',    'indirect_expense',       0.00,   -3000.00, false, null),
    (13, 'DRAW',  'Drawings (M)',               'Capital Account',      'capital',                0.00,   -1000.00, false, null),
    (21, 'C1',    'Arun Stores (M)',            'Sundry Debtors',       'customer',               0.00,  -83500.00, true,  30),
    (22, 'C2',    'Bharat Retail (M)',          'Sundry Debtors',       'customer',               0.00,  -24780.00, true,  30),
    (23, 'C3',    'Chitra Mart (M)',            'Sundry Debtors',       'customer',               0.00,   10000.00, true,  30),
    (24, 'C4',    'Deepa Traders (M)',          'Sundry Debtors',       'customer',               0.00,   -5900.00, true,  null),
    (25, 'C5',    'Eshan Shop (M)',             'Sundry Debtors',       'customer',               0.00,   -2950.00, false, null),
    (31, 'S1',    'Sigma Distributors (M)',     'Sundry Creditors',     'supplier',               0.00,  145600.00, true,  30),
    (32, 'S2',    'Tara Imports (M)',           'Sundry Creditors',     'supplier',               0.00,   17640.00, true,  null),
    (33, 'S3',    'Uday Supplies (M)',          'Sundry Creditors',     'supplier',               0.00,  -10000.00, true,  15)
  ) x(nn, code, name, grp, cls, opening, closing, bw, days)
on conflict do nothing;

-- ---- Items (all average cost) -------------------------------------------------------------------------------------
insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name,
                      stock_group, base_unit, costing_method, costing_supported, opening_qty, opening_value,
                      tally_closing_qty, tally_closing_value)
select ('4a200000-0000-4000-8000-' || lpad(x.nn::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-I-' || x.nn,
       '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', x.name, 'Electronics (M)', 'Nos', 'Avg. Cost', true,
       x.oq, x.ov, x.cq, x.cv
  from (values
    -- NN  name                       opening qty, value   closing qty, value
    (1, 'LED TV 32 inch (M)',         10, 100000.00,        16, 172800.00),
    (2, 'Soundbar (M)',                0,      0.00,         4,  20000.00),
    (3, 'Bluetooth Speaker (M)',       0,      0.00,         4,   8000.00),
    (4, 'Mixer Grinder (M)',           0,      0.00,        20,  32000.00)
  ) x(nn, name, oq, ov, cq, cv)
on conflict do nothing;

-- ---- Vouchers -----------------------------------------------------------------------------------------------------
-- posts_ledgers / moves_stock follow step 3's base-type table (cdm.voucher_base_effect), off when cancelled.
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                         voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount,
                         is_cancelled, is_optional, posts_ledgers, moves_stock)
select ('4a300000-0000-4000-8000-' || lpad(x.vv::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally',
       'M-V' || lpad(x.vv::text, 2, '0'), '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       x.base, x.base, 'M-' || lpad(x.vv::text, 2, '0'), x.d, l.name, l.id, x.amount, x.cancelled, false,
       not x.cancelled and x.base not in ('Delivery Note','Receipt Note','Rejections In','Rejections Out','Stock Journal'),
       not x.cancelled and x.base not in ('Receipt','Payment','Contra')
  from (values
    -- VV date          base type        party    amount     cancelled   what it is
    ( 1, date '2026-01-15', 'Purchase',      'S2',    35400.00, false),  -- 6 Soundbars, bill T-101 with no due date
    ( 2, date '2026-01-25', 'Sales',         'C1',    18880.00, false),  -- 2 Soundbars, bill A-1 due 24 Feb
    ( 3, date '2026-02-01', 'Payment',       'RENT',  15000.00, false),  -- rent, bank
    ( 4, date '2026-02-05', 'Purchase',      'S2',    23600.00, false),  -- 10 speakers, bill T-102 due 22 Mar (45 days)
    ( 5, date '2026-02-10', 'Purchase',      'S3',    35400.00, false),  -- 20 mixers, bill U-201 due 25 Feb (15 days)
    ( 6, date '2026-02-15', 'Sales',         'C1',    11800.00, false),  -- 4 mixers, bill A-2 due 17 Mar
    ( 7, date '2026-02-20', 'Receipt',       'C1',    16880.00, false),  -- part of A-1 (2,000 stays open)
    ( 8, date '2026-02-24', 'Payment',       'S3',    35400.00, false),  -- U-201 in full
    ( 9, date '2026-03-01', 'Payment',       'RENT',  15000.00, false),
    (10, date '2026-03-02', 'Credit Note',   'C1',     2950.00, false),  -- customer return: 1 mixer, against A-2
    (11, date '2026-03-02', 'Sales',         'C2',    17700.00, false),  -- 1 TV, bill B-1 due 1 Apr (90 days old on D1)
    (12, date '2026-03-02', 'Debit Note',    'S2',     2360.00, false),  -- supplier return: 1 speaker, against T-101
    (13, date '2026-03-05', 'Sales',         'C2',    35400.00, false),  -- 2 TVs, bill B-2 due 4 Apr, paid in 30 days
    (14, date '2026-03-10', 'Purchase',      'S1',   129800.00, false),  -- 10 TVs, bill S-301 due 9 Apr
    (15, date '2026-03-10', 'Payment',       'FRT',    3000.00, false),  -- inward freight, cash
    (16, date '2026-03-15', 'Payment',       'S2',    15400.00, false),  -- part of T-101
    (17, date '2026-03-17', 'Receipt',       'C1',     5850.00, false),  -- part of A-2 (3,000 stays open)
    (18, date '2026-03-20', 'Delivery Note', 'C2',     9000.00, false),  -- 3 speakers out (no ledger entry)
    (19, date '2026-03-20', 'Payment',       'S2',    23600.00, false),  -- T-102 in full
    (20, date '2026-03-20', 'Receipt',       'C3',    10000.00, false),  -- advance from C3 (bill ADV-C3)
    (21, date '2026-03-22', 'Sales',         'C2',    10620.00, false),  -- invoice for the 20 Mar delivery note, B-3
    (22, date '2026-03-25', 'Sales',         'C3',    11800.00, false),  -- 4 mixers, bill C-1 due 24 Apr
    (23, date '2026-03-28', 'Sales',         'C4',     5900.00, false),  -- 2 mixers, bill D-1 with no due date
    (24, date '2026-04-01', 'Payment',       'RENT',  15000.00, false),  -- April: no sales at all
    (25, date '2026-04-04', 'Receipt',       'C2',    35400.00, false),  -- B-2 in full (30 days)
    (26, date '2026-04-05', 'Payment',       'S1',    50000.00, false),  -- part of S-301, from the overdraft
    (27, date '2026-04-20', 'Purchase',      'S3',    21240.00, false),  -- 10 mixers at 1,800, bill U-202 due 5 May
    (28, date '2026-04-21', 'Receipt',       'C2',    10620.00, false),  -- B-3 in full (30 days)
    (29, date '2026-05-01', 'Purchase',      'S1',    70800.00, false),  -- 5 TVs at 12,000 on the 1st, S-302 due 3 Jun
    (30, date '2026-05-01', 'Payment',       'FRT',    2000.00, false),  -- inward freight, cash
    (31, date '2026-05-01', 'Payment',       'RENT',  15000.00, false),
    (32, date '2026-05-01', 'Sales',         'C1',    35400.00, false),  -- 2 TVs, bill A-4 due 31 May (= D1)
    (33, date '2026-05-01', 'Sales',         'C1',    35400.00, true ),  -- cancelled copy of 32: never counted
    (34, date '2026-05-05', 'Receipt',       'C3',    11800.00, false),  -- C-1 in full (41 days)
    (35, date '2026-05-05', 'Payment',       'S3',    21240.00, false),  -- U-202 in full
    (36, date '2026-05-10', 'Contra',        null,    20000.00, false),  -- cash deposited in bank (own transfer)
    (37, date '2026-05-10', 'Delivery Note', 'C2',     6000.00, false),  -- 2 speakers out
    (38, date '2026-05-12', 'Sales',         'C2',     7080.00, false),  -- invoice for the 10 May delivery note, B-4
    (39, date '2026-05-18', 'Receipt',       'C1',    10000.00, false),  -- paid against A-5 two days before its date
    (40, date '2026-05-18', 'Sales',         'C5',     2950.00, false),  -- 1 mixer to a customer without bill-wise
    (41, date '2026-05-20', 'Sales',         'C1',    53100.00, false),  -- 3 TVs, bill A-5 due 19 Jun
    (42, date '2026-05-20', 'Payment',       'S1',     5000.00, false),  -- on account (no bill)
    (43, date '2026-05-22', 'Sales',         'CASH',  17700.00, false),  -- cash sale straight to cash, 1 TV
    (44, date '2026-05-25', 'Payment',       'S3',    10000.00, false),  -- advance to S3 (bill ADV-U1)
    (45, date '2026-05-26', 'Payment',       null,     1000.00, false),  -- electricity: three identical vouchers
    (46, date '2026-05-26', 'Payment',       null,     1000.00, false),
    (47, date '2026-05-26', 'Payment',       null,     1000.00, false),
    (48, date '2026-05-27', 'Journal',       null,        null, false),  -- two identical journals with no amount:
    (49, date '2026-05-27', 'Journal',       null,        null, false),  --   never a duplicate group
    (50, date '2026-05-28', 'Receipt',       'SCRAP',   500.00, false)   -- scrap sold for cash (direct income)
  ) x(vv, d, base, party, amount, cancelled)
  left join cdm.ledger l on l.link_id = '14a00000-0000-4000-8000-00000000004d' and l.source_record_id = 'M-L-' || x.party
on conflict do nothing;

-- ---- Voucher lines ------------------------------------------------------------------------------------------------
-- line_class and is_own_transfer follow step 3's mapping: sales/purchase ledgers on a Credit/Debit Note are returns;
-- customer/supplier = party; cash/bank/od = bank_cash; capital = other. Own transfer = a bank_cash line of a Contra,
-- or of a voucher whose lines are all bank_cash.
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                              voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class,
                              is_own_transfer)
select ('4a400000-0000-4000-8000-' || lpad((x.vv * 10 + x.ln)::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally',
       v.source_record_id || ':L' || x.ln, '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       v.id, x.ln, v.date, l.name, l.id, x.amount, x.amount < 0,
       case when l.account_class = 'sales' then case when v.base_type = 'Credit Note' then 'sales_return' else 'sales' end
            when l.account_class = 'purchase' then case when v.base_type = 'Debit Note' then 'purchase_return' else 'purchase' end
            when l.account_class in ('direct_expense','indirect_expense','direct_income','indirect_income','tax') then l.account_class
            when l.account_class in ('customer','supplier') then 'party'
            when l.account_class in ('bank','bank_od','cash') then 'bank_cash'
            else 'other' end,
       l.account_class in ('bank','bank_od','cash') and v.base_type = 'Contra'   -- M's only all-bank_cash voucher is the Contra
  from (values
    ( 1,1,'S2',   35400.00), ( 1,2,'PURCH', -30000.00), ( 1,3,'IGST',  -5400.00),
    ( 2,1,'C1',  -18880.00), ( 2,2,'SALES', 16000.00),  ( 2,3,'OGST',   2880.00),
    ( 3,1,'RENT',-15000.00), ( 3,2,'BANK',  15000.00),
    ( 4,1,'S2',   23600.00), ( 4,2,'PURCH', -20000.00), ( 4,3,'IGST',  -3600.00),
    ( 5,1,'S3',   35400.00), ( 5,2,'PURCH', -30000.00), ( 5,3,'IGST',  -5400.00),
    ( 6,1,'C1',  -11800.00), ( 6,2,'SALES', 10000.00),  ( 6,3,'OGST',   1800.00),
    ( 7,1,'BANK',-16880.00), ( 7,2,'C1',    16880.00),
    ( 8,1,'S3',  -35400.00), ( 8,2,'BANK',  35400.00),
    ( 9,1,'RENT',-15000.00), ( 9,2,'BANK',  15000.00),
    (10,1,'C1',    2950.00), (10,2,'SALES', -2500.00),  (10,3,'OGST',   -450.00),
    (11,1,'C2',  -17700.00), (11,2,'SALES', 15000.00),  (11,3,'OGST',   2700.00),
    (12,1,'S2',   -2360.00), (12,2,'PURCH',  2000.00),  (12,3,'IGST',    360.00),
    (13,1,'C2',  -35400.00), (13,2,'SALES', 30000.00),  (13,3,'OGST',   5400.00),
    (14,1,'S1',  129800.00), (14,2,'PURCH',-110000.00), (14,3,'IGST', -19800.00),
    (15,1,'FRT',  -3000.00), (15,2,'CASH',   3000.00),
    (16,1,'S2',  -15400.00), (16,2,'BANK',  15400.00),
    (17,1,'BANK', -5850.00), (17,2,'C1',     5850.00),
    (19,1,'S2',  -23600.00), (19,2,'BANK',  23600.00),
    (20,1,'BANK',-10000.00), (20,2,'C3',    10000.00),
    (21,1,'C2',  -10620.00), (21,2,'SALES',  9000.00),  (21,3,'OGST',   1620.00),
    (22,1,'C3',  -11800.00), (22,2,'SALES', 10000.00),  (22,3,'OGST',   1800.00),
    (23,1,'C4',   -5900.00), (23,2,'SALES',  5000.00),  (23,3,'OGST',    900.00),
    (24,1,'RENT',-15000.00), (24,2,'BANK',  15000.00),
    (25,1,'BANK',-35400.00), (25,2,'C2',    35400.00),
    (26,1,'S1',  -50000.00), (26,2,'OD',    50000.00),
    (27,1,'S3',   21240.00), (27,2,'PURCH', -18000.00), (27,3,'IGST',  -3240.00),
    (28,1,'BANK',-10620.00), (28,2,'C2',    10620.00),
    (29,1,'S1',   70800.00), (29,2,'PURCH', -60000.00), (29,3,'IGST', -10800.00),
    (30,1,'FRT',  -2000.00), (30,2,'CASH',   2000.00),
    (31,1,'RENT',-15000.00), (31,2,'BANK',  15000.00),
    (32,1,'C1',  -35400.00), (32,2,'SALES', 30000.00),  (32,3,'OGST',   5400.00),
    (34,1,'BANK',-11800.00), (34,2,'C3',    11800.00),
    (35,1,'S3',  -21240.00), (35,2,'BANK',  21240.00),
    (36,1,'BANK',-20000.00), (36,2,'CASH',  20000.00),
    (38,1,'C2',   -7080.00), (38,2,'SALES',  6000.00),  (38,3,'OGST',   1080.00),
    (39,1,'BANK',-10000.00), (39,2,'C1',    10000.00),
    (40,1,'C5',   -2950.00), (40,2,'SALES',  2500.00),  (40,3,'OGST',    450.00),
    (41,1,'C1',  -53100.00), (41,2,'SALES', 45000.00),  (41,3,'OGST',   8100.00),
    (42,1,'S1',   -5000.00), (42,2,'BANK',   5000.00),
    (43,1,'CASH',-17700.00), (43,2,'SALES', 15000.00),  (43,3,'OGST',   2700.00),
    (44,1,'S3',  -10000.00), (44,2,'BANK',  10000.00),
    (45,1,'ELEC', -1000.00), (45,2,'CASH',   1000.00),
    (46,1,'ELEC', -1000.00), (46,2,'CASH',   1000.00),
    (47,1,'ELEC', -1000.00), (47,2,'CASH',   1000.00),
    (48,1,'DRAW',  -500.00), (48,2,'CAP',     500.00),
    (49,1,'DRAW',  -500.00), (49,2,'CAP',     500.00),
    (50,1,'CASH',  -500.00), (50,2,'SCRAP',   500.00)
  ) x(vv, ln, code, amount)
  join cdm.voucher v on v.id = ('4a300000-0000-4000-8000-' || lpad(x.vv::text, 12, '0'))::uuid
  join cdm.ledger l on l.link_id = v.link_id and l.source_record_id = 'M-L-' || x.code
on conflict do nothing;

-- ---- Bills --------------------------------------------------------------------------------------------------------
-- original = sum of New Ref/Advance allocations; open = sum of all allocations (all dates). Customer bills owed are
-- negative (debit), supplier bills owed positive (credit). Advances sit the other way and are never "owed".
insert into cdm.bill (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                      party_ledger_id, bill_name, origin, bill_date, credit_days, due_date, due_date_origin,
                      original_amount, open_amount)
select ('4a500000-0000-4000-8000-' || lpad(x.nn::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally',
       'M-L-' || x.party || ':B:' || x.bill, '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       l.id, x.bill, x.origin, x.bill_date, x.days, x.due, x.due_origin, x.original, x.open
  from (values
    --NN party bill      origin     bill date           days due date            due from         original    open
    ( 1, 'C1', 'A-1',    'new_ref', date '2026-01-25',  30, date '2026-02-24', 'party_default', -18880.00,  -2000.00),
    ( 2, 'C1', 'A-2',    'new_ref', date '2026-02-15',  30, date '2026-03-17', 'party_default', -11800.00,  -3000.00),
    ( 3, 'C1', 'A-4',    'new_ref', date '2026-05-01',  30, date '2026-05-31', 'party_default', -35400.00, -35400.00),
    ( 4, 'C1', 'A-5',    'new_ref', date '2026-05-20',  30, date '2026-06-19', 'party_default', -53100.00, -43100.00),
    ( 5, 'C2', 'B-1',    'new_ref', date '2026-03-02',  30, date '2026-04-01', 'party_default', -17700.00, -17700.00),
    ( 6, 'C2', 'B-2',    'new_ref', date '2026-03-05',  30, date '2026-04-04', 'party_default', -35400.00,      0.00),
    ( 7, 'C2', 'B-3',    'new_ref', date '2026-03-22',  30, date '2026-04-21', 'party_default', -10620.00,      0.00),
    ( 8, 'C2', 'B-4',    'new_ref', date '2026-05-12',  30, date '2026-06-11', 'party_default',  -7080.00,  -7080.00),
    ( 9, 'C3', 'ADV-C3', 'advance', date '2026-03-20', null, null,             'none',           10000.00,  10000.00),
    (10, 'C3', 'C-1',    'new_ref', date '2026-03-25',  30, date '2026-04-24', 'party_default', -11800.00,      0.00),
    (11, 'C4', 'D-1',    'new_ref', date '2026-03-28', null, null,             'none',           -5900.00,  -5900.00),
    (12, 'S2', 'T-101',  'new_ref', date '2026-01-15', null, null,             'none',           35400.00,  17640.00),
    (13, 'S2', 'T-102',  'new_ref', date '2026-02-05',  45, date '2026-03-22', 'bill',           23600.00,      0.00),
    (14, 'S3', 'U-201',  'new_ref', date '2026-02-10',  15, date '2026-02-25', 'bill',           35400.00,      0.00),
    (15, 'S3', 'U-202',  'new_ref', date '2026-04-20',  15, date '2026-05-05', 'bill',           21240.00,      0.00),
    (16, 'S1', 'S-301',  'new_ref', date '2026-03-10',  30, date '2026-04-09', 'bill',          129800.00,  79800.00),
    (17, 'S1', 'S-302',  'new_ref', date '2026-05-01',  33, date '2026-06-03', 'bill',           70800.00,  70800.00),
    (18, 'S3', 'ADV-U1', 'advance', date '2026-05-25', null, null,             'none',          -10000.00, -10000.00)
  ) x(nn, party, bill, origin, bill_date, days, due, due_origin, original, open)
  join cdm.ledger l on l.link_id = '14a00000-0000-4000-8000-00000000004d' and l.source_record_id = 'M-L-' || x.party
on conflict do nothing;

-- ---- Bill allocations (each equals its party line; dated with the voucher) ----------------------------------------
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at,
                                 source_updated_at, voucher_id, voucher_line_id, party_ledger_id, bill_id, kind,
                                 bill_name, date, amount, alloc_no)
select ('4a600000-0000-4000-8000-' || lpad((x.vv * 100 + x.ln * 10 + x.ord)::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally',
       vl.source_record_id || ':A' || x.ord, '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       vl.voucher_id, vl.id, vl.ledger_id, b.id, x.kind, x.bill, vl.date, x.amount, x.ord
  from (values
    ( 1,1,1,'new_ref',   'T-101',   35400.00),
    ( 2,1,1,'new_ref',   'A-1',    -18880.00),
    ( 4,1,1,'new_ref',   'T-102',   23600.00),
    ( 5,1,1,'new_ref',   'U-201',   35400.00),
    ( 6,1,1,'new_ref',   'A-2',    -11800.00),
    ( 7,2,1,'agst_ref',  'A-1',     16880.00),
    ( 8,1,1,'agst_ref',  'U-201',  -35400.00),
    (10,1,1,'agst_ref',  'A-2',      2950.00),
    (11,1,1,'new_ref',   'B-1',    -17700.00),
    (12,1,1,'agst_ref',  'T-101',   -2360.00),
    (13,1,1,'new_ref',   'B-2',    -35400.00),
    (14,1,1,'new_ref',   'S-301',  129800.00),
    (16,1,1,'agst_ref',  'T-101',  -15400.00),
    (17,2,1,'agst_ref',  'A-2',      5850.00),
    (19,1,1,'agst_ref',  'T-102',  -23600.00),
    (20,2,1,'advance',   'ADV-C3',  10000.00),
    (21,1,1,'new_ref',   'B-3',    -10620.00),
    (22,1,1,'new_ref',   'C-1',    -11800.00),
    (23,1,1,'new_ref',   'D-1',     -5900.00),
    (25,2,1,'agst_ref',  'B-2',     35400.00),
    (26,1,1,'agst_ref',  'S-301',  -50000.00),
    (27,1,1,'new_ref',   'U-202',   21240.00),
    (28,2,1,'agst_ref',  'B-3',     10620.00),
    (29,1,1,'new_ref',   'S-302',   70800.00),
    (32,1,1,'new_ref',   'A-4',    -35400.00),
    (34,2,1,'agst_ref',  'C-1',     11800.00),
    (35,1,1,'agst_ref',  'U-202',  -21240.00),
    (38,1,1,'new_ref',   'B-4',     -7080.00),
    (39,2,1,'agst_ref',  'A-5',     10000.00),
    (41,1,1,'new_ref',   'A-5',    -53100.00),
    (42,1,1,'on_account', null,     -5000.00),
    (44,1,1,'advance',   'ADV-U1', -10000.00)
  ) x(vv, ln, ord, kind, bill, amount)
  join cdm.voucher_line vl on vl.id = ('4a400000-0000-4000-8000-' || lpad((x.vv * 10 + x.ln)::text, 12, '0'))::uuid
  left join cdm.bill b on b.link_id = vl.link_id and b.party_ledger_id = vl.ledger_id and b.bill_name = x.bill
on conflict do nothing;

-- ---- Stock movements (stock sign: + in; value of a sale or delivery note = its selling value) ---------------------
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at,
                                source_updated_at, voucher_id, line_no, date, item_name, item_id, movement_kind,
                                quantity, value, unit, godown)
select ('4a700000-0000-4000-8000-' || lpad((x.vv * 10 + x.ln)::text, 12, '0'))::uuid,
       'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d', 'tally',
       v.source_record_id || ':I' || x.ln, '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       v.id, x.ln, v.date, i.name, i.id, x.kind, x.qty, x.value, 'Nos', 'Main Location'
  from (values
    -- VV ln item  kind               qty   value
    ( 1,1, 2, 'purchase',          6,   30000.00),
    ( 2,1, 2, 'sales',            -2,  -16000.00),
    ( 4,1, 3, 'purchase',         10,   20000.00),
    ( 5,1, 4, 'purchase',         20,   30000.00),
    ( 6,1, 4, 'sales',            -4,  -10000.00),
    (10,1, 4, 'sales_return',      1,    2500.00),
    (11,1, 1, 'sales',            -1,  -15000.00),
    (12,1, 3, 'purchase_return',  -1,   -2000.00),
    (13,1, 1, 'sales',            -2,  -30000.00),
    (14,1, 1, 'purchase',         10,  110000.00),
    (18,1, 3, 'delivery_note',    -3,   -9000.00),
    (22,1, 4, 'sales',            -4,  -10000.00),
    (23,1, 4, 'sales',            -2,   -5000.00),
    (27,1, 4, 'purchase',         10,   18000.00),
    (29,1, 1, 'purchase',          5,   60000.00),
    (32,1, 1, 'sales',            -2,  -30000.00),
    (37,1, 3, 'delivery_note',    -2,   -6000.00),
    (40,1, 4, 'sales',            -1,   -2500.00),
    (41,1, 1, 'sales',            -3,  -45000.00),
    (43,1, 1, 'sales',            -1,  -15000.00)
  ) x(vv, ln, item, kind, qty, value)
  join cdm.voucher v on v.id = ('4a300000-0000-4000-8000-' || lpad(x.vv::text, 12, '0'))::uuid
  join cdm.item i on i.id = ('4a200000-0000-4000-8000-' || lpad(x.item::text, 12, '0'))::uuid
on conflict do nothing;
