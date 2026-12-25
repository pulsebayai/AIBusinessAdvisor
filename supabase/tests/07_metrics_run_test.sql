-- 04a metrics-and-gates, plan step 9 (M4: refresh_link, run_refresh, maintain, 2 cron jobs): spec AC-7, AC-13, AC-14,
-- AC-15 (stored provenance), AC-17 (purge), AC-18, §Rules (when, kept dates, changed rows, complete or failed), A1;
-- plan Decisions 2 and 3.
-- Oracle for stored figures: Company M's hand-worked answers, comparisons and gates (fixtures/metrics, as 07_metrics_values).
-- M's Tally time is 31 May 2026, so run_refresh leaves it alone (too old, Decision 2) and refresh_link is called on it
-- directly. run_refresh is tested on three small companies Z1-Z3 (mk(): one capital journal, synced an hour ago).
-- "Meanwhile" (AC-13) and failures use test triggers on metrics.metric_snapshot: they fire between the calculation and
-- the re-read, which is the window a second session's publish would hit, without committing rows from another session.
-- Run lock: a second session (dblink) holds it first (skipped); then this session holds it at session level, so the
-- local cron tick cannot run meanwhile. Released at the end.
-- Hosted dev (`app.test_target = 'hosted'`): the structure checks run; everything that writes skips.
begin;
select plan(43);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when query_canceled or others then
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;

-- ============================================================================================================
-- Structure (also on hosted)
-- ============================================================================================================
select is((select string_agg(concat_ws('|', jobname, schedule, command, active), ' ; ' order by jobname)
             from cron.job where jobname like 'aiba-metrics-%'),
  'aiba-metrics-maintain|47 20 * * *|select metrics.maintain()|t ; aiba-metrics-refresh|* * * * *|select metrics.run_refresh()|t',
  'cron: exactly two aiba-metrics-* jobs, with their schedule and command, active');
select is((select string_agg(format('%s %s %s %s %s', p.proname, r.rolname, p.prosecdef, p.proconfig::text,
              (select coalesce(string_agg(x, ',' order by x), 'none') from unnest(array['anon','authenticated','service_role','postgres']) x
                where has_function_privilege(x, p.oid, 'EXECUTE') and (x <> 'postgres' or p.proacl::text like '%postgres=X%'))), ' ; ' order by p.proname)
             from pg_proc p join pg_roles r on r.oid = p.proowner
            where p.pronamespace = 'metrics'::regnamespace and p.proname in ('refresh_link', 'run_refresh', 'maintain')),
  'maintain metrics_job t {"search_path=\"\""} postgres ; '
  || 'refresh_link metrics_job t {"search_path=\"\"",plan_cache_mode=force_custom_plan} none ; '
  || 'run_refresh metrics_job t {"search_path=\"\"",lock_timeout=5s} postgres',
  'refresh_link, run_refresh, maintain: definer, owned by metrics_job, empty search_path, custom plans, 5 s lock limit; EXECUTE only for postgres on the two cron calls');
select is(has_schema_privilege('metrics_job', 'metrics', 'CREATE'), false, 'metrics_job has no CREATE on schema metrics after M4');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 40);
\else

-- ---- The run lock, held elsewhere (first: this session has not taken it yet) ----------------------------------------
create function pg_temp.other(p_do text) returns text language plpgsql as $$
declare r text; dsn text := (select decrypted_secret from vault.decrypted_secrets where name = 'tally_advisor_dsn_ci');
begin
  set local role replica_writer;
  if p_do = 'lock' then
    perform replica_dblink.dblink_connect('t07r', dsn);
    select t.x into r from replica_dblink.dblink('t07r',
      $q$select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0))::text$q$) t(x text);
  else
    perform replica_dblink.dblink_disconnect('t07r');
  end if;
  reset role;
  return p_do;
end $$;
select is(concat_ws(' ', pg_temp.other('lock'), pg_temp.q('select metrics.run_refresh()'), pg_temp.other('close')), 'lock skipped close',
  'run_refresh returns skipped while another session holds the run lock');
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));

set local client_min_messages = warning;
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/company-m.answers.psql
\ir fixtures/metrics/company-m.variants.psql

create function pg_temp.m() returns uuid language sql immutable as $$ select '14a00000-0000-4000-8000-00000000004d'::uuid $$;
create function pg_temp.mb() returns uuid language sql immutable as $$ select 'b4a00000-0000-4000-8000-00000000004d'::uuid $$;
create function pg_temp.refresh_m() returns text language sql as $$
  select pg_temp.q($q$select metrics.refresh_link('14a00000-0000-4000-8000-00000000004d')$q$) $$;
-- Reads after a call in the same statement go through a volatile function (q, cur, last_run …): a plain subquery would
-- see the data as it was before the statement.
create function pg_temp.cur(p_from int, p_to int) returns text language sql as $$
  select string_agg(c.is_current::text, ' ' order by n) from generate_series(p_from, p_to) n
    cross join lateral metrics.current_run(('b4b00000-0000-4000-8000-00000000000' || n)::uuid) c $$;
-- Physical identity of a business's stored rows: any rewrite changes a ctid.
create function pg_temp.rows_id(p_b uuid) returns text language sql as $$
  select md5(coalesce((select string_agg(s.ctid::text || s::text, ',' order by s.ctid) from metrics.metric_snapshot s where s.business_id = p_b), '')
          || coalesce((select string_agg(g.ctid::text || g::text, ',' order by g.gate) from metrics.data_gate_status g where g.business_id = p_b), '')) $$;
create function pg_temp.last_run(p_link uuid) returns text language sql as $$
  select coalesce((select concat_ws('/', status, error_sqlstate) from metrics.metric_run where link_id = p_link order by id desc limit 1), 'no run') $$;
create function pg_temp.in_variant(p_sql text, p_check text) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute p_sql;
    execute p_check into r;
    raise exception using errcode = 'T0R01';
  exception when sqlstate 'T0R01' then null; when others then r := 'ERROR ' || sqlstate || ' ' || sqlerrm;
  end;
  return r;
end $$;

-- ============================================================================================================
-- Company M: stored figures (refresh_link)
-- ============================================================================================================
select is(pg_temp.q('select metrics.run_refresh()') || ' ' || pg_temp.last_run(pg_temp.m()), 'idle no run',
  'Decision 2: a company whose Tally copy is too old is not calculated; idle writes no run');
select is(pg_temp.refresh_m() || ' ' || pg_temp.last_run(pg_temp.m()), 'ok ok', 'refresh_link(M) returns ok and records an ok run');

-- Stored rows against the answers: '' or the differences. inr exact, days and percent within 0.1.
create function pg_temp.diff_m() returns text language sql as $$
  with g as (select s.*, d.unit from metrics.metric_snapshot s join metrics.metric_definition d using (code, version) where s.business_id = pg_temp.mb()
               and s.as_of_date in ('2026-03-31', '2026-04-30', '2026-05-31')),
       w as (select * from pg_temp.company_m_answer where as_of_date = '2026-05-31' or subject_kind = 'business')
  select coalesce(string_agg(format('%s %s/%s/%s got %s want %s', coalesce(g.as_of_date, w.as_of_date), coalesce(g.code, w.code),
                    coalesce(g.subject_kind, w.subject_kind), coalesce(g.subject_id, w.subject_id),
                    coalesce(g.value::text, g.inputs->>'reason', 'missing'), coalesce(w.value::text, w.reason, 'nothing')), '; '), '')
    from g full join w on w.as_of_date = g.as_of_date and w.code = g.code and w.subject_kind = g.subject_kind and w.subject_id = g.subject_id
   where g.code is null or w.code is null or (g.value is null) <> (w.value is null)
      or (g.value is null and g.inputs->>'reason' is distinct from w.reason)
      or case when g.unit in ('inr', 'count') then g.value <> w.value else abs(g.value - w.value) > 0.1 end $$;
select is(pg_temp.diff_m(), '',
  'AC-2 stored: every answer at 31 May (subject rows included) and every business answer at 30 Apr and 31 Mar; no others');
select is((select string_agg(distinct as_of_date::text, ' ' order by as_of_date::text) from metrics.metric_snapshot where business_id = pg_temp.mb())
          || ' | ' || (select string_agg(distinct as_of_date::text, ' ') from metrics.metric_snapshot
                        where business_id = pg_temp.mb() and subject_kind <> 'business'),
  '2026-01-31 2026-02-28 2026-03-31 2026-04-30 2026-05-31 | 2026-05-31',
  'kept dates: the as-of date and the month-ends inside the books (from 15 Jan); per-party, item, ledger and bucket rows only for the as-of date');

create function pg_temp.diff_cmp(p_variant text) returns text language sql as $$
  select count(*) || ' checked: ' || coalesce(string_agg(format('%s got %s/%s want %s/%s', w.code, s.comparison_basis, s.comparison_value,
                  w.comparison_basis, w.comparison_value), '; ' order by w.code)
           filter (where s.comparison_basis is distinct from w.comparison_basis
                      or (s.comparison_value is null) <> (w.comparison_value is null)
                      or abs(s.comparison_value - w.comparison_value) > case when d.unit in ('inr', 'count') then 0 else 0.1 end), 'ok')
    from (select code, comparison_basis, comparison_value from pg_temp.company_m_comparison
           where p_variant is null and as_of_date = '2026-05-31'
          union all
          select code, comparison_basis, comparison_value from pg_temp.company_m_variant_comparison
           where variant = p_variant and as_of_date = '2026-05-31') w
    join metrics.metric_definition d on d.code = w.code and d.is_current
    left join metrics.metric_snapshot s on s.business_id = pg_temp.mb() and s.code = w.code and s.as_of_date = '2026-05-31'
                                       and s.subject_kind = 'business' $$;
select is(pg_temp.diff_cmp(null), '35 checked: ok', 'AC-7: with books from January, each figure at 31 May compares with the 3 previous months, or none');
select is(pg_temp.in_variant((select change_sql from pg_temp.company_m_variant where name = 'books_from_last_year'),
    $$select pg_temp.refresh_m() || ' ' || pg_temp.diff_cmp('books_from_last_year')$$), 'ok 35 checked: ok',
  'AC-7: with books from March 2025, each figure compares with a year earlier, and a null there gives none, not prev_3m');
select is(pg_temp.in_variant((select change_sql from pg_temp.company_m_variant where name = 'books_from_last_year'),
    $$select pg_temp.refresh_m() || ' ' || pg_temp.q('select count(distinct as_of_date) || '' '' || min(as_of_date) from metrics.metric_snapshot where business_id = pg_temp.mb()')$$),
  'ok 14 2025-04-30', 'kept dates: at most the as-of date and 13 month-ends, although the books start on 1 Mar 2025');
select is((select coalesce(string_agg(format('%s got %s/%s', g.gate, s.state, s.reason), '; '), '') from pg_temp.company_m_gate g
             left join metrics.data_gate_status s on s.business_id = pg_temp.mb() and s.gate::text = g.gate
            where g.as_of_date = '2026-05-31' and (s.state::text, s.reason, s.measures) is distinct from (g.state, g.reason, g.measures))
          || (select count(*) from metrics.data_gate_status where business_id = pg_temp.mb()), '4', 'AC-8 stored: the 4 gates equal the answers');
select is((select count(*) || ' rows, bad: ' || count(*) filter (where s.sources is distinct from array(select a from unnest(d.areas) a order by a)
                    or s.source_as_of <> '2026-05-31 18:30:00+05:30' or r.link_id <> pg_temp.m() or r.mapping_run_id <> 4001
                    or not d.is_current or s.inputs is null)
             from metrics.metric_snapshot s join metrics.metric_definition d using (code, version) join metrics.metric_run r on r.id = s.run_id
            where s.business_id = pg_temp.mb()),
  (select count(*) || ' rows, bad: 0' from metrics.metric_snapshot where business_id = pg_temp.mb()),
  'AC-15 stored: version, inputs, sorted source areas, Tally sync time and run on every row');

-- ---- Repeat, change, removal ----------------------------------------------------------------------------------------
create temp table kv (k text primary key, v text);
insert into kv values ('m0', pg_temp.rows_id(pg_temp.mb()));
select is(pg_temp.refresh_m() || ' ' || (pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm0'))
          || ' ' || pg_temp.q('select count(*) from metrics.metric_run where link_id = pg_temp.m()'), 'ok true 2',
  'AC-14: a second calculation on unchanged data rewrites no figure and no gate row (only its run is added)');
select is(pg_temp.in_variant((select change_sql from pg_temp.company_m_variant where name = 'duplicate_pair'),
    $$select pg_temp.refresh_m() || ' ' || pg_temp.q($q$select string_agg(code || '/' || subject_kind, ' ' order by code, subject_kind) from metrics.metric_snapshot
        where business_id = pg_temp.mb() and run_id = (select max(id) from metrics.metric_run where link_id = pg_temp.m())$q$)$$),
  'ok cash_bank_balance/business expenses_mtd/business expenses_mtd/ledger money_out_30d/business money_out_mtd/business',
  'changed rows: after one payment is deleted, only the figures it changes are rewritten and carry the new run');
select is(pg_temp.in_variant($$delete from cdm.voucher where id in ('4a300000-0000-4000-8000-000000000045',
      '4a300000-0000-4000-8000-000000000046', '4a300000-0000-4000-8000-000000000047')$$,
    $$select pg_temp.refresh_m() || ' ' || pg_temp.q($q$select count(*) from metrics.metric_snapshot where business_id = pg_temp.mb()
        and subject_kind = 'ledger' and subject_id = '4a100000-0000-4000-8000-000000000012'$q$)$$),
  'ok 0', 'a per-ledger row that no longer applies is deleted');

-- ---- Meanwhile and failures (AC-13, AC-18) --------------------------------------------------------------------------
-- plant(<sql or raise>): a trigger that runs it once per statement that writes metric_snapshot rows.
create function pg_temp.plant(p_body text) returns text language plpgsql as $$
begin
  execute format('create or replace function public.t07_plant() returns trigger language plpgsql security definer set search_path = '''' as $b$ begin %s return null; end $b$', p_body);
  drop trigger if exists t07_plant on metrics.metric_snapshot;
  create trigger t07_plant after insert on metrics.metric_snapshot for each statement execute function public.t07_plant();
  return 'planted';
end $$;
create function pg_temp.unplant() returns text language plpgsql as $$
begin drop trigger t07_plant on metrics.metric_snapshot; return 'removed'; end $$;

select is(concat_ws(' ', pg_temp.plant($$update app.mapping_state set published_run_id = 4002 where link_id = '14a00000-0000-4000-8000-00000000004d';$$),
    pg_temp.refresh_m(), pg_temp.last_run(pg_temp.m()), pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm0'),
    pg_temp.unplant()), 'planted superseded superseded t removed',
  'AC-13: a mapping published during the calculation discards it: superseded, stored rows untouched');
update app.mapping_state set published_run_id = 4002 where link_id = pg_temp.m();
select is(concat_ws(' ', pg_temp.refresh_m(), pg_temp.q('select is_current from metrics.current_run(pg_temp.mb())'),
    pg_temp.q('select mapping_run_id from metrics.metric_run where link_id = pg_temp.m() order by id desc limit 1')), 'ok true 4002',
  'AC-13: the next run uses the new mapping and is the current one');
select is(concat_ws(' ', pg_temp.plant($$update app.replica_state set last_status = 'untrusted' where link_id = '14a00000-0000-4000-8000-00000000004d';$$),
    pg_temp.refresh_m(), pg_temp.last_run(pg_temp.m()), pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm0'),
    pg_temp.q('select is_current from metrics.current_run(pg_temp.mb())'), pg_temp.unplant()), 'planted superseded superseded t true removed',
  'Decision 2: a copy found untrusted during the calculation discards it, so no gate is stored as failed; the earlier run stays current');
select is(concat_ws(' ', pg_temp.plant($$update app.mapping_state set mapped_as_of = '2026-06-01 00:00:00+05:30' where link_id = '14a00000-0000-4000-8000-00000000004d';$$),
    pg_temp.refresh_m(), pg_temp.plant($$update app.mapping_state set mapped_as_of = '2026-05-31 23:59:59+05:30' where link_id = '14a00000-0000-4000-8000-00000000004d';$$),
    pg_temp.refresh_m(), pg_temp.unplant()), 'planted superseded planted ok removed',
  'AC-13: the sync time moving to another IST date also supersedes; moving within the date does not');
insert into kv values ('m1', pg_temp.rows_id(pg_temp.mb()));
select is(concat_ws(' ', pg_temp.plant($$raise exception using errcode = '22012', message = 'secret figure 123';$$), pg_temp.refresh_m(),
    pg_temp.last_run(pg_temp.m()), pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm1'), pg_temp.unplant()),
  'planted failed failed/22012 t removed', 'AC-18: an error gives a failed run with its SQLSTATE only; the previous figures are untouched');
select is(concat_ws(' ', pg_temp.plant($$raise exception using errcode = '57014';$$), pg_temp.refresh_m(),
    pg_temp.last_run(pg_temp.m()), pg_temp.rows_id(pg_temp.mb()) = (select v from kv where k = 'm1'), pg_temp.unplant()),
  'planted failed failed/57014 t removed', 'Decision 3.5: a cancelled statement (57014) is recorded as failed, not lost');
select is(pg_temp.in_variant($$insert into metrics.metric_definition (code, version, label, unit, definition, definition_sha, areas, gates)
      values ('t_no_calc', 1, 'No calculation', 'inr', '{}', repeat('0', 64), '{sales}', '{}')$$,
    $$select concat_ws(' ', pg_temp.refresh_m(), pg_temp.last_run(pg_temp.m()), pg_temp.rows_id(pg_temp.mb()) = (select v from pg_temp.kv where k = 'm1'))$$),
  'failed failed/P0001 t', 'complete or failed: a current definition with no calculation fails the run (P0001) and changes nothing');

-- ============================================================================================================
-- run_refresh on three small companies
-- ============================================================================================================
create function pg_temp.zb(n int) returns uuid language sql immutable as $$ select ('b4b00000-0000-4000-8000-00000000000' || n)::uuid $$;
create function pg_temp.zl(n int) returns uuid language sql immutable as $$ select ('14b00000-0000-4000-8000-00000000000' || n)::uuid $$;
create function pg_temp.mk(n int) returns text language plpgsql as $$
begin
  insert into app.business (id, name, sector, business_type, state_code) values (pg_temp.zb(n), 'Company Z' || n || ' (test)', 'electronics', 'retailer', 'KA');
  insert into app.source_link (id, business_id, source_system, source_company_id, sector)
    values (pg_temp.zl(n), pg_temp.zb(n), 'tally', ('c4b00000-0000-4000-8000-00000000000' || n)::uuid, 'electronics');
  insert into app.source_consent (business_id, source_system, consent_text_version) values (pg_temp.zb(n), 'tally', 'test-v1');
  insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at, last_trusted_at, trusted_as_of)
    values (pg_temp.zl(n), pg_temp.zb(n), 3100, now(), 'trusted', now() - interval '1 hour', now(), now() - interval '1 hour');
  insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status, src_fingerprint,
                                 published_run_id, published_version, published_at, mapped_replica_run_id, mapped_as_of)
    values (pg_temp.zl(n), pg_temp.zb(n), 3100, 4100, now(), 'mapped', '{}', 4100, app.cdm_mapping_version(), now(), 3100, now() - interval '1 hour');
  insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
    select pg_temp.zl(n), pg_temp.zb(n), a, true, null, 0, 4100, now()
      from unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) a;
  insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, voucher_type, base_type,
                           voucher_number, date, party_ledger_name, party_ledger_id, amount, is_cancelled, is_optional, posts_ledgers, moves_stock)
    values (('4b300000-0000-4000-8000-00000000000' || n)::uuid, pg_temp.zb(n), pg_temp.zl(n), 'tally', 'Z-V1', now(), now(), 'Journal', 'Journal',
            'Z-1', current_date - 10, null, null, 100 * n, false, false, true, false);
  return 'z' || n;
end $$;
select is(concat_ws(' ', pg_temp.mk(1), pg_temp.mk(2), pg_temp.mk(3), pg_temp.q('select metrics.run_refresh()'),
    (select string_agg(pg_temp.last_run(pg_temp.zl(n)), ' ' order by n) from generate_series(1, 3) n)), 'z1 z2 z3 ok ok ok ok',
  'run_refresh calculates every due company and returns ok');
select is((select string_agg(c.is_current::text, ' ') from generate_series(1, 3) n cross join lateral metrics.current_run(pg_temp.zb(n)) c)
  || ' ' || (select count(*) from metrics.metric_snapshot where business_id = pg_temp.zb(1) and subject_kind = 'business'
              and as_of_date = ((now() - interval '1 hour') at time zone 'Asia/Kolkata')::date),
  'true true true 35', 'each has a current run and a row for all 35 definitions on its IST sync date');
insert into kv select 'runs', count(*)::text from metrics.metric_run;
select is(pg_temp.q('select metrics.run_refresh()') || ' ' || (pg_temp.q('select count(*) from metrics.metric_run') = (select v from kv where k = 'runs'))
  || ' ' || exists (select from metrics.metric_snapshot where business_id = pg_temp.zb(1) and value is null), 'idle true true',
  'nothing due: idle, no run written, although some figures are rightly empty');

-- All three get a new mapping run; Z1 fails.
create function pg_temp.publish(p_run bigint) returns text language sql as $$
  with u as (update app.mapping_state set published_run_id = p_run where link_id in (pg_temp.zl(1), pg_temp.zl(2), pg_temp.zl(3)) returning 1)
  select 'published ' || count(*) from u $$;
select pg_temp.publish(4101);
insert into kv values ('z1', pg_temp.rows_id(pg_temp.zb(1)));
-- Z1's failure: its journal's date makes a figure differ, so a statement for Z1 writes rows; the trigger looks for Z1's run.
create function pg_temp.plant_z1(p_code text) returns text language sql as $$
  select pg_temp.plant(format($q$ if exists (select from metrics.metric_run r where r.link_id = %L and r.finished_at >= r.started_at
     and r.id = (select max(o.id) from metrics.metric_run o)) then raise exception using errcode = %L; end if; $q$, pg_temp.zl(1), p_code)) $$;
select is(concat_ws(' ', pg_temp.plant_z1('22012'), pg_temp.q('select metrics.run_refresh()'),
    (select string_agg(pg_temp.last_run(pg_temp.zl(n)), ' ' order by n) from generate_series(1, 3) n),
    pg_temp.rows_id(pg_temp.zb(1)) = (select v from kv where k = 'z1')), 'planted partial failed/22012 ok ok t',
  'AC-18: one company fails, the others complete, and its previous figures are untouched');
select is(concat_ws(' ', pg_temp.unplant(), pg_temp.q('select metrics.run_refresh()')), 'removed idle',
  'a failed company is left alone for 5 minutes');
update metrics.metric_run set started_at = started_at - interval '4 minutes 50 seconds', finished_at = finished_at - interval '4 minutes 50 seconds'
 where link_id = pg_temp.zl(1) and status = 'failed';
select is(pg_temp.q('select metrics.run_refresh()'), 'idle', 'still left alone just before 5 minutes');
update metrics.metric_run set started_at = started_at - interval '11 seconds', finished_at = finished_at - interval '11 seconds'
 where link_id = pg_temp.zl(1) and status = 'failed';
select is(pg_temp.q('select metrics.run_refresh()') || ' ' || pg_temp.last_run(pg_temp.zl(1)), 'ok ok', 'retried after 5 minutes');

-- A cancelled company ends the run; oldest first. Z1 is made the oldest.
select pg_temp.publish(4102);
update metrics.metric_run set started_at = started_at - make_interval(hours => case link_id when pg_temp.zl(1) then 3 when pg_temp.zl(3) then 2 else 1 end)
 where link_id in (pg_temp.zl(1), pg_temp.zl(2), pg_temp.zl(3));
select is(concat_ws(' ', pg_temp.plant_z1('57014'), pg_temp.q('select metrics.run_refresh()'), pg_temp.last_run(pg_temp.zl(1)),
    pg_temp.cur(2, 3),
    pg_temp.unplant()), 'planted failed failed/57014 false false removed',
  'Decision 3.5: the oldest company goes first, and after a cancelled one no further company is started');
-- Time limit: each company takes 0.3 s, the limit is 0.2 s: one is done, the rest wait. Z3 is older than Z2.
select is(concat_ws(' ', set_config('aiba.metrics_run_budget_ms', '200', true), pg_temp.plant('perform pg_sleep(0.3);'),
    pg_temp.q('select metrics.run_refresh()'),
    pg_temp.cur(2, 3),
    pg_temp.unplant()), '200 planted partial false true removed', 'Decision 3.5: past the time limit no new company starts; the oldest went first');
select set_config('aiba.metrics_run_budget_ms', '', true);
select is(concat_ws(' ', pg_temp.q('select metrics.run_refresh()'),
    pg_temp.cur(2, 2)), 'ok true', 'the company left out is calculated by the next run');
select matches(pg_get_functiondef('metrics.run_refresh()'::regprocedure), '30000', 'the default time limit is 30 seconds');

-- Nobody starves: Z1-Z3 are due again before every run, and each run has time for one company.
create function pg_temp.next_link(p_map bigint) returns text language sql volatile as $$
  select concat_ws(' ', pg_temp.publish(p_map), pg_temp.q('select metrics.run_refresh()'),
    pg_temp.q('select right(link_id::text, 1) from metrics.metric_run order by id desc limit 1')) $$;
select is(pg_temp.in_variant($$update metrics.metric_run set started_at = started_at - make_interval(hours => case link_id when pg_temp.zl(1) then 9 when pg_temp.zl(2) then 8 else 7 end), finished_at = finished_at - interval '9 hours'
        where link_id in (pg_temp.zl(1), pg_temp.zl(2), pg_temp.zl(3));
      select set_config('aiba.metrics_run_budget_ms', '200', true), pg_temp.plant('perform pg_sleep(0.3);')$$,
    $$select concat_ws(', ', pg_temp.next_link(4120), pg_temp.next_link(4121), pg_temp.next_link(4122))$$),
  'published 3 partial 1, published 3 partial 2, published 3 partial 3', 'the companies left out go first in the next run, before one that is due again');

-- Changes after the due list was read: during Z1's calculation Z2's consent is revoked and Z3's copy turns untrusted.
select is(pg_temp.in_variant($$update metrics.metric_run set started_at = started_at - interval '9 hours', finished_at = finished_at - interval '9 hours' where link_id = pg_temp.zl(1);
      select pg_temp.publish(4130), pg_temp.plant('update app.source_consent set revoked_at = now() where business_id = ''b4b00000-0000-4000-8000-000000000002'' and revoked_at is null;
        update app.replica_state set last_status = ''untrusted'' where link_id = ''14b00000-0000-4000-8000-000000000003'';')$$,
    $$select concat_ws(' ', pg_temp.q('select metrics.run_refresh()'),
      pg_temp.q('select string_agg(right(link_id::text, 1) || status, '','') from metrics.metric_run where mapping_run_id = 4130'))$$),
  'ok 1ok', 'consent, link and health are checked again just before each company');
-- A purge holding the company's rows: its run row cannot be written within the lock limit.
create function public.t07_lock() returns trigger language plpgsql as $$
begin
  if new.link_id = '14b00000-0000-4000-8000-000000000001' then raise exception using errcode = '55P03'; end if;
  return new;
end $$;
select is(pg_temp.in_variant($$update metrics.metric_run set started_at = started_at - interval '9 hours', finished_at = finished_at - interval '9 hours' where link_id = pg_temp.zl(1);
      select pg_temp.publish(4131); create trigger t07_lock before insert on metrics.metric_run for each row execute function public.t07_lock()$$,
    $$select concat_ws(' ', pg_temp.q('select metrics.run_refresh()'), pg_temp.cur(1, 3))$$),
  'ok false true true', 'a company locked by its purge is passed over; the others are calculated');

-- A new definition nobody calculates: failed once, then waits, never a loop.
insert into metrics.metric_definition (code, version, label, unit, definition, definition_sha, areas, gates)
  values ('t_no_calc', 1, 'No calculation', 'inr', '{}', repeat('0', 64), '{sales}', '{}');
update metrics.metric_run set finished_at = finished_at - interval '1 hour', started_at = started_at - interval '1 hour';
select is(concat_ws(' ', pg_temp.q('select metrics.run_refresh()'), pg_temp.last_run(pg_temp.zl(2)), pg_temp.q('select metrics.run_refresh()')),
  'failed failed/P0001 idle', 'a current definition without its row makes a company due; without a calculation it fails and waits instead of looping');
delete from metrics.metric_definition where code = 't_no_calc';
update metrics.metric_run set finished_at = finished_at - interval '1 hour', started_at = started_at - interval '1 hour';

-- Decision 2 and consent.
select pg_temp.publish(4103);
update app.replica_state set last_status = 'untrusted' where link_id = pg_temp.zl(1);
update app.source_consent set revoked_at = now() where business_id = pg_temp.zb(2);
select is(concat_ws(' ', pg_temp.q('select metrics.run_refresh()'),
    pg_temp.cur(1, 3)),
  'ok false false true', 'a company with an untrusted copy, or without consent, is not calculated');
create function pg_temp.held(n int) returns text language sql as $$
  select concat_ws('/', (select count(*) > 0 from metrics.metric_run where link_id = pg_temp.zl(n)),
    (select count(*) > 0 from metrics.metric_snapshot where business_id = pg_temp.zb(n)), (select count(*) > 0 from metrics.data_gate_status where business_id = pg_temp.zb(n))) $$;
select is((pg_temp.q($$select cdm.purge_link('14b00000-0000-4000-8000-000000000002') > 0$$)) || ' ' || pg_temp.held(2) || ' ' || pg_temp.held(3),
  'true f/f/f t/t/t', 'AC-17: the purge removes that company''s runs, figures and gates; another company keeps its own');

-- ---- maintain -------------------------------------------------------------------------------------------------------
-- Z3's runs are all made 40 days old: those holding figures or gates stay, the latest good one stays, the rest go.
insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
  values (pg_temp.zb(3), pg_temp.zl(3), 4104, now(), current_date, 'ok', now()), (pg_temp.zb(3), pg_temp.zl(3), 4105, now(), current_date, 'superseded', now()),
         (pg_temp.zb(3), pg_temp.zl(3), 4106, now(), current_date, 'superseded', now());
update metrics.metric_run set started_at = now() - case mapping_run_id when 4106 then interval '29 days' else interval '40 days' end where link_id = pg_temp.zl(3);
insert into kv values ('z3', pg_temp.rows_id(pg_temp.zb(3)));
insert into kv select 'z3used', count(distinct run_id)::text from (select run_id from metrics.metric_snapshot where business_id = pg_temp.zb(3)
   union all select run_id from metrics.data_gate_status where business_id = pg_temp.zb(3)) u;
select metrics.maintain();
select is((select string_agg(mapping_run_id::text, ' ' order by mapping_run_id) from metrics.metric_run where link_id = pg_temp.zl(3) and mapping_run_id >= 4104)
  || ' ' || ((select count(*)::text from metrics.metric_run where link_id = pg_temp.zl(3) and mapping_run_id < 4104) = (select v from kv where k = 'z3used'))
  || ' ' || (pg_temp.rows_id(pg_temp.zb(3)) = (select v from kv where k = 'z3')), '4104 4106 true true',
  'maintain deletes runs over 30 days old, never one a figure or gate points to, nor the latest good run');

-- ============================================================================================================
-- End to end: step 3's company F through the pull, the mapping and the metrics
-- ============================================================================================================
create function pg_temp.stub(p_sql text) returns text language plpgsql as $$
declare r text; dsn text := (select decrypted_secret from vault.decrypted_secrets where name = 'tally_source_admin_dsn_ci');
begin
  set local role replica_writer;
  select string_agg(t.x, ',') into r from replica_dblink.dblink(dsn, p_sql) t(x text);
  reset role;
  return r;
end $$;
select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0));
insert into app.business (id, name, sector, business_type, state_code) values ('b4b00000-0000-4000-8000-000000000009', 'End to end F (test)', 'electronics', 'retailer', 'KA');
insert into app.source_link (id, business_id, source_system, source_company_id, sector)
  values ('14b00000-0000-4000-8000-000000000009', 'b4b00000-0000-4000-8000-000000000009', 'tally', '5c000000-0000-4000-8000-000000000006', 'electronics');
insert into app.source_consent (business_id, source_system, consent_text_version) values ('b4b00000-0000-4000-8000-000000000009', 'tally', 'test-v1');
select is(concat_ws(' ', pg_temp.stub($$select 'reset' from stub_admin.reset()$$), pg_temp.stub($$select 'loaded' from stub_admin.load_f('base')$$),
    pg_temp.q($$select src_tally.run_pull('test', 'tally_source_dsn_ci') is not null$$), pg_temp.q($$select cdm.run_mapping('test') in ('ok', 'partial')$$),
    pg_temp.q('select metrics.run_refresh()'), pg_temp.last_run('14b00000-0000-4000-8000-000000000009')), 'reset loaded true true ok ok',
  'end to end: company F is pulled, mapped and calculated by the three jobs in order');
-- Tally's own closing balances are the oracle (customers owe where the balance is negative).
select is((select string_agg(s.code || '=' || s.value, ' ' order by s.code) from metrics.metric_snapshot s
            join metrics.current_run('b4b00000-0000-4000-8000-000000000009') c on c.as_of_date = s.as_of_date and c.is_current
           where s.business_id = 'b4b00000-0000-4000-8000-000000000009' and s.subject_kind = 'business'
             and s.code in ('receivables', 'payables', 'cash_bank_balance')),
  (select format('cash_bank_balance=%s payables=%s receivables=%s',
            round(coalesce(-sum(tally_closing_balance) filter (where account_class in ('cash', 'bank', 'bank_od')), 0), 2),
            round(coalesce(sum(tally_closing_balance) filter (where account_class = 'supplier' and tally_closing_balance > 0), 0), 2),
            round(coalesce(-sum(tally_closing_balance) filter (where account_class = 'customer' and tally_closing_balance < 0), 0), 2))
     from cdm.ledger where link_id = '14b00000-0000-4000-8000-000000000009'),
  'end to end: F''s cash and bank, payables and receivables equal Tally''s own closing balances');
select pg_temp.stub($$select 'reset' from stub_admin.reset()$$);
select pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif

select * from finish();
rollback;
