-- 02 plan step 9 (AC-6, AC-17): Nexa-sized and Nexa ×20 data for the LOCAL source stub. Tester-owned; synthetic
-- only (generated names, `.test` contacts, format-invalid placeholder GSTINs, no real ids).
-- Included by fixtures/source/stub-data.sql (`\ir`), so `scripts/db/source-stub.mjs` loads it into
-- `tally_source_stub` with the rest of the stub; it only DEFINES a function, it loads no rows.
--
--   select stub_admin.scale(p_code text, p_factor int)   -- via the stub admin DSN (dblink), commits at the stub
--
-- Replaces every row of stub company p_code (one of the allow-listed small companies X, Y, C; never A or B,
-- whose rows other tests depend on) with p_factor × the "Nexa size" shape, and returns
-- 'masters|vouchers|ledger_lines|inventory_lines'. `stub_admin.reset()` (truncate + reload) undoes it, so the
-- perf test calls reset() last.
-- "Nexa size" (spec Job design: ≤ 1.2k vouchers / 5k lines per company) per factor 1:
--   masters 300: 30 groups, 150 ledgers (100 parties with PARTYGSTIN placeholder + excluded contact keys,
--                50 accounts), 100 stock items, 5 voucher types, 10 units, 5 godowns
--   vouchers 1,200: Sales 500, Purchase 250, Receipt 200, Payment 150, Journal 100 (n mod 24); every 97th
--                cancelled, every 89th optional, every 101st soft-deleted
--   ledger lines 3,900: Sales and Purchase 4 (party, account, CGST, SGST; party line with bill allocations
--                incl. an excluded key), Receipt/Payment/Journal 2
--   inventory lines 1,150: Sales and Purchase 1 or 2 (by alter_id parity)
--   sync_runs 1: success, finished = the call's now() − 1 hour
-- ×20 = 6,000 masters, 24,000 vouchers, 78,000 ledger lines, 23,000 inventory lines (measured).
-- Deterministic: ids md5(code, kind, n); timestamps relative to the call's now().

create or replace function stub_admin.scale(p_code text, p_factor int) returns text
language plpgsql set search_path = '' as $fn$
declare
  t0 constant timestamptz := date_trunc('second', now());
  v_company uuid;
  v_user uuid;
  nm int := 300 * p_factor;
  nv int := 1200 * p_factor;
  r text;
begin
  if p_code not in ('C', 'X', 'Y') then
    raise exception 'stub_admin.scale: only the small allow-listed companies C, X, Y may be scaled';
  end if;
  if p_factor is null or p_factor < 1 or p_factor > 50 then
    raise exception 'stub_admin.scale: factor must be 1..50';
  end if;
  select s.id into v_company from stub_admin.stub_company s where s.code = p_code;
  v_user := md5('scale-user:' || p_code)::uuid;

  delete from public.sync_runs where company_id = v_company;
  delete from public.tally_vouchers where company_id = v_company;   -- lines cascade
  delete from public.tally_masters where company_id = v_company;

  -- masters: position k = (n - 1) mod 300 picks the kind; the name carries n, so names stay unique
  insert into public.tally_masters (id, company_id, user_id, master_type, guid, name, parent, alter_id, is_deleted, data, synced_at)
  select md5(p_code || ':sm:' || n)::uuid, v_company, v_user, m.mt, lower(p_code) || '-sm-' || n, m.nm, m.parent, 100000 + n,
         false, m.data, t0 - interval '2 days' + n * interval '1 millisecond'
  from generate_series(1, nm) n
  cross join lateral (select (n - 1) % 300 as k) k
  cross join lateral (select
      case when k.k < 30 then 'group' when k.k < 180 then 'ledger' when k.k < 280 then 'stock_item'
           when k.k < 285 then 'voucher_type' when k.k < 295 then 'unit' else 'godown' end as mt,
      case when k.k < 30 then 'Scale Group ' || n
           when k.k < 130 then 'Scale Party ' || n
           when k.k < 180 then 'Scale Account ' || n
           when k.k < 280 then 'Scale Item ' || n
           when k.k < 285 then (array['Sales', 'Purchase', 'Receipt', 'Payment', 'Journal'])[k.k - 279] || ' ' || n
           when k.k < 295 then 'Unit ' || n else 'Godown ' || n end as nm,
      case when k.k < 30 then 'Primary' when k.k < 130 then 'Sundry Debtors' when k.k < 180 then 'Sales Accounts'
           when k.k < 280 then 'Scale Stock Group' else null end as parent,
      case when k.k < 30 then jsonb_build_object('PARENT', 'Primary', 'ISDEEMEDPOSITIVE', 'Yes', 'AFFECTSSTOCK', 'No',
                                                  '@RESERVEDNAME', '', 'SORTPOSITION', k.k::text)
           when k.k < 130 then jsonb_build_object('PARENT', 'Sundry Debtors', 'OPENINGBALANCE', jsonb_build_object('#text', (-(n % 997) * 10)::text),
                                                   'CLOSINGBALANCE', ((n % 991) * 10)::text, 'ISBILLWISEON', 'Yes',
                                                   'BILLCREDITPERIOD', '30 Days', 'PARTYGSTIN', '29-STUB-GSTIN-S' || (n % 10),
                                                   'EMAIL', 'party-' || n || '@scale-stub.test', 'LEDGERMOBILE', 'stub-mobile-scale',
                                                   'ADDRESS.LIST', jsonb_build_object('ADDRESS', jsonb_build_array('Scale Road ' || n)))
           when k.k < 180 then jsonb_build_object('PARENT', 'Sales Accounts', 'OPENINGBALANCE', '0', 'GSTAPPLICABLE', 'Applicable')
           when k.k < 280 then jsonb_build_object('PARENT', 'Scale Stock Group', 'BASEUNITS', 'Nos', 'OPENINGBALANCE', (n % 50) || ' Nos',
                                                   'OPENINGRATE', '1000.00/Nos', 'OPENINGVALUE', (-(n % 50) * 1000)::text,
                                                   'HSNDETAILS.LIST', jsonb_build_array(jsonb_build_object('HSNCODE', '8471')),
                                                   'GSTDETAILS.LIST', jsonb_build_array(jsonb_build_object('TAXABILITY', 'Taxable', 'RATE', '18')),
                                                   'COSTINGMETHOD', 'Avg. Cost', 'VALUATIONMETHOD', 'Avg. Price',
                                                   'DESCRIPTION', 'scale item ' || n)
           when k.k < 285 then jsonb_build_object('PARENT', 'Sales', 'NUMBERINGSTYLE', 'Manual')
           else jsonb_build_object('PARENT', '', 'ORIGINALNAME', 'scale') end as data) m;

  -- vouchers: n mod 24 picks the type (10 Sales, 5 Purchase, 4 Receipt, 3 Payment, 2 Journal)
  insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger, amount,
      narration, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at)
  select md5(p_code || ':sv:' || n)::uuid, v_company, v_user, lower(p_code) || '-sv-' || n, t.vt, left(t.vt, 1) || '-' || n,
         date '2026-04-01' + (n % 260), 'Scale Party ' || (1 + (n % 100) + 300 * ((n / 100) % p_factor) + 30),
         (1000 + (n % 4999) * 7)::numeric(20, 4), 'scale narration ' || n, 200000 + n,
         n % 97 = 0, n % 89 = 0, n % 101 = 0,
         jsonb_build_object('BASEVOUCHERTYPE', t.vt, 'BASICBUYERNAME', 'Scale Party', 'VOUCHERKEY', 'scale-key-' || n),
         t0 - interval '1 day' + n * interval '1 millisecond'
  from generate_series(1, nv) n
  cross join lateral (select case when n % 24 < 10 then 'Sales' when n % 24 < 15 then 'Purchase' when n % 24 < 19 then 'Receipt'
                                  when n % 24 < 22 then 'Payment' else 'Journal' end as vt) t;

  -- ledger lines (amounts balance per voucher: party = −(account + 2 × tax))
  insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit, bill_allocations,
      cost_allocations, company_id)
  select v.id, v_user, l.line_no, l.ledger, l.amount, l.amount < 0, l.bills, null, v_company
  from public.tally_vouchers v
  cross join lateral (select v.amount / 1.18 as base) b
  cross join lateral (
    select 1 as line_no, v.party_ledger as ledger, -v.amount as amount,
           case when v.voucher_type in ('Sales', 'Purchase') then jsonb_build_array(jsonb_build_object(
             'NAME', v.voucher_number, 'AMOUNT', (-v.amount)::text, 'BILLDATE', '20261201', 'BILLTYPE', 'New Ref',
             'BILLCREDITPERIOD', '30 Days', 'INTERESTCOLLECTION.LIST', '')) end as bills
    union all
    select 2, case when v.voucher_type in ('Sales', 'Purchase') then 'Scale Account ' || (131 + (v.alter_id % 50)) else 'Cash' end,
           case when v.voucher_type in ('Sales', 'Purchase') then round(b.base, 2) else v.amount end, null
    union all
    select 3, 'CGST', v.amount - round(b.base, 2) - round((v.amount - round(b.base, 2)) / 2, 2), null
     where v.voucher_type in ('Sales', 'Purchase')
    union all
    select 4, 'SGST', round((v.amount - round(b.base, 2)) / 2, 2), null
     where v.voucher_type in ('Sales', 'Purchase')
  ) l
  where v.company_id = v_company
  order by v.id, l.line_no;

  -- inventory lines on Sales and Purchase: 1 or 2 lines by alter_id parity
  insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate, amount, godown,
      batch_allocations, company_id)
  select v.id, v_user, i.line_no, 'Scale Item ' || (181 + ((v.alter_id + i.line_no) % 100)), 1 + (v.alter_id % 5), 'Nos',
         round(v.amount / 1.18 / (1 + (v.alter_id % 5)) / i.cnt, 2), round(v.amount / 1.18 / i.cnt, 2),
         case when i.line_no = 1 then 'Main Location' else 'Back Store' end,
         jsonb_build_array(jsonb_build_object('BATCHNAME', 'Primary Batch', 'TRACKINGNUMBER', 'SCALE-TRK')), v_company
  from public.tally_vouchers v
  cross join lateral (select g as line_no, 1 + ((v.alter_id + 1) % 2) as cnt
                        from generate_series(1, 1 + ((v.alter_id + 1) % 2)) g) i
  where v.company_id = v_company and v.voucher_type in ('Sales', 'Purchase')
  order by v.id, i.line_no;

  insert into public.sync_runs (id, company_id, connection_id, user_id, trigger, status, started_at, finished_at, counts, error)
  values (md5(p_code || ':srun')::uuid, v_company, null, v_user, 'auto', 'success', t0 - interval '65 minutes',
          t0 - interval '1 hour', jsonb_build_object('vouchers', nv), null);

  -- a production source has current planner statistics; without this the freshly loaded stub is read with
  -- default estimates (observed: source_ms ×7 at Nexa size, ×13 at ×20), which measures the stub, not the job
  analyze public.tally_companies, public.tally_masters, public.tally_vouchers, public.tally_voucher_ledger_entries,
          public.tally_voucher_inventory_entries, public.sync_runs;

  select concat_ws('|',
      (select count(*) from public.tally_masters where company_id = v_company),
      (select count(*) from public.tally_vouchers where company_id = v_company),
      (select count(*) from public.tally_voucher_ledger_entries e join public.tally_vouchers v on v.id = e.voucher_id
        where v.company_id = v_company),
      (select count(*) from public.tally_voucher_inventory_entries e join public.tally_vouchers v on v.id = e.voucher_id
        where v.company_id = v_company))
    into r;
  return r;
end $fn$;

revoke all on function stub_admin.scale(text, int) from public;
