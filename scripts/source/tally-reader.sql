-- Run on the SOURCE (Tally sync DB) by Raja only, in the Supabase SQL editor. Adds; changes nothing existing.
-- 1. Replace the placeholder below with the company ids, comma separated. Never commit real ids.
-- 2. Run. Re-running replaces the allow-list.
-- 3. Set the password in a separate query that you do not save: alter role aiba_tally_reader password '<long random>';
-- 01c: refuses (and changes nothing) if any id is on the production reader's list (tally-reader-prod.sql); the
-- message names no id. This reader serves dev and staging (synthetic companies only). An id already on this reader's
-- own list is not refused, because the sample company may be on both (AC-22).
-- 09 (AC-6): once company-access.sql has run, the production list is its table; a closed company still counts, because
-- its owner can agree again.
begin;
set local lock_timeout = '5s';
-- one reader script at a time: the other one waits here, then sees this one's list
lock table public.tally_companies in share row exclusive mode;
do $$
declare ids uuid[] := '{__COMPANY_IDS__}'::uuid[];
        prod_ids uuid[];
        own_ids uuid[];
        lst text;
begin
  if cardinality(ids) is null or cardinality(ids) = 0 then raise exception 'company_ids is empty'; end if;
  -- the production list = every uuid named in the production reader's policies on tally_companies
  select array_agg(m[1]::uuid) into prod_ids
    from pg_policies p
    cross join lateral regexp_matches(coalesce(p.qual, ''), '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', 'g') m
   where p.schemaname = 'public' and p.tablename = 'tally_companies' and p.policyname like 'aiba\_prod\_reader\_%';
  if to_regclass('aiba_access.company') is not null then
    execute 'select $1 || array_agg(company_id) from aiba_access.company' into prod_ids using coalesce(prod_ids, '{}');
  end if;
  select array_agg(m[1]::uuid) into own_ids
    from pg_policies p
    cross join lateral regexp_matches(coalesce(p.qual, ''), '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', 'g') m
   where p.schemaname = 'public' and p.tablename = 'tally_companies' and p.policyname like 'aiba\_reader\_%';
  if array(select unnest(ids) except select unnest(own_ids)) && coalesce(prod_ids, '{}') then
    raise exception 'tally-reader: company is on the production reader list' using errcode = '22023';
  end if;
  lst := quote_literal(ids::text) || '::uuid[]';
  if not exists (select from pg_roles where rolname = 'aiba_tally_reader') then
    create role aiba_tally_reader login noinherit nocreatedb nocreaterole nobypassrls connection limit 3;
  end if;
  alter role aiba_tally_reader set default_transaction_read_only = on;
  alter role aiba_tally_reader set statement_timeout = '30s';
  alter role aiba_tally_reader set idle_in_transaction_session_timeout = '60s';
  grant usage on schema public to aiba_tally_reader;
  grant select (id, name, tally_guid, books_from, last_master_alter_id, last_voucher_alter_id, last_synced_at,
                last_status, created_at, updated_at, needs_full_resync) on public.tally_companies to aiba_tally_reader;
  grant select (id, company_id, master_type, guid, name, parent, alter_id, is_deleted, data, synced_at)
    on public.tally_masters to aiba_tally_reader;
  grant select (id, company_id, guid, voucher_type, voucher_number, date, party_ledger, amount, alter_id,
                is_cancelled, is_optional, is_deleted, data, synced_at) on public.tally_vouchers to aiba_tally_reader;
  grant select (id, voucher_id, line_no, ledger_name, amount, is_debit, bill_allocations)
    on public.tally_voucher_ledger_entries to aiba_tally_reader;
  grant select (id, voucher_id, line_no, stock_item, quantity, unit, rate, amount, godown)
    on public.tally_voucher_inventory_entries to aiba_tally_reader;
  grant select (id, company_id, trigger, status, started_at, finished_at) on public.sync_runs to aiba_tally_reader;
  -- the source's own read policies (role public) call this function; without EXECUTE every read fails (42501)
  if to_regprocedure('public.portal_member_company_ids()') is not null then
    grant execute on function public.portal_member_company_ids() to aiba_tally_reader;
  end if;
  -- (re)create the allow-list policies; re-running the script replaces the list. aiba_reader_allow (permissive)
  -- lets the reader see the list; aiba_reader_only (restrictive, AND-ed) stops any other policy widening it.
  drop policy if exists aiba_reader_only on public.tally_companies;
  drop policy if exists aiba_reader_only on public.tally_masters;
  drop policy if exists aiba_reader_only on public.tally_vouchers;
  drop policy if exists aiba_reader_only on public.tally_voucher_ledger_entries;
  drop policy if exists aiba_reader_only on public.tally_voucher_inventory_entries;
  drop policy if exists aiba_reader_only on public.sync_runs;
  drop policy if exists aiba_reader_allow on public.tally_companies;
  drop policy if exists aiba_reader_allow on public.tally_masters;
  drop policy if exists aiba_reader_allow on public.tally_vouchers;
  drop policy if exists aiba_reader_allow on public.tally_voucher_ledger_entries;
  drop policy if exists aiba_reader_allow on public.tally_voucher_inventory_entries;
  drop policy if exists aiba_reader_allow on public.sync_runs;
  execute format('create policy aiba_reader_allow on public.tally_companies for select to aiba_tally_reader using (id = any (%s))', lst);
  execute format('create policy aiba_reader_allow on public.tally_masters for select to aiba_tally_reader using (company_id = any (%s))', lst);
  execute format('create policy aiba_reader_allow on public.tally_vouchers for select to aiba_tally_reader using (company_id = any (%s))', lst);
  execute format('create policy aiba_reader_allow on public.sync_runs for select to aiba_tally_reader using (company_id = any (%s))', lst);
  execute format('create policy aiba_reader_allow on public.tally_voucher_ledger_entries for select to aiba_tally_reader using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
  execute format('create policy aiba_reader_allow on public.tally_voucher_inventory_entries for select to aiba_tally_reader using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
  execute format('create policy aiba_reader_only on public.tally_companies as restrictive for select to aiba_tally_reader using (id = any (%s))', lst);
  execute format('create policy aiba_reader_only on public.tally_masters as restrictive for select to aiba_tally_reader using (company_id = any (%s))', lst);
  execute format('create policy aiba_reader_only on public.tally_vouchers as restrictive for select to aiba_tally_reader using (company_id = any (%s))', lst);
  execute format('create policy aiba_reader_only on public.sync_runs as restrictive for select to aiba_tally_reader using (company_id = any (%s))', lst);
  execute format('create policy aiba_reader_only on public.tally_voucher_ledger_entries as restrictive for select to aiba_tally_reader using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
  execute format('create policy aiba_reader_only on public.tally_voucher_inventory_entries as restrictive for select to aiba_tally_reader using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
end $$;
commit;
