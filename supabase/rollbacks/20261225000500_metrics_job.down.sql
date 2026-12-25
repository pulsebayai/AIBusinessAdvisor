-- Rollback of 20261225000500_metrics_job.sql (04a M4). Run before M2b's. Stored figures stay until M1's rollback.
select cron.unschedule(j) from unnest(array['aiba-metrics-refresh', 'aiba-metrics-maintain']) j
 where exists (select from cron.job where jobname = j);
drop index metrics.data_gate_status_run_idx;
drop index metrics.metric_snapshot_run_idx;
drop function metrics.maintain();
drop function metrics.run_refresh();
drop function metrics.refresh_link(uuid);
