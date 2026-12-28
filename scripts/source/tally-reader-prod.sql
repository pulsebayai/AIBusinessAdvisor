-- 01c (spec D2, AC-1, AC-3): the PRODUCTION Tally reader. Run on the SOURCE (Tally sync DB) by Raja only, in the
-- Supabase SQL editor. Adds; changes nothing of dev's reader (aiba_tally_reader, scripts/source/tally-reader.sql).
-- 1. Replace the placeholder below with the real companies' ids, comma separated, in a local copy. Never commit real ids.
-- 2. Run. Re-running replaces this reader's allow-list only.
-- 3. Set the password in a separate query that you do not save: alter role aiba_tally_reader_prod password '<long random>';
-- Refuses (and changes nothing) if the list is empty or any id is on dev's reader list; the message names no id.
-- One exception (AC-22): the made-up sample company, which dev and production may both read. Name its id a second time
-- in __SAMPLE_COMPANY_ID__; it must be on dev's list already, so a real company cannot be named there. Leave that
-- placeholder as it is when production has no sample company.
-- 09 (AC-6): refuses once company-access.sql has run, because it would put a fixed list back in place of the table.
begin;
set local lock_timeout = '5s';
-- one reader script at a time: the other one waits here, then sees this one's list
lock table public.tally_companies in share row exclusive mode;
do $$
declare ids uuid[] := '{__COMPANY_IDS__}'::uuid[];
        sample text := '__SAMPLE_COMPANY_ID__';
        sample_ids uuid[] := '{}';
        dev_ids uuid[];
        lst text;
begin
  if to_regnamespace('aiba_access') is not null then
    raise exception 'tally-reader-prod: company-access.sql holds the list now; run company-access.down.sql first' using errcode = '55000';
  end if;
  if cardinality(ids) is null or cardinality(ids) = 0 then raise exception 'company_ids is empty'; end if;
  -- dev's list = every uuid named in dev's reader policies on tally_companies
  select array_agg(m[1]::uuid) into dev_ids
    from pg_policies p
    cross join lateral regexp_matches(coalesce(p.qual, ''), '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', 'g') m
   where p.schemaname = 'public' and p.tablename = 'tally_companies' and p.policyname like 'aiba\_reader\_%';
  if sample not like '\_\_%' then
    sample_ids := array[sample::uuid];
    if not coalesce(dev_ids, '{}') @> sample_ids then
      raise exception 'tally-reader-prod: the sample company is not on the dev reader list' using errcode = '22023';
    end if;
  end if;
  if array(select unnest(ids) except select unnest(sample_ids)) && coalesce(dev_ids, '{}') then
    raise exception 'tally-reader-prod: company is on the dev reader list' using errcode = '22023';
  end if;
  lst := quote_literal(ids::text) || '::uuid[]';
  if not exists (select from pg_roles where rolname = 'aiba_tally_reader_prod') then
    create role aiba_tally_reader_prod login noinherit nocreatedb nocreaterole nobypassrls connection limit 3;
  end if;
  alter role aiba_tally_reader_prod set default_transaction_read_only = on;
  alter role aiba_tally_reader_prod set statement_timeout = '30s';
  alter role aiba_tally_reader_prod set idle_in_transaction_session_timeout = '60s';
  grant usage on schema public to aiba_tally_reader_prod;
  grant select (id, name, tally_guid, books_from, last_master_alter_id, last_voucher_alter_id, last_synced_at,
                last_status, created_at, updated_at, needs_full_resync) on public.tally_companies to aiba_tally_reader_prod;
  grant select (id, company_id, master_type, guid, name, parent, alter_id, is_deleted, data, synced_at)
    on public.tally_masters to aiba_tally_reader_prod;
  grant select (id, company_id, guid, voucher_type, voucher_number, date, party_ledger, amount, alter_id,
                is_cancelled, is_optional, is_deleted, data, synced_at) on public.tally_vouchers to aiba_tally_reader_prod;
  grant select (id, voucher_id, line_no, ledger_name, amount, is_debit, bill_allocations)
    on public.tally_voucher_ledger_entries to aiba_tally_reader_prod;
  grant select (id, voucher_id, line_no, stock_item, quantity, unit, rate, amount, godown)
    on public.tally_voucher_inventory_entries to aiba_tally_reader_prod;
  grant select (id, company_id, trigger, status, started_at, finished_at) on public.sync_runs to aiba_tally_reader_prod;
  -- the source's own read policies (role public) call this function; without EXECUTE every read fails (42501)
  if to_regprocedure('public.portal_member_company_ids()') is not null then
    grant execute on function public.portal_member_company_ids() to aiba_tally_reader_prod;
  end if;
  -- (re)create this reader's allow-list policies; re-running replaces only this list. aiba_prod_reader_allow
  -- (permissive) lets the reader see the list; aiba_prod_reader_only (restrictive, AND-ed) stops any other policy widening it.
  drop policy if exists aiba_prod_reader_only on public.tally_companies;
  drop policy if exists aiba_prod_reader_only on public.tally_masters;
  drop policy if exists aiba_prod_reader_only on public.tally_vouchers;
  drop policy if exists aiba_prod_reader_only on public.tally_voucher_ledger_entries;
  drop policy if exists aiba_prod_reader_only on public.tally_voucher_inventory_entries;
  drop policy if exists aiba_prod_reader_only on public.sync_runs;
  drop policy if exists aiba_prod_reader_allow on public.tally_companies;
  drop policy if exists aiba_prod_reader_allow on public.tally_masters;
  drop policy if exists aiba_prod_reader_allow on public.tally_vouchers;
  drop policy if exists aiba_prod_reader_allow on public.tally_voucher_ledger_entries;
  drop policy if exists aiba_prod_reader_allow on public.tally_voucher_inventory_entries;
  drop policy if exists aiba_prod_reader_allow on public.sync_runs;
  execute format('create policy aiba_prod_reader_allow on public.tally_companies for select to aiba_tally_reader_prod using (id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_allow on public.tally_masters for select to aiba_tally_reader_prod using (company_id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_allow on public.tally_vouchers for select to aiba_tally_reader_prod using (company_id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_allow on public.sync_runs for select to aiba_tally_reader_prod using (company_id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_allow on public.tally_voucher_ledger_entries for select to aiba_tally_reader_prod using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
  execute format('create policy aiba_prod_reader_allow on public.tally_voucher_inventory_entries for select to aiba_tally_reader_prod using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
  execute format('create policy aiba_prod_reader_only on public.tally_companies as restrictive for select to aiba_tally_reader_prod using (id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_only on public.tally_masters as restrictive for select to aiba_tally_reader_prod using (company_id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_only on public.tally_vouchers as restrictive for select to aiba_tally_reader_prod using (company_id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_only on public.sync_runs as restrictive for select to aiba_tally_reader_prod using (company_id = any (%s))', lst);
  execute format('create policy aiba_prod_reader_only on public.tally_voucher_ledger_entries as restrictive for select to aiba_tally_reader_prod using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
  execute format('create policy aiba_prod_reader_only on public.tally_voucher_inventory_entries as restrictive for select to aiba_tally_reader_prod using (exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any (%s)))', lst);
end $$;
commit;
