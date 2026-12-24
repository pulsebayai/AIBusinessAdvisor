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

-- ---- Part 2 (bodies per spec §Mapping job). ------------------------------------------------------------------------------
-- cdm.map_link: one link in one subtransaction (the BEGIN ... EXCEPTION block). Steps as numbered in spec §Mapping job:
-- 1 link lock (busy), 2 R0, 3 load the copy, 4 desired rows, 5 publish records, 6 checks, 7 guard (AIB21),
-- 8 area_check / check_issue / area_result / mapping_state, 9 mapping_link_run. The handler books retry/failed outside.
-- Temp tables (pg_temp.aiba_cdm_*) exist only at run time: they are touched through EXECUTE with the temp schema as a
-- format() argument (%1$s), as 02's pull, so `db lint` does not try to resolve them.
create function cdm.map_link(p_run_id bigint, p_link_id uuid, p_cause text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_t0 timestamptz := clock_timestamp();
  v_version text := app.cdm_mapping_version();
  v_business uuid;
  v_company uuid;
  v_r0_run bigint;
  v_r0_as_of timestamptz;
  v_guard bigint;
  v_fp jsonb;
  v_tmp text;
  v_ins int := 0;
  v_upd int := 0;
  v_del int := 0;
  v_k int;
  v_k2 int;
  v_passed int;
  v_lag int;
  v_end timestamptz;
  v_status text;
  v_state text;
  v_tab text;
  v_cols text;
  v_set text;
  v_old text;
  v_new text;
  v_pcm text;
begin
  -- A link with no active source_link row (unlinked, or gone) is left alone: busy, nothing written, nothing raised,
  -- so one vanished link can never roll back the other links of the run (A1-10).
  select l.business_id, l.source_company_id into v_business, v_company from app.source_link l
   where l.id = p_link_id and l.unlinked_at is null;
  if not found then
    return 'busy';
  end if;

  begin
    -- 1. Link lock (a purge of this link holds it). Busy: nothing written; the next tick tries again.
    if not pg_try_advisory_xact_lock(hashtextextended('aiba.cdm.link:' || p_link_id::text, 0)) then
      return 'busy';
    end if;

    -- 2. R0: the replica state every read below must come from (checked again by the guard, step 7).
    -- No replica_state row (a purge has just committed): busy, nothing written, as A1-10 (A1-12(d)).
    select s.last_run_id, s.trusted_as_of into v_r0_run, v_r0_as_of from app.replica_state s where s.link_id = p_link_id;
    if not found then
      return 'busy';
    end if;

    -- 3. Load the copy (non-deleted masters; all vouchers; lines) and its classification into this call's temp tables.
    v_fp := cdm.src_fingerprint(v_company);
    execute 'drop table if exists pg_temp.aiba_cdm_m, pg_temp.aiba_cdm_v, pg_temp.aiba_cdm_l, pg_temp.aiba_cdm_i,
      pg_temp.aiba_cdm_g, pg_temp.aiba_cdm_t, pg_temp.aiba_cdm_subj, pg_temp.aiba_cdm_issue,
      pg_temp.aiba_cdm_ledger, pg_temp.aiba_cdm_ln, pg_temp.aiba_cdm_vc, pg_temp.aiba_cdm_sl, pg_temp.aiba_cdm_va,
      pg_temp.aiba_cdm_el, pg_temp.aiba_cdm_voucher, pg_temp.aiba_cdm_voucher_line, pg_temp.aiba_cdm_bill,
      pg_temp.aiba_cdm_bill_allocation, pg_temp.aiba_cdm_c9, pg_temp.aiba_cdm_bx, pg_temp.aiba_cdm_p_ledger,
      pg_temp.aiba_cdm_p_voucher, pg_temp.aiba_cdm_p_voucher_line, pg_temp.aiba_cdm_p_bill, pg_temp.aiba_cdm_p_bill_allocation';
    execute $t$
      create temp table aiba_cdm_m (guid text, master_type text, name text, parent text, data jsonb, synced_at timestamptz,
        ingested_at timestamptz) on commit drop;
      create temp table aiba_cdm_v (guid text, voucher_type text, voucher_number text, date date, party_ledger text,
        amount numeric(20,4), is_cancelled boolean, is_optional boolean, is_deleted boolean, data jsonb, synced_at timestamptz,
        ingested_at timestamptz) on commit drop;
      create temp table aiba_cdm_l (voucher_guid text, line_no int, ledger_name text, amount numeric(20,4), is_debit boolean,
        bill_allocations jsonb) on commit drop;
      create temp table aiba_cdm_i (voucher_guid text, line_no int, stock_item text, quantity numeric, unit text, rate numeric,
        amount numeric, godown text) on commit drop;
      create temp table aiba_cdm_g (group_name text, reserved_group text, account_class text, class_issue text) on commit drop;
      create temp table aiba_cdm_t (voucher_type text, base_type text, type_issue text) on commit drop;
      -- check subjects (one row per check, area and subject) and issues; area_check is aggregated from both
      create temp table aiba_cdm_subj (check_code text, area text, subject_key text) on commit drop;
      create temp table aiba_cdm_issue (check_code text, area text, severity text, issue_code text, subject_kind text,
        subject_key text, subject_record_id text, subject_name text, expected numeric(20,4), actual numeric(20,4),
        difference numeric(20,4), detail jsonb) on commit drop$t$;
    v_tmp := pg_my_temp_schema()::regnamespace::text;   -- this session's temp schema (known only at run time)
    execute format('insert into %1$s.aiba_cdm_m select m.guid, m.master_type, m.name, m.parent, m.data, m.synced_at, m.ingested_at
                      from cdm.src_masters($1) m where not m.is_deleted', v_tmp) using v_company;
    execute format('insert into %1$s.aiba_cdm_v select v.guid, v.voucher_type, v.voucher_number, v.date, v.party_ledger, v.amount,
                      v.is_cancelled, v.is_optional, v.is_deleted, v.data, v.synced_at, v.ingested_at
                      from cdm.src_vouchers($1) v', v_tmp) using v_company;
    execute format('insert into %1$s.aiba_cdm_l select l.voucher_guid, l.line_no, l.ledger_name, l.amount, l.is_debit, l.bill_allocations
                      from cdm.src_ledger_lines($1) l', v_tmp) using v_company;
    execute format('insert into %1$s.aiba_cdm_i select i.voucher_guid, i.line_no, i.stock_item, i.quantity, i.unit, i.rate, i.amount, i.godown
                      from cdm.src_inventory_lines($1) i', v_tmp) using v_company;
    execute format('insert into %1$s.aiba_cdm_g select g.group_name, g.reserved_group, g.account_class, g.class_issue
                      from cdm.classify_groups($1) g', v_tmp) using v_company;
    execute format('insert into %1$s.aiba_cdm_t select t.voucher_type, t.base_type, t.type_issue
                      from cdm.classify_voucher_types($1) t', v_tmp) using v_company;

    -- 4. Desired rows (spec §Classification, §Numbers, §Source fields, §Stable ids), one temp table per cdm table.
    -- Ledgers: non-deleted ledger masters. Group = typed parent, else data.PARENT. Class from the group's classification;
    -- a group not found gives group_missing, an unclassified group its own class_issue (A1-9), and two non-deleted
    -- ledgers with one name are both unclassified (duplicate_name). A balance key that is absent (missing, JSON null,
    -- '') counts as 0; present and unreadable gives null (checked by C1).
    execute 'create temp table aiba_cdm_ledger (like cdm.ledger) on commit drop';
    execute format($q$insert into %1$s.aiba_cdm_ledger (id, business_id, link_id, source_system, source_record_id, ingested_at,
        source_updated_at, name, group_name, reserved_group, account_class, class_issue, opening_balance, tally_closing_balance,
        is_bill_wise, default_credit_days, gstin_state)
      with l as (
        select m.guid, m.name, m.data, m.synced_at, m.ingested_at,
               coalesce(nullif(btrim(m.parent), ''), nullif(btrim(cdm.tally_text(m.data -> 'PARENT')), '')) as grp,
               count(*) over (partition by m.name) as n,
               m.data -> 'OPENINGBALANCE' as ob, m.data -> 'CLOSINGBALANCE' as cb,
               btrim(cdm.tally_text(m.data -> 'PARTYGSTIN_STATE')) as gst
          from %1$s.aiba_cdm_m m
         where m.master_type = 'ledger'),
      c as (
        select l.*, g.reserved_group, g.account_class,
               case when l.n > 1 then 'duplicate_name' when g.group_name is null then 'group_missing' else g.class_issue end as issue
          from l left join %1$s.aiba_cdm_g g on g.group_name = l.grp)
      select md5($1::text || '|ledger|' || c.guid)::uuid, $2, $1, 'tally', c.guid, c.ingested_at,
             coalesce(c.synced_at, c.ingested_at), c.name, c.grp,
             case when c.issue is null then c.reserved_group end,
             case when c.issue is null then c.account_class end,
             c.issue,
             case when c.ob is null or jsonb_typeof(c.ob) = 'null' or cdm.tally_text(c.ob) = '' then 0
                  else cdm.parse_amount(cdm.tally_text(c.ob)) end,
             case when c.cb is null or jsonb_typeof(c.cb) = 'null' or cdm.tally_text(c.cb) = '' then 0
                  else cdm.parse_amount(cdm.tally_text(c.cb)) end,
             coalesce(lower(btrim(cdm.tally_text(c.data -> 'ISBILLWISEON'))) = 'yes', false),
             cdm.parse_days(cdm.tally_text(c.data -> 'BILLCREDITPERIOD')),
             case when c.gst ~ '^[0-9]{2}$' then c.gst end
        from c$q$, v_tmp) using p_link_id, v_business;
    -- Name resolution (spec §Classification, A1-4): a line or party name resolves only by exact (case-sensitive,
    -- untrimmed) match to the one non-deleted ledger with that name; n > 1 = ambiguous.
    execute format($q$create temp table aiba_cdm_ln on commit drop as
      select d.name, count(*) as n,
             case when count(*) = 1 then (array_agg(d.id))[1] end as id,
             case when count(*) = 1 then (array_agg(d.source_record_id))[1] end as guid,
             case when count(*) = 1 then (array_agg(d.account_class))[1] end as account_class,
             case when count(*) = 1 then (array_agg(d.is_bill_wise))[1] end as is_bill_wise
        from %1$s.aiba_cdm_ledger d group by d.name$q$, v_tmp);

    -- Voucher classification (non-deleted vouchers): base type by the voucher-type walk; a type with no master uses
    -- its own name if that is a base type; a base-type BASEVOUCHERTYPE is used when the walk gives nothing; both known
    -- and different = unclassified (base_conflict). posts_ledgers = base posts and not cancelled and not optional.
    execute format($q$create temp table aiba_cdm_vc on commit drop as
      with v as (
        select v.*, t.voucher_type is not null as has_master, t.base_type as walked, t.type_issue,
               nullif(btrim(cdm.tally_text(v.data -> 'BASEVOUCHERTYPE')), '') as bvt
          from %1$s.aiba_cdm_v v left join %1$s.aiba_cdm_t t on t.voucher_type = v.voucher_type
         where not v.is_deleted),
      w as (
        select v.*,
               case when v.has_master then v.walked
                    when (cdm.voucher_base_effect(v.voucher_type)).posts_ledgers is not null then v.voucher_type end as walk,
               case when (cdm.voucher_base_effect(v.bvt)).posts_ledgers is not null then v.bvt end as bvt_base
          from v),
      c as (
        select w.*,
               case when w.walk is not null and w.bvt_base is not null and w.walk <> w.bvt_base then null
                    else coalesce(w.walk, w.bvt_base) end as base
          from w)
      select c.guid, c.voucher_type, c.voucher_number, c.date, c.party_ledger, c.amount, c.is_cancelled, c.is_optional,
             c.synced_at, c.ingested_at, c.base,
             case when c.base is null then
               case when c.walk is not null and c.bvt_base is not null then 'base_conflict'
                    when c.has_master then c.type_issue
                    else 'type_missing' end end as type_issue,
             coalesce(e.posts_ledgers, false) and c.base is not null and not c.is_cancelled and not c.is_optional as posts,
             coalesce(e.moves_stock, false) and c.base is not null and not c.is_cancelled and not c.is_optional as moves
        from c left join lateral cdm.voucher_base_effect(c.base) e on true$q$, v_tmp);

    -- Source ledger lines of non-deleted vouchers with their resolved ledger (C2, C4, C5, C7, C8 and bills read them).
    execute format($q$create temp table aiba_cdm_sl on commit drop as
      select l.voucher_guid, l.line_no, l.ledger_name, l.amount, l.is_debit, l.bill_allocations,
             c.posts, c.base, c.date, c.ingested_at as v_ingested, coalesce(c.synced_at, c.ingested_at) as v_updated,
             coalesce(n.n, 0) as name_n, n.id as ledger_id, n.guid as ledger_guid, n.account_class,
             coalesce(n.account_class in ('customer', 'supplier') and n.is_bill_wise, false) as bw_party
        from %1$s.aiba_cdm_l l
        join %1$s.aiba_cdm_vc c on c.guid = l.voucher_guid
        left join %1$s.aiba_cdm_ln n on n.name = l.ledger_name$q$, v_tmp);

    -- Area sets of a voucher from its lines (spec §Reconciliation checks): W if any line is unresolved or unclassified;
    -- a4 (C4) adds bills for a bill-wise party line, a5 (C5, C8) for any customer or supplier line (A1-11).
    execute format($q$create temp table aiba_cdm_va on commit drop as
      select s.voucher_guid,
             case when bool_or(s.account_class is null)
                  then array['sales','purchases','party_balances','bills','cash_bank','other']
                  else array_agg(distinct cdm.class_area(s.account_class))
                       || case when bool_or(s.bw_party) then array['bills'] else '{}'::text[] end end as a4,
             case when bool_or(s.account_class is null)
                  then array['sales','purchases','party_balances','bills','cash_bank','other']
                  else array_agg(distinct cdm.class_area(s.account_class))
                       || case when bool_or(s.account_class in ('customer', 'supplier')) then array['bills']
                               else '{}'::text[] end end as a5
        from %1$s.aiba_cdm_sl s group by s.voucher_guid$q$, v_tmp);

    -- Vouchers: every non-deleted voucher (cancelled and optional ones without lines).
    execute format('create temp table aiba_cdm_voucher (like cdm.voucher) on commit drop');
    execute format($q$insert into %1$s.aiba_cdm_voucher (id, business_id, link_id, source_system, source_record_id, ingested_at,
        source_updated_at, voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount,
        is_cancelled, is_optional, posts_ledgers, moves_stock)
      select md5($1::text || '|voucher|' || c.guid)::uuid, $2, $1, 'tally', c.guid, c.ingested_at,
             coalesce(c.synced_at, c.ingested_at), c.voucher_type, c.base, c.voucher_number, c.date, c.party_ledger,
             n.id, c.amount, c.is_cancelled, c.is_optional, c.posts, c.moves
        from %1$s.aiba_cdm_vc c left join %1$s.aiba_cdm_ln n on n.name = c.party_ledger and c.party_ledger <> ''$q$, v_tmp)
      using p_link_id, v_business;

    -- Voucher lines: lines of posting vouchers whose amount is present (a null amount is C7, not stored).
    execute format('create temp table aiba_cdm_voucher_line (like cdm.voucher_line) on commit drop');
    execute format($q$insert into %1$s.aiba_cdm_voucher_line (id, business_id, link_id, source_system, source_record_id,
        ingested_at, source_updated_at, voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class,
        is_own_transfer)
      with x as (
        select s.*,
               case when s.account_class = 'sales' then case when s.base = 'Credit Note' then 'sales_return' else 'sales' end
                    when s.account_class = 'purchase' then case when s.base = 'Debit Note' then 'purchase_return' else 'purchase' end
                    when s.account_class in ('direct_expense','indirect_expense','direct_income','indirect_income','tax')
                      then s.account_class
                    when s.account_class in ('customer', 'supplier') then 'party'
                    when s.account_class in ('bank', 'bank_od', 'cash') then 'bank_cash'
                    when s.account_class is not null then 'other' end as cls
          from %1$s.aiba_cdm_sl s
         where s.posts and s.amount is not null)
      select md5($1::text || '|voucher_line|' || x.voucher_guid || ':L' || x.line_no)::uuid, $2, $1, 'tally',
             x.voucher_guid || ':L' || x.line_no, x.v_ingested, x.v_updated, md5($1::text || '|voucher|' || x.voucher_guid)::uuid,
             x.line_no, x.date, x.ledger_name, x.ledger_id, x.amount, x.is_debit, x.cls,
             coalesce(x.cls = 'bank_cash' and (x.base = 'Contra'
                        or bool_and(coalesce(x.cls = 'bank_cash', false)) over (partition by x.voucher_guid)), false)
        from x$q$, v_tmp)
      using p_link_id, v_business;
    -- Bill allocations (spec §Bills): each element of a stored posting line's bill_allocations (a lone object is one
    -- element), 1-based ordinal. Only bill-wise party lines give allocations; an element elsewhere is a warn
    -- (allocation_on_non_party). A key is absent when missing, JSON null or ''; present and unreadable is never 0.
    execute format($q$create temp table aiba_cdm_el on commit drop as
      with e as (
        select s.voucher_guid, s.line_no, s.voucher_guid || ':L' || s.line_no || ':A' || x.ord as k, x.ord::int as ord,
               s.ledger_id, s.ledger_guid, s.bw_party, s.date, s.v_ingested, s.v_updated,
               jsonb_typeof(x.el) = 'object' as is_obj,
               case btrim(cdm.tally_text(x.el -> 'BILLTYPE')) when 'New Ref' then 'new_ref' when 'Agst Ref' then 'agst_ref'
                    when 'Advance' then 'advance' when 'On Account' then 'on_account' end as kind,
               nullif(btrim(cdm.tally_text(x.el -> 'NAME')), '') as bill_name,
               cdm.parse_amount(cdm.tally_text(x.el -> 'AMOUNT')) as amount,
               coalesce(jsonb_typeof(x.el -> 'BILLDATE') <> 'null'
                        and cdm.tally_text(x.el -> 'BILLDATE') is distinct from '', false) as bd_present,
               cdm.parse_tally_date(btrim(cdm.tally_text(x.el -> 'BILLDATE'))) as bd,
               coalesce(jsonb_typeof(x.el -> 'BILLCREDITPERIOD') <> 'null'
                        and cdm.tally_text(x.el -> 'BILLCREDITPERIOD') is distinct from '', false) as cp_present,
               cdm.parse_days(cdm.tally_text(x.el -> 'BILLCREDITPERIOD')) as cp
          from %1$s.aiba_cdm_sl s
         cross join lateral jsonb_array_elements(case jsonb_typeof(s.bill_allocations)
                  when 'array' then s.bill_allocations when 'object' then jsonb_build_array(s.bill_allocations)
                  else '[]'::jsonb end) with ordinality x(el, ord)
         where s.posts and s.amount is not null)
      select e.*,
             e.is_obj and e.kind is not null and (e.kind = 'on_account' or e.bill_name is not null) and e.amount is not null
               as readable,
             case when e.bd_present then e.bd else e.date end as bd_eff,          -- absent BILLDATE = the voucher date
             case when not e.cp_present then 'absent' when e.cp is not null then 'ok' else 'bad' end as cp_state
        from e$q$, v_tmp);

    -- Bills = (party ledger, bill name) over the readable non-On-Account allocations of bill-wise parties. origin,
    -- original, open; bill date of the earliest New Ref (Advance if none); due date from the New Ref's period, else
    -- the party's, else none; an unreadable period at either level gives none; duplicate New Refs whose bill dates or
    -- periods differ give none (warn duplicate_new_ref). credit_days is the period used (A1-2).
    execute format($q$create temp table aiba_cdm_bx on commit drop as
      with b as (
        select e.ledger_id, e.ledger_guid, e.bill_name,
               case when bool_or(e.kind = 'new_ref') then 'new_ref' when bool_or(e.kind = 'advance') then 'advance'
                    else 'none' end as origin,
               coalesce(sum(e.amount) filter (where e.kind in ('new_ref', 'advance')), 0) as original,
               sum(e.amount) as open, max(e.v_ingested) as ing, max(e.v_updated) as upd,
               count(*) filter (where e.kind = 'new_ref') as nr_n,
               count(distinct coalesce(e.bd_eff::text, 'null')) filter (where e.kind = 'new_ref') as nr_bd_n,
               count(distinct case when e.cp_state = 'ok' then e.cp::text else e.cp_state end)
                 filter (where e.kind = 'new_ref') as nr_cp_n,
               (array_agg(e.bd_eff order by e.date nulls last, e.voucher_guid, e.line_no, e.ord)
                  filter (where e.kind = 'new_ref'))[1] as nr_bd,
               (array_agg(e.cp_state order by e.date nulls last, e.voucher_guid, e.line_no, e.ord)
                  filter (where e.kind = 'new_ref'))[1] as nr_cp_state,
               (array_agg(e.cp order by e.date nulls last, e.voucher_guid, e.line_no, e.ord)
                  filter (where e.kind = 'new_ref'))[1] as nr_cp,
               (array_agg(e.bd_eff order by e.date nulls last, e.voucher_guid, e.line_no, e.ord)
                  filter (where e.kind = 'advance'))[1] as adv_bd
          from %1$s.aiba_cdm_el e
         where e.bw_party and e.readable and e.kind <> 'on_account'
         group by e.ledger_id, e.ledger_guid, e.bill_name),
      p as (
        select m.guid,
               coalesce(jsonb_typeof(m.data -> 'BILLCREDITPERIOD') <> 'null'
                        and cdm.tally_text(m.data -> 'BILLCREDITPERIOD') is distinct from '', false) as cp_present,
               cdm.parse_days(cdm.tally_text(m.data -> 'BILLCREDITPERIOD')) as cp
          from %1$s.aiba_cdm_m m where m.master_type = 'ledger'),
      c as (
        select b.*, case b.origin when 'new_ref' then b.nr_bd when 'advance' then b.adv_bd end as bill_date,
               b.nr_n > 1 and (b.nr_bd_n > 1 or b.nr_cp_n > 1) as dup, p.cp_present as p_cp_present, p.cp as p_cp
          from b left join p on p.guid = b.ledger_guid),
      d as (
        select c.*,
               case when c.origin = 'new_ref' and c.bill_date is not null and not c.dup then
                 case when c.nr_cp_state = 'ok' then 'bill'
                      when c.nr_cp_state = 'absent' and coalesce(c.p_cp_present, false) and c.p_cp is not null
                        then 'party_default' end end as dorig
          from c)
      select d.*, case d.dorig when 'bill' then d.nr_cp when 'party_default' then d.p_cp end as credit_days
        from d$q$, v_tmp);
    execute 'create temp table aiba_cdm_bill (like cdm.bill) on commit drop';
    execute format($q$insert into %1$s.aiba_cdm_bill (id, business_id, link_id, source_system, source_record_id, ingested_at,
        source_updated_at, party_ledger_id, bill_name, origin, bill_date, credit_days, due_date, due_date_origin,
        original_amount, open_amount)
      select md5($1::text || '|bill|' || x.ledger_guid || ':B:' || x.bill_name)::uuid, $2, $1, 'tally',
             x.ledger_guid || ':B:' || x.bill_name, x.ing, x.upd, x.ledger_id, x.bill_name, x.origin, x.bill_date,
             x.credit_days, x.bill_date + x.credit_days, coalesce(x.dorig, 'none'), x.original, x.open
        from %1$s.aiba_cdm_bx x$q$, v_tmp)
      using p_link_id, v_business;
    execute 'create temp table aiba_cdm_bill_allocation (like cdm.bill_allocation) on commit drop';
    execute format($q$insert into %1$s.aiba_cdm_bill_allocation (id, business_id, link_id, source_system, source_record_id,
        ingested_at, source_updated_at, voucher_id, voucher_line_id, party_ledger_id, bill_id, kind, bill_name, date, amount,
        alloc_no)
      select md5($1::text || '|bill_allocation|' || e.k)::uuid, $2, $1, 'tally', e.k, e.v_ingested, e.v_updated,
             md5($1::text || '|voucher|' || e.voucher_guid)::uuid,
             md5($1::text || '|voucher_line|' || e.voucher_guid || ':L' || e.line_no)::uuid, e.ledger_id,
             case when e.kind <> 'on_account' then md5($1::text || '|bill|' || e.ledger_guid || ':B:' || e.bill_name)::uuid end,
             e.kind, e.bill_name, e.date, e.amount, e.ord
        from %1$s.aiba_cdm_el e
       where e.bw_party and e.readable$q$, v_tmp)
      using p_link_id, v_business;

    -- 5. Publish. Deletes first (children first: bill_allocation, voucher_line, voucher, bill, ledger), then upserts
    -- parents first (ledger, voucher, voucher_line, bill, bill_allocation), writing only rows that differ; inserts and
    -- updates counted with xmax = 0. An allocation whose bill changes is deleted and re-inserted, because its old bill
    -- may be deleted before the upsert (bill_allocation.bill_id has no ON DELETE).
    -- The foreign-key checks and cascades these writes fire run cached plans; a generic one built while an earlier, small
    -- link was mapped in this session would scan a whole parent table per row of a large link. So the publish plans
    -- them for each call (custom plans), and the caller's setting is restored right after (also undone on error).
    v_pcm := current_setting('plan_cache_mode');
    perform set_config('plan_cache_mode', 'force_custom_plan', true);
    execute format('delete from cdm.bill_allocation t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_bill_allocation d
                                       where d.id = t.id and d.bill_id is not distinct from t.bill_id)', v_tmp) using p_link_id;
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    execute format('delete from cdm.voucher_line t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_voucher_line d where d.id = t.id)', v_tmp) using p_link_id;
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    execute format('delete from cdm.voucher t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_voucher d where d.id = t.id)', v_tmp) using p_link_id;
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    execute format('delete from cdm.bill t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_bill d where d.id = t.id)', v_tmp) using p_link_id;
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    execute format('delete from cdm.ledger t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_ledger d where d.id = t.id)', v_tmp) using p_link_id;
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    -- One upsert per table over all its columns (from the catalog, so the column lists cannot drift from M9).
    foreach v_tab in array array['ledger', 'voucher', 'voucher_line', 'bill', 'bill_allocation'] loop
      select string_agg(quote_ident(a.attname), ', ' order by a.attnum),
             string_agg(format('%1$I = excluded.%1$I', a.attname), ', ' order by a.attnum) filter (where a.attname <> 'id'),
             string_agg('t.' || quote_ident(a.attname), ', ' order by a.attnum) filter (where a.attname <> 'id'),
             string_agg('excluded.' || quote_ident(a.attname), ', ' order by a.attnum) filter (where a.attname <> 'id')
        into v_cols, v_set, v_old, v_new
        from pg_catalog.pg_attribute a
       where a.attrelid = ('cdm.' || v_tab)::regclass and a.attnum > 0 and not a.attisdropped;
      execute format($q$with u as (
          insert into cdm.%2$I as t (%3$s) select %3$s from %1$s.aiba_cdm_%2$s d
          on conflict (id) do update set %4$s where (%5$s) is distinct from (%6$s)
          returning (t.xmax = 0) as ins)
        select count(*) filter (where u.ins), count(*) filter (where not u.ins) from u$q$,
        v_tmp, v_tab, v_cols, v_set, v_old, v_new) into v_k, v_k2;
      v_ins := v_ins + v_k;
      v_upd := v_upd + v_k2;
    end loop;
    perform set_config('plan_cache_mode', v_pcm, true);

    -- Step 6 reads this link's published rows from per-call copies, analyzed (performance only: the same rows, read
    -- after the upserts). The planner's statistics on cdm.* cannot count rows written earlier in this transaction, so
    -- `link_id = $1` on cdm.* can be estimated at 1 row and the checks' joins turn quadratic on a large link.
    execute format($q$
      create temp table aiba_cdm_p_ledger on commit drop as select * from cdm.ledger t where t.link_id = %2$L;
      create temp table aiba_cdm_p_voucher on commit drop as select * from cdm.voucher t where t.link_id = %2$L;
      create temp table aiba_cdm_p_voucher_line on commit drop as select * from cdm.voucher_line t where t.link_id = %2$L;
      create temp table aiba_cdm_p_bill on commit drop as select * from cdm.bill t where t.link_id = %2$L;
      create temp table aiba_cdm_p_bill_allocation on commit drop as select * from cdm.bill_allocation t where t.link_id = %2$L;
      analyze %1$s.aiba_cdm_p_ledger, %1$s.aiba_cdm_p_voucher, %1$s.aiba_cdm_p_voucher_line, %1$s.aiba_cdm_p_bill,
        %1$s.aiba_cdm_p_bill_allocation$q$, v_tmp, p_link_id);

    -- 6. Checks (spec §Reconciliation checks) on the rows just written, into aiba_cdm_subj / aiba_cdm_issue.
    -- One subject row per check, area and subject; one issue row per area the failing subject touches.
    -- W = the 6 ledger areas; an unresolved or unclassified ledger counts as W.
    -- C3 ledger_classified: each ledger with class null, all 6 ledger areas, count-only.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C3', w.area, l.source_record_id from %1$s.aiba_cdm_p_ledger l
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
       where l.link_id = $1 and l.account_class is null$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C3', w.area, 'fail', l.class_issue, 'ledger', l.source_record_id, l.source_record_id, l.name,
             jsonb_build_object('group', l.group_name)
        from %1$s.aiba_cdm_p_ledger l
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
       where l.link_id = $1 and l.account_class is null$q$, v_tmp) using p_link_id;
    -- C1 ledger_closing: each classified ledger, area of its class: closing = opening + Σ voucher_line.amount.
    -- An unreadable balance gives one issue (unreadable_balance) keeping the readable side; difference null (A1-5, A1-9).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C1', cdm.class_area(l.account_class), l.source_record_id from %1$s.aiba_cdm_p_ledger l
       where l.link_id = $1 and l.account_class is not null$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      with s as (
        select x.ledger_id, sum(x.amount) as amt, count(*) as n from %1$s.aiba_cdm_p_voucher_line x
         where x.link_id = $1 and x.ledger_id is not null group by x.ledger_id),
      c as (
        select l.source_record_id, l.name, l.account_class, l.opening_balance, l.tally_closing_balance,
               coalesce(s.amt, 0) as lines, coalesce(s.n, 0) as n, l.opening_balance + coalesce(s.amt, 0) as act
          from %1$s.aiba_cdm_p_ledger l left join s on s.ledger_id = l.id
         where l.link_id = $1 and l.account_class is not null)
      select 'C1', cdm.class_area(c.account_class), 'fail',
             case when c.opening_balance is null or c.tally_closing_balance is null then 'unreadable_balance'
                  else 'ledger_closing' end,
             'ledger', c.source_record_id, c.source_record_id, c.name, c.tally_closing_balance, c.act,
             c.tally_closing_balance - c.act,
             case when c.opening_balance is null or c.tally_closing_balance is null
                  then jsonb_build_object('opening_readable', c.opening_balance is not null,
                                          'closing_readable', c.tally_closing_balance is not null)
                  else jsonb_build_object('opening', c.opening_balance, 'lines_sum', c.lines, 'lines', c.n) end
        from c
       where c.opening_balance is null or c.tally_closing_balance is null or c.tally_closing_balance <> c.act$q$, v_tmp)
      using p_link_id;
    -- C2 ledger_known: each posting line with ledger_id null, W; expected 0, actual = amount.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C2', w.area, x.source_record_id from %1$s.aiba_cdm_p_voucher_line x
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
       where x.link_id = $1 and x.ledger_id is null$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      select 'C2', w.area, 'fail', case when coalesce(n.n, 0) > 1 then 'ledger_ambiguous' else 'ledger_missing' end,
             'voucher_line', x.source_record_id, x.source_record_id, x.ledger_name, 0, x.amount, 0 - x.amount,
             jsonb_build_object('line_no', x.line_no)
        from %1$s.aiba_cdm_p_voucher_line x
        left join %1$s.aiba_cdm_ln n on n.name = x.ledger_name
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
       where x.link_id = $1 and x.ledger_id is null$q$, v_tmp) using p_link_id;
    -- C4 voucher_type_known: each non-cancelled, non-optional voucher with base null; areas a4; count-only.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select distinct 'C4', a.area, v.source_record_id from %1$s.aiba_cdm_p_voucher v
        join %1$s.aiba_cdm_va va on va.voucher_guid = v.source_record_id
       cross join unnest(va.a4) a(area)
       where v.link_id = $1 and v.base_type is null and not v.is_cancelled and not v.is_optional$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C4', s.area, 'fail', c.type_issue, 'voucher', s.subject_key, s.subject_key, v.voucher_number,
             jsonb_build_object('voucher_type', v.voucher_type)
        from %1$s.aiba_cdm_subj s
        join %1$s.aiba_cdm_p_voucher v on v.link_id = $1 and v.source_record_id = s.subject_key
        join %1$s.aiba_cdm_vc c on c.guid = s.subject_key
       where s.check_code = 'C4'$q$, v_tmp) using p_link_id;
    -- C5 voucher_balanced: each posting voucher, areas a5: Σ line amounts = 0; expected 0, actual = Σ.
    -- C8 voucher_date_present: each posting voucher (03a: stock-only vouchers touch no ledger area), areas a5.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select distinct k.code, a.area, v.source_record_id from %1$s.aiba_cdm_p_voucher v
        join %1$s.aiba_cdm_va va on va.voucher_guid = v.source_record_id
       cross join unnest(va.a5) a(area)
       cross join (values ('C5'), ('C8')) k(code)
       where v.link_id = $1 and v.posts_ledgers$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      with t as (
        select x.voucher_id, sum(x.amount) as amt from %1$s.aiba_cdm_p_voucher_line x where x.link_id = $1 group by x.voucher_id)
      select 'C5', s.area, 'fail', 'voucher_balanced', 'voucher', s.subject_key, s.subject_key, v.voucher_number,
             0, coalesce(t.amt, 0), 0 - coalesce(t.amt, 0), jsonb_build_object('voucher_type', v.voucher_type)
        from %1$s.aiba_cdm_subj s
        join %1$s.aiba_cdm_p_voucher v on v.link_id = $1 and v.source_record_id = s.subject_key
        left join t on t.voucher_id = v.id
       where s.check_code = 'C5' and coalesce(t.amt, 0) <> 0$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C8', s.area, 'fail', 'voucher_date_present', 'voucher', s.subject_key, s.subject_key, v.voucher_number,
             jsonb_build_object('voucher_type', v.voucher_type)
        from %1$s.aiba_cdm_subj s
        join %1$s.aiba_cdm_p_voucher v on v.link_id = $1 and v.source_record_id = s.subject_key
       where s.check_code = 'C8' and v.date is null$q$, v_tmp) using p_link_id;
    -- C6 line_sign: each posting line with is_debit not null and amount <> 0, area of its ledger: (amount < 0) = is_debit.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C6', a.area, x.source_record_id from %1$s.aiba_cdm_p_voucher_line x
        left join %1$s.aiba_cdm_p_ledger l on l.id = x.ledger_id
       cross join unnest(case when l.account_class is null
                              then array['sales','purchases','party_balances','bills','cash_bank','other']
                              else array[cdm.class_area(l.account_class)] end) a(area)
       where x.link_id = $1 and x.is_debit is not null and x.amount <> 0$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C6', s.area, 'fail', 'line_sign', 'voucher_line', s.subject_key, s.subject_key, x.ledger_name,
             jsonb_build_object('is_debit', x.is_debit, 'amount', x.amount)
        from %1$s.aiba_cdm_subj s
        join %1$s.aiba_cdm_p_voucher_line x on x.link_id = $1 and x.source_record_id = s.subject_key
       where s.check_code = 'C6' and (x.amount < 0) <> x.is_debit$q$, v_tmp) using p_link_id;
    -- C7 line_amount_present: each source line of a posting voucher with amount null (not stored), area of its ledger.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C7', a.area, s.voucher_guid || ':L' || s.line_no from %1$s.aiba_cdm_sl s
       cross join unnest(case when s.account_class is null
                              then array['sales','purchases','party_balances','bills','cash_bank','other']
                              else array[cdm.class_area(s.account_class)] end) a(area)
       where s.posts and s.amount is null$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C7', s.area, 'fail', 'line_amount_present', 'voucher_line', s.subject_key, s.subject_key, l.ledger_name,
             jsonb_build_object('line_no', l.line_no)
        from %1$s.aiba_cdm_subj s
        join %1$s.aiba_cdm_sl l on l.voucher_guid || ':L' || l.line_no = s.subject_key
       where s.check_code = 'C7'$q$, v_tmp);
    -- C9 copy_parity, all 7 areas (A1-4, A1-11): per (voucher_type, month) count and Σ amount of the copy's
    -- non-deleted vouchers vs cdm.voucher (matched as `is not distinct from` via union + group); plus one company
    -- subject: copy lines of vouchers with posts_ledgers = cdm lines + C7 lines.
    execute format($q$create temp table aiba_cdm_c9 on commit drop as
      select x.vt, x.mon, sum(x.c_n) as c_n, sum(x.c_amt) as c_amt, sum(x.d_n) as d_n, sum(x.d_amt) as d_amt
        from (select v.voucher_type as vt, date_trunc('month', v.date)::date as mon, count(*) as c_n,
                     coalesce(sum(v.amount), 0) as c_amt, 0 as d_n, 0 as d_amt
                from %1$s.aiba_cdm_v v where not v.is_deleted group by 1, 2
              union all
              select v.voucher_type, date_trunc('month', v.date)::date, 0, 0, count(*), coalesce(sum(v.amount), 0)
                from %1$s.aiba_cdm_p_voucher v where v.link_id = $1 group by 1, 2) x
       group by x.vt, x.mon$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C9', a.area, k.key
        from (select 'g:' || coalesce(quote_literal(c.vt), 'null') || ':' || coalesce(c.mon::text, 'null') as key
                from %1$s.aiba_cdm_c9 c
              union all select 'company') k
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other','stock']) a(area)$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      select 'C9', a.area, 'fail', 'copy_parity', 'voucher_type',
             'g:' || coalesce(quote_literal(c.vt), 'null') || ':' || coalesce(c.mon::text, 'null'), null, c.vt,
             c.c_amt, c.d_amt, c.c_amt - c.d_amt,
             jsonb_build_object('month', c.mon, 'expected_count', c.c_n, 'actual_count', c.d_n)
        from %1$s.aiba_cdm_c9 c
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other','stock']) a(area)
       where c.c_n <> c.d_n or c.c_amt <> c.d_amt$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C9', a.area, 'fail', 'copy_parity', 'company', 'company', null, null,
             jsonb_build_object('source_lines', k.src, 'cdm_lines', k.cdm, 'c7_lines', k.c7)
        from (select (select count(*) from %1$s.aiba_cdm_l l
                        join %1$s.aiba_cdm_p_voucher v on v.link_id = $1 and v.source_record_id = l.voucher_guid and v.posts_ledgers) as src,
                     (select count(*) from %1$s.aiba_cdm_p_voucher_line x where x.link_id = $1) as cdm,
                     (select count(distinct s.subject_key) from %1$s.aiba_cdm_subj s where s.check_code = 'C7') as c7) k
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other','stock']) a(area)
       where k.src <> k.cdm + k.c7$q$, v_tmp) using p_link_id;
    -- B1-B6, area bills. Parties = classified customer or supplier ledgers; bill-wise = ISBILLWISEON Yes.
    -- B1 bills_vs_balance: each bill-wise party: closing = Σ open bills + Σ on-account allocations. An unreadable
    -- party BILLCREDITPERIOD is a B1 warn (A1-5).
    -- B2 opening_bills_missing: each bill-wise party: opening readable and = 0 (unreadable: unreadable_balance, A1-11).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select k.code, 'bills', l.source_record_id from %1$s.aiba_cdm_p_ledger l cross join (values ('B1'), ('B2')) k(code)
       where l.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      with ob as (select b.party_ledger_id, sum(b.open_amount) as amt from %1$s.aiba_cdm_p_bill b where b.link_id = $1
                   group by b.party_ledger_id),
      oa as (select a.party_ledger_id, sum(a.amount) as amt from %1$s.aiba_cdm_p_bill_allocation a
              where a.link_id = $1 and a.kind = 'on_account' group by a.party_ledger_id),
      c as (select l.source_record_id, l.name, l.tally_closing_balance, coalesce(ob.amt, 0) as bills,
                   coalesce(oa.amt, 0) as on_account, coalesce(ob.amt, 0) + coalesce(oa.amt, 0) as act
              from %1$s.aiba_cdm_p_ledger l left join ob on ob.party_ledger_id = l.id left join oa on oa.party_ledger_id = l.id
             where l.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise)
      select 'B1', 'bills', 'fail',
             case when c.tally_closing_balance is null then 'unreadable_balance' else 'bills_vs_balance' end,
             'party', c.source_record_id, c.source_record_id, c.name, c.tally_closing_balance, c.act,
             c.tally_closing_balance - c.act, jsonb_build_object('open_bills', c.bills, 'on_account', c.on_account)
        from c where c.tally_closing_balance is null or c.tally_closing_balance <> c.act$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'B1', 'bills', 'warn', 'bills_vs_balance', 'party', l.source_record_id, l.source_record_id, l.name,
             jsonb_build_object('field', 'BILLCREDITPERIOD')
        from %1$s.aiba_cdm_p_ledger l join %1$s.aiba_cdm_m m on m.guid = l.source_record_id and m.master_type = 'ledger'
       where l.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise
         and l.default_credit_days is null and jsonb_typeof(m.data -> 'BILLCREDITPERIOD') <> 'null'
         and cdm.tally_text(m.data -> 'BILLCREDITPERIOD') is distinct from ''$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference)
      select 'B2', 'bills', 'fail',
             case when l.opening_balance is null then 'unreadable_balance' else 'opening_bills_missing' end,
             'party', l.source_record_id, l.source_record_id, l.name, 0, l.opening_balance, 0 - l.opening_balance
        from %1$s.aiba_cdm_p_ledger l
       where l.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise
         and (l.opening_balance is null or l.opening_balance <> 0)$q$, v_tmp) using p_link_id;
    -- B3 bill_ref_readable: each allocation element of a bill-wise party: an object, BILLTYPE known, NAME present
    -- unless On Account, AMOUNT readable (unreadable AMOUNT: unreadable_amount). Warns: an unreadable BILLDATE or
    -- bill BILLCREDITPERIOD, and an element on any other line (allocation_on_non_party).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B3', 'bills', e.k from %1$s.aiba_cdm_el e where e.bw_party$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'B3', 'bills', 'fail',
             case when e.is_obj and e.kind is not null and (e.kind = 'on_account' or e.bill_name is not null)
                  then 'unreadable_amount' else 'bill_ref_readable' end,
             'bill_allocation', e.k, e.k, e.bill_name,
             jsonb_build_object('field', case when not e.is_obj then 'element' when e.kind is null then 'BILLTYPE'
                                              when e.kind <> 'on_account' and e.bill_name is null then 'NAME' else 'AMOUNT' end)
        from %1$s.aiba_cdm_el e where e.bw_party and not e.readable
      union all
      select 'B3', 'bills', 'warn', 'bill_ref_readable', 'bill_allocation', e.k, e.k, e.bill_name,
             jsonb_build_object('field', 'BILLDATE')
        from %1$s.aiba_cdm_el e
       where e.bw_party and e.readable and e.kind in ('new_ref', 'advance') and e.bd_present and e.bd is null
      union all
      select 'B3', 'bills', 'warn', 'bill_ref_readable', 'bill_allocation', e.k, e.k, e.bill_name,
             jsonb_build_object('field', 'BILLCREDITPERIOD')
        from %1$s.aiba_cdm_el e where e.bw_party and e.readable and e.kind = 'new_ref' and e.cp_state = 'bad'
      union all
      select 'B3', 'bills', 'warn', 'allocation_on_non_party', 'bill_allocation', e.k, e.k, e.bill_name, '{}'::jsonb
        from %1$s.aiba_cdm_el e where not e.bw_party$q$, v_tmp);
    -- B4 allocation_sum: each posting line on a bill-wise party: Σ allocation amounts (no allocations = 0; an unreadable
    -- amount leaves the sum null) = the line amount; expected = Σ allocations, actual = line amount (A1-5).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B4', 'bills', x.source_record_id from %1$s.aiba_cdm_p_voucher_line x join %1$s.aiba_cdm_p_ledger l on l.id = x.ledger_id
       where x.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      with s as (
        select e.voucher_guid || ':L' || e.line_no as k, sum(e.amount) as amt, bool_or(e.amount is null) as bad,
               count(*) as n
          from %1$s.aiba_cdm_el e where e.bw_party group by e.voucher_guid, e.line_no),
      c as (
        select x.source_record_id, x.ledger_name, x.amount, coalesce(s.n, 0) as n,
               case when coalesce(s.bad, false) then null else coalesce(s.amt, 0) end as expected
          from %1$s.aiba_cdm_subj j
          join %1$s.aiba_cdm_p_voucher_line x on x.link_id = $1 and x.source_record_id = j.subject_key
          left join s on s.k = x.source_record_id
         where j.check_code = 'B4')
      select 'B4', 'bills', 'fail', 'allocation_sum', 'voucher_line', c.source_record_id, c.source_record_id, c.ledger_name,
             c.expected, c.amount, c.expected - c.amount, jsonb_build_object('allocations', c.n)
        from c where c.expected is null or c.expected <> c.amount$q$, v_tmp) using p_link_id;
    -- B5 agst_ref_matched: each bill: origin <> none (expected = open, actual 0). Warn duplicate_new_ref (A1-5).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B5', 'bills', b.source_record_id from %1$s.aiba_cdm_p_bill b where b.link_id = $1$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      select 'B5', 'bills', 'fail', 'agst_ref_matched', 'bill', b.source_record_id, b.source_record_id, b.bill_name,
             b.open_amount, 0, b.open_amount, '{}'::jsonb
        from %1$s.aiba_cdm_p_bill b where b.link_id = $1 and b.origin = 'none'
      union all
      select 'B5', 'bills', 'warn', 'duplicate_new_ref', 'bill', x.ledger_guid || ':B:' || x.bill_name,
             x.ledger_guid || ':B:' || x.bill_name, x.bill_name, null, null, null, jsonb_build_object('new_refs', x.nr_n)
        from %1$s.aiba_cdm_bx x where x.dup$q$, v_tmp) using p_link_id;
    -- B6 no_bill_detail: each non-bill-wise party: always passes; info issue with actual = its closing balance.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B6', 'bills', l.source_record_id from %1$s.aiba_cdm_p_ledger l
       where l.link_id = $1 and l.account_class in ('customer', 'supplier') and not l.is_bill_wise$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, actual)
      select 'B6', 'bills', 'info', 'no_bill_detail', 'party', l.source_record_id, l.source_record_id, l.name,
             l.tally_closing_balance
        from %1$s.aiba_cdm_p_ledger l
       where l.link_id = $1 and l.account_class in ('customer', 'supplier') and not l.is_bill_wise$q$, v_tmp) using p_link_id;

    -- 7. Guard: every pull that writes this company updates replica_state in the same transaction, so an unchanged
    -- last_run_id means every read above came from one landing state.
    select s.last_run_id into v_guard from app.replica_state s where s.link_id = p_link_id;
    if not found or v_guard is distinct from v_r0_run then
      raise exception using errcode = 'AIB21', message = 'replica changed during mapping';
    end if;

    -- 8. Publish the answers. area_check: one row per (area, check code) a built check can reach, also with 0
    -- subjects (A1-3); check_issue: at most 200 per area and check code, fail rows first, then warn, then info (A1-13);
    -- inside each, largest |difference| first, then by name.
    execute format($q$insert into cdm.area_check (run_id, link_id, business_id, area, check_code, formula_version, passed,
        checked_count, failed_count, abs_difference)
      select $1, $2, $3, p.area, p.code, p.code || '.v1', coalesce(f.failed, 0) = 0, coalesce(s.checked, 0),
             coalesce(f.failed, 0), f.absd
        from (select c.code, w.area from unnest(array['C1','C2','C3','C4','C5','C6','C7','C8']) c(code)
               cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
              union all
              select 'C9', w.area from unnest(array['sales','purchases','party_balances','bills','cash_bank','other','stock']) w(area)
              union all
              select b.code, 'bills' from unnest(array['B1','B2','B3','B4','B5','B6']) b(code)
             ) p
        left join (select x.check_code, x.area, count(distinct x.subject_key) as checked from %1$s.aiba_cdm_subj x
                    group by x.check_code, x.area) s on s.check_code = p.code and s.area = p.area
        left join (select i.check_code, i.area, count(distinct i.subject_key) as failed, sum(abs(i.difference)) as absd
                     from %1$s.aiba_cdm_issue i where i.severity = 'fail'
                    group by i.check_code, i.area) f on f.check_code = p.code and f.area = p.area$q$, v_tmp)
      using p_run_id, p_link_id, v_business;
    execute format($q$insert into cdm.check_issue (run_id, link_id, business_id, area, check_code, severity, issue_code,
        subject_kind, subject_record_id, subject_name, expected, actual, difference, detail)
      select $1, $2, $3, i.area, i.check_code, i.severity, i.issue_code, i.subject_kind, i.subject_record_id, i.subject_name,
             i.expected, i.actual, i.difference, coalesce(i.detail, '{}'::jsonb)
        from (select x.*, row_number() over (partition by x.area, x.check_code
                                             order by case x.severity when 'fail' then 1 when 'warn' then 2 else 3 end,
                                                      abs(x.difference) desc nulls last, x.subject_name, x.subject_key) as rn
                from %1$s.aiba_cdm_issue x) i
       where i.rn <= 200$q$, v_tmp)
      using p_run_id, p_link_id, v_business;
    -- area_result: only rows whose answer changed are written (run_id, published_at follow).
    execute format($q$insert into app.area_result as r (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
      select $1, $2, a.area,
             a.area <> 'stock'                                         -- 03a: stock is not_built
               and not exists (select from %1$s.aiba_cdm_issue i where i.area = a.area and i.severity = 'fail'),
             case when a.area = 'stock' then 'not_built' end,
             case when a.area = 'stock' then 0
                  else (select count(*) from %1$s.aiba_cdm_issue i where i.area = a.area and i.severity = 'fail') end,
             $3, clock_timestamp()
        from unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) a(area)
      on conflict (link_id, area) do update set business_id = excluded.business_id, passed = excluded.passed,
          reason = excluded.reason, issue_count = excluded.issue_count, run_id = excluded.run_id, published_at = excluded.published_at
        where (r.passed, r.reason, r.issue_count) is distinct from (excluded.passed, excluded.reason, excluded.issue_count)$q$, v_tmp)
      using p_link_id, v_business, p_run_id;
    v_end := clock_timestamp();
    insert into app.mapping_state as m (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status,
        last_error_sqlstate, src_fingerprint, published_run_id, published_version, published_at, mapped_replica_run_id, mapped_as_of)
    values (p_link_id, v_business, v_r0_run, p_run_id, v_end, 'mapped', null, v_fp, p_run_id, v_version, v_end, v_r0_run, v_r0_as_of)
    on conflict (link_id) do update set business_id = excluded.business_id, seen_replica_run_id = excluded.seen_replica_run_id,
        last_run_id = excluded.last_run_id, last_attempt_at = excluded.last_attempt_at, last_status = excluded.last_status,
        last_error_sqlstate = excluded.last_error_sqlstate, src_fingerprint = excluded.src_fingerprint,
        published_run_id = excluded.published_run_id, published_version = excluded.published_version,
        published_at = excluded.published_at, mapped_replica_run_id = excluded.mapped_replica_run_id,
        mapped_as_of = excluded.mapped_as_of;

    -- 9. Link run. lag_seconds (cause changed only) = now − the pull's finished_at P, rounded up.
    select count(*) into v_passed from app.area_result r where r.link_id = p_link_id and r.passed;
    v_end := clock_timestamp();
    if p_cause = 'changed' then
      v_lag := ceil(extract(epoch from v_end - cdm.src_pull_finished_at(v_r0_run, p_link_id)))::int;
    end if;
    insert into cdm.mapping_link_run (run_id, link_id, business_id, status, cause, error_sqlstate, mapping_version, replica_run_id,
        mapped_as_of, rows_inserted, rows_updated, rows_deleted, areas_passed, duration_ms, lag_seconds, finished_at)
    values (p_run_id, p_link_id, v_business, 'mapped', p_cause, null, v_version, v_r0_run, v_r0_as_of, v_ins, v_upd, v_del,
        v_passed, ceil(extract(epoch from v_end - v_t0) * 1000)::int, v_lag, v_end);
    return 'mapped';
  exception
    when query_canceled then
      -- A1-12(c): statement_timeout (57014; `others` does not catch it). Steps 3-9 and every setting changed inside
      -- this block (plan_cache_mode) are rolled back with the subtransaction; the link fails (5-minute wait) and
      -- run_mapping starts no further link. The timer fires once per statement, so the bookkeeping below can finish.
      get stacked diagnostics v_state = returned_sqlstate;
      v_status := 'failed';
    when others then
      -- steps 3-9 are rolled back; AIB21 = the replica moved (retry at once), anything else = failed (retry after 5 min)
      get stacked diagnostics v_state = returned_sqlstate;
      v_status := case when v_state = 'AIB21' then 'retry' else 'failed' end;
  end;

  -- Bookkeeping outside the rolled-back work: the published fields and seen_replica_run_id stay.
  insert into app.mapping_state as m (link_id, business_id, last_run_id, last_attempt_at, last_status, last_error_sqlstate)
  values (p_link_id, v_business, p_run_id, clock_timestamp(), v_status, v_state)
  on conflict (link_id) do update set last_run_id = excluded.last_run_id, last_attempt_at = excluded.last_attempt_at,
      last_status = excluded.last_status, last_error_sqlstate = excluded.last_error_sqlstate;
  insert into cdm.mapping_link_run (run_id, link_id, business_id, status, cause, error_sqlstate, mapping_version, replica_run_id,
      duration_ms, finished_at)
  values (p_run_id, p_link_id, v_business, v_status, p_cause, v_state, v_version, v_r0_run,
      ceil(extract(epoch from clock_timestamp() - v_t0) * 1000)::int, clock_timestamp());
  return v_status;
end $$;

-- cdm.run_mapping: the every-minute job (spec §Mapping job). Returns idle | ok | partial | failed | skipped.
create function cdm.run_mapping(p_trigger text default 'cron', p_force boolean default false) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_started timestamptz := clock_timestamp();
  v_version text := app.cdm_mapping_version();
  v_l record;
  v_cause text;
  v_due uuid[] := '{}';
  v_causes text[] := '{}';
  v_run bigint;
  v_res text;
  v_mapped int := 0;
  v_failed int := 0;
  v_status text;
  v_state text;
  v_budget_ms int;
begin
  begin
    -- 1. One run at a time.
    if not pg_try_advisory_xact_lock(hashtextextended('aiba.cdm.run_mapping', 0)) then
      insert into cdm.mapping_run (trigger, started_at, finished_at, status) values (p_trigger, v_started, clock_timestamp(), 'skipped');
      return 'skipped';
    end if;

    -- 2. Eligible links, oldest attempt first; first matching cause. A link that failed < 5 min ago is left alone (unless forced).
    for v_l in
      select l.id, l.source_company_id, s.last_run_id, s.trusted_as_of, m.link_id as m_link, m.published_run_id,
             m.published_version, m.last_status, m.last_attempt_at, m.seen_replica_run_id, m.src_fingerprint
        from app.source_link l
        join app.replica_state s on s.link_id = l.id
        left join app.mapping_state m on m.link_id = l.id
       where l.unlinked_at is null and l.source_system = 'tally' and s.last_trusted_at is not null
         and coalesce(app.consent_open(l.business_id), false)
       order by m.last_attempt_at nulls first, l.id          -- A1-12(b): a slow or failing link cannot hold back the rest
    loop
      v_cause := null;
      if p_force then
        v_cause := 'forced';
      elsif v_l.last_status = 'failed' and v_l.last_attempt_at >= clock_timestamp() - interval '5 minutes' then
        continue;
      elsif v_l.m_link is null or v_l.published_run_id is null then
        v_cause := 'new_link';
      elsif v_l.published_version is distinct from v_version then
        v_cause := 'version';
      elsif v_l.last_status in ('retry', 'failed') then
        v_cause := 'retry';
      elsif v_l.last_run_id is distinct from v_l.seen_replica_run_id then
        if cdm.src_fingerprint(v_l.source_company_id) is distinct from v_l.src_fingerprint then
          v_cause := 'changed';
        else
          -- refresh without mapping: same landing data, newer trusted snapshot (e.g. only the Tally sync time moved)
          update app.mapping_state m set seen_replica_run_id = v_l.last_run_id, mapped_replica_run_id = v_l.last_run_id,
                 mapped_as_of = v_l.trusted_as_of
           where m.link_id = v_l.id;
        end if;
      end if;
      if v_cause is not null then
        v_due := v_due || v_l.id;
        v_causes := v_causes || v_cause;
      end if;
    end loop;

    -- 3. Nothing due: idle, no run row.
    if cardinality(v_due) = 0 then
      return 'idle';
    end if;
    insert into cdm.mapping_run (trigger, started_at, status) values (p_trigger, v_started, 'running') returning id into v_run;
    -- A1-12(a): no new link once the budget since the run began is spent (forced runs: no limit); the links left
    -- over stay due (causes come from state) and the next tick takes them.
    v_budget_ms := coalesce(nullif(current_setting('aiba.cdm_run_budget_ms', true), '')::int, 30000);
    for i in 1 .. cardinality(v_due) loop
      exit when not p_force and clock_timestamp() - v_started >= make_interval(secs => v_budget_ms / 1000.0);
      v_res := cdm.map_link(v_run, v_due[i], v_causes[i]);
      if v_res = 'mapped' then
        v_mapped := v_mapped + 1;
      elsif v_res = 'failed' then
        v_failed := v_failed + 1;
        -- A1-12(c): a link cancelled by statement_timeout (57014) ends the run: no further link is started.
        exit when exists (select from app.mapping_state m
                           where m.link_id = v_due[i] and m.last_run_id = v_run and m.last_error_sqlstate = '57014');
      end if;
    end loop;
    v_status := case when v_mapped = cardinality(v_due) then 'ok'
                     when v_mapped = 0 and v_failed > 0 then 'failed'
                     else 'partial' end;
    update cdm.mapping_run r set status = v_status, finished_at = clock_timestamp() where r.id = v_run;
    return v_status;
  exception when others then
    -- outer handler: the run's work is rolled back; record a failed run with the SQLSTATE only, never re-raise.
    -- query_canceled (57014) is not caught here (`others` excludes it): a cancel outside map_link ends the statement
    -- and pg_cron records it; the next tick starts afresh.
    get stacked diagnostics v_state = returned_sqlstate;
    begin
      insert into cdm.mapping_run (trigger, started_at, finished_at, status, error_sqlstate)
      values (p_trigger, v_started, clock_timestamp(), 'failed', v_state);
    exception when others then
      null;
    end;
    return 'failed';
  end;
end $$;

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
