-- Rollback for M5 20261222000200_src_tally_tables.sql. Never auto-applied; run by hand only (after the M7 down,
-- before the M4 down). Children first; policies and grants go with their tables.
drop table src_tally.voucher_ledger_line, src_tally.voucher_inventory_line;
drop table src_tally.master, src_tally.voucher, src_tally.sync_run;
drop table src_tally.company;
drop table src_tally.replica_company_run;
drop table src_tally.replica_run;
