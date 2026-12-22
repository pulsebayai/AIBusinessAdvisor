-- Rollback for M6 20261222000400_replica_job.sql. Never auto-applied; run by hand only (first of the 02 downs:
-- M6, then M7, M5, M4). Unschedules the 3 cron jobs, then drops the 8 job functions.
select cron.unschedule(j) from unnest(array['aiba-tally-replica-pull', 'aiba-tally-replica-maintain', 'aiba-cron-history-prune']) j
 where exists (select from cron.job where jobname = j);
drop function src_tally.maintain();
drop function src_tally.run_pull(text, text);
drop function src_tally.purge(bigint);
drop function src_tally.pull_company(bigint, uuid, text);
drop function src_tally.local_hashes(uuid);
drop function src_tally.source_sql(text, uuid, text[]);
drop function src_tally.data_keys(text);
drop function src_tally.source_dsn(text);
