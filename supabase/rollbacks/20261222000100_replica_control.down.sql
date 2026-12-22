-- Rollback for M4 20261222000100_replica_control.sql. Never auto-applied; run by hand only (after M7, M5 downs).
drop policy replica_writer_all on app.replica_state;
drop policy replica_writer_purge on app.source_consent;
drop policy replica_writer_read on app.source_consent;
drop policy replica_writer_read on app.source_link;
drop policy replica_state_select_member on app.replica_state;
drop policy source_link_select_member on app.source_link;
drop table app.replica_state, app.source_consent, app.source_link;
drop type app.replica_status, app.source_system;
revoke usage on schema app, src_tally from replica_writer;
drop extension if exists dblink;
drop schema if exists replica_dblink;   -- no cascade: fails loudly if anything else was put there
do $$ begin   -- A2-22: drop pg_cron only if no job other than aiba-* exists (M6 down unscheduled those)
  if to_regclass('cron.job') is null then return; end if;
  if not exists (select from cron.job j where j.jobname is null or j.jobname not like 'aiba-%') then
    drop extension pg_cron;
  else
    raise notice 'pg_cron kept: a job other than aiba-* exists';
  end if;
end $$;
revoke replica_writer from postgres;
drop role if exists replica_writer;
