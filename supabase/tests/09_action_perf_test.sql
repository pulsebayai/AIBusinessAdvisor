-- 06a action-rules, plan step 7: speed at Nexa x20 (spec AC-22, local part; thresholds from the spec, never loosened).
--   A large company of 24,000 vouchers (480 copies of Company M, fixtures/metrics/metrics-scale.psql) and a small one
--   (one copy), both sample businesses, calculated by 04a's own refresh_link. M's dates are first moved forward so that
--   its as-of date (31 May 2026) becomes the IST date of a Tally sync one hour ago: the figures are then fresh and
--   current, and the cards can be read. The move is by whole days and keeps every gap between dates.
--   The 12 business figures the rules read are then set to the plan fixture's values (fixtures/actions/plan_seed.psql:
--   all five rules fire), so the plan does the most work it can: five live actions, a driver query for each rule
--   (bills, customers' and suppliers' open bills, items' margin over the compared windows), records and events.
--   AC-22 one business planned (plan_actions, fixed day Mon 2027-01-04) <= 10 s, the small company planned first in
--   the same session (a plan cached for a small company must not serve a large one).
--   AC-22 metrics.actions as the owner: p95 of 200 calls (after 20 warm-ups) < 100 ms.
-- Times are printed with diag(). Runaway guard: statement_timeout 120 s. Hosted dev: skipped (no rows are written; the
-- hosted lag is tests/hosted/actions.hosted.ts).
begin;
select plan(7);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written; hosted lag is actions.hosted.ts', 7);
\else
set local client_min_messages = warning;
set local statement_timeout = '120s';
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0)) \g /dev/null
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/metrics-scale.psql
\ir fixtures/actions/plan_seed.psql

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
-- Large company k as sample, synced an hour ago, calculated by 04a; then the 12 figures the rules read set to the
-- fixture's values and the gates passed. Returns refresh_link's answer.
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
create function pg_temp.timed_plan(p_k text, k int) returns text language plpgsql as $$
declare l uuid := ('14c00000-0000-4000-8000-0000000000' || lpad(k::text, 2, '0'))::uuid; t0 timestamptz := clock_timestamp();
begin
  perform metrics.plan_actions(l, (select max(id) from metrics.metric_run where link_id = l and status = 'ok'), '2027-01-04');
  insert into pg_temp.ms values (p_k, extract(epoch from clock_timestamp() - t0) * 1000);
  return (select string_agg(rule || ':' || state, ' ' order by rule) from metrics.action where link_id = l);
exception when others then
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;

select is(concat_ws(' ', pg_temp.shift_m() >= 0, pg_temp.scale_company(2, 1), pg_temp.scale_company(1, 480), pg_temp.ready(2), pg_temp.ready(1)),
  't large2 large1 ok ok', 'setup: M moved to the sync date; a small and a large company calculated by refresh_link');
select is((select count(*)::int from cdm.voucher where link_id = '14c00000-0000-4000-8000-000000000001'), 24000, 'setup: the large company has 24,000 vouchers');
select is((select string_agg(rule || ':' || state, ' ' order by rule) from metrics.action_answer('b4c00000-0000-4000-8000-000000000001')),
  'supplier_bills:fires overdue_collections:fires unsold_stock:fires margin_fall:fires sales_fall:fires',
  'setup: all five rules fire for the large company (fresh, current, readable figures)');
select is(pg_temp.timed_plan('small', 2) || ' / ' || pg_temp.timed_plan('large', 1),
  'supplier_bills:open overdue_collections:open unsold_stock:open margin_fall:held sales_fall:held / '
  'supplier_bills:open overdue_collections:open unsold_stock:open margin_fall:held sales_fall:held',
  'the small company, then the large one, is planned: three cards open, two held');
select diag('AC-22 plan ms: ' || string_agg(k || ' ' || round(v), ', ' order by k)) from ms;
select diag('large company drivers: ' || coalesce(string_agg(r || ' ' || n, ', ' order by r), 'none'))
  from (select a.rule::text r, count(*) n from metrics.action_driver d join metrics.action a on a.id = d.action_id
         where a.link_id = '14c00000-0000-4000-8000-000000000001' group by a.rule) x;
select cmp_ok((select count(*) from metrics.action_driver d join metrics.action a on a.id = d.action_id
                where a.link_id = '14c00000-0000-4000-8000-000000000001'), '>', 0::bigint,
  'non-vacuity: the large company''s plan worked out "Why?" rows from its 24,000 vouchers');
select cmp_ok((select max(v) from ms where k = 'large'), '<=', 10000::numeric, 'AC-22: a company the size of Nexa x20 is planned within 10 s');

do $$
declare t0 timestamptz;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  if (select count(*) from metrics.actions('b4c00000-0000-4000-8000-000000000001') where figure_status = 'ok') <> 5 then
    raise exception 'the owner cannot read the large company''s five cards';
  end if;
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.actions('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('actions', extract(epoch from clock_timestamp() - t0) * 1000); end if;
  end loop;
  execute 'reset role';
end $$;
select diag('AC-22 actions p95 ms: ' || round(percentile_cont(0.95) within group (order by v)::numeric, 2) || ' over ' || count(*) || ' calls')
  from ms where k = 'actions';
select cmp_ok((select percentile_cont(0.95) within group (order by v) from ms where k = 'actions')::numeric, '<', 100::numeric,
  'AC-22: metrics.actions p95 of 200 calls < 100 ms');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0)) \g /dev/null
\endif
select * from finish();
rollback;
