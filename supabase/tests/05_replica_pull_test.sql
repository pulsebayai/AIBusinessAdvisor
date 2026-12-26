-- 02 plan step 8 (M6): the pull job against the local source stub.
-- AC-1  lag: `replica_company_run.lag_seconds` = landed − T, set only on the first trusted run that sees a NEW T
--       (a later run with the same T records null). T per company, one stub case each: A = latest SUCCESSFUL
--       sync_runs.finished_at (a later failed run does not count), X = tally_companies.last_synced_at (no
--       sync_runs), Y = newest synced_at over masters and vouchers (no sync_runs, last_synced_at null).
--       T is moved to clock − 120 s at the stub, so lag ∈ [120, 180] and equals finished_at − T (± 1 s).
--       The first-ever pull's lag is not asserted (see the spec note in plan.md session log, tester step 8).
-- AC-2  recon: per company `recon` = {"source": {...}, "replica": {...}} with sections masters (per master_type:
--       count, deleted), vouchers (per voucher_type: count, amount, cancelled, optional, deleted), ledger_lines
--       (per voucher_type: count, amount), inventory_lines (per voucher_type: count, amount, quantity); the
--       source half equals the figures read at the stub through the admin DSN, the replica half equals the
--       source half. Entries with count 0 are ignored on both sides. A test trigger that damages a landed line
--       ⇒ `untrusted`, recon_ok and hashes_ok false, the run's writes roll back (the replica keeps the last
--       trusted snapshot), `replica_state` keeps last_trusted_at, and the header is `being_checked`; once the
--       trigger is gone the next run heals the copy (`trusted`, header `fresh`).
-- AC-3  one stub mutation + one run per case: amount edit, cancel, soft delete with synced_at and alter_id
--       unchanged, line rewrite with new line ids and the same content (0 writes), line rewrite with changed
--       content (lines replaced), voucher hard delete (row and lines removed), master edit, master soft + hard
--       delete, new voucher. Per run the counters masters_upserted|masters_deleted|vouchers_upserted|
--       vouchers_deleted name exactly the rows that changed. Company deleted at the stub ⇒ `disconnected`,
--       `source_missing_since` set (and kept on the next run), landed rows kept, header `being_checked`.
-- AC-5  a second run with no source change writes nothing to the 6 data tables (xmin, ctid and batch_id of
--       every row unchanged; pg_stat_xact_user_tables ins/upd/del deltas 0) and is `trusted` with 0 counters.
-- AC-8  `orphan_ledger_lines` = 3 for stub company A (P-003's party: soft-deleted master; J-001 and J-002:
--       no master; S-006 is a deleted voucher, not counted), 0 for X; 4 once A's master "Electricity Charges"
--       is soft-deleted.
-- AC-11 X gets a duplicate line_no (PK violation on insert) plus an amount edit ⇒ X `failed` with 23505 and
--       every X row unchanged (no partial write), Y `trusted` in the same run, run `partial`, X's
--       replica_state keeps last_trusted_at, and no dblink connection is left open.
-- AC-15 (data) master `data` keys ⊆ data_keys(master_type), voucher keys ⊆ data_keys('voucher'); exact
--       data_keys lists per spec (03c: ledger gains BILLALLOCATIONS.LIST; opening_bill pinned, 03c R1/D1); exact landed
--       `data` for one master of each kind; GSTIN only as the
--       2-character PARTYGSTIN_STATE; bill allocations always arrays (a non-array object is wrapped) with keys
--       ⊆ data_keys('bill_allocation'); no leak marker of the stub (excluded keys and columns, .test contacts,
--       placeholder GSTINs, user/connection ids) in any src_tally row.
-- Source stub: reset through `tally_source_admin_dsn_ci` first and last (remote writes commit outside this
-- transaction). Businesses, memberships, links and consents are inserted here and rolled back (spec M-3).
-- Businesses b8…01 → stub A, b8…02 → X, b8…03 → Y (owner a…01); links d8…01/02/03 (pulled in id order).
-- Hosted dev (`app.test_target = 'hosted'`): structure only (functions exist, data_keys lists); never
-- run_pull, Vault, source_dsn or the stub.
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message: libpq messages name hosts).
begin;
select plan(106);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.x(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.as_role(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Source access as replica_writer through a one-off connection from the admin DSN (never printed).
create function pg_temp.src(p_sql text, p_exec boolean default false) returns text language plpgsql as $$
declare r text; c text := current_setting('t05.admin_dsn', true);
begin
  set local role replica_writer;
  if p_exec then
    r := replica_dblink.dblink_exec(c, p_sql);
  else
    select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  end if;
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

create function pg_temp.run() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) $$;

create function pg_temp.last_run() returns text language sql as $$
  select pg_temp.q('select max(id)::text from src_tally.replica_run') $$;

-- One expression over the latest replica_company_run row of a link.
create function pg_temp.cr(p_link uuid, p_expr text) returns text language sql as $$
  select pg_temp.q(format('select (%s)::text from src_tally.replica_company_run where link_id = %L
                           order by run_id desc limit 1', p_expr, p_link)) $$;

-- status|masters_upserted|masters_deleted|vouchers_upserted|vouchers_deleted of the latest run of a link.
create function pg_temp.counters(p_link uuid) returns text language sql as $$
  select pg_temp.cr(p_link, $e$concat_ws('|', status, coalesce(masters_upserted::text, 'NULL'),
    coalesce(masters_deleted::text, 'NULL'), coalesce(vouchers_upserted::text, 'NULL'),
    coalesce(vouchers_deleted::text, 'NULL'))$e$) $$;

-- Physical identity of every landed row of the given companies in the 6 data tables (key, xmin, ctid, batch_id).
create function pg_temp.snap(p_companies uuid[]) returns text language sql as $$
  select pg_temp.q(format($f$select md5(string_agg(x, E'\n' order by x)) || ':' || count(*) from (
      select concat_ws('|', 'company', source_company_id, xmin, ctid, batch_id) x from src_tally.company where source_company_id = any (%1$L)
      union all select concat_ws('|', 'master', source_company_id, guid, xmin, ctid, batch_id) from src_tally.master where source_company_id = any (%1$L)
      union all select concat_ws('|', 'voucher', source_company_id, guid, xmin, ctid, batch_id) from src_tally.voucher where source_company_id = any (%1$L)
      union all select concat_ws('|', 'ledger', source_company_id, voucher_guid, line_no, xmin, ctid, batch_id) from src_tally.voucher_ledger_line where source_company_id = any (%1$L)
      union all select concat_ws('|', 'inventory', source_company_id, voucher_guid, line_no, xmin, ctid, batch_id) from src_tally.voucher_inventory_line where source_company_id = any (%1$L)
      union all select concat_ws('|', 'sync_run', source_company_id, source_id, xmin, ctid, batch_id) from src_tally.sync_run where source_company_id = any (%1$L)
    ) s$f$, p_companies)) $$;

-- ins+upd+del so far in this transaction on the 6 data tables.
create function pg_temp.stat6() returns text language sql as $$
  select pg_temp.q($q$select sum(n_tup_ins + n_tup_upd + n_tup_del)::text from pg_stat_xact_user_tables
    where schemaname = 'src_tally' and relname in ('company', 'master', 'voucher', 'voucher_ledger_line',
      'voucher_inventory_line', 'sync_run')$q$) $$;

-- Rows landed for one company: company|masters|vouchers|ledger lines|inventory lines|sync_runs.
create function pg_temp.landed(p_company uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from src_tally.company where source_company_id = %1$L),
      (select count(*) from src_tally.master where source_company_id = %1$L),
      (select count(*) from src_tally.voucher where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_ledger_line where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_inventory_line where source_company_id = %1$L),
      (select count(*) from src_tally.sync_run where source_company_id = %1$L))$f$, p_company)) $$;

-- The header status of a business as its owner a…01 sees it.
create function pg_temp.hdr(p_business uuid) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-4000-8000-000000000001',
                     'role', 'authenticated')::text, true);
  set local role authenticated;
  select freshness_status into r from metrics.today_header(p_business);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- AC-2: the recon figures computed at the stub (admin view) for one company, in the recon shape.
create function pg_temp.src_recon_sql(p_company uuid) returns text language sql immutable as $$
  select format($f$select jsonb_build_object(
    'masters', (select jsonb_object_agg(master_type, jsonb_build_object('count', n, 'deleted', d)) from (
        select master_type, count(*) n, count(*) filter (where is_deleted) d from public.tally_masters
         where company_id = %1$L group by master_type) s),
    'vouchers', (select jsonb_object_agg(voucher_type, jsonb_build_object('count', n, 'amount', a, 'cancelled', c,
          'optional', o, 'deleted', d)) from (
        select voucher_type, count(*) n, coalesce(sum(amount), 0) a, count(*) filter (where is_cancelled) c,
               count(*) filter (where is_optional) o, count(*) filter (where is_deleted) d
          from public.tally_vouchers where company_id = %1$L group by voucher_type) s),
    'ledger_lines', (select jsonb_object_agg(voucher_type, jsonb_build_object('count', n, 'amount', a)) from (
        select v.voucher_type, count(*) n, coalesce(sum(e.amount), 0) a from public.tally_voucher_ledger_entries e
          join public.tally_vouchers v on v.id = e.voucher_id where v.company_id = %1$L group by v.voucher_type) s),
    'inventory_lines', (select jsonb_object_agg(voucher_type, jsonb_build_object('count', n, 'amount', a, 'quantity', q)) from (
        select v.voucher_type, count(*) n, coalesce(sum(e.amount), 0) a, coalesce(sum(e.quantity), 0) q
          from public.tally_voucher_inventory_entries e
          join public.tally_vouchers v on v.id = e.voucher_id where v.company_id = %1$L group by v.voucher_type) s)
    )::text$f$, p_company) $$;

-- Recon normal form: the 4 sections, each without count-0 entries (a missing section = {}).
-- Text → jsonb without aborting the file ('ERROR …' or junk becomes {"unparsable": …}).
create function pg_temp.j(p text) returns jsonb language plpgsql immutable as $$
begin
  return p::jsonb;
exception when others then
  return jsonb_build_object('unparsable', coalesce(p, 'NULL'));
end $$;

create function pg_temp.recon_norm(j jsonb) returns jsonb language sql immutable as $$
  select jsonb_object_agg(sec, coalesce((select jsonb_object_agg(e.k, e.v) from jsonb_each(j -> sec) e(k, v)
                                          where jsonb_typeof(j -> sec) = 'object' and (e.v ->> 'count')::numeric > 0),
                                         '{}'::jsonb))
    from unnest(array['masters', 'vouchers', 'ledger_lines', 'inventory_lines']) sec $$;

-- Local only: the stub admin DSN from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Structure (runs on hosted too)
-- ============================================================================================================
select has_function('src_tally', 'run_pull', array['text', 'text'], 'src_tally.run_pull(text, text) should exist');
select has_function('src_tally', 'local_hashes', array['uuid'], 'src_tally.local_hashes(uuid) should exist');
select has_function('src_tally', 'data_keys', array['text'], 'src_tally.data_keys(text) should exist');

-- AC-15: the allow-lists (spec §Data key allow-list). Landed key names: PARTYGSTIN lands as PARTYGSTIN_STATE.
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('ledger')) k order by k), ',')$$),
  'BILLALLOCATIONS.LIST,BILLCREDITPERIOD,CLOSINGBALANCE,ISBILLWISEON,OPENINGBALANCE,PARENT,PARTYGSTIN_STATE',
  'data_keys(''ledger'') (03c R1: BILLALLOCATIONS.LIST added)');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('group')) k order by k), ',')$$),
  '@RESERVEDNAME,AFFECTSSTOCK,ISDEEMEDPOSITIVE,PARENT', 'data_keys(''group'')');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('stock_item')) k order by k), ',')$$),
  'BASEUNITS,CLOSINGBALANCE,CLOSINGVALUE,COSTINGMETHOD,GSTDETAILS.LIST,HSNDETAILS.LIST,OPENINGBALANCE,OPENINGRATE,OPENINGVALUE,PARENT,VALUATIONMETHOD',
  'data_keys(''stock_item'')');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('voucher_type')) k order by k), ',')$$),
  'NUMBERINGSTYLE,PARENT', 'data_keys(''voucher_type'')');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('godown')) k order by k), ',')
                                              || '/' || array_to_string(src_tally.data_keys('unit'), ',')$$),
  'PARENT/PARENT', 'data_keys of any other master type (godown, unit) = PARENT');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(src_tally.data_keys('voucher'), ',')$$),
  'BASEVOUCHERTYPE', 'data_keys(''voucher'')');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('bill_allocation')) k order by k), ',')$$),
  'AMOUNT,BILLCREDITPERIOD,BILLDATE,BILLTYPE,NAME', 'data_keys(''bill_allocation'')');
select is(pg_temp.as_role('replica_writer', $$select array_to_string(array(select unnest(src_tally.data_keys('opening_bill')) k order by k), ',')$$),
  'BILLCREDITPERIOD,BILLDATE,BILLTYPE,ISADVANCE,NAME,OPENINGBALANCE', 'data_keys(''opening_bill'') (03c R1, D1: the 6 inner keys of an opening bill)');

-- ============================================================================================================
-- Setup (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b8000000-0000-4000-8000-000000000001', 'Pull Test A (test)', 'electronics', 'retailer', 'KA'),
      ('b8000000-0000-4000-8000-000000000002', 'Pull Test X (test)', 'electronics', 'retailer', 'KA'),
      ('b8000000-0000-4000-8000-000000000003', 'Pull Test Y (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('b8000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics'),
      ('d8000000-0000-4000-8000-000000000002', 'b8000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics'),
      ('d8000000-0000-4000-8000-000000000003', 'b8000000-0000-4000-8000-000000000003', 'tally', '5c000000-0000-4000-8000-000000000005', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b8000000-0000-4000-8000-000000000001', 'tally', 'test-v1'),
      ('b8000000-0000-4000-8000-000000000002', 'tally', 'test-v1'),
      ('b8000000-0000-4000-8000-000000000003', 'tally', 'test-v1')$$), 'ok',
    'setup: 3 businesses linked to stub companies A, X, Y with open consent') end;

-- ============================================================================================================
-- Run 1: first load
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'run 1 (first load): run_pull returns ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', status, trigger, finished_at is not null, error_sqlstate is null)
                       from src_tally.replica_run order by id desc limit 1$$),
          'ok|test|t|t', 'run 1: replica_run recorded ok, trigger test, finished') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$concat_ws('|', status, recon_ok, hashes_ok, coalesce(error_sqlstate, 'none'), run_id = (select max(id) from src_tally.replica_run))$$),
          'trusted|t|t|none|t', 'run 1: A trusted, recon_ok, hashes_ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$concat_ws('|', status, recon_ok, hashes_ok)$$),
          'trusted|t|t', 'run 1: X trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000003', $$concat_ws('|', status, recon_ok, hashes_ok)$$),
          'trusted|t|t', 'run 1: Y trusted') end;

-- Landed rows = what the reader may see (admin counts; sync_runs of the last 30 days only)
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000001'),
          pg_temp.must(pg_temp.src($$select concat_ws('|', 1,
             (select count(*) from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.tally_voucher_ledger_entries e join public.tally_vouchers v on v.id = e.voucher_id
               where v.company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.tally_voucher_inventory_entries e join public.tally_vouchers v on v.id = e.voucher_id
               where v.company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000001'
               and finished_at > now() - interval '30 days'))$$)),
          'A landed: company, all masters, vouchers, ledger and inventory lines (incl. null company_id), sync_runs of 30 days') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000004'), '1|4|2|4|1|0', 'X landed: 1|4|2|4|1|0') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select string_agg(source_id::text, ',' order by source_id) from src_tally.sync_run
                       where source_company_id = '5c000000-0000-4000-8000-000000000001'$$),
          pg_temp.must(pg_temp.src($$select string_agg(id::text, ',' order by id) from public.sync_runs
             where company_id = '5c000000-0000-4000-8000-000000000001' and finished_at > now() - interval '30 days'$$)),
          'A sync_run: exactly the source runs of the last 30 days, keyed by source id') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', name, tally_guid, books_from, last_master_alter_id, last_voucher_alter_id,
                         to_char(last_synced_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), last_status, needs_full_resync,
                         to_char(source_created_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'),
                         to_char(source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'),
                         coalesce(source_missing_since::text, 'none'))
                       from src_tally.company where source_company_id = '5c000000-0000-4000-8000-000000000001'$$),
          pg_temp.must(pg_temp.src($$select concat_ws('|', name, tally_guid, books_from, last_master_alter_id, last_voucher_alter_id,
                         to_char(last_synced_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), last_status, needs_full_resync,
                         to_char(created_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'),
                         to_char(updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'none')
                       from public.tally_companies where id = '5c000000-0000-4000-8000-000000000001'$$)),
          'A company row: typed columns as at the source, source_missing_since null') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q(format($q$select (count(*) > 0 and count(*) filter (where batch_id <> %s) = 0)::text from (
            select batch_id from src_tally.company union all select batch_id from src_tally.master
            union all select batch_id from src_tally.voucher union all select batch_id from src_tally.voucher_ledger_line
            union all select batch_id from src_tally.voucher_inventory_line union all select batch_id from src_tally.sync_run) s$q$,
            pg_temp.must(pg_temp.last_run()))),
          'true', 'run 1: every landed row carries batch_id = the run id') end;

-- AC-2: recon
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.j(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$pg_temp.recon_norm(recon -> 'source')$$)),
          pg_temp.j(pg_temp.must(pg_temp.q(format('select pg_temp.recon_norm(%L::jsonb)::text',
            pg_temp.src(pg_temp.src_recon_sql('5c000000-0000-4000-8000-000000000001')))))),
          'AC-2: A recon.source = per master_type / voucher_type figures at the stub') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001',
            $$pg_temp.recon_norm(recon -> 'replica') = pg_temp.recon_norm(recon -> 'source') and recon -> 'source' <> '{}'::jsonb$$),
          'true', 'AC-2: A recon.replica = recon.source') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.j(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$pg_temp.recon_norm(recon -> 'source')$$)),
          pg_temp.j(pg_temp.must(pg_temp.q(format('select pg_temp.recon_norm(%L::jsonb)::text',
            pg_temp.src(pg_temp.src_recon_sql('5c000000-0000-4000-8000-000000000004')))))),
          'AC-2: X recon.source = figures at the stub') end;

-- AC-8: orphans
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', 'orphan_ledger_lines'), '3',
          'AC-8: A orphan_ledger_lines = 3 (deleted master''s name counted, deleted voucher''s line not)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000002', 'orphan_ledger_lines'), '0', 'AC-8: X orphan_ledger_lines = 0') end;

-- AC-15: minimisation in the landed data
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select (count(distinct m.guid) filter (where true) > 0)::text || '/' || count(*) filter (where not k = any (src_tally.data_keys(m.master_type)))
                       from src_tally.master m left join lateral jsonb_object_keys(m.data) k on true$$),
          'true/0', 'AC-15: every master data key is in data_keys(master_type)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select (count(distinct v.guid) > 0)::text || '/' || count(*) filter (where not k = any (src_tally.data_keys('voucher')))
                       from src_tally.voucher v left join lateral jsonb_object_keys(v.data) k on true$$),
          'true/0', 'AC-15: every voucher data key is in data_keys(''voucher'')') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select string_agg(guid || '=' || data::text, E'\n' order by guid) from src_tally.master
                       where guid in ('a-led-001', 'a-led-007', 'a-led-012', 'a-grp-001', 'a-itm-001', 'a-vty-001', 'a-unt-001', 'a-gdn-002')$$),
          concat_ws(E'\n',
            'a-gdn-002={"PARENT": "Main Location"}',
            'a-grp-001={"PARENT": "Primary", "AFFECTSSTOCK": "No", "@RESERVEDNAME": "Current Assets", "ISDEEMEDPOSITIVE": "Yes"}',
            'a-itm-001={"PARENT": "Laptops", "BASEUNITS": "Nos", "OPENINGRATE": "45000.00/Nos", "CLOSINGVALUE": "-540000.00", "OPENINGVALUE": "-180000.00", "COSTINGMETHOD": "Avg. Cost", "CLOSINGBALANCE": "12 Nos", "OPENINGBALANCE": "4 Nos", "GSTDETAILS.LIST": [{"RATE": "18", "TAXABILITY": "Taxable"}], "HSNDETAILS.LIST": [{"HSNCODE": "8471", "APPLICABLEFROM": "20260401"}], "VALUATIONMETHOD": "Avg. Price"}',
            'a-led-001={"PARENT": "Sundry Debtors", "ISBILLWISEON": "Yes", "CLOSINGBALANCE": {"#text": "-25000.00"}, "OPENINGBALANCE": {"#text": "-25000.00"}, "BILLCREDITPERIOD": "30 Days", "PARTYGSTIN_STATE": "29"}',
            'a-led-007={"PARENT": "Sales Accounts", "ISBILLWISEON": "No", "OPENINGBALANCE": "0"}',
            'a-led-012={"PARENT": "Bank Accounts", "OPENINGBALANCE": {"#text": "-500000.00"}}',
            'a-unt-001={"PARENT": ""}',
            'a-vty-001={"PARENT": "Sales", "NUMBERINGSTYLE": "Manual"}'),
          'AC-15: exact landed data per master kind (values raw, excluded keys gone, GSTIN as its state code)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select data::text from src_tally.voucher where guid = 'a-vch-001'$$), '{"BASEVOUCHERTYPE": "Sales"}',
          'AC-15: voucher data keeps only BASEVOUCHERTYPE (no PARTYGSTIN, buyer name or e-mail)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', count(*) filter (where data ? 'PARTYGSTIN_STATE'),
                         count(*) filter (where data ? 'PARTYGSTIN'),
                         coalesce(bool_and(char_length(data ->> 'PARTYGSTIN_STATE') = 2) filter (where data ? 'PARTYGSTIN_STATE'), false),
                         string_agg(distinct data ->> 'PARTYGSTIN_STATE', ',' order by data ->> 'PARTYGSTIN_STATE'))
                       from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000001'$$),
          '6|0|t|27,29,33', 'AC-15: GSTIN only as the 2-character PARTYGSTIN_STATE (6 A ledgers), never PARTYGSTIN') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', count(*), count(*) filter (where jsonb_typeof(l.bill_allocations) <> 'array'),
                         sum(jsonb_array_length(case jsonb_typeof(l.bill_allocations) when 'array' then l.bill_allocations end)),
                         (select count(*) from src_tally.voucher_ledger_line l2
                            cross join lateral jsonb_array_elements(case jsonb_typeof(l2.bill_allocations) when 'array' then l2.bill_allocations end) a(e)
                            cross join lateral jsonb_object_keys(a.e) k
                           where l2.source_company_id = l.source_company_id and not k = any (src_tally.data_keys('bill_allocation'))))
                       from src_tally.voucher_ledger_line l
                      where l.source_company_id = '5c000000-0000-4000-8000-000000000001' and l.bill_allocations is not null
                      group by l.source_company_id$$),
          '10|0|10|0', 'AC-15: A''s 10 lines with bill allocations hold arrays (10 allocations), keys within data_keys(''bill_allocation'')') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select bill_allocations::text from src_tally.voucher_ledger_line
                       where source_company_id = '5c000000-0000-4000-8000-000000000001' and voucher_guid = 'a-vch-010' and line_no = 2$$),
          '[{"NAME": "S-001", "AMOUNT": "122720.00", "BILLDATE": "20261202", "BILLTYPE": "Agst Ref"}]',
          'AC-15: a non-array bill-allocation object is wrapped in an array (R-001, whose lines have null company_id)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select (select count(*) > 0 from src_tally.master)::text || '|' || count(*) from (
            select row_to_json(t)::text j from src_tally.company t union all select row_to_json(t)::text from src_tally.master t
            union all select row_to_json(t)::text from src_tally.voucher t union all select row_to_json(t)::text from src_tally.voucher_ledger_line t
            union all select row_to_json(t)::text from src_tally.voucher_inventory_line t union all select row_to_json(t)::text from src_tally.sync_run t
            union all select row_to_json(t)::text from src_tally.replica_company_run t union all select row_to_json(t)::text from src_tally.replica_run t) s
          where j ~* '(\.test|STUB-GSTIN|stub-mobile|private note|STUB-TRK|STUB-ACCOUNT|STUB-NOT-A-PAN|STUB-PO|Cost Category|stub timeout|connector note|Delivered;|BUYEREMAIL|BASICBUYERNAME|SORTPOSITION|GSTAPPLICABLE|INTERESTCOLLECTION|Stub Contact|5b00000|5a00000|"counts"|ACCOUNTNUMBER|DESCRIPTION|PREFIXLIST|VOUCHERKEY)'$$),
          'true|0', 'AC-15: no leak marker of the stub (excluded keys/columns, contacts, GSTINs, user/connection ids) in any src_tally row') end;

-- ============================================================================================================
-- AC-5: run 2 with no source change writes nothing
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.snap', pg_temp.snap(array['5c000000-0000-4000-8000-000000000001', '5c000000-0000-4000-8000-000000000004',
                                                       '5c000000-0000-4000-8000-000000000005']::uuid[]), true);
    perform set_config('t05.stat', pg_temp.stat6(), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'run 2 (no source change): ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.snap(array['5c000000-0000-4000-8000-000000000001', '5c000000-0000-4000-8000-000000000004',
                             '5c000000-0000-4000-8000-000000000005']::uuid[]),
          pg_temp.must(current_setting('t05.snap', true)), 'AC-5: xmin, ctid and batch_id of every landed row unchanged') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.stat6(), pg_temp.must(current_setting('t05.stat', true)),
          'AC-5: 0 inserts, updates or deletes on the 6 data tables (pg_stat_xact_user_tables)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.counters('d8000000-0000-4000-8000-000000000001') || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000002')
          || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000003'),
          'trusted|0|0|0|0;trusted|0|0|0|0;trusted|0|0|0|0', 'AC-5: A, X, Y trusted with 0 upserts and deletes') end;

-- ============================================================================================================
-- AC-1: T per company, and lag only on a new T
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$to_char(source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')$$),
          pg_temp.must(pg_temp.src($$select to_char(max(finished_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') from public.sync_runs
                                    where company_id = '5c000000-0000-4000-8000-000000000001' and status = 'success'$$)),
          'AC-1: A T = latest successful sync_runs.finished_at') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$to_char(source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')$$),
          pg_temp.must(pg_temp.src($$select to_char(last_synced_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') from public.tally_companies
                                    where id = '5c000000-0000-4000-8000-000000000004'$$)),
          'AC-1: X (no sync_runs) T = tally_companies.last_synced_at') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000003', $$to_char(source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')$$),
          pg_temp.must(pg_temp.src($$select to_char(greatest(
                (select max(synced_at) from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000005'),
                (select max(synced_at) from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000005'))
              at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')$$)),
          'AC-1: Y (no sync_runs, no last_synced_at) T = newest synced_at over masters and vouchers') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws('|', coalesce(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$coalesce(lag_seconds::text, 'NULL')$$), 'no row'),
                         coalesce(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$coalesce(lag_seconds::text, 'NULL')$$), 'no row'),
                         coalesce(pg_temp.cr('d8000000-0000-4000-8000-000000000003', $$coalesce(lag_seconds::text, 'NULL')$$), 'no row')),
          'NULL|NULL|NULL', 'AC-1: run 2 saw the same T as run 1, so lag_seconds is null for A, X, Y') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$
    insert into public.sync_runs (company_id, trigger, status, started_at, finished_at) values
      ('5c000000-0000-4000-8000-000000000001', 'auto', 'success', now() - interval '125 seconds', now() - interval '120 seconds'),
      ('5c000000-0000-4000-8000-000000000001', 'auto', 'failed', now() - interval '60 seconds', now() - interval '30 seconds'),
      ('5c000000-0000-4000-8000-000000000001', 'auto', 'running', now() - interval '10 seconds', null);
    update public.tally_companies set last_synced_at = now() - interval '120 seconds' where id = '5c000000-0000-4000-8000-000000000004';
    update public.tally_vouchers set synced_at = now() - interval '120 seconds'
     where company_id = '5c000000-0000-4000-8000-000000000005' and guid = 'y-vch-001'$$, true),
    'UPDATE 1', 'stub: new T = clock − 120 s for A (success run; later failed and running runs), X and Y') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'run 3 (new Tally sync times): ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$to_char(source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')
                       || '|' || (lag_seconds between 120 and 180) || '|' || (abs(lag_seconds - extract(epoch from finished_at - source_last_sync_at)) <= 1)
                       || '|' || source_sync_running$$),
          pg_temp.must(pg_temp.src($$select to_char(max(finished_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') from public.sync_runs
                                    where company_id = '5c000000-0000-4000-8000-000000000001' and status = 'success'$$)) || '|true|true|true',
          'AC-1: A T = the new success run (not the later failed one), lag = landed − T in [120, 180], sync running recorded') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$to_char(source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')
                       || '|' || (lag_seconds between 120 and 180) || '|' || (abs(lag_seconds - extract(epoch from finished_at - source_last_sync_at)) <= 1)$$),
          pg_temp.must(pg_temp.src($$select to_char(last_synced_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') from public.tally_companies
                                    where id = '5c000000-0000-4000-8000-000000000004'$$)) || '|true|true',
          'AC-1: X T = new last_synced_at, lag in [120, 180]') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000003', $$to_char(source_last_sync_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US')
                       || '|' || (lag_seconds between 120 and 180) || '|' || (abs(lag_seconds - extract(epoch from finished_at - source_last_sync_at)) <= 1)$$),
          pg_temp.must(pg_temp.src($$select to_char(max(synced_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US') from public.tally_vouchers
                                    where company_id = '5c000000-0000-4000-8000-000000000005'$$)) || '|true|true',
          'AC-1: Y T = the new newest synced_at, lag in [120, 180]') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', s.last_status, s.trusted_as_of = c.source_last_sync_at, s.source_last_sync_at = c.source_last_sync_at,
                         s.last_trusted_at >= c.source_snapshot_at, s.last_run_id = c.run_id)
                       from app.replica_state s join src_tally.replica_company_run c on c.link_id = s.link_id
                      where s.link_id = 'd8000000-0000-4000-8000-000000000001' order by c.run_id desc limit 1$$),
          'trusted|t|t|t|t', 'AC-1/AC-7 input: A replica_state trusted, trusted_as_of = T, last_trusted_at = this run') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'run 4 (no change): ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(concat_ws('|', coalesce(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$coalesce(lag_seconds::text, 'NULL')$$), 'no row'),
                         coalesce(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$coalesce(lag_seconds::text, 'NULL')$$), 'no row'),
                         coalesce(pg_temp.cr('d8000000-0000-4000-8000-000000000003', $$coalesce(lag_seconds::text, 'NULL')$$), 'no row')),
          'NULL|NULL|NULL', 'AC-1: lag set only on the first trusted run that sees the new T (run 4: null)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.hdr('b8000000-0000-4000-8000-000000000001'), 'fresh', 'header for A''s business: fresh') end;

-- ============================================================================================================
-- AC-3: one mutation + one run per case (company A)
-- ============================================================================================================
-- 1 amount edit
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_vouchers set amount = amount + 10 where guid = 'a-vch-002'$$, true), 'UPDATE 1',
          'stub: amount edit on S-002') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 amount edit: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select amount::text from src_tally.voucher where guid = 'a-vch-002'$$) || ';'
          || pg_temp.counters('d8000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.q(format($q$select count(*)::text from src_tally.voucher where batch_id = %s$q$, pg_temp.must(pg_temp.last_run()))),
          '43552.0000;trusted|0|0|1|0;1', 'AC-3 amount edit: landed, exactly 1 voucher written') end;
-- 2 cancel
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_vouchers set is_cancelled = true where guid = 'a-vch-003'$$, true), 'UPDATE 1',
          'stub: cancel S-003') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 cancel: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select is_cancelled::text from src_tally.voucher where guid = 'a-vch-003'$$) || ';'
          || pg_temp.counters('d8000000-0000-4000-8000-000000000001'),
          'true;trusted|0|0|1|0', 'AC-3 cancel: is_cancelled landed') end;
-- 3 soft delete, synced_at and alter_id unchanged
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_vouchers set is_deleted = true where guid = 'a-vch-016'$$, true), 'UPDATE 1',
          'stub: soft delete S-007 (synced_at and alter_id unchanged)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 soft delete: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select is_deleted::text || '|' || (select count(*) from src_tally.voucher_ledger_line l
                         where l.source_company_id = v.source_company_id and l.voucher_guid = v.guid)
                       from src_tally.voucher v where guid = 'a-vch-016'$$) || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000001'),
          'true|4;trusted|0|0|1|0', 'AC-3 soft delete with unchanged synced_at: is_deleted landed, lines kept') end;
-- 4 line rewrite, new line ids, same content
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.snap', pg_temp.snap(array['5c000000-0000-4000-8000-000000000001']::uuid[]), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$with d as (delete from public.tally_voucher_ledger_entries e using public.tally_vouchers v
                                   where v.id = e.voucher_id and v.guid = 'a-vch-001' returning e.*)
                       insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
                                   bill_allocations, cost_allocations, company_id)
                       select voucher_id, user_id, line_no, ledger_name, amount, is_debit, bill_allocations, cost_allocations, company_id
                         from d order by line_no$$, true), 'INSERT 0 4',
          'stub: S-001 ledger lines rewritten with new ids, same content') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 same-content rewrite: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.snap(array['5c000000-0000-4000-8000-000000000001']::uuid[]) || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000001'),
          pg_temp.must(current_setting('t05.snap', true)) || ';trusted|0|0|0|0', 'AC-3 same-content line rewrite: 0 writes') end;
-- 5 line rewrite, changed content
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$with d as (delete from public.tally_voucher_ledger_entries e using public.tally_vouchers v
                                   where v.id = e.voucher_id and v.guid = 'a-vch-002' returning e.*)
                       insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit,
                                   bill_allocations, cost_allocations, company_id)
                       select voucher_id, user_id, line_no, ledger_name, case when line_no = 3 then amount - 21 else amount end,
                              is_debit, bill_allocations, cost_allocations, company_id from d
                       union all
                       select voucher_id, user_id, 5, 'SGST', 21, false, null, null, company_id from d where line_no = 3$$, true),
          'INSERT 0 5', 'stub: S-002 ledger lines rewritten with changed content (one amount, one new line)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 changed rewrite: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select string_agg(concat_ws(':', line_no, ledger_name, amount), ',' order by line_no) from src_tally.voucher_ledger_line
                       where source_company_id = '5c000000-0000-4000-8000-000000000001' and voucher_guid = 'a-vch-002'$$),
          pg_temp.must(pg_temp.src($$select string_agg(concat_ws(':', e.line_no, e.ledger_name, e.amount), ',' order by e.line_no)
                         from public.tally_voucher_ledger_entries e join public.tally_vouchers v on v.id = e.voucher_id
                        where v.guid = 'a-vch-002'$$)),
          'AC-3 changed rewrite: the replica''s S-002 lines equal the source''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.counters('d8000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.q(format($q$select count(*)::text || '/' || count(*) filter (where batch_id = %s) from src_tally.voucher_ledger_line
                         where source_company_id = '5c000000-0000-4000-8000-000000000001' and voucher_guid = 'a-vch-002'$q$, pg_temp.must(pg_temp.last_run()))),
          'trusted|0|0|1|0;5/5', 'AC-3 changed rewrite: lines replaced (all 5 written by this run)') end;
-- 6 voucher hard delete
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$delete from public.tally_vouchers where guid = 'a-vch-008'$$, true), 'DELETE 1',
          'stub: hard delete of purchase SP/0412 (its lines cascade)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 hard delete: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', (select count(*) from src_tally.voucher where guid = 'a-vch-008'),
                         (select count(*) from src_tally.voucher_ledger_line where voucher_guid = 'a-vch-008'),
                         (select count(*) from src_tally.voucher_inventory_line where voucher_guid = 'a-vch-008'))$$)
          || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000001'),
          '0|0|0;trusted|0|0|0|1', 'AC-3 hard delete: voucher and its lines removed') end;
-- 7 master edit
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_masters set parent = 'Current Assets',
                         data = data || '{"OPENINGBALANCE": "500", "EMAIL": "new@gupta-infotech-stub.test"}'
                       where guid = 'a-led-002'$$, true), 'UPDATE 1', 'stub: master edit (ledger Gupta Infotech)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 master edit: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', parent, data ->> 'OPENINGBALANCE', data ? 'EMAIL') from src_tally.master where guid = 'a-led-002'$$)
          || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000001'),
          'Current Assets|500|f;trusted|1|0|0|0', 'AC-3 master edit: landed (excluded key still filtered)') end;
-- 8 master soft delete + hard delete
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_masters set is_deleted = true where guid = 'a-led-015';
                       delete from public.tally_masters where guid = 'a-grp-010'$$, true), 'DELETE 1',
          'stub: soft delete of ledger Electricity Charges, hard delete of group Indirect Expenses') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 master deletes: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', (select is_deleted from src_tally.master where guid = 'a-led-015'),
                         (select count(*) from src_tally.master where guid = 'a-grp-010'))$$)
          || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000001')
          || ';' || pg_temp.cr('d8000000-0000-4000-8000-000000000001', 'orphan_ledger_lines'),
          't|0;trusted|1|1|0|0;4', 'AC-3 master soft/hard delete landed; AC-8 orphans now 4 (J-001''s expense ledger deleted)') end;
-- 9 new voucher
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$
    insert into public.tally_vouchers (id, company_id, user_id, guid, voucher_type, voucher_number, date, party_ledger, amount,
        narration, alter_id, data, synced_at)
    values ('5e000001-0000-4000-8000-000000000017', '5c000000-0000-4000-8000-000000000001', '5b000001-0000-4000-8000-000000000000',
        'a-vch-017', 'Sales', 'S-008', date '2026-12-20', 'Gupta Infotech (stub)', 9440, 'call new@gupta-infotech-stub.test', 2017,
        '{"BASEVOUCHERTYPE": "Sales", "BUYEREMAIL": "new@gupta-infotech-stub.test"}', now());
    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit, company_id) values
      ('5e000001-0000-4000-8000-000000000017', '5b000001-0000-4000-8000-000000000000', 1, 'Gupta Infotech (stub)', -9440, true, '5c000000-0000-4000-8000-000000000001'),
      ('5e000001-0000-4000-8000-000000000017', '5b000001-0000-4000-8000-000000000000', 2, 'Sales GST 18%', 9440, false, '5c000000-0000-4000-8000-000000000001');
    insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate, amount, godown, company_id) values
      ('5e000001-0000-4000-8000-000000000017', '5b000001-0000-4000-8000-000000000000', 1, 'Keyboard USB (stub)', 8, 'Nos', 1180, 9440, 'Back Store', '5c000000-0000-4000-8000-000000000001')$$, true),
    'INSERT 0 1', 'stub: new voucher S-008 with 2 ledger lines and 1 inventory line') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-3 new voucher: run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', (select count(*) from src_tally.voucher where guid = 'a-vch-017'),
                         (select count(*) from src_tally.voucher_ledger_line where voucher_guid = 'a-vch-017'),
                         (select count(*) from src_tally.voucher_inventory_line where voucher_guid = 'a-vch-017'),
                         (select data::text from src_tally.voucher where guid = 'a-vch-017'))$$)
          || ';' || pg_temp.counters('d8000000-0000-4000-8000-000000000001'),
          '1|2|1|{"BASEVOUCHERTYPE": "Sales"};trusted|0|0|1|0', 'AC-3 new voucher landed with its lines') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$concat_ws('|', recon_ok, hashes_ok,
            pg_temp.recon_norm(recon -> 'replica') = pg_temp.recon_norm(recon -> 'source'))$$)
          || ';' || (pg_temp.j(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$pg_temp.recon_norm(recon -> 'source')$$))
                     = pg_temp.j(pg_temp.must(pg_temp.q(format('select pg_temp.recon_norm(%L::jsonb)::text',
                         pg_temp.src(pg_temp.src_recon_sql('5c000000-0000-4000-8000-000000000001')))))))::text,
          't|t|t;true', 'AC-2: after the 9 cases A''s recon still equals the stub''s figures') end;

-- ============================================================================================================
-- AC-2: a damaged landed line ⇒ untrusted, writes rolled back, last trusted snapshot kept
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no test objects are created', 1)
  else is(pg_temp.x($$
    create schema t05p;
    create function t05p.damage() returns trigger language plpgsql as $f$ begin new.amount := new.amount + 1; return new; end $f$;
    create trigger t05_damage before insert or update on src_tally.voucher_ledger_line
      for each row when (new.voucher_guid = 'a-vch-011') execute function t05p.damage()$$), 'ok',
    'setup: test-only trigger that damages R-002''s landed ledger lines') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.before', pg_temp.q($q$select concat_ws('|', s.last_trusted_at, s.trusted_as_of,
        (select string_agg(concat_ws(':', amount, batch_id), ',' order by line_no) from src_tally.voucher_ledger_line where voucher_guid = 'a-vch-011'),
        (select concat_ws(':', amount, batch_id) from src_tally.voucher where guid = 'a-vch-011'))
      from app.replica_state s where s.link_id = 'd8000000-0000-4000-8000-000000000001'$q$), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_voucher_ledger_entries e set amount = case when e.amount < 0 then -20500 else 20500 end
                         from public.tally_vouchers v where v.id = e.voucher_id and v.guid = 'a-vch-011';
                       update public.tally_vouchers set amount = 20500 where guid = 'a-vch-011'$$, true), 'UPDATE 1',
          'stub: R-002 amount 20000 → 20500 (voucher and lines)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'partial', 'AC-2 damaged copy: run partial (A untrusted, X and Y trusted)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', $$concat_ws('|', status, recon_ok, hashes_ok, run_id = (select max(id) from src_tally.replica_run))$$),
          'untrusted|f|f|t', 'AC-2: A untrusted, recon_ok and hashes_ok false') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($q$select concat_ws('|', s.last_trusted_at, s.trusted_as_of,
            (select string_agg(concat_ws(':', amount, batch_id), ',' order by line_no) from src_tally.voucher_ledger_line where voucher_guid = 'a-vch-011'),
            (select concat_ws(':', amount, batch_id) from src_tally.voucher where guid = 'a-vch-011'))
          from app.replica_state s where s.link_id = 'd8000000-0000-4000-8000-000000000001'$q$),
          pg_temp.must(current_setting('t05.before', true)),
          'AC-2: the run''s writes rolled back: R-002 and its lines as last trusted, last_trusted_at and trusted_as_of kept') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select last_status::text from app.replica_state where link_id = 'd8000000-0000-4000-8000-000000000001'$$)
          || '|' || pg_temp.hdr('b8000000-0000-4000-8000-000000000001'),
          'untrusted|being_checked', 'AC-2: replica_state untrusted, header being_checked') end;
select case when pg_temp.hosted() then skip('hosted: no test objects are created', 1)
  else is(pg_temp.x('drop trigger t05_damage on src_tally.voucher_ledger_line'), 'ok', 'setup: damage trigger removed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'AC-2 heal: next run ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', 'status')
          || '|' || pg_temp.q($$select amount::text || '|' || (select string_agg(amount::text, ',' order by line_no)
                                 from src_tally.voucher_ledger_line where voucher_guid = 'a-vch-011')
                               from src_tally.voucher where guid = 'a-vch-011'$$)
          || '|' || pg_temp.hdr('b8000000-0000-4000-8000-000000000001'),
          'trusted|20500.0000|-20500.0000,20500.0000|fresh', 'AC-2 heal: trusted, R-002 as at the source, header fresh') end;

-- ============================================================================================================
-- AC-11: X fails (duplicate line_no), Y is fine
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.snap', pg_temp.snap(array['5c000000-0000-4000-8000-000000000004']::uuid[]), true);
    perform set_config('t05.before', coalesce(pg_temp.q($q$select last_trusted_at::text from app.replica_state
                                                          where link_id = 'd8000000-0000-4000-8000-000000000002'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$update public.tally_vouchers set amount = amount + 5 where guid = 'x-vch-001';
    insert into public.tally_voucher_ledger_entries (voucher_id, user_id, line_no, ledger_name, amount, is_debit, company_id) values
      ('5e000004-0000-4000-8000-000000000001', '5b000004-0000-4000-8000-000000000000', 1, 'X Stub Sales', 5, false,
       '5c000000-0000-4000-8000-000000000004')$$, true),
    'INSERT 0 1', 'stub: X voucher amount edit + a duplicate line_no 1') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'partial', 'AC-11: run partial') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000002', $$concat_ws('|', status, error_sqlstate, run_id = (select max(id) from src_tally.replica_run))$$),
          'failed|23505|t', 'AC-11: X failed with 23505') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.snap(array['5c000000-0000-4000-8000-000000000004']::uuid[]) || ';'
          || pg_temp.q($$select amount::text from src_tally.voucher where guid = 'x-vch-001'$$),
          pg_temp.must(current_setting('t05.snap', true)) || ';1180.0000', 'AC-11: X''s previous data intact (no partial write)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000003', $$concat_ws('|', status, run_id = (select max(id) from src_tally.replica_run))$$),
          'trusted|t', 'AC-11: Y trusted in the same run') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', last_status, coalesce(last_trusted_at::text, 'NULL')) from app.replica_state
                       where link_id = 'd8000000-0000-4000-8000-000000000002'$$),
          'failed|' || pg_temp.must(current_setting('t05.before', true)), 'AC-11: X replica_state failed, last_trusted_at kept') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.as_role('replica_writer', $$select coalesce(array_length(replica_dblink.dblink_get_connections(), 1), 0)::text$$),
          '0', 'AC-11: no dblink connection left open after a failed company') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', status, finished_at is not null) from src_tally.replica_run order by id desc limit 1$$),
          'partial|t', 'AC-11: replica_run recorded partial') end;

-- ============================================================================================================
-- AC-3: company deleted at the source ⇒ disconnected, rows kept
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.landed', pg_temp.landed('5c000000-0000-4000-8000-000000000001'), true);
    perform set_config('t05.before', coalesce(pg_temp.q($q$select last_trusted_at::text from app.replica_state
                                                          where link_id = 'd8000000-0000-4000-8000-000000000001'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$delete from public.tally_companies where id = '5c000000-0000-4000-8000-000000000001'$$, true), 'DELETE 1',
          'stub: company A deleted at the source') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'partial', 'disconnect: run partial (A disconnected, X still failing, Y trusted)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.cr('d8000000-0000-4000-8000-000000000001', 'status') || '|'
          || pg_temp.q($$select (source_missing_since is not null)::text from src_tally.company
                         where source_company_id = '5c000000-0000-4000-8000-000000000001'$$),
          'disconnected|true', 'AC-3: A disconnected, source_missing_since set') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000001'),
          case when current_setting('t05.landed', true) like '0|%' then 'unavailable: nothing had landed'
               else pg_temp.must(current_setting('t05.landed', true)) end,
          'AC-3: A''s landed rows stay (never silently emptied)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', last_status, coalesce(last_trusted_at::text, 'NULL')) from app.replica_state
                       where link_id = 'd8000000-0000-4000-8000-000000000001'$$) || '|' || pg_temp.hdr('b8000000-0000-4000-8000-000000000001'),
          'disconnected|' || pg_temp.must(current_setting('t05.before', true)) || '|being_checked',
          'AC-3: replica_state disconnected (last_trusted_at kept), header being_checked') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.missing', coalesce(pg_temp.q($q$select source_missing_since::text from src_tally.company
                                                           where source_company_id = '5c000000-0000-4000-8000-000000000001'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || '|' || pg_temp.cr('d8000000-0000-4000-8000-000000000001', 'status') || '|'
          || pg_temp.q($$select source_missing_since::text from src_tally.company where source_company_id = '5c000000-0000-4000-8000-000000000001'$$),
          'partial|disconnected|' || pg_temp.must(current_setting('t05.missing', true)),
          'AC-3: still disconnected on the next run; source_missing_since keeps the first time') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;

select * from finish();
rollback;
