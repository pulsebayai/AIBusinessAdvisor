-- Fixture F (03 spec §Test strategy 2, AC-7): the hand-computed synthetic stub company F for the cdm mapping.
-- Tester-owned fixture; synthetic only: no GSTIN key, no contact, no phone-shaped number, no email; names end "(F)".
-- Included by fixtures/source/stub-data.sql (`\ir`), so `scripts/db/source-stub.mjs` loads it into
-- `tally_source_stub` (local cluster only). It only DEFINES a function; it loads no rows.
--
--   select stub_admin.load_f(p_variant text default 'base') returns void   -- via the stub admin DSN (dblink)
--
-- Deletes F's rows, loads base F, then applies exactly one named variant (base = none). Variant names:
--   base, a1, a2, a3, a4, a5, a3′, b, c, d1, d2, d3, e1, e2, e3, h, h′, v1, v2, v3, v4, v5, v6, v7, v8, v8x, v9, f, g
--   03c: o1-o6, o7a-o7e, o8, o9, o10, r1-r5, p1a, p1b, p1c, p2-p11, pt
--   (a3′ and h′ use U+2032 PRIME, as in the spec; v8 = the passing side of the S7 boundary, v8x = the failing side).
-- Any other name, or null, raises SQLSTATE 22023 before any row changes. Writes commit at the stub (dblink).
-- `stub_admin.reset()` truncates every source table (F included) and never loads F, so F exists only between a
-- test's load_f and its closing reset(); 05_replica_isolation_test's reader list (A, C, X, Y) stays true.
-- F is allow-listed (stub_company code F, id 5c000000-0000-4000-8000-000000000006, "Fixture F Traders (stub)").
-- Ids: masters md5('F:m:' || guid)::uuid; vouchers 5e000006-0000-4000-8000-0000000000NN (NN = V-number), guid
-- f-vch-0NN; user 5b000006-…, connection 5a000006-…. Dates, synced_at and amounts are literals; only the one
-- successful sync_runs row is relative (load time − 1 h), so the Tally sync time is recent.
--
-- ============================================ ORACLE (spec §Test strategy 2) ============================================
-- Re-derived by hand by the tester (03 step 1, 2026-12-24) before commit; tests hold these as literals and never
-- compute them with cdm.* functions or SQL over cdm or the copy. Change only after a re-check by hand and Raja's OK.
-- Tally sign: credit +, debit −. Inventory amount < 0 = into stock. Dec 2026 unless stated.
--
-- Groups: Customers (F) = renamed predefined Sundry Debtors (parent Current Assets); Retail Customers (F) under it;
--   Walk-in Retail (F) under that (chain Walk-in → Retail → Customers → Current Assets, 4 deep). No ledger, fail
--   nothing: Loop A (F) ↔ Loop B (F) (group_cycle), Orphan Group (F) → missing "Vanished Group (F)" (group_missing),
--   Odd Reserved (F) with @RESERVEDNAME "Imaginary Accounts" (reserved_unknown), Top Custom (F) (no_reserved_ancestor),
--   two "Twin Group (F)" (duplicate_group). Other groups are predefined (name = reserved name): Current Assets,
--   Current Liabilities, Sundry Creditors, Sales Accounts, Purchase Accounts, Bank Accounts, Cash-in-Hand,
--   Indirect Expenses, Capital Account. 19 groups.
-- Voucher types: Counter Sale (F) → Retail Sale (F) → Sales; Loop Type (F) is its own parent (no_base); Lost Type (F)
--   → missing "Gone Type (F)" (type_parent_missing); no voucher uses the last two. Predefined masters (parent = self):
--   Sales, Purchase, Receipt, Payment, Contra, Journal, Credit Note, Debit Note, Sales Order, Memorandum,
--   Reversing Journal, Delivery Note, Receipt Note, Stock Journal. 18 voucher types. (Physical Stock, used only by
--   v5, has no master.) Masters: 19 groups + 10 ledgers + 2 stock items + 1 unit (Nos) + 18 voucher types = 50.
--
-- | #   | Date | Type             | Ledger lines (line 1; line 2)        | Bill allocations                                   | Inventory (03b)           |
-- | V1  | 01   | Sales            | Asha −10,000; Sales +10,000          | New Ref F-101 −10,000, BILLDATE 1 Dec, 15 Days     | Widget 2, +10,000         |
-- | V2  | 03   | Sales            | Asha −10,000; Sales +10,000          | New Ref F-102 −10,000, BILLDATE 3 Dec              | Widget 2, +10,000         |
-- | V3  | 05   | Receipt          | Bank −12,000; Asha +12,000           | Agst F-101 +10,000 (full); Agst F-102 +2,000 (part)| —                         |
-- | V4  | 06   | Receipt          | Cash −3,000; Bharat +3,000           | Agst F-101 +3,000 (before its bill; non-array obj) | —                         |
-- | V5  | 08   | Counter Sale (F) | Bharat −5,000; Sales +5,000          | New Ref F-101 −5,000, BILLDATE 8 Dec (Asha's name) | Widget 1, +5,000          |
-- | V6  | 09   | Receipt          | Bank −2,000; Bharat +2,000           | Advance ADV-1 +2,000, no BILLDATE                  | —                         |
-- | V7  | 10   | Receipt          | Cash −1,500; Asha +1,500             | On Account (no NAME) +1,000; On Account OA-1 +500  | —                         |
-- | V8  | 11   | Sales            | Asha −1,000; Sales +1,000            | New Ref F-103 −1,000, BILLDATE 11 Dec, 10 Days     | —                         |
-- | V9  | 12   | Sales            | Asha −500; Sales +500                | New Ref F-103 −500, BILLDATE 12 Dec, 10 Days (dup) | —                         |
-- | V10 | 14   | Credit Note      | Sales −5,000; Asha +5,000            | Agst F-102 +5,000                                  | Widget 1, −5,000          |
-- | V11 | 15   | Debit Note       | Chand −2,000; Purchase +2,000        | Agst P-501 −2,000                                  | Widget 1, +2,000          |
-- | V12 | 02   | Purchase         | Purchase −20,000; Chand +20,000      | New Ref P-501 +20,000, no BILLDATE                 | Widget 10, −20,000        |
-- | V13 | 20   | Payment          | Chand −5,000; Bank +5,000            | Agst P-501 −5,000                                  | —                         |
-- | V14 | 16   | Contra           | Bank −4,000; Cash +4,000             | —                                                  | —                         |
-- | V15 | 31   | Journal          | Rent −3,000; Capital +3,000          | —                                                  | —                         |
-- | V16 | 22   | Sales            | Dev −2,500; Sales +2,500             | (not bill-wise)                                    | —                         |
-- | V17 | 23   | Sales, optional  | Asha −700; Sales +700 (not counted)  | New Ref F-117 −700 (not counted)                   | —                         |
-- | V18 | 23   | Sales, cancelled | Asha −900; Sales +900 (not counted)  | New Ref F-118 −900 (not counted)                   | —                         |
-- | V19 | 23   | Sales, deleted   | Bharat −1,100; Sales +1,100          | —                                                  | —                         |
-- | V20 | 23   | Sales Order      | Dev −1,300; Sales +1,300             | —                                                  | —                         |
-- | V21 | 23   | Memorandum       | Rent −400; Cash +400                 | —                                                  | —                         |
-- | V22 | 23   | Reversing Journal| Rent −600; Capital +600              | —                                                  | —                         |
-- | V23 | 18   | Delivery Note    | Bharat −1,200; Sales +1,200 (no)     | —                                                  | Gadget 1, +1,200          |
-- | V24 | 17   | Receipt Note     | Purchase −2,100; Chand +2,100 (no)   | —                                                  | Gadget 3, −2,100          |
-- | V25 | 19   | Stock Journal    | —                                    | —                                                  | Widget 1, +2,000; Gadget 2, −2,000 |
-- Landing (base): company 1 | masters 50 | vouchers 25 (incl. deleted V19) | ledger lines 48 | inventory lines 10 | sync_runs 1.
-- cdm: 24 vouchers (V19 not mapped), 16 posting (V1–V16), 32 voucher_line rows. Line classes: 14 party, 6 sales,
--   1 sales_return, 1 purchase, 1 purchase_return, 7 bank_cash (V14's 2 are own transfers), 1 indirect_expense, 1 other.
--
-- | Ledger (group → class)                                  | Opening (form)          | Lines                       | Closing filed (form)  |
-- | Sales (F) (Sales Accounts → sales)                      | 0 (string)              | V1 V2 V5 V8 V9 V16 V10      | 24,000 (string)       |
-- | Purchase (F) (Purchase Accounts → purchase)             | 0 ({"#text"})           | V12 V11                     | −18,000 ({"#text"})   |
-- | Bank (F) (Bank Accounts → bank)                         | −1,00,000 (JSON number) | V3 V6 V13 V14               | −1,13,000 (JSON num.) |
-- | Cash (F) (Cash-in-Hand → cash)                          | −10,000 (string)        | V4 V7 V14                   | −10,500 ({"#text"})   |
-- | Rent (F) (Indirect Expenses → indirect_expense)         | absent (= 0)            | V15                         | −3,000 (string)       |
-- | Capital (F) (Capital Account → capital)                 | 1,15,000 (JSON number)  | V15                         | 1,18,000 (string)     |
-- | Asha Traders (F) (Walk-in Retail (F) → customer), bill-wise, 30 Days | 0 (string) | V1–V3, V7–V10             | −3,000 ({"#text"})    |
-- | Bharat Stores (F) (Customers (F) → customer), bill-wise, no period   | 0 (JSON number) | V4–V6                 | absent (= 0)          |
-- | Chand Supplies (F) (Sundry Creditors → supplier), bill-wise, 45 Days | 0 (string) | V11–V13                   | 13,000 (JSON number)  |
-- | Dev Kirana (F) (Customers (F) → customer), not bill-wise              | −5,000 ({"#text"}) | V16                | −7,500 (string)       |
--
-- | Bill         | Origin  | Bill date              | Due date (origin)          | Original | Open   | Open at 7 Dec | Open at 14 Dec |
-- | Asha F-101   | new_ref | 2026-12-01             | 2026-12-16 (bill)          | −10,000  | 0      | 0             | 0              |
-- | Asha F-102   | new_ref | 2026-12-03             | 2027-01-02 (party_default) | −10,000  | −3,000 | −8,000        | −3,000         |
-- | Asha F-103   | new_ref | 2026-12-11             | none, warn duplicate_new_ref | −1,500 | −1,500 | 0             | −1,500         |
-- | Bharat F-101 | new_ref | 2026-12-08             | none (none)                | −5,000   | −2,000 | +3,000        | −2,000         |
-- | Bharat ADV-1 | advance | 2026-12-09             | none                       | +2,000   | +2,000 | 0             | +2,000         |
-- | Chand P-501  | new_ref | 2026-12-02 (voucher date) | 2027-01-16 (party_default) | +20,000 | +13,000 | +20,000     | +20,000        |
-- On account: Asha +1,500 (2 rows, bill_id null, no due date). B1: Asha −4,500 + 1,500 = −3,000; Bharat −2,000 + 2,000
-- = 0; Chand 13,000. Dev: info no_bill_detail, actual −7,500. credit_days (A1-2): F-101 (Asha) 15, F-102 30, P-501 45,
-- others null. Area answers, base: 03a the 6 ledger areas usable, stock not_built, today_checks partial [stock];
-- 03b all 7 usable, passed.
--
-- | Item (Avg. Cost, Nos) | Opening    | Movements (signed qty)                                                  | Closing qty | Value 10 Dec | Value 17 Dec | Closing value filed |
-- | Widget (F)            | 5, ₹9,000  | −2 (V1), −2 (V2), −1 (V5), +1 (V10 return, qty only), −1 (V11 purchase return), +10 (V12), −1 (V25) | 9 | 10 × 29,000/15 = 19,333.33 | 10 × 27,000/14 = 19,285.71 | 9 × 27,000/14 = 17,357.14 |
-- | Gadget (F)            | 0          | −1 (V23 delivery note), +3 (V24 receipt note), +2 (V25 journal)          | 4           | 0            | 3 × 700 = 2,100.00 | 4 × 700 = 2,800.00 |
-- 10 stock_movement rows. Filed total 20,157.14; S7 tolerance round(0.005 × 20,157.14, 2) = 100.79.
--
-- | Variant | One change to base                                            | Failing areas                                     |
-- | a1–a5   | CLOSINGBALANCE + 0.01 on Sales, Purchase, Dev, Bank, Rent     | sales; purchases; party_balances; cash_bank; other |
-- | a3′     | Asha CLOSINGBALANCE + 0.01 (bill-wise)                         | party_balances and bills (B1)                     |
-- | b       | V1's New Ref AMOUNT −9,000 (line stays −10,000)                | bills (B4, B1)                                    |
-- | c       | V15's Capital line names "Missing Ledger (F)"                 | the 6 ledger areas (C2, C1 Capital); stock usable (03b) |
-- | d1–d3   | Rent moved under Loop A (F), Orphan Group (F), Odd Reserved (F)| the 6 ledger areas (C3)                           |
-- | e1      | V14's type "Mystery Type (F)", no BASEVOUCHERTYPE              | cash_bank (C4; C1 Bank and Cash)                  |
-- | e2 / e3 | the same on V5 / V5 BASEVOUCHERTYPE "Purchase" (base_conflict) | sales, party_balances, bills; 03b also stock      |
-- | h / h′  | OPENINGBALANCE "1,000.00" on Rent / on Asha                    | other / party_balances and bills (C1, B2)         |
-- | v1      | Bharat opening and closing −1,000                              | bills (B2, B1)                                    |
-- | v2      | V4 Agst Ref NAME "F-999"                                        | bills (B5)                                        |
-- | v3      | Gadget BASEUNITS "Box of 10 Nos" (03b)                          | stock (S2)                                        |
-- | v4      | Widget COSTINGMETHOD "FIFO" (03b)                               | stock (S4)                                        |
-- | v5      | + V26 Physical Stock, 21 Dec, Widget qty 9, amount null (03b)   | stock (S5); 03a nothing                           |
-- | v6      | + inventory line on V3 (Receipt): Widget 1, +2,000 (03b)        | stock (S5)                                        |
-- | v7      | V23's item "Ghost Item (F)" (03b)                               | stock (S1)                                        |
-- | v8 / v8x| Widget CLOSINGVALUE −17,458.43 / −17,458.44 (03b)               | none / stock (S7: filed 20,258.43 / 20,258.44, tolerance 101.29, difference 101.29 / 101.30) |
-- | v9      | V7's unnamed On Account AMOUNT "1,000.00"                       | bills (B3, B4)                                    |
-- | f       | V24's inventory amount 0 (03b)                                  | stock (S3)                                        |
-- | g       | Widget CLOSINGBALANCE "10 Nos" (03b)                            | stock (S6)                                        |
-- Landing per variant: as base, except v5 (vouchers 26, inventory lines 11) and v6 (inventory lines 11).
-- AC-7's orphan line = variant c.
--
-- ------------------------------------------ 03c opening bills (03c spec §Test strategy) ------------------------------------------
-- Hand-worked by the tester (03c steps 1-3, 2026-12-25); tests hold these as literals. Base F and every variant above
-- are unchanged (AC-10). Opening date OD = earliest cdm.voucher date (V1, 1 Dec) - 1 = 2026-11-30 (R3); no 03c variant
-- adds a voucher before 1 Dec. Opening elements are ledger `BILLALLOCATIONS.LIST` entries (keys NAME, BILLDATE,
-- BILLCREDITPERIOD, OPENINGBALANCE, BILLTYPE, ISADVANCE); "+X" = a key outside the 6 (dropped at the source, R1).
-- Opening allocations: kind opening (on-account elements: kind on_account), no voucher, date OD, id <ledger guid>:O<n>.
-- V27 (f-vch-027, alter_id 6027, number F/27) is the one voucher 03c variants add.
--
-- | Var | One change to base F                                                                   | Expected (bills unless named)                      |
-- | o1  | Asha opening "-7000.00", closing "-10000.00", list [OB-1 -5,000 New Ref, BILLDATE 20261015, 15 Days, ISADVANCE No, +BILLID; OB-2 {"#text"} name, date 20261110, amount -2,000, no period; placeholder NAME "", "0"] | all 7 usable |
-- | o2  | o1 + V27 Receipt 21 Dec: Bank -3,000; Asha +3,000 Agst Ref OB-1 +3,000; Asha closing "-7000.00", Bank closing -116,000 | all 7 usable |
-- | o3  | o2 with the Agst Ref naming "OB-9" (not in the list)                                   | B5 agst_ref_matched OB-9 (+3,000); B1 passes       |
-- | o4  | Bharat opening and closing "-2500.00", list [OB-B1 -2,000 New Ref, 20261101, ISADVANCE No; On Account -1,000; OB-ADV +500, 20261120, no BILLTYPE, ISADVANCE Yes] | all 7 usable (AC-5(a)) |
-- | o5  | Chand opening "8000.00", closing "21000.00", a lone object (no array) OP-1 +5,000 New Ref, 20261001 | B2 opening_bills_mismatch 8,000/5,000/3,000; B1 21,000/18,000/3,000 |
-- | o6  | o1's list without the placeholder, OB-2 OPENINGBALANCE "-2,000.00" (unreadable)        | B3 unreadable_amount :O2; B2 mismatch -7,000/null/null; B1 -10,000/-8,000/-2,000 |
-- | o7a | as o6 (2 elements) with OB-2 readable (-2,000) but no NAME                             | B3 bill_ref_readable :O2; B1 -10,000/-8,000/-2,000  |
-- | o7b | OB-2 without BILLDATE                                                                  | B3 opening_bill_date :O2; B1 as o7a                 |
-- | o7c | OB-2 BILLDATE "20261131" (no such day)                                                 | B3 opening_bill_date :O2; B1 as o7a                 |
-- | o7d | OB-2 BILLTYPE "Mystery Ref"                                                            | B3 bill_ref_readable :O2; B1 as o7a                 |
-- | o7e | OB-2 BILLTYPE "New Ref" with ISADVANCE "Yes"                                           | B3 bill_ref_readable :O2; B1 as o7a                 |
-- | o8  | OB-2 BILLDATE "20261205" (after OD)                                                    | warn B3 opening_bill_after_start :O2 only; usable  |
-- | o9  | o1 + r1 (Asha openings, Bharat V27 before its first bill detail)                       | all 7 usable (2 opening + 1 synthetic row)          |
-- | o10 | (A2) Asha opening "-2000.00", closing "-5000.00", list [F-101 -2,000 New Ref, BILLDATE 20261020, 15 Days] (base V1's New Ref F-101 is dated 1 Dec) | B5 fail opening_bill_reused F-101 -12,000/null/null; F-103 keeps 03's warn duplicate_new_ref |
-- | r1  | V27 Sales 2 Dec: Bharat -800 (no allocations); Sales +800. Bharat closing "-800.00", Sales closing "24800.00" | all 7 usable; synthetic on_account f-vch-027:L1:A0 |
-- | r2  | r1 with V27 dated 6 Dec (= Bharat's first line with bill details, V4)                   | B4 f-vch-027:L1 0/-800/800; B1 Bharat -800/0/-800   |
-- | r3  | r1 with V27's line carrying [New Ref F-201 -500, 20261202]; Dev bill-wise, opening "0", closing "-2500.00" | B4 f-vch-027:L1 -500/-800/300; B4 f-vch-016:L1 0/-2,500/2,500; B1 Bharat -800/-500/-300; B1 Dev -2,500/0/-2,500 |
-- | r4  | r1 + Bharat opening "-1000.00" listed [OB-B9 -1,000 New Ref, 20261101], closing "-1800.00" (D2) | B4 f-vch-027:L1 0/-800/800; B1 Bharat -1,800/-1,000/-800 |
-- | r5  | V3's Asha line (Receipt 5 Dec, after Asha's first detailed sale V1) loses its allocations | B4 f-vch-003:L2 0/12,000/-12,000; B1 Asha -3,000/-15,000/12,000 |
-- Issue figures are expected/actual/difference (difference = expected - actual). B1 expected = Tally closing, actual =
-- open bills + on account; B2 expected = opening, actual = listed total; B4 expected = Σ allocations, actual = line.
--
-- o1 (AC-1, AC-3): landed Asha `BILLALLOCATIONS.LIST` (jsonb) = [{"NAME": "OB-1", "BILLDATE": "20261015",
--   "BILLCREDITPERIOD": "15 Days", "OPENINGBALANCE": "-5000.00", "BILLTYPE": "New Ref", "ISADVANCE": "No"},
--   {"NAME": {"#text": "OB-2"}, "BILLDATE": {"#text": "20261110"}, "OPENINGBALANCE": {"#text": "-2000.00"}, "BILLTYPE": "New Ref"},
--   {"NAME": "", "OPENINGBALANCE": "0", "BILLTYPE": "New Ref"}] (BILLID gone; every other master as base).
--   B2: -5,000 + -2,000 = -7,000 = opening (placeholder ignored: no name, amount 0).  C1 Asha: -7,000 + (-3,000) = -10,000.
-- | Bill     | Origin  | Bill date  | Credit days | Due date (origin)          | Original | Open   | Open 29 Nov | Open 14 Dec |
-- | Asha OB-1| new_ref | 2026-10-15 | 15          | 2026-10-30 (bill)          | -5,000   | -5,000 | 0           | -5,000      |
-- | Asha OB-2| new_ref | 2026-11-10 | 30          | 2026-12-10 (party_default) | -2,000   | -2,000 | 0           | -2,000      |
--   Allocations: f-led-07:O1 opening OB-1 -5,000 alloc_no 1; f-led-07:O2 opening OB-2 -2,000 alloc_no 2; both dated
--   2026-11-30, voucher_id and voucher_line_id null. Base F's 15 allocations unchanged: 17 in all; 8 bills.
--   B1 Asha: bills 0 - 3,000 - 1,500 - 5,000 - 2,000 = -11,500, on account +1,500 -> -10,000 = closing.
-- o2 (AC-4): + f-vch-027:L2:A1 agst_ref OB-1 +3,000 dated 2026-12-21. OB-1 original -5,000, open -2,000; open at 20 Dec
--   -5,000, at 21 Dec -2,000. B1 Asha: -11,500 + 3,000 + 1,500 = -7,000. C1 Bank: -100,000 - 12,000 - 2,000 + 5,000
--   - 4,000 - 3,000 = -116,000.
-- o3: bill Asha OB-9 origin none, open +3,000 -> B5 fail agst_ref_matched (expected 3,000, actual 0, difference 3,000);
--   OB-1 open -5,000; B1 Asha -11,500 + 3,000 + 1,500 = -7,000 (passes).
-- o4 (AC-5(a), R2 markers): Bharat bills OB-B1 new_ref 2026-11-01, no period anywhere -> credit_days null, due none,
--   -2,000; OB-ADV advance (no BILLTYPE, ISADVANCE Yes) 2026-11-20, due none, +500. f-led-08:O2 kind on_account,
--   bill_id null, no voucher, OD, -1,000, alloc_no 2. B2: -2,000 - 1,000 + 500 = -2,500. B1: F-101 -2,000 + ADV-1
--   +2,000 + OB-B1 -2,000 + OB-ADV +500 = -1,500, on account -1,000 -> -2,500. C1: -2,500 + (3,000 - 5,000 + 2,000).
-- o5 (AC-5(b), AC-1 lone object): lands as [{"NAME": "OP-1", "BILLDATE": "20261001", "OPENINGBALANCE": "5000.00",
--   "BILLTYPE": "New Ref"}]. OP-1 new_ref 2026-10-01, 45 (party default), due 2026-11-15, +5,000. B1 Chand: P-501
--   13,000 + 5,000 = 18,000.
-- o6 (AC-5(e)): OB-2 has no row (unreadable); OB-1 as o1. B1 Asha: -4,500 - 5,000 + 1,500 = -8,000.
-- o7a-o7e (AC-6): OB-2 has no row; B2 passes (-5,000 - 2,000 = -7,000, every amount readable); B1 as o6.
-- o8: OB-2 bill date 2026-12-05, due 2027-01-04 (party_default 30). B2 and B1 as o1.
-- r1 (AC-7): Bharat cutoff = 6 Dec (V4, its earliest line with an element). V27's line (2 Dec) -> f-vch-027:L1:A0,
--   on_account, alloc_no 0, voucher V27, date 2026-12-02, -800. Info on_account_before_bill_detail on Bharat: 1 line,
--   total -800. B1 Bharat: F-101 -2,000 + ADV-1 +2,000 + on account -800 = -800. C1 Sales 24,000 + 800 = 24,800.
-- r4 (D2): Bharat's cutoff is OD (it has an opening element), so V27 (2 Dec) gets no synthetic row.
-- r5 (AC-8): F-101 (Asha) open -10,000, F-102 -5,000; B1 actual = -16,500 + 1,500 = -15,000. Had V3's line become on
--   account (+12,000), B1 would read -3,000 = closing and pass: the wrong overdue rupee B4 must stop.
-- o9: as o1 for Asha plus r1 for Bharat: 2 opening rows (Asha) and 1 synthetic row (Bharat); 18 allocations, 8 bills.
-- o10 (A2, AC-16, R11): Asha's opening bill F-101 (20 Oct, 15 days, -2,000) and V1's New Ref F-101 (1 Dec, 15 days,
--   -10,000) merge into one bill whose dates disagree (03's duplicate rule): B5 fails opening_bill_reused on
--   f-led-07:B:F-101 (subject_name F-101), expected = original -2,000 - 10,000 = -12,000, actual null, difference null;
--   no due date (03's rule), origin new_ref, open -12,000 + 10,000 (V3 Agst Ref) = -2,000. F-103 (V8/V9, no opening)
--   keeps the warn duplicate_new_ref. B2 -2,000 = opening. C1 Asha -2,000 + (-3,000) = -5,000. B1 Asha: F-101 -2,000,
--   F-102 -3,000, F-103 -1,500, on account +1,500 -> -5,000 = closing (passes). Only bills fails.
-- Landing (company|masters|vouchers|ledger lines|inventory lines|sync_runs): o2, o3, o9, r1-r4 1|50|26|50|10|1; the other
--   o and r variants 1|50|25|48|10|1.
--
-- (A1) Profit & Loss A/c variants: one new ledger f-led-11 (p8: also f-led-12), not bill-wise, opening "25000.00" and
--   closing "25000.00" (no lines of its own), unless named. Landing 1|51|25|48|10|1 (p8 1|52|...).
-- | Var | Ledger name (parent column; data.PARENT)               | Expected class (reserved_group, class_issue)       | Failing areas |
-- | p1a | Profit & Loss A/c (null; absent)                      | capital (Profit & Loss A/c, null), group_name null | none          |
-- | p1b | Profit & Loss A/c (''; "")                            | capital (Profit & Loss A/c, null), group_name null | none          |
-- | p1c | Profit & Loss A/c (Primary; "Primary")                | capital (Profit & Loss A/c, null), group_name Primary | none       |
-- | p2  | p1a with closing "26000.00"                           | capital; C1 ledger_closing 26,000/25,000/1,000     | other         |
-- | p3  | p1a without CLOSINGBALANCE (closing 0)                | capital; C1 ledger_closing 0/25,000/-25,000        | other         |
-- | p4  | Profit and Loss A/c (null; absent)                    | null (null, group_missing); C3                     | the 6 ledger areas |
-- | p5  | "Profit & Loss A/c " (trailing space) (null; absent)  | null (null, group_missing); C3                     | the 6 ledger areas |
-- | p6  | Profit & Loss A/c (Vanished Group (F); same)          | null (null, group_missing); C3                     | the 6 ledger areas |
-- | p7  | Rent (P7) (null; absent)                              | null (null, group_missing); C3                     | the 6 ledger areas |
-- | p8  | two Profit & Loss A/c ledgers (f-led-11, f-led-12), groupless | both null (null, duplicate_name); C3       | the 6 ledger areas |
-- | p9  | Profit & Loss A/c (Capital Account; same)             | capital (Capital Account, null), R10 not applied   | none          |
-- | p10 | p1a with closing "Not Available (F)" (unreadable)     | capital; C1 unreadable_balance null/25,000/null    | other         |
-- | p11 | p9 with closing "26000.00"                            | capital (Capital Account); C1 ledger_closing 26,000/25,000/1,000 | other |
-- | pt  | Retained Profit (F) (Capital Account; same)           | capital (Capital Account, null): twin of p1a       | none          |
-- (A3, 2026-12-26) p2 and p3 no longer fail: for the ledger R10 marks (reserved_group Profit & Loss A/c) a readable
--   closing that differs gives one C1 issue, severity info, code profit_and_loss_closing (p2: 26,000/25,000/1,000;
--   p3: 0/25,000/-25,000; detail as ledger_closing: opening 25,000, lines_sum 0, lines 0); all 7 areas as p1a.
--   p10: the unreadable closing still fails C1 unreadable_balance (expected null, actual 25,000, difference null) in
--   other only. p11: under a real Capital Account group (as p9) C1 stays strict: ledger_closing fail in other.
-- ========================================================================================================================

create or replace function stub_admin.load_f(p_variant text default 'base') returns void
language plpgsql set search_path = '' as $fn$
declare
  c_company constant uuid := '5c000000-0000-4000-8000-000000000006';
  c_user constant uuid := '5b000006-0000-4000-8000-000000000000';
  c_conn constant uuid := '5a000006-0000-4000-8000-000000000000';
  c_synced constant timestamptz := timestamptz '2026-12-23 18:00:00+05:30';  -- literal; masters + seconds, vouchers + minutes
  t0 constant timestamptz := date_trunc('second', now());
  -- 03c: Asha's first opening bill (o1, o6-o9): plain values plus one key outside the 6 (BILLID), as a 1-element array
  c_ob1 constant jsonb := '[{"NAME": "OB-1", "BILLDATE": "20261015", "BILLCREDITPERIOD": "15 Days", "OPENINGBALANCE": "-5000.00",
                             "BILLTYPE": "New Ref", "ISADVANCE": "No", "BILLID": "1"}]';
begin
  if p_variant is null or p_variant not in ('base', 'a1', 'a2', 'a3', 'a4', 'a5', 'a3′', 'b', 'c', 'd1', 'd2', 'd3',
      'e1', 'e2', 'e3', 'h', 'h′', 'v1', 'v2', 'v3', 'v4', 'v5', 'v6', 'v7', 'v8', 'v8x', 'v9', 'f', 'g',
      'o1', 'o2', 'o3', 'o4', 'o5', 'o6', 'o7a', 'o7b', 'o7c', 'o7d', 'o7e', 'o8', 'o9', 'o10', 'r1', 'r2', 'r3', 'r4', 'r5',
      'p1a', 'p1b', 'p1c', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'p9', 'p10', 'p11', 'pt') then
    raise exception using errcode = '22023',
      message = format('stub_admin.load_f: unknown variant %s', coalesce(quote_literal(p_variant), 'NULL'));
  end if;

  delete from public.tally_companies where id = c_company;   -- masters, vouchers (and their lines), sync_runs cascade

  insert into public.tally_companies (id, connection_id, user_id, name, tally_guid, books_from, last_master_alter_id,
      last_voucher_alter_id, last_synced_at, last_status, last_error, created_at, updated_at, needs_full_resync)
  values (c_company, c_conn, c_user, 'Fixture F Traders (stub)', 'stub-guid-f', date '2026-04-01', 5050, 6026,
          c_synced, 'success', null, timestamptz '2026-11-01 09:00:00+05:30', c_synced, false);

  -- masters --------------------------------------------------------------------------------------------------------
  insert into public.tally_masters (id, company_id, user_id, master_type, guid, name, parent, alter_id, is_deleted,
      data, synced_at)
  select md5('F:m:' || m.guid)::uuid, c_company, c_user, m.mt, m.guid, m.name, m.parent, 5000 + m.ord, false,
         m.data::jsonb, c_synced + m.ord * interval '1 second'
  from (values
    -- predefined groups (name = reserved name), one renamed (Customers (F) = Sundry Debtors)
    (1, 'group', 'f-grp-01', 'Current Assets', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Current Assets", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No"}'),
    (2, 'group', 'f-grp-02', 'Current Liabilities', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Current Liabilities", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "No"}'),
    (3, 'group', 'f-grp-03', 'Customers (F)', 'Current Assets', '{"PARENT": "Current Assets", "@RESERVEDNAME": "Sundry Debtors", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No"}'),
    (4, 'group', 'f-grp-04', 'Sundry Creditors', 'Current Liabilities', '{"PARENT": "Current Liabilities", "@RESERVEDNAME": "Sundry Creditors", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "No"}'),
    (5, 'group', 'f-grp-05', 'Sales Accounts', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Sales Accounts", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "Yes"}'),
    (6, 'group', 'f-grp-06', 'Purchase Accounts', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Purchase Accounts", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "Yes"}'),
    (7, 'group', 'f-grp-07', 'Bank Accounts', 'Current Assets', '{"PARENT": "Current Assets", "@RESERVEDNAME": "Bank Accounts", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No"}'),
    (8, 'group', 'f-grp-08', 'Cash-in-Hand', 'Current Assets', '{"PARENT": "Current Assets", "@RESERVEDNAME": "Cash-in-Hand", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No"}'),
    (9, 'group', 'f-grp-09', 'Indirect Expenses', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Indirect Expenses", "ISDEEMEDPOSITIVE": "Yes", "AFFECTSSTOCK": "No"}'),
    (10, 'group', 'f-grp-10', 'Capital Account', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Capital Account", "ISDEEMEDPOSITIVE": "No", "AFFECTSSTOCK": "No"}'),
    -- custom groups: the 4-deep customer chain, then the unclassifiable ones (no ledger in base)
    (11, 'group', 'f-grp-11', 'Retail Customers (F)', 'Customers (F)', '{"PARENT": "Customers (F)", "@RESERVEDNAME": "", "ISDEEMEDPOSITIVE": "Yes"}'),
    (12, 'group', 'f-grp-12', 'Walk-in Retail (F)', 'Retail Customers (F)', '{"PARENT": "Retail Customers (F)", "@RESERVEDNAME": ""}'),
    (13, 'group', 'f-grp-13', 'Loop A (F)', 'Loop B (F)', '{"PARENT": "Loop B (F)", "@RESERVEDNAME": ""}'),
    (14, 'group', 'f-grp-14', 'Loop B (F)', 'Loop A (F)', '{"PARENT": "Loop A (F)", "@RESERVEDNAME": ""}'),
    (15, 'group', 'f-grp-15', 'Orphan Group (F)', 'Vanished Group (F)', '{"PARENT": "Vanished Group (F)", "@RESERVEDNAME": ""}'),
    (16, 'group', 'f-grp-16', 'Odd Reserved (F)', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": "Imaginary Accounts"}'),
    (17, 'group', 'f-grp-17', 'Top Custom (F)', 'Primary', '{"PARENT": "Primary", "@RESERVEDNAME": ""}'),
    (18, 'group', 'f-grp-18', 'Twin Group (F)', 'Indirect Expenses', '{"PARENT": "Indirect Expenses", "@RESERVEDNAME": ""}'),
    (19, 'group', 'f-grp-19', 'Twin Group (F)', 'Indirect Expenses', '{"PARENT": "Indirect Expenses", "@RESERVEDNAME": ""}'),
    -- ledgers (balances in all three forms: string, {"#text"}, JSON number; Rent's opening and Bharat's closing absent)
    (21, 'ledger', 'f-led-01', 'Sales (F)', 'Sales Accounts', '{"PARENT": "Sales Accounts", "OPENINGBALANCE": "0", "CLOSINGBALANCE": "24000.00", "ISBILLWISEON": "No"}'),
    (22, 'ledger', 'f-led-02', 'Purchase (F)', 'Purchase Accounts', '{"PARENT": "Purchase Accounts", "OPENINGBALANCE": {"#text": "0"}, "CLOSINGBALANCE": {"#text": "-18000.00"}, "ISBILLWISEON": "No"}'),
    (23, 'ledger', 'f-led-03', 'Bank (F)', 'Bank Accounts', '{"PARENT": "Bank Accounts", "OPENINGBALANCE": -100000, "CLOSINGBALANCE": -113000, "ISBILLWISEON": "No"}'),
    (24, 'ledger', 'f-led-04', 'Cash (F)', 'Cash-in-Hand', '{"PARENT": "Cash-in-Hand", "OPENINGBALANCE": "-10000.00", "CLOSINGBALANCE": {"#text": "-10500.00"}, "ISBILLWISEON": "No"}'),
    (25, 'ledger', 'f-led-05', 'Rent (F)', 'Indirect Expenses', '{"PARENT": "Indirect Expenses", "CLOSINGBALANCE": "-3000.00", "ISBILLWISEON": "No"}'),
    (26, 'ledger', 'f-led-06', 'Capital (F)', 'Capital Account', '{"PARENT": "Capital Account", "OPENINGBALANCE": 115000, "CLOSINGBALANCE": "118000.00", "ISBILLWISEON": "No"}'),
    (27, 'ledger', 'f-led-07', 'Asha Traders (F)', 'Walk-in Retail (F)', '{"PARENT": "Walk-in Retail (F)", "OPENINGBALANCE": "0", "CLOSINGBALANCE": {"#text": "-3000.00"}, "ISBILLWISEON": "Yes", "BILLCREDITPERIOD": "30 Days"}'),
    (28, 'ledger', 'f-led-08', 'Bharat Stores (F)', 'Customers (F)', '{"PARENT": "Customers (F)", "OPENINGBALANCE": 0, "ISBILLWISEON": "Yes"}'),
    (29, 'ledger', 'f-led-09', 'Chand Supplies (F)', 'Sundry Creditors', '{"PARENT": "Sundry Creditors", "OPENINGBALANCE": "0", "CLOSINGBALANCE": 13000, "ISBILLWISEON": "Yes", "BILLCREDITPERIOD": "45 Days"}'),
    (30, 'ledger', 'f-led-10', 'Dev Kirana (F)', 'Customers (F)', '{"PARENT": "Customers (F)", "OPENINGBALANCE": {"#text": "-5000.00"}, "CLOSINGBALANCE": "-7500.00", "ISBILLWISEON": "No"}'),
    -- stock items and unit (03b)
    (31, 'stock_item', 'f-itm-01', 'Widget (F)', 'Primary', '{"PARENT": "Primary", "BASEUNITS": "Nos", "OPENINGBALANCE": "5 Nos", "OPENINGRATE": "1800.00/Nos", "OPENINGVALUE": "-9000.00", "CLOSINGBALANCE": "9 Nos", "CLOSINGVALUE": "-17357.14", "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price"}'),
    (32, 'stock_item', 'f-itm-02', 'Gadget (F)', 'Primary', '{"PARENT": "Primary", "BASEUNITS": "Nos", "OPENINGBALANCE": "0 Nos", "CLOSINGBALANCE": "4 Nos", "CLOSINGVALUE": {"#text": "-2800.00"}, "COSTINGMETHOD": "Avg. Cost", "VALUATIONMETHOD": "Avg. Price"}'),
    (33, 'unit', 'f-unt-01', 'Nos', null, '{"PARENT": ""}'),
    -- voucher types: predefined (parent = self), the 2-deep custom chain, and two broken ones (unused)
    (41, 'voucher_type', 'f-vty-01', 'Sales', 'Sales', '{"PARENT": "Sales"}'),
    (42, 'voucher_type', 'f-vty-02', 'Purchase', 'Purchase', '{"PARENT": "Purchase"}'),
    (43, 'voucher_type', 'f-vty-03', 'Receipt', 'Receipt', '{"PARENT": "Receipt"}'),
    (44, 'voucher_type', 'f-vty-04', 'Payment', 'Payment', '{"PARENT": "Payment"}'),
    (45, 'voucher_type', 'f-vty-05', 'Contra', 'Contra', '{"PARENT": "Contra"}'),
    (46, 'voucher_type', 'f-vty-06', 'Journal', 'Journal', '{"PARENT": "Journal"}'),
    (47, 'voucher_type', 'f-vty-07', 'Credit Note', 'Credit Note', '{"PARENT": "Credit Note"}'),
    (48, 'voucher_type', 'f-vty-08', 'Debit Note', 'Debit Note', '{"PARENT": "Debit Note"}'),
    (49, 'voucher_type', 'f-vty-09', 'Sales Order', 'Sales Order', '{"PARENT": "Sales Order"}'),
    (50, 'voucher_type', 'f-vty-10', 'Memorandum', 'Memorandum', '{"PARENT": "Memorandum"}'),
    (51, 'voucher_type', 'f-vty-11', 'Reversing Journal', 'Reversing Journal', '{"PARENT": "Reversing Journal"}'),
    (52, 'voucher_type', 'f-vty-12', 'Delivery Note', 'Delivery Note', '{"PARENT": "Delivery Note"}'),
    (53, 'voucher_type', 'f-vty-13', 'Receipt Note', 'Receipt Note', '{"PARENT": "Receipt Note"}'),
    (54, 'voucher_type', 'f-vty-14', 'Stock Journal', 'Stock Journal', '{"PARENT": "Stock Journal"}'),
    (55, 'voucher_type', 'f-vty-15', 'Retail Sale (F)', 'Sales', '{"PARENT": "Sales", "NUMBERINGSTYLE": "Manual"}'),
    (56, 'voucher_type', 'f-vty-16', 'Counter Sale (F)', 'Retail Sale (F)', '{"PARENT": "Retail Sale (F)", "NUMBERINGSTYLE": "Manual"}'),
    (57, 'voucher_type', 'f-vty-17', 'Loop Type (F)', 'Loop Type (F)', '{"PARENT": "Loop Type (F)"}'),
    (58, 'voucher_type', 'f-vty-18', 'Lost Type (F)', 'Gone Type (F)', '{"PARENT": "Gone Type (F)"}')
  ) m(ord, mt, guid, name, parent, data);

  -- vouchers (k = V-number; voucher amount = gross, positive; BASEVOUCHERTYPE = the base type) ----------------------
  insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger,
      amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
  select ('5e000006-0000-4000-8000-' || lpad(v.k::text, 12, '0'))::uuid, c_company, c_user,
         'f-vch-' || lpad(v.k::text, 3, '0'), v.vt, 'F/' || v.k, date '2026-11-30' + v.d, v.party, v.amount, null,
         6000 + v.k, v.cancelled, v.optional, v.deleted, jsonb_build_object('BASEVOUCHERTYPE', v.base),
         c_synced + v.k * interval '1 minute'
  from (values
    (1, 1, 'Sales', 'Sales', 'Asha Traders (F)', 10000.00, false, false, false),
    (2, 3, 'Sales', 'Sales', 'Asha Traders (F)', 10000.00, false, false, false),
    (3, 5, 'Receipt', 'Receipt', 'Asha Traders (F)', 12000.00, false, false, false),
    (4, 6, 'Receipt', 'Receipt', 'Bharat Stores (F)', 3000.00, false, false, false),
    (5, 8, 'Counter Sale (F)', 'Sales', 'Bharat Stores (F)', 5000.00, false, false, false),
    (6, 9, 'Receipt', 'Receipt', 'Bharat Stores (F)', 2000.00, false, false, false),
    (7, 10, 'Receipt', 'Receipt', 'Asha Traders (F)', 1500.00, false, false, false),
    (8, 11, 'Sales', 'Sales', 'Asha Traders (F)', 1000.00, false, false, false),
    (9, 12, 'Sales', 'Sales', 'Asha Traders (F)', 500.00, false, false, false),
    (10, 14, 'Credit Note', 'Credit Note', 'Asha Traders (F)', 5000.00, false, false, false),
    (11, 15, 'Debit Note', 'Debit Note', 'Chand Supplies (F)', 2000.00, false, false, false),
    (12, 2, 'Purchase', 'Purchase', 'Chand Supplies (F)', 20000.00, false, false, false),
    (13, 20, 'Payment', 'Payment', 'Chand Supplies (F)', 5000.00, false, false, false),
    (14, 16, 'Contra', 'Contra', null, 4000.00, false, false, false),
    (15, 31, 'Journal', 'Journal', null, 3000.00, false, false, false),
    (16, 22, 'Sales', 'Sales', 'Dev Kirana (F)', 2500.00, false, false, false),
    (17, 23, 'Sales', 'Sales', 'Asha Traders (F)', 700.00, false, true, false),
    (18, 23, 'Sales', 'Sales', 'Asha Traders (F)', 900.00, true, false, false),
    (19, 23, 'Sales', 'Sales', 'Bharat Stores (F)', 1100.00, false, false, true),
    (20, 23, 'Sales Order', 'Sales Order', 'Dev Kirana (F)', 1300.00, false, false, false),
    (21, 23, 'Memorandum', 'Memorandum', null, 400.00, false, false, false),
    (22, 23, 'Reversing Journal', 'Reversing Journal', null, 600.00, false, false, false),
    (23, 18, 'Delivery Note', 'Delivery Note', 'Bharat Stores (F)', 1200.00, false, false, false),
    (24, 17, 'Receipt Note', 'Receipt Note', 'Chand Supplies (F)', 2100.00, false, false, false),
    (25, 19, 'Stock Journal', 'Stock Journal', null, 2000.00, false, false, false)
  ) v(k, d, vt, base, party, amount, cancelled, optional, deleted);

  -- ledger lines (is_debit = amount < 0; allocation AMOUNTs mostly strings, V6 {"#text"}, V13 a JSON number;
  -- V4's allocation is a non-array object, which 02 wraps in an array) ---------------------------------------------
  insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
      bill_allocations, cost_allocations, company_id)
  select ('5e000006-0000-4000-8000-' || lpad(l.k::text, 12, '0'))::uuid, c_user, l.line_no, l.ledger, l.amount,
         l.amount < 0, l.bills::jsonb, null, c_company
  from (values
    (1, 1, 'Asha Traders (F)', -10000.00, '[{"BILLTYPE": "New Ref", "NAME": "F-101", "AMOUNT": "-10000.00", "BILLDATE": "20261201", "BILLCREDITPERIOD": "15 Days"}]'),
    (1, 2, 'Sales (F)', 10000.00, null),
    (2, 1, 'Asha Traders (F)', -10000.00, '[{"BILLTYPE": "New Ref", "NAME": "F-102", "AMOUNT": "-10000.00", "BILLDATE": "20261203"}]'),
    (2, 2, 'Sales (F)', 10000.00, null),
    (3, 1, 'Bank (F)', -12000.00, null),
    (3, 2, 'Asha Traders (F)', 12000.00, '[{"BILLTYPE": "Agst Ref", "NAME": "F-101", "AMOUNT": "10000.00"}, {"BILLTYPE": "Agst Ref", "NAME": "F-102", "AMOUNT": "2000.00"}]'),
    (4, 1, 'Cash (F)', -3000.00, null),
    (4, 2, 'Bharat Stores (F)', 3000.00, '{"BILLTYPE": "Agst Ref", "NAME": "F-101", "AMOUNT": "3000.00"}'),
    (5, 1, 'Bharat Stores (F)', -5000.00, '[{"BILLTYPE": "New Ref", "NAME": "F-101", "AMOUNT": "-5000.00", "BILLDATE": "20261208"}]'),
    (5, 2, 'Sales (F)', 5000.00, null),
    (6, 1, 'Bank (F)', -2000.00, null),
    (6, 2, 'Bharat Stores (F)', 2000.00, '[{"BILLTYPE": "Advance", "NAME": "ADV-1", "AMOUNT": {"#text": "2000.00"}}]'),
    (7, 1, 'Cash (F)', -1500.00, null),
    (7, 2, 'Asha Traders (F)', 1500.00, '[{"BILLTYPE": "On Account", "AMOUNT": "1000.00"}, {"BILLTYPE": "On Account", "NAME": "OA-1", "AMOUNT": "500.00"}]'),
    (8, 1, 'Asha Traders (F)', -1000.00, '[{"BILLTYPE": "New Ref", "NAME": "F-103", "AMOUNT": "-1000.00", "BILLDATE": "20261211", "BILLCREDITPERIOD": "10 Days"}]'),
    (8, 2, 'Sales (F)', 1000.00, null),
    (9, 1, 'Asha Traders (F)', -500.00, '[{"BILLTYPE": "New Ref", "NAME": "F-103", "AMOUNT": "-500.00", "BILLDATE": "20261212", "BILLCREDITPERIOD": "10 Days"}]'),
    (9, 2, 'Sales (F)', 500.00, null),
    (10, 1, 'Sales (F)', -5000.00, null),
    (10, 2, 'Asha Traders (F)', 5000.00, '[{"BILLTYPE": "Agst Ref", "NAME": "F-102", "AMOUNT": "5000.00"}]'),
    (11, 1, 'Chand Supplies (F)', -2000.00, '[{"BILLTYPE": "Agst Ref", "NAME": "P-501", "AMOUNT": "-2000.00"}]'),
    (11, 2, 'Purchase (F)', 2000.00, null),
    (12, 1, 'Purchase (F)', -20000.00, null),
    (12, 2, 'Chand Supplies (F)', 20000.00, '[{"BILLTYPE": "New Ref", "NAME": "P-501", "AMOUNT": "20000.00"}]'),
    (13, 1, 'Chand Supplies (F)', -5000.00, '[{"BILLTYPE": "Agst Ref", "NAME": "P-501", "AMOUNT": -5000}]'),
    (13, 2, 'Bank (F)', 5000.00, null),
    (14, 1, 'Bank (F)', -4000.00, null),
    (14, 2, 'Cash (F)', 4000.00, null),
    (15, 1, 'Rent (F)', -3000.00, null),
    (15, 2, 'Capital (F)', 3000.00, null),
    (16, 1, 'Dev Kirana (F)', -2500.00, null),
    (16, 2, 'Sales (F)', 2500.00, null),
    -- V17–V22: lines that must not count (optional, cancelled, deleted, order, memorandum, reversing journal)
    (17, 1, 'Asha Traders (F)', -700.00, '[{"BILLTYPE": "New Ref", "NAME": "F-117", "AMOUNT": "-700.00", "BILLDATE": "20261223"}]'),
    (17, 2, 'Sales (F)', 700.00, null),
    (18, 1, 'Asha Traders (F)', -900.00, '[{"BILLTYPE": "New Ref", "NAME": "F-118", "AMOUNT": "-900.00", "BILLDATE": "20261223"}]'),
    (18, 2, 'Sales (F)', 900.00, null),
    (19, 1, 'Bharat Stores (F)', -1100.00, null),
    (19, 2, 'Sales (F)', 1100.00, null),
    (20, 1, 'Dev Kirana (F)', -1300.00, null),
    (20, 2, 'Sales (F)', 1300.00, null),
    (21, 1, 'Rent (F)', -400.00, null),
    (21, 2, 'Cash (F)', 400.00, null),
    (22, 1, 'Rent (F)', -600.00, null),
    (22, 2, 'Capital (F)', 600.00, null),
    -- V23, V24: delivery and receipt notes do not post
    (23, 1, 'Bharat Stores (F)', -1200.00, null),
    (23, 2, 'Sales (F)', 1200.00, null),
    (24, 1, 'Purchase (F)', -2100.00, null),
    (24, 2, 'Chand Supplies (F)', 2100.00, null)
  ) l(k, line_no, ledger, amount, bills)
  order by l.k, l.line_no;

  -- inventory lines (quantity = |qty|; direction from the amount's sign) -------------------------------------------
  insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate,
      amount, godown, batch_allocations, company_id)
  select ('5e000006-0000-4000-8000-' || lpad(i.k::text, 12, '0'))::uuid, c_user, i.line_no, i.item, i.qty, 'Nos',
         i.rate, i.amount, 'Main Store (F)', null, c_company
  from (values
    (1, 1, 'Widget (F)', 2, 5000, 10000),
    (2, 1, 'Widget (F)', 2, 5000, 10000),
    (5, 1, 'Widget (F)', 1, 5000, 5000),
    (10, 1, 'Widget (F)', 1, 5000, -5000),
    (11, 1, 'Widget (F)', 1, 2000, 2000),
    (12, 1, 'Widget (F)', 10, 2000, -20000),
    (23, 1, 'Gadget (F)', 1, 1200, 1200),
    (24, 1, 'Gadget (F)', 3, 700, -2100),
    (25, 1, 'Widget (F)', 1, 2000, 2000),
    (25, 2, 'Gadget (F)', 2, 1000, -2000)
  ) i(k, line_no, item, qty, rate, amount)
  order by i.k, i.line_no;

  -- the one successful sync run (relative, so the Tally sync time is recent) ----------------------------------------
  insert into public.sync_runs (id, company_id, connection_id, user_id, trigger, status, started_at, finished_at,
      counts, error)
  values (md5('F:run:1')::uuid, c_company, c_conn, c_user, 'auto', 'success', t0 - interval '1 hour 5 minutes',
          t0 - interval '1 hour', '{"masters": 50, "vouchers": 25}', null);

  -- exactly one variant ---------------------------------------------------------------------------------------------
  case p_variant
    when 'base' then null;
    when 'a1' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"24000.01"') where company_id = c_company and guid = 'f-led-01';
    when 'a2' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"-17999.99"') where company_id = c_company and guid = 'f-led-02';
    when 'a3' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"-7499.99"') where company_id = c_company and guid = 'f-led-10';
    when 'a4' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"-112999.99"') where company_id = c_company and guid = 'f-led-03';
    when 'a5' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"-2999.99"') where company_id = c_company and guid = 'f-led-05';
    when 'a3′' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"-2999.99"') where company_id = c_company and guid = 'f-led-07';
    when 'b' then
      update public.tally_voucher_ledger_entries set bill_allocations = jsonb_set(bill_allocations, '{0,AMOUNT}', '"-9000.00"')
       where voucher_id = '5e000006-0000-4000-8000-000000000001' and line_no = 1;
    when 'c' then
      update public.tally_voucher_ledger_entries set ledger_name = 'Missing Ledger (F)'
       where voucher_id = '5e000006-0000-4000-8000-000000000015' and line_no = 2;
    when 'd1' then
      update public.tally_masters set parent = 'Loop A (F)', data = jsonb_set(data, '{PARENT}', '"Loop A (F)"') where company_id = c_company and guid = 'f-led-05';
    when 'd2' then
      update public.tally_masters set parent = 'Orphan Group (F)', data = jsonb_set(data, '{PARENT}', '"Orphan Group (F)"') where company_id = c_company and guid = 'f-led-05';
    when 'd3' then
      update public.tally_masters set parent = 'Odd Reserved (F)', data = jsonb_set(data, '{PARENT}', '"Odd Reserved (F)"') where company_id = c_company and guid = 'f-led-05';
    when 'e1' then
      update public.tally_vouchers set voucher_type = 'Mystery Type (F)', data = data - 'BASEVOUCHERTYPE'
       where id = '5e000006-0000-4000-8000-000000000014';
    when 'e2' then
      update public.tally_vouchers set voucher_type = 'Mystery Type (F)', data = data - 'BASEVOUCHERTYPE'
       where id = '5e000006-0000-4000-8000-000000000005';
    when 'e3' then
      update public.tally_vouchers set data = jsonb_set(data, '{BASEVOUCHERTYPE}', '"Purchase"')
       where id = '5e000006-0000-4000-8000-000000000005';
    when 'h' then
      update public.tally_masters set data = jsonb_set(data, '{OPENINGBALANCE}', '"1,000.00"') where company_id = c_company and guid = 'f-led-05';
    when 'h′' then
      update public.tally_masters set data = jsonb_set(data, '{OPENINGBALANCE}', '"1,000.00"') where company_id = c_company and guid = 'f-led-07';
    when 'v1' then
      update public.tally_masters set data = data || '{"OPENINGBALANCE": "-1000.00", "CLOSINGBALANCE": "-1000.00"}'::jsonb
       where company_id = c_company and guid = 'f-led-08';
    when 'v2' then
      update public.tally_voucher_ledger_entries set bill_allocations = jsonb_set(bill_allocations, '{NAME}', '"F-999"')
       where voucher_id = '5e000006-0000-4000-8000-000000000004' and line_no = 2;
    when 'v3' then
      update public.tally_masters set data = jsonb_set(data, '{BASEUNITS}', '"Box of 10 Nos"') where company_id = c_company and guid = 'f-itm-02';
    when 'v4' then
      update public.tally_masters set data = jsonb_set(data, '{COSTINGMETHOD}', '"FIFO"') where company_id = c_company and guid = 'f-itm-01';
    when 'v5' then
      insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger,
          amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
      values ('5e000006-0000-4000-8000-000000000026', c_company, c_user, 'f-vch-026', 'Physical Stock', 'F/26',
              date '2026-12-21', null, null, null, 6026, false, false, false, '{"BASEVOUCHERTYPE": "Physical Stock"}',
              c_synced + 26 * interval '1 minute');
      insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate,
          amount, godown, batch_allocations, company_id)
      values ('5e000006-0000-4000-8000-000000000026', c_user, 1, 'Widget (F)', 9, 'Nos', null, null, 'Main Store (F)',
              null, c_company);
    when 'v6' then
      insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate,
          amount, godown, batch_allocations, company_id)
      values ('5e000006-0000-4000-8000-000000000003', c_user, 1, 'Widget (F)', 1, 'Nos', 2000, 2000, 'Main Store (F)',
              null, c_company);
    when 'v7' then
      update public.tally_voucher_inventory_entries set stock_item = 'Ghost Item (F)'
       where voucher_id = '5e000006-0000-4000-8000-000000000023' and line_no = 1;
    when 'v8' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGVALUE}', '"-17458.43"') where company_id = c_company and guid = 'f-itm-01';
    when 'v8x' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGVALUE}', '"-17458.44"') where company_id = c_company and guid = 'f-itm-01';
    when 'v9' then
      update public.tally_voucher_ledger_entries set bill_allocations = jsonb_set(bill_allocations, '{0,AMOUNT}', '"1,000.00"')
       where voucher_id = '5e000006-0000-4000-8000-000000000007' and line_no = 2;
    when 'f' then
      update public.tally_voucher_inventory_entries set amount = 0
       where voucher_id = '5e000006-0000-4000-8000-000000000024' and line_no = 1;
    when 'g' then
      update public.tally_masters set data = jsonb_set(data, '{CLOSINGBALANCE}', '"10 Nos"') where company_id = c_company and guid = 'f-itm-01';
    when 'o1', 'o2', 'o3', 'o4', 'o5', 'o6', 'o7a', 'o7b', 'o7c', 'o7d', 'o7e', 'o8', 'o9', 'o10', 'r1', 'r2', 'r3', 'r4', 'r5',
         'p1a', 'p1b', 'p1c', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'p9', 'p10', 'p11', 'pt' then
      null;   -- 03c variants: applied by the blocks below (shared parts named once)
  end case;

  -- 03c opening bills (oracle "03c opening bills" in the header) ---------------------------------------------------
  -- Asha's openings as o1: opening -7,000 = OB-1 -5,000 + OB-2 -2,000 (+ a placeholder); closing -10,000.
  if p_variant in ('o1', 'o2', 'o3', 'o9') then
    update public.tally_masters set data = data || jsonb_build_object('OPENINGBALANCE', '-7000.00', 'CLOSINGBALANCE', '-10000.00',
        'BILLALLOCATIONS.LIST', c_ob1 || jsonb_build_array(
          '{"NAME": {"#text": "OB-2"}, "BILLDATE": {"#text": "20261110"}, "OPENINGBALANCE": {"#text": "-2000.00"}, "BILLTYPE": "New Ref"}'::jsonb,
          '{"NAME": "", "OPENINGBALANCE": "0", "BILLTYPE": "New Ref"}'::jsonb))
     where company_id = c_company and guid = 'f-led-07';
  end if;
  -- o2 / o3: V27 Receipt 21 Dec, Bank -3,000; Asha +3,000 Agst Ref OB-1 (o3: OB-9, not in the list).
  if p_variant in ('o2', 'o3') then
    update public.tally_masters set data = data || '{"CLOSINGBALANCE": "-7000.00"}'::jsonb where company_id = c_company and guid = 'f-led-07';
    update public.tally_masters set data = data || '{"CLOSINGBALANCE": -116000}'::jsonb where company_id = c_company and guid = 'f-led-03';
    insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger,
        amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
    values ('5e000006-0000-4000-8000-000000000027', c_company, c_user, 'f-vch-027', 'Receipt', 'F/27', date '2026-12-21',
            'Asha Traders (F)', 3000.00, null, 6027, false, false, false, '{"BASEVOUCHERTYPE": "Receipt"}',
            c_synced + 27 * interval '1 minute');
    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
        bill_allocations, cost_allocations, company_id)
    values ('5e000006-0000-4000-8000-000000000027', c_user, 1, 'Bank (F)', -3000.00, true, null, null, c_company),
           ('5e000006-0000-4000-8000-000000000027', c_user, 2, 'Asha Traders (F)', 3000.00, false,
            jsonb_build_array(jsonb_build_object('BILLTYPE', 'Agst Ref', 'NAME', case p_variant when 'o2' then 'OB-1' else 'OB-9' end,
                                                 'AMOUNT', '3000.00')), null, c_company);
  end if;
  -- o4: Bharat opening -2,500 = OB-B1 -2,000 (New Ref) + On Account -1,000 + OB-ADV +500 (advance by ISADVANCE).
  if p_variant = 'o4' then
    update public.tally_masters set data = data || '{"OPENINGBALANCE": "-2500.00", "CLOSINGBALANCE": "-2500.00", "BILLALLOCATIONS.LIST": [
        {"NAME": "OB-B1", "BILLDATE": "20261101", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref", "ISADVANCE": "No"},
        {"BILLTYPE": "On Account", "OPENINGBALANCE": "-1000.00"},
        {"NAME": "OB-ADV", "BILLDATE": "20261120", "OPENINGBALANCE": "500.00", "ISADVANCE": "Yes"}]}'::jsonb
     where company_id = c_company and guid = 'f-led-08';
  end if;
  -- o5: Chand opening 8,000 but only OP-1 5,000 listed (an unlisted left-over of 3,000), as a lone object (not an array).
  if p_variant = 'o5' then
    update public.tally_masters set data = data || '{"OPENINGBALANCE": "8000.00", "CLOSINGBALANCE": "21000.00", "BILLALLOCATIONS.LIST":
        {"NAME": "OP-1", "BILLDATE": "20261001", "OPENINGBALANCE": "5000.00", "BILLTYPE": "New Ref"}}'::jsonb
     where company_id = c_company and guid = 'f-led-09';
  end if;
  -- o6, o7a-o7e, o8: Asha [OB-1, OB-2] with one fault (or o8's late date) on OB-2.
  if p_variant in ('o6', 'o7a', 'o7b', 'o7c', 'o7d', 'o7e', 'o8') then
    update public.tally_masters set data = data || jsonb_build_object('OPENINGBALANCE', '-7000.00', 'CLOSINGBALANCE', '-10000.00',
        'BILLALLOCATIONS.LIST', c_ob1 || jsonb_build_array(case p_variant
          when 'o6'  then '{"NAME": "OB-2", "BILLDATE": "20261110", "OPENINGBALANCE": "-2,000.00", "BILLTYPE": "New Ref"}'::jsonb
          when 'o7a' then '{"BILLDATE": "20261110", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref"}'::jsonb
          when 'o7b' then '{"NAME": "OB-2", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref"}'::jsonb
          when 'o7c' then '{"NAME": "OB-2", "BILLDATE": "20261131", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref"}'::jsonb
          when 'o7d' then '{"NAME": "OB-2", "BILLDATE": "20261110", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "Mystery Ref"}'::jsonb
          when 'o7e' then '{"NAME": "OB-2", "BILLDATE": "20261110", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref", "ISADVANCE": "Yes"}'::jsonb
          when 'o8'  then '{"NAME": "OB-2", "BILLDATE": "20261205", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref"}'::jsonb end))
     where company_id = c_company and guid = 'f-led-07';
  end if;
  -- o10 (A2): Asha's opening bill reuses the name F-101 of V1's later New Ref (another date).
  if p_variant = 'o10' then
    update public.tally_masters set data = data || '{"OPENINGBALANCE": "-2000.00", "CLOSINGBALANCE": "-5000.00", "BILLALLOCATIONS.LIST": [
        {"NAME": "F-101", "BILLDATE": "20261020", "BILLCREDITPERIOD": "15 Days", "OPENINGBALANCE": "-2000.00", "BILLTYPE": "New Ref"}]}'::jsonb
     where company_id = c_company and guid = 'f-led-07';
  end if;
  -- o9, r1-r4: V27 Sales, Bharat -800 (r2: dated 6 Dec; r3: with a partial New Ref F-201 -500); Sales +800.
  if p_variant in ('o9', 'r1', 'r2', 'r3', 'r4') then
    update public.tally_masters set data = data || '{"CLOSINGBALANCE": "24800.00"}'::jsonb where company_id = c_company and guid = 'f-led-01';
    update public.tally_masters set data = data || jsonb_build_object('CLOSINGBALANCE', case p_variant when 'r4' then '-1800.00' else '-800.00' end)
     where company_id = c_company and guid = 'f-led-08';
    insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger,
        amount, narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
    values ('5e000006-0000-4000-8000-000000000027', c_company, c_user, 'f-vch-027', 'Sales', 'F/27',
            case p_variant when 'r2' then date '2026-12-06' else date '2026-12-02' end,
            'Bharat Stores (F)', 800.00, null, 6027, false, false, false, '{"BASEVOUCHERTYPE": "Sales"}',
            c_synced + 27 * interval '1 minute');
    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
        bill_allocations, cost_allocations, company_id)
    values ('5e000006-0000-4000-8000-000000000027', c_user, 1, 'Bharat Stores (F)', -800.00, true,
            case p_variant when 'r3' then '[{"BILLTYPE": "New Ref", "NAME": "F-201", "AMOUNT": "-500.00", "BILLDATE": "20261202"}]'::jsonb end,
            null, c_company),
           ('5e000006-0000-4000-8000-000000000027', c_user, 2, 'Sales (F)', 800.00, false, null, null, c_company);
  end if;
  -- r3: Dev Kirana becomes bill-wise with no bill details anywhere (opening 0, closing = its V16 line).
  if p_variant = 'r3' then
    update public.tally_masters set data = data || '{"ISBILLWISEON": "Yes", "OPENINGBALANCE": "0", "CLOSINGBALANCE": "-2500.00"}'::jsonb
     where company_id = c_company and guid = 'f-led-10';
  end if;
  -- r4: Bharat has an opening element (D2: openings count as bill details).
  if p_variant = 'r4' then
    update public.tally_masters set data = data || '{"OPENINGBALANCE": "-1000.00", "BILLALLOCATIONS.LIST": [
        {"NAME": "OB-B9", "BILLDATE": "20261101", "OPENINGBALANCE": "-1000.00", "BILLTYPE": "New Ref"}]}'::jsonb
     where company_id = c_company and guid = 'f-led-08';
  end if;
  -- r5: V3's Asha line (the 5 Dec receipt) loses its bill details.
  if p_variant = 'r5' then
    update public.tally_voucher_ledger_entries set bill_allocations = null
     where voucher_id = '5e000006-0000-4000-8000-000000000003' and line_no = 2;
  end if;
  -- (A1) p1a-p11, pt: one new ledger f-led-11 (p8: and f-led-12), opening and closing 25,000 unless named.
  if p_variant in ('p1a', 'p1b', 'p1c', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'p9', 'p10', 'p11', 'pt') then
    insert into public.tally_masters (id, company_id, user_id, master_type, guid, name, parent, alter_id, is_deleted,
        data, synced_at)
    select md5('F:m:' || x.guid)::uuid, c_company, c_user, 'ledger', x.guid, x.name, x.parent, 5000 + x.ord, false,
           x.data::jsonb, c_synced + x.ord * interval '1 second'
      from (values
        (34, 'f-led-11',
         case p_variant when 'p4' then 'Profit and Loss A/c' when 'p5' then 'Profit & Loss A/c ' when 'p7' then 'Rent (P7)'
                        when 'pt' then 'Retained Profit (F)' else 'Profit & Loss A/c' end,
         case p_variant when 'p1b' then '' when 'p1c' then 'Primary' when 'p6' then 'Vanished Group (F)'
                        when 'p9' then 'Capital Account' when 'p11' then 'Capital Account' when 'pt' then 'Capital Account' end,
         case p_variant
           when 'p1b' then '{"PARENT": "", "OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}'
           when 'p1c' then '{"PARENT": "Primary", "OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}'
           when 'p2'  then '{"OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "26000.00", "ISBILLWISEON": "No"}'
           when 'p3'  then '{"OPENINGBALANCE": "25000.00", "ISBILLWISEON": "No"}'
           when 'p6'  then '{"PARENT": "Vanished Group (F)", "OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}'
           when 'p9'  then '{"PARENT": "Capital Account", "OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}'
           when 'p10' then '{"OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "Not Available (F)", "ISBILLWISEON": "No"}'
           when 'p11' then '{"PARENT": "Capital Account", "OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "26000.00", "ISBILLWISEON": "No"}'
           when 'pt'  then '{"PARENT": "Capital Account", "OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}'
           else '{"OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}' end),
        (35, 'f-led-12', 'Profit & Loss A/c', null,
         '{"OPENINGBALANCE": "25000.00", "CLOSINGBALANCE": "25000.00", "ISBILLWISEON": "No"}')
      ) x(ord, guid, name, parent, data)
     where x.guid = 'f-led-11' or p_variant = 'p8';
  end if;
end
$fn$;

revoke all on function stub_admin.load_f(text) from public;
