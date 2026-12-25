-- 06c All insights, plan step 4 (PR-F database): speed at Nexa x20 (plan-06c.md AC-10: metrics.insights < 100 ms p95
-- server-side; threshold from the plan, never loosened). Same large company and setup as 09_action_perf_test.sql:
--   one company of 24,000 vouchers (480 copies of Company M, fixtures/metrics/metrics-scale.psql), a sample business,
--   calculated by 04a's own refresh_link after M's dates are moved forward by whole days so that its as-of date (31 May
--   2026) becomes the IST date of a Tally sync one hour ago (fresh, current, readable figures).
--   The figures the card rules read are then set to the plan fixture's values (fixtures/actions/plan_seed.psql: all five
--   cards fire), and the four figures only insights read to F1's (spec-insights.md: supplier 72.9512 % against 58.04 %,
--   top 3 customers 40 % against 41 %, purchases and expenses flat), so insights do all their work: metric_answer, the
--   ratings, the cards, and one item that shows.
-- Hand-worked answer (F1): only supplier_share shows; unsold stock belongs to its firing card; the rest is quiet.
-- AC-10: metrics.insights as the owner: p95 of 200 calls (after 20 warm-ups) < 100 ms. metrics.actions is timed beside it
-- for the record (diag only).
-- Times are printed with diag(). Runaway guard: statement_timeout 120 s. Hosted dev: skipped (no rows are written).
begin;
select plan(5);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 5);
\else
set local client_min_messages = warning;
set local statement_timeout = '120s';
set local check_function_bodies = off;
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0)) \g /dev/null
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/metrics-scale.psql
\ir fixtures/actions/plan_seed.psql
insert into pg_temp.act_fig0 values ('top_supplier_share_pct', 72.9512, 58.04, 'prev_3m'), ('top3_customer_share_pct', 40, 41, 'prev_3m'),
  ('net_purchases_90d', 9000000, 9000000, 'prev_3m'), ('expenses_mtd', 100000, 100000, 'prev_3m');

create temp table ms (k text, v numeric) on commit drop;
grant select, insert on ms to authenticated;
create temp table kv (k text primary key, d date, t timestamptz) on commit drop;
insert into kv select 'sync', ((now() - interval '1 hour') at time zone 'Asia/Kolkata')::date, now() - interval '1 hour';

-- Moves Company M's dates forward by whole days so 31 May 2026 becomes the IST date of the sync.
create function pg_temp.shift_m() returns int language plpgsql as $$
declare r record; n int := (select d from pg_temp.kv where k = 'sync') - date '2026-05-31';
begin
  for r in select c.relname, a.attname from pg_attribute a join pg_class c on c.oid = a.attrelid
            where c.relnamespace = 'cdm'::regnamespace and c.relkind = 'r' and a.atttypid = 'date'::regtype and a.attnum > 0 and not a.attisdropped loop
    execute format('update cdm.%I set %I = %I + %s where link_id = %L', r.relname, r.attname, r.attname, n, '14a00000-0000-4000-8000-00000000004d');
  end loop;
  return n;
end $$;
-- Large company k as sample, synced an hour ago, calculated by 04a; then the figures the rules read set to the fixture's
-- values (plus the four above) and the gates passed. Returns refresh_link's answer.
create function pg_temp.ready(k int) returns text language plpgsql as $$
declare b uuid := ('b4c00000-0000-4000-8000-0000000000' || lpad(k::text, 2, '0'))::uuid; l uuid := ('14c00000-0000-4000-8000-0000000000' || lpad(k::text, 2, '0'))::uuid;
  t timestamptz := (select kv.t from pg_temp.kv where kv.k = 'sync'); r text;
begin
  update app.business set is_sample = true where id = b;
  update app.mapping_state set mapped_as_of = t where link_id = l;
  update app.replica_state set source_last_sync_at = t, trusted_as_of = t where link_id = l;
  r := metrics.refresh_link(l);
  update metrics.metric_snapshot s set value = f.value, comparison_value = f.cmp, comparison_basis = f.basis
    from pg_temp.act_fig0 f where s.business_id = b and s.code = f.code and s.subject_kind = 'business'
     and s.as_of_date = (select kv.d from pg_temp.kv where kv.k = 'sync');
  update metrics.data_gate_status set state = 'pass', reason = 'ok',
         measures = case when gate = 'G2' then '{"pct_untracked_suppliers": 0, "pct_without_due_date": 0}'::jsonb else measures end
   where business_id = b;
  return r;
end $$;
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

select is(concat_ws(' ', pg_temp.shift_m() >= 0, pg_temp.scale_company(1, 480), pg_temp.ready(1)),
  't large1 ok', 'setup: M moved to the sync date; a large company calculated by refresh_link');
select is((select count(*)::int from cdm.voucher where link_id = '14c00000-0000-4000-8000-000000000001'), 24000, 'setup: the large company has 24,000 vouchers');
select is(pg_temp.q($q$select string_agg(rule || ':' || state, ' ' order by rule) from metrics.action_answer('b4c00000-0000-4000-8000-000000000001')$q$)
          || ' | ' || pg_temp.q($q$select string_agg(x.rank || ' ' || x.code || ' ' || x.state || coalesce('/' || x.hidden_reason, ''), '; ' order by x.rank)
                                 from metrics.insight_answer('b4c00000-0000-4000-8000-000000000001') x$q$),
  'supplier_bills:fires overdue_collections:fires unsold_stock:fires margin_fall:fires sales_fall:fires | 1 supplier_share shows; 2 customer_share quiet; '
  || '3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'setup (non-vacuity): the large company''s figures are readable, all five cards fire and F1''s answer comes out');

do $$
declare t0 timestamptz; n int;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  select count(*) into n from metrics.insights('b4c00000-0000-4000-8000-000000000001') where state = 'shows';
  if n <> 1 then
    raise exception 'the owner does not read the large company''s one insight (got %)', n;
  end if;
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.insights('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('insights', extract(epoch from clock_timestamp() - t0) * 1000); end if;
  end loop;
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.actions('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('actions', extract(epoch from clock_timestamp() - t0) * 1000); end if;
  end loop;
  execute 'reset role';
exception when others then
  execute 'reset role';
  insert into pg_temp.ms values ('error ' || sqlstate, null);
end $$;
select diag(k || ' p95 ms: ' || coalesce(round(percentile_cont(0.95) within group (order by v)::numeric, 2)::text, '-') || ' (median '
            || coalesce(round(percentile_cont(0.5) within group (order by v)::numeric, 2)::text, '-') || ') over ' || count(*) || ' calls')
  from ms group by k order by k;
select is((select count(*)::int from ms where k = 'insights'), 200, 'AC-10: 200 timed calls of metrics.insights as the owner (no error)');
select cmp_ok((select percentile_cont(0.95) within group (order by v) from ms where k = 'insights')::numeric, '<', 100::numeric,
  'AC-10: metrics.insights p95 of 200 calls < 100 ms at Nexa x20');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0)) \g /dev/null
\endif
select * from finish();
rollback;
