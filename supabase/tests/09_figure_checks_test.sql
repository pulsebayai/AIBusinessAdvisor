-- 06b PR-D step 4: the admin query scripts/admin/figure-checks.sql (plan-06b "PR-D (step 4), settled"): one read-only
-- select of the cards dismissed as "Figure looks wrong" with no figure check (metrics.record_figure_check) recorded
-- after that dismissal; ids, rule, dates and versions, no names. The block below is the script's statement as it is;
-- tests/scripts/figure-checks.test.ts fails when the block and the script differ (pgTAP sees only this folder).
-- Columns (tester's choice, 2026-12-25): action_id, business_id, link_id, rule, state, dismissed_on, dismissed_at,
-- method_version (the action's), record_method_version (the method of its record on or before the dismissal day),
-- figures_as_of (that record's day, PR-D review change 8: the script's comments say how to read its figures);
-- oldest dismissal first. A card is waiting when its current answer is "figure looks wrong" and no checked_right or
-- checked_wrong event follows its latest "figure looks wrong" dismissal.
-- Cases (one synthetic business per case, fixtures/actions/plan_seed.psql; rows written as 06a's taps leave them):
--   901 supplier_bills: dismissed as wrong, never checked                        -> listed
--   901 overdue_collections: dismissed as wrong, then checked_wrong              -> not listed
--   901 unsold_stock: dismissed as wrong, checked_right, dismissed as wrong again -> listed (the second dismissal)
--   901 margin_fall: dismissed as not relevant                                    -> not listed
--   901 sales_fall: done                                                          -> not listed
--   902 supplier_bills: dismissed as wrong, then undone (answer cleared)          -> not listed
--   903 overdue_collections: dismissed as wrong on another business, unchecked    -> listed
-- Hosted dev (`app.test_target = 'hosted'`): only the checks that write nothing run.
begin;
select plan(7);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.figure_checks_sql() returns text language sql immutable as $f$ select $script$
select a.id as action_id, a.business_id, a.link_id, a.rule::text as rule, a.state::text as state,
       e.on_day as dismissed_on, e.at as dismissed_at, a.method_version,
       r.method_version as record_method_version, r.as_of_date as figures_as_of
  from metrics.action a
  join lateral (select x.id, x.on_day, x.at from metrics.action_event x
                 where x.action_id = a.id and x.kind = 'dismissed' and x.reason = 'figure_looks_wrong'
                 order by x.id desc limit 1) e on true
  left join lateral (select y.method_version, y.as_of_date from metrics.action_record y
                      where y.action_id = a.id and y.as_of_date <= e.on_day order by y.as_of_date desc limit 1) r on true
 where a.dismiss_reason = 'figure_looks_wrong'
   and not exists (select from metrics.action_event c
                    where c.action_id = a.id and c.kind in ('checked_right', 'checked_wrong') and c.id > e.id)
 order by e.at, a.id;
$script$ $f$;
-- The statement without its final semicolon, so it can be wrapped.
create function pg_temp.figure_checks_body() returns text language sql immutable as $$
  select rtrim(btrim(pg_temp.figure_checks_sql(), E' \n'), ';') $$;

-- Writes so far in this transaction to every table of the app, cdm and metrics schemas.
create function pg_temp.writes() returns bigint language sql volatile as $$
  select coalesce(sum(pg_stat_get_xact_tuples_inserted(c.oid) + pg_stat_get_xact_tuples_updated(c.oid) + pg_stat_get_xact_tuples_deleted(c.oid)), 0)::bigint
    from pg_class c where c.relnamespace in ('app'::regnamespace, 'cdm'::regnamespace, 'metrics'::regnamespace) and c.relkind = 'r' $$;

-- Structure (also on hosted): the result's columns, and the query runs in a read-only transaction.
select is(position(';' in pg_temp.figure_checks_body()), 0, 'the script is one statement');
select lives_ok(format('create temp view figure_checks_cols as %s', pg_temp.figure_checks_body()), 'the script is one select that can be wrapped in a view');
select is((select string_agg(attname, ',' order by attnum) from pg_attribute where attrelid = 'pg_temp.figure_checks_cols'::regclass and attnum > 0),
          'action_id,business_id,link_id,rule,state,dismissed_on,dismissed_at,method_version,record_method_version,figures_as_of',
          'ids, rule, state, dates and versions only: no name, amount or figures');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 4);
\else
set local client_min_messages = warning;
\ir fixtures/actions/plan_seed.psql

select pg_temp.act_seed(901) is not null and pg_temp.act_seed(902) is not null and pg_temp.act_seed(903) is not null as seeded \gset

-- One card of case p_n in a given answer, with its events in order (kind[:reason], ...), on days counted back from today.
create function pg_temp.card(p_n int, p_rule text, p_state text, p_reason text, p_events text[]) returns uuid language plpgsql as $$
declare a uuid; d date := (now() at time zone 'Asia/Kolkata')::date; e text; i int := 0;
begin
  insert into metrics.action (business_id, link_id, rule, state, method_version, first_on, week_start, due_on, cycle, acted_at, dismiss_reason)
    values (pg_temp.ab(p_n), pg_temp.al(p_n), p_rule::metrics.action_rule, p_state::metrics.action_state, 1, d - 20,
            date_trunc('week', d)::date, case when p_state = 'open' then d end, 1,
            case when p_state in ('done', 'dismissed') then now() - interval '1 day' end, p_reason::metrics.dismiss_reason)
    returning id into a;
  insert into metrics.action_record (action_id, as_of_date, method_version, rating, amount, amount_soon, figures, run_id)
    values (a, d - 20, 1, 'watch', 100000, null, '{}', pg_temp.arun(p_n));
  foreach e in array p_events loop
    i := i + 1;
    insert into metrics.action_event (action_id, kind, at, on_day, cycle, reason, check_ref)
      values (a, split_part(e, ':', 1), now() - make_interval(days => 20 - i) - make_interval(secs => p_n), d - (20 - i), 1,
              nullif(split_part(e, ':', 2), '')::metrics.dismiss_reason,
              case when split_part(e, ':', 1) like 'checked%' then 'CA-' || i end);
  end loop;
  return a;
end $$;

select pg_temp.card(901, 'supplier_bills', 'dismissed', 'figure_looks_wrong', array['shown', 'dismissed:figure_looks_wrong']) as a1 \gset
select pg_temp.card(901, 'overdue_collections', 'dismissed', 'figure_looks_wrong',
                    array['shown', 'dismissed:figure_looks_wrong', 'checked_wrong:figure_looks_wrong']) as a2 \gset
select pg_temp.card(901, 'unsold_stock', 'dismissed', 'figure_looks_wrong',
                    array['shown', 'dismissed:figure_looks_wrong', 'checked_right:figure_looks_wrong', 'shown', 'dismissed:figure_looks_wrong']) as a3 \gset
select pg_temp.card(901, 'margin_fall', 'dismissed', 'not_relevant', array['shown', 'dismissed:not_relevant']) as a4 \gset
select pg_temp.card(901, 'sales_fall', 'done', null, array['shown', 'done']) as a5 \gset
select pg_temp.card(902, 'supplier_bills', 'open', null, array['shown', 'dismissed:figure_looks_wrong', 'undone']) as a6 \gset
select pg_temp.card(903, 'overdue_collections', 'dismissed', 'figure_looks_wrong', array['shown', 'dismissed:figure_looks_wrong']) as a7 \gset

select is((select string_agg(case action_id when :'a1' then 'a1' when :'a3' then 'a3' when :'a7' then 'a7' else 'other' end
                             || ' ' || rule || ' ' || state, ', ' order by dismissed_at, action_id)
             from figure_checks_cols where business_id in (pg_temp.ab(901), pg_temp.ab(902), pg_temp.ab(903))),
          (select string_agg(x, ', ' order by o) from (values
             -- a1's and a7's dismissals are on day 2 of their events (a7 903 s before now - 18 days, a1 901 s), a3's latest on day 5
             (1, 'a7 overdue_collections dismissed'), (2, 'a1 supplier_bills dismissed'), (3, 'a3 unsold_stock dismissed')) v(o, x)),
          'lists only cards dismissed as a wrong figure with no check after their latest such dismissal, oldest first');
select is((select dismissed_on::text || ' ' || method_version || ' ' || coalesce(record_method_version::text, 'null') from figure_checks_cols where action_id = :'a3'),
          ((now() at time zone 'Asia/Kolkata')::date - 15)::text || ' 1 1',
          'the latest "figure looks wrong" dismissal is the one shown, with the action''s and its record''s method versions');
-- a3 also has records after the day of its last dismissal and one between: the one on or before that day is named.
insert into metrics.action_record (action_id, as_of_date, method_version, rating, amount, amount_soon, figures, run_id)
  select :'a3'::uuid, (now() at time zone 'Asia/Kolkata')::date - k, 1, 'watch', 100000, null, '{}', pg_temp.arun(901)
    from unnest(array[16, 10, 0]) k;
select is((select string_agg(case action_id when :'a1' then 'a1' when :'a3' then 'a3' when :'a7' then 'a7' end
                             || ' ' || coalesce(figures_as_of::text, 'null'), ', ' order by action_id::text)
             from figure_checks_cols where action_id in (:'a1', :'a3', :'a7')),
          (select string_agg(x, ', ' order by o) from (values
             (:'a1'::text, 'a1 ' || ((now() at time zone 'Asia/Kolkata')::date - 20)::text),
             (:'a3'::text, 'a3 ' || ((now() at time zone 'Asia/Kolkata')::date - 16)::text),
             (:'a7'::text, 'a7 ' || ((now() at time zone 'Asia/Kolkata')::date - 20)::text)) v(o, x)),
          'figures_as_of is the day of the latest record on or before the dismissal (change 8)');
create temp table w0 on commit drop as select pg_temp.writes() as n;
select count(*) from (select * from figure_checks_cols) z \gset
select is(pg_temp.writes() - (select n from w0), 0::bigint, 'running the script writes nothing');
\endif

select * from finish();
rollback;
