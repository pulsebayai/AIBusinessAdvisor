-- 04b plan step 4 (AC-9, AC-10, AC-14): metrics.data_problems on Company M (fixtures/metrics) and its gate variants.
-- Expected names are hand-worked from the variants: g1_80pct leaves Bharat and Deepa with one undated bill each;
-- g1_untracked_over_10pct makes Eshan (11,714 of 117,130) the only untracked customer.
-- M's Tally time is 31 May 2026, so app.area_status' default clock is moved to that evening, in this transaction only.
-- Speed: the worst case is a company of 24,000 vouchers with both lists due. Hosted dev: skipped (no rows are written).
begin;
select plan(19);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 19);
\else
set local client_min_messages = warning;
set local statement_timeout = '60s';
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/company-m.answers.psql
\ir fixtures/metrics/company-m.variants.psql
\ir fixtures/metrics/metrics-scale.psql
do $$ begin
  execute replace(pg_get_functiondef('app.area_status(uuid,timestamptz)'::regprocedure), 'DEFAULT now()', 'DEFAULT ''2026-05-31 20:00+05:30''::timestamptz');
end $$;
insert into auth.users (id, email) select ('a9c00000-0000-4000-8000-00000000000' || n)::uuid, 't09p-' || n || '@nexa.test' from generate_series(1, 3) n;
insert into app.membership (business_id, user_id, role) values
  ('b4a00000-0000-4000-8000-00000000004d', 'a9c00000-0000-4000-8000-000000000001', 'accountant'),
  ('b4a00000-0000-4000-8000-00000000004d', 'a9c00000-0000-4000-8000-000000000002', 'sales_staff');

create function pg_temp.seen(p_user text default 'a0000000-0000-4000-8000-000000000001', p_business uuid default 'b4a00000-0000-4000-8000-00000000004d')
returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(concat_ws('/', p.problem, p.subject_name, coalesce(p.affected::text, '-'), p.total), ' ' order by p.o) into r
    from metrics.data_problems(p_business) with ordinality p(problem, subject_name, affected, total, o);
  reset role;
  return coalesce(r, 'none');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
-- One variant (or change) in its own subtransaction: apply, calculate, read.
create function pg_temp.with(p_variant text, p_sql text default null, p_user text default 'a0000000-0000-4000-8000-000000000001') returns text language plpgsql as $$
declare r text;
begin
  begin
    if p_variant is not null then execute (select change_sql from pg_temp.company_m_variant where name = p_variant); end if;
    if p_sql is not null then execute p_sql; end if;
    r := metrics.refresh_link('14a00000-0000-4000-8000-00000000004d') || ' ' || pg_temp.seen(p_user);
    raise exception using errcode = 'T0001';
  exception when sqlstate 'T0001' then null; end;
  return r;
end $$;

select is(pg_temp.with(null), 'ok none', 'the check passes: no list, although one bill in ten has no due date');
select is(pg_temp.with('g1_80pct'), 'ok no_credit_period/Bharat Retail (M)/1/2 no_credit_period/Deepa Traders (M)/1/2', 'AC-9: under 90% dated: the two customers behind it, and no one else');
select is(pg_temp.with('g1_untracked_at_10pct'), 'ok none', 'AC-9: untracked customers owe exactly 10%: no list');
select is(pg_temp.with('g1_untracked_over_10pct'), 'ok no_bill_tracking/Eshan Shop (M)/-/1', 'AC-9: just over 10%: the untracked customer, without the amount');
select is(pg_temp.with('g1_bills_not_usable'), 'ok none', 'bills not usable: no list from unproven bills');
select is(pg_temp.with('g1_untracked_over_10pct', $$update cdm.bill set credit_days = null, due_date = null, due_date_origin = 'none' where link_id = '14a00000-0000-4000-8000-00000000004d'$$) ~ 'no_credit_period/.* no_bill_tracking/', true,
  'both problems can show together');
select is((select count(*)::int || ' ' || split_part(max(x), '/', 4) from regexp_split_to_table(pg_temp.with('g1_untracked_over_10pct', $$
    insert into cdm.ledger select (jsonb_populate_record(l, jsonb_build_object('id', gen_random_uuid(), 'source_record_id', 'M-EXTRA-' || n, 'name', 'Extra ' || lpad(n::text, 2, '0'),
           'opening_balance', -100000 - n, 'is_bill_wise', false))).* from cdm.ledger l cross join generate_series(1, 14) n where l.name = 'Eshan Shop (M)'$$), ' (?=no_)') x where x like 'no_bill%'),
  '10 15', 'at most 10 names, with the full count');
select is(pg_temp.with('g1_untracked_over_10pct', $$
    insert into cdm.ledger select (jsonb_populate_record(l, jsonb_build_object('id', gen_random_uuid(), 'source_record_id', 'M-EXTRA-' || n, 'name', 'Extra ' || n,
           'opening_balance', -100000 - n, 'is_bill_wise', false))).* from cdm.ledger l cross join generate_series(1, 2) n where l.name = 'Eshan Shop (M)'$$),
  'ok no_bill_tracking/Extra 2/-/3 no_bill_tracking/Extra 1/-/3 no_bill_tracking/Eshan Shop (M)/-/3', 'the highest balance comes first');

-- What stands behind a failed check
create function pg_temp.fail(p_area text, p_code text) returns text language sql as $$
  select format($f$insert into cdm.mapping_run (id, trigger, status) overriding system value
      select m.published_run_id, 'test', 'ok' from app.mapping_state m where m.link_id = '14a00000-0000-4000-8000-00000000004d' on conflict do nothing;
    insert into cdm.area_check (run_id, link_id, business_id, area, check_code, formula_version, passed, checked_count, failed_count)
    select m.published_run_id, m.link_id, 'b4a00000-0000-4000-8000-00000000004d', %1$L, %2$L, 't', false, 9, 3 from app.mapping_state m
     where m.link_id = '14a00000-0000-4000-8000-00000000004d'$f$, p_area, p_code) $$;
select is(pg_temp.with(null, pg_temp.fail('bills', 'B2')), 'ok opening_bills/3/3', 'a failed opening-bill check is named');
select is(pg_temp.with(null, pg_temp.fail('stock', 'S4')), 'ok stock_method/3/3', 'a costing method we do not support is named');
select is(pg_temp.with(null, pg_temp.fail('sales', 'L1')), 'ok none', 'any other failed check adds nothing: the app says that we look into it');

-- Who sees names, and when nobody does (AC-10)
select is(pg_temp.with('g1_80pct', null, 'a9c00000-0000-4000-8000-000000000001') like '%Bharat%', true, 'the accountant sees the names');
select is(pg_temp.with('g1_80pct', null, 'a9c00000-0000-4000-8000-000000000002'), 'ok none', 'AC-10: sales staff see none');
select is(pg_temp.with('g1_80pct', null, 'a9c00000-0000-4000-8000-000000000003'), 'ok none', 'AC-10: someone who is not a member sees none');
create function pg_temp.after(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute (select change_sql from pg_temp.company_m_variant where name = 'g1_80pct');
    perform metrics.refresh_link('14a00000-0000-4000-8000-00000000004d');
    execute p_sql;
    r := pg_temp.seen();
    raise exception using errcode = 'T0001';
  exception when sqlstate 'T0001' then null; end;
  return r;
end $$;
select is(pg_temp.after($$update app.source_consent set revoked_at = clock_timestamp() where business_id = 'b4a00000-0000-4000-8000-00000000004d'$$), 'none', 'no consent: nothing, at once');
select is(pg_temp.after($$update app.replica_state set last_status = 'untrusted' where link_id = '14a00000-0000-4000-8000-00000000004d'$$), 'none', 'an untrusted copy: nothing');

-- Speed (AC-14)
select is(pg_temp.scale_company(1, 480), 'large1', 'setup: a company of 24,000 vouchers');
update cdm.bill set credit_days = null, due_date = null, due_date_origin = 'none' where link_id = '14c00000-0000-4000-8000-000000000001';
update cdm.ledger set is_bill_wise = false, opening_balance = -90000000 where link_id = '14c00000-0000-4000-8000-000000000001' and name like 'Eshan%';
do $$ begin perform metrics.refresh_link('14c00000-0000-4000-8000-000000000001'); end $$;
create temp table ms (k text, v numeric);
grant select, insert on ms to authenticated;
do $$
declare t0 timestamptz;
begin
  perform set_config('request.jwt.claims', '{"sub": "a0000000-0000-4000-8000-000000000001", "role": "authenticated"}', true);
  execute 'set local role authenticated';
  for i in 1..220 loop
    t0 := clock_timestamp();
    perform * from metrics.data_problems('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('data_problems', extract(epoch from clock_timestamp() - t0) * 1000); end if;
    t0 := clock_timestamp();
    perform * from metrics.data_connection('b4c00000-0000-4000-8000-000000000001');
    if i > 20 then insert into pg_temp.ms values ('data_connection', extract(epoch from clock_timestamp() - t0) * 1000); end if;
  end loop;
  execute 'reset role';
end $$;
select is(pg_temp.seen(p_business => 'b4c00000-0000-4000-8000-000000000001') ~ 'no_credit_period.*no_bill_tracking', true, 'non-vacuity: both lists are due for the large company');
select diag('AC-14 p95 ms: ' || string_agg(k || ' ' || p, ', ' order by k)) from (select k, round(percentile_cont(0.95) within group (order by v)::numeric, 2) p from ms group by k) x;
select cmp_ok((select max(p) from (select percentile_cont(0.95) within group (order by v) p from ms group by k) x)::numeric, '<', 50::numeric, 'AC-14: both reads answer within 50 ms p95');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif
select * from finish();
rollback;
