-- 07 classic-dashboard, plan step 4: speed of metrics.classic_dashboard at Nexa x20 (AC-7; the threshold is never loosened).
-- A company of 24,000 vouchers over two years (480 copies of Company M, fixtures/metrics/metrics-scale.psql) with every date
-- moved so that its last day is today, so nothing is hidden and every part of the function has rows to read.
-- p95 of 200 calls as the owner, after 20 warm-ups, < 50 ms. Times are printed with diag(). Hosted dev: skipped.
begin;
select plan(4);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 4);
\else
set local client_min_messages = warning;
set local statement_timeout = '60s';
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/metrics-scale.psql
select pg_temp.scale_company(1, 480, 2);
\set L '''b4c00000-0000-4000-8000-000000000001'''
select is((select count(*)::int from cdm.voucher where business_id = :L), 24000, 'setup: the company has 24,000 vouchers');
do $$
declare
  r record;
  n int := (now() at time zone 'Asia/Kolkata')::date - date '2026-05-31';
  b uuid := 'b4c00000-0000-4000-8000-000000000001';
begin
  for r in select c.relname as t, string_agg(format('%1$I = %1$I + %2$s', a.attname, n), ', ') as sets
             from pg_attribute a join pg_class c on c.oid = a.attrelid
            where c.oid in ('cdm.voucher'::regclass, 'cdm.voucher_line'::regclass, 'cdm.bill'::regclass, 'cdm.bill_allocation'::regclass,
                            'cdm.stock_movement'::regclass) and a.atttypid = 'date'::regtype and a.attnum > 0 and not a.attisdropped
            group by c.relname loop
    execute format('update cdm.%I set %s where business_id = $1', r.t, r.sets) using b;
    execute format('analyze cdm.%I', r.t);
  end loop;
  -- The books' last sale was 9 days before their last day, so early in a month there would be no sales yet and so no margin.
  -- One sale moves to today: every figure has a value on any day of the month.
  with last_sale as (select distinct on (business_id) id from cdm.voucher where business_id = b and base_type = 'Sales' and posts_ledgers
                      order by business_id, date desc, id),
       v as (update cdm.voucher set date = (now() at time zone 'Asia/Kolkata')::date where id in (select id from last_sale)),
       l as (update cdm.voucher_line set date = (now() at time zone 'Asia/Kolkata')::date where voucher_id in (select id from last_sale))
  update cdm.stock_movement set date = (now() at time zone 'Asia/Kolkata')::date where voucher_id in (select id from last_sale);
  update app.mapping_state set mapped_as_of = now() where business_id = b;
  update app.replica_state set source_last_sync_at = now(), trusted_as_of = now() where business_id = b;
  update app.business set is_sample = true where id = b;
end $$;
select is(metrics.refresh_link('14c00000-0000-4000-8000-000000000001'), 'ok', 'setup: it is calculated as of today');

create temp table ms (v numeric);
create temp table seen (parts text);
grant insert on ms, seen to authenticated;
do $$
declare t0 timestamptz;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  insert into pg_temp.seen select string_agg(part || ' ' || n, ', ' order by part)
    from (select part, count(*) n from metrics.classic_dashboard('b4c00000-0000-4000-8000-000000000001') group by part) x;
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.classic_dashboard('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values (extract(epoch from clock_timestamp() - t0) * 1000); end if;
  end loop;
  execute 'reset role';
end $$;
select is((select parts from seen), 'ageing 6, figure 13, month 6', 'the timed call returns every part of the screen');
select diag('AC-7 p95 ms: ' || round(percentile_cont(0.95) within group (order by v)::numeric, 2)) from ms;
select cmp_ok((select percentile_cont(0.95) within group (order by v) from ms)::numeric, '<', 50::numeric, 'AC-7: classic_dashboard p95 of 200 calls < 50 ms');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif
select * from finish();
rollback;
