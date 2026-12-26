-- 06a plan step 7: read-only facts for tests/hosted/actions.hosted.ts (AC-24, the hosted part of AC-22, the cron job).
-- Run on dev by the hosted job with the session set read-only first, as tests/hosted/metrics/metrics_checks.sql.
-- Output: one line `ACTIONS_JSON {…}` with states, rule codes, counts, seconds and booleans only. It never selects an id,
-- a rupee figure or a name (the live link is found by its business name, which stays inside the query).
-- Definitions:
--   live       active Tally link of the business named "Nexa live sample" (oldest first), as metrics_checks.sql
--   too_old    step 3 reports a problem with the whole business (rank 8 or lower), so nothing is calculated or planned
--   current    metrics.current_run: the latest good 04a run, and whether it matches the latest mapping and Tally date
--   planned    the plan state names that run (metrics.run_actions planned it)
--   run_age_s  seconds since that run finished; the job runs every minute, so a run older than 120 s must be planned
--   answers    metrics.action_answer now: rules per state
--   rejudge    every card firing now whose record is for the current run and as-of date: its ratings worked out again
--              by metrics.rate_vitals from the stored figures (rating method version stored with them), then judged
--              again by metrics.judge_actions with the record's card method version, and compared with the stored
--              state, rating, amount and due-soon amount; and the live answer compared with the same record
--   insights   (06c) metrics.insight_answer now: the number of current insight methods, rows, rows hidden because the
--              insight method is not certified for the business, and rows per state (codes and figures are not printed)
with live as (
  select l.id, l.business_id, b.is_sample
    from app.source_link l
    join app.business b on b.id = l.business_id
   where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null
   order by l.linked_at
   limit 1),
cur as materialized (select c.* from live cross join lateral metrics.current_run(live.business_id) c),
ps as (select s.* from metrics.action_plan_state s where s.link_id = (select id from live)),
ans as materialized (select a.* from live cross join lateral metrics.action_answer(live.business_id) a),
meth as (select m.version, m.definition from metrics.action_method m where m.is_current),
rec as (
  select a.rule, r.method_version, r.rating, r.amount, r.amount_soon, r.figures, n.state as now_state, n.rating as now_rating,
         n.amount as now_amount, n.amount_soon as now_soon
    from metrics.action a
    join metrics.action_record r on r.action_id = a.id
    join ans n on n.rule = a.rule
   where a.link_id = (select id from live) and a.state <> 'closed' and n.state = 'fires'
     and r.run_id = (select run_id from cur) and r.as_of_date = n.as_of_date),
-- Judged again from the record alone: ratings by 05a's rate_vitals (the rating method version stored in the figures),
-- then the record's card method version.
again as (
  select rec.*, j.state as j_state, j.rating as j_rating, j.amount as j_amount, j.amount_soon as j_soon
    from rec
    join metrics.action_method m on m.version = rec.method_version
    cross join lateral (select coalesce(jsonb_object_agg(v.vital::text, jsonb_build_object('status', 'rated', 'rating', v.rating))
                                          filter (where v.rating is not null), '{}'::jsonb) as vit
                          from metrics.health_method h cross join lateral metrics.rate_vitals(h.definition, rec.figures - 'rating_method') v
                         where h.version = (rec.figures ->> 'rating_method')::int) hv
    cross join lateral metrics.judge_actions(m.definition, hv.vit, rec.figures - 'rating_method') j
   where j.rule = rec.rule),
ins as materialized (select a.state, a.hidden_reason from live cross join lateral metrics.insight_answer(live.business_id) a),
jobs as (
  select j.name, cj.jobid, cj.active, cj.schedule
    from unnest(array['aiba-action-plan']) as j(name)
    left join cron.job cj on cj.jobname = j.name)
select 'ACTIONS_JSON ' || json_build_object(
  'live_links', (select count(*)
                   from app.source_link l join app.business b on b.id = l.business_id
                  where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null),
  'is_sample', (select is_sample from live),
  'consent_open', (select app.consent_open(live.business_id) from live),
  'too_old', (select bool_or(s.reason_rank <= 8) from live cross join lateral app.area_status(live.business_id) s),
  'is_current', (select is_current from cur),
  'run_age_s', (select round(extract(epoch from now() - r.finished_at)) from metrics.metric_run r where r.id = (select run_id from cur)),
  'plan_state', (select count(*) from ps),
  'planned', (select ps.run_id = cur.run_id from ps cross join cur),
  'methods_current', (select count(*) from meth),
  'answers', coalesce((select json_object_agg(x.state, x.rules) from (select a.state, json_agg(a.rule::text order by a.rule) as rules from ans a group by a.state) x), '{}'::json),
  'live_actions', coalesce((select json_object_agg(x.state, x.n) from (select a.state::text as state, count(*) as n from metrics.action a
                                                                        where a.link_id = (select id from live) group by a.state) x), '{}'::json),
  'rejudge', json_build_object(
    'checked', (select count(*) from again),
    'mismatched', (select count(*) from again where j_state <> 'fires' or j_rating is distinct from rating or j_amount is distinct from amount
                                                   or j_soon is distinct from amount_soon),
    'live_mismatched', (select count(*) from rec where now_rating is distinct from rating or now_amount is distinct from amount
                                                   or now_soon is distinct from amount_soon)),
  'insights', json_build_object(
    'methods_current', (select count(*) from metrics.insight_method m where m.is_current),
    'rows', (select count(*) from ins),
    'not_certified', (select count(*) from ins where hidden_reason = 'not_certified'),
    'states', coalesce((select json_object_agg(x.state, x.n) from (select state, count(*) as n from ins group by state) x), '{}'::json)),
  'cron', (select json_agg(json_build_object('job', name, 'present', jobid is not null, 'active', coalesce(active, false),
                                             'schedule', schedule) order by name) from jobs)
)::text;
