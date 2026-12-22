-- 02 plan step 10: read-only facts for tests/hosted/replica.hosted.ts (AC-18; hosted parts of AC-1, AC-6, AC-12).
-- Run on dev by the hosted job with the session set read-only first:
--   psql "$SUPABASE_DB_URL" -X -q -At -v ON_ERROR_STOP=1 -c 'set default_transaction_read_only = on' \
--        -f tests/hosted/replica/replica_checks.sql
-- Output: one line `REPLICA_JSON {…}` with counts, ages (s), ratios' parts and booleans only. It never selects
-- an id, a company or business name value, a DSN or a message text (the live link is found by the business
-- name from spec M-3, "Nexa live sample", which stays inside the query).
-- Definitions:
--   live link     active Tally link (unlinked_at null) of the business named "Nexa live sample"
--   window        from max(now() − 24 h, start of the first run that has a row for the live link) to now()
--   scheduled     floor(window minutes / 5) (cron */5)
--   ok_runs       runs in the window with trigger cron, status ok or partial, and a row for the live link
--                 (so maintain() runs, skipped runs and runs before the link do not count)
--   lag           replica_company_run.lag_seconds of the live link, not null, finished in the last 7 days
--   source_ms     source_ms of the live link's unchanged runs in the last 24 h (trusted, all 4 counters 0)
--   cron_details  cron.job_run_details rows of the 3 replica jobs; leaks = return_message matching
--                 password | host= | postgres(ql)://
with live as (
  select l.id
    from app.source_link l
    join app.business b on b.id = l.business_id
   where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null
   order by l.linked_at
   limit 1),
first_run as (
  select min(r.started_at) as at
    from src_tally.replica_run r
    join src_tally.replica_company_run c on c.run_id = r.id
   where c.link_id = (select id from live)),
win as (
  select greatest(now() - interval '24 hours', (select at from first_run)) as start_at),
jobs as (
  select j.name, cj.jobid, cj.active
    from unnest(array['aiba-tally-replica-pull', 'aiba-tally-replica-maintain', 'aiba-cron-history-prune']) as j(name)
    left join cron.job cj on cj.jobname = j.name)
select 'REPLICA_JSON ' || json_build_object(
  'cron', (select json_agg(json_build_object('job', name, 'present', jobid is not null, 'active', coalesce(active, false))
                           order by name) from jobs),
  'live_links', (select count(*)
                   from app.source_link l join app.business b on b.id = l.business_id
                  where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null),
  'state', (select json_build_object('status', s.last_status::text,
                                     'trusted_age_s', round(extract(epoch from now() - s.last_trusted_at))::bigint)
              from app.replica_state s where s.link_id = (select id from live)),
  'runs', json_build_object(
     'window_min', coalesce((select round(extract(epoch from now() - start_at) / 60)::bigint from win), 0),
     'scheduled', coalesce((select floor(extract(epoch from now() - start_at) / 300)::bigint from win), 0),
     'ok_runs', (select count(*) from src_tally.replica_run r
                  where r.trigger = 'cron' and r.status in ('ok', 'partial')
                    and r.started_at >= (select start_at from win)
                    and exists (select from src_tally.replica_company_run c where c.run_id = r.id and c.link_id = (select id from live)))),
  'lag', (select json_build_object('samples', count(*),
                                   'p95_s', round(percentile_cont(0.95) within group (order by c.lag_seconds)::numeric, 1))
            from src_tally.replica_company_run c
           where c.link_id = (select id from live) and c.lag_seconds is not null and c.finished_at > now() - interval '7 days'),
  'source_ms', (select json_build_object('samples', count(*),
                                         'p95_ms', round(percentile_cont(0.95) within group (order by c.source_ms)::numeric, 1))
                  from src_tally.replica_company_run c
                 where c.link_id = (select id from live) and c.status = 'trusted' and c.source_ms is not null
                   and c.finished_at > now() - interval '24 hours'
                   and c.masters_upserted = 0 and c.masters_deleted = 0 and c.vouchers_upserted = 0 and c.vouchers_deleted = 0),
  'cron_details', (select json_build_object('rows', count(*),
                                            'leaks', count(*) filter (where d.return_message ~* '(password|host=|postgres(ql)?://)'))
                     from cron.job_run_details d where d.jobid in (select jobid from jobs where jobid is not null))
)::text;
