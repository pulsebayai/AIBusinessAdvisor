-- One-change variants of Company M (fixtures/metrics/company-m.sql), 04a plan step 6, AC-5 to AC-8.
-- Tester-owned. Load after company-m.sql in the same transaction. Creates temp tables:
--   company_m_variant            (name, about, change_sql)   -- the SQL to apply on top of M, one variant at a time
--   company_m_variant_answer     (variant, as_of_date, code, subject_kind, subject_id, value, reason)
--   company_m_variant_comparison (variant, as_of_date, code, comparison_basis, comparison_value)
--   company_m_variant_gate       (variant, as_of_date, gate, state, reason, measures)   -- all 4 gates, every variant
-- Use: load M, load this file, `execute (select change_sql from company_m_variant where name = '<v>')`, then compare
-- against company_m_answer with the rows listed here replacing it (same key). A variant's rows are the only answers
-- that change, at the dates listed; every other answer of company_m_answer stays as it is. Gate variants (g1_* to g4_*)
-- assert calc_gates only; their metric values are not restated. Run each variant in its own savepoint or transaction.
-- The working is in comments; readings R1-R6 are in company-m.answers.sql. Unchanged-on-purpose rows are repeated
-- where they are the point of the variant (AC-5, AC-6).
-- Area variants change app.area_result; if calc_gates reads usability through app.area_status() with its default
-- now(), see the note in company-m.sql's header.

drop table if exists pg_temp.company_m_variant, pg_temp.company_m_variant_answer,
  pg_temp.company_m_variant_comparison, pg_temp.company_m_variant_gate;
create temp table company_m_variant (name text primary key, about text not null, change_sql text not null);
create temp table company_m_variant_answer (variant text not null, as_of_date date not null, code text not null,
  subject_kind text not null, subject_id text not null, value numeric, reason text,
  primary key (variant, as_of_date, code, subject_kind, subject_id));
create temp table company_m_variant_comparison (variant text not null, as_of_date date not null, code text not null,
  comparison_basis text not null, comparison_value numeric, primary key (variant, as_of_date, code));
create temp table company_m_variant_gate (variant text not null, as_of_date date not null, gate text not null,
  state text not null, reason text not null, measures jsonb not null, primary key (variant, as_of_date, gate));

-- Shorthand used in the SQL below: B = business b4a00000-...-04d, L = link 14a00000-...-04d, every new voucher is
-- number 51 (4a300000-...-051), its lines 4a400000-...-51L, ts = '2026-05-31 18:34:00+05:30'.
insert into company_m_variant (name, about, change_sql) values
-- ---------------------------------------------------------------------------------------------------------------
('no_cost_item',
 'An item with stock but no cost: 4 wall-mount kits come in on a stock journal on 15 May (not an inward kind for '
 'average cost), so the item has quantity 4 and no unit cost.',
 $v$
insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name,
  stock_group, base_unit, costing_method, costing_supported, opening_qty, opening_value, tally_closing_qty, tally_closing_value)
values ('4a200000-0000-4000-8000-000000000005', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-I-5', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Wall Mount Kit (M)', 'Electronics (M)', 'Nos',
  'Avg. Cost', true, 0, 0, 4, null);
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Stock Journal', 'Stock Journal', 'M-51',
  '2026-05-15', null, null, 2000, false, false, false, true);
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, item_name, item_id, movement_kind, quantity, value, unit, godown)
values ('4a700000-0000-4000-8000-000000000511', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:I1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', 1,
  '2026-05-15', 'Wall Mount Kit (M)', '4a200000-0000-4000-8000-000000000005', 'stock_journal', 4, 2000, 'Nos', 'Main Location');
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('negative_inward_value',
 'An item whose inward value is negative: on 15 May one soundbar goes back to Tara on a Rejections Out valued at '
 '35,000, more than the 30,000 it ever came in at (inward 5 units, -5,000).',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Rejections Out', 'Rejections Out', 'M-51',
  '2026-05-15', 'Tara Imports (M)', '4a100000-0000-4000-8000-000000000032', 35000, false, false, false, true);
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, item_name, item_id, movement_kind, quantity, value, unit, godown)
values ('4a700000-0000-4000-8000-000000000511', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:I1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', 1,
  '2026-05-15', 'Soundbar (M)', '4a200000-0000-4000-8000-000000000002', 'rejection_out', -1, -35000, 'Nos', 'Main Location');
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('stock_only_purchase',
 'AC-6: a purchase that only builds stock. 10 wall brackets (a new item) bought from Sigma on 20 May for 5,000 + GST, '
 'bill S-303 due 19 Jun; none sold.',
 $v$
insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name,
  stock_group, base_unit, costing_method, costing_supported, opening_qty, opening_value, tally_closing_qty, tally_closing_value)
values ('4a200000-0000-4000-8000-000000000006', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-I-6', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Wall Bracket (M)', 'Electronics (M)', 'Nos',
  'Avg. Cost', true, 0, 0, 10, 5000);
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Purchase', 'Purchase', 'M-51',
  '2026-05-20', 'Sigma Distributors (M)', '4a100000-0000-4000-8000-000000000031', 5900, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-20', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, x.cls, false
from (values (1, 'Sigma Distributors (M)', '4a100000-0000-4000-8000-000000000031',  5900.00, 'party'),
             (2, 'Purchases 18% (M)',      '4a100000-0000-4000-8000-000000000006', -5000.00, 'purchase'),
             (3, 'Input GST (M)',          '4a100000-0000-4000-8000-000000000008',  -900.00, 'tax')) x(ln, lname, lid, amount, cls);
insert into cdm.bill (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  party_ledger_id, bill_name, origin, bill_date, credit_days, due_date, due_date_origin, original_amount, open_amount)
values ('4a500000-0000-4000-8000-000000000019', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-L-S1:B:S-303', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
  '4a100000-0000-4000-8000-000000000031', 'S-303', 'new_ref', '2026-05-20', 30, '2026-06-19', 'bill', 5900, 5900);
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, voucher_line_id, party_ledger_id, bill_id, kind, bill_name, date, amount, alloc_no)
values ('4a600000-0000-4000-8000-000000005111', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:L1:A1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051',
  '4a400000-0000-4000-8000-000000000511', '4a100000-0000-4000-8000-000000000031', '4a500000-0000-4000-8000-000000000019',
  'new_ref', 'S-303', '2026-05-20', 5900, 1);
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, item_name, item_id, movement_kind, quantity, value, unit, godown)
values ('4a700000-0000-4000-8000-000000000511', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:I1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', 1,
  '2026-05-20', 'Wall Bracket (M)', '4a200000-0000-4000-8000-000000000006', 'purchase', 10, 5000, 'Nos', 'Main Location');
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('books_from_last_year',
 'AC-7 last_year: one journal on 1 Mar 2025 (drawings 1,000 against capital) moves the start of the books back, so '
 'a year earlier is covered and 31 Mar 2026''s 90-day windows are inside the books.',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Journal', 'Journal', 'M-51',
  '2025-03-01', null, null, 1000, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2025-03-01', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, 'other', false
from (values (1, 'Drawings (M)', '4a100000-0000-4000-8000-000000000013', -1000.00),
             (2, 'Capital (M)',  '4a100000-0000-4000-8000-000000000001',  1000.00)) x(ln, lname, lid, amount);
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('duplicate_pair',
 'AC-5 pair: one of the three identical 26 May electricity payments is deleted, leaving two.',
 $v$
delete from cdm.voucher where id = '4a300000-0000-4000-8000-000000000047';
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('g1_80pct',
 'G1 below 90%: bill B-4 loses its due date, so 8 of 10 credit-sale bills have one.',
 $v$
update cdm.bill set credit_days = null, due_date = null, due_date_origin = 'none'
 where id = '4a500000-0000-4000-8000-000000000008';
$v$),
('g1_untracked_at_10pct',
 'G1 untracked customers at exactly 10%: a 30 May journal moves 8,763 of debt from Arun (on account) to Eshan '
 '(no bill-wise): 11,713 of 117,130.',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Journal', 'Journal', 'M-51',
  '2026-05-30', 'Eshan Shop (M)', '4a100000-0000-4000-8000-000000000025', 8763, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-30', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, 'party', false
from (values (1, 'Eshan Shop (M)',  '4a100000-0000-4000-8000-000000000025', -8763.00),
             (2, 'Arun Stores (M)', '4a100000-0000-4000-8000-000000000021',  8763.00)) x(ln, lname, lid, amount);
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, voucher_line_id, party_ledger_id, bill_id, kind, bill_name, date, amount, alloc_no)
values ('4a600000-0000-4000-8000-000000005121', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:L2:A1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051',
  '4a400000-0000-4000-8000-000000000512', '4a100000-0000-4000-8000-000000000021', null, 'on_account', null, '2026-05-30', 8763, 1);
$v$),
('g1_untracked_over_10pct',
 'G1 untracked customers just over 10%: as g1_untracked_at_10pct with 8,764 (11,714 of 117,130 = 10.0009%).',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Journal', 'Journal', 'M-51',
  '2026-05-30', 'Eshan Shop (M)', '4a100000-0000-4000-8000-000000000025', 8764, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-30', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, 'party', false
from (values (1, 'Eshan Shop (M)',  '4a100000-0000-4000-8000-000000000025', -8764.00),
             (2, 'Arun Stores (M)', '4a100000-0000-4000-8000-000000000021',  8764.00)) x(ln, lname, lid, amount);
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, voucher_line_id, party_ledger_id, bill_id, kind, bill_name, date, amount, alloc_no)
values ('4a600000-0000-4000-8000-000000005121', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:L2:A1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051',
  '4a400000-0000-4000-8000-000000000512', '4a100000-0000-4000-8000-000000000021', null, 'on_account', null, '2026-05-30', 8764, 1);
$v$),
('g1_no_credit_sales',
 'G1 not applicable: no customer keeps bill-wise details, so there are no credit-sale bills.',
 $v$
update cdm.ledger set is_bill_wise = false
 where link_id = '14a00000-0000-4000-8000-00000000004d' and account_class = 'customer';
$v$),
('g1_bills_not_usable',
 'G1 fails because step 3''s bills area did not pass.',
 $v$
update app.area_result set passed = false, issue_count = 1
 where link_id = '14a00000-0000-4000-8000-00000000004d' and area = 'bills';
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('g2_at_10pct',
 'G2 at exactly 10%: one 29 May purchase from Sigma carries 4 more dated bills (S-401..S-404), so 1 of 10 supplier '
 'bills has no due date.',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Purchase', 'Purchase', 'M-51',
  '2026-05-29', 'Sigma Distributors (M)', '4a100000-0000-4000-8000-000000000031', 4720, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-29', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, x.cls, false
from (values (1, 'Sigma Distributors (M)', '4a100000-0000-4000-8000-000000000031',  4720.00, 'party'),
             (2, 'Purchases 18% (M)',      '4a100000-0000-4000-8000-000000000006', -4000.00, 'purchase'),
             (3, 'Input GST (M)',          '4a100000-0000-4000-8000-000000000008',  -720.00, 'tax')) x(ln, lname, lid, amount, cls);
insert into cdm.bill (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  party_ledger_id, bill_name, origin, bill_date, credit_days, due_date, due_date_origin, original_amount, open_amount)
select ('4a500000-0000-4000-8000-0000000000' || (20 + n)::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-L-S1:B:S-40' || n, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a100000-0000-4000-8000-000000000031', 'S-40' || n, 'new_ref', '2026-05-29', 30,
  '2026-06-28', 'bill', 1180, 1180
from generate_series(1, 4) n;
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, voucher_line_id, party_ledger_id, bill_id, kind, bill_name, date, amount, alloc_no)
select ('4a600000-0000-4000-8000-00000000511' || n::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L1:A' || n, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', '4a400000-0000-4000-8000-000000000511',
  '4a100000-0000-4000-8000-000000000031', ('4a500000-0000-4000-8000-0000000000' || (20 + n)::text)::uuid, 'new_ref',
  'S-40' || n, '2026-05-29', 1180, n
from generate_series(1, 4) n;
$v$),
('g2_over_10pct',
 'G2 just over 10%: as g2_at_10pct with 3 bills (S-401..S-403, 3,540 + GST lines), so 1 of 9 = 11.1111%.',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Purchase', 'Purchase', 'M-51',
  '2026-05-29', 'Sigma Distributors (M)', '4a100000-0000-4000-8000-000000000031', 3540, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-29', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, x.cls, false
from (values (1, 'Sigma Distributors (M)', '4a100000-0000-4000-8000-000000000031',  3540.00, 'party'),
             (2, 'Purchases 18% (M)',      '4a100000-0000-4000-8000-000000000006', -3000.00, 'purchase'),
             (3, 'Input GST (M)',          '4a100000-0000-4000-8000-000000000008',  -540.00, 'tax')) x(ln, lname, lid, amount, cls);
insert into cdm.bill (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  party_ledger_id, bill_name, origin, bill_date, credit_days, due_date, due_date_origin, original_amount, open_amount)
select ('4a500000-0000-4000-8000-0000000000' || (20 + n)::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-L-S1:B:S-40' || n, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a100000-0000-4000-8000-000000000031', 'S-40' || n, 'new_ref', '2026-05-29', 30,
  '2026-06-28', 'bill', 1180, 1180
from generate_series(1, 3) n;
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, voucher_line_id, party_ledger_id, bill_id, kind, bill_name, date, amount, alloc_no)
select ('4a600000-0000-4000-8000-00000000511' || n::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L1:A' || n, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', '4a400000-0000-4000-8000-000000000511',
  '4a100000-0000-4000-8000-000000000031', ('4a500000-0000-4000-8000-0000000000' || (20 + n)::text)::uuid, 'new_ref',
  'S-40' || n, '2026-05-29', 1180, n
from generate_series(1, 3) n;
$v$),
('g2_cash_bank_not_usable',
 'G2 fails because step 3''s cash_bank area did not pass.',
 $v$
update app.area_result set passed = false, issue_count = 1
 where link_id = '14a00000-0000-4000-8000-00000000004d' and area = 'cash_bank';
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('g3_negative_item',
 'G3 negative item: a 30 May delivery note sends out 5 speakers when 4 are in stock (quantity -1).',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Delivery Note', 'Delivery Note', 'M-51',
  '2026-05-30', 'Bharat Retail (M)', '4a100000-0000-4000-8000-000000000022', 15000, false, false, false, true);
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, item_name, item_id, movement_kind, quantity, value, unit, godown)
values ('4a700000-0000-4000-8000-000000000511', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:I1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', 1,
  '2026-05-30', 'Bluetooth Speaker (M)', '4a200000-0000-4000-8000-000000000003', 'delivery_note', -5, -15000, 'Nos', 'Main Location');
$v$),
('g3_zero_item',
 'G3 at the edge: the 30 May delivery note sends out exactly the 4 speakers in stock (quantity 0, not negative).',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Delivery Note', 'Delivery Note', 'M-51',
  '2026-05-30', 'Bharat Retail (M)', '4a100000-0000-4000-8000-000000000022', 12000, false, false, false, true);
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, item_name, item_id, movement_kind, quantity, value, unit, godown)
values ('4a700000-0000-4000-8000-000000000511', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51:I1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', 1,
  '2026-05-30', 'Bluetooth Speaker (M)', '4a200000-0000-4000-8000-000000000003', 'delivery_note', -4, -12000, 'Nos', 'Main Location');
$v$),
('g3_stock_not_usable',
 'G3 fails because step 3''s stock area did not pass.',
 $v$
update app.area_result set passed = false, issue_count = 1
 where link_id = '14a00000-0000-4000-8000-00000000004d' and area = 'stock';
$v$),
('g3g4_no_stock_items',
 'G3 and G4 not applicable: the company keeps no stock items (items and their movements removed).',
 $v$
delete from cdm.stock_movement where link_id = '14a00000-0000-4000-8000-00000000004d';
delete from cdm.item where link_id = '14a00000-0000-4000-8000-00000000004d';
$v$),
-- ---------------------------------------------------------------------------------------------------------------
('g4_at_80pct',
 'G4 at exactly 80%: a 30 May cash sale of 19,375 with no item lines (no GST), so covered sales 137,500 of 171,875.',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Sales', 'Sales', 'M-51',
  '2026-05-30', 'Cash (M)', '4a100000-0000-4000-8000-000000000002', 19375, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-30', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, x.cls, false
from (values (1, 'Cash (M)',      '4a100000-0000-4000-8000-000000000002', -19375.00, 'bank_cash'),
             (2, 'Sales 18% (M)', '4a100000-0000-4000-8000-000000000005',  19375.00, 'sales')) x(ln, lname, lid, amount, cls);
$v$),
('g4_below_80pct',
 'G4 just below 80%: as g4_at_80pct with 19,376 (137,500 of 171,876 = 79.9995%).',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Sales', 'Sales', 'M-51',
  '2026-05-30', 'Cash (M)', '4a100000-0000-4000-8000-000000000002', 19376, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-30', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, x.cls, false
from (values (1, 'Cash (M)',      '4a100000-0000-4000-8000-000000000002', -19376.00, 'bank_cash'),
             (2, 'Sales 18% (M)', '4a100000-0000-4000-8000-000000000005',  19376.00, 'sales')) x(ln, lname, lid, amount, cls);
$v$),
('g4_no_recent_sales',
 'G4 not applicable: a 30 May cash refund (credit note, no item lines) of 152,500 brings 90-day net sales to 0.',
 $v$
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional,
  posts_ledgers, moves_stock)
values ('4a300000-0000-4000-8000-000000000051', 'b4a00000-0000-4000-8000-00000000004d', '14a00000-0000-4000-8000-00000000004d',
  'tally', 'M-V51', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Credit Note', 'Credit Note', 'M-51',
  '2026-05-30', 'Cash (M)', '4a100000-0000-4000-8000-000000000002', 152500, false, false, true, true);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
  voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select ('4a400000-0000-4000-8000-00000000051' || x.ln::text)::uuid, 'b4a00000-0000-4000-8000-00000000004d',
  '14a00000-0000-4000-8000-00000000004d', 'tally', 'M-V51:L' || x.ln, '2026-05-31 18:34:00+05:30',
  '2026-05-31 18:34:00+05:30', '4a300000-0000-4000-8000-000000000051', x.ln, date '2026-05-30', x.lname, x.lid::uuid,
  x.amount, x.amount < 0, x.cls, false
from (values (1, 'Cash (M)',      '4a100000-0000-4000-8000-000000000002',  152500.00, 'bank_cash'),
             (2, 'Sales 18% (M)', '4a100000-0000-4000-8000-000000000005', -152500.00, 'sales_return')) x(ln, lname, lid, amount, cls);
$v$);

-- ==== Expected changed values ======================================================================================
insert into company_m_variant_answer (variant, as_of_date, code, subject_kind, subject_id, value, reason) values
-- no_cost_item (D1 only; the stock journal is dated 15 May). The kit has quantity 4 and no cost, so every stock-valued
-- figure at D1 has no value. COGS needs the stock on 31 May; gross profit, margin and stock days need COGS.
-- Per-item rows: the kit is aged (4 - 0 bought) and unsold (no sale), with no cost; other items' rows stay.
('no_cost_item','2026-05-31','stock_value','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','cogs_90d','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','cogs_mtd','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','gross_profit_90d','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','gross_profit_mtd','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','gross_margin_pct_90d','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','gross_margin_pct_mtd','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','stock_days','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','stock_over_90d','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000005',null,'no_cost_basis'),
('no_cost_item','2026-05-31','stock_unsold_90d','business','',null,'no_cost_basis'),
('no_cost_item','2026-05-31','stock_unsold_90d','item','4a200000-0000-4000-8000-000000000005',null,'no_cost_basis'),
-- negative_inward_value (D1 only). Soundbar: inward 6 - 1 = 5 units, 30,000 - 35,000 = -5,000 -> no cost; 3 left.
-- Same figures go blank; the soundbar's own rows (20,000 each in M) become null.
('negative_inward_value','2026-05-31','stock_value','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','cogs_90d','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','cogs_mtd','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','gross_profit_90d','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','gross_profit_mtd','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','gross_margin_pct_90d','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','gross_margin_pct_mtd','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','stock_days','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','stock_over_90d','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000002',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','stock_unsold_90d','business','',null,'no_cost_basis'),
('negative_inward_value','2026-05-31','stock_unsold_90d','item','4a200000-0000-4000-8000-000000000002',null,'no_cost_basis'),
-- stock_only_purchase (AC-6, D1 only). Bracket: 10 @ 500 = 5,000, all still in stock.
--   net purchases mtd 60,000 + 5,000 = 65,000; 90d 188,000 + 5,000 = 193,000; payables 163,240 + 5,900 = 169,140
--   stock 232,800 + 5,000 = 237,800. COGS 90d = 153,500 + 193,000 + 5,000 - 500 - 237,800 = 113,200 (unchanged);
--   mtd = 244,100 + 65,000 + 2,000 - 500 - 237,800 = 72,800 (unchanged), so gross profit and margin do not move.
--   stock days 237,800 / 113,200 x 90 = 189.0636. unsold: bracket never sold -> 20,000 + 5,000 = 25,000.
--   aged: the bracket was bought in the window -> 0, total stays 54,800. Sigma share 175,000 / 193,000 = 90.6736%.
('stock_only_purchase','2026-05-31','net_purchases_mtd','business','',65000.00,null),
('stock_only_purchase','2026-05-31','net_purchases_90d','business','',193000.00,null),
('stock_only_purchase','2026-05-31','payables','business','',169140.00,null),
('stock_only_purchase','2026-05-31','stock_value','business','',237800.00,null),
('stock_only_purchase','2026-05-31','cogs_90d','business','',113200.00,null),           -- unchanged (AC-6)
('stock_only_purchase','2026-05-31','cogs_mtd','business','',72800.00,null),            -- unchanged (AC-6)
('stock_only_purchase','2026-05-31','gross_profit_90d','business','',39300.00,null),    -- unchanged (AC-6)
('stock_only_purchase','2026-05-31','gross_profit_mtd','business','',25700.00,null),    -- unchanged (AC-6)
('stock_only_purchase','2026-05-31','gross_margin_pct_90d','business','',25.7705,null), -- unchanged (AC-6)
('stock_only_purchase','2026-05-31','gross_margin_pct_mtd','business','',26.0914,null), -- unchanged (AC-6)
('stock_only_purchase','2026-05-31','stock_days','business','',189.0636,null),
('stock_only_purchase','2026-05-31','stock_over_90d','business','',54800.00,null),      -- unchanged
('stock_only_purchase','2026-05-31','stock_unsold_90d','business','',25000.00,null),
('stock_only_purchase','2026-05-31','stock_unsold_90d','item','4a200000-0000-4000-8000-000000000006',5000.00,null),
('stock_only_purchase','2026-05-31','top_supplier_share_pct','business','',90.6736,null),
-- books_from_last_year (AC-7). Books now start 1 Mar 2025, so D3's 90d window (1 Jan-31 Mar 2026) is inside them.
--   Nothing is dated between 1 Mar 2025 and 14 Jan 2026 except the journal, so D3's 90d figures use 15 Jan-31 Mar:
--   net sales 16,000 + 10,000 + 66,500 = 92,500; net purchases 30,000 + 20,000 + 30,000 + 108,000 = 188,000
--   debtor days: sales incl. GST 18,880 + 11,800 - 2,950 + 17,700 + 35,400 + 10,620 + 11,800 + 5,900 = 109,150;
--     76,420 / 109,150 x 90 = 63.0124
--   days to pay: (a) A-1 20 Feb 16,880 x 26, A-2 2 Mar 2,950 x 15, A-2 17 Mar 5,850 x 30;
--     (b) A-1 2,000 x 65, A-2 3,000 x 44 -> 920,630 / 30,680 = 30.0075 (all C1)
--   COGS 90d: stock on 31 Dec 2025 = 10 TVs x 10,000 = 100,000; + 188,000 + 3,000 - 227,000 = 64,000
--   gross profit 92,500 - 64,000 = 28,500; margin 30.8108%; stock days 227,000 / 64,000 x 90 = 319.2188
--   aged: TV 17 - 10 = 7 x 10,500 = 73,500; soundbar 4 - 6, speaker 6 - 10, mixer 11 - 20 -> 0. Total 73,500
--   unsold: soundbar sold 25 Jan, speaker on a delivery note 20 Mar, TV and mixer sold -> 0, no item rows
--   top 3: C2 54,000 + C1 (16,000 + 10,000 - 2,500) 23,500 + C3 10,000 = 87,500 / 92,500 = 94.5946%
--   top supplier: S1 110,000 / 188,000 = 58.5106% (S2 48,000, S3 30,000)
-- D1 and D2 values do not change (their windows were inside the books already); comparisons do (below).
('books_from_last_year','2026-03-31','net_sales_90d','business','',92500.00,null),
('books_from_last_year','2026-03-31','net_purchases_90d','business','',188000.00,null),
('books_from_last_year','2026-03-31','debtor_days','business','',63.0124,null),
('books_from_last_year','2026-03-31','days_to_pay','business','',30.0075,null),
('books_from_last_year','2026-03-31','days_to_pay','party','4a100000-0000-4000-8000-000000000021',30.0075,null),
('books_from_last_year','2026-03-31','cogs_90d','business','',64000.00,null),
('books_from_last_year','2026-03-31','gross_profit_90d','business','',28500.00,null),
('books_from_last_year','2026-03-31','gross_margin_pct_90d','business','',30.8108,null),
('books_from_last_year','2026-03-31','stock_days','business','',319.2188,null),
('books_from_last_year','2026-03-31','stock_over_90d','business','',73500.00,null),
('books_from_last_year','2026-03-31','stock_over_90d','item','4a200000-0000-4000-8000-000000000001',73500.00,null),
('books_from_last_year','2026-03-31','stock_unsold_90d','business','',0.00,null),
('books_from_last_year','2026-03-31','top3_customer_share_pct','business','',94.5946,null),
('books_from_last_year','2026-03-31','top_supplier_share_pct','business','',58.5106,null),
-- duplicate_pair (AC-5, D1 only). Two identical payments are still one group. One 1,000 cash payment fewer:
--   expenses 17,000 (electricity 2,000); money out mtd 55,240, 30d 38,240; cash 41,200 -> balance 141,110.
('duplicate_pair','2026-05-31','possible_duplicates','business','',1,null),               -- unchanged (AC-5)
('duplicate_pair','2026-05-31','expenses_mtd','business','',17000.00,null),
('duplicate_pair','2026-05-31','expenses_mtd','ledger','4a100000-0000-4000-8000-000000000012',2000.00,null),
('duplicate_pair','2026-05-31','money_out_mtd','business','',55240.00,null),
('duplicate_pair','2026-05-31','money_out_30d','business','',38240.00,null),
('duplicate_pair','2026-05-31','cash_bank_balance','business','',141110.00,null);

-- ==== Expected comparisons at D1 for books_from_last_year (AC-7 basis last_year) ===================================
-- 31 May 2025 is inside the books and so is every window ending there (90d from 3 Mar 2025, after 1 Mar 2025), so the
-- basis is last_year for every metric; where last year's value is null the basis is none (no fall-back to prev_3m).
-- On 31 May 2025 only opening balances exist: cash and bank 50,000 + 200,000 = 250,000; stock = 10 TVs = 100,000,
-- all of it aged and unsold; COGS 100,000 + 0 - 100,000 = 0; every flow 0; every ratio has a zero divisor.
insert into company_m_variant_comparison (variant, as_of_date, code, comparison_basis, comparison_value)
select 'books_from_last_year', date '2026-05-31', x.code, x.basis, x.v
  from (values
    ('net_sales_mtd','last_year',0.00), ('net_sales_90d','last_year',0.00), ('net_purchases_mtd','last_year',0.00),
    ('net_purchases_90d','last_year',0.00), ('money_in_mtd','last_year',0.00), ('money_in_30d','last_year',0.00),
    ('money_out_mtd','last_year',0.00), ('money_out_30d','last_year',0.00), ('cash_bank_balance','last_year',250000.00),
    ('receivables','last_year',0.00), ('customer_advances','last_year',0.00), ('payables','last_year',0.00),
    ('supplier_advances','last_year',0.00), ('overdue_receivables','last_year',0.00), ('receivables_ageing','last_year',0.00),
    ('payables_overdue','last_year',0.00), ('payables_due_7d','last_year',0.00), ('payables_no_due_date','last_year',0.00),
    ('payables_unmatched','last_year',0.00), ('debtor_days','none',null), ('days_to_pay','none',null),
    ('stock_value','last_year',100000.00), ('cogs_90d','last_year',0.00), ('cogs_mtd','last_year',0.00),
    ('gross_profit_90d','last_year',0.00), ('gross_profit_mtd','last_year',0.00), ('gross_margin_pct_90d','none',null),
    ('gross_margin_pct_mtd','none',null), ('stock_days','none',null), ('stock_over_90d','last_year',100000.00),
    ('stock_unsold_90d','last_year',100000.00), ('top3_customer_share_pct','none',null),
    ('top_supplier_share_pct','none',null), ('expenses_mtd','last_year',0.00), ('possible_duplicates','last_year',0)
  ) x(code, basis, v);

-- ==== Expected gates at D1 (all four, every variant) ===============================================================
-- Main M: G1 pass (10 bills, 9 dated, 90.0%, untracked 2.5186%); G2 fail supplier_due_dates (6 bills, 1 undated,
-- 16.6667%); G3 pass (4 items, no-movement 20,000 / 232,800 = 8.5911%); G4 pass (2 items, 137,500 / 152,500 = 90.1639%).
-- Each variant changes only what its comment says.
insert into company_m_variant_gate (variant, as_of_date, gate, state, reason, measures)
select x.variant, date '2026-05-31', x.gate, x.state, x.reason, x.measures::jsonb
  from (values
-- no_cost_item: G3 counts 5 items; stock value has no value, so pct_no_movement is null (R5). G4: the kit is not sold.
('no_cost_item','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('no_cost_item','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('no_cost_item','G3','pass','ok','{"items": 5, "negative_items": 0, "pct_no_movement": null}'),
('no_cost_item','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- negative_inward_value: stock value null -> pct_no_movement null; the soundbar has no sales, so G4 is unchanged.
('negative_inward_value','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('negative_inward_value','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('negative_inward_value','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": null}'),
('negative_inward_value','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- stock_only_purchase: one more dated supplier bill (1 of 7 = 14.2857%); 5 items; the bracket moved (bought), so
-- no-movement is still the soundbar: 20,000 / 237,800 = 8.4104%.
('stock_only_purchase','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('stock_only_purchase','G2','fail','supplier_due_dates','{"supplier_bills": 7, "without_due_date": 1, "pct_without_due_date": 14.2857, "g1_state": "pass"}'),
('stock_only_purchase','G3','pass','ok','{"items": 5, "negative_items": 0, "pct_no_movement": 8.4104}'),
('stock_only_purchase','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- books_from_last_year and duplicate_pair: no gate input changes.
('books_from_last_year','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('books_from_last_year','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('books_from_last_year','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('books_from_last_year','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
('duplicate_pair','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('duplicate_pair','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('duplicate_pair','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('duplicate_pair','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g1_80pct: 8 of 10 dated = 80% < 90% -> fail too_few_due_dates; G2 then fails on G1 first (bill_check_failed).
('g1_80pct','G1','fail','too_few_due_dates','{"credit_sales": 10, "with_due_date": 8, "pct_with_due_date": 80.0000, "pct_untracked": 2.5186}'),
('g1_80pct','G2','fail','bill_check_failed','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "fail"}'),
('g1_80pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g1_80pct','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g1_untracked_at_10pct: receivables stay 117,130 (Arun 74,737, Eshan 11,713); 11,713 / 117,130 = 10% -> pass.
('g1_untracked_at_10pct','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 10.0000}'),
('g1_untracked_at_10pct','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g1_untracked_at_10pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g1_untracked_at_10pct','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g1_untracked_over_10pct: 11,714 / 117,130 = 10.0009% > 10% -> fail untracked_customers (checked before due dates).
('g1_untracked_over_10pct','G1','fail','untracked_customers','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 10.0009}'),
('g1_untracked_over_10pct','G2','fail','bill_check_failed','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "fail"}'),
('g1_untracked_over_10pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g1_untracked_over_10pct','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g1_no_credit_sales: no bill-wise customer -> 0 credit-sale bills -> not_applicable; every customer is untracked
-- (100%). G2: G1 not_applicable is not a failure, so G2 still fails on its own supplier test.
('g1_no_credit_sales','G1','not_applicable','no_credit_sales','{"credit_sales": 0, "with_due_date": 0, "pct_with_due_date": null, "pct_untracked": 100.0000}'),
('g1_no_credit_sales','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "not_applicable"}'),
('g1_no_credit_sales','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g1_no_credit_sales','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
('g1_bills_not_usable','G1','fail','bills_not_usable','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g1_bills_not_usable','G2','fail','bill_check_failed','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "fail"}'),
('g1_bills_not_usable','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g1_bills_not_usable','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g2_at_10pct: 1 of 10 = 10% (not over 10%) and nothing else fails -> needs_confirmation.
('g2_at_10pct','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g2_at_10pct','G2','needs_confirmation','needs_owner_confirmation','{"supplier_bills": 10, "without_due_date": 1, "pct_without_due_date": 10.0000, "g1_state": "pass"}'),
('g2_at_10pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g2_at_10pct','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
('g2_over_10pct','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g2_over_10pct','G2','fail','supplier_due_dates','{"supplier_bills": 9, "without_due_date": 1, "pct_without_due_date": 11.1111, "g1_state": "pass"}'),
('g2_over_10pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g2_over_10pct','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
('g2_cash_bank_not_usable','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g2_cash_bank_not_usable','G2','fail','cash_bank_not_usable','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g2_cash_bank_not_usable','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g2_cash_bank_not_usable','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g3_negative_item: speaker -1 x 2,000 = -2,000, stock 222,800; no-movement 20,000 / 222,800 = 8.9767%.
('g3_negative_item','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g3_negative_item','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g3_negative_item','G3','fail','negative_stock','{"items": 4, "negative_items": 1, "pct_no_movement": 8.9767}'),
('g3_negative_item','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g3_zero_item: speaker 0 -> counts 0; stock 224,800; 20,000 / 224,800 = 8.8968%; not negative -> pass.
('g3_zero_item','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g3_zero_item','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g3_zero_item','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.8968}'),
('g3_zero_item','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
('g3_stock_not_usable','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g3_stock_not_usable','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g3_stock_not_usable','G3','fail','stock_not_usable','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g3_stock_not_usable','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 90.1639}'),
-- g3g4_no_stock_items: no items -> both not_applicable; stock value 0 -> pct_no_movement null; nothing covered -> 0%.
('g3g4_no_stock_items','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g3g4_no_stock_items','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g3g4_no_stock_items','G3','not_applicable','no_stock_items','{"items": 0, "negative_items": 0, "pct_no_movement": null}'),
('g3g4_no_stock_items','G4','not_applicable','no_stock_items','{"items_sold": 0, "items_with_cost": 0, "pct_sales_covered": 0.0000}'),
-- g4_at_80pct: 137,500 / (152,500 + 19,375) = 80% -> pass. g4_below_80pct: / 171,876 = 79.9995% -> fail.
('g4_at_80pct','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g4_at_80pct','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g4_at_80pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g4_at_80pct','G4','pass','ok','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 80.0000}'),
('g4_below_80pct','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g4_below_80pct','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g4_below_80pct','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g4_below_80pct','G4','fail','cost_coverage_low','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": 79.9995}'),
-- g4_no_recent_sales: 90-day net sales 152,500 - 152,500 = 0 -> not_applicable; coverage has a zero divisor -> null.
('g4_no_recent_sales','G1','pass','ok','{"credit_sales": 10, "with_due_date": 9, "pct_with_due_date": 90.0000, "pct_untracked": 2.5186}'),
('g4_no_recent_sales','G2','fail','supplier_due_dates','{"supplier_bills": 6, "without_due_date": 1, "pct_without_due_date": 16.6667, "g1_state": "pass"}'),
('g4_no_recent_sales','G3','pass','ok','{"items": 4, "negative_items": 0, "pct_no_movement": 8.5911}'),
('g4_no_recent_sales','G4','not_applicable','no_recent_sales','{"items_sold": 2, "items_with_cost": 2, "pct_sales_covered": null}')
  ) x(variant, gate, state, reason, measures);
