-- Run on the SOURCE by Raja only. Removes the role, its policies and its EXECUTE grant; touches nothing else.
begin;
set local lock_timeout = '5s';
select pg_terminate_backend(pid) from pg_stat_activity where usename = 'aiba_tally_reader';
drop policy if exists aiba_reader_allow on public.tally_companies;
drop policy if exists aiba_reader_allow on public.tally_masters;
drop policy if exists aiba_reader_allow on public.tally_vouchers;
drop policy if exists aiba_reader_allow on public.tally_voucher_ledger_entries;
drop policy if exists aiba_reader_allow on public.tally_voucher_inventory_entries;
drop policy if exists aiba_reader_allow on public.sync_runs;
drop policy if exists aiba_reader_only on public.tally_companies;
drop policy if exists aiba_reader_only on public.tally_masters;
drop policy if exists aiba_reader_only on public.tally_vouchers;
drop policy if exists aiba_reader_only on public.tally_voucher_ledger_entries;
drop policy if exists aiba_reader_only on public.tally_voucher_inventory_entries;
drop policy if exists aiba_reader_only on public.sync_runs;
do $$ begin
  if to_regprocedure('public.portal_member_company_ids()') is not null then
    revoke execute on function public.portal_member_company_ids() from aiba_tally_reader;
  end if;
end $$;
revoke all on all tables in schema public from aiba_tally_reader;
revoke all (id) on public.tally_companies from aiba_tally_reader;
revoke usage on schema public from aiba_tally_reader;
drop role aiba_tally_reader;
commit;
