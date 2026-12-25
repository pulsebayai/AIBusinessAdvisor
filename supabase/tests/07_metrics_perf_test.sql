-- 04a metrics-and-gates, plan step 10: speed at Nexa x20 (AC-16, local part; thresholds from the spec, never loosened).
--   Two large companies of 24,000 vouchers each (480 copies of Company M, fixtures/metrics/metrics-scale.psql) plus M
--   and twenty small ones, in one session, small ones first (a plan cached for a small company must not serve a large one).
--   One of them has 17 months of books, close to the most dates one calculation can need.
--   AC-16 refresh of a large company (as-of date, month-ends, comparison dates, gates) <= 10 s.
--   AC-16 business_metrics and data_checks as the owner: p95 of 200 calls (after 20 warm-ups) < 50 ms.
--   Volume accuracy: every rupee figure of a large company is 480 x M's hand-worked answer.
--   Isolation of work: calculating M reads only a small part of the cdm rows, although 48,000 vouchers of other
--   companies are present (a join without its link filter reads them all).
-- Times are printed with diag(). Runaway guard: statement_timeout 60 s. Hosted dev: skipped (no rows are written).
begin;
select plan(9);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written; hosted lag is metrics.hosted.ts', 9);
\else
set local client_min_messages = warning;
set local statement_timeout = '60s';
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/company-m.answers.psql
\ir fixtures/metrics/metrics-scale.psql
select is(concat_ws(' ', pg_temp.scale_company(1, 480), pg_temp.scale_company(2, 480, 2), (select count(pg_temp.scale_company(k, 1)) from generate_series(4, 23) k)),
  'large1 large2 20', 'setup: two large companies and twenty small');
select is((select count(*)::int from cdm.voucher where link_id = '14c00000-0000-4000-8000-000000000001'), 24000, 'setup: a large company has 24,000 vouchers');

create temp table ms (k text, v numeric);
grant select, insert on ms to authenticated;
create function pg_temp.timed(p_k text, p_link uuid) returns text language plpgsql as $$
declare t0 timestamptz := clock_timestamp(); r text;
begin
  r := metrics.refresh_link(p_link);
  insert into pg_temp.ms values (p_k, extract(epoch from clock_timestamp() - t0) * 1000);
  return r;
end $$;
-- Rows read so far in this transaction, by any scan, from the cdm record tables.
create function pg_temp.rows_read() returns bigint language sql volatile as $$
  select sum(pg_stat_get_xact_tuples_returned(c.oid) + pg_stat_get_xact_tuples_fetched(c.oid))::bigint
    from pg_class c where c.relnamespace = 'cdm'::regnamespace and c.relkind = 'r' $$;
create temp table rr as select pg_temp.rows_read() as n0;
select is(concat_ws(' ', pg_temp.timed('small', '14c00000-0000-4000-8000-000000000004'), pg_temp.timed('small', '14a00000-0000-4000-8000-00000000004d')),
  'ok ok', 'two small companies are calculated first');
select diag('cdm rows read for two small companies: ' || (pg_temp.rows_read() - n0)) from rr;
select cmp_ok((select pg_temp.rows_read() - n0 from rr), '<', (select count(*) from cdm.voucher) / 2,
  'calculating small companies reads fewer rows, over all their dates, than half the vouchers of the large ones');
select is(concat_ws(' ', pg_temp.timed('large, 5 months', '14c00000-0000-4000-8000-000000000001'), pg_temp.timed('large, 17 months', '14c00000-0000-4000-8000-000000000002')),
  'ok ok', 'two large companies are calculated');
select is((select count(distinct as_of_date) || ' dates: ' || count(*) filter (where comparison_basis = 'last_year') || ' last_year, ' || count(*) filter (where comparison_basis = 'prev_3m') || ' prev_3m'
             from metrics.metric_snapshot where business_id = 'b4c00000-0000-4000-8000-000000000002' and code = 'net_sales_90d'), '14 dates: 2 last_year, 9 prev_3m',
  'the second large company needs both kinds of comparison dates for its 14 kept dates');
select diag('AC-16 refresh ms: ' || string_agg(k || ' ' || round(v), ', ' order by k, v)) from ms;
select cmp_ok((select max(v) from ms where k like 'large%'), '<=', 10000::numeric, 'AC-16: a company the size of Nexa x20 is calculated within 10 s');

select is((select count(*) || ' checked, wrong: ' || coalesce(string_agg(format('%s %s', w.code, g.value), ', ') filter (where g.value is distinct from w.value * 480), 'none')
             from pg_temp.company_m_answer w
             join metrics.metric_definition d on d.code = w.code and d.is_current and d.unit = 'inr'
             left join metrics.calc_values('14c00000-0000-4000-8000-000000000001', '2026-05-31') g
                    on g.code = w.code and g.subject_kind = w.subject_kind and g.subject_id = ''
            where w.as_of_date = '2026-05-31' and w.subject_kind = 'business'),
  (select count(*) || ' checked, wrong: none' from metrics.metric_definition where is_current and unit = 'inr'),
  'every rupee figure of a large company is exactly 480 times Company M''s hand-worked answer');

do $$
declare t0 timestamptz;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  if (select count(*) from metrics.business_metrics('b4c00000-0000-4000-8000-000000000001')) <> 35
     or (select count(*) from metrics.data_checks('b4c00000-0000-4000-8000-000000000001')) <> 4 then
    raise exception 'the owner cannot read the large company';
  end if;
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.business_metrics('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('business_metrics', extract(epoch from clock_timestamp() - t0) * 1000); end if;
    t0 := clock_timestamp();
    perform * from metrics.data_checks('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('data_checks', extract(epoch from clock_timestamp() - t0) * 1000); end if;
  end loop;
  execute 'reset role';
end $$;
select diag('AC-16 p95 ms: ' || string_agg(k || ' ' || p, ', ' order by k))
  from (select k, round(percentile_cont(0.95) within group (order by v)::numeric, 2) p from ms where k in ('business_metrics', 'data_checks') group by k) x;
select cmp_ok((select max(p) from (select percentile_cont(0.95) within group (order by v) p from ms
                                    where k in ('business_metrics', 'data_checks') group by k) x)::numeric, '<', 50::numeric,
  'AC-16: business_metrics and data_checks p95 of 200 calls < 50 ms');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif
select * from finish();
rollback;
