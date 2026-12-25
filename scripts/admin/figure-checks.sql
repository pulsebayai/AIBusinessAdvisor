-- Which cards wait for a figure check (06b): cards an owner dismissed as "Figure looks wrong" with no figure check
-- (metrics.record_figure_check) recorded after that dismissal. Oldest dismissal first.
-- Read-only: one select, no names, amounts or figures; ids, rule, state, dates and method versions only.
-- Run by Raja in the SQL editor (or psql -f) as a role that may read metrics.action, metrics.action_event and
-- metrics.action_record; on prod only by Raja. It changes nothing, so running it again is safe.
-- Once a figure is checked against Tally, record the result with
-- select metrics.record_figure_check(<action_id>, <true if the figure was right>, '<check reference>');
-- the card then leaves this list. The statement is tested in supabase/tests/09_figure_checks_test.sql (keep both the same).
select a.id as action_id, a.business_id, a.link_id, a.rule::text as rule, a.state::text as state,
       e.on_day as dismissed_on, e.at as dismissed_at, a.method_version,
       (select r.method_version from metrics.action_record r
         where r.action_id = a.id and r.as_of_date <= e.on_day order by r.as_of_date desc limit 1) as record_method_version
  from metrics.action a
  join lateral (select x.id, x.on_day, x.at from metrics.action_event x
                 where x.action_id = a.id and x.kind = 'dismissed' and x.reason = 'figure_looks_wrong'
                 order by x.id desc limit 1) e on true
 where a.dismiss_reason = 'figure_looks_wrong'
   and not exists (select from metrics.action_event c
                    where c.action_id = a.id and c.kind in ('checked_right', 'checked_wrong') and c.id > e.id)
 order by e.at, a.id;
