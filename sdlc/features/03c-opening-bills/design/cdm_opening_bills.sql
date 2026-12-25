-- M-03c-2 (03c) `<ts>_cdm_opening_bills.sql`: opening bills (kind opening, no voucher, dated the day before the
-- earliest voucher), listed on-account parts, lines without bill details before a party's first bill detail as on
-- account, checks B2-B4 .v2, Tally's built-in Profit & Loss A/c (A1, R10); mapping version '03c.1'.
-- Exact text: spec §Migration plan M-03c-2. Functions: `create or replace` (same signatures; owners and grants kept);
-- each body is 03b's text (20261224000500) with only the changes the spec names, marked `03c`.

alter table cdm.bill_allocation alter column voucher_id drop not null, alter column voucher_line_id drop not null;
alter table cdm.bill_allocation drop constraint bill_allocation_kind_check;
alter table cdm.bill_allocation add constraint bill_allocation_kind_check
  check (kind in ('new_ref','agst_ref','advance','on_account','opening'));
alter table cdm.bill_allocation add constraint bill_allocation_opening_check check (
  (voucher_id is null) = (voucher_line_id is null)
  and (voucher_id is null) = (source_record_id ~ ':O[1-9][0-9]*$')
  and (kind <> 'opening' or voucher_id is null)
  and (voucher_id is not null or (kind in ('opening','on_account') and date is not null)));

-- cdm.purge_link(uuid): 03b's text with the allocation delete first (opening rows have no voucher to cascade from and
-- would block the bill delete).
create or replace function cdm.purge_link(p_link_id uuid) returns int language plpgsql security definer set search_path = '' as $$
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
  delete from cdm.bill_allocation a where a.link_id = p_link_id;   -- 03c: opening rows have no voucher to cascade from
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.voucher v where v.link_id = p_link_id;           -- cascades voucher_line, bill_allocation
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.bill b where b.link_id = p_link_id;
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.ledger l where l.link_id = p_link_id;
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.item i where i.link_id = p_link_id;             -- 03b (stock_movement cascades from voucher)
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.check_issue i where i.link_id = p_link_id;       -- names and rupee differences
  delete from cdm.area_check c where c.link_id = p_link_id;
  delete from app.area_result r where r.link_id = p_link_id;
  delete from app.mapping_state s where s.link_id = p_link_id;
  return v_n;
end $$;

-- cdm.map_link(bigint, uuid, text): 03b's text plus R2-R7 (opening elements, synthetic on account, B2-B4 .v2) and A1's
-- classification CTE (R10). C1 stays strict (C1.v1) until G-b settles the Profit & Loss A/c closing.
create or replace function cdm.map_link(p_run_id bigint, p_link_id uuid, p_cause text) returns text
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
    execute 'drop table if exists pg_temp.aiba_cdm_item, pg_temp.aiba_cdm_in, pg_temp.aiba_cdm_si,
      pg_temp.aiba_cdm_stock_movement, pg_temp.aiba_cdm_p_item, pg_temp.aiba_cdm_p_stock_movement, pg_temp.aiba_cdm_val';   -- 03b
    execute 'drop table if exists pg_temp.aiba_cdm_oe, pg_temp.aiba_cdm_syn';   -- 03c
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
        select l.*, p.pl,
               case when p.pl then 'Profit & Loss A/c' else g.reserved_group end as reserved_group,
               case when p.pl then 'capital' else g.account_class end as account_class,
               case when l.n > 1 then 'duplicate_name' when p.pl then null
                    when g.group_name is null then 'group_missing' else g.class_issue end as issue
          from l left join %1$s.aiba_cdm_g g on g.group_name = l.grp
          cross join lateral (select l.n = 1 and g.group_name is null and l.name = 'Profit & Loss A/c'
                                     and (l.grp is null or l.grp = 'Primary') as pl) p)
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

    -- 03c opening elements (spec R2-R4): each element of the BILLALLOCATIONS.LIST of a classified, bill-wise customer or
    -- supplier ledger (elements on any other ledger are ignored), 1-based ordinal, id <ledger guid>:O<n>. Type from
    -- BILLTYPE and ISADVANCE (null kind = unreadable); OPENINGBALANCE absent = 0, present and unreadable = null. A
    -- placeholder (no name, not On Account, amount 0) is ignored. od = the opening date (R3): the earliest voucher date
    -- - 1 day (null: no dated voucher). readable = gets a row: od known, amount readable, and On Account, or a name and a
    -- readable BILLDATE (no voucher-date fallback). Source fields: the ledger master's.
    execute format($q$create temp table aiba_cdm_oe on commit drop as
      with e as (
        select d.id as ledger_id, d.source_record_id as ledger_guid, d.source_record_id || ':O' || x.ord as k, x.ord::int as ord,
               m.ingested_at as v_ingested, coalesce(m.synced_at, m.ingested_at) as v_updated,
               (select min(v.date) - 1 from %1$s.aiba_cdm_voucher v) as od,
               nullif(btrim(cdm.tally_text(x.el -> 'BILLTYPE')), '') as t,
               lower(btrim(cdm.tally_text(x.el -> 'ISADVANCE'))) as a,
               nullif(btrim(cdm.tally_text(x.el -> 'NAME')), '') as bill_name,
               case when x.el -> 'OPENINGBALANCE' is null or jsonb_typeof(x.el -> 'OPENINGBALANCE') = 'null'
                         or cdm.tally_text(x.el -> 'OPENINGBALANCE') = '' then 0
                    else cdm.parse_amount(cdm.tally_text(x.el -> 'OPENINGBALANCE')) end as amount,
               cdm.parse_tally_date(btrim(cdm.tally_text(x.el -> 'BILLDATE'))) as bd,
               coalesce(jsonb_typeof(x.el -> 'BILLCREDITPERIOD') <> 'null'
                        and cdm.tally_text(x.el -> 'BILLCREDITPERIOD') is distinct from '', false) as cp_present,
               cdm.parse_days(cdm.tally_text(x.el -> 'BILLCREDITPERIOD')) as cp
          from %1$s.aiba_cdm_ledger d
          join %1$s.aiba_cdm_m m on m.guid = d.source_record_id and m.master_type = 'ledger'
         cross join lateral jsonb_array_elements(case jsonb_typeof(m.data -> 'BILLALLOCATIONS.LIST')
                  when 'array' then m.data -> 'BILLALLOCATIONS.LIST'
                  when 'object' then jsonb_build_array(m.data -> 'BILLALLOCATIONS.LIST')
                  else '[]'::jsonb end) with ordinality x(el, ord)
         where d.account_class in ('customer', 'supplier') and d.is_bill_wise),
      f as (
        select e.*,
               case when e.t is null then case when e.a = 'yes' then 'advance' else 'new_ref' end
                    when e.t = 'New Ref' and e.a is distinct from 'yes' then 'new_ref'
                    when e.t = 'Advance' and e.a is distinct from 'no' then 'advance'
                    when e.t = 'On Account' then 'on_account' end as kind,
               case when not e.cp_present then 'absent' when e.cp is not null then 'ok' else 'bad' end as cp_state
          from e)
      select f.*,
             f.bill_name is null and f.kind is distinct from 'on_account' and coalesce(f.amount = 0, false) as placeholder,
             f.od is not null and f.amount is not null
               and (f.kind = 'on_account' or (f.kind in ('new_ref', 'advance') and f.bill_name is not null and f.bd is not null))
               as readable
        from f$q$, v_tmp);
    -- 03c on account before bill details (spec R7): a bill-wise party's cutoff = the earliest of the opening date (if it
    -- has a non-placeholder opening element) and its earliest posting line whose bill_allocations holds an element. A
    -- posting line on it with an amount and a date, no element, dated before the cutoff is on account (…:A0).
    execute format($q$create temp table aiba_cdm_syn on commit drop as
      with c as (
        select p.ledger_id, min(p.d) as cutoff
          from (select o.ledger_id, o.od as d from %1$s.aiba_cdm_oe o where not o.placeholder
                union all
                select s.ledger_id, s.date from %1$s.aiba_cdm_sl s
                 where s.bw_party and s.posts
                   and (jsonb_typeof(s.bill_allocations) = 'object'
                        or (jsonb_typeof(s.bill_allocations) = 'array' and jsonb_array_length(s.bill_allocations) > 0))) p
         group by p.ledger_id)
      select s.voucher_guid, s.line_no, s.voucher_guid || ':L' || s.line_no || ':A0' as k, s.ledger_id, s.amount, s.date,
             s.v_ingested, s.v_updated
        from %1$s.aiba_cdm_sl s join c on c.ledger_id = s.ledger_id
       where s.bw_party and s.posts and s.amount is not null and s.date is not null and s.date < c.cutoff
         and (s.bill_allocations is null or jsonb_typeof(s.bill_allocations) not in ('array', 'object')
              or s.bill_allocations = '[]'::jsonb)$q$, v_tmp);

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
               count(*) filter (where e.kind = 'new_ref') as nr_n, bool_or(e.op) as has_op,   -- 03c A2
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
          from (select e.ledger_id, e.ledger_guid, e.bill_name, e.kind, e.amount, e.v_ingested, e.v_updated, e.bd_eff, e.cp_state,
                       e.cp, e.date, e.voucher_guid, e.line_no, e.ord, false as op
                  from %1$s.aiba_cdm_el e
                 where e.bw_party and e.readable and e.kind <> 'on_account'
                union all   -- 03c: an opening bill counts as a New Ref (Advance), dated the opening date (sorts first)
                select o.ledger_id, o.ledger_guid, o.bill_name, o.kind, o.amount, o.v_ingested, o.v_updated, o.bd, o.cp_state,
                       o.cp, o.od, '', 0, o.ord, true
                  from %1$s.aiba_cdm_oe o where o.readable and o.kind <> 'on_account') e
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
       where e.bw_party and e.readable
      union all   -- 03c: opening bills (kind opening) and listed on-account parts: no voucher, the opening date (R4)
      select md5($1::text || '|bill_allocation|' || o.k)::uuid, $2, $1, 'tally'::app.source_system, o.k, o.v_ingested, o.v_updated, null, null,
             o.ledger_id,
             case when o.kind <> 'on_account' then md5($1::text || '|bill|' || o.ledger_guid || ':B:' || o.bill_name)::uuid end,
             case when o.kind = 'on_account' then 'on_account' else 'opening' end, o.bill_name, o.od, o.amount, o.ord
        from %1$s.aiba_cdm_oe o
       where o.readable
      union all   -- 03c: a line without bill details before the party's cutoff is on account (R7)
      select md5($1::text || '|bill_allocation|' || y.k)::uuid, $2, $1, 'tally'::app.source_system, y.k, y.v_ingested, y.v_updated,
             md5($1::text || '|voucher|' || y.voucher_guid)::uuid,
             md5($1::text || '|voucher_line|' || y.voucher_guid || ':L' || y.line_no)::uuid, y.ledger_id, null, 'on_account',
             null, y.date, y.amount, 0
        from %1$s.aiba_cdm_syn y$q$, v_tmp)
      using p_link_id, v_business;

    -- 03b items (spec §Stock, item facts): non-deleted stock_item masters. Quantities "16 Nos" (parse_qty); values in
    -- stock sign (= −Tally). A key that is absent counts as 0 for OPENINGBALANCE and CLOSINGBALANCE, and for
    -- OPENINGVALUE (CLOSINGVALUE) when the opening (closing) quantity is 0; present and unreadable gives null.
    -- costing_supported only for COSTINGMETHOD 'Avg. Cost' (trimmed).
    execute 'create temp table aiba_cdm_item (like cdm.item) on commit drop';
    execute format($q$insert into %1$s.aiba_cdm_item (id, business_id, link_id, source_system, source_record_id, ingested_at,
        source_updated_at, name, stock_group, base_unit, costing_method, costing_supported, opening_qty, opening_value,
        tally_closing_qty, tally_closing_value)
      with m as (
        select m.guid, m.name, m.synced_at, m.ingested_at,
               coalesce(nullif(btrim(m.parent), ''), nullif(btrim(cdm.tally_text(m.data -> 'PARENT')), '')) as grp,
               nullif(btrim(cdm.tally_text(m.data -> 'BASEUNITS')), '') as bu,
               cdm.tally_text(m.data -> 'COSTINGMETHOD') as cm,
               m.data -> 'OPENINGBALANCE' as ob, m.data -> 'OPENINGVALUE' as ov,
               m.data -> 'CLOSINGBALANCE' as cb, m.data -> 'CLOSINGVALUE' as cv
          from %1$s.aiba_cdm_m m
         where m.master_type = 'stock_item'),
      q as (
        select m.*,
               case when m.ob is null or jsonb_typeof(m.ob) = 'null' or cdm.tally_text(m.ob) = '' then 0
                    else (cdm.parse_qty(cdm.tally_text(m.ob))).qty end as oq,
               case when m.cb is null or jsonb_typeof(m.cb) = 'null' or cdm.tally_text(m.cb) = '' then 0
                    else (cdm.parse_qty(cdm.tally_text(m.cb))).qty end as cq,
               m.ov is null or jsonb_typeof(m.ov) = 'null' or cdm.tally_text(m.ov) = '' as ov_absent,
               m.cv is null or jsonb_typeof(m.cv) = 'null' or cdm.tally_text(m.cv) = '' as cv_absent
          from m)
      select md5($1::text || '|item|' || q.guid)::uuid, $2, $1, 'tally', q.guid, q.ingested_at,
             coalesce(q.synced_at, q.ingested_at), q.name, q.grp, q.bu, q.cm, coalesce(btrim(q.cm) = 'Avg. Cost', false),
             q.oq,
             case when q.ov_absent then case when q.oq = 0 then 0 end else - cdm.parse_amount(cdm.tally_text(q.ov)) end,
             q.cq,
             case when q.cv_absent then case when q.cq = 0 then 0 end else - cdm.parse_amount(cdm.tally_text(q.cv)) end
        from q$q$, v_tmp) using p_link_id, v_business;
    -- Item names resolve like ledger names: exact match to the one non-deleted item with that name.
    execute format($q$create temp table aiba_cdm_in on commit drop as
      select d.name, count(*) as n, case when count(*) = 1 then (array_agg(d.id))[1] end as id
        from %1$s.aiba_cdm_item d group by d.name$q$, v_tmp);
    -- Source inventory lines of non-deleted vouchers with their voucher's base and flags and the resolved item.
    execute format($q$create temp table aiba_cdm_si on commit drop as
      select i.voucher_guid, i.line_no, i.voucher_guid || ':I' || i.line_no as k, i.stock_item, i.quantity, i.unit,
             i.amount, i.godown, c.base, c.date, c.voucher_number, c.is_cancelled, c.is_optional, c.moves,
             c.ingested_at as v_ingested, coalesce(c.synced_at, c.ingested_at) as v_updated,
             coalesce(n.n, 0) as item_n, n.id as item_id
        from %1$s.aiba_cdm_i i
        join %1$s.aiba_cdm_vc c on c.guid = i.voucher_guid
        left join %1$s.aiba_cdm_in n on n.name = i.stock_item$q$, v_tmp);
    -- Stock movements (spec §Stock): inventory lines of stock-moving vouchers (not cancelled, optional or deleted)
    -- with an amount other than 0. Direction only from the amount's sign (< 0 into stock); quantity = sign × |qty|,
    -- value = −amount. An unknown or ambiguous item is kept with item_id null (S1). Lines without an amount or a
    -- quantity, or with an amount of more than 4 decimals (never stored rounded, A1-17(d)), are not stored (S3).
    execute 'create temp table aiba_cdm_stock_movement (like cdm.stock_movement) on commit drop';
    execute format($q$insert into %1$s.aiba_cdm_stock_movement (id, business_id, link_id, source_system, source_record_id,
        ingested_at, source_updated_at, voucher_id, line_no, date, item_name, item_id, movement_kind, quantity, value, unit,
        godown)
      select md5($1::text || '|stock_movement|' || s.k)::uuid, $2, $1, 'tally', s.k, s.v_ingested, s.v_updated,
             md5($1::text || '|voucher|' || s.voucher_guid)::uuid, s.line_no, s.date, s.stock_item, s.item_id,
             case s.base when 'Purchase' then 'purchase' when 'Sales' then 'sales' when 'Credit Note' then 'sales_return'
                  when 'Debit Note' then 'purchase_return' when 'Delivery Note' then 'delivery_note'
                  when 'Receipt Note' then 'receipt_note' when 'Rejections In' then 'rejection_in'
                  when 'Rejections Out' then 'rejection_out' when 'Stock Journal' then 'stock_journal'
                  when 'Material In' then 'material_in' when 'Material Out' then 'material_out' when 'Journal' then 'journal' end,
             case when s.amount < 0 then abs(s.quantity) else - abs(s.quantity) end, - s.amount, s.unit, s.godown
        from %1$s.aiba_cdm_si s
       where s.moves and s.amount is not null and s.amount <> 0 and s.amount = round(s.amount, 4)
         and s.quantity is not null$q$, v_tmp)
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
    execute format('delete from cdm.stock_movement t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_stock_movement d where d.id = t.id)', v_tmp) using p_link_id;   -- 03b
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
    execute format('delete from cdm.item t where t.link_id = $1
                      and not exists (select from %1$s.aiba_cdm_item d where d.id = t.id)', v_tmp) using p_link_id;   -- 03b
    get diagnostics v_k = row_count;
    v_del := v_del + v_k;
    -- One upsert per table over all its columns (from the catalog, so the column lists cannot drift from M9).
    foreach v_tab in array array['ledger', 'voucher', 'voucher_line', 'bill', 'bill_allocation', 'item', 'stock_movement'] loop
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
    execute format($q$
      create temp table aiba_cdm_p_item on commit drop as select * from cdm.item t where t.link_id = %2$L;
      create temp table aiba_cdm_p_stock_movement on commit drop as select * from cdm.stock_movement t where t.link_id = %2$L;
      analyze %1$s.aiba_cdm_p_item, %1$s.aiba_cdm_p_stock_movement, %1$s.aiba_cdm_si$q$, v_tmp, p_link_id);   -- 03b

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
        left join %1$s.aiba_cdm_va va on va.voucher_guid = v.source_record_id
       cross join unnest(coalesce(va.a4, '{}'::text[])
                         || case when exists (select from %1$s.aiba_cdm_si s where s.voucher_guid = v.source_record_id)
                                 then array['stock'] else '{}'::text[] end) a(area)   -- 03b: + stock if inventory lines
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
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'C8', 'stock', v.source_record_id from %1$s.aiba_cdm_p_voucher v
       where v.link_id = $1 and v.moves_stock$q$, v_tmp) using p_link_id;   -- 03b: C8 + stock if it moves stock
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
    -- B2 (03c, B2.v2): each bill-wise party: opening unreadable → unreadable_balance; list absent and opening ≠ 0 →
    -- opening_bills_missing (expected 0, actual = opening); list present: a non-placeholder element and no dated voucher
    -- → opening_bills_undated; else Σ non-placeholder amounts (null if one is unreadable) = opening exactly, or
    -- opening_bills_mismatch (expected = opening, actual = listed).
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
      with o as (
        select o.ledger_id, count(*) as n, sum(o.amount) as listed, bool_or(o.amount is null) as bad, bool_or(o.od is null) as undated
          from %1$s.aiba_cdm_oe o where not o.placeholder group by o.ledger_id),
      c as (
        select l.source_record_id, l.name, l.opening_balance,
               coalesce(jsonb_typeof(m.data -> 'BILLALLOCATIONS.LIST') in ('array', 'object'), false) as present,
               coalesce(o.undated, false) as undated,
               case when coalesce(o.bad, false) then null else coalesce(o.listed, 0) end as listed
          from %1$s.aiba_cdm_p_ledger l
          join %1$s.aiba_cdm_m m on m.guid = l.source_record_id and m.master_type = 'ledger'
          left join o on o.ledger_id = l.id
         where l.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise),
      d as (
        select c.*,
               case when c.opening_balance is null then 'unreadable_balance'
                    when not c.present then case when c.opening_balance <> 0 then 'opening_bills_missing' end
                    when c.undated then 'opening_bills_undated'
                    when c.listed is null or c.listed <> c.opening_balance then 'opening_bills_mismatch' end as issue
          from c)
      select 'B2', 'bills', 'fail', d.issue, 'party', d.source_record_id, d.source_record_id, d.name,
             case when d.issue in ('unreadable_balance', 'opening_bills_missing') then 0 else d.opening_balance end,
             case when d.issue in ('unreadable_balance', 'opening_bills_missing') then d.opening_balance else d.listed end,
             case when d.issue in ('unreadable_balance', 'opening_bills_missing') then 0 - d.opening_balance
                  else d.opening_balance - d.listed end
        from d where d.issue is not null$q$, v_tmp) using p_link_id;
    -- B3 bill_ref_readable: each allocation element of a bill-wise party: an object, BILLTYPE known, NAME present
    -- unless On Account, AMOUNT readable (unreadable AMOUNT: unreadable_amount). Warns: an unreadable BILLDATE or
    -- bill BILLCREDITPERIOD, and an element on any other line (allocation_on_non_party).
    -- 03c (B3.v2): also each non-placeholder opening element (…:O<n>): BILLTYPE known (ISADVANCE agreeing), NAME present
    -- unless On Account, OPENINGBALANCE readable (unreadable_amount), and for a bill a readable BILLDATE
    -- (opening_bill_date). Warns: BILLDATE after the opening date (opening_bill_after_start), unreadable BILLCREDITPERIOD.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B3', 'bills', e.k from %1$s.aiba_cdm_el e where e.bw_party
      union all
      select 'B3', 'bills', o.k from %1$s.aiba_cdm_oe o where not o.placeholder$q$, v_tmp);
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
        from %1$s.aiba_cdm_el e where not e.bw_party
      union all   -- 03c: opening elements
      select 'B3', 'bills', 'fail',
             case when o.kind is null or (o.kind <> 'on_account' and o.bill_name is null) then 'bill_ref_readable'
                  when o.amount is null then 'unreadable_amount' else 'opening_bill_date' end,
             'bill_allocation', o.k, o.k, o.bill_name,
             jsonb_build_object('field', case when o.kind is null then 'BILLTYPE'
                                              when o.kind <> 'on_account' and o.bill_name is null then 'NAME'
                                              when o.amount is null then 'OPENINGBALANCE' else 'BILLDATE' end)
        from %1$s.aiba_cdm_oe o
       where not o.placeholder
         and (o.kind is null or (o.kind <> 'on_account' and o.bill_name is null) or o.amount is null
              or (o.kind in ('new_ref', 'advance') and o.bd is null))
      union all
      select 'B3', 'bills', 'warn', 'opening_bill_after_start', 'bill_allocation', o.k, o.k, o.bill_name,
             jsonb_build_object('bill_date', o.bd, 'opening_date', o.od)
        from %1$s.aiba_cdm_oe o where o.readable and o.kind in ('new_ref', 'advance') and o.bd > o.od
      union all
      select 'B3', 'bills', 'warn', 'bill_ref_readable', 'bill_allocation', o.k, o.k, o.bill_name,
             jsonb_build_object('field', 'BILLCREDITPERIOD')
        from %1$s.aiba_cdm_oe o where o.readable and o.kind = 'new_ref' and o.cp_state = 'bad'$q$, v_tmp);
    -- B4 allocation_sum: each posting line on a bill-wise party: Σ allocation amounts (no allocations = 0; an unreadable
    -- amount leaves the sum null) = the line amount; expected = Σ allocations, actual = line amount (A1-5).
    -- 03c (B4.v2): a synthetic on-account row (…:A0, R7) counts as the line's allocation; info
    -- on_account_before_bill_detail per party with the number of such lines and their total.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B4', 'bills', x.source_record_id from %1$s.aiba_cdm_p_voucher_line x join %1$s.aiba_cdm_p_ledger l on l.id = x.ledger_id
       where x.link_id = $1 and l.account_class in ('customer', 'supplier') and l.is_bill_wise$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      with s as (
        select e.k, sum(e.amount) as amt, bool_or(e.amount is null) as bad, count(*) as n
          from (select e.voucher_guid || ':L' || e.line_no as k, e.amount from %1$s.aiba_cdm_el e where e.bw_party
                union all
                select y.voucher_guid || ':L' || y.line_no, y.amount from %1$s.aiba_cdm_syn y) e   -- 03c
         group by e.k),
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
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, actual, detail)
      select 'B4', 'bills', 'info', 'on_account_before_bill_detail', 'party', l.source_record_id, l.source_record_id, l.name,
             sum(y.amount), jsonb_build_object('lines', count(*), 'total', sum(y.amount))
        from %1$s.aiba_cdm_syn y join %1$s.aiba_cdm_p_ledger l on l.id = y.ledger_id
       group by l.source_record_id, l.name$q$, v_tmp);   -- 03c
    -- B5 agst_ref_matched: each bill: origin <> none (expected = open, actual 0). Warn duplicate_new_ref (A1-5);
    -- 03c A2 (R11, B5.v2): a duplicate whose merged bill holds an opening element fails opening_bill_reused instead.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'B5', 'bills', b.source_record_id from %1$s.aiba_cdm_p_bill b where b.link_id = $1$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      select 'B5', 'bills', 'fail', 'agst_ref_matched', 'bill', b.source_record_id, b.source_record_id, b.bill_name,
             b.open_amount, 0, b.open_amount, '{}'::jsonb
        from %1$s.aiba_cdm_p_bill b where b.link_id = $1 and b.origin = 'none'
      union all
      select 'B5', 'bills', case when x.has_op then 'fail' else 'warn' end,
             case when x.has_op then 'opening_bill_reused' else 'duplicate_new_ref' end, 'bill', x.ledger_guid || ':B:' || x.bill_name,
             x.ledger_guid || ':B:' || x.bill_name, x.bill_name, case when x.has_op then x.original end, null, null,
             jsonb_build_object('new_refs', x.nr_n)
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

    -- 03b stock checks (spec §Reconciliation checks S1-S7, A1-16), area stock. Every S-issue names the item; a line's
    -- subject is its stock_movement key with the voucher number in detail. Count-only checks leave the figures null.
    -- S1 item_known: each inventory line of a stock-moving voucher naming no unique non-deleted item (failing lines only).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'S1', 'stock', s.k from %1$s.aiba_cdm_si s where s.moves and s.item_n <> 1$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'S1', 'stock', 'fail', 'item_known', 'stock_movement', s.k, s.k, s.stock_item,
             jsonb_build_object('voucher_number', s.voucher_number, 'line_no', s.line_no, 'items_named', s.item_n)
        from %1$s.aiba_cdm_si s where s.moves and s.item_n <> 1$q$, v_tmp);
    -- S2 unit_readable: each item: a simple base unit (no whitespace or digit; else unit_unsupported), master quantities
    -- in exactly the base unit, and every line of the item in the base unit or without a unit.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'S2', 'stock', i.source_record_id from %1$s.aiba_cdm_p_item i where i.link_id = $1$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      with u as (
        select i.id, i.source_record_id, i.name, i.base_unit,
               coalesce(i.base_unit !~ '[[:space:][:digit:]]', false) as simple
          from %1$s.aiba_cdm_p_item i where i.link_id = $1)
      select 'S2', 'stock', 'fail', 'unit_unsupported', 'item', u.source_record_id, u.source_record_id, u.name,
             jsonb_build_object('base_unit', left(u.base_unit, 64))
        from u where not u.simple
      union all
      select 'S2', 'stock', 'fail', 'unit_readable', 'item', u.source_record_id, u.source_record_id, u.name,
             jsonb_build_object('field', f.k, 'value', left(cdm.tally_text(f.v), 64))
        from u
        join %1$s.aiba_cdm_m m on m.guid = u.source_record_id and m.master_type = 'stock_item'
       cross join lateral (values ('OPENINGBALANCE', m.data -> 'OPENINGBALANCE'), ('CLOSINGBALANCE', m.data -> 'CLOSINGBALANCE')) f(k, v)
       where u.simple and not (f.v is null or jsonb_typeof(f.v) = 'null' or cdm.tally_text(f.v) = '')
         and (cdm.parse_qty(cdm.tally_text(f.v))).unit is distinct from u.base_unit
      union all
      select 'S2', 'stock', 'fail', 'unit_readable', 'stock_movement', u.source_record_id, s.k, u.name,
             jsonb_build_object('voucher_number', s.voucher_number, 'line_no', s.line_no, 'unit', left(s.unit, 64))
        from u join %1$s.aiba_cdm_si s on s.item_id = u.id
       where u.simple and s.moves and nullif(btrim(s.unit), '') is not null and btrim(s.unit) <> u.base_unit$q$, v_tmp)
      using p_link_id;
    -- S3 movement_value: each inventory line of a stock-moving voucher: amount not null, not 0 and with at most 4
    -- decimals (A1-17(d)), and a quantity.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'S3', 'stock', s.k from %1$s.aiba_cdm_si s where s.moves$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'S3', 'stock', 'fail', 'movement_value', 'stock_movement', s.k, s.k, s.stock_item,
             jsonb_build_object('voucher_number', s.voucher_number, 'line_no', s.line_no,
                                'field', case when s.amount is null or s.amount = 0 or s.amount <> round(s.amount, 4)
                                              then 'amount' else 'quantity' end)
        from %1$s.aiba_cdm_si s
       where s.moves and (s.amount is null or s.amount = 0 or s.amount <> round(s.amount, 4) or s.quantity is null)$q$, v_tmp);
    -- S5 voucher_kind: inventory lines on Physical Stock (voucher_kind) or on Receipt, Payment, Contra, Payroll
    -- (unexpected_inventory), not cancelled or optional (failing lines only).
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'S5', 'stock', s.k from %1$s.aiba_cdm_si s
       where not s.is_cancelled and not s.is_optional
         and s.base in ('Physical Stock', 'Receipt', 'Payment', 'Contra', 'Payroll')$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'S5', 'stock', 'fail', case when s.base = 'Physical Stock' then 'voucher_kind' else 'unexpected_inventory' end,
             'stock_movement', s.k, s.k, s.stock_item,
             jsonb_build_object('voucher_number', s.voucher_number, 'line_no', s.line_no, 'base_type', s.base)
        from %1$s.aiba_cdm_si s
       where not s.is_cancelled and not s.is_optional
         and s.base in ('Physical Stock', 'Receipt', 'Payment', 'Contra', 'Payroll')$q$, v_tmp);
    -- S4 costing_supported: each item with movements or an opening quantity other than 0: costing 'Avg. Cost'.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'S4', 'stock', i.source_record_id from %1$s.aiba_cdm_p_item i
       where i.link_id = $1 and (i.opening_qty is distinct from 0
                                 or exists (select from %1$s.aiba_cdm_p_stock_movement m where m.item_id = i.id))$q$, v_tmp)
      using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'S4', 'stock', 'fail', 'costing_supported', 'item', i.source_record_id, i.source_record_id, i.name,
             jsonb_build_object('costing_method', left(i.costing_method, 64))
        from %1$s.aiba_cdm_subj s join %1$s.aiba_cdm_p_item i on i.link_id = $1 and i.source_record_id = s.subject_key
       where s.check_code = 'S4' and not i.costing_supported$q$, v_tmp) using p_link_id;
    -- S6 stock_qty: each item: Tally's closing quantity = opening + Σ movements (exact); quantities in detail only.
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key)
      select 'S6', 'stock', i.source_record_id from %1$s.aiba_cdm_p_item i where i.link_id = $1$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      with t as (
        select m.item_id, sum(m.quantity) as q from %1$s.aiba_cdm_p_stock_movement m
         where m.link_id = $1 and m.item_id is not null group by m.item_id)
      select 'S6', 'stock', 'fail',
             case when i.opening_qty is null or i.tally_closing_qty is null then 'unreadable_balance' else 'stock_qty' end,
             'item', i.source_record_id, i.source_record_id, i.name,
             jsonb_build_object('opening_qty', i.opening_qty, 'movements_qty', coalesce(t.q, 0), 'closing_qty', i.tally_closing_qty)
        from %1$s.aiba_cdm_p_item i left join t on t.item_id = i.id
       where i.link_id = $1
         and (i.opening_qty is null or i.tally_closing_qty is null or i.tally_closing_qty <> i.opening_qty + coalesce(t.q, 0))$q$, v_tmp)
      using p_link_id;
    -- S7 stock_value: one subject, the business. Computed value per item = cdm.item_valuation(link, 'infinity'); an
    -- item with no value and quantity 0 counts 0, unless its opening value is unreadable (null): such an item has no
    -- computed value even when it ends at quantity 0 (A1-17(a)). expected / actual = the totals of the filed and the
    -- computed values, difference = expected − actual. An unknown side (an unreadable value, an item without a
    -- computed value) fails with that side and the difference null (unreadable_balance when an opening or filed value
    -- is unreadable, else stock_value). Otherwise the compared amount (A1-17(b), marked below) must be
    -- <= round(0.005 × |Σ filed|, 2), or 0 when the filed total is 0. detail names at most 50 items without a value
    -- plus their count (A1-17(e)). A supported item with quantity and no cost basis also gets no_cost_basis.
    execute format($q$create temp table aiba_cdm_val on commit drop as
      select v.item_id, v.qty, v.unit_cost, v.value from cdm.item_valuation($1, 'infinity') v$q$, v_tmp) using p_link_id;
    execute format($q$insert into %1$s.aiba_cdm_subj (check_code, area, subject_key) values ('S7', 'stock', 'business')$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, detail)
      select 'S7', 'stock', 'fail', 'no_cost_basis', 'item', 'business', i.source_record_id, i.name,
             jsonb_build_object('qty', v.qty)
        from %1$s.aiba_cdm_val v join %1$s.aiba_cdm_p_item i on i.id = v.item_id
       where i.costing_supported and v.qty <> 0 and v.unit_cost is null and i.opening_value is not null$q$, v_tmp);
    execute format($q$insert into %1$s.aiba_cdm_issue (check_code, area, severity, issue_code, subject_kind, subject_key,
        subject_record_id, subject_name, expected, actual, difference, detail)
      with p as (   -- per item: filed value e, computed value a (null = unknown)
        select i.name, i.opening_value, i.tally_closing_value as e,
               case when i.opening_value is null then null
                    when v.value is null and v.qty = 0 then 0 else v.value end as a
          from %1$s.aiba_cdm_p_item i left join %1$s.aiba_cdm_val v on v.item_id = i.id
         where i.link_id = $1),
      t as (
        select count(*) as n, sum(p.e) as e, count(*) filter (where p.e is null) as e_null,
               sum(p.a) as a, count(*) filter (where p.a is null) as a_null,
               count(*) filter (where p.opening_value is null or p.e is null) as unreadable,
               case when count(*) filter (where p.e is null or p.a is null) = 0 then coalesce(sum(abs(p.e - p.a)), 0) end
                 as sum_abs,
               count(*) filter (where p.a is null or p.e is null) as nv_n,
               array_agg(left(p.name, 64) order by p.name) filter (where p.a is null or p.e is null) as nv
          from p),
      c as (
        select t.*, case when t.e_null > 0 then null else coalesce(t.e, 0) end as ev,
               case when t.a_null > 0 then null else coalesce(t.a, 0) end as av
          from t),
      k as (
        select c.*, round(0.005 * abs(c.ev), 2) as tol,
               -- A1-17(b), approved by Raja 2026-12-25: Σ over items of |filed − computed|, so item errors cannot cancel out.
               c.sum_abs as cmp
          from c)
      select 'S7', 'stock', 'fail', case when k.unreadable > 0 then 'unreadable_balance' else 'stock_value' end, 'company',
             'business', null, null, k.ev, k.av, k.ev - k.av,
             jsonb_build_object('tolerance', k.tol, 'items', k.n, 'sum_abs_difference', k.sum_abs,   -- A1-17(b)
                                'items_without_value', coalesce(to_jsonb(k.nv[1:50]), '[]'::jsonb),
                                'items_without_value_count', k.nv_n)
        from k
       where k.ev is null or k.av is null
          or case when k.ev = 0 then k.cmp <> 0 else k.cmp > k.tol end$q$, v_tmp)
      using p_link_id;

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
      select $1, $2, $3, p.area, p.code, p.code || case when p.code in ('B2', 'B3', 'B4', 'B5') then '.v2' else '.v1' end,   -- 03c, A2
             coalesce(f.failed, 0) = 0, coalesce(s.checked, 0),
             coalesce(f.failed, 0), f.absd
        from (select c.code, w.area from unnest(array['C1','C2','C3','C4','C5','C6','C7','C8']) c(code)
               cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','other']) w(area)
              union all
              select 'C9', w.area from unnest(array['sales','purchases','party_balances','bills','cash_bank','other','stock']) w(area)
              union all
              select b.code, 'bills' from unnest(array['B1','B2','B3','B4','B5','B6']) b(code)
              union all
              select c.code, 'stock' from unnest(array['C4','C8']) c(code)                                     -- 03b
              union all
              select s.code, 'stock' from unnest(array['S1','S2','S3','S4','S5','S6','S7']) s(code)            -- 03b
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
             not exists (select from %1$s.aiba_cdm_issue i where i.area = a.area and i.severity = 'fail'),   -- 03b: stock checked too
             null::text,
             (select count(*) from %1$s.aiba_cdm_issue i where i.area = a.area and i.severity = 'fail'),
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

-- app.cdm_mapping_version(): 03c changes the mapping and the checks, so every link is remapped once (cause version).
create or replace function app.cdm_mapping_version() returns text language sql immutable security invoker set search_path = ''
  as $$ select '03c.1'::text $$;
