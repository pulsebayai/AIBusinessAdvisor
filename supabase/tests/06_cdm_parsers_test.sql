-- 03 cdm-mapping, plan step 4: the strict parsers and the lookup tables of M10 part 1a (AC-16; spec §Numbers,
-- §Classification; design/m10, which is part of the spec).
-- AC-16 every row of the §Numbers table, through the functions the mapping uses:
--   parse_amount(tally_text(v)): "-3500000.00" → -3500000, {"#text":"1.5"} → 1.5, JSON 12.5 → 12.5, " 7 " → 7,
--     "12.123400" → 12.1234; and null (never 0) for "1,234.00", "12.12345", "+5", "abc", "", {"x":1} and 17 integer
--     digits (16 is the widest accepted, design/m10).
--   parse_qty: "16 Nos" → (16, Nos), "-3 Nos" → (-3, Nos), "2 Box 5 Nos" → (2, "Box 5 Nos"), "16" → (16, null).
--   parse_days: "30 Days" → 30, "1 day" → 1, "30" → 30, "15-Jan-2027" → null.
--   parse_tally_date: "20261223" → 2026-12-23; "20261340" and "2026-12-23" → null.
--   tally_text: a JSON string, a JSON number or {"#text": string|number} gives its text; anything else null.
--   "A null where a value is present fails the area with issue unreadable_*" is asserted on Fixture F variants h,
--   h′ and v9 (06_cdm_fixture_f_test, steps 7-9).
-- Lookups (§Classification, exact lists in design/m10): reserved_class for the 28 predefined groups and an unknown
-- name; class_area for the 21 account classes and null; voucher_base_effect for the 24 predefined base types and
-- an unknown one.
-- Expected values are literals from the spec, never computed by cdm.* functions.
-- Pure functions only: no rows, no stub, no mapping, so no reset and no run lock. Runs unchanged on hosted dev.
-- Calls go through pg_temp.q, which returns the value as text ('NULL' for null) or 'ERROR <sqlstate>', so a missing
-- function fails each of its own assertions instead of aborting the file.
begin;
select plan(39);

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- parse_amount(tally_text(<jsonb literal>)) as numeric text, 'NULL' or 'ERROR <sqlstate>'.
create function pg_temp.amt(p_json text) returns text language sql as $$
  select pg_temp.q(format('select cdm.parse_amount(cdm.tally_text(%L::jsonb))::text', p_json)) $$;

select has_function('cdm', 'parse_amount', array['text'], 'Function cdm.parse_amount(text) should exist');
select has_function('cdm', 'tally_text', array['jsonb'], 'Function cdm.tally_text(jsonb) should exist');

-- ============================================================================================================
-- AC-16: amounts (values compared as numerics: the column type is numeric(20,4))
-- ============================================================================================================
select is(pg_temp.q($$select (cdm.parse_amount(cdm.tally_text('"-3500000.00"')) = -3500000)::text$$), 'true',
  'parse_amount("-3500000.00") = -3500000');
select is(pg_temp.q($$select (cdm.parse_amount(cdm.tally_text('{"#text": "1.5"}')) = 1.5)::text$$), 'true',
  'parse_amount({"#text":"1.5"}) = 1.5');
select is(pg_temp.q($$select (cdm.parse_amount(cdm.tally_text('12.5')) = 12.5)::text$$), 'true',
  'parse_amount(JSON number 12.5) = 12.5');
select is(pg_temp.q($$select (cdm.parse_amount(cdm.tally_text('" 7 "')) = 7)::text$$), 'true',
  'parse_amount(" 7 ") = 7 (surrounding whitespace allowed)');
select is(pg_temp.q($$select (cdm.parse_amount(cdm.tally_text('"12.123400"')) = 12.1234)::text$$), 'true',
  'parse_amount("12.123400") = 12.1234 (trailing zeros beyond 4 decimals allowed)');
select is(pg_temp.q($$select (cdm.parse_amount(cdm.tally_text('"1234567890123456"')) = 1234567890123456)::text$$), 'true',
  'parse_amount accepts 16 integer digits (1234567890123456), the widest numeric(20,4) holds');
select is(pg_temp.q($$select cdm.parse_amount(cdm.tally_text('"-3500000.00"'))::text$$), '-3500000.0000',
  'parse_amount returns numeric(20,4): "-3500000.00" → -3500000.0000');

select is(pg_temp.amt('"1,234.00"'), 'NULL', 'parse_amount("1,234.00") is null (no thousands separators), never 0');
select is(pg_temp.amt('"12.12345"'), 'NULL', 'parse_amount("12.12345") is null (more than 4 significant decimals)');
select is(pg_temp.amt('"+5"'), 'NULL', 'parse_amount("+5") is null (no plus sign)');
select is(pg_temp.amt('"abc"'), 'NULL', 'parse_amount("abc") is null');
select is(pg_temp.amt('""'), 'NULL', 'parse_amount("") is null');
select is(pg_temp.amt('{"x": 1}'), 'NULL', 'parse_amount({"x":1}) is null (object without #text)');
select is(pg_temp.amt('"12345678901234567"'), 'NULL', 'parse_amount of 17 integer digits is null');
select is(concat_ws(' ', pg_temp.amt('"1000 Dr"'), pg_temp.amt('"(5)"'), pg_temp.amt('"1e3"'), pg_temp.amt('"5."')),
  'NULL NULL NULL NULL', 'parse_amount: Dr/Cr suffix, brackets, exponent and a bare trailing point are null (design/m10)');

-- ============================================================================================================
-- tally_text: which JSON shapes carry a value
-- ============================================================================================================
select is(concat_ws(' | ', pg_temp.q($$select cdm.tally_text('"a b"')$$), pg_temp.q($$select cdm.tally_text('-5000')$$),
                    pg_temp.q($$select cdm.tally_text('{"#text": "2000.00"}')$$), pg_temp.q($$select cdm.tally_text('{"#text": 12}')$$)),
  'a b | -5000 | 2000.00 | 12', 'tally_text: JSON string, JSON number, {"#text": string} and {"#text": number} give their text');
select is(concat_ws(' ', pg_temp.q($$select cdm.tally_text('null')$$), pg_temp.q($$select cdm.tally_text('true')$$),
                    pg_temp.q($$select cdm.tally_text('["1"]')$$), pg_temp.q($$select cdm.tally_text('{"#text": {"a": 1}}')$$),
                    pg_temp.q($$select cdm.tally_text(null)$$)),
  'NULL NULL NULL NULL NULL', 'tally_text: JSON null, boolean, array, a nested #text object and SQL null give null');

-- ============================================================================================================
-- AC-16: quantities, credit periods, dates
-- ============================================================================================================
select is(pg_temp.q($$select (q.qty = 16)::text || '|' || coalesce(q.unit, 'NULL') from cdm.parse_qty('16 Nos') q$$), 'true|Nos',
  'parse_qty("16 Nos") = (16, Nos)');
select is(pg_temp.q($$select (q.qty = -3)::text || '|' || coalesce(q.unit, 'NULL') from cdm.parse_qty('-3 Nos') q$$), 'true|Nos',
  'parse_qty("-3 Nos") = (-3, Nos)');
select is(pg_temp.q($$select (q.qty = 2)::text || '|' || coalesce(q.unit, 'NULL') from cdm.parse_qty('2 Box 5 Nos') q$$), 'true|Box 5 Nos',
  'parse_qty("2 Box 5 Nos") = (2, "Box 5 Nos"): the rest is the unit, so a compound unit is visible');
select is(pg_temp.q($$select (q.qty = 16)::text || '|' || coalesce(q.unit, 'NULL') from cdm.parse_qty('16') q$$), 'true|NULL',
  'parse_qty("16") = (16, null)');
select is(pg_temp.q($$select coalesce(q.qty::text, 'NULL') || '|' || coalesce(q.unit, 'NULL') from cdm.parse_qty('Nos') q$$), 'NULL|NULL',
  'parse_qty("Nos") = (null, null): no number, no guess');

select is(pg_temp.q($$select cdm.parse_days('30 Days')::text$$), '30', 'parse_days("30 Days") = 30');
select is(pg_temp.q($$select cdm.parse_days('1 day')::text$$), '1', 'parse_days("1 day") = 1');
select is(pg_temp.q($$select cdm.parse_days('30')::text$$), '30', 'parse_days("30") = 30');
select is(pg_temp.q($$select cdm.parse_days('15-Jan-2027')::text$$), 'NULL', 'parse_days("15-Jan-2027") is null (a date is not a period)');

select is(pg_temp.q($$select cdm.parse_tally_date('20261223')::text$$), '2026-12-23', 'parse_tally_date("20261223") = 2026-12-23');
select is(pg_temp.q($$select cdm.parse_tally_date('20261340')::text$$), 'NULL', 'parse_tally_date("20261340") is null (impossible date)');
select is(pg_temp.q($$select cdm.parse_tally_date('2026-12-23')::text$$), 'NULL', 'parse_tally_date("2026-12-23") is null (not YYYYMMDD)');

-- ============================================================================================================
-- §Classification lookups (design/m10)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(g || '=' || coalesce(cdm.reserved_class(g), 'NULL'), E'\n' order by o)
                     from unnest(array['Sales Accounts', 'Purchase Accounts', 'Direct Expenses', 'Indirect Expenses', 'Direct Incomes',
                       'Indirect Incomes', 'Duties & Taxes', 'Sundry Debtors', 'Sundry Creditors', 'Bank Accounts', 'Bank OD A/c',
                       'Cash-in-Hand', 'Capital Account', 'Reserves & Surplus', 'Loans (Liability)', 'Secured Loans', 'Unsecured Loans',
                       'Current Liabilities', 'Provisions', 'Current Assets', 'Deposits (Asset)', 'Loans & Advances (Asset)',
                       'Misc. Expenses (ASSET)', 'Fixed Assets', 'Investments', 'Stock-in-Hand', 'Suspense A/c', 'Branch / Divisions'])
                          with ordinality u(g, o)$$),
  concat_ws(E'\n', 'Sales Accounts=sales', 'Purchase Accounts=purchase', 'Direct Expenses=direct_expense',
    'Indirect Expenses=indirect_expense', 'Direct Incomes=direct_income', 'Indirect Incomes=indirect_income', 'Duties & Taxes=tax',
    'Sundry Debtors=customer', 'Sundry Creditors=supplier', 'Bank Accounts=bank', 'Bank OD A/c=bank_od', 'Cash-in-Hand=cash',
    'Capital Account=capital', 'Reserves & Surplus=capital', 'Loans (Liability)=loan_liability', 'Secured Loans=loan_liability',
    'Unsecured Loans=loan_liability', 'Current Liabilities=other_liability', 'Provisions=other_liability', 'Current Assets=other_asset',
    'Deposits (Asset)=other_asset', 'Loans & Advances (Asset)=other_asset', 'Misc. Expenses (ASSET)=other_asset',
    'Fixed Assets=fixed_asset', 'Investments=investment', 'Stock-in-Hand=stock', 'Suspense A/c=suspense', 'Branch / Divisions=branch'),
  'reserved_class: the 28 predefined Tally groups map to their account class');
select is(concat_ws(' ', pg_temp.q($$select cdm.reserved_class('Imaginary Accounts')$$), pg_temp.q($$select cdm.reserved_class('sundry debtors')$$),
                    pg_temp.q($$select cdm.reserved_class('')$$), pg_temp.q($$select cdm.reserved_class(null)$$)),
  'NULL NULL NULL NULL', 'reserved_class: an unknown name, another case, empty and null give null (reserved_unknown, never a guess)');

select is(pg_temp.q($$select string_agg(c || '=' || coalesce(cdm.class_area(c), 'NULL'), ' ' order by o)
                     from unnest(array['sales', 'purchase', 'customer', 'supplier', 'bank', 'bank_od', 'cash', 'direct_expense',
                       'indirect_expense', 'direct_income', 'indirect_income', 'tax', 'capital', 'loan_liability', 'other_liability',
                       'other_asset', 'fixed_asset', 'investment', 'stock', 'suspense', 'branch']) with ordinality u(c, o)$$),
  'sales=sales purchase=purchases customer=party_balances supplier=party_balances bank=cash_bank bank_od=cash_bank cash=cash_bank '
  'direct_expense=other indirect_expense=other direct_income=other indirect_income=other tax=other capital=other loan_liability=other '
  'other_liability=other other_asset=other fixed_asset=other investment=other stock=other suspense=other branch=other',
  'class_area: the 21 account classes map to the 6 ledger areas (stock as a ledger class is other; the stock area is fed by items)');
select is(pg_temp.q($$select coalesce(cdm.class_area(null), 'NULL')$$), 'NULL', 'class_area(null) is null (an unclassified ledger counts as all 6, §Checks)');

select is(pg_temp.q($$select string_agg(b || '=' || coalesce(e.posts_ledgers::text, 'NULL') || '/' || coalesce(e.moves_stock::text, 'NULL'), E'\n' order by o)
                     from unnest(array['Sales', 'Purchase', 'Credit Note', 'Debit Note', 'Journal', 'Receipt', 'Payment', 'Contra', 'Payroll',
                       'Delivery Note', 'Receipt Note', 'Rejections In', 'Rejections Out', 'Stock Journal', 'Material In', 'Material Out',
                       'Physical Stock', 'Sales Order', 'Purchase Order', 'Memorandum', 'Reversing Journal', 'Attendance',
                       'Job Work In Order', 'Job Work Out Order']) with ordinality u(b, o)
                     left join lateral cdm.voucher_base_effect(b) e on true$$),
  concat_ws(E'\n', 'Sales=true/true', 'Purchase=true/true', 'Credit Note=true/true', 'Debit Note=true/true', 'Journal=true/true',
    'Receipt=true/false', 'Payment=true/false', 'Contra=true/false', 'Payroll=true/false',
    'Delivery Note=false/true', 'Receipt Note=false/true', 'Rejections In=false/true', 'Rejections Out=false/true',
    'Stock Journal=false/true', 'Material In=false/true', 'Material Out=false/true',
    'Physical Stock=false/false', 'Sales Order=false/false', 'Purchase Order=false/false', 'Memorandum=false/false',
    'Reversing Journal=false/false', 'Attendance=false/false', 'Job Work In Order=false/false', 'Job Work Out Order=false/false'),
  'voucher_base_effect: the 24 predefined base types with (posts_ledgers, moves_stock)');
select is(pg_temp.q($$select coalesce(e.posts_ledgers::text, 'NULL') || '/' || coalesce(e.moves_stock::text, 'NULL')
                     from (select 1) s left join lateral cdm.voucher_base_effect('Mystery Type (F)') e on true$$),
  'NULL/NULL', 'voucher_base_effect of an unknown type gives no effect (unclassified)');
select is(pg_temp.q($$select coalesce(e.posts_ledgers::text, 'NULL') || '/' || coalesce(e.moves_stock::text, 'NULL')
                     from (select 1) s left join lateral cdm.voucher_base_effect('Counter Sale (F)') e on true$$),
  'NULL/NULL', 'voucher_base_effect of a custom type name gives no effect (the walk to its base is classify_voucher_types'')');

-- Volatility (immutable parsers: safe to index and inline)
select is(pg_temp.q($$select string_agg(p.proname || ':' || p.provolatile::text, ',' order by p.proname) from pg_proc p
                     where p.pronamespace = 'cdm'::regnamespace and p.proname in ('tally_text', 'parse_amount', 'parse_qty', 'parse_days',
                       'parse_tally_date', 'reserved_class', 'class_area', 'voucher_base_effect')$$),
  'class_area:i,parse_amount:i,parse_days:i,parse_qty:i,parse_tally_date:i,reserved_class:i,tally_text:i,voucher_base_effect:i',
  'the 8 parsers and lookups are immutable');

select * from finish();
rollback;
