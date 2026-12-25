-- Rollback for M2b 20261225000400_metrics_calc_stock.sql. Never auto-applied; run by hand only, before M2a's
-- (20261225000300_metrics_calc_ledger.down.sql).
drop function if exists metrics.calc_gates(uuid, date), metrics.calc_values(uuid, date), metrics.calc_stock(uuid, date);
