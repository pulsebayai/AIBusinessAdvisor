-- 05a health-score, plan step 5 (the record): spec AC-11, AC-13, AC-17; §Data model (record_health, pg_cron
-- aiba-health-record, kept 400 days); the exact SQL is design/m1-health_rules.sql.
-- Oracles: Company M's hand-worked answers (fixtures/metrics/company-m.answers.psql), moved to today
-- (fixtures/health/company-m-today.psql), for one end-to-end case through 04a's real calculation; business H
-- (fixtures/health/business-h.psql) for the rest, whose header holds the hand-worked ratings.
-- Company M at 31 May, hand-worked with the spec's rules:
--   cash: G2 pct_without_due_date 16.6667% > 10% -> not rated, not_enough_data (supplier_due_dates)
--   margin: 25.7705% > 0, comparison none (books too short) -> not_enough_data (no_comparison)
--   collections: 22,700 / 114,180 = 19.88% overdue (not > 25%), no comparison -> Healthy, none, 25, basis none
--   stock: 20,000 / 232,800 = 8.59% unsold (not > 10%), no comparison -> Healthy, none, 25, basis none
--   2 rated -> no score (the record holds vitals only).
-- Locks: this session holds the record and refresh locks at session level, so a local cron tick skips meanwhile
-- (the functions take them again as transaction locks, which a holder always gets). Released at the end.
-- record_health logs failures only as WARNING text, which SQL cannot read; the "SQLSTATE only" rule is checked on the
-- function's source, and the failure's effects (others recorded, nothing raised) on behaviour.
-- Hosted dev (`app.test_target = 'hosted'`): the job and the function source are checked; everything that writes skips.
begin;
select plan(24);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when query_canceled or others then
  return 'ERROR ' || sqlstate;
end $$;

-- ============================================================================================================
-- Structure (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select concat_ws('|', schedule, command, active, username, database = current_database()) from cron.job
                     where jobname = 'aiba-health-record'$$),
  '* * * * *|select metrics.record_health()|t|postgres|t', 'AC-16/AC-11: cron aiba-health-record: every minute, exact command, active, as postgres in this database');
select is(pg_temp.q($$select count(*)::text from cron.job where jobname like 'aiba-health-%'$$), '1', 'exactly one aiba-health-* cron job');
-- AC-17: the only message is the SQLSTATE; no error text, detail or figure is logged; a cancelled statement is caught.
select is(pg_temp.q($$select concat_ws('|',
      (select count(*) from regexp_matches(pg_get_functiondef('metrics.record_health()'::regprocedure), '\mraise\M', 'gi')),
      pg_get_functiondef('metrics.record_health()'::regprocedure) ~ $r$raise warning 'health record failed: %', sqlstate;$r$,
      pg_get_functiondef('metrics.record_health()'::regprocedure) ~* '(sqlerrm|message_text|pg_exception_detail|pg_exception_context|returned_sqlstate.*,)',
      pg_get_functiondef('metrics.record_health()'::regprocedure) ~* 'exception\s+when\s+query_canceled\s+or\s+others')$$),
  '1|t|f|t', 'AC-17: record_health raises exactly one message, ''health record failed: <SQLSTATE>'', never error text; it catches cancels too');
select is(has_schema_privilege('metrics_job', 'metrics', 'CREATE'), false, 'metrics_job has no CREATE on schema metrics after M1');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 20);
\else
select pg_advisory_lock(hashtextextended('aiba.metrics.record_health', 0)), pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));
set local client_min_messages = error;   -- the planted failures below log WARNINGs by design
\ir fixtures/metrics/company-m.psql
\ir fixtures/health/company-m-today.psql
\ir fixtures/health/business-h.psql

create function pg_temp.mb() returns uuid language sql immutable as $$ select 'b4a00000-0000-4000-8000-00000000004d'::uuid $$;
-- Stored rows of one business: '<vital>:<status>/<reason>/<rating>/<points>/<test>/<n>k' in vital order.
create function pg_temp.rec(p_b uuid, p_day date default null) returns text language plpgsql as $$
declare r text;
begin
  select coalesce(string_agg(format('%s:%s/%s/%s/%s/%s/%sk', h.vital, h.status, coalesce(h.reason, 'NULL'), coalesce(h.rating::text, 'NULL'),
           coalesce(h.points::text, 'NULL'), coalesce(h.test, 'NULL'), (select count(*) from jsonb_object_keys(h.figures))), ' ' order by h.vital), 'none')
    into r from metrics.health_snapshot h where h.business_id = p_b and h.as_of_date = coalesce(p_day, h.as_of_date);
  return r;
exception when others then return 'ERROR ' || sqlstate;
end $$;
-- Physical identity of a business's record: any rewrite changes a ctid or recorded_at.
create function pg_temp.rows_id(p_b uuid) returns text language plpgsql as $$
begin
  return md5(coalesce((select string_agg(h.ctid::text || h::text, ',' order by h.as_of_date, h.vital, h.method_version)
                         from metrics.health_snapshot h where h.business_id = p_b), ''));
exception when others then return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.record() returns text language sql as $$ select pg_temp.q('select metrics.record_health()::text') $$;
create temp table kv (k text primary key, v text);

-- ============================================================================================================
-- End to end: Company M through 04a's refresh_link, the rating and the record (AC-11)
-- ============================================================================================================
select is(concat_ws(' ', pg_temp.q($$update app.business set is_sample = true where id = 'b4a00000-0000-4000-8000-00000000004d' returning 'sample'$$),
                    left(pg_temp.m_today(), 7), pg_temp.q($$select metrics.refresh_link('14a00000-0000-4000-8000-00000000004d')$$),
                    pg_temp.record(), pg_temp.rec(pg_temp.mb())),
  'sample shifted ok 1 cash:not_enough_data/supplier_due_dates/NULL/NULL/NULL/0k margin:not_enough_data/no_comparison/NULL/NULL/NULL/0k '
  'collections:rated/NULL/healthy/25/none/3k stock:rated/NULL/healthy/25/none/3k',
  'AC-11 end to end: M calculated by refresh_link, then record_health records one business with one row per vital as hand-worked');
select is(pg_temp.q($$select string_agg(format('%s|%s|%s|%s', h.method_version, h.run_id = c.run_id, h.as_of_date = c.as_of_date,
                                               h.link_id = '14a00000-0000-4000-8000-00000000004d'), ' ' order by h.vital)
                       from metrics.health_snapshot h cross join metrics.current_run('b4a00000-0000-4000-8000-00000000004d') c
                      where h.business_id = 'b4a00000-0000-4000-8000-00000000004d'$$),
  '1|t|t|t 1|t|t|t 1|t|t|t 1|t|t|t', 'AC-11: each row names method version 1, 04a''s current run, its as-of date and M''s link');
-- Figures flow through unchanged from 04a: M's answers at 31 May.
select is(pg_temp.q($$select string_agg(format('%s=%s/%s', k.key, k.value->>'value', k.value->>'basis'), ' ' order by k.key)
                       from metrics.health_snapshot h cross join jsonb_each(h.figures) k
                      where h.business_id = 'b4a00000-0000-4000-8000-00000000004d' and h.status = 'rated'$$),
  'debtor_days=58.5813/none overdue_receivables=22700.00/prev_3m receivables_ageing=114180.00/prev_3m '
  'stock_days=185.0883/none stock_unsold_90d=20000.00/none stock_value=232800.00/prev_3m',
  'AC-11: the stored inputs are 04a''s figures for M (debtor days 58.5813, overdue 22,700 of 114,180; stock days 185.0883, unsold 20,000 of 232,800)');
select is(pg_temp.q($$select count(*) filter (where h::text ~ '\(M\)')::text from metrics.health_snapshot h$$),
  '0', 'privacy: no party or company name of M appears in any stored row');
select is(pg_temp.q($$select string_agg(distinct k.key, ',') from metrics.health_snapshot h cross join jsonb_object_keys(h.figures) k(key)
                      where k.key <> 'supplier_checks' and k.key not in (select code from metrics.metric_definition)$$),
  'NULL', 'privacy: the stored inputs are named only by metric code or supplier_checks');
select is(pg_temp.q($$update metrics.health_snapshot set status = 'unknown', reason = null where status <> 'rated' returning status$$),
  'ERROR 23514', 'a status outside the seven of the spec cannot be stored');

-- ============================================================================================================
-- Business H (cases 1 and 2): the record of fully rated businesses
-- ============================================================================================================
select is(concat_ws(' ', pg_temp.h_seed(1), pg_temp.h_seed(2), pg_temp.record(), pg_temp.rec(pg_temp.h_biz(1))),
  'ok ok 2 cash:rated/NULL/watch/15/close_to_bills/5k margin:rated/NULL/healthy/25/none/1k '
  'collections:rated/NULL/watch/15/overdue_share/3k stock:rated/NULL/healthy/25/none/3k',
  'AC-11: two new businesses are recorded (M is not due again); H''s four rows hold the hand-worked ratings and their inputs');
select is(pg_temp.q($$select (figures = '{"cash_bank_balance": {"value": 90000, "cmp": 85000, "basis": "prev_3m", "version": 1},
                                         "payables_overdue": {"value": 60000, "cmp": 50000, "basis": "prev_3m", "version": 1},
                                         "payables_due_7d": {"value": 40000, "cmp": 30000, "basis": "prev_3m", "version": 1},
                                         "payables_unmatched": {"value": 20000, "cmp": 0, "basis": "prev_3m", "version": 1},
                                         "supplier_checks": {"supplier_bills": 20, "without_due_date": 1, "pct_without_due_date": 5, "pct_untracked_suppliers": 2}}'::jsonb)::text
                       from metrics.health_snapshot where business_id = 'b8a00000-0000-4000-8000-000000000001' and vital = 'cash'$$),
  'true', 'AC-11: the cash row stores every input: its four figures with comparison, basis and version, and the supplier measures');
-- Re-rating from the stored inputs gives the stored rating (each rated row alone: its own figures are enough).
create function pg_temp.rerate() returns text language plpgsql as $$
declare r text;
begin
  select count(*) || ' rated rows, ' || count(*) filter (where (r.rating, r.test, (m.definition -> 'points' ->> r.rating::text)::int)
                                                         is distinct from (h.rating, h.test, h.points)) || ' differ'
    from metrics.health_snapshot h join metrics.health_method m on m.version = h.method_version
    cross join lateral metrics.rate_vitals(m.definition, h.figures) r
    into r
   where h.status = 'rated' and r.vital = h.vital;
  return r;
end $$;
select is(pg_temp.q('select pg_temp.rerate()'), '10 rated rows, 0 differ',
  'AC-11: re-rating each stored row from its stored inputs with its method gives the stored rating, test and points (M 2 + H 4 + 4)');
insert into kv select 'h1', pg_temp.rows_id(pg_temp.h_biz(1)) union all select 'h2', pg_temp.rows_id(pg_temp.h_biz(2))
  union all select 'm', pg_temp.rows_id(pg_temp.mb());
select is(concat_ws(' ', pg_temp.record(), pg_temp.rows_id(pg_temp.h_biz(1)) = (select v from kv where k = 'h1'),
                    pg_temp.rows_id(pg_temp.h_biz(2)) = (select v from kv where k = 'h2'), pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm')),
  '0 t t t', 'AC-11: a second pass records nothing and rewrites no row');

-- ============================================================================================================
-- A new run rewrites today's rows only; earlier dates are never rewritten
-- ============================================================================================================
select pg_temp.q($$insert into metrics.health_snapshot (business_id, link_id, as_of_date, vital, method_version, status, reason, rating, points, test, figures, run_id)
  select business_id, link_id, as_of_date - 1, vital, method_version, status, reason, rating, points, test, figures, run_id
    from metrics.health_snapshot where business_id = 'b8a00000-0000-4000-8000-000000000001' returning 'copied'$$);
create function pg_temp.prev_id() returns text language sql as $$
  select pg_temp.q(format($q$select md5(string_agg(h.ctid::text || h::text, ',' order by h.vital)) from metrics.health_snapshot h
                             where h.business_id = %L and h.as_of_date = %L$q$, pg_temp.h_biz(1), pg_temp.h_day() - 1)) $$;
insert into kv values ('h1_prev', pg_temp.prev_id());
-- New run for H1 with cash 200,000: 200,000 >= 1.5 x 100,000 -> Healthy (25).
update metrics.metric_snapshot set value = 200000 where business_id = pg_temp.h_biz(1) and code = 'cash_bank_balance' and as_of_date = pg_temp.h_day();
insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
  select business_id, link_id, mapping_run_id, source_as_of, as_of_date, 'ok', now() from metrics.metric_run where business_id = pg_temp.h_biz(1);
select is(concat_ws(' ', pg_temp.record(), pg_temp.rec(pg_temp.h_biz(1), pg_temp.h_day()),
    pg_temp.q($$select string_agg(distinct (h.run_id = c.run_id)::text, ',') from metrics.health_snapshot h
                 cross join metrics.current_run('b8a00000-0000-4000-8000-000000000001') c
                where h.business_id = 'b8a00000-0000-4000-8000-000000000001' and h.as_of_date = c.as_of_date$$)),
  '1 cash:rated/NULL/healthy/25/none/5k margin:rated/NULL/healthy/25/none/1k collections:rated/NULL/watch/15/overdue_share/3k stock:rated/NULL/healthy/25/none/3k true',
  'AC-11: a new 04a run is recorded again: today''s rows are rewritten with the new run (cash now Healthy)');
select is(concat_ws(' ', pg_temp.prev_id() = (select v from kv where k = 'h1_prev') and pg_temp.prev_id() not like 'ERROR%',
                    pg_temp.rows_id(pg_temp.h_biz(2)) = (select v from kv where k = 'h2'), pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm')),
  't t t', 'AC-11: the rows of an earlier date, and other businesses'' rows, are not rewritten');
-- A new current method (version 2, same rules, provisional) is recorded beside the old one (rows of version 1 kept):
-- all 3 businesses are due once.
select is(pg_temp.q($$with a as (update metrics.health_method set is_current = false where version = 1 returning 1),
                           b as (insert into metrics.health_method (version, definition, definition_sha, is_current)
                                 select 2, definition, repeat('c', 64), true from metrics.health_method where version = 1 returning 1),
                           c as (insert into metrics.health_certification (version, level, approved_by_ref, approved_on)
                                 values (2, 'provisional', 'OWNER-1', '2026-12-25') returning 1)
                      select 'v2' from a, b, c$$) || ' ' || pg_temp.record() || ' '
          || pg_temp.q($$select string_agg(method_version || ':' || n, ' ' order by method_version) from (select h.method_version, count(*) n
                         from metrics.health_snapshot h join metrics.current_run('b8a00000-0000-4000-8000-000000000001') c on c.as_of_date = h.as_of_date
                        where h.business_id = 'b8a00000-0000-4000-8000-000000000001' group by 1) x$$),
  'v2 3 1:4 2:4',
  'a new current method version makes every business due once; its rows are added beside version 1''s');

update kv set v = pg_temp.rows_id(pg_temp.mb()) where k = 'm';

-- ============================================================================================================
-- AC-17: one business fails, the others are recorded
-- ============================================================================================================
create function pg_temp.plant(p_code text) returns text language plpgsql as $$
begin
  execute format('create or replace function public.t08_plant() returns trigger language plpgsql as $b$ begin
    if new.business_id = ''b8a00000-0000-4000-8000-000000000002'' then raise exception using errcode = %L, message = ''secret figure 123 (H)''; end if;
    return new; end $b$', p_code);
  drop trigger if exists t08_plant on metrics.health_snapshot;
  create trigger t08_plant before insert or update on metrics.health_snapshot for each row execute function public.t08_plant();
  return 'planted';
exception when others then return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.unplant() returns text language plpgsql as $$
begin drop trigger t08_plant on metrics.health_snapshot; return 'removed';
exception when others then return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.new_runs() returns text language sql as $$
  with r as (insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
             select distinct on (business_id) business_id, link_id, mapping_run_id, source_as_of, as_of_date, 'ok', now()
               from metrics.metric_run where business_id in (pg_temp.h_biz(1), pg_temp.h_biz(2)) order by business_id, id desc returning 1)
  select 'runs ' || count(*) from r $$;
insert into kv select 'h2b', pg_temp.rows_id(pg_temp.h_biz(2));
select is(concat_ws(' ', pg_temp.new_runs(), pg_temp.plant('22012'), pg_temp.record(),
                    pg_temp.q($$select string_agg(distinct (h.run_id = c.run_id)::text, ',') from metrics.health_snapshot h
                                 cross join metrics.current_run('b8a00000-0000-4000-8000-000000000001') c
                                where h.business_id = 'b8a00000-0000-4000-8000-000000000001' and h.as_of_date = c.as_of_date
                                  and h.method_version = (select version from metrics.health_method where is_current)$$),
                    pg_temp.rows_id(pg_temp.h_biz(2)) = (select v from kv where k = 'h2b')),
  'runs 2 planted 1 true t', 'AC-17: H2 fails (22012): record_health still returns, H1 is recorded with its new run, H2''s rows are untouched');
select is(concat_ws(' ', pg_temp.new_runs(), pg_temp.plant('57014'), pg_temp.record(), pg_temp.rows_id(pg_temp.h_biz(2)) = (select v from kv where k = 'h2b')),
  'runs 2 planted 1 t', 'AC-17: a cancelled statement (57014) for one business is caught the same way; the other is recorded');
select is(concat_ws(' ', pg_temp.unplant(), pg_temp.record(),
                    pg_temp.q($$select string_agg(distinct (h.run_id = c.run_id)::text, ',') from metrics.health_snapshot h
                                 cross join metrics.current_run('b8a00000-0000-4000-8000-000000000002') c
                                where h.business_id = 'b8a00000-0000-4000-8000-000000000002' and h.as_of_date = c.as_of_date
                                  and h.method_version = (select version from metrics.health_method where is_current)$$)),
  'removed 1 true', 'AC-17: the failed business is recorded at the next call (retried every minute)');

-- ============================================================================================================
-- New figures arrive while the record runs: nothing is stored under the old run or date
-- ============================================================================================================
-- When the first of H1 and H2 is written, the other one gets a new 04a run, after the job has listed what is due.
create function public.t08_race() returns trigger language plpgsql security definer set search_path = '' as $b$ begin
  if new.business_id::text like 'b8a00000%' and coalesce(current_setting('t08.race', true), '') = '' then
    perform set_config('t08.race', new.business_id::text, true);
    insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
      select business_id, link_id, mapping_run_id, source_as_of, as_of_date, 'ok', now() from metrics.metric_run
       where business_id::text like 'b8a00000%' and business_id <> new.business_id order by id desc limit 1;
  end if;
  return new; end $b$;
do $$ begin create trigger t08_race before insert on metrics.health_snapshot for each row execute function public.t08_race();
exception when undefined_table then null; end $$;
create function pg_temp.current_recorded() returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(distinct (h.run_id = c.run_id)::text, ',' order by (h.run_id = c.run_id)::text)
    from unnest(array[%L, %L]::uuid[]) b cross join lateral metrics.current_run(b) c join metrics.health_snapshot h
      on h.business_id = b and h.as_of_date = c.as_of_date and h.method_version = 2$q$, pg_temp.h_biz(1), pg_temp.h_biz(2))) $$;
select is(concat_ws(' ', pg_temp.new_runs(), pg_temp.record(), pg_temp.current_recorded(), pg_temp.record(), pg_temp.current_recorded()),
  'runs 2 1 false,true 1 true', 'AC-11: a business whose figures change while the job runs is left for the next minute, then recorded with its new run');
do $$ begin drop trigger t08_race on metrics.health_snapshot; exception when undefined_table then null; end $$;

-- ============================================================================================================
-- Kept 400 days
-- ============================================================================================================
select pg_temp.q($$insert into metrics.health_snapshot (business_id, link_id, as_of_date, vital, method_version, status, reason, figures, run_id)
  select 'b8a00000-0000-4000-8000-000000000001', '18a00000-0000-4000-8000-000000000001', current_date - d, 'cash', 1, 'pending', null, '{}', 1
    from (values (400), (401)) v(d) returning 'inserted'$$);
select is(concat_ws(' ', pg_temp.record(), pg_temp.q($$select string_agg((current_date - as_of_date)::text, ',' order by as_of_date)
                                                      from metrics.health_snapshot where business_id = 'b8a00000-0000-4000-8000-000000000001'
                                                       and as_of_date <= current_date - 400$$)),
  '0 400', 'kept 400 days: an idle call deletes a row 401 days old and keeps one exactly 400 days old');

-- ============================================================================================================
-- AC-13: consent withdrawn -> nothing readable, then step 3's purge removes the record; others keep theirs
-- ============================================================================================================
select is(concat_ws(' ',
    pg_temp.q($$update app.source_consent set revoked_at = now() where business_id = 'b8a00000-0000-4000-8000-000000000001' returning 'revoked'$$),
    pg_temp.q($$select string_agg(distinct status || '/' || reason, ',') from metrics.vital_answer('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.q($$select (cdm.purge_link('18a00000-0000-4000-8000-000000000001') >= 0)::text$$),
    pg_temp.q($$select count(*)::text from metrics.health_snapshot where business_id = 'b8a00000-0000-4000-8000-000000000001'$$),
    pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm'),
    pg_temp.q($$select count(*)::text from metrics.health_snapshot where business_id = 'b8a00000-0000-4000-8000-000000000002'$$)),
  'revoked no_data/no_consent true 0 t 8',
  'AC-13: after consent is withdrawn every vital is no_data; cdm.purge_link removes all of H1''s record; M and H2 keep theirs');
select is(pg_temp.record() || ' ' || pg_temp.q($$select count(*)::text from metrics.health_snapshot where business_id = 'b8a00000-0000-4000-8000-000000000001'$$),
  '0 0', 'AC-13: a purged business is not recorded again');

select pg_advisory_unlock(hashtextextended('aiba.metrics.record_health', 0)), pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif

select * from finish();
rollback;
