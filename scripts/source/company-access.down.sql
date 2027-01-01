-- 09: run on the SOURCE by Raja only. Undoes company-access.sql there. The production reader then sees nothing (its policies go too), so
-- run tally-reader-prod.sql again at once with the company ids that must stay readable. The log is lost: copy it first.
begin;
set local lock_timeout = '5s';
-- All the locks at once and without waiting: a sync writing at this moment is never held up or cancelled; run it again.
lock table public.tally_companies, public.tally_masters, public.tally_vouchers, public.sync_runs,
           public.tally_voucher_ledger_entries, public.tally_voucher_inventory_entries in access exclusive mode nowait;
select pg_terminate_backend(pid) from pg_stat_activity where usename = 'aiba_company_access';
do $$
declare t text;
begin
  foreach t in array array['tally_companies','tally_masters','tally_vouchers','sync_runs','tally_voucher_ledger_entries','tally_voucher_inventory_entries'] loop
    execute format('drop policy if exists aiba_prod_reader_allow on public.%I', t);
    execute format('drop policy if exists aiba_prod_reader_only on public.%I', t);
  end loop;
end $$;
drop schema aiba_access cascade;
drop role aiba_company_access;
commit;
