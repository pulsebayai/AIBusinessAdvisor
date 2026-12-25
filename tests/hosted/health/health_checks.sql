-- 05a plan step 6: read-only facts for tests/hosted/health.hosted.ts (AC-16 record lag, AC-18, the record job). Run on
-- dev by the hosted job with the session set read-only first, as tests/hosted/metrics/metrics_checks.sql:
--   psql "$SUPABASE_DB_URL" -X -q -At -v ON_ERROR_STOP=1 -c 'set default_transaction_read_only = on' \
--        -f tests/hosted/health/health_checks.sql
-- Output: one line `HEALTH_JSON {…}` with counts, versions, vital names, ratings, test names, dates, seconds and
-- booleans only. It never selects an id, a rupee figure (the stored `figures` stay inside the query) or a name (the
-- live link is found by its business name, which stays inside the query).
-- Definitions:
--   live      active Tally link of the business named "Nexa live sample" (oldest first), as metrics_checks.sql
--   method    metrics.health_method rows with is_current, and the version of the current one
--   current   metrics.current_run(<live business>): whether one exists, is_current, seconds since its metric_run
--             finished (metric_run.finished_at, set when the calculation ends); recorded = the vitals recorded for that
--             run_id, its as_of_date and the current method version
--   rerate    every recorded `rated` row of the live business: its stored `figures` re-rated with metrics.rate_vitals
--             and the definition of its own method_version must give the stored rating and test, and the method's
--             points for that rating; mismatches name the date, vital, stored and re-rated rating and test (first 10)
--   lag       per ok metric_run of the live link that finished in the last 7 days and after the first health
--             recording of the business (so the first deploy's late recording of an older run is not judged), and is
--             still in the record (a re-recorded date keeps only its latest run): first recorded_at of its rows minus
--             the run's finished_at. Count, p95 and max. A new method version re-records the current run, so expect one
--             long lag for up to a day after it
--   cron      aiba-health-record: present, active, schedule, command
with live as (
  select l.id, l.business_id, b.is_sample
    from app.source_link l
    join app.business b on b.id = l.business_id
   where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null
   order by l.linked_at
   limit 1),
cm as (select m.version from metrics.health_method m where m.is_current),
cur as materialized (select c.run_id, c.as_of_date, c.is_current,
                            (select extract(epoch from now() - r.finished_at) from metrics.metric_run r where r.id = c.run_id) as s_ago
                       from live cross join lateral metrics.current_run(live.business_id) c),
hs as materialized (select h.* from metrics.health_snapshot h where h.business_id = (select business_id from live)),
rr as (
  select h.as_of_date, h.vital::text as vital, h.rating::text as rating, h.test, h.points,
         x.rating::text as re_rating, x.test as re_test, (m.definition -> 'points' ->> x.rating::text)::int as re_points
    from hs h
    join metrics.health_method m on m.version = h.method_version
    left join lateral (select v.rating, v.test from metrics.rate_vitals(m.definition, h.figures) v where v.vital = h.vital) x on true
   where h.status = 'rated'),
bad as (select * from rr
         where re_rating is distinct from rating or re_test is distinct from test or re_points is distinct from points),
lag as (
  select extract(epoch from min(h.recorded_at) - r.finished_at) as s
    from metrics.metric_run r
    join hs h on h.run_id = r.id
   where r.link_id = (select id from live) and r.status = 'ok' and r.finished_at > now() - interval '7 days'
     and r.finished_at > (select min(f.recorded_at) from hs f)
   group by r.id, r.finished_at)
select 'HEALTH_JSON ' || json_build_object(
  'live_links', (select count(*)
                   from app.source_link l join app.business b on b.id = l.business_id
                  where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null),
  'is_sample', (select is_sample from live),
  'method', json_build_object('current', (select count(*) from cm), 'version', (select max(version) from cm)),
  'current', json_build_object(
    'has_run', exists (select from cur),
    'is_current', (select is_current from cur),
    'run_s_ago', (select round(s_ago) from cur),
    'recorded', coalesce((select json_agg(h.vital::text order by h.vital)
                            from hs h join cur c on h.run_id = c.run_id and h.as_of_date = c.as_of_date
                           where h.method_version = (select max(version) from cm)), '[]'::json)),
  'rerate', json_build_object(
    'checked', (select count(*) from rr),
    'mismatches', (select count(*) from bad),
    'first', coalesce((select json_agg(json_build_object('as_of_date', b.as_of_date, 'vital', b.vital, 'rating', b.rating, 'test', b.test,
                                                         'points', b.points, 're_rating', b.re_rating, 're_test', b.re_test,
                                                         're_points', b.re_points))
                         from (select * from bad order by as_of_date desc, vital limit 10) b), '[]'::json)),
  'lag', (select json_build_object('samples', count(*),
                                   'p95_s', round(percentile_cont(0.95) within group (order by lag.s)::numeric, 1),
                                   'max_s', round(max(lag.s)::numeric, 1)) from lag),
  'cron', (select json_agg(json_build_object('job', j.name, 'present', cj.jobid is not null, 'active', coalesce(cj.active, false),
                                             'schedule', cj.schedule, 'command', cj.command) order by j.name)
             from unnest(array['aiba-health-record']) as j(name) left join cron.job cj on cj.jobname = j.name)
)::text;
