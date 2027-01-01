-- 01c (AC-4): run on the SOURCE by Raja only. Removes the production reader's role, policies and grants; touches
-- nothing of dev's reader (aiba_tally_reader) or anything else.
-- 09 (AC-6): refuses while company-access.sql is in place; run company-access.down.sql first.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regnamespace('aiba_access') is not null then
    raise exception 'tally-reader-prod.down: run company-access.down.sql first' using errcode = '55000';
  end if;
end $$;
select pg_terminate_backend(pid) from pg_stat_activity where usename = 'aiba_tally_reader_prod';
drop policy if exists aiba_prod_reader_allow on public.tally_companies;
drop policy if exists aiba_prod_reader_allow on public.tally_masters;
drop policy if exists aiba_prod_reader_allow on public.tally_vouchers;
drop policy if exists aiba_prod_reader_allow on public.tally_voucher_ledger_entries;
drop policy if exists aiba_prod_reader_allow on public.tally_voucher_inventory_entries;
drop policy if exists aiba_prod_reader_allow on public.sync_runs;
drop policy if exists aiba_prod_reader_only on public.tally_companies;
drop policy if exists aiba_prod_reader_only on public.tally_masters;
drop policy if exists aiba_prod_reader_only on public.tally_vouchers;
drop policy if exists aiba_prod_reader_only on public.tally_voucher_ledger_entries;
drop policy if exists aiba_prod_reader_only on public.tally_voucher_inventory_entries;
drop policy if exists aiba_prod_reader_only on public.sync_runs;
do $$ begin
  if to_regprocedure('public.portal_member_company_ids()') is not null then
    revoke execute on function public.portal_member_company_ids() from aiba_tally_reader_prod;
  end if;
end $$;
revoke all on all tables in schema public from aiba_tally_reader_prod;
revoke all (id) on public.tally_companies from aiba_tally_reader_prod;
revoke usage on schema public from aiba_tally_reader_prod;
drop role aiba_tally_reader_prod;
commit;
