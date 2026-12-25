-- 04a plan step 10: read-only facts for tests/hosted/metrics.hosted.ts (AC-16 lag, AC-19, jobs). Run on dev by the
-- hosted job with the session set read-only first, as tests/hosted/cdm/cdm_checks.sql.
-- Output: one line `METRICS_JSON {…}` with statuses, metric codes, counts, a percentage, a p95 and booleans only. It
-- never selects an id, a rupee figure or a name (the live link is found by its business name, and the audited customers
-- by theirs; both stay inside the query).
-- Definitions:
--   live      active Tally link of the business named "Nexa live sample" (oldest first), as cdm_checks.sql
--   too_old   step 3 reports a problem with the whole business (rank 8 or lower), so nothing is calculated (Decision 2)
--   answers   metrics.metric_answer now: codes per status
--   audit     recalculated as of 15 Dec 2026 (sample-org audit of that day): the largest supplier's share by our
--             definition (net of returns) and by the audit's method (purchase vouchers only, returns ignored, spec A4),
--             the number of possible-duplicate groups, and how many of 7 audited customers have the audited overdue amount, as printed
--             there (3 significant digits)
--   lag       end of each published mapping run to the first good calculation of it or of a later one, last 7 days;
--             only mappings that finished after the job's first run for this company
with live as (
  select l.id, l.business_id, b.is_sample
    from app.source_link l
    join app.business b on b.id = l.business_id
   where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null
   order by l.linked_at
   limit 1),
jobs as (
  select j.name, cj.jobid, cj.active, cj.schedule
    from unnest(array['aiba-metrics-refresh', 'aiba-metrics-maintain']) as j(name)
    left join cron.job cj on cj.jobname = j.name),
ans as materialized (select a.code, a.status from live cross join lateral metrics.metric_answer(live.business_id) a),
dec15 as materialized (select v.* from live cross join lateral metrics.calc_values(live.id, date '2026-12-15') v),
lag as (
  -- now() while a mapping is still waiting, so one that is never calculated counts as late
  select extract(epoch from coalesce(r.done, now()) - mr.finished_at) as s
    from cdm.mapping_link_run mr
   cross join lateral (select min(q.finished_at) as done from metrics.metric_run q
                        where q.link_id = mr.link_id and q.status = 'ok' and q.mapping_run_id >= mr.run_id
                          and q.finished_at >= mr.finished_at) r
   where mr.link_id = (select id from live) and mr.status = 'mapped' and mr.finished_at > now() - interval '7 days'
     and mr.mapped_as_of > mr.finished_at - interval '48 hours'   -- older data is hidden, so it is not calculated
     and mr.finished_at > (select min(f.started_at) from metrics.metric_run f where f.link_id = (select id from live)))
select 'METRICS_JSON ' || json_build_object(
  'live_links', (select count(*)
                   from app.source_link l join app.business b on b.id = l.business_id
                  where b.name = 'Nexa live sample' and l.source_system = 'tally' and l.unlinked_at is null),
  'is_sample', (select is_sample from live),
  'too_old', (select bool_or(s.reason_rank <= 8) from live cross join lateral app.area_status(live.business_id) s),
  'published_s_ago', (select round(extract(epoch from now() - m.published_at)) from app.mapping_state m where m.link_id = (select id from live)),
  'is_current', (select c.is_current from live cross join lateral metrics.current_run(live.business_id) c),
  'definitions', (select count(*) from metrics.metric_definition d where d.is_current),
  'answers', coalesce((select json_object_agg(x.status, x.codes) from (select a.status, json_agg(a.code order by a.code) as codes from ans a group by a.status) x), '{}'::json),
  'audit', json_build_object(
    'supplier_share_pct', (select round(d.value, 1) from dec15 d where d.code = 'top_supplier_share_pct' and d.subject_kind = 'business'),
    'supplier_share_audit_pct', (select round(max(x.amt) / nullif(sum(x.amt), 0) * 100, 1)
        from (select v.party_ledger_id, -sum(l.amount) as amt from cdm.voucher_line l join cdm.voucher v on v.id = l.voucher_id
               where l.link_id = (select id from live) and v.link_id = l.link_id and v.base_type = 'Purchase' and l.line_class = 'purchase'
                 and l.date > date '2026-12-15' - 90 and l.date <= date '2026-12-15'
               group by v.party_ledger_id) x),
    'duplicate_groups', (select d.value from dec15 d where d.code = 'possible_duplicates' and d.subject_kind = 'business'),
    'overdue_matched', (select count(*)
        from (values ('Bluebird Travels%', 933000, 500), ('Brindavan%', 2440000, 5000), ('Sahyadri%', 654000, 500),
                     ('Ananya Vidya Kendra%', 185000, 500), ('Coastal Spice%', 75100, 50), ('Tejas Architects%', 37700, 50),
                     ('Hosur IT Mart%', 54300, 50)) w(name, amount, tol)
       where exists (select from dec15 d join cdm.ledger g on g.id::text = d.subject_id and g.link_id = (select id from live)
                      where d.code = 'overdue_receivables' and d.subject_kind = 'party' and g.name like w.name
                        and abs(d.value - w.amount) <= w.tol))),
  'lag', (select json_build_object('samples', count(*), 'p95_s', round(percentile_cont(0.95) within group (order by lag.s)::numeric, 1)) from lag),
  'cron', (select json_agg(json_build_object('job', name, 'present', jobid is not null, 'active', coalesce(active, false),
                                             'schedule', schedule) order by name) from jobs)
)::text;
