-- Rollback for M9 20261224000200_cdm_tables.sql. Never auto-applied; run by hand only (after M11, M10 downs; before M8).
drop view if exists cdm.cash_account, cdm.party;
drop table if exists cdm.check_issue, cdm.area_check, cdm.mapping_link_run, cdm.mapping_run,
  cdm.bill_allocation, cdm.bill, cdm.voucher_line, cdm.voucher, cdm.ledger;
