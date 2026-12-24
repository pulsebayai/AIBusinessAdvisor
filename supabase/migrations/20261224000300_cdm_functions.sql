-- M10 (03a) `…_cdm_functions.sql`, part 1 of 2: exact SQL of the small functions (parsers, classification,
-- fingerprint, read-time status, purge, prune). Part 2 = cdm.map_link / cdm.run_mapping, whose behaviour is fixed by
-- spec §Mapping job (signatures, owners and grants are at the end of this file). Cron is at the very end.
-- Conventions as 02 M6: every function `set search_path = ''`; revoke from public/API roles, ALTER OWNER, then GRANT.

-- ---- Parsers (immutable, security invoker). Never return 0 for text they cannot read: they return null. --------------
-- Tally value as text: a JSON string, a JSON number, or {"#text": <string|number>}; anything else -> null.
create function cdm.tally_text(p jsonb) returns text language sql immutable security invoker set search_path = '' as $$
  select case jsonb_typeof(p)
    when 'string' then p #>> '{}'
    when 'number' then p #>> '{}'
    when 'object' then case when jsonb_typeof(p -> '#text') in ('string','number') then p ->> '#text' end
  end $$;
-- Amount: optional '-', 1-16 integer digits, up to 4 decimals (trailing zeros beyond are allowed); surrounding
-- whitespace allowed. No '+', commas, 'Dr'/'Cr', exponent or brackets. Exact numeric, no float.
create function cdm.parse_amount(p text) returns numeric(20,4) language sql immutable security invoker set search_path = '' as $$
  select case when p ~ '^[[:space:]]*-?[0-9]{1,16}(\.[0-9]{1,4}0*)?[[:space:]]*$'
              then btrim(p, E' \t\r\n')::numeric(20,4) end $$;
-- Quantity "16 Nos", "-3 Nos", "2.5 Kg": number, whitespace, unit (rest, trimmed). No unit -> unit null.
create function cdm.parse_qty(p text, out qty numeric, out unit text) language sql immutable security invoker
set search_path = '' as $$
  select (regexp_match(p, '^[[:space:]]*(-?[0-9]{1,12}(\.[0-9]{1,6})?)([[:space:]]+(.*[^[:space:]]))?[[:space:]]*$'))[1]::numeric,
         (regexp_match(p, '^[[:space:]]*(-?[0-9]{1,12}(\.[0-9]{1,6})?)([[:space:]]+(.*[^[:space:]]))?[[:space:]]*$'))[4] $$;
-- Credit period "30 Days", "1 Day", "30": whole days 0..9999. A date or any other text -> null.
create function cdm.parse_days(p text) returns int language sql immutable security invoker set search_path = '' as $$
  select (regexp_match(p, '^[[:space:]]*([0-9]{1,4})[[:space:]]*(days?)?[[:space:]]*$', 'i'))[1]::int $$;
-- Tally date YYYYMMDD; an impossible date (20261340) -> null.
create function cdm.parse_tally_date(p text) returns date language plpgsql immutable security invoker set search_path = '' as $$
begin
  if p is null or p !~ '^[0-9]{8}$' then return null; end if;
  return make_date(substr(p,1,4)::int, substr(p,5,2)::int, substr(p,7,2)::int);
exception when others then return null;
end $$;

-- ---- Classification tables as functions (immutable). -----------------------------------------------------------------
-- The 28 predefined Tally groups -> account_class. Any other non-empty reserved name -> null (reserved_unknown).
create function cdm.reserved_class(p_reserved text) returns text language sql immutable security invoker set search_path = '' as $$
  select case p_reserved
    when 'Sales Accounts' then 'sales' when 'Purchase Accounts' then 'purchase'
    when 'Direct Expenses' then 'direct_expense' when 'Indirect Expenses' then 'indirect_expense'
    when 'Direct Incomes' then 'direct_income' when 'Indirect Incomes' then 'indirect_income'
    when 'Duties & Taxes' then 'tax'
    when 'Sundry Debtors' then 'customer' when 'Sundry Creditors' then 'supplier'
    when 'Bank Accounts' then 'bank' when 'Bank OD A/c' then 'bank_od' when 'Cash-in-Hand' then 'cash'
    when 'Capital Account' then 'capital' when 'Reserves & Surplus' then 'capital'
    when 'Loans (Liability)' then 'loan_liability' when 'Secured Loans' then 'loan_liability'
    when 'Unsecured Loans' then 'loan_liability'
    when 'Current Liabilities' then 'other_liability' when 'Provisions' then 'other_liability'
    when 'Current Assets' then 'other_asset' when 'Deposits (Asset)' then 'other_asset'
    when 'Loans & Advances (Asset)' then 'other_asset' when 'Misc. Expenses (ASSET)' then 'other_asset'
    when 'Fixed Assets' then 'fixed_asset' when 'Investments' then 'investment'
    when 'Stock-in-Hand' then 'stock' when 'Suspense A/c' then 'suspense' when 'Branch / Divisions' then 'branch'
  end $$;
-- account_class -> area (the ledger areas; stock is fed by items, 03b).
create function cdm.class_area(p_class text) returns text language sql immutable security invoker set search_path = '' as $$
  select case
    when p_class is null then null
    when p_class = 'sales' then 'sales' when p_class = 'purchase' then 'purchases'
    when p_class in ('customer','supplier') then 'party_balances'
    when p_class in ('bank','bank_od','cash') then 'cash_bank'
    else 'other' end $$;
-- Predefined voucher base types and their effect. Unknown -> null row values (unclassified).
create function cdm.voucher_base_effect(p_base text, out posts_ledgers boolean, out moves_stock boolean)
language sql immutable security invoker set search_path = '' as $$
  select x.p, x.s from (values
    ('Sales', true, true), ('Purchase', true, true), ('Credit Note', true, true), ('Debit Note', true, true),
    ('Journal', true, true), ('Receipt', true, false), ('Payment', true, false), ('Contra', true, false),
    ('Payroll', true, false),
    ('Delivery Note', false, true), ('Receipt Note', false, true), ('Rejections In', false, true),
    ('Rejections Out', false, true), ('Stock Journal', false, true), ('Material In', false, true),
    ('Material Out', false, true),
    ('Physical Stock', false, false), ('Sales Order', false, false), ('Purchase Order', false, false),
    ('Memorandum', false, false), ('Reversing Journal', false, false), ('Attendance', false, false),
    ('Job Work In Order', false, false), ('Job Work Out Order', false, false)
  ) x(b, p, s) where x.b = p_base $$;

-- ---- Read API over the landing copy (definer, owner replica_writer, EXECUTE cdm_mapper only). --------------------------
-- The only way cdm_mapper sees src_tally: company-scoped, allow-listed columns, no write. Owned by replica_writer so the
-- reads pass src_tally's existing `replica_writer_all` policies; src_tally itself gets no new object, grant or policy.
create function cdm.src_masters(p_company uuid)
returns table (guid text, master_type text, name text, parent text, is_deleted boolean, data jsonb,
               synced_at timestamptz, ingested_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.guid, m.master_type, m.name, m.parent, m.is_deleted, m.data, m.synced_at, m.ingested_at
    from src_tally.master m where m.source_company_id = p_company $$;
create function cdm.src_vouchers(p_company uuid)
returns table (guid text, voucher_type text, voucher_number text, date date, party_ledger text, amount numeric(20,4),
               is_cancelled boolean, is_optional boolean, is_deleted boolean, data jsonb, synced_at timestamptz,
               ingested_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select v.guid, v.voucher_type, v.voucher_number, v.date, v.party_ledger, v.amount, v.is_cancelled, v.is_optional,
         v.is_deleted, v.data, v.synced_at, v.ingested_at
    from src_tally.voucher v where v.source_company_id = p_company $$;
create function cdm.src_ledger_lines(p_company uuid)
returns table (voucher_guid text, line_no int, ledger_name text, amount numeric(20,4), is_debit boolean, bill_allocations jsonb)
language sql stable security definer set search_path = '' as $$
  select l.voucher_guid, l.line_no, l.ledger_name, l.amount, l.is_debit, l.bill_allocations
    from src_tally.voucher_ledger_line l where l.source_company_id = p_company $$;
create function cdm.src_inventory_lines(p_company uuid)
returns table (voucher_guid text, line_no int, stock_item text, quantity numeric, unit text, rate numeric, amount numeric,
               godown text)
language sql stable security definer set search_path = '' as $$
  select i.voucher_guid, i.line_no, i.stock_item, i.quantity, i.unit, i.rate, i.amount, i.godown
    from src_tally.voucher_inventory_line i where i.source_company_id = p_company $$;
-- When the replica finished the pull run p_run_id for a link (for lag_seconds); null if pruned.
create function cdm.src_pull_finished_at(p_run_id bigint, p_link_id uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select r.finished_at from src_tally.replica_company_run r where r.run_id = p_run_id and r.link_id = p_link_id $$;

-- ---- Group classification of one company (stable, definer cdm_mapper). ------------------------------------------------
-- Walks each non-deleted group up its parent chain to the nearest group with a non-empty @RESERVEDNAME.
-- parent = coalesce(nullif(btrim(master.parent),''), nullif(btrim(tally_text(data->'PARENT')),'')); 'Primary' or empty = top.
create function cdm.classify_groups(p_company uuid)
returns table (group_name text, reserved_group text, account_class text, class_issue text)
language sql stable security definer set search_path = '' as $$
  with recursive g as (
    select m.name,
           coalesce(nullif(btrim(m.parent), ''), nullif(btrim(cdm.tally_text(m.data -> 'PARENT')), '')) as parent,
           nullif(btrim(cdm.tally_text(m.data -> '@RESERVEDNAME')), '') as reserved,
           count(*) over (partition by m.name) as n
      from cdm.src_masters(p_company) m
     where m.master_type = 'group' and not m.is_deleted and m.name is not null),
  walk as (
    select g.name as start, g.name as cur, g.parent, g.reserved, g.n, 0 as depth, array[g.name] as path, false as cyc from g
    union all
    select w.start, p.name, p.parent, p.reserved, p.n, w.depth + 1, w.path || p.name, p.name = any (w.path)
      from walk w join g p on p.name = w.parent
     where w.reserved is null and w.n = 1 and not w.cyc and w.depth < 64),
  last as (select distinct on (w.start) w.* from walk w order by w.start, w.depth desc)
  select l.start,
         case when l.n = 1 and not l.cyc and l.reserved is not null and cdm.reserved_class(l.reserved) is not null
              then l.reserved end,
         case when l.n = 1 and not l.cyc and l.reserved is not null then cdm.reserved_class(l.reserved) end,
         case when l.n > 1 then 'duplicate_group'
              when l.cyc or l.depth >= 64 then 'group_cycle'
              when l.reserved is not null and cdm.reserved_class(l.reserved) is null then 'reserved_unknown'
              when l.reserved is not null then null
              when l.parent is null or l.parent = 'Primary' then 'no_reserved_ancestor'
              else 'group_missing' end
    from last l $$;

-- ---- Voucher-type classification of one company. ----------------------------------------------------------------------
-- Walks voucher_type masters name -> parent until a name that is a predefined base type (the type itself counts).
create function cdm.classify_voucher_types(p_company uuid)
returns table (voucher_type text, base_type text, type_issue text)
language sql stable security definer set search_path = '' as $$
  with recursive t as (
    select m.name,
           coalesce(nullif(btrim(m.parent), ''), nullif(btrim(cdm.tally_text(m.data -> 'PARENT')), '')) as parent,
           count(*) over (partition by m.name) as n
      from cdm.src_masters(p_company) m
     where m.master_type = 'voucher_type' and not m.is_deleted and m.name is not null),
  walk as (
    select t.name as start, t.name as cur, t.parent, t.n, 0 as depth, array[t.name] as path, false as cyc,
           (select e.posts_ledgers is not null from cdm.voucher_base_effect(t.name) e) as is_base from t
    union all
    select w.start, p.name, p.parent, p.n, w.depth + 1, w.path || p.name, p.name = any (w.path),
           (select e.posts_ledgers is not null from cdm.voucher_base_effect(p.name) e)
      from walk w join t p on p.name = w.parent
     where not coalesce(w.is_base, false) and w.n = 1 and not w.cyc and w.depth < 64),
  last as (select distinct on (w.start) w.* from walk w order by w.start, w.depth desc)
  select l.start,
         case when l.n = 1 and coalesce(l.is_base, false) and not l.cyc then l.cur end,
         case when l.n > 1 then 'duplicate_type'
              when coalesce(l.is_base, false) and not l.cyc then null
              when l.parent is null or l.parent = l.cur then 'no_base'
              when l.cyc or l.depth >= 64 then 'type_cycle'
              else 'type_parent_missing' end
    from last l $$;

-- ---- Change detection: (row count, max batch_id) per landing table of the company. -----------------------------------
-- Every replica write sets batch_id = its (increasing) run id; a delete lowers the count. So the value changes iff a
-- trusted pull inserted, updated or deleted a row of this company (02 M6), including hard deletes and purges.
create function cdm.src_fingerprint(p_company uuid) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'master', (select jsonb_build_array(count(*), max(m.batch_id)) from src_tally.master m where m.source_company_id = p_company),
    'voucher', (select jsonb_build_array(count(*), max(v.batch_id)) from src_tally.voucher v where v.source_company_id = p_company),
    'ledger_line', (select jsonb_build_array(count(*), max(l.batch_id)) from src_tally.voucher_ledger_line l
                     where l.source_company_id = p_company),
    'inventory_line', (select jsonb_build_array(count(*), max(i.batch_id)) from src_tally.voucher_inventory_line i
                        where i.source_company_id = p_company)) $$;

-- ---- Privileges ---------------------------------------------------------------------------------------------------------
revoke execute on function cdm.tally_text(jsonb), cdm.parse_amount(text), cdm.parse_qty(text), cdm.parse_days(text),
  cdm.parse_tally_date(text), cdm.reserved_class(text), cdm.class_area(text), cdm.voucher_base_effect(text),
  cdm.src_masters(uuid), cdm.src_vouchers(uuid), cdm.src_ledger_lines(uuid), cdm.src_inventory_lines(uuid),
  cdm.src_pull_finished_at(bigint, uuid), cdm.src_fingerprint(uuid),
  cdm.classify_groups(uuid), cdm.classify_voucher_types(uuid)
  from public, anon, authenticated, service_role;
grant create on schema cdm to cdm_mapper, replica_writer;     -- CREATE is needed only at ALTER OWNER time (02)
alter function cdm.src_masters(uuid) owner to replica_writer;
alter function cdm.src_vouchers(uuid) owner to replica_writer;
alter function cdm.src_ledger_lines(uuid) owner to replica_writer;
alter function cdm.src_inventory_lines(uuid) owner to replica_writer;
alter function cdm.src_pull_finished_at(bigint, uuid) owner to replica_writer;
alter function cdm.src_fingerprint(uuid) owner to replica_writer;
alter function cdm.classify_groups(uuid) owner to cdm_mapper;
alter function cdm.classify_voucher_types(uuid) owner to cdm_mapper;
revoke create on schema cdm from cdm_mapper, replica_writer;
-- parsers and lookup functions stay owned by postgres (invoker; no data access)
grant execute on function cdm.tally_text(jsonb), cdm.parse_amount(text), cdm.parse_qty(text), cdm.parse_days(text),
  cdm.parse_tally_date(text), cdm.reserved_class(text), cdm.class_area(text), cdm.voucher_base_effect(text) to cdm_mapper;
grant execute on function cdm.src_masters(uuid), cdm.src_vouchers(uuid), cdm.src_ledger_lines(uuid),
  cdm.src_inventory_lines(uuid), cdm.src_pull_finished_at(bigint, uuid), cdm.src_fingerprint(uuid),
  cdm.classify_groups(uuid), cdm.classify_voucher_types(uuid) to cdm_mapper;
