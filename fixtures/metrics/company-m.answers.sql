-- Hand-worked answers for Company M (fixtures/metrics/company-m.sql), 04a plan step 6, AC-2 to AC-7.
-- Worked out by hand from spec.md §Rules, §Formulas, §Gates (amendment A1); every answer is a literal number.
-- Tester-owned. Load after company-m.sql, in the same transaction. Creates three temp tables:
--   company_m_answer     (as_of_date, code, subject_kind, subject_id, value, reason)  -- calc_values rows
--   company_m_comparison (as_of_date, code, comparison_basis, comparison_value)       -- business rows, D1 only
--   company_m_gate       (as_of_date, gate, state, reason, measures)                  -- calc_gates rows, D1 only
-- Business rows have subject_kind 'business' and subject_id ''. value null means "no value"; reason then says why.
-- Precision: rupees to 2 places, days and percent to 4 (spec: rounding only when stored). AC-2 compares ₹ exact to
-- the paisa, days and percent to 0.1.
--
-- Dates: D1 = 2026-05-31 (main), D2 = 2026-04-30 (the month before, same day: 30 Apr is April's last day),
-- D3 = 2026-03-31 (90-day windows start 1 Jan, before the books start on 15 Jan, so `before_books` shows).
-- Comparison dates for D1 (prev_3m): 30 Apr, 31 Mar, 28 Feb (Feb is shorter, so its last day). 28 Feb's values are
-- worked out in the comparison section only.
-- Windows (spec A1: `90d` = date > D-90 and <= D):
--   D1: mtd 1-31 May; 30d 2-31 May; 90d 3 Mar-31 May (stock "before" = 2 Mar); mtd stock "before" = 30 Apr
--   D2: mtd 1-30 Apr; 30d 1-30 Apr; 90d 31 Jan-30 Apr (stock "before" = 30 Jan); mtd stock "before" = 31 Mar
--   D3: mtd 1-31 Mar; 30d 2-31 Mar; 90d 1 Jan-31 Mar -> before_books; mtd stock "before" = 28 Feb
--
-- Readings chosen where the spec allows two (also listed in the step 6 handoff):
--   R1 Subject rows ("also per ..."): a party, item or ledger row exists only where that subject has a non-zero amount
--      in the metric, or a null one (no cost); all 6 ageing buckets are always present (0 when empty). No subject rows
--      when the business row is before_books.
--   R2 possible_duplicates counts vouchers dated on or before D; for comparisons it is treated like a balance.
--   R3 A null caused by another metric keeps that metric's reason (stock_days at D3 is before_books, gross profit with
--      no cost is no_cost_basis).
--   R4 G4 "sales movements" = movement_kind 'sales' only (not delivery notes, not sales returns); unit cost at D.
--   R5 G3 pct_no_movement = stock value of items with quantity > 0 and no stock movement of any kind in the 90 days
--      ending at D, as a % of stock_value; null when stock_value is null.
--   R6 Gate measures are filled even when the state is not_applicable; a % with a zero divisor is null, except
--      pct_untracked (0 when receivables are 0, as the spec's "test passes" rule) and pct_without_due_date (0).

drop table if exists pg_temp.company_m_answer, pg_temp.company_m_comparison, pg_temp.company_m_gate;
create temp table company_m_answer (as_of_date date not null, code text not null, subject_kind text not null,
  subject_id text not null, value numeric, reason text, primary key (as_of_date, code, subject_kind, subject_id));
create temp table company_m_comparison (as_of_date date not null, code text not null, comparison_basis text not null,
  comparison_value numeric, primary key (as_of_date, code));
create temp table company_m_gate (as_of_date date not null, gate text not null, state text not null,
  reason text not null, measures jsonb not null, primary key (as_of_date, gate));

-- Ledger and item ids used below:
--   C1 Arun ...021  C2 Bharat ...022  C3 Chitra ...023  C4 Deepa ...024  C5 Eshan ...025 (no bill-wise)
--   S1 Sigma ...031  S2 Tara ...032  S3 Uday ...033   Rent ...011  Electricity ...012
--   I1 LED TV 4a200000-...001  I2 Soundbar ...002  I3 Speaker ...003  I4 Mixer ...004

insert into company_m_answer (as_of_date, code, subject_kind, subject_id, value, reason) values
-- ==== Net sales: credits less debits on sales and sales-return lines (ex GST) ==========================================
-- Sales lines: 25 Jan 16,000 | 15 Feb 10,000 | 2 Mar 15,000 | 5 Mar 30,000 | 22 Mar 9,000 | 25 Mar 10,000 |
--   28 Mar 5,000 | 1 May 30,000 | 12 May 6,000 | 18 May 2,500 | 20 May 45,000 | 22 May 15,000 (cash sale).
--   Return (credit note) 2 Mar -2,500. The cancelled copy of 1 May (voucher 33) has no lines. April: no sales.
-- D1 mtd (May): 30,000 + 6,000 + 2,500 + 45,000 + 15,000 = 98,500
-- D1 90d (3 Mar-31 May): 30,000 + 9,000 + 10,000 + 5,000 + 98,500 = 152,500 (2 Mar's sale and return are outside)
-- D2 mtd (Apr): 0.   D2 90d (31 Jan-30 Apr): 10,000 + (15,000 - 2,500 + 30,000 + 9,000 + 10,000 + 5,000) = 76,500
-- D3 mtd (Mar): 15,000 - 2,500 + 30,000 + 9,000 + 10,000 + 5,000 = 66,500.   D3 90d: before_books
('2026-05-31','net_sales_mtd','business','', 98500.00, null),
('2026-05-31','net_sales_90d','business','',152500.00, null),
('2026-04-30','net_sales_mtd','business','',     0.00, null),
('2026-04-30','net_sales_90d','business','', 76500.00, null),
('2026-03-31','net_sales_mtd','business','', 66500.00, null),
('2026-03-31','net_sales_90d','business','',     null, 'before_books'),
-- ==== Net purchases: debits less credits on purchase and purchase-return lines ========================================
-- Purchases: 15 Jan 30,000 | 5 Feb 20,000 | 10 Feb 30,000 | 10 Mar 110,000 | 20 Apr 18,000 | 1 May 60,000.
--   Supplier return (debit note) 2 Mar -2,000.
-- D1 mtd: 60,000 (bought on 1 May, the first day of the window).   D1 90d: 110,000 + 18,000 + 60,000 = 188,000
-- D2 mtd: 18,000.   D2 90d: 20,000 + 30,000 - 2,000 + 110,000 + 18,000 = 176,000
-- D3 mtd: 110,000 - 2,000 = 108,000.   D3 90d: before_books
('2026-05-31','net_purchases_mtd','business','', 60000.00, null),
('2026-05-31','net_purchases_90d','business','',188000.00, null),
('2026-04-30','net_purchases_mtd','business','', 18000.00, null),
('2026-04-30','net_purchases_90d','business','',176000.00, null),
('2026-03-31','net_purchases_mtd','business','',108000.00, null),
('2026-03-31','net_purchases_90d','business','',     null, 'before_books'),
-- ==== Money in / out: debit / credit cash, bank and overdraft lines, own transfers left out ===========================
-- In:  20 Feb 16,880 | 17 Mar 5,850 | 20 Mar 10,000 (advance) | 4 Apr 35,400 | 21 Apr 10,620 | 5 May 11,800 |
--      18 May 10,000 | 22 May 17,700 (cash sale) | 28 May 500 (scrap).  10 May contra 20,000 = own transfer, out.
-- Out: 1 Feb 15,000 | 24 Feb 35,400 | 1 Mar 15,000 | 10 Mar 3,000 | 15 Mar 15,400 | 20 Mar 23,600 | 1 Apr 15,000 |
--      5 Apr 50,000 (overdraft) | 1 May 2,000 + 15,000 | 5 May 21,240 | 20 May 5,000 | 25 May 10,000 | 26 May 3 x 1,000
-- D1 in mtd = in 30d (2-31 May) = 11,800 + 10,000 + 17,700 + 500 = 40,000
-- D1 out mtd = 2,000 + 15,000 + 21,240 + 5,000 + 10,000 + 3,000 = 56,240; out 30d drops 1 May's 17,000 = 39,240
-- D2 in = 35,400 + 10,620 = 46,020 (mtd and 30d are both 1-30 Apr); out = 15,000 + 50,000 = 65,000
-- D3 in mtd = in 30d (2-31 Mar) = 5,850 + 10,000 = 15,850
-- D3 out mtd = 15,000 + 3,000 + 15,400 + 23,600 = 57,000; out 30d (2-31 Mar) leaves out 1 Mar's rent = 42,000
('2026-05-31','money_in_mtd','business','', 40000.00, null),
('2026-05-31','money_in_30d','business','', 40000.00, null),
('2026-05-31','money_out_mtd','business','',56240.00, null),
('2026-05-31','money_out_30d','business','',39240.00, null),
('2026-04-30','money_in_mtd','business','', 46020.00, null),
('2026-04-30','money_in_30d','business','', 46020.00, null),
('2026-04-30','money_out_mtd','business','',65000.00, null),
('2026-04-30','money_out_30d','business','',65000.00, null),
('2026-03-31','money_in_mtd','business','', 15850.00, null),
('2026-03-31','money_in_30d','business','', 15850.00, null),
('2026-03-31','money_out_mtd','business','',57000.00, null),
('2026-03-31','money_out_30d','business','',42000.00, null),
-- ==== Cash and bank balance: -(opening + lines to D) over cash, bank, overdraft ======================================
-- Cash: opening 50,000 Dr. 10 Mar -3,000; 1 May -2,000; 10 May -20,000 (deposited); 22 May +17,700; 26 May -3,000;
--   28 May +500.  At D3/D2: 47,000.  At D1: 50,000 - 3,000 - 2,000 - 20,000 + 17,700 - 3,000 + 500 = 40,200
-- Bank: opening 200,000 Dr. To 28 Feb: -15,000 + 16,880 - 35,400 = 166,480. Mar: -15,000 - 15,400 + 5,850 - 23,600
--   + 10,000 = 128,330 at D3. Apr: -15,000 + 35,400 + 10,620 = 159,350 at D2. May: -15,000 + 11,800 - 21,240
--   + 20,000 + 10,000 - 5,000 - 10,000 = 149,910 at D1.
-- Overdraft: 50,000 Cr from 5 Apr, which reduces the total.
-- D1: 40,200 + 149,910 - 50,000 = 140,110.  D2: 47,000 + 159,350 - 50,000 = 156,350.  D3: 47,000 + 128,330 = 175,330
('2026-05-31','cash_bank_balance','business','',140110.00, null),
('2026-04-30','cash_bank_balance','business','',156350.00, null),
('2026-03-31','cash_bank_balance','business','',175330.00, null),
-- ==== Receivables and customer advances: customer ledger balances at D, debit and credit kept apart ==================
-- C1: -18,880 -11,800 +16,880 +2,950 +5,850 = -5,000 at D3 and D2; then -35,400 +10,000 -53,100 = -83,500 at D1
-- C2: -17,700 -35,400 -10,620 = -63,720 at D3; +35,400 +10,620 = -17,700 at D2; -7,080 = -24,780 at D1
-- C3: +10,000 advance -11,800 = -1,800 at D3 and D2; +11,800 = +10,000 (credit, an advance) at D1
-- C4: -5,900 from 28 Mar.  C5 (no bill-wise): -2,950 from 18 May.
-- D1 receivables 83,500 + 24,780 + 5,900 + 2,950 = 117,130; advances 10,000
-- D2 5,000 + 17,700 + 1,800 + 5,900 = 30,400; advances 0.   D3 5,000 + 63,720 + 1,800 + 5,900 = 76,420; advances 0
('2026-05-31','receivables','business','',117130.00, null),
('2026-05-31','customer_advances','business','',10000.00, null),
('2026-04-30','receivables','business','', 30400.00, null),
('2026-04-30','customer_advances','business','',   0.00, null),
('2026-03-31','receivables','business','', 76420.00, null),
('2026-03-31','customer_advances','business','',   0.00, null),
-- ==== Payables and supplier advances ================================================================================
-- S1: +129,800 (10 Mar); -50,000 (5 Apr) = 79,800 at D2; +70,800 -5,000 (on account) = 145,600 at D1
-- S2: +35,400 +23,600 = 59,000; -2,360 -15,400 -23,600 = 17,640 from 20 Mar
-- S3: +35,400 -35,400 = 0; +21,240 (20 Apr) = 21,240 at D2; -21,240 -10,000 (advance) = -10,000 at D1
-- D1 payables 145,600 + 17,640 = 163,240; advances 10,000.  D2 79,800 + 17,640 + 21,240 = 118,680; 0
-- D3 129,800 + 17,640 = 147,440; 0
('2026-05-31','payables','business','',163240.00, null),
('2026-05-31','supplier_advances','business','',10000.00, null),
('2026-04-30','payables','business','',118680.00, null),
('2026-04-30','supplier_advances','business','',   0.00, null),
('2026-03-31','payables','business','',147440.00, null),
('2026-03-31','supplier_advances','business','',   0.00, null),
-- ==== Customer bills open at D (allocations dated <= D; only bills the customer owes) ================================
-- A-1 (C1, 25 Jan, due 24 Feb): 18,880 - 16,880 (20 Feb) = 2,000 open.
-- A-2 (C1, 15 Feb, due 17 Mar): 11,800 - 2,950 (return 2 Mar) - 5,850 (17 Mar) = 3,000 open.
-- A-4 (C1, 1 May, due 31 May = D1): 35,400.   A-5 (C1, 20 May, due 19 Jun): 53,100 - 10,000 (paid 18 May) = 43,100.
--   At D2 A-5 holds only the 10,000 paid ahead: the customer owes nothing on it, so it is not an open bill.
-- B-1 (C2, 2 Mar, due 1 Apr): 17,700.  B-2, B-3 paid 4 Apr, 21 Apr.  B-4 (C2, 12 May, due 11 Jun): 7,080.
-- C-1 (C3, 25 Mar, due 24 Apr): 11,800 until paid 5 May.  ADV-C3: an advance, never owed.  D-1 (C4): 5,900, no due date.
-- Days past due = D - due date.
-- D1: A-1 96 d (90+), A-2 75 d (61-90), B-1 60 d (31-60), A-4 0 d (not due), A-5, B-4 not due, D-1 no due date.
--   overdue = 2,000 + 3,000 + 17,700 = 22,700 (C1 5,000; C2 17,700). not_due 35,400 + 43,100 + 7,080 = 85,580.
--   total = 85,580 + 17,700 + 3,000 + 2,000 + 5,900 = 114,180 (= receivables 117,130 - C5's 2,950 without bills)
-- D2: A-1 65 d, A-2 44 d, B-1 29 d, C-1 6 d, D-1 none. overdue 2,000 + 3,000 + 17,700 + 11,800 = 34,500
--   (C1 5,000; C2 17,700; C3 11,800). d1_30 17,700 + 11,800 = 29,500. total 40,400.
-- D3: A-1 35 d, A-2 14 d; B-1, B-2, B-3, C-1 not due (17,700 + 35,400 + 10,620 + 11,800 = 75,520); D-1 5,900.
--   overdue 5,000 (C1). total 86,420.
('2026-05-31','overdue_receivables','business','',22700.00, null),
('2026-05-31','overdue_receivables','party','4a100000-0000-4000-8000-000000000021', 5000.00, null),
('2026-05-31','overdue_receivables','party','4a100000-0000-4000-8000-000000000022',17700.00, null),
('2026-04-30','overdue_receivables','business','',34500.00, null),
('2026-04-30','overdue_receivables','party','4a100000-0000-4000-8000-000000000021', 5000.00, null),
('2026-04-30','overdue_receivables','party','4a100000-0000-4000-8000-000000000022',17700.00, null),
('2026-04-30','overdue_receivables','party','4a100000-0000-4000-8000-000000000023',11800.00, null),
('2026-03-31','overdue_receivables','business','', 5000.00, null),
('2026-03-31','overdue_receivables','party','4a100000-0000-4000-8000-000000000021', 5000.00, null),
('2026-05-31','receivables_ageing','business','',114180.00, null),
('2026-05-31','receivables_ageing','bucket','not_due',     85580.00, null),
('2026-05-31','receivables_ageing','bucket','d1_30',           0.00, null),
('2026-05-31','receivables_ageing','bucket','d31_60',      17700.00, null),
('2026-05-31','receivables_ageing','bucket','d61_90',       3000.00, null),
('2026-05-31','receivables_ageing','bucket','d90_plus',     2000.00, null),
('2026-05-31','receivables_ageing','bucket','no_due_date',  5900.00, null),
('2026-04-30','receivables_ageing','business','', 40400.00, null),
('2026-04-30','receivables_ageing','bucket','not_due',         0.00, null),
('2026-04-30','receivables_ageing','bucket','d1_30',       29500.00, null),
('2026-04-30','receivables_ageing','bucket','d31_60',       3000.00, null),
('2026-04-30','receivables_ageing','bucket','d61_90',       2000.00, null),
('2026-04-30','receivables_ageing','bucket','d90_plus',        0.00, null),
('2026-04-30','receivables_ageing','bucket','no_due_date',  5900.00, null),
('2026-03-31','receivables_ageing','business','', 86420.00, null),
('2026-03-31','receivables_ageing','bucket','not_due',     75520.00, null),
('2026-03-31','receivables_ageing','bucket','d1_30',        3000.00, null),
('2026-03-31','receivables_ageing','bucket','d31_60',       2000.00, null),
('2026-03-31','receivables_ageing','bucket','d61_90',          0.00, null),
('2026-03-31','receivables_ageing','bucket','d90_plus',        0.00, null),
('2026-03-31','receivables_ageing','bucket','no_due_date',  5900.00, null),
-- ==== Supplier bills (AC-3) =========================================================================================
-- S-301 (S1, due 9 Apr): 129,800 - 50,000 = 79,800, overdue at D2 and D1.
-- S-302 (S1, due 3 Jun = D1 + 3): 70,800, due within 7 days at D1.   U-202 (S3, due 5 May = D2 + 5): 21,240 at D2.
-- T-101 (S2, no due date): 35,400 - 2,360 - 15,400 = 17,640 from 15 Mar.  ADV-U1: an advance, never owed.
-- S1 on account: -5,000 (paid 20 May, no bill): S1 is net paid ahead by 5,000 -> unmatched 5,000 at D1 only.
-- AC-3 at D1: payables_overdue 79,800, payables_due_7d 70,800, payables_unmatched 5,000 are three separate values.
-- D3: S-301 due 9 Apr is beyond 31 Mar + 6, so nothing overdue or due in 7 days.
('2026-05-31','payables_overdue','business','',79800.00, null),
('2026-05-31','payables_overdue','party','4a100000-0000-4000-8000-000000000031',79800.00, null),
('2026-05-31','payables_due_7d','business','',70800.00, null),
('2026-05-31','payables_no_due_date','business','',17640.00, null),
('2026-05-31','payables_unmatched','business','', 5000.00, null),
('2026-04-30','payables_overdue','business','',79800.00, null),
('2026-04-30','payables_overdue','party','4a100000-0000-4000-8000-000000000031',79800.00, null),
('2026-04-30','payables_due_7d','business','',21240.00, null),
('2026-04-30','payables_no_due_date','business','',17640.00, null),
('2026-04-30','payables_unmatched','business','',    0.00, null),
('2026-03-31','payables_overdue','business','',    0.00, null),
('2026-03-31','payables_due_7d','business','',    0.00, null),
('2026-03-31','payables_no_due_date','business','',17640.00, null),
('2026-03-31','payables_unmatched','business','',    0.00, null),
-- ==== Debtor days: receivables / sales incl. GST in 90d x 90 ========================================================
-- Sales incl. GST = party and cash lines of Sales and Credit Note vouchers (so the cash sale counts).
-- D1 (3 Mar-31 May): 35,400 + 10,620 + 11,800 + 5,900 + 35,400 + 7,080 + 2,950 + 53,100 + 17,700 = 179,950
--   117,130 / 179,950 x 90 = 58.5813
-- D2 (31 Jan-30 Apr): 11,800 - 2,950 + 17,700 + 35,400 + 10,620 + 11,800 + 5,900 = 90,270
--   30,400 / 90,270 x 90 = 30.3091.   D3: before_books
('2026-05-31','debtor_days','business','',58.5813, null),
('2026-04-30','debtor_days','business','',30.3091, null),
('2026-03-31','debtor_days','business','',   null, 'before_books'),
-- ==== Days to pay (AC-4): sum(amount x days) / sum(amount) =========================================================
-- (a) Agst Ref receipts and credit notes on customer New Ref bills, dated in the 90d window; days = paid - bill date,
--     never below 0.  (b) customer bills overdue at D: open amount x (D - bill date). Open bills not yet due: none.
-- D1 (3 Mar-31 May):
--   (a) A-2 17 Mar 5,850 x 30 = 175,500 | B-2 4 Apr 35,400 x 30 = 1,062,000 | B-3 21 Apr 10,620 x 30 = 318,600 |
--       C-1 5 May 11,800 x 41 = 483,800 | A-5 18 May 10,000 x 0 (paid 2 days before the bill date) = 0
--   (b) A-1 2,000 x 126 = 252,000 | A-2 3,000 x 105 = 315,000 | B-1 17,700 x 90 = 1,593,000
--       (A-4 is due on D1 and A-5, B-4 later: not overdue, left out)
--   sum amount 96,370; sum amount x days 4,199,900 -> 43.5810
--   C1: (175,500 + 0 + 252,000 + 315,000) / (5,850 + 10,000 + 2,000 + 3,000) = 742,500 / 20,850 = 35.6115
--   C2 (AC-4: paid in 30 days, one bill 90 days old and overdue, B-4 open and not due left out):
--       (1,062,000 + 318,600 + 1,593,000) / (35,400 + 10,620 + 17,700) = 2,973,600 / 63,720 = 46.6667 (> 30)
--   C3: 483,800 / 11,800 = 41
-- D2 (31 Jan-30 Apr):
--   (a) A-1 20 Feb 16,880 x 26 = 438,880 | A-2 2 Mar (credit note) 2,950 x 15 = 44,250 | A-2 17 Mar 5,850 x 30
--       = 175,500 | B-2 35,400 x 30 = 1,062,000 | B-3 10,620 x 30 = 318,600
--   (b) A-1 2,000 x 95 = 190,000 | A-2 3,000 x 74 = 222,000 | B-1 17,700 x 59 = 1,044,300 | C-1 11,800 x 36 = 424,800
--   sum amount 106,200; sum 3,920,330 -> 36.9146
--   C1: 1,070,630 / 30,680 = 34.8967.  C2: 2,424,900 / 63,720 = 38.0556.  C3: 424,800 / 11,800 = 36
-- D3: before_books
('2026-05-31','days_to_pay','business','',43.5810, null),
('2026-05-31','days_to_pay','party','4a100000-0000-4000-8000-000000000021',35.6115, null),
('2026-05-31','days_to_pay','party','4a100000-0000-4000-8000-000000000022',46.6667, null),
('2026-05-31','days_to_pay','party','4a100000-0000-4000-8000-000000000023',41.0000, null),
('2026-04-30','days_to_pay','business','',36.9146, null),
('2026-04-30','days_to_pay','party','4a100000-0000-4000-8000-000000000021',34.8967, null),
('2026-04-30','days_to_pay','party','4a100000-0000-4000-8000-000000000022',38.0556, null),
('2026-04-30','days_to_pay','party','4a100000-0000-4000-8000-000000000023',36.0000, null),
('2026-03-31','days_to_pay','business','',   null, 'before_books'),
-- ==== Stock value: quantity x average cost (inward value / inward quantity, purchase returns out of both) ===========
-- I1 TV: opening 10 @ 10,000; +10 for 110,000 (10 Mar); +5 for 60,000 (1 May). Out: 2 Mar 1, 5 Mar 2, 1 May 2,
--   20 May 3, 22 May 1.  Cost 10,000 to 9 Mar; 210,000 / 20 = 10,500 from 10 Mar; 270,000 / 25 = 10,800 from 1 May.
-- I2 Soundbar: +6 for 30,000 (15 Jan), sold 2 on 25 Jan; 4 left @ 5,000.
-- I3 Speaker: +10 for 20,000 (5 Feb); returned 1 to the supplier for 2,000 on 2 Mar (cost 18,000 / 9 = 2,000);
--   delivery notes 3 (20 Mar) and 2 (10 May).
-- I4 Mixer: +20 for 30,000 (10 Feb); sold 4 (15 Feb); customer returned 1 (2 Mar: quantity only, not cost);
--   sold 4 (25 Mar), 2 (28 Mar); +10 for 18,000 (20 Apr) -> 48,000 / 30 = 1,600; sold 1 (18 May).
-- D1: 16 x 10,800 + 4 x 5,000 + 4 x 2,000 + 20 x 1,600 = 172,800 + 20,000 + 8,000 + 32,000 = 232,800
-- D2: 17 x 10,500 + 20,000 + 6 x 2,000 + 21 x 1,600 = 178,500 + 20,000 + 12,000 + 33,600 = 244,100
-- D3: 178,500 + 20,000 + 12,000 + 11 x 1,500 = 227,000
-- Other dates used below: 30 Jan 120,000 (TV 100,000 + Soundbar 20,000); 2 Mar 9 x 10,000 + 20,000 + 9 x 2,000
--   + 17 x 1,500 = 153,500; 28 Feb 100,000 + 20,000 + 10 x 2,000 + 16 x 1,500 = 164,000
('2026-05-31','stock_value','business','',232800.00, null),
('2026-04-30','stock_value','business','',244100.00, null),
('2026-03-31','stock_value','business','',227000.00, null),
-- ==== Cost of goods sold: stock the day before + net purchases + direct expenses - direct incomes - stock at D =====
-- Freight (direct expense): 10 Mar 3,000, 1 May 2,000. Scrap sales (direct income): 28 May 500.
-- D1 90d: 153,500 (2 Mar) + 188,000 + 5,000 - 500 - 232,800 = 113,200
-- D1 mtd: 244,100 (30 Apr) + 60,000 + 2,000 - 500 - 232,800 = 72,800 (the 1 May purchase is counted once)
-- D2 90d: 120,000 (30 Jan) + 176,000 + 3,000 - 244,100 = 54,900
-- D2 mtd: 227,000 (31 Mar) + 18,000 - 244,100 = 900 (no sales; the mixer's average cost rose from 1,500 to 1,600,
--   so the 11 mixers already held are worth 1,100 more and the new 10 count 16,000 against 18,000 paid)
-- D3 mtd: 164,000 (28 Feb) + 108,000 + 3,000 - 227,000 = 48,000.   D3 90d: before_books
('2026-05-31','cogs_90d','business','',113200.00, null),
('2026-05-31','cogs_mtd','business','', 72800.00, null),
('2026-04-30','cogs_90d','business','', 54900.00, null),
('2026-04-30','cogs_mtd','business','',   900.00, null),
('2026-03-31','cogs_90d','business','',     null, 'before_books'),
('2026-03-31','cogs_mtd','business','', 48000.00, null),
-- ==== Gross profit and margin ======================================================================================
-- D1 90d: 152,500 - 113,200 = 39,300; 39,300 / 152,500 = 25.7705%.  mtd: 98,500 - 72,800 = 25,700; 26.0914%
-- D2 90d: 76,500 - 54,900 = 21,600; 28.2353%.  mtd: 0 - 900 = -900; margin: net sales 0 -> zero_divisor
-- D3 mtd: 66,500 - 48,000 = 18,500; 27.8195%.  90d: before_books
('2026-05-31','gross_profit_90d','business','',39300.00, null),
('2026-05-31','gross_profit_mtd','business','',25700.00, null),
('2026-05-31','gross_margin_pct_90d','business','',25.7705, null),
('2026-05-31','gross_margin_pct_mtd','business','',26.0914, null),
('2026-04-30','gross_profit_90d','business','',21600.00, null),
('2026-04-30','gross_profit_mtd','business','', -900.00, null),
('2026-04-30','gross_margin_pct_90d','business','',28.2353, null),
('2026-04-30','gross_margin_pct_mtd','business','',   null, 'zero_divisor'),
('2026-03-31','gross_profit_90d','business','',    null, 'before_books'),
('2026-03-31','gross_profit_mtd','business','',18500.00, null),
('2026-03-31','gross_margin_pct_90d','business','',   null, 'before_books'),
('2026-03-31','gross_margin_pct_mtd','business','',27.8195, null),
-- ==== Stock days: stock value / cogs_90d x 90 ======================================================================
-- D1: 232,800 / 113,200 x 90 = 185.0883.  D2: 244,100 / 54,900 x 90 = 400.1639.  D3: cogs_90d before_books
('2026-05-31','stock_days','business','',185.0883, null),
('2026-04-30','stock_days','business','',400.1639, null),
('2026-03-31','stock_days','business','',    null, 'before_books'),
-- ==== Stock older than 90 days: (qty at D - qty bought in 90d, not below 0) x unit cost at D =======================
-- D1 (bought 3 Mar-31 May): I1 16 - 15 = 1 x 10,800 = 10,800 (part-aged) | I2 4 x 5,000 = 20,000 |
--   I3 4 x 2,000 = 8,000 (bought 5 Feb) | I4 20 - 10 = 10 x 1,600 = 16,000.  Total 54,800
-- D2 (bought 31 Jan-30 Apr): I1 17 - 10 = 7 x 10,500 = 73,500 | I2 4 x 5,000 = 20,000 (bought 15 Jan) |
--   I3 6 - 10 -> 0 | I4 21 - 30 -> 0.  Total 93,500.   D3: before_books
('2026-05-31','stock_over_90d','business','',54800.00, null),
('2026-05-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000001',10800.00, null),
('2026-05-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000002',20000.00, null),
('2026-05-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000003', 8000.00, null),
('2026-05-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000004',16000.00, null),
('2026-04-30','stock_over_90d','business','',93500.00, null),
('2026-04-30','stock_over_90d','item','4a200000-0000-4000-8000-000000000001',73500.00, null),
('2026-04-30','stock_over_90d','item','4a200000-0000-4000-8000-000000000002',20000.00, null),
('2026-03-31','stock_over_90d','business','',    null, 'before_books'),
-- ==== Stock not sold in 90 days: items with qty > 0 and no sales or delivery-note movement in 90d ==================
-- D1: I1 sold, I3 went out on a delivery note (10 May) only, I4 sold; I2 last sold 25 Jan -> 20,000
-- D2: I2 again (25 Jan is before 31 Jan) -> 20,000.  D3: before_books
('2026-05-31','stock_unsold_90d','business','',20000.00, null),
('2026-05-31','stock_unsold_90d','item','4a200000-0000-4000-8000-000000000002',20000.00, null),
('2026-04-30','stock_unsold_90d','business','',20000.00, null),
('2026-04-30','stock_unsold_90d','item','4a200000-0000-4000-8000-000000000002',20000.00, null),
('2026-03-31','stock_unsold_90d','business','',    null, 'before_books'),
-- ==== Concentration =================================================================================================
-- D1 customers' net sales: C1 30,000 + 45,000 = 75,000 | C2 30,000 + 9,000 + 6,000 = 45,000 | C3 10,000 | C4 5,000 |
--   C5 2,500 | cash sale 15,000 (party is the cash ledger, not a customer: in the total only).
--   Top 3 = 130,000 / 152,500 = 85.2459%
-- D2: C1 10,000 - 2,500 = 7,500 | C2 15,000 + 30,000 + 9,000 = 54,000 | C3 10,000 | C4 5,000.
--   Top 3 = 71,500 / 76,500 = 93.4641%
-- D1 suppliers: S1 110,000 + 60,000 = 170,000 | S3 18,000 -> 170,000 / 188,000 = 90.4255%
-- D2: S1 110,000 | S3 30,000 + 18,000 = 48,000 | S2 20,000 - 2,000 = 18,000 -> 110,000 / 176,000 = 62.5%
('2026-05-31','top3_customer_share_pct','business','',85.2459, null),
('2026-05-31','top_supplier_share_pct','business','',90.4255, null),
('2026-04-30','top3_customer_share_pct','business','',93.4641, null),
('2026-04-30','top_supplier_share_pct','business','',62.5000, null),
('2026-03-31','top3_customer_share_pct','business','',   null, 'before_books'),
('2026-03-31','top_supplier_share_pct','business','',   null, 'before_books'),
-- ==== Expenses this month (indirect), also per ledger ==============================================================
-- D1 May: rent 15,000 + electricity 3 x 1,000 = 18,000.  D2 April: rent 15,000.  D3 March: rent 15,000
('2026-05-31','expenses_mtd','business','',18000.00, null),
('2026-05-31','expenses_mtd','ledger','4a100000-0000-4000-8000-000000000011',15000.00, null),
('2026-05-31','expenses_mtd','ledger','4a100000-0000-4000-8000-000000000012', 3000.00, null),
('2026-04-30','expenses_mtd','business','',15000.00, null),
('2026-04-30','expenses_mtd','ledger','4a100000-0000-4000-8000-000000000011',15000.00, null),
('2026-03-31','expenses_mtd','business','',15000.00, null),
('2026-03-31','expenses_mtd','ledger','4a100000-0000-4000-8000-000000000011',15000.00, null),
-- ==== Possible duplicates (AC-5) ===================================================================================
-- 26 May: three identical Payments (no party, 1,000) = 1 group. Not groups: the two 27 May journals (no amount),
-- the cancelled copy of 1 May's sale, same-day vouchers of different types or parties. Before 26 May: none.
('2026-05-31','possible_duplicates','business','',1, null),
('2026-04-30','possible_duplicates','business','',0, null),
('2026-03-31','possible_duplicates','business','',0, null);

-- ==== Comparisons at D1 (AC-7) =====================================================================================
-- last_year (31 May 2025) is before the books (15 Jan 2026), so no metric has it. prev_3m uses 30 Apr, 31 Mar and
-- 28 Feb; each needs its whole window inside the books: mtd (from 1 Feb) and 30d (from 30 Jan) windows are; 90d
-- windows are not (31 Mar's starts 1 Jan), so every 90d metric and stock_days has basis none. Balances: all three
-- dates are inside the books. A null among the three gives none (gross_margin_pct_mtd: April had no sales).
-- 28 Feb values (worked like the rest): net sales mtd 10,000; net purchases mtd 20,000 + 30,000 = 50,000; money in
--   16,880 (mtd and 30 Jan-28 Feb); out 15,000 + 35,400 = 50,400; cash and bank 50,000 + 166,480 = 216,480;
--   receivables 13,800 (C1); payables 59,000 (S2); overdue 2,000 (A-1, 4 days); ageing total 13,800; payables
--   undated 35,400 (T-101); stock 164,000; cogs mtd 120,000 + 50,000 - 164,000 = 6,000; gross profit mtd 4,000;
--   expenses 15,000; everything else 0.
insert into company_m_comparison (as_of_date, code, comparison_basis, comparison_value) values
('2026-05-31','net_sales_mtd',          'prev_3m', 25500.00),   -- (0 + 66,500 + 10,000) / 3
('2026-05-31','net_sales_90d',          'none',       null),
('2026-05-31','net_purchases_mtd',      'prev_3m', 58666.67),   -- (18,000 + 108,000 + 50,000) / 3
('2026-05-31','net_purchases_90d',      'none',       null),
('2026-05-31','money_in_mtd',           'prev_3m', 26250.00),   -- (46,020 + 15,850 + 16,880) / 3
('2026-05-31','money_in_30d',           'prev_3m', 26250.00),   -- same three amounts
('2026-05-31','money_out_mtd',          'prev_3m', 57466.67),   -- (65,000 + 57,000 + 50,400) / 3
('2026-05-31','money_out_30d',          'prev_3m', 52466.67),   -- (65,000 + 42,000 + 50,400) / 3
('2026-05-31','cash_bank_balance',      'prev_3m',182720.00),   -- (156,350 + 175,330 + 216,480) / 3
('2026-05-31','receivables',            'prev_3m', 40206.67),   -- (30,400 + 76,420 + 13,800) / 3
('2026-05-31','customer_advances',      'prev_3m',     0.00),
('2026-05-31','payables',               'prev_3m',108373.33),   -- (118,680 + 147,440 + 59,000) / 3
('2026-05-31','supplier_advances',      'prev_3m',     0.00),
('2026-05-31','overdue_receivables',    'prev_3m', 13833.33),   -- (34,500 + 5,000 + 2,000) / 3
('2026-05-31','receivables_ageing',     'prev_3m', 46873.33),   -- (40,400 + 86,420 + 13,800) / 3
('2026-05-31','payables_overdue',       'prev_3m', 26600.00),   -- (79,800 + 0 + 0) / 3
('2026-05-31','payables_due_7d',        'prev_3m',  7080.00),   -- (21,240 + 0 + 0) / 3
('2026-05-31','payables_no_due_date',   'prev_3m', 23560.00),   -- (17,640 + 17,640 + 35,400) / 3
('2026-05-31','payables_unmatched',     'prev_3m',     0.00),
('2026-05-31','debtor_days',            'none',       null),
('2026-05-31','days_to_pay',            'none',       null),
('2026-05-31','stock_value',            'prev_3m',211700.00),   -- (244,100 + 227,000 + 164,000) / 3
('2026-05-31','cogs_90d',               'none',       null),
('2026-05-31','cogs_mtd',               'prev_3m', 18300.00),   -- (900 + 48,000 + 6,000) / 3
('2026-05-31','gross_profit_90d',       'none',       null),
('2026-05-31','gross_profit_mtd',       'prev_3m',  7200.00),   -- (-900 + 18,500 + 4,000) / 3
('2026-05-31','gross_margin_pct_90d',   'none',       null),
('2026-05-31','gross_margin_pct_mtd',   'none',       null),   -- April's margin has no value
('2026-05-31','stock_days',             'none',       null),
('2026-05-31','stock_over_90d',         'none',       null),
('2026-05-31','stock_unsold_90d',       'none',       null),
('2026-05-31','top3_customer_share_pct','none',       null),
('2026-05-31','top_supplier_share_pct', 'none',       null),
('2026-05-31','expenses_mtd',           'prev_3m', 15000.00),   -- rent each month
('2026-05-31','possible_duplicates',    'prev_3m',        0);

-- ==== Gates at D1 (AC-8) ===========================================================================================
-- G1: credit-sale bills in the 180 days to D1 (3 Dec-31 May; the books are shorter): Sales vouchers to bill-wise
--   customers = A-1, A-2, B-1, B-2, B-3, C-1, D-1, A-4, B-4, A-5 = 10 (the cash sale, C5's sale and the cancelled
--   copy are not). With a due date: all but D-1 = 9 -> 90.0% (exactly the limit: pass).
--   Customers without bill-wise: C5 owes 2,950 of 117,130 = 2.5186% (<= 10%). bills usable -> pass, ok.
-- G2: supplier New Ref bills dated in the 180 days: T-101, T-102, U-201, S-301, U-202, S-302 = 6 (advance ADV-U1 is
--   not a New Ref). Without a due date: T-101 -> 1 / 6 = 16.6667% > 10% -> fail, supplier_due_dates.
-- G3: 4 items, none negative, stock usable -> pass. No movement of any kind since 3 Mar: I2 (20,000) / 232,800
--   = 8.5911% (reported only).
-- G4: items with 'sales' movements since 3 Mar: I1 (30,000 + 30,000 + 45,000 + 15,000 = 120,000) and I4
--   (10,000 + 5,000 + 2,500 = 17,500), both with a cost -> 137,500 / 152,500 = 90.1639% >= 80% -> pass.
--   I3 went out on delivery notes only, so its 15,000 invoiced is not covered (reading R4).
insert into company_m_gate (as_of_date, gate, state, reason, measures) values
('2026-05-31','G1','pass','ok',
 '{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('2026-05-31','G2','fail','supplier_due_dates',
 '{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('2026-05-31','G3','pass','ok',
 '{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('2026-05-31','G4','pass','ok',
 '{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}');
