-- Rollback for M2a 20261225000300_metrics_calc_ledger.sql. Never auto-applied; run by hand only, after M2b's
-- (20261225000400_metrics_calc_stock.down.sql), whose functions call these.
drop function if exists metrics.calc_bills(uuid, date), metrics.calc_ledger(uuid, date), metrics.books_start(uuid);
