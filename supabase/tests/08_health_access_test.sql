-- 05a health-score, plan step 4 (reading and hiding): spec AC-7 to AC-10, AC-12, AC-14; the exact SQL is
-- design/m1-health_rules.sql. Ratings are worked out at each read through metrics.metric_answer (04a), so every
-- hiding rule there must also hide the rating, and nothing else may.
-- Oracle: business H (fixtures/health/business-h.psql), hand-set figures at D (today) and at ME (the last month-end),
-- with the hand-worked ratings in its header: cash Watch (close_to_bills, 15), margin Healthy (25), collections Watch
-- (overdue_share, 15), stock Healthy (25) -> 80, healthy, 4 rated; at ME 5 + 25 + 25 + 15 = 70.
-- Cases (pg_temp.h_seed): 1 distributor, sample (most tests change it inside pg_temp.in_variant, which rolls the
-- change back); 2 retailer, sample; 3 distributor, not a sample (certification). Owner a…01 on all; case 1 also has
-- accountant a…02 and sales_staff a…03; a…04 is a member of nothing.
-- Reads go through the app path, metrics.health_vitals / health_score / health_ranges as the owner (JWT claims +
-- role authenticated), unless a test says otherwise.
-- pg_temp.vit(n): '<vital>:<status>/<reason>/<rating>/<points>/<test>/<basis>/<n>k/<as_of_date set|NULL>' for the 4
--   vitals in the order cash, margin, collections, stock ('<n>k' = number of keys in figures; 0k = '{}').
-- pg_temp.sc(n): '<score>|<band>|<rated>|<needed>|<method_version>|<previous_score>|<previous_date: ME|NULL|date>'.
-- pg_temp.exp(cash, margin, collections, stock): H's base answer with some vitals replaced; '<status>/<reason>' alone
--   means "no rating, no points, no test, no basis, no figures, no date" (AC-7).
-- Helpers return 'ERROR <sqlstate>' instead of raising, so a missing object fails its own named assertion.
-- Hosted dev (`app.test_target = 'hosted'`): structure, privileges, API-role denials and the seeded ranges run there;
-- every case that writes rows skips with the reason.
begin;
\ir fixtures/provisional_only.psql
select plan(82);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.as_role(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.as_anon(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  set local role anon;
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;
-- Run p_sql, then p_check, and undo both (a subtransaction rolled back by a private error code).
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
create function pg_temp.privs(p_role text, p_rel text) returns text language sql stable as $$
  select case when to_regclass(p_rel) is null then 'missing' else
    coalesce((select string_agg(p, ',' order by o) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                                                      'REFERENCES', 'TRIGGER']) with ordinality u(p, o)
               where has_table_privilege(p_role, to_regclass(p_rel), p)), '-') end $$;
-- One function's shape, as 07_metrics_access_test.
create function pg_temp.fn(p_sig text) returns text language sql as $$
  select pg_temp.q(format($q$select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid),
      p.provolatile::text,
      case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end,
      p.proowner::regrole::text,
      case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                         where a.grantee = 0 and a.privilege_type = 'EXECUTE') then 'PUBLIC' else 'no PUBLIC' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'),
      'acl ' || coalesce((select string_agg(distinct a.grantee::regrole::text, ',') from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                           where a.privilege_type = 'EXECUTE' and a.grantee <> 0), 'none'))
    from pg_proc p where p.oid = to_regprocedure(%L)$q$, p_sig)) $$;

\ir fixtures/health/business-h.psql

create function pg_temp.owner() returns uuid language sql immutable as $$ select 'a0000000-0000-4000-8000-000000000001'::uuid $$;
create function pg_temp.vit(p_n int, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns text language sql as $$
  select pg_temp.as_user(p_uid, format($f$select string_agg(vital || ':' || status || '/' || coalesce(reason, 'NULL') || '/' || coalesce(rating, 'NULL')
      || '/' || coalesce(points::text, 'NULL') || '/' || coalesce(test, 'NULL') || '/' || coalesce(comparison_basis, 'NULL') || '/'
      || (select count(*) from jsonb_object_keys(figures)) || 'k/' || case when as_of_date is null then 'NULL' else 'set' end,
      ' ' order by array_position(array['cash', 'margin', 'collections', 'stock'], vital))
    from metrics.health_vitals(%L)$f$, pg_temp.h_biz(p_n))) $$;
create function pg_temp.sc(p_n int, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns text language sql as $$
  select pg_temp.as_user(p_uid, format($f$select concat_ws('|', coalesce(score::text, 'NULL'), coalesce(band, 'NULL'), coalesce(rated::text, 'NULL'),
      coalesce(needed::text, 'NULL'), coalesce(method_version::text, 'NULL'), coalesce(previous_score::text, 'NULL'),
      case when previous_date is null then 'NULL' when previous_date = %L then 'ME' else previous_date::text end)
    from metrics.health_score(%L)$f$, pg_temp.h_me(), pg_temp.h_biz(p_n))) $$;
create function pg_temp.vs(p_n int) returns text language sql as $$ select pg_temp.vit(p_n) || ' # ' || pg_temp.sc(p_n) $$;
create function pg_temp.seg(p_tail text) returns text language sql immutable as $$
  select case when length(p_tail) - length(replace(p_tail, '/', '')) = 1 then p_tail || '/NULL/NULL/NULL/NULL/0k/NULL' else p_tail end $$;
create function pg_temp.exp(c text default null, m text default null, co text default null, s text default null) returns text
language sql immutable as $$
  select concat_ws(' ', 'cash:' || pg_temp.seg(coalesce(c, 'rated/NULL/watch/15/close_to_bills/none/5k/set')),
                        'margin:' || pg_temp.seg(coalesce(m, 'rated/NULL/healthy/25/none/last_year/1k/set')),
                        'collections:' || pg_temp.seg(coalesce(co, 'rated/NULL/watch/15/overdue_share/prev_3m/3k/set')),
                        'stock:' || pg_temp.seg(coalesce(s, 'rated/NULL/healthy/25/none/prev_3m/3k/set'))) $$;
-- SQL fragments for case 1.
create function pg_temp.b1() returns text language sql immutable as $$ select quote_literal(pg_temp.h_biz(1)) $$;
create function pg_temp.l1() returns text language sql immutable as $$ select quote_literal(pg_temp.h_lnk(1)) $$;
create function pg_temp.at_d(p_code text) returns text language sql stable as $$
  select format('business_id = %s and code = %L and as_of_date = %L and subject_kind = ''business''', pg_temp.b1(), p_code, pg_temp.h_day()) $$;
create function pg_temp.at_me(p_code text) returns text language sql stable as $$
  select format('business_id = %s and code = %L and as_of_date = %L and subject_kind = ''business''', pg_temp.b1(), p_code, pg_temp.h_me()) $$;

-- ============================================================================================================
-- Structure and privileges (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select relrowsecurity::text from pg_class where oid = to_regclass('metrics.' || t)), 'missing'),
                       ' ' order by t) from unnest(array['benchmark_range', 'health_certification', 'health_method', 'health_snapshot']) t$$),
  'benchmark_range:true health_certification:true health_method:true health_snapshot:true',
  'the four new tables exist with row level security on');
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select string_agg(format('%s %s %s %s %s', policyname, cmd, roles::text, qual, with_check), ';' order by policyname)
                                                               from pg_policies where schemaname = 'metrics' and tablename = t), 'none'), ' | ' order by t)
                       from unnest(array['benchmark_range', 'health_certification', 'health_method', 'health_snapshot']) t$$),
  (select string_agg(t || ':metrics_job_all ALL {metrics_job} true true', ' | ' order by t)
     from unnest(array['benchmark_range', 'health_certification', 'health_method', 'health_snapshot']) t),
  'each new table has exactly one policy, metrics_job_all (ALL, to metrics_job, using/check true)');
select is(pg_temp.q($$select string_agg(t || ' ' || r || ':' || pg_temp.privs(r, 'metrics.' || t), ', ' order by t, o)
                       from unnest(array['benchmark_range', 'health_certification', 'health_method', 'health_snapshot']) t
                      cross join unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) with ordinality u(r, o)$$),
  (select string_agg(t || ' ' || r || ':-', ', ' order by t, o)
     from unnest(array['benchmark_range', 'health_certification', 'health_method', 'health_snapshot']) t
    cross join unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) with ordinality u(r, o)),
  'AC-12: anon, authenticated, service_role and authenticator hold no privilege on any of the four new tables');
select is(pg_temp.q($$select string_agg(t || ':' || pg_temp.privs('metrics_job', 'metrics.' || t), ' ' order by t)
                       from unnest(array['benchmark_range', 'health_certification', 'health_method', 'health_snapshot']) t$$),
  'benchmark_range:SELECT health_certification:SELECT health_method:SELECT health_snapshot:SELECT,INSERT,UPDATE,DELETE',
  'metrics_job reads methods, certifications and ranges, and writes only the record (no TRUNCATE)');
select is(pg_temp.q($$select string_agg(f, '; ' order by f collate "C") from (select format('%s(%s)>%s:%s', c.conrelid::regclass,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n), c.confrelid::regclass, c.confdeltype) f
                     from pg_constraint c where c.contype = 'f'
                      and c.conrelid in ('metrics.health_snapshot'::regclass, 'metrics.health_certification'::regclass,
                                         'metrics.health_method'::regclass, 'metrics.benchmark_range'::regclass)) s$$),
  'metrics.health_certification(version)>metrics.health_method:a; metrics.health_snapshot(business_id)>app.business:c; '
  'metrics.health_snapshot(link_id)>app.mapping_state:c; metrics.health_snapshot(method_version)>metrics.health_method:a',
  'AC-13: foreign keys: the record cascades from app.mapping_state (step 3''s purge) and app.business; it and certifications refer to the method');
select is(pg_temp.q($$select pg_get_constraintdef(c.oid) from pg_constraint c where c.conrelid = 'metrics.health_snapshot'::regclass and c.contype = 'p'$$),
  'PRIMARY KEY (business_id, as_of_date, vital, method_version)', 'AC-11: one record row per business, as-of date, vital and method version');

-- Functions: owner, definer/invoker, search_path, who may execute.
select is(pg_temp.fn('metrics.rate_vitals(jsonb,jsonb)'),
  'p_def jsonb, p_fig jsonb -> TABLE(vital metrics.health_vital, rating metrics.health_rating, test text)|i|invoker|sp ok|postgres|no PUBLIC|api none|acl postgres',
  'rate_vitals: immutable, invoker, search_path '''', owner postgres, no API role, no PUBLIC');
select is(pg_temp.fn('metrics.score_vitals(jsonb,metrics.health_rating[])'),
  'p_def jsonb, p_ratings metrics.health_rating[] -> TABLE(score integer, band text, rated integer)|i|invoker|sp ok|postgres|no PUBLIC|api none|acl postgres',
  'score_vitals: immutable, invoker, search_path '''', owner postgres, no API role, no PUBLIC');
select is(pg_temp.fn('metrics.vital_answer(uuid)'),
  'p_business_id uuid -> TABLE(vital metrics.health_vital, status text, reason text, rating metrics.health_rating, points integer, test text, '
  'comparison_basis text, figures jsonb, method_version integer, certification text, as_of_date date, source_as_of timestamp with time zone)'
  '|s|definer|sp ok|postgres|no PUBLIC|api none|acl metrics_job,postgres',
  'AC-12: vital_answer (internal): stable, definer, search_path '''', owner postgres, EXECUTE metrics_job only');
select is(pg_temp.fn('metrics.health_vitals(uuid)'),
  'p_business_id uuid -> TABLE(vital text, status text, reason text, rating text, points integer, test text, comparison_basis text, figures jsonb, '
  'method_version integer, certification text, as_of_date date, source_as_of timestamp with time zone)'
  '|s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'health_vitals: stable, definer, search_path '''', owner postgres, EXECUTE authenticated only (not anon, service_role)');
select is(pg_temp.fn('metrics.health_score(uuid)'),
  'p_business_id uuid -> TABLE(score integer, band text, rated integer, needed integer, method_version integer, previous_score integer, previous_date date)'
  '|s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'health_score: stable, definer, search_path '''', owner postgres, EXECUTE authenticated only (not anon, service_role)');
select is(pg_temp.fn('metrics.health_ranges(uuid)'),
  'p_business_id uuid -> TABLE(vital text, low numeric, high numeric, unit text, source text, source_period text, confidence text, basis_note text)'
  '|s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-14: health_ranges: stable, definer, search_path '''', owner postgres, EXECUTE authenticated only (not anon, service_role)');
select is(pg_temp.fn('metrics.record_health()'),
  ' -> integer|v|definer|sp ok|metrics_job|no PUBLIC|api none|acl metrics_job,postgres',
  'AC-12: record_health: volatile, definer, search_path '''', owner metrics_job, EXECUTE postgres (pg_cron) and owner only');

-- AC-12 in practice, no rows needed: API roles reach no new table and no internal function.
select is(concat_ws(' ',
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.health_snapshot$$),
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.health_method$$),
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.health_certification$$),
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.benchmark_range$$),
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.vital_answer('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.rate_vitals('{}', '{}')$$),
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.score_vitals('{}', '{}')$$),
    pg_temp.as_user(pg_temp.owner(), $$select metrics.record_health()::text$$),
    pg_temp.as_anon($$select count(*)::text from metrics.health_snapshot$$),
    pg_temp.as_anon($$select count(*)::text from metrics.vital_answer('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.health_snapshot$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.benchmark_range$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.vital_answer('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select metrics.record_health()::text$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-12: authenticated, anon and service_role cannot read the new tables or call vital_answer, rate_vitals, score_vitals, record_health: 42501');
select is(concat_ws(' ',
    pg_temp.as_anon($$select count(*)::text from metrics.health_vitals('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_anon($$select count(*)::text from metrics.health_score('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_anon($$select count(*)::text from metrics.health_ranges('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.health_vitals('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.health_score('b8a00000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.health_ranges('b8a00000-0000-4000-8000-000000000001')$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-12: anon and service_role cannot execute health_vitals, health_score or health_ranges (42501)');

-- AC-14: no function that rates reads the sector ranges (only health_ranges does).
select is(pg_temp.q($$select coalesce(string_agg(p.proname, ',' order by p.proname) filter (where pg_get_functiondef(p.oid) ~ 'benchmark_range'), 'none')
                            || ' of ' || count(*) from pg_proc p
                      where p.pronamespace = 'metrics'::regnamespace
                        and p.proname in ('rate_vitals', 'score_vitals', 'vital_answer', 'health_vitals', 'health_score', 'record_health')$$),
  'none of 6', 'AC-14: rate_vitals, score_vitals, vital_answer, health_vitals, health_score and record_health never read benchmark_range');

-- AC-14 seed: the six electronics ranges of spec §Sector ranges (read-only, also on hosted).
select is(pg_temp.q($$select string_agg(format('%s/%s/%s:%s-%s %s %s', vital, sector, business_type, low, high, unit, confidence), ', '
                                         order by business_type, vital)
                       from metrics.benchmark_range$$),
  'margin/electronics/distributor:3-6 percent likely, collections/electronics/distributor:38-53 days likely, '
  'stock/electronics/distributor:22-62 days likely, margin/electronics/retailer:14-17 percent likely, '
  'collections/electronics/retailer:0-9 days likely, stock/electronics/retailer:65-135 days likely',
  'AC-14 seed: exactly the six ranges of the spec (margin %, collections and stock days), all likely; none for cash or distributor_retailer');
select is(pg_temp.q($$select count(*) filter (where btrim(source) <> '' and btrim(source_period) <> '' and btrim(basis_note) <> '' and low <= high)
                            || '/' || count(*) from metrics.benchmark_range$$),
  '6/6', 'AC-14 seed: every range has a source, a period and a basis note, and low <= high');

-- ============================================================================================================
-- Setup (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.h_seed(1), pg_temp.h_seed(2, '{retailer}'), pg_temp.h_seed(3, '{not_sample}'),
    pg_temp.q($$insert into app.membership (business_id, user_id, role) values
      ('b8a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'accountant'),
      ('b8a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003', 'sales_staff') returning 'ok'$$)),
  'ok ok ok ok', 'setup: cases 1-3 of business H; case 1 also has accountant a…02 and sales_staff a…03') end;

-- ============================================================================================================
-- Base answer (case 1): every figure ok
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.vs(1), pg_temp.exp() || ' # 80|healthy|4|3|1|70|ME',
     'base: cash Watch, margin Healthy, collections Watch, stock Healthy; 80 healthy over 4; 70 at the last month-end (header of business-h)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.as_user(pg_temp.owner(), format($f$select string_agg(concat_ws('|', vital, method_version, certification, as_of_date = %L,
              source_as_of = (select mapped_as_of from app.mapping_state where link_id = %L)), ' ' order by vital)
            from metrics.health_vitals(%L)$f$, pg_temp.h_day(), pg_temp.h_lnk(1), pg_temp.h_biz(1))),
     'cash|1|provisional|t|t collections|1|provisional|t|t margin|1|provisional|t|t stock|1|provisional|t|t',
     'base: each vital names method version 1, its certification (provisional), the as-of date D and the Tally sync time') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.as_user(pg_temp.owner(), format($f$select string_agg(vital || ':' || (figures = case vital
      when 'cash' then '{"cash_bank_balance": {"value": 90000, "cmp": 85000, "basis": "prev_3m", "version": 1},
                         "payables_overdue": {"value": 60000, "cmp": 50000, "basis": "prev_3m", "version": 1},
                         "payables_due_7d": {"value": 40000, "cmp": 30000, "basis": "prev_3m", "version": 1},
                         "payables_unmatched": {"value": 20000, "cmp": 0, "basis": "prev_3m", "version": 1},
                         "supplier_checks": {"supplier_bills": 20, "without_due_date": 1, "pct_without_due_date": 5, "pct_untracked_suppliers": 2}}'::jsonb
      when 'margin' then '{"gross_margin_pct_90d": {"value": 21, "cmp": 20, "basis": "last_year", "version": 1}}'::jsonb
      when 'collections' then '{"debtor_days": {"value": 45, "cmp": 40, "basis": "prev_3m", "version": 1},
                                "overdue_receivables": {"value": 30000, "cmp": 20000, "basis": "prev_3m", "version": 1},
                                "receivables_ageing": {"value": 100000, "cmp": 90000, "basis": "prev_3m", "version": 1}}'::jsonb
      else '{"stock_days": {"value": 60, "cmp": 50, "basis": "prev_3m", "version": 1},
             "stock_value": {"value": 200000, "cmp": 190000, "basis": "prev_3m", "version": 1},
             "stock_unsold_90d": {"value": 10000, "cmp": 9000, "basis": "prev_3m", "version": 1}}'::jsonb end)::text, ' ' order by vital)
            from metrics.health_vitals(%L)$f$, pg_temp.h_biz(1))),
     'cash:true collections:true margin:true stock:true',
     'base: each rated vital carries exactly the figures it used (value, comparison, basis, definition version); cash also the supplier measures') end;

-- ============================================================================================================
-- AC-7: each figure hidden in turn (value null -> no_value; row missing -> pending; its certification gone ->
-- not_certified). Only the vital that needs it loses its rating, points and figures; the other three are unchanged.
-- Score: one vital out leaves 3 rated. Points of the other three over 75, and the previous score over the same three
-- at ME (cash A5, margin H25, collections H25, stock W15):
--   cash out:        25 + 15 + 25 = 65 -> 87 healthy; ME 25 + 25 + 15 = 65 -> 87
--   margin out:      15 + 15 + 25 = 55 -> 73 fair;    ME 5 + 25 + 15 = 45 -> 60
--   collections out: 15 + 25 + 25 = 65 -> 87 healthy; ME 5 + 25 + 15 = 45 -> 60
--   stock out:       15 + 25 + 15 = 55 -> 73 fair;    ME 5 + 25 + 25 = 55 -> 73
-- ============================================================================================================
create function pg_temp.hide3(p_code text) returns text language sql as $$
  select concat_ws(' | ',
    'no_value: ' || pg_temp.in_variant(format('update metrics.metric_snapshot set value = null, comparison_value = null, comparison_basis = ''none'' where %s', pg_temp.at_d(p_code)),
                                       'select pg_temp.vs(1)'),
    'pending: ' || pg_temp.in_variant(format('delete from metrics.metric_snapshot where %s', pg_temp.at_d(p_code)), 'select pg_temp.vs(1)'),
    'not_certified: ' || pg_temp.in_variant(format('delete from metrics.metric_certification where code = %L and version = 1', p_code), 'select pg_temp.vs(1)')) $$;
create function pg_temp.want3(p_vital text, p_score text) returns text language sql immutable as $$
  select concat_ws(' | ',
    'no_value: ' || pg_temp.exp(c => case when p_vital = 'cash' then 'not_enough_data/no_value' end, m => case when p_vital = 'margin' then 'not_enough_data/no_value' end,
                               co => case when p_vital = 'collections' then 'not_enough_data/no_value' end, s => case when p_vital = 'stock' then 'not_enough_data/no_value' end) || ' # ' || p_score,
    'pending: ' || pg_temp.exp(c => case when p_vital = 'cash' then 'pending/NULL' end, m => case when p_vital = 'margin' then 'pending/NULL' end,
                              co => case when p_vital = 'collections' then 'pending/NULL' end, s => case when p_vital = 'stock' then 'pending/NULL' end) || ' # ' || p_score,
    'not_certified: ' || pg_temp.exp(c => case when p_vital = 'cash' then 'not_certified/NULL' end, m => case when p_vital = 'margin' then 'not_certified/NULL' end,
                                    co => case when p_vital = 'collections' then 'not_certified/NULL' end, s => case when p_vital = 'stock' then 'not_certified/NULL' end) || ' # ' || p_score) $$;
select skip('hosted: no rows are written', 11) where pg_temp.hosted();
select is(pg_temp.hide3(v.code), pg_temp.want3(v.vital, v.score), format('AC-7: %s hidden (no_value, pending, not_certified) -> %s not rated, the others unchanged', v.code, v.vital))
  from (values (1, 'cash_bank_balance', 'cash', '87|healthy|3|3|1|87|ME'), (2, 'payables_overdue', 'cash', '87|healthy|3|3|1|87|ME'),
               (3, 'payables_due_7d', 'cash', '87|healthy|3|3|1|87|ME'), (4, 'payables_unmatched', 'cash', '87|healthy|3|3|1|87|ME'),
               (5, 'gross_margin_pct_90d', 'margin', '73|fair|3|3|1|60|ME'),
               (6, 'debtor_days', 'collections', '87|healthy|3|3|1|60|ME'), (7, 'overdue_receivables', 'collections', '87|healthy|3|3|1|60|ME'),
               (8, 'receivables_ageing', 'collections', '87|healthy|3|3|1|60|ME'),
               (9, 'stock_days', 'stock', '73|fair|3|3|1|73|ME'), (10, 'stock_value', 'stock', '73|fair|3|3|1|73|ME'),
               (11, 'stock_unsold_90d', 'stock', '73|fair|3|3|1|73|ME')) v(o, code, vital, score)
 where not pg_temp.hosted() order by v.o;

-- AC-7: each of step 3's 7 areas failing its check (being_checked, check_failed), from the areas each figure needs
-- (04a definitions): sales -> margin, debtor days; purchases, other -> margin, stock days; party_balances -> debtor
-- days; bills -> payables (cash), overdue and open bills (collections); cash_bank -> cash; stock -> margin, stock.
--   Two vitals out leave 2 rated: no score, so no previous score either.
--   party_balances (collections out): 87 healthy, ME 60 (as above) · cash_bank (cash out): 87 healthy, ME 87.
select skip('hosted: no rows are written', 7) where pg_temp.hosted();
select is(pg_temp.in_variant(format('update app.area_result set passed = false, issue_count = 1 where link_id = %s and area = %L', pg_temp.l1(), v.area), 'select pg_temp.vs(1)'),
          pg_temp.exp(c => v.c, m => v.m, co => v.co, s => v.s) || ' # ' || v.score,
          format('AC-7: area %s fails its check -> only the vitals that need it are being_checked (check_failed)', v.area))
  from (values (1, 'sales', null, 'being_checked/check_failed', 'being_checked/check_failed', null, 'NULL|NULL|2|3|1|NULL|NULL'),
               (2, 'purchases', null, 'being_checked/check_failed', null, 'being_checked/check_failed', 'NULL|NULL|2|3|1|NULL|NULL'),
               (3, 'party_balances', null, null, 'being_checked/check_failed', null, '87|healthy|3|3|1|60|ME'),
               (4, 'bills', 'being_checked/check_failed', null, 'being_checked/check_failed', null, 'NULL|NULL|2|3|1|NULL|NULL'),
               (5, 'cash_bank', 'being_checked/check_failed', null, null, null, '87|healthy|3|3|1|87|ME'),
               (6, 'other', null, 'being_checked/check_failed', null, 'being_checked/check_failed', 'NULL|NULL|2|3|1|NULL|NULL'),
               (7, 'stock', null, 'being_checked/check_failed', null, 'being_checked/check_failed', 'NULL|NULL|2|3|1|NULL|NULL')) v(o, area, c, m, co, s, score)
 where not pg_temp.hosted() order by v.o;

-- Whole-business reasons: every vital passes 04a's status through; nothing is rated, so no score (0 rated).
select skip('hosted: no rows are written', 5) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, 'select pg_temp.vs(1)'), pg_temp.exp(v.st, v.st, v.st, v.st) || ' # NULL|NULL|0|3|1|NULL|NULL', v.descr)
  from (values
    (1, format('update app.source_consent set revoked_at = now() where business_id = %s', pg_temp.b1()), 'no_data/no_consent',
        'AC-13: consent withdrawn -> at the next read every vital is no_data (no_consent), nothing rated, no figures, no score'),
    (2, format('update app.mapping_state set mapped_as_of = now() - interval ''49 hours'' where link_id = %s', pg_temp.l1()), 'being_checked/too_old',
        'AC-7: Tally sync older than 48 h -> every vital being_checked (too_old), no score'),
    (3, format('update app.mapping_state set published_run_id = 802 where link_id = %s', pg_temp.l1()), 'pending/NULL',
        'AC-7: a newer mapping run not calculated yet -> every vital pending, no score'),
    (4, format('update app.replica_state set last_status = ''untrusted'' where link_id = %s', pg_temp.l1()), 'being_checked/replica_untrusted',
        'AC-7: the copy turned untrusted -> every vital being_checked (replica_untrusted)'),
    (5, format('update app.source_link set unlinked_at = now() where id = %s', pg_temp.l1()), 'no_data/no_link',
        'AC-7: the company unlinked -> every vital no_data (no_link)')) v(o, change, st, descr)
 where not pg_temp.hosted() order by v.o;

-- Gates (04a): a gate that is not pass/partial hides the figures it guards. G1 guards overdue and open bills; G3 the
-- margin and all stock figures; G4 the margin and stock days. G1 not_applicable (no credit sales) = C4: collections
-- not_applicable and left out of the score (3 rated: 87 healthy, ME 60 as above).
select skip('hosted: no rows are written', 5) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, 'select pg_temp.vs(1)'), pg_temp.exp(c => null, m => v.m, co => v.co, s => v.s) || ' # ' || v.score, v.descr)
  from (values
    (1, format('update metrics.data_gate_status set state = ''fail'', reason = ''bills_not_usable'' where business_id = %s and gate = ''G1''', pg_temp.b1()),
        null, 'not_enough_data/G1_bills_not_usable', null, '87|healthy|3|3|1|60|ME', 'AC-7: G1 fails -> collections not_enough_data (G1_bills_not_usable)'),
    (2, format('update metrics.data_gate_status set state = ''not_applicable'', reason = ''no_credit_sales'' where business_id = %s and gate = ''G1''', pg_temp.b1()),
        null, 'not_applicable/G1_no_credit_sales', null, '87|healthy|3|3|1|60|ME',
        'C4: no credit sales (G1 not_applicable) -> collections not_applicable, left out of the score; 3 rated still give one'),
    (3, format('delete from metrics.data_gate_status where business_id = %s and gate = ''G1''', pg_temp.b1()),
        null, 'not_enough_data/G1_not_checked', null, '87|healthy|3|3|1|60|ME', 'AC-7: no G1 row -> collections not_enough_data (G1_not_checked)'),
    (4, format('update metrics.data_gate_status set state = ''fail'', reason = ''stock_not_usable'' where business_id = %s and gate = ''G3''', pg_temp.b1()),
        'not_enough_data/G3_stock_not_usable', null, 'not_enough_data/G3_stock_not_usable', 'NULL|NULL|2|3|1|NULL|NULL',
        'AC-7: G3 fails -> margin and stock not_enough_data (G3_stock_not_usable); 2 rated, no score'),
    (5, format('update metrics.data_gate_status set state = ''fail'', reason = ''cost_coverage_low'' where business_id = %s and gate = ''G4''', pg_temp.b1()),
        'not_enough_data/G4_cost_coverage_low', null, 'not_enough_data/G4_cost_coverage_low', 'NULL|NULL|2|3|1|NULL|NULL',
        'AC-7: G4 fails -> margin and stock (through stock days) not_enough_data (G4_cost_coverage_low)')) v(o, change, m, co, s, score, descr)
 where not pg_temp.hosted() order by v.o;

-- ============================================================================================================
-- AC-8: supplier bill quality (G2 measures). On 10% -> rated; just past, or a measure missing/null, or no G2 row ->
-- cash not_enough_data. Cash out: 87 healthy, ME 87 (as above).
-- ============================================================================================================
create function pg_temp.g2(p_measures text) returns text language sql stable as $$
  select format('update metrics.data_gate_status set measures = %L::jsonb where business_id = %s and gate = ''G2''', p_measures, pg_temp.b1()) $$;
select skip('hosted: no rows are written', 9) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, 'select pg_temp.vs(1)'), pg_temp.exp(c => v.c) || ' # ' || v.score, v.descr)
  from (values
    (1, pg_temp.g2('{"pct_without_due_date": 10, "pct_untracked_suppliers": 2}'), null, '80|healthy|4|3|1|70|ME', 'AC-8: 10% of supplier bills without a due date (on the limit) -> cash rated'),
    (2, pg_temp.g2('{"pct_without_due_date": 10.01, "pct_untracked_suppliers": 2}'), 'not_enough_data/supplier_due_dates', '87|healthy|3|3|1|87|ME',
        'AC-8: 10.01% without a due date -> cash not_enough_data (supplier_due_dates)'),
    (3, pg_temp.g2('{"pct_without_due_date": 5, "pct_untracked_suppliers": 10}'), null, '80|healthy|4|3|1|70|ME', 'AC-8: 10% of payables owed to untracked suppliers (on the limit) -> cash rated'),
    (4, pg_temp.g2('{"pct_without_due_date": 5, "pct_untracked_suppliers": 10.01}'), 'not_enough_data/untracked_suppliers', '87|healthy|3|3|1|87|ME',
        'AC-8: 10.01% owed to untracked suppliers -> cash not_enough_data (untracked_suppliers)'),
    (5, pg_temp.g2('{"pct_without_due_date": 5}'), 'not_enough_data/supplier_bills_unknown', '87|healthy|3|3|1|87|ME',
        'AC-8: pct_untracked_suppliers missing -> cash not_enough_data (supplier_bills_unknown)'),
    (6, pg_temp.g2('{"pct_without_due_date": 5, "pct_untracked_suppliers": null}'), 'not_enough_data/supplier_bills_unknown', '87|healthy|3|3|1|87|ME',
        'AC-8: pct_untracked_suppliers null (a supplier balance unreadable) -> cash not_enough_data (supplier_bills_unknown)'),
    (7, pg_temp.g2('{"pct_untracked_suppliers": 2}'), 'not_enough_data/supplier_bills_unknown', '87|healthy|3|3|1|87|ME',
        'AC-8: pct_without_due_date missing -> cash not_enough_data (supplier_bills_unknown)'),
    (8, pg_temp.g2('{"pct_without_due_date": null, "pct_untracked_suppliers": 2}'),
        'not_enough_data/supplier_bills_unknown', '87|healthy|3|3|1|87|ME', 'AC-8: pct_without_due_date null -> cash not_enough_data (supplier_bills_unknown)'),
    (9, format('delete from metrics.data_gate_status where business_id = %s and gate = ''G2''', pg_temp.b1()), 'not_enough_data/supplier_bills_unknown',
        '87|healthy|3|3|1|87|ME', 'AC-8: no G2 row at all -> cash not_enough_data (supplier_bills_unknown)')) v(o, change, c, score, descr)
 where not pg_temp.hosted() order by v.o;

-- ============================================================================================================
-- AC-4 at read time: comparison basis none
--   margin no comparison (21 > 0) -> not_enough_data (no_comparison); 15 + 15 + 25 = 55 -> 73 fair; ME 5 + 25 + 15 -> 60
--   margin 0 with no comparison -> act_now (no_margin), basis none; 15 + 5 + 15 + 25 = 60 fair; ME margin basis
--     last_year <> none -> no previous score
--   debtor days no comparison -> collections rated on 30% overdue: watch, basis none; 80 healthy; ME basis prev_3m
--     <> none -> no previous score
-- ============================================================================================================
create function pg_temp.set_d(p_code text, p_value numeric, p_cmp numeric, p_basis text) returns text language sql stable as $$
  select format('update metrics.metric_snapshot set value = %s, comparison_value = %s, comparison_basis = %L where %s',
                coalesce(p_value::text, 'null'), coalesce(p_cmp::text, 'null'), p_basis, pg_temp.at_d(p_code)) $$;
create function pg_temp.set_me(p_code text, p_value numeric, p_cmp numeric, p_basis text) returns text language sql stable as $$
  select format('update metrics.metric_snapshot set value = %s, comparison_value = %s, comparison_basis = %L where %s',
                coalesce(p_value::text, 'null'), coalesce(p_cmp::text, 'null'), p_basis, pg_temp.at_me(p_code)) $$;
select skip('hosted: no rows are written', 3) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, 'select pg_temp.vs(1)'), pg_temp.exp(m => v.m, co => v.co) || ' # ' || v.score, v.descr)
  from (values
    (1, pg_temp.set_d('gross_margin_pct_90d', 21, null, 'none'), 'not_enough_data/no_comparison', null, '73|fair|3|3|1|60|ME',
        'AC-4: a positive margin without a comparison is not rated (no_comparison); the others still give a score'),
    (2, pg_temp.set_d('gross_margin_pct_90d', 0, null, 'none'), 'rated/NULL/act_now/5/no_margin/none/1k/set', null, '60|fair|4|3|1|NULL|NULL',
        'AC-4: a zero margin without a comparison is Act now (no_margin), basis none; previous score withheld (basis changed)'),
    (3, pg_temp.set_d('debtor_days', 45, null, 'none'), null, 'rated/NULL/watch/15/overdue_share/none/3k/set', '80|healthy|4|3|1|NULL|NULL',
        'AC-4/C2: collections without a comparison are rated on the overdue share alone, basis none')) v(o, change, m, co, score, descr)
 where not pg_temp.hosted() order by v.o;

-- ============================================================================================================
-- AC-10: last month-end. Base: 70 at ME (header). Today's ratings and score stay 80 in every row below.
-- ============================================================================================================
select skip('hosted: no rows are written', 8) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, 'select pg_temp.sc(1)'), v.score, v.descr)
  from (values
    (1, format('delete from metrics.metric_snapshot where %s', pg_temp.at_me('stock_days')), '80|healthy|4|3|1|NULL|NULL',
        'AC-10: stock days missing at ME -> stock rated now cannot be rated then -> no previous score'),
    (2, format('delete from metrics.metric_snapshot where %s', pg_temp.at_me('overdue_receivables')), '80|healthy|4|3|1|NULL|NULL',
        'AC-10: overdue receivables missing at ME -> no previous score'),
    (3, pg_temp.set_me('gross_margin_pct_90d', 20, 19.8, 'prev_3m'), '80|healthy|4|3|1|NULL|NULL',
        'AC-10: margin compared with a year earlier now but with 3 months at ME -> no previous score'),
    (4, pg_temp.set_me('debtor_days', 40, null, 'none'), '80|healthy|4|3|1|NULL|NULL',
        'AC-10: debtor days with no comparison at ME (collections rateable on its share) but prev_3m now -> no previous score'),
    (5, pg_temp.set_me('cash_bank_balance', 50000, null, 'none'), '80|healthy|4|3|1|70|ME',
        'AC-10: cash uses no comparison, so a different cash basis at ME still gives 70'),
    (6, format('delete from metrics.metric_snapshot where business_id = %s and as_of_date = %L', pg_temp.b1(), pg_temp.h_me()), '80|healthy|4|3|1|NULL|NULL',
        'AC-10: nothing stored at ME -> no previous score, no previous date'),
    -- Collections hidden now (G1): now 15 + 25 + 25 = 65 -> 87; ME over cash, margin, stock only: 5 + 25 + 15 = 45 -> 60.
    (7, format('update metrics.data_gate_status set state = ''fail'', reason = ''bills_not_usable'' where business_id = %s and gate = ''G1''', pg_temp.b1()),
        '87|healthy|3|3|1|60|ME', 'AC-10: the previous score uses only the vitals rated now (collections hidden now: 60 over 3 at ME)'),
    -- Version 2 current, unsold Watch limit 20: ME stock 15% -> Healthy: 5 + 25 + 25 + 25 = 80. Today unchanged (5%).
    (8, $$update metrics.health_method set is_current = false where version = 1;
          insert into metrics.health_method (version, definition, definition_sha, is_current)
            select 2, jsonb_set(definition, '{limits,unsold_watch_pct}', '20'), repeat('b', 64), true from metrics.health_method where version = 1;
          insert into metrics.health_certification (version, level, approved_by_ref, approved_on) values (2, 'provisional', 'OWNER-1', '2026-12-25')$$,
        '80|healthy|4|3|2|80|ME', 'AC-10: the previous score always uses the current rules (version 2 rates ME stock Healthy: 80)')) v(o, change, score, descr)
 where not pg_temp.hosted() order by v.o;

-- ============================================================================================================
-- AC-9: certification of the method (and 04a's of the figures)
-- ============================================================================================================
create function pg_temp.cert_metrics(p_n int) returns text language sql as $$
  select format('insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on)
                 select code, 1, ''certified'', ''CA-1'', ''2026-12-24'' from pg_temp.h_figure where day = ''D''') $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('update metrics.health_certification set revoked_on = greatest(current_date, date ''2026-12-25'') where version = 1'), 'select pg_temp.vs(1)'),
     pg_temp.exp('not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL') || ' # NULL|NULL|0|3|1|NULL|NULL',
     'AC-9: revoking the provisional certification -> at the next read nothing is rated, even for a sample business') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant('delete from metrics.health_certification', 'select pg_temp.vs(1)'),
     pg_temp.exp('not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL') || ' # NULL|NULL|0|3|1|NULL|NULL',
     'AC-9: an uncertified method rates nothing') end;
-- Case 3 is not a sample: with 04a's figures certified (inserted here), a provisional method still rates nothing;
-- a certified one rates (certification 'certified'); revoking it hides the ratings at the next read.
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(pg_temp.cert_metrics(3), $$select concat_ws(' => ', pg_temp.vs(3),
            pg_temp.q('insert into metrics.health_certification (version, level, approved_by_ref, approved_on) values (1, ''certified'', ''CA-1'', ''2026-12-25'') returning ''certified'''),
            pg_temp.vs(3), pg_temp.as_user(pg_temp.owner(), 'select string_agg(distinct certification, '','') from metrics.health_vitals(''b8a00000-0000-4000-8000-000000000003'')'),
            pg_temp.q('update metrics.health_certification set revoked_on = greatest(current_date, date ''2026-12-25'') where level = ''certified'' returning ''revoked'''),
            pg_temp.vs(3))$$),
     concat_ws(' => ', pg_temp.exp('not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL') || ' # NULL|NULL|0|3|1|NULL|NULL',
               'certified', pg_temp.exp() || ' # 80|healthy|4|3|1|70|ME', 'certified', 'revoked',
               pg_temp.exp('not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL') || ' # NULL|NULL|0|3|1|NULL|NULL'),
     'AC-9: not a sample: provisional rates nothing; certified rates (labelled certified); revoked rates nothing at the next read') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant($$insert into metrics.health_certification (version, level, approved_by_ref, approved_on) values (1, 'certified', 'CA-1', '2026-12-25')$$,
            'select pg_temp.vs(3)'),
     pg_temp.exp('not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL', 'not_certified/NULL') || ' # NULL|NULL|0|3|1|NULL|NULL',
     'AC-9: a certified method on provisional (uncertified) figures of a normal business still rates nothing') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant('update app.business set is_sample = true where id = ''b8a00000-0000-4000-8000-000000000003''', 'select pg_temp.vs(3)'),
     pg_temp.exp() || ' # 80|healthy|4|3|1|70|ME', 'AC-9 control: the same business marked as a sample is rated with the provisional method') end;

-- ============================================================================================================
-- AC-12: who reads (case 1: owner, accountant, sales_staff, non-member)
-- ============================================================================================================
create function pg_temp.counts(p_uid uuid, p_n int) returns text language sql as $$
  select pg_temp.as_user(p_uid, format($f$select (select count(*) from metrics.health_vitals(%1$L)) || '|' || (select count(*) from metrics.health_score(%1$L))
                                            || '|' || (select count(*) from metrics.health_ranges(%1$L))$f$, pg_temp.h_biz(p_n))) $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.counts('a0000000-0000-4000-8000-000000000001', 1), pg_temp.counts('a0000000-0000-4000-8000-000000000002', 1),
                    pg_temp.counts('a0000000-0000-4000-8000-000000000003', 1), pg_temp.counts('a0000000-0000-4000-8000-000000000004', 1)),
     '4|1|3 4|1|3 0|0|0 0|0|0', 'AC-12: owner and accountant read 4 vitals, the score and 3 ranges; sales staff and a non-member get no rows') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.vit(1, 'a0000000-0000-4000-8000-000000000002') || ' # ' || pg_temp.sc(1, 'a0000000-0000-4000-8000-000000000002'),
     pg_temp.exp() || ' # 80|healthy|4|3|1|70|ME', 'AC-12: the accountant reads the same answer as the owner') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.counts('a0000000-0000-4000-8000-000000000002', 2), pg_temp.counts('a0000000-0000-4000-8000-000000000003', 2)),
     '0|0|0 0|0|0', 'AC-12: the accountant and sales staff of case 1 read nothing of case 2 (another business)') end;

-- ============================================================================================================
-- AC-14: sector ranges by business type; ranges never change a rating
-- ============================================================================================================
create function pg_temp.ranges(p_n int) returns text language sql as $$
  select pg_temp.as_user(pg_temp.owner(), format($f$select coalesce(string_agg(format('%%s:%%s-%%s %%s %%s %%s', vital, low, high, unit, confidence,
      btrim(source) <> '' and btrim(source_period) <> '' and btrim(basis_note) <> ''), ', '), 'none') from metrics.health_ranges(%L)$f$, pg_temp.h_biz(p_n))) $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' | ', pg_temp.ranges(1), pg_temp.ranges(2)),
     'margin:3-6 percent likely t, collections:38-53 days likely t, stock:22-62 days likely t | '
     'margin:14-17 percent likely t, collections:0-9 days likely t, stock:65-135 days likely t',
     'AC-14: a distributor gets the distribution ranges, a retailer the retail ones, in vital order, each with unit, confidence, source, period and note') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant('update app.business set business_type = ''distributor_retailer'' where id = ''b8a00000-0000-4000-8000-000000000001''', 'select pg_temp.ranges(1)'),
     'none', 'AC-14: a distributor_retailer gets no range') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' | ',
            pg_temp.in_variant('update metrics.benchmark_range set low = 1000, high = 2000', 'select pg_temp.vs(1)'),
            pg_temp.in_variant('delete from metrics.benchmark_range', 'select pg_temp.vs(1)')),
     pg_temp.exp() || ' # 80|healthy|4|3|1|70|ME | ' || pg_temp.exp() || ' # 80|healthy|4|3|1|70|ME',
     'AC-14: changing every range, or deleting them all, changes no rating and no score') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
            left(pg_temp.in_variant($$insert into metrics.benchmark_range (vital, sector, business_type, low, high, unit, source, source_period, confidence, basis_note)
                                 values ('margin', 'electronics', 'distributor_retailer', 1, 2, 'percent', 's', 'p', 'likely', 'n')$$, $$select 'inserted'$$), 11),
            left(pg_temp.in_variant($$insert into metrics.benchmark_range (vital, sector, business_type, low, high, unit, source, source_period, confidence, basis_note)
                                 values ('cash', 'electronics', 'retailer', 2, 1, 'days', 's', 'p', 'likely', 'n')$$, $$select 'inserted'$$), 11)),
     'ERROR 23514 ERROR 23514',
     'AC-14: a range for distributor_retailer, or with low > high, is refused (23514)') end;

select * from finish();
rollback;
