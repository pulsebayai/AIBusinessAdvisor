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

-- ---- Prune (daily cron). -----------------------------------------------------------------------------------------------
create function cdm.maintain() returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from cdm.mapping_run r where r.started_at < now() - interval '30 days';   -- cascades link runs, checks, issues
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
begin
  select l.business_id, l.source_company_id into v_business, v_company from app.source_link l where l.id = p_link_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'link not found';
  end if;

  begin
    -- 1. Link lock (a purge of this link holds it). Busy: nothing written; the next tick tries again.
    if not pg_try_advisory_xact_lock(hashtextextended('aiba.cdm.link:' || p_link_id::text, 0)) then
      return 'busy';
    end if;

    -- 2. R0: the replica state every read below must come from (checked again by the guard, step 7).
    select s.last_run_id, s.trusted_as_of into v_r0_run, v_r0_as_of from app.replica_state s where s.link_id = p_link_id;
    if not found then
      raise exception using errcode = 'AIB21', message = 'replica state gone';
    end if;

    -- 3. Load the copy (non-deleted masters; all vouchers; lines) and its classification into this call's temp tables.
    v_fp := cdm.src_fingerprint(v_company);
    execute 'drop table if exists pg_temp.aiba_cdm_m, pg_temp.aiba_cdm_v, pg_temp.aiba_cdm_l, pg_temp.aiba_cdm_i,
      pg_temp.aiba_cdm_g, pg_temp.aiba_cdm_t, pg_temp.aiba_cdm_subj, pg_temp.aiba_cdm_issue,
      pg_temp.aiba_cdm_ledger';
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
    -- Vouchers, voucher lines, bills, bill allocations: step 8-9.   -- P2 placeholder

    -- 5. Publish. Deletes first (children first: bill_allocation, voucher_line, voucher, bill, ledger), then upserts
    -- parents first, writing only rows that differ; inserts and updates counted with xmax = 0.
    execute format('delete from cdm.ledger t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_ledger d where d.id = t.id)', v_tmp) using p_link_id;
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    execute format($q$with u as (
        insert into cdm.ledger as t (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
            name, group_name, reserved_group, account_class, class_issue, opening_balance, tally_closing_balance, is_bill_wise,
            default_credit_days, gstin_state)
        select d.id, d.business_id, d.link_id, d.source_system, d.source_record_id, d.ingested_at, d.source_updated_at,
               d.name, d.group_name, d.reserved_group, d.account_class, d.class_issue, d.opening_balance, d.tally_closing_balance,
               d.is_bill_wise, d.default_credit_days, d.gstin_state
          from %1$s.aiba_cdm_ledger d
        on conflict (id) do update set business_id = excluded.business_id, link_id = excluded.link_id,
            source_system = excluded.source_system, source_record_id = excluded.source_record_id,
            ingested_at = excluded.ingested_at, source_updated_at = excluded.source_updated_at, name = excluded.name,
            group_name = excluded.group_name, reserved_group = excluded.reserved_group, account_class = excluded.account_class,
            class_issue = excluded.class_issue, opening_balance = excluded.opening_balance,
            tally_closing_balance = excluded.tally_closing_balance, is_bill_wise = excluded.is_bill_wise,
            default_credit_days = excluded.default_credit_days, gstin_state = excluded.gstin_state
          where (t.business_id, t.link_id, t.source_system, t.source_record_id, t.ingested_at, t.source_updated_at, t.name,
                 t.group_name, t.reserved_group, t.account_class, t.class_issue, t.opening_balance, t.tally_closing_balance,
                 t.is_bill_wise, t.default_credit_days, t.gstin_state)
                is distinct from (excluded.business_id, excluded.link_id, excluded.source_system, excluded.source_record_id,
                 excluded.ingested_at, excluded.source_updated_at, excluded.name, excluded.group_name, excluded.reserved_group,
                 excluded.account_class, excluded.class_issue, excluded.opening_balance, excluded.tally_closing_balance,
                 excluded.is_bill_wise, excluded.default_credit_days, excluded.gstin_state)
        returning (t.xmax = 0) as ins)
      select count(*) filter (where u.ins), count(*) filter (where not u.ins) from u$q$, v_tmp) into v_k, v_k2;
    v_ins := v_ins + v_k;
    v_upd := v_upd + v_k2;

    -- 6. Checks (spec §Reconciliation checks) on the rows just written, into aiba_cdm_subj / aiba_cdm_issue.
    -- One subject row per check, area and subject; one issue row per area the failing subject touches.
    -- C3 ledger_classified: each ledger with class null, all 6 ledger areas, count-only.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C3', w.area, l.source_record_id from cdm.ledger l
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
       where l.link_id = $1 and l.account_class is null$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'C3', w.area, 'fail', l.class_issue, 'ledger', l.source_record_id, l.source_record_id, l.name,
             jsonb_build_object('group', l.group_name)
        from cdm.ledger l
       cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
       where l.link_id = $1 and l.account_class is null$q$, v_tmp) using p_link_id;
    -- C1 ledger_closing: each classified ledger, area of its class. An unreadable balance gives one issue
    -- (unreadable_balance) keeping the readable side; difference null (A1-5, A1-9).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C1', cdm.class_area(l.account_class), l.source_record_id from cdm.ledger l
       where l.link_id = $1 and l.account_class is not null$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      select 'C1', cdm.class_area(l.account_class), 'fail', 'unreadable_balance', 'ledger', l.source_record_id,
             l.source_record_id, l.name, l.tally_closing_balance,
             l.opening_balance,                       -- P2 placeholder: step 8 adds Σ voucher_line.amount of the ledger
             null, jsonb_build_object('opening_readable', l.opening_balance is not null,
                                      'closing_readable', l.tally_closing_balance is not null)
        from cdm.ledger l
       where l.link_id = $1 and l.account_class is not null
         and (l.opening_balance is null or l.tally_closing_balance is null)$q$, v_tmp) using p_link_id;
    -- C1 balance equation (closing = opening + Σ lines): step 8.   -- P2 placeholder

    -- 7. Guard: every pull that writes this company updates replica_state in the same transaction, so an unchanged
    -- last_run_id means every read above came from one landing state.
    select s.last_run_id into v_guard from app.replica_state s where s.link_id = p_link_id;
    if not found or v_guard is distinct from v_r0_run then
      raise exception using errcode = 'AIB21', message = 'replica changed during mapping';
    end if;

    -- 8. Publish the answers. area_check: one row per (area, check code) a built check can reach, also with 0
    -- subjects (A1-3); check_issue: at most 200 per area and check code, largest |difference| first, then by name.
    execute format($q$insert into cdm.area_check (run_id, link_id, business_id, area, check_code, formula_version, passed,
        checked_count, failed_count, abs_difference)
      select $1, $2, $3, p.area, p.code, p.code || '.v1', coalesce(f.failed, 0) = 0, coalesce(s.checked, 0),
             coalesce(f.failed, 0), f.absd
        from (select c.code, w.area from unnest(array['C1','C3']) c(code)    -- P2 placeholder: steps 8-9 add C2, C4-C9, B1-B6
               cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)) p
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
                                             order by abs(x.difference) desc nulls last, x.subject_name, x.subject_key) as rn
                from %1$s.aiba_cdm_issue x) i
       where i.rn <= 200$q$, v_tmp)
      using p_run_id, p_link_id, v_business;
    -- area_result: only rows whose answer changed are written (run_id, published_at follow).
    execute format($q$insert into app.area_result as r (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
      select $1, $2, a.area,
             false,                                                    -- P2 placeholder: no area passes before step 9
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
  exception when others then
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
begin
  begin
    -- 1. One run at a time.
    if not pg_try_advisory_xact_lock(hashtextextended('aiba.cdm.run_mapping', 0)) then
      insert into cdm.mapping_run (trigger, started_at, finished_at, status) values (p_trigger, v_started, clock_timestamp(), 'skipped');
      return 'skipped';
    end if;

    -- 2. Eligible links in id order; first matching cause. A link that failed < 5 min ago is left alone (unless forced).
    for v_l in
      select l.id, l.source_company_id, s.last_run_id, s.trusted_as_of, m.link_id as m_link, m.published_run_id,
             m.published_version, m.last_status, m.last_attempt_at, m.seen_replica_run_id, m.src_fingerprint
        from app.source_link l
        join app.replica_state s on s.link_id = l.id
        left join app.mapping_state m on m.link_id = l.id
       where l.unlinked_at is null and l.source_system = 'tally' and s.last_trusted_at is not null
         and coalesce(app.consent_open(l.business_id), false)
       order by l.id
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
    for i in 1 .. cardinality(v_due) loop
      v_res := cdm.map_link(v_run, v_due[i], v_causes[i]);
      if v_res = 'mapped' then
        v_mapped := v_mapped + 1;
      elsif v_res = 'failed' then
        v_failed := v_failed + 1;
      end if;
    end loop;
    v_status := case when v_mapped = cardinality(v_due) then 'ok'
                     when v_mapped = 0 and v_failed > 0 then 'failed'
                     else 'partial' end;
    update cdm.mapping_run r set status = v_status, finished_at = clock_timestamp() where r.id = v_run;
    return v_status;
  exception when others then
    -- outer handler: the run's work is rolled back; record a failed run with the SQLSTATE only, never re-raise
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
  app.area_status(uuid, timestamptz), metrics.data_status(uuid), metrics.today_checks(uuid),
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
grant execute on function cdm.run_mapping(text, boolean), cdm.maintain() to postgres;

-- ---- Cron (UTC) -----------------------------------------------------------------------------------------------------------
select cron.schedule('aiba-cdm-map', '* * * * *', $$select cdm.run_mapping()$$);
select cron.schedule('aiba-cdm-maintain', '37 20 * * *', $$select cdm.maintain()$$);
