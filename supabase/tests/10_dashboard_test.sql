-- 07 classic-dashboard, plan step 3 (M1): metrics.classic_dashboard(business): spec AC-1 to AC-6.
-- Real calculations, not seeded answers: Company M (5 months of books) and a two-year company made from it
-- (fixtures/metrics/metrics-scale.psql) have every date moved so that their last day is today, are calculated by
-- metrics.refresh_link and are then read as the signed-in owner. So nothing is hidden for age, on any day this runs.
-- Moving by a number of days changes which vouchers fall in which month; expected values are therefore read from step 4's
-- own answers (metric_answer, metric_snapshot), whose figures 07_metrics_values_test checks against hand-worked ones.
-- The function is read as text rows, so a missing function fails its named assertion ('ERROR <sqlstate>').
-- Each hiding case changes one thing in a subtransaction and rolls it back.
-- Users (fixture): owner a…01, accountant a…02, sales_staff a…03, no member a…04.
-- Hosted dev (`app.test_target = 'hosted'`): the function's shape and the API-role denials run; the rest writes rows and skips.
begin;
\ir fixtures/provisional_only.psql
select plan(24);

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- p_sql as an API role; p_uid null for a request without a user.
create function pg_temp.as_api(p_role text, p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_strip_nulls(json_build_object('sub', p_uid, 'role', p_role))::text, true);
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;

-- ============================================================================================================
-- Shape and privileges (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid), p.provolatile::text,
      case when p.prosecdef then 'definer' else 'invoker' end, array_to_string(p.proconfig, ' '), p.proowner::regrole::text,
      'acl ' || (select string_agg(distinct case a.grantee when 0 then 'PUBLIC' else a.grantee::regrole::text end, ',')
                   from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.privilege_type = 'EXECUTE'))
    from pg_proc p where p.oid = to_regprocedure('metrics.classic_dashboard(uuid)')$$),
  'p_business_id uuid -> TABLE(part text, item text, status text, reason text, value numeric, comparison_value numeric, comparison_basis text, '
  'as_of_date date, source_as_of timestamp with time zone)|s|definer|jit=off search_path=""|postgres|acl authenticated,postgres',
  'AC-6: classic_dashboard: stable, definer, search_path '''', owner postgres, EXECUTE authenticated only');
select is(concat_ws(' ', pg_temp.as_api('anon', null, $$select count(*)::text from metrics.classic_dashboard('b4a00000-0000-4000-8000-00000000004d')$$),
                         pg_temp.as_api('service_role', null, $$select count(*)::text from metrics.classic_dashboard('b4a00000-0000-4000-8000-00000000004d')$$)),
  'ERROR 42501 ERROR 42501', 'AC-6: anon and service_role may not call it');

select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: the companies are written rows (rolled back)', 22);
\else
set local client_min_messages = warning;
-- As 07_metrics_run_test: the minute job must not calculate these companies meanwhile.
select pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/metrics-scale.psql
select pg_temp.scale_company(2, 2, 2);
do $$
declare
  r record;
  n int := (now() at time zone 'Asia/Kolkata')::date - date '2026-05-31';
  ids uuid[] := array['b4a00000-0000-4000-8000-00000000004d', 'b4c00000-0000-4000-8000-000000000002']::uuid[];
begin
  for r in select c.relname as t, a.attname as col from pg_attribute a join pg_class c on c.oid = a.attrelid
            where c.oid in ('cdm.voucher'::regclass, 'cdm.voucher_line'::regclass, 'cdm.bill'::regclass, 'cdm.bill_allocation'::regclass,
                            'cdm.stock_movement'::regclass) and a.atttypid = 'date'::regtype and a.attnum > 0 and not a.attisdropped loop
    execute format('update cdm.%I set %I = %I + %s where business_id = any ($1)', r.t, r.col, r.col, n) using ids;
  end loop;
  -- The books' last sale was 9 days before their last day, so early in a month there would be no sales yet and so no margin.
  -- One sale moves to today: every figure has a value on any day of the month.
  with last_sale as (select distinct on (business_id) id from cdm.voucher where business_id = any (ids) and base_type = 'Sales' and posts_ledgers
                      order by business_id, date desc, id),
       v as (update cdm.voucher set date = (now() at time zone 'Asia/Kolkata')::date where id in (select id from last_sale)),
       l as (update cdm.voucher_line set date = (now() at time zone 'Asia/Kolkata')::date where voucher_id in (select id from last_sale))
  update cdm.stock_movement set date = (now() at time zone 'Asia/Kolkata')::date where voucher_id in (select id from last_sale);
  update app.mapping_state set mapped_as_of = now() where business_id = any (ids);
  update app.replica_state set source_last_sync_at = now(), trusted_as_of = now() where business_id = any (ids);
  update app.business set is_sample = true where id = any (ids);
  insert into app.membership (business_id, user_id, role)
    select b, u.id::uuid, u.role::app.member_role from unnest(ids) b
     cross join (values ('a0000000-0000-4000-8000-000000000002', 'accountant'), ('a0000000-0000-4000-8000-000000000003', 'sales_staff')) u(id, role)
    on conflict do nothing;
end $$;
select is(metrics.refresh_link('14a00000-0000-4000-8000-00000000004d') || ' ' || metrics.refresh_link('14c00000-0000-4000-8000-000000000002'),
  'ok ok', 'setup: Company M and the two-year company are calculated as of today');

\set M '''b4a00000-0000-4000-8000-00000000004d'''
\set L '''b4c00000-0000-4000-8000-000000000002'''
create temp table got (part text, item text, status text, reason text, value numeric, comparison_value numeric, comparison_basis text,
                       as_of_date date, source_as_of timestamptz);
grant insert on got to authenticated;

-- What p_uid (default: the owner) gets, into got; returns p_check evaluated over it, or 'ERROR <sqlstate>'.
create function pg_temp.dash(p_biz uuid, p_check text, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns text language plpgsql as $$
declare r text;
begin
  delete from pg_temp.got;
  r := pg_temp.as_api('authenticated', p_uid, format('with i as (insert into pg_temp.got select * from metrics.classic_dashboard(%L) returning 1)
                                                      select count(*)::text from i', p_biz));
  if r like 'ERROR%' then return r; end if;
  return pg_temp.q(p_check);
end $$;
-- The same after p_change, which is rolled back.
create function pg_temp.dash_if(p_change text, p_biz uuid, p_check text) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute p_change;
    r := pg_temp.dash(p_biz, p_check);
    raise exception using errcode = 'T0R01';
  exception
    when sqlstate 'T0R01' then null;
    when others then r := format('ERROR in the change: %s %s', sqlstate, sqlerrm);
  end;
  return r;
end $$;
-- Rows per part, rows with a value, and the distinct status/reason pairs of the figures.
create function pg_temp.summary() returns text language sql stable as $$
  select concat_ws(' ', 'figure', count(*) filter (where part = 'figure'), 'valued', count(value) filter (where part = 'figure'),
                   'month', count(*) filter (where part = 'month'), 'ageing', count(*) filter (where part = 'ageing'),
                   (select string_agg(distinct g.status || coalesce('/' || g.reason, ''), ',' order by g.status || coalesce('/' || g.reason, ''))
                      from pg_temp.got g where g.part = 'figure')) from pg_temp.got $$;
-- The four payables figures: status, reason and whether a value is shown.
create function pg_temp.split() returns text language sql stable as $$
  select string_agg(item || ':' || status || coalesce('/' || reason, '') || case when value is null then ' blank' else ' valued' end, ', ' order by item)
    from pg_temp.got where item like 'payables%' $$;

-- ============================================================================================================
-- AC-1, AC-2, AC-5: a business with nothing to hide
-- ============================================================================================================
-- G2 is Company M's own supplier bills, which fail; here they are complete, so that all 13 figures show.
create function pg_temp.g2(p_measures jsonb) returns text language sql as $$
  select format('update metrics.data_gate_status set measures = measures || %L::jsonb where gate = ''G2''', p_measures) $$;
do $$ begin execute pg_temp.g2('{"pct_without_due_date": 10, "pct_untracked_suppliers": 10}'); end $$;

select is(pg_temp.dash(:L, 'select pg_temp.summary()'), 'figure 13 valued 13 month 6 ageing 6 ok',
  'AC-1: every check passed: 13 figures with a value, 6 months, 6 ageing groups');
select is(pg_temp.dash(:L, 'select string_agg(item, '','' order by item) from pg_temp.got where part = ''figure'''),
  'cash_bank_balance,gross_margin_pct_mtd,gross_profit_mtd,money_in_mtd,money_out_mtd,net_purchases_mtd,net_sales_mtd,payables,'
  'payables_due_7d,payables_no_due_date,payables_overdue,receivables,receivables_ageing', 'AC-1: the 13 figures of the screen, each once');
select is(pg_temp.dash(b, format('select count(*) || '' wrong: '' || coalesce(string_agg(g.item, '','') filter (where (g.status, g.reason, g.value, g.comparison_value,
      g.comparison_basis, g.as_of_date, g.source_as_of) is distinct from (a.status, a.reason, a.value, a.comparison_value, a.comparison_basis, a.as_of_date, a.source_as_of)), ''none'')
    from pg_temp.got g left join metrics.metric_answer(%L) a on a.code = g.item where g.part = ''figure''', b)),
  '13 wrong: none', 'AC-1: value, comparison, basis, date and status equal metric_answer: ' || n)
  from (values (:M::uuid, 'Company M'), (:L::uuid, 'the two-year company')) v(b, n);
select is(pg_temp.dash(:L, 'select string_agg(distinct coalesce(comparison_basis, ''none''), '','') from pg_temp.got where part = ''figure'' and item = ''net_sales_mtd'''),
  'last_year', 'AC-1: the two-year company compares sales with last year, so both kinds of comparison are covered');
select is(pg_temp.dash(:M, 'select string_agg(distinct coalesce(comparison_basis, ''none''), '','') from pg_temp.got where part = ''figure'' and item = ''net_sales_mtd'''),
  'prev_3m', 'AC-1: Company M compares sales with its last 3 months');
select is(pg_temp.dash(:L, $$select string_agg(item || '=' || value, ' ' order by item) from pg_temp.got where part = 'ageing'$$),
  (select string_agg(subject_id || '=' || value, ' ' order by subject_id) from metrics.metric_snapshot
    where business_id = :L and code = 'receivables_ageing' and subject_kind = 'bucket' and as_of_date = (now() at time zone 'Asia/Kolkata')::date),
  'AC-1: the ageing groups are step 4''s stored groups for today');
select is(pg_temp.dash(:L, $$select sum(value) || ' late ' || sum(value) filter (where item in ('d1_30', 'd31_60', 'd61_90', 'd90_plus')) from pg_temp.got where part = 'ageing'$$),
  (select max(value) filter (where code = 'receivables_ageing') || ' late ' || max(value) filter (where code = 'overdue_receivables') from metrics.metric_answer(:L)),
  'AC-2: the ageing groups add up to open customer bills, the four late ones to overdue receivables');
-- The last day of each of the 5 months before, then today; values as stored by step 4 for those dates.
select is(pg_temp.dash(:L, $$select string_agg(item || '=' || value || '@' || as_of_date, ' ' order by item) from pg_temp.got where part = 'month'$$),
  (select string_agg(to_char(d, 'YYYY-MM') || '=' || s.value || '@' || d, ' ' order by d)
     from (select case k when 0 then t else (date_trunc('month', t::timestamp) - make_interval(months => k - 1))::date - 1 end as d
             from (select (now() at time zone 'Asia/Kolkata')::date as t) x, generate_series(0, 5) k) m
     join metrics.metric_snapshot s on s.business_id = :L and s.code = 'net_sales_mtd' and s.subject_kind = 'business' and s.as_of_date = m.d),
  'AC-5: months are the stored net sales of the last 5 month-ends and of today');
-- A month counts only if the books had started by its first day, as for every step 4 figure.
select is(pg_temp.dash(:M, $$select string_agg(item, ' ' order by item) || ', blank ' || count(*) filter (where value is null) from pg_temp.got where part = 'month'$$),
  (select string_agg(to_char(m, 'YYYY-MM'), ' ' order by m) || ', blank 0'
     from (select date_trunc('month', (now() at time zone 'Asia/Kolkata')::date::timestamp) - make_interval(months => k) as m from generate_series(0, 5) k) x
    where m::date >= metrics.books_start('14a00000-0000-4000-8000-00000000004d')),
  'AC-5: Company M''s months begin with the first one its books cover in full; an earlier one is left out, not shown as 0');

-- ============================================================================================================
-- AC-4: the payables split
-- ============================================================================================================
-- The health score's cash rating must give the same reason, so the two screens never disagree.
select is(pg_temp.dash_if(pg_temp.g2(m), :L, $$select pg_temp.split() || ' | health score ' || (select reason from metrics.vital_answer('b4c00000-0000-4000-8000-000000000002') where vital = 'cash')$$),
  format('payables:ok valued, payables_due_7d:off/%1$s blank, payables_no_due_date:off/%1$s blank, payables_overdue:off/%1$s blank | health score %1$s', w),
  'AC-4: total payables shows, its split does not: ' || n)
  from (values (1, '{"pct_without_due_date": 10.0001}'::jsonb, 'supplier_due_dates', 'just over 10% of supplier bills without a due date'),
               (2, '{"pct_untracked_suppliers": 10.0001}', 'untracked_suppliers', 'just over 10% owed to untracked suppliers'),
               (3, '{"pct_without_due_date": 50, "pct_untracked_suppliers": 50}', 'untracked_suppliers', 'both: untracked suppliers named first'),
               (4, '{"pct_untracked_suppliers": null}', 'supplier_bills_unknown', 'a missing measure is not taken as fine')) v(o, m, w, n)
 order by o;

select is(pg_temp.dash_if($$update metrics.health_method set is_current = false$$, :L, 'select pg_temp.split()'),
  'payables:ok valued, payables_due_7d:off/supplier_bills_unknown blank, payables_no_due_date:off/supplier_bills_unknown blank, payables_overdue:off/supplier_bills_unknown blank',
  'AC-4: total payables shows, its split does not: no current limits is not taken as fine');

-- ============================================================================================================
-- AC-3: hidden with a reason
-- ============================================================================================================
select is(pg_temp.dash_if($$update app.area_result set passed = false where area = 'sales'$$, :L,
    $$select concat_ws(' ', count(*) filter (where part = 'month'), count(*) filter (where part = 'ageing'),
        (select string_agg(item || ':' || status || case when value is null then ' blank' else ' valued' end, ', ' order by item)
           from pg_temp.got where item in ('net_sales_mtd', 'gross_profit_mtd', 'gross_margin_pct_mtd', 'net_purchases_mtd', 'receivables'))) from pg_temp.got$$),
  '0 6 gross_margin_pct_mtd:being_checked blank, gross_profit_mtd:being_checked blank, net_purchases_mtd:ok valued, net_sales_mtd:being_checked blank, receivables:ok valued',
  'AC-3: sales do not match Tally: sales, profit and all months hidden; purchases, balances and ageing stay');
select is(pg_temp.dash_if($$update metrics.data_gate_status set state = 'fail', reason = 'too_few_due_dates' where gate = 'G1'$$, :L,
    $$select pg_temp.summary() || ' ' || (select concat_ws(':', item, status, reason) from pg_temp.got where item = 'receivables_ageing')$$),
  'figure 13 valued 12 month 6 ageing 0 off/G1_too_few_due_dates,ok receivables_ageing:off:G1_too_few_due_dates', 'AC-3: too few customer due dates: only ageing is hidden');
select is(pg_temp.dash_if(c, :L, 'select pg_temp.summary()'), w, 'AC-3: everything hidden, with one reason and no rupee: ' || n)
  from (values (1, $$update app.mapping_state set mapped_as_of = now() - interval '49 hours'$$, 'figure 13 valued 0 month 0 ageing 0 being_checked/too_old', 'Tally synced 49 hours ago'),
               (2, $$update app.source_consent set revoked_at = now()$$, 'figure 13 valued 0 month 0 ageing 0 no_data/no_consent', 'consent withdrawn'),
               (3, $$update app.business set is_sample = false$$, 'figure 13 valued 0 month 0 ageing 0 not_certified', 'a real company before an accountant certifies')) v(o, c, w, n)
 order by o;

-- ============================================================================================================
-- AC-6: who
-- ============================================================================================================
select is(concat_ws(' ', pg_temp.dash(:L, 'select pg_temp.summary()', 'a0000000-0000-4000-8000-000000000002'),
    '| staff', pg_temp.dash(:L, 'select count(*) from pg_temp.got', 'a0000000-0000-4000-8000-000000000003'),
    '| no member', pg_temp.dash(:L, 'select count(*) from pg_temp.got', 'a0000000-0000-4000-8000-000000000004')),
  'figure 13 valued 13 month 6 ageing 6 ok | staff 0 | no member 0', 'AC-6: the accountant reads all; sales staff and a non-member get no rows');
select pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif

select * from finish();
rollback;
