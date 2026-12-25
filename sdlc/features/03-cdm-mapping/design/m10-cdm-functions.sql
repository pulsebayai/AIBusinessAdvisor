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

-- ---- Read-time status (the one place; spec §Area status). --------------------------------------------------------------
-- Open consent for a business. Definer (authenticated cannot read app.source_consent, 02 AC-4). A caller with a JWT
-- subject who is not a member gets null (no answer); job roles have no JWT subject.
create function app.consent_open(p_business_id uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select case when (select auth.uid()) is not null and not app.is_member(p_business_id) then null
              else exists (select from app.source_consent c where c.business_id = p_business_id
                             and c.source_system = 'tally' and c.revoked_at is null) end $$;

-- One row per area for a business the caller can see (RLS on app.business etc.; invisible business -> 0 rows).
-- status: usable | being_checked | no_data. reason (rank = precedence, first match wins).
create function app.area_status(p_business_id uuid, p_at timestamptz default now())
returns table (area text, status text, reason text, reason_rank int, as_of timestamptz, published_at timestamptz,
               mapping_run_id bigint)
language sql stable security invoker set search_path = '' as $$
  with b as (select bz.id from app.business bz where bz.id = p_business_id),
  l as (select sl.id from app.source_link sl
         where sl.business_id = p_business_id and sl.source_system = 'tally' and sl.unlinked_at is null
         order by sl.linked_at desc, sl.id limit 1)
  select a.area,
         case when r.rank = 11 then 'usable' when r.rank in (1, 2, 5, 6, 7) then 'no_data' else 'being_checked' end,
         r.reason, r.rank, m.mapped_as_of, m.published_at, m.published_run_id
    from b
   cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) with ordinality a(area, ord)
    left join l on true
    left join app.replica_state s on s.link_id = l.id
    left join app.mapping_state m on m.link_id = l.id
    left join app.area_result ar on ar.link_id = l.id and ar.area = a.area
   cross join lateral (select x.reason, x.rank from (values
       (1, 'no_link', l.id is null),
       (2, 'no_consent', not coalesce(app.consent_open(p_business_id), false)),
       (3, 'replica_disconnected', s.last_status = 'disconnected'),
       (4, 'replica_untrusted', s.last_status = 'untrusted'),
       (5, 'not_yet_pulled', s.last_trusted_at is null),
       (6, 'not_yet_mapped', m.published_run_id is null or ar.link_id is null
                             or m.published_version is distinct from app.cdm_mapping_version()),
       (7, 'no_tally_sync', m.mapped_as_of is null),
       (8, 'too_old', p_at - m.mapped_as_of > interval '48 hours'),
       (9, 'not_built', ar.reason = 'not_built'),
       (10, 'check_failed', not ar.passed),
       (11, 'ok', true)) x(rank, reason, hit)
     where coalesce(x.hit, false) order by x.rank limit 1) r
   order by a.ord $$;

-- Exposed (Data API, schema metrics): per area, for the caller's businesses.
create function metrics.data_status(p_business_id uuid default null)
returns table (business_id uuid, area text, status text, reason text, as_of timestamptz)
language sql stable security invoker set search_path = '' as $$
  select b.id, s.area, s.status, s.reason, s.as_of
    from app.business b
    join app.membership m on m.business_id = b.id and m.user_id = (select auth.uid())
   cross join lateral app.area_status(b.id) s
   where p_business_id is null or b.id = p_business_id
   order by b.name, b.created_at, b.id, s.reason_rank, s.area $$;

-- Exposed: one row per business for the Today header (same order as today_header).
-- checks_status: passed (7 usable) | partial (>=1 usable, >=1 not) | being_checked (0 usable, >=1 being_checked) | none.
-- reason: the highest-precedence reason among areas that are not usable (null when passed).
-- areas_checking: the areas that are not usable, in the order the Today line names them; empty unless partial.
create function metrics.today_checks(p_business_id uuid default null)
returns table (business_id uuid, checks_status text, reason text, areas_checking text[], as_of timestamptz)
language sql stable security invoker set search_path = '' as $$
  select b.id, x.checks_status, x.reason,
         case when x.checks_status = 'partial' then x.areas else '{}'::text[] end, x.as_of
    from app.business b
    join app.membership m on m.business_id = b.id and m.user_id = (select auth.uid())
   cross join lateral (
     select case when count(*) filter (where s.status = 'usable') = 7 then 'passed'
                 when count(*) filter (where s.status = 'usable') > 0 then 'partial'
                 when count(*) filter (where s.status = 'being_checked') > 0 then 'being_checked'
                 else 'none' end as checks_status,
            (array_agg(s.reason order by s.reason_rank) filter (where s.status <> 'usable'))[1] as reason,
            array_agg(s.area order by array_position(
              array['sales','purchases','party_balances','bills','cash_bank','other','stock'], s.area))
              filter (where s.status <> 'usable') as areas,
            max(s.as_of) as as_of
       from app.area_status(b.id) s) x
   where p_business_id is null or b.id = p_business_id
   order by b.name, b.created_at, b.id $$;

-- ---- Purge (called by src_tally.purge / maintain as replica_writer). ---------------------------------------------------
-- Deletes every cdm record, published state and check row of one link. Refuses (AIB22) a link that is active and whose
-- business has open consent and no revoked consent still waiting for its purge (revoke, then re-grant before the next
-- pull, must still purge; refusing there would fail every business's pull), so replica_writer cannot use it to delete live data. Waits for the link's mapping lock.
create function cdm.purge_link(p_link_id uuid) returns int language plpgsql security definer set search_path = '' as $$
declare
  v_n int := 0;
  v_k int;
begin
  if exists (select from app.source_link l where l.id = p_link_id and l.unlinked_at is null
               and exists (select from app.source_consent c where c.business_id = l.business_id
                             and c.source_system = l.source_system and c.revoked_at is null)
               and not exists (select from app.source_consent c where c.business_id = l.business_id
                             and c.source_system = l.source_system and c.revoked_at is not null and c.purged_at is null)) then
    raise exception using errcode = 'AIB22', message = 'cdm purge refused: link active with consent';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.cdm.link:' || p_link_id::text, 0));
  delete from cdm.voucher v where v.link_id = p_link_id;           -- cascades voucher_line, bill_allocation
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.bill b where b.link_id = p_link_id;
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.ledger l where l.link_id = p_link_id;
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  -- 03b adds: delete from cdm.item i where i.link_id = p_link_id;   (stock_movement cascades from voucher)
  delete from cdm.check_issue i where i.link_id = p_link_id;       -- names and rupee differences
  delete from cdm.area_check c where c.link_id = p_link_id;
  delete from app.area_result r where r.link_id = p_link_id;
  delete from app.mapping_state s where s.link_id = p_link_id;
  return v_n;
end $$;

-- ---- Prune (daily cron). -----------------------------------------------------------------------------------------------
create function cdm.maintain() returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from cdm.mapping_run r where r.started_at < now() - interval '30 days'     -- cascades link runs, checks, issues
     and not exists (select from app.mapping_state m where m.published_run_id = r.id);   -- A1-13
end $$;

-- ---- Part 2 (bodies per spec §Mapping job): ----------------------------------------------------------------------------
-- create function cdm.map_link(p_run_id bigint, p_link_id uuid, p_cause text) returns text   -- 'mapped'|'failed'|'retry'
--   language plpgsql security definer set search_path = '' ...;
-- create function cdm.run_mapping(p_trigger text default 'cron', p_force boolean default false) returns text
--   -- 'idle'|'ok'|'partial'|'failed'|'skipped'
--   language plpgsql security definer set search_path = '' ...;

-- ---- Privileges ---------------------------------------------------------------------------------------------------------
revoke execute on function cdm.tally_text(jsonb), cdm.parse_amount(text), cdm.parse_qty(text), cdm.parse_days(text),
  cdm.parse_tally_date(text), cdm.reserved_class(text), cdm.class_area(text), cdm.voucher_base_effect(text),
  cdm.src_masters(uuid), cdm.src_vouchers(uuid), cdm.src_ledger_lines(uuid), cdm.src_inventory_lines(uuid),
  cdm.src_pull_finished_at(bigint, uuid), cdm.src_fingerprint(uuid),
  cdm.classify_groups(uuid), cdm.classify_voucher_types(uuid), app.consent_open(uuid),
  app.area_status(uuid, timestamptz), metrics.data_status(uuid), metrics.today_checks(uuid), cdm.purge_link(uuid),
  cdm.maintain(), cdm.map_link(bigint, uuid, text), cdm.run_mapping(text, boolean)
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
alter function cdm.purge_link(uuid) owner to cdm_mapper;
alter function cdm.maintain() owner to cdm_mapper;
alter function cdm.map_link(bigint, uuid, text) owner to cdm_mapper;
alter function cdm.run_mapping(text, boolean) owner to cdm_mapper;
revoke create on schema cdm from cdm_mapper, replica_writer;
-- parsers and lookup functions stay owned by postgres (invoker; no data access)
grant execute on function cdm.tally_text(jsonb), cdm.parse_amount(text), cdm.parse_qty(text), cdm.parse_days(text),
  cdm.parse_tally_date(text), cdm.reserved_class(text), cdm.class_area(text), cdm.voucher_base_effect(text) to cdm_mapper;
grant execute on function cdm.src_masters(uuid), cdm.src_vouchers(uuid), cdm.src_ledger_lines(uuid),
  cdm.src_inventory_lines(uuid), cdm.src_pull_finished_at(bigint, uuid), cdm.src_fingerprint(uuid),
  cdm.classify_groups(uuid), cdm.classify_voucher_types(uuid), cdm.map_link(bigint, uuid, text) to cdm_mapper;
grant execute on function app.consent_open(uuid) to authenticated, cdm_mapper;          -- owner postgres
grant execute on function app.area_status(uuid, timestamptz) to authenticated;          -- owner postgres; 04 adds metrics_job
grant execute on function metrics.data_status(uuid), metrics.today_checks(uuid) to authenticated;
grant usage on schema cdm to replica_writer;                    -- to call purge_link only; no cdm table privilege
grant execute on function cdm.purge_link(uuid) to replica_writer, postgres;
grant execute on function cdm.run_mapping(text, boolean), cdm.maintain() to postgres;

-- ---- Cron (UTC) -----------------------------------------------------------------------------------------------------------
select cron.schedule('aiba-cdm-map', '* * * * *', $$select cdm.run_mapping()$$);
select cron.schedule('aiba-cdm-maintain', '37 20 * * *', $$select cdm.maintain()$$);

-- Rollback (<M10>.down.sql), first of the 03a downs (M11, M10, M9, M8):
--   select cron.unschedule(j) from unnest(array['aiba-cdm-map','aiba-cdm-maintain']) j where exists (select from cron.job where jobname = j);
--   drop function if exists cdm.run_mapping(text, boolean), cdm.map_link(bigint, uuid, text), cdm.maintain(),
--     cdm.purge_link(uuid), metrics.today_checks(uuid), metrics.data_status(uuid), app.area_status(uuid, timestamptz),
--     app.consent_open(uuid), cdm.classify_voucher_types(uuid), cdm.classify_groups(uuid), cdm.src_fingerprint(uuid),
--     cdm.src_pull_finished_at(bigint, uuid), cdm.src_inventory_lines(uuid), cdm.src_ledger_lines(uuid),
--     cdm.src_vouchers(uuid), cdm.src_masters(uuid),
--     cdm.voucher_base_effect(text), cdm.class_area(text), cdm.reserved_class(text), cdm.parse_tally_date(text),
--     cdm.parse_days(text), cdm.parse_qty(text), cdm.parse_amount(text), cdm.tally_text(jsonb);
--   revoke usage on schema cdm from replica_writer;
