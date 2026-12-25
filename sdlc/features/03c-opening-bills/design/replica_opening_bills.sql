-- M-03c-1 (03c) `<ts>_replica_opening_bills.sql`: ledger masters keep BILLALLOCATIONS.LIST (opening bills), normalised
-- at the source to an array of objects cut to the 6 keys of data_keys('opening_bill') (spec R1); pull_company plans its
-- landing writes with plan_cache_mode = force_custom_plan, scoped and restored (spec R8).
-- `create or replace` with the same signatures: owner replica_writer, EXECUTE lists and SET lists are kept. Each body is
-- M6's text (20261222000400) with only the changes the spec names. Ledgers whose source carries the key hash
-- differently from their landed copy, so the next pull re-fetches exactly those (AC-2).

create or replace function src_tally.data_keys(p_kind text) returns text[]
language sql immutable security definer set search_path = '' as $$
  select case p_kind
    when 'ledger' then array['PARENT', 'OPENINGBALANCE', 'CLOSINGBALANCE', 'ISBILLWISEON', 'BILLCREDITPERIOD', 'PARTYGSTIN_STATE',
                     'BILLALLOCATIONS.LIST']
    when 'group' then array['PARENT', 'ISDEEMEDPOSITIVE', 'AFFECTSSTOCK', '@RESERVEDNAME']
    when 'stock_item' then array['PARENT', 'BASEUNITS', 'OPENINGBALANCE', 'OPENINGRATE', 'OPENINGVALUE', 'CLOSINGBALANCE',
                                 'CLOSINGVALUE', 'HSNDETAILS.LIST', 'GSTDETAILS.LIST', 'COSTINGMETHOD', 'VALUATIONMETHOD']
    when 'voucher_type' then array['PARENT', 'NUMBERINGSTYLE']
    when 'voucher' then array['BASEVOUCHERTYPE']
    when 'opening_bill' then array['NAME', 'BILLDATE', 'BILLCREDITPERIOD', 'OPENINGBALANCE', 'BILLTYPE', 'ISADVANCE']   -- 03c
    when 'bill_allocation' then array['NAME', 'AMOUNT', 'BILLDATE', 'BILLTYPE', 'BILLCREDITPERIOD']
    else array['PARENT']
  end $$;

create or replace function src_tally.source_sql(p_kind text, p_company uuid, p_guids text[] default null) returns text
language plpgsql immutable security definer set search_path = '' as $fn$
declare
  v_c text := quote_literal(p_company::text) || '::uuid';
  v_ba text := quote_literal(src_tally.data_keys('bill_allocation')::text) || '::text[]';
  v_mdata text;
  v_vdata text;
  v_bills text;
  v_mrow text;
  v_vrow text;
  v_lrow text;
  v_irow text;
  v_gm text := '';
  v_gv text := '';
begin
  if p_guids is not null then
    v_gm := ' and m.guid = any (' || quote_literal(p_guids::text) || '::text[])';
    v_gv := ' and v.guid = any (' || quote_literal(p_guids::text) || '::text[])';
  end if;
  v_mdata := format($_$(case when jsonb_typeof(m.data) = 'object' then
      coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(m.data) e
                 where e.key = any (case m.master_type when 'ledger' then %1$L::text[] when 'group' then %2$L::text[]
                   when 'stock_item' then %3$L::text[] when 'voucher_type' then %4$L::text[] else %5$L::text[] end)), '{}'::jsonb)
      || coalesce((select jsonb_build_object('PARTYGSTIN_STATE', left(g.v, 2))
                     from (select case jsonb_typeof(m.data -> 'PARTYGSTIN') when 'string' then m.data ->> 'PARTYGSTIN'
                                    when 'object' then m.data -> 'PARTYGSTIN' ->> '#text' end as v) g
                    where m.master_type = 'ledger' and g.v is not null), '{}'::jsonb)
      || coalesce((select jsonb_build_object('BILLALLOCATIONS.LIST', b.v)
           from (select case jsonb_typeof(m.data -> 'BILLALLOCATIONS.LIST')
                   when 'array' then coalesce((select jsonb_agg(coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(x.value) k
                                                                           where k.key = any (%6$L::text[])), '{}'::jsonb) order by x.ord)
                                                 from jsonb_array_elements(m.data -> 'BILLALLOCATIONS.LIST') with ordinality x(value, ord)
                                                where jsonb_typeof(x.value) = 'object'), '[]'::jsonb)
                   when 'object' then jsonb_build_array(coalesce((select jsonb_object_agg(k.key, k.value)
                                         from jsonb_each(m.data -> 'BILLALLOCATIONS.LIST') k where k.key = any (%6$L::text[])), '{}'::jsonb))
                 end as v) b
          where m.master_type = 'ledger' and b.v is not null), '{}'::jsonb)
    else '{}'::jsonb end)$_$,
    array_remove(array_remove(src_tally.data_keys('ledger'), 'PARTYGSTIN_STATE'), 'BILLALLOCATIONS.LIST')::text,
    src_tally.data_keys('group')::text,
    src_tally.data_keys('stock_item')::text, src_tally.data_keys('voucher_type')::text, src_tally.data_keys('other')::text,
    src_tally.data_keys('opening_bill')::text);
  v_vdata := format($_$(case when jsonb_typeof(v.data) = 'object' then
      coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(v.data) e where e.key = any (%1$L::text[])), '{}'::jsonb)
    else '{}'::jsonb end)$_$, src_tally.data_keys('voucher')::text);
  v_bills := format($_$(case jsonb_typeof(e.bill_allocations)
      when 'array' then coalesce((select jsonb_agg(coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(x.value) k
                                                               where k.key = any (%1$s)), '{}'::jsonb) order by x.ord)
                                    from jsonb_array_elements(e.bill_allocations) with ordinality x(value, ord)
                                   where jsonb_typeof(x.value) = 'object'), '[]'::jsonb)
      when 'object' then jsonb_build_array(coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(e.bill_allocations) k
                                                      where k.key = any (%1$s)), '{}'::jsonb))
    end)$_$, v_ba);
  v_mrow := 'm.id::uuid, m.master_type::text, m.name::text, m.parent::text, m.alter_id::bigint, coalesce(m.is_deleted, false), '
            || v_mdata || ', m.synced_at::timestamptz';
  v_vrow := 'v.id::uuid, v.voucher_type::text, v.voucher_number::text, v.date::date, v.party_ledger::text, v.amount::numeric(20,4), '
            || 'v.alter_id::bigint, coalesce(v.is_cancelled, false), coalesce(v.is_optional, false), coalesce(v.is_deleted, false), '
            || v_vdata || ', v.synced_at::timestamptz';
  v_lrow := 'e.line_no::int, e.ledger_name::text, e.amount::numeric(20,4), e.is_debit::boolean, ' || v_bills;
  v_irow := 'e.line_no::int, e.stock_item::text, e.quantity::numeric, e.unit::text, e.rate::numeric, e.amount::numeric, e.godown::text';

  return case p_kind
    when 'company' then format($_$select c.id::uuid, c.name::text, c.tally_guid::text, c.books_from::date,
        c.last_master_alter_id::bigint, c.last_voucher_alter_id::bigint, c.last_synced_at::timestamptz, c.last_status::text,
        c.needs_full_resync::boolean, c.created_at::timestamptz, c.updated_at::timestamptz, now(),
        (case when exists (select from public.sync_runs r where r.company_id = c.id)
              then (select max(r.finished_at) from public.sync_runs r where r.company_id = c.id and r.status = 'success')
              else coalesce(c.last_synced_at,
                            greatest((select max(m.synced_at) from public.tally_masters m where m.company_id = c.id),
                                     (select max(v.synced_at) from public.tally_vouchers v where v.company_id = c.id)))
         end)::timestamptz,
        coalesce((select bool_or(r.status = 'running') from public.sync_runs r
                   where r.company_id = c.id and coalesce(r.finished_at, r.started_at) > now() - interval '30 days'), false),
        coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'trigger', r.trigger, 'status', r.status,
                                                      'started_at', r.started_at, 'finished_at', r.finished_at) order by r.id)
                    from public.sync_runs r
                   where r.company_id = c.id and coalesce(r.finished_at, r.started_at) > now() - interval '30 days'), '[]'::jsonb)
      from public.tally_companies c where c.id = %1$s$_$, v_c)
    when 'master_hashes' then format($_$select m.guid::text, m.master_type::text, coalesce(m.is_deleted, false),
        md5(row(%2$s)::text)
      from public.tally_masters m where m.company_id = %1$s$_$, v_c, v_mrow)
    when 'voucher_hashes' then format($_$with l as (
        select e.voucher_id, count(*) as n, coalesce(sum(e.amount::numeric(20,4)), 0) as a,
               string_agg(r.t, ',' order by e.line_no, r.t collate "C") as s
          from public.tally_voucher_ledger_entries e
          join public.tally_vouchers v on v.id = e.voucher_id
          cross join lateral (select row(%3$s)::text as t) r
         where v.company_id = %1$s group by e.voucher_id),
      i as (
        select e.voucher_id, count(*) as n, coalesce(sum(e.amount::numeric), 0) as a, coalesce(sum(e.quantity::numeric), 0) as q,
               string_agg(r.t, ',' order by e.line_no, r.t collate "C") as s
          from public.tally_voucher_inventory_entries e
          join public.tally_vouchers v on v.id = e.voucher_id
          cross join lateral (select row(%4$s)::text as t) r
         where v.company_id = %1$s group by e.voucher_id)
      select v.guid::text, v.voucher_type::text, v.amount::numeric(20,4), coalesce(v.is_cancelled, false),
             coalesce(v.is_optional, false), coalesce(v.is_deleted, false), coalesce(l.n, 0), coalesce(l.a, 0),
             coalesce(i.n, 0), coalesce(i.a, 0), coalesce(i.q, 0),
             md5(row(%2$s)::text || '|L' || coalesce(l.s, '') || '|I' || coalesce(i.s, ''))
        from public.tally_vouchers v
        left join l on l.voucher_id = v.id
        left join i on i.voucher_id = v.id
       where v.company_id = %1$s$_$, v_c, v_vrow, v_lrow, v_irow)
    when 'masters' then format($_$select m.guid::text, %2$s from public.tally_masters m where m.company_id = %1$s$_$, v_c, v_mrow)
                        || v_gm
    when 'vouchers' then format($_$select v.guid::text, %2$s from public.tally_vouchers v where v.company_id = %1$s$_$, v_c, v_vrow)
                         || v_gv
    when 'ledger_lines' then format($_$select v.guid::text, %2$s from public.tally_voucher_ledger_entries e
        join public.tally_vouchers v on v.id = e.voucher_id where v.company_id = %1$s$_$, v_c, v_lrow) || v_gv
    when 'inventory_lines' then format($_$select v.guid::text, %2$s from public.tally_voucher_inventory_entries e
        join public.tally_vouchers v on v.id = e.voucher_id where v.company_id = %1$s$_$, v_c, v_irow) || v_gv
  end;
end $fn$;

create or replace function src_tally.pull_company(p_run_id bigint, p_link_id uuid, p_dsn text) returns text
language plpgsql security definer set search_path = ''
set "TimeZone" = 'UTC' set "DateStyle" = 'ISO, YMD' set "IntervalStyle" = 'postgres' set extra_float_digits = 1
set enable_nestloop = off as $fn$
declare
  v_business uuid;
  v_company uuid;
  v_prev_as_of timestamptz;
  v_status text;
  v_err text;
  v_q int;
  v_ms int;
  v_co record;
  v_found boolean;
  v_snap timestamptz;
  v_t timestamptz;
  v_running boolean;
  v_m_changed text[];
  v_v_changed text[];
  v_m_all boolean;
  v_v_all boolean;
  v_mu int;
  v_md int;
  v_vu int;
  v_vd int;
  v_recon_src jsonb;
  v_recon_rep jsonb;
  v_recon jsonb;
  v_recon_ok boolean;
  v_hashes_ok boolean;
  v_orphans int;
  v_landed timestamptz;
  v_lag int;
  v_tmp text;
  v_src_ms numeric;
  v_tc timestamptz;
  v_ctx text;
  v_pcm text;
begin
  select l.business_id, l.source_company_id into v_business, v_company from app.source_link l where l.id = p_link_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'link not found';
  end if;
  select s.trusted_as_of into v_prev_as_of from app.replica_state s where s.link_id = p_link_id;

  begin
    v_q := 0;
    if 'aiba_src' = any (coalesce(replica_dblink.dblink_get_connections(), '{}'::text[])) then
      perform replica_dblink.dblink_disconnect('aiba_src');
    end if;

    -- work tables for this company (session-local, dropped at commit)
    if to_regclass('pg_temp.aiba_sm') is null then
      execute $t$
        create temp table aiba_sm (guid text, master_type text, is_deleted boolean, h text) on commit drop;
        create temp table aiba_sv (guid text, voucher_type text, amount numeric, is_cancelled boolean, is_optional boolean,
          is_deleted boolean, ln bigint, la numeric, inn bigint, ia numeric, iq numeric, h text) on commit drop;
        create temp table aiba_lh (kind text, guid text, h text) on commit drop;
        create temp table aiba_m (guid text, source_id uuid, master_type text, name text, parent text, alter_id bigint,
          is_deleted boolean, data jsonb, synced_at timestamptz) on commit drop;
        create temp table aiba_v (guid text, source_id uuid, voucher_type text, voucher_number text, date date, party_ledger text,
          amount numeric(20,4), alter_id bigint, is_cancelled boolean, is_optional boolean, is_deleted boolean, data jsonb,
          synced_at timestamptz) on commit drop;
        create temp table aiba_l (voucher_guid text, line_no int, ledger_name text, amount numeric(20,4), is_debit boolean,
          bill_allocations jsonb) on commit drop;
        create temp table aiba_i (voucher_guid text, line_no int, stock_item text, quantity numeric, unit text, rate numeric,
          amount numeric, godown text) on commit drop$t$;
    else
      execute 'truncate pg_temp.aiba_sm, pg_temp.aiba_sv, pg_temp.aiba_lh, pg_temp.aiba_m, pg_temp.aiba_v, pg_temp.aiba_l, pg_temp.aiba_i';
    end if;
    v_tmp := pg_my_temp_schema()::regnamespace::text;   -- this session's temp schema (known only at run time)

    -- source: one read-only repeatable-read transaction
    -- source_ms = time spent in dblink calls only (v_tc marks a call in flight), summed; local diff work is excluded
    v_src_ms := 0;
    -- A2-17: a URI-form DSN is refused before any connection (the bounds below are keyword=value only)
    if p_dsn ~* '^\s*postgres(ql)?://' then
      raise exception using errcode = '22023', message = 'source DSN must be keyword=value';
    end if;
    v_tc := clock_timestamp();
    -- A2-17: bounds appended after the DSN, so they override any earlier value of the same keyword
    perform replica_dblink.dblink_connect('aiba_src', p_dsn
      || ' connect_timeout=10 keepalives=1 keepalives_idle=30 keepalives_interval=10 keepalives_count=3 tcp_user_timeout=60000');
    perform replica_dblink.dblink_exec('aiba_src', 'begin isolation level repeatable read read only; '
      || 'set local "TimeZone" = ''UTC''; set local "DateStyle" = ''ISO, YMD''; '
      || 'set local "IntervalStyle" = ''postgres''; set local extra_float_digits = 1');
    v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
    v_q := v_q + 1;

    v_tc := clock_timestamp();
    select t.* into v_co
      from replica_dblink.dblink('aiba_src', src_tally.source_sql('company', v_company)) as t(
        id uuid, name text, tally_guid text, books_from date, last_master_alter_id bigint, last_voucher_alter_id bigint,
        last_synced_at timestamptz, last_status text, needs_full_resync boolean, created_at timestamptz,
        updated_at timestamptz, snapshot_at timestamptz, source_last_sync_at timestamptz, sync_running boolean,
        sync_runs jsonb);
    v_found := found;
    v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
    v_q := v_q + 1;

    if not v_found then
      -- the company is gone from the source (or hidden from the reader): keep the landed rows
      v_tc := clock_timestamp();
      perform replica_dblink.dblink_exec('aiba_src', 'rollback');
      v_q := v_q + 1;
      perform replica_dblink.dblink_disconnect('aiba_src');
      v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
      v_ms := round(v_src_ms)::int;
      update src_tally.company c set source_missing_since = clock_timestamp()
       where c.source_company_id = v_company and c.source_missing_since is null;
      v_status := 'disconnected';
    else
      v_snap := v_co.snapshot_at;
      v_t := v_co.source_last_sync_at;
      v_running := v_co.sync_running;

      v_tc := clock_timestamp();
      execute format('insert into %1$s.aiba_sm select * from replica_dblink.dblink($1, $2)
                 as t(guid text, master_type text, is_deleted boolean, h text)', v_tmp)
        using 'aiba_src', src_tally.source_sql('master_hashes', v_company);
      v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
      v_q := v_q + 1;
      v_tc := clock_timestamp();
      execute format('insert into %1$s.aiba_sv select * from replica_dblink.dblink($1, $2)
                 as t(guid text, voucher_type text, amount numeric, is_cancelled boolean, is_optional boolean, is_deleted boolean,
                      ln bigint, la numeric, inn bigint, ia numeric, iq numeric, h text)', v_tmp)
        using 'aiba_src', src_tally.source_sql('voucher_hashes', v_company);
      v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
      v_q := v_q + 1;

      -- diff against hashes recomputed from the replica (a damaged local row heals itself)
      execute format('insert into %1$s.aiba_lh select * from src_tally.local_hashes($1)', v_tmp) using v_company;
      execute format('select array_agg(s.guid order by s.guid), count(*) = (select count(*) from %1$s.aiba_sm)
                 from %1$s.aiba_sm s left join %1$s.aiba_lh l on l.kind = ''master'' and l.guid = s.guid
                where l.h is distinct from s.h', v_tmp)
        into v_m_changed, v_m_all;
      execute format('select array_agg(s.guid order by s.guid), count(*) = (select count(*) from %1$s.aiba_sv)
                 from %1$s.aiba_sv s left join %1$s.aiba_lh l on l.kind = ''voucher'' and l.guid = s.guid
                where l.h is distinct from s.h', v_tmp)
        into v_v_changed, v_v_all;

      if v_m_changed is not null then
        v_tc := clock_timestamp();
        execute format('insert into %1$s.aiba_m select * from replica_dblink.dblink($1, $2)
                   as t(guid text, source_id uuid, master_type text, name text, parent text, alter_id bigint, is_deleted boolean,
                        data jsonb, synced_at timestamptz)', v_tmp)
          using 'aiba_src', src_tally.source_sql('masters', v_company, case when v_m_all then null else v_m_changed end);
        v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
        v_q := v_q + 1;
      end if;
      if v_v_changed is not null then
        v_tc := clock_timestamp();
        execute format('insert into %1$s.aiba_v select * from replica_dblink.dblink($1, $2)
                   as t(guid text, source_id uuid, voucher_type text, voucher_number text, date date, party_ledger text,
                        amount numeric(20,4), alter_id bigint, is_cancelled boolean, is_optional boolean, is_deleted boolean,
                        data jsonb, synced_at timestamptz)', v_tmp)
          using 'aiba_src', src_tally.source_sql('vouchers', v_company, case when v_v_all then null else v_v_changed end);
        v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
        v_q := v_q + 1;
        v_tc := clock_timestamp();
        execute format('insert into %1$s.aiba_l select * from replica_dblink.dblink($1, $2)
                   as t(voucher_guid text, line_no int, ledger_name text, amount numeric(20,4), is_debit boolean,
                        bill_allocations jsonb)', v_tmp)
          using 'aiba_src', src_tally.source_sql('ledger_lines', v_company, case when v_v_all then null else v_v_changed end);
        v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
        v_q := v_q + 1;
        v_tc := clock_timestamp();
        execute format('insert into %1$s.aiba_i select * from replica_dblink.dblink($1, $2)
                   as t(voucher_guid text, line_no int, stock_item text, quantity numeric, unit text, rate numeric,
                        amount numeric, godown text)', v_tmp)
          using 'aiba_src', src_tally.source_sql('inventory_lines', v_company, case when v_v_all then null else v_v_changed end);
        v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
        v_q := v_q + 1;
      end if;

      v_tc := clock_timestamp();
      perform replica_dblink.dblink_exec('aiba_src', 'commit');
      v_q := v_q + 1;
      perform replica_dblink.dblink_disconnect('aiba_src');
      v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000; v_tc := null;
      v_ms := round(v_src_ms)::int;

      -- apply: written rows carry batch_id = this run; unchanged rows are never touched
      -- 03c R8: the landing writes' foreign-key checks run custom plans (a generic plan cached while a smaller company was
      -- pulled in this session would scan a whole parent per row of a large one); the caller's value is restored after
      -- the orphan count, and an error rolls the setting back with this block.
      v_pcm := current_setting('plan_cache_mode');
      perform set_config('plan_cache_mode', 'force_custom_plan', true);
      insert into src_tally.company as c (source_company_id, name, tally_guid, books_from, last_master_alter_id,
          last_voucher_alter_id, last_synced_at, last_status, needs_full_resync, source_created_at, source_updated_at,
          source_missing_since, batch_id)
      values (v_company, v_co.name, v_co.tally_guid, v_co.books_from, v_co.last_master_alter_id, v_co.last_voucher_alter_id,
          v_co.last_synced_at, v_co.last_status, v_co.needs_full_resync, v_co.created_at, v_co.updated_at, null, p_run_id)
      on conflict (source_company_id) do update set name = excluded.name, tally_guid = excluded.tally_guid,
          books_from = excluded.books_from, last_master_alter_id = excluded.last_master_alter_id,
          last_voucher_alter_id = excluded.last_voucher_alter_id, last_synced_at = excluded.last_synced_at,
          last_status = excluded.last_status, needs_full_resync = excluded.needs_full_resync,
          source_created_at = excluded.source_created_at, source_updated_at = excluded.source_updated_at,
          source_missing_since = null, batch_id = excluded.batch_id, ingested_at = now()
        where (c.name, c.tally_guid, c.books_from, c.last_master_alter_id, c.last_voucher_alter_id, c.last_synced_at,
               c.last_status, c.needs_full_resync, c.source_created_at, c.source_updated_at, c.source_missing_since)
          is distinct from (excluded.name, excluded.tally_guid, excluded.books_from, excluded.last_master_alter_id,
               excluded.last_voucher_alter_id, excluded.last_synced_at, excluded.last_status, excluded.needs_full_resync,
               excluded.source_created_at, excluded.source_updated_at, null::timestamptz);

      insert into src_tally.sync_run as s (source_id, source_company_id, trigger, status, started_at, finished_at, batch_id)
      select r.id, v_company, r.trigger, r.status, r.started_at, r.finished_at, p_run_id
        from jsonb_to_recordset(v_co.sync_runs) as r(id uuid, trigger text, status text, started_at timestamptz,
                                                     finished_at timestamptz)
      on conflict (source_id) do update set source_company_id = excluded.source_company_id, trigger = excluded.trigger,
          status = excluded.status, started_at = excluded.started_at, finished_at = excluded.finished_at,
          batch_id = excluded.batch_id
        where (s.source_company_id, s.trigger, s.status, s.started_at, s.finished_at)
          is distinct from (excluded.source_company_id, excluded.trigger, excluded.status, excluded.started_at, excluded.finished_at);
      delete from src_tally.sync_run s
       where s.source_company_id = v_company
         and not exists (select from jsonb_to_recordset(v_co.sync_runs) as r(id uuid) where r.id = s.source_id);

      execute format('delete from src_tally.master m where m.source_company_id = $1
                  and not exists (select from %1$s.aiba_sm s where s.guid = m.guid)', v_tmp) using v_company;
      get diagnostics v_md = row_count;
      execute format('insert into src_tally.master (source_company_id, guid, source_id, master_type, name, parent, alter_id, is_deleted,
                   data, synced_at, batch_id)
               select $1, t.guid, t.source_id, t.master_type, t.name, t.parent, t.alter_id, t.is_deleted, t.data, t.synced_at, $2
                 from %1$s.aiba_m t
               on conflict (source_company_id, guid) do update set source_id = excluded.source_id,
                   master_type = excluded.master_type, name = excluded.name, parent = excluded.parent,
                   alter_id = excluded.alter_id, is_deleted = excluded.is_deleted, data = excluded.data,
                   synced_at = excluded.synced_at, batch_id = excluded.batch_id, ingested_at = now()', v_tmp)
        using v_company, p_run_id;
      get diagnostics v_mu = row_count;

      execute format('delete from src_tally.voucher v where v.source_company_id = $1
                  and not exists (select from %1$s.aiba_sv s where s.guid = v.guid)', v_tmp) using v_company;
      get diagnostics v_vd = row_count;
      if v_v_changed is not null then
        delete from src_tally.voucher_ledger_line x where x.source_company_id = v_company and x.voucher_guid = any (v_v_changed);
        delete from src_tally.voucher_inventory_line y where y.source_company_id = v_company and y.voucher_guid = any (v_v_changed);
      end if;
      execute format('insert into src_tally.voucher (source_company_id, guid, source_id, voucher_type, voucher_number, date, party_ledger,
                   amount, alter_id, is_cancelled, is_optional, is_deleted, data, synced_at, batch_id)
               select $1, t.guid, t.source_id, t.voucher_type, t.voucher_number, t.date, t.party_ledger, t.amount, t.alter_id,
                      t.is_cancelled, t.is_optional, t.is_deleted, t.data, t.synced_at, $2
                 from %1$s.aiba_v t
               on conflict (source_company_id, guid) do update set source_id = excluded.source_id,
                   voucher_type = excluded.voucher_type, voucher_number = excluded.voucher_number, date = excluded.date,
                   party_ledger = excluded.party_ledger, amount = excluded.amount, alter_id = excluded.alter_id,
                   is_cancelled = excluded.is_cancelled, is_optional = excluded.is_optional, is_deleted = excluded.is_deleted,
                   data = excluded.data, synced_at = excluded.synced_at, batch_id = excluded.batch_id, ingested_at = now()', v_tmp)
        using v_company, p_run_id;
      get diagnostics v_vu = row_count;
      execute format('insert into src_tally.voucher_ledger_line (source_company_id, voucher_guid, line_no, ledger_name, amount, is_debit,
                   bill_allocations, batch_id)
               select $1, t.voucher_guid, t.line_no, t.ledger_name, t.amount, t.is_debit, t.bill_allocations, $2
                 from %1$s.aiba_l t', v_tmp) using v_company, p_run_id;
      execute format('insert into src_tally.voucher_inventory_line (source_company_id, voucher_guid, line_no, stock_item, quantity, unit,
                   rate, amount, godown, batch_id)
               select $1, t.voucher_guid, t.line_no, t.stock_item, t.quantity, t.unit, t.rate, t.amount, t.godown, $2
                 from %1$s.aiba_i t', v_tmp) using v_company, p_run_id;

      -- verify: per-row hashes, recon (same snapshot), orphan ledger lines
      execute format('select not exists (
                 select from (select ''master'' as kind, s.guid, s.h from %1$s.aiba_sm s
                              union all select ''voucher'', s.guid, s.h from %1$s.aiba_sv s) src
                 full join src_tally.local_hashes($1) loc on loc.kind = src.kind and loc.guid = src.guid
                 where src.h is distinct from loc.h)', v_tmp) into v_hashes_ok using v_company;
      execute format($q$select jsonb_build_object(
          'masters', coalesce((select jsonb_object_agg(t, jsonb_build_object('count', n, 'deleted', d)) from (
              select coalesce(master_type, '(none)') as t, count(*) as n, count(*) filter (where is_deleted) as d
                from %1$s.aiba_sm group by 1) x), '{}'::jsonb),
          'vouchers', coalesce((select jsonb_object_agg(t, jsonb_build_object('count', n, 'amount', a, 'cancelled', c,
                                                                              'optional', o, 'deleted', d)) from (
              select coalesce(voucher_type, '(none)') as t, count(*) as n, coalesce(sum(amount), 0) as a,
                     count(*) filter (where is_cancelled) as c, count(*) filter (where is_optional) as o,
                     count(*) filter (where is_deleted) as d
                from %1$s.aiba_sv group by 1) x), '{}'::jsonb),
          'ledger_lines', coalesce((select jsonb_object_agg(t, jsonb_build_object('count', n, 'amount', a)) from (
              select coalesce(voucher_type, '(none)') as t, sum(ln) as n, coalesce(sum(la), 0) as a
                from %1$s.aiba_sv group by 1 having sum(ln) > 0) x), '{}'::jsonb),
          'inventory_lines', coalesce((select jsonb_object_agg(t, jsonb_build_object('count', n, 'amount', a, 'quantity', q)) from (
              select coalesce(voucher_type, '(none)') as t, sum(inn) as n, coalesce(sum(ia), 0) as a, coalesce(sum(iq), 0) as q
                from %1$s.aiba_sv group by 1 having sum(inn) > 0) x), '{}'::jsonb))$q$, v_tmp)
        into v_recon_src;
      select jsonb_build_object(
          'masters', coalesce((select jsonb_object_agg(x.t, jsonb_build_object('count', x.n, 'deleted', x.d)) from (
              select coalesce(m.master_type, '(none)') as t, count(*) as n, count(*) filter (where m.is_deleted) as d
                from src_tally.master m where m.source_company_id = v_company group by 1) x), '{}'::jsonb),
          'vouchers', coalesce((select jsonb_object_agg(x.t, jsonb_build_object('count', x.n, 'amount', x.a, 'cancelled', x.c,
                                                                                'optional', x.o, 'deleted', x.d)) from (
              select coalesce(v.voucher_type, '(none)') as t, count(*) as n, coalesce(sum(v.amount), 0) as a,
                     count(*) filter (where v.is_cancelled) as c, count(*) filter (where v.is_optional) as o,
                     count(*) filter (where v.is_deleted) as d
                from src_tally.voucher v where v.source_company_id = v_company group by 1) x), '{}'::jsonb),
          'ledger_lines', coalesce((select jsonb_object_agg(x.t, jsonb_build_object('count', x.n, 'amount', x.a)) from (
              select coalesce(v.voucher_type, '(none)') as t, count(*) as n, coalesce(sum(l.amount), 0) as a
                from src_tally.voucher_ledger_line l
                join src_tally.voucher v on v.source_company_id = l.source_company_id and v.guid = l.voucher_guid
               where l.source_company_id = v_company group by 1) x), '{}'::jsonb),
          'inventory_lines', coalesce((select jsonb_object_agg(x.t, jsonb_build_object('count', x.n, 'amount', x.a, 'quantity', x.q)) from (
              select coalesce(v.voucher_type, '(none)') as t, count(*) as n, coalesce(sum(i.amount), 0) as a,
                     coalesce(sum(i.quantity), 0) as q
                from src_tally.voucher_inventory_line i
                join src_tally.voucher v on v.source_company_id = i.source_company_id and v.guid = i.voucher_guid
               where i.source_company_id = v_company group by 1) x), '{}'::jsonb))
        into v_recon_rep;
      v_recon := jsonb_build_object('source', v_recon_src, 'replica', v_recon_rep);
      v_recon_ok := v_recon_src = v_recon_rep;
      select count(*) into v_orphans
        from src_tally.voucher_ledger_line l
        join src_tally.voucher v on v.source_company_id = l.source_company_id and v.guid = l.voucher_guid
       where l.source_company_id = v_company and not v.is_deleted
         and not exists (select from src_tally.master m where m.source_company_id = v_company and m.master_type = 'ledger'
                                                         and not m.is_deleted and m.name = l.ledger_name);
      perform set_config('plan_cache_mode', v_pcm, true);   -- 03c R8

      if not (v_hashes_ok and v_recon_ok) then
        raise exception using errcode = 'AIB01', message = 'replica verification failed';
      end if;
      v_status := 'trusted';
    end if;
  exception
    when others or query_canceled then
      v_err := sqlstate;   -- SQLSTATE only: libpq and remote messages may name the host or the user
      get stacked diagnostics v_ctx = pg_exception_context;
      if v_tc is not null then   -- a dblink call was in flight
        v_src_ms := v_src_ms + extract(epoch from clock_timestamp() - v_tc) * 1000;
      end if;
      begin
        if 'aiba_src' = any (coalesce(replica_dblink.dblink_get_connections(), '{}'::text[])) then
          perform replica_dblink.dblink_disconnect('aiba_src');
        end if;
      exception when others then
        null;
      end;
      -- A2-16: a cancel (57014) reported by the source carries dblink's context line 'while <action> on dblink
      -- connection named "aiba_src"' directly above this function's own frame (its 'SQL statement "…"' line, or
      -- the 'PL/pgSQL function src_tally.pull_company(…)' line for a simple expression). Only the context above
      -- that frame line is read (the source's own context lines, dblink's line, this function's statement), so
      -- no caller's query text can fake it. Any other cancel or statement timeout is local: the source
      -- connection is closed above and the cancel goes through.
      if v_err = '57014' then
        v_ctx := E'\n' || coalesce(v_ctx, '');
        v_ctx := case when strpos(v_ctx, E'\nPL/pgSQL function src_tally.pull_company(') > 0
                      then left(v_ctx, strpos(v_ctx, E'\nPL/pgSQL function src_tally.pull_company(') - 1) else '' end;
        if not v_ctx ~ E'\nwhile [a-z ]+ on dblink connection named "aiba_src"(\nSQL statement "|$)' then
          raise;
        end if;
      end if;
      if v_ms is null and v_src_ms is not null then
        v_ms := round(v_src_ms)::int;
      end if;
      v_mu := null; v_md := null; v_vu := null; v_vd := null;
      if v_err = 'AIB01' then
        v_status := 'untrusted';
        v_err := null;
      else
        v_status := 'failed';
        v_recon := null; v_recon_ok := null; v_hashes_ok := null; v_orphans := null;
      end if;
  end;

  v_landed := clock_timestamp();
  if v_status = 'trusted' and v_prev_as_of is not null and v_t > v_prev_as_of then
    v_lag := round(extract(epoch from v_landed - v_t))::int;
  end if;

  insert into app.replica_state as s (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
      last_trusted_at, trusted_as_of)
  values (p_link_id, v_business, p_run_id, v_landed, v_status::app.replica_status, v_t,
      case when v_status = 'trusted' then v_landed end, case when v_status = 'trusted' then v_t end)
  on conflict (link_id) do update set business_id = excluded.business_id, last_run_id = excluded.last_run_id,
      last_attempt_at = excluded.last_attempt_at, last_status = excluded.last_status,
      source_last_sync_at = case when excluded.last_status = 'trusted' then excluded.source_last_sync_at
                                 else coalesce(excluded.source_last_sync_at, s.source_last_sync_at) end,
      last_trusted_at = case when excluded.last_status = 'trusted' then excluded.last_trusted_at else s.last_trusted_at end,
      trusted_as_of = case when excluded.last_status = 'trusted' then excluded.trusted_as_of else s.trusted_as_of end;

  insert into src_tally.replica_company_run (run_id, link_id, business_id, source_company_id, status, error_sqlstate,
      source_snapshot_at, source_last_sync_at, source_sync_running, masters_upserted, masters_deleted, vouchers_upserted,
      vouchers_deleted, recon, recon_ok, hashes_ok, orphan_ledger_lines, source_queries, source_ms, lag_seconds, finished_at)
  values (p_run_id, p_link_id, v_business, v_company, v_status, v_err, v_snap, v_t, v_running, v_mu, v_md, v_vu, v_vd,
      v_recon, v_recon_ok, v_hashes_ok, v_orphans, v_q, v_ms, v_lag, v_landed);
  return v_status;
end $fn$;
