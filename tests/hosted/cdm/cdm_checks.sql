-- 03 plan step 12: read-only facts for tests/hosted/cdm.hosted.ts (AC-8; AC-18 jobs; hosted part of AC-1; AC-4 cdm
-- not exposable). Run on dev by the hosted job with the session set read-only first:
--   psql "$SUPABASE_DB_URL" -X -q -At -v ON_ERROR_STOP=1 -c 'set default_transaction_read_only = on' \
--        -f tests/hosted/cdm/cdm_checks.sql
-- Output: one line `CDM_JSON {…}` with the mapping version, area keys, statuses, reasons, counts, a p95 and
-- booleans only. It never selects an id, a company or business name value, a DSN or a message text (the live link
-- is found by the business name "Nexa live sample", which stays inside the query, as replica_checks.sql).
-- Definitions:
--   live link        active Tally link (unlinked_at null) of the business named "Nexa live sample" (oldest first)
--   published        app.mapping_state.published_run_id of the live link is set (null: no mapping_state row)
--   areas            app.area_status(<live business>) now: area, status, reason (empty without a live link)
--   lag              cdm.mapping_link_run.lag_seconds of the live link, cause `changed`, not null, finished in the
--                    last 7 days: count and p95 (percentile_cont 0.95)
--   cron             the 2 cdm jobs by name: present, active, schedule
--   version_run      03c AC-10: the live link's latest mapping_link_run with cause `version` at the current
--                    app.cdm_mapping_version(): its rows_inserted / rows_updated / rows_deleted (null: none)
--   version_age_h    03c AC-10: hours (1 decimal) since the live link's earliest mapping_link_run (status mapped) at
--                    the current app.cdm_mapping_version() finished (null: none)
--   api_usage        USAGE on schema cdm for anon / authenticated (the Data API can serve no schema they cannot use)
with live as (
  select l.id, l.business_id
    from app.source_link l
    join app.business b on b.id = l.business_id
   where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null
   order by l.linked_at
   limit 1),
jobs as (
  select j.name, cj.jobid, cj.active, cj.schedule
    from unnest(array['aiba-cdm-map', 'aiba-cdm-maintain']) as j(name)
    left join cron.job cj on cj.jobname = j.name)
select 'CDM_JSON ' || json_build_object(
  'mapping_version', app.cdm_mapping_version(),
  'live_links', (select count(*)
                   from app.source_link l join app.business b on b.id = l.business_id
                  where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null),
  'published', (select m.published_run_id is not null from app.mapping_state m where m.link_id = (select id from live)),
  'areas', coalesce((select json_agg(json_build_object('area', s.area, 'status', s.status, 'reason', s.reason) order by s.area)
                       from live cross join lateral app.area_status(live.business_id) s), '[]'::json),
  'lag', (select json_build_object('samples', count(*),
                                   'p95_s', round(percentile_cont(0.95) within group (order by lr.lag_seconds)::numeric, 1))
            from cdm.mapping_link_run lr
           where lr.link_id = (select id from live) and lr.cause = 'changed' and lr.lag_seconds is not null
             and lr.finished_at > now() - interval '7 days'),
  'version_run', (select json_build_object('rows_inserted', lr.rows_inserted, 'rows_updated', lr.rows_updated,
                                          'rows_deleted', lr.rows_deleted)
                    from cdm.mapping_link_run lr
                   where lr.link_id = (select id from live) and lr.cause = 'version'
                     and lr.mapping_version = app.cdm_mapping_version()
                   order by lr.run_id desc limit 1),
  'version_age_h', (select round((extract(epoch from now() - min(lr.finished_at)) / 3600)::numeric, 1)
                      from cdm.mapping_link_run lr
                     where lr.link_id = (select id from live) and lr.status = 'mapped'
                       and lr.mapping_version = app.cdm_mapping_version()),
  'cron', (select json_agg(json_build_object('job', name, 'present', jobid is not null, 'active', coalesce(active, false),
                                             'schedule', schedule) order by name) from jobs),
  'api_usage', json_build_object('anon', has_schema_privilege('anon', 'cdm', 'USAGE'),
                                 'authenticated', has_schema_privilege('authenticated', 'cdm', 'USAGE'))
)::text;
