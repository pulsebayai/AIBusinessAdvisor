-- 05b health-score screens, plan step 4 (PR-B, tests first): spec-05b AC-10 to AC-15 and the vital page's one read;
-- the exact SQL is design/m3-health_screens.sql (metrics.health_feedback, health_detail, save_health_feedback,
-- set_business_type). AC-18 (speed) is 11_health_screens_perf_test.sql.
-- Oracle: business H (fixtures/health/business-h.psql), whose header holds the hand-worked ratings at D (today):
--   cash Watch (close_to_bills, 15) · margin Healthy (none, 25, basis last_year) · collections Watch (overdue_share,
--   15) · stock Healthy (none, 25) -> 80 healthy, 4 rated. Main figures (the page's history): cash_bank_balance
--   ME 50,000 / D 90,000 · gross_margin_pct_90d ME 20 / D 21 · debtor_days ME 40 / D 45 · stock_days ME 50 / D 60.
--   Sector ranges (05a seed, spec-05a §Sector ranges): distributor margin 3-6 %, collections 38-53 days, stock 22-62
--   days; retailer 14-17 %, 0-9 days, 65-135 days; none for cash and none for distributor_retailer.
-- Cases (pg_temp.h_seed): 1 distributor, 2 retailer; both samples. Owner a…01 on both. Case 1 also has accountant
-- a…02, sales_staff a…03 and accountant t11 (a1100000-…-05, created here, deleted by the purge test). a…02 owns
-- another business (Other Traders, fixtures/nexa) and is no member of case 2: "a member of another business".
-- a…04 is a member of nothing.
-- Reads go through the app path (JWT claims + role authenticated). Helpers return 'ERROR <sqlstate>' instead of
-- raising, so a missing object fails its own named assertion.
-- pg_temp.dsum(j): '<status>/<reason>/<rating>/<points>/<test>/<basis>/<n>k/<as_of_date: D|NULL|date>' (<n>k = keys
--   in figures, as 08_health_access_test's pg_temp.vit). pg_temp.hist(j): '<date label>:<value>' in the returned
--   order (labels D, ME, ME2 = the month-end before ME, ME3 = the one before that, D+1). pg_temp.rng(j): 'null' or
--   '<low>-<high> <unit> <confidence>'.
-- Hosted dev (`app.test_target = 'hosted'`): structure, grants and the API-role denials run there (they write nothing:
-- every call is refused before a row is touched); every case that writes rows skips with the reason.
begin;
select plan(53);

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
-- One function's shape, as 07_metrics_access_test and 08_health_access_test.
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
create function pg_temp.acct() returns uuid language sql immutable as $$ select 'a0000000-0000-4000-8000-000000000002'::uuid $$;
create function pg_temp.staff() returns uuid language sql immutable as $$ select 'a0000000-0000-4000-8000-000000000003'::uuid $$;
create function pg_temp.nobody() returns uuid language sql immutable as $$ select 'a0000000-0000-4000-8000-000000000004'::uuid $$;
create function pg_temp.t11() returns uuid language sql immutable as $$ select 'a1100000-0000-4000-8000-000000000005'::uuid $$;
create function pg_temp.who(p_uid uuid) returns text language sql immutable as $$
  select case p_uid when pg_temp.owner() then 'owner' when pg_temp.acct() then 'acct' when pg_temp.t11() then 't11' else p_uid::text end $$;
create function pg_temp.b1() returns text language sql immutable as $$ select quote_literal(pg_temp.h_biz(1)) $$;
create function pg_temp.at_d(p_n int, p_code text) returns text language sql stable as $$
  select format('business_id = %L and code = %L and as_of_date = %L and subject_kind = ''business''', pg_temp.h_biz(p_n), p_code, pg_temp.h_day()) $$;
create function pg_temp.lbl(p_d date) returns text language sql stable as $$
  select case p_d when pg_temp.h_day() then 'D' when pg_temp.h_day() + 1 then 'D+1' when pg_temp.h_me() then 'ME'
                  when (date_trunc('month', pg_temp.h_me()) - interval '1 day')::date then 'ME2'
                  when (date_trunc('month', (date_trunc('month', pg_temp.h_me()) - interval '1 day')::date) - interval '1 day')::date then 'ME3'
                  else coalesce(p_d::text, 'NULL') end $$;

-- The page's one read, as a user; jsonb, SQL null when the function gives null, {"error": ...} when it raises.
create function pg_temp.hd(p_n int, p_vital text, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns jsonb language plpgsql as $$
declare r text := pg_temp.as_user(p_uid, format('select metrics.health_detail(%L, %L)::text', pg_temp.h_biz(p_n), p_vital));
begin
  return case when r like 'ERROR%' then jsonb_build_object('error', r) when r = 'NULL' then null else r::jsonb end;
end $$;
create function pg_temp.dsum(j jsonb) returns text language sql stable as $$
  select case when j is null then 'NULL' when j ? 'error' then j->>'error' else
    concat_ws('/', coalesce(j->>'status', 'NULL'), coalesce(j->>'reason', 'NULL'), coalesce(j->>'rating', 'NULL'), coalesce(j->>'points', 'NULL'),
              coalesce(j->>'test', 'NULL'), coalesce(j->>'comparison_basis', 'NULL'),
              case jsonb_typeof(j->'figures') when 'object' then (select count(*) from jsonb_object_keys(j->'figures'))::text || 'k'
                                               else coalesce(jsonb_typeof(j->'figures'), 'missing') end,
              case when j->>'as_of_date' is null then 'NULL' else pg_temp.lbl((j->>'as_of_date')::date) end) end $$;
create function pg_temp.hist(j jsonb) returns text language sql stable as $$
  select case when j is null then 'NULL' when jsonb_typeof(j->'history') is distinct from 'array' then 'not an array: ' || coalesce(j->>'history', 'missing')
              else coalesce((select string_agg(pg_temp.lbl((e->>'date')::date) || ':' || coalesce((e->>'value')::numeric::float8::text, 'null'), ' ' order by o)
                               from jsonb_array_elements(j->'history') with ordinality x(e, o)), '[]') end $$;
create function pg_temp.rng(j jsonb) returns text language sql stable as $$
  select case when j is null then 'NULL' when not j ? 'range' then 'missing' when jsonb_typeof(j->'range') = 'null' then 'null'
              else format('%s-%s %s %s', (j->'range'->>'low')::numeric::float8, (j->'range'->>'high')::numeric::float8,
                          j->'range'->>'unit', j->'range'->>'confidence') end $$;
-- All four vitals of a case: '<vital>=<dsum>' or another per-vital summary.
create function pg_temp.all4(p_n int, p_what text, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns text language plpgsql as $$
declare r text;
begin
  execute format($f$select string_agg(v || '=' || %s(pg_temp.hd(%s, v, %L)), ' ' order by o)
                    from unnest(array['cash', 'margin', 'collections', 'stock']) with ordinality u(v, o)$f$, p_what, p_n, p_uid) into r;
  return r;
end $$;
-- Rows of metrics.health_feedback of a case, read as postgres: '<who>:<vital>:<method_version>:<rating>:<answer>:<as_of>'.
-- Volatile (as pg_temp.q), so it sees a save made earlier in the same statement; a stable function would not.
create function pg_temp.fb(p_n int) returns text language sql volatile as $$
  select pg_temp.q(format($q$select coalesce(string_agg(concat_ws(':', pg_temp.who(f.user_id), f.vital, f.method_version, f.rating, f.answer, pg_temp.lbl(f.as_of_date)),
                             ' ' order by pg_temp.who(f.user_id), f.vital, f.rating), 'none')
    from metrics.health_feedback f where f.business_id = %L$q$, pg_temp.h_biz(p_n))) $$;
create function pg_temp.save(p_uid uuid, p_n int, p_vital text, p_rating text, p_answer text) returns text language sql as $$
  select pg_temp.as_user(p_uid, format('select ''saved'' from metrics.save_health_feedback(%L, %L, %L, %L)', pg_temp.h_biz(p_n), p_vital, p_rating, p_answer)) $$;
create function pg_temp.set_type(p_uid uuid, p_n int, p_type text) returns text language sql as $$
  select pg_temp.as_user(p_uid, format('select ''set'' from metrics.set_business_type(%L, %L)', pg_temp.h_biz(p_n), p_type)) $$;
-- Rating, points, test and basis of the four vitals from health_vitals (the Today section's read), as the owner.
create function pg_temp.vitals(p_n int) returns text language sql as $$
  select pg_temp.as_user(pg_temp.owner(), format($f$select string_agg(vital || ':' || coalesce(rating, 'NULL') || '/' || coalesce(points::text, 'NULL'),
      ' ' order by array_position(array['cash', 'margin', 'collections', 'stock'], vital))
      || ' # ' || (select concat_ws('|', score, band, rated) from metrics.health_score(%1$L)) from metrics.health_vitals(%1$L)$f$, pg_temp.h_biz(p_n))) $$;

-- ============================================================================================================
-- Structure and grants (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select concat_ws('|', relrowsecurity, relforcerowsecurity, (select string_agg(distinct g.grantee::regrole::text, ',') from aclexplode(relacl) g), relowner::regrole::text) from pg_class where oid = to_regclass('metrics.health_feedback')$$),
  't|f|postgres|postgres',
  'AC-15: metrics.health_feedback exists, owned by postgres, row level security on, and no role but its owner holds any grant on it');
select is(pg_temp.q($$select case when to_regclass('metrics.health_feedback') is null then 'missing'
                            else coalesce(string_agg(policyname, ','), 'none') end from pg_policies where schemaname = 'metrics' and tablename = 'health_feedback'$$),
  'none', 'AC-15: health_feedback has no policy: only the definer functions reach it');
select is(pg_temp.q($$select string_agg(r || ':' || pg_temp.privs(r, 'metrics.health_feedback'), ' ' order by o)
                       from unnest(array['anon', 'authenticated', 'service_role', 'authenticator', 'metrics_job']) with ordinality u(r, o)$$),
  'anon:- authenticated:- service_role:- authenticator:- metrics_job:-',
  'AC-15: anon, authenticated, service_role, authenticator (and metrics_job) hold no privilege on health_feedback');
select is(pg_temp.q($$select string_agg(f, '; ' order by f collate "C") from (select format('%s(%s)>%s:%s', c.conrelid::regclass,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n), c.confrelid::regclass, c.confdeltype) f
                     from pg_constraint c where c.contype = 'f' and c.conrelid = to_regclass('metrics.health_feedback')) s$$),
  'metrics.health_feedback(business_id)>app.business:c; metrics.health_feedback(link_id)>app.mapping_state:c; '
  'metrics.health_feedback(method_version)>metrics.health_method:a; metrics.health_feedback(user_id)>auth.users:c',
  'AC-15/purge: answers cascade from the business, the link''s published mapping (step 3''s purge after a consent withdrawal) and the user; they refer to the method');
select is(pg_temp.q($$select pg_get_constraintdef(c.oid) from pg_constraint c where c.conrelid = 'metrics.health_feedback'::regclass and c.contype = 'p'$$),
  'PRIMARY KEY (business_id, user_id, vital, method_version, rating)', 'AC-13: one answer per business, person, vital, rule version and rating');
select is(pg_temp.fn('metrics.health_detail(uuid,metrics.health_vital)'),
  'p_business_id uuid, p_vital metrics.health_vital -> jsonb|s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-15: health_detail: stable, definer, empty search_path, owner postgres, EXECUTE authenticated only (not anon, service_role, PUBLIC)');
select is(pg_temp.fn('metrics.save_health_feedback(uuid,metrics.health_vital,metrics.health_rating,text)'),
  'p_business_id uuid, p_vital metrics.health_vital, p_rating metrics.health_rating, p_answer text -> void|v|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-15: save_health_feedback: volatile, definer, empty search_path, owner postgres, EXECUTE authenticated only');
select is(pg_temp.fn('metrics.set_business_type(uuid,app.business_type)'),
  'p_business_id uuid, p_type app.business_type -> void|v|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-15: set_business_type: volatile, definer, empty search_path, owner postgres, EXECUTE authenticated only');

-- AC-15 in practice, no rows needed: API roles never reach the table; anon and service_role cannot call the three.
select is(concat_ws(' ',
    pg_temp.as_user(pg_temp.owner(), $$select count(*)::text from metrics.health_feedback$$),
    pg_temp.as_user(pg_temp.owner(), $$insert into metrics.health_feedback (business_id, link_id, user_id, vital, method_version, rating, answer, as_of_date)
                                       values ('b8a00000-0000-4000-8000-000000000001', '18a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
                                               'cash', 1, 'watch', 'right', current_date) returning 'inserted'$$),
    pg_temp.as_user(pg_temp.owner(), $$update metrics.health_feedback set answer = 'right' returning 'updated'$$),
    pg_temp.as_user(pg_temp.owner(), $$delete from metrics.health_feedback returning 'deleted'$$),
    pg_temp.as_anon($$select count(*)::text from metrics.health_feedback$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.health_feedback$$),
    pg_temp.as_role('service_role', $$delete from metrics.health_feedback returning 'deleted'$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-15: authenticated (select, insert, update, delete), anon and service_role are refused on health_feedback itself (42501)');
select is(concat_ws(' ',
    pg_temp.as_anon($$select metrics.health_detail('b8a00000-0000-4000-8000-000000000001', 'cash')::text$$),
    pg_temp.as_anon($$select 'saved' from metrics.save_health_feedback('b8a00000-0000-4000-8000-000000000001', 'cash', 'watch', 'right')$$),
    pg_temp.as_anon($$select 'set' from metrics.set_business_type('b8a00000-0000-4000-8000-000000000001', 'retailer')$$),
    pg_temp.as_role('service_role', $$select metrics.health_detail('b8a00000-0000-4000-8000-000000000001', 'cash')::text$$),
    pg_temp.as_role('service_role', $$select 'saved' from metrics.save_health_feedback('b8a00000-0000-4000-8000-000000000001', 'cash', 'watch', 'right')$$),
    pg_temp.as_role('service_role', $$select 'set' from metrics.set_business_type('b8a00000-0000-4000-8000-000000000001', 'retailer')$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-15: anon and service_role cannot execute health_detail, save_health_feedback or set_business_type (42501)');
select is(concat_ws(' ',
    pg_temp.as_user(pg_temp.nobody(), $$select coalesce(metrics.health_detail('b8a00000-0000-4000-8000-0000000000ff', 'cash')::text, 'nothing')$$),
    pg_temp.as_user(pg_temp.nobody(), $$select 'saved' from metrics.save_health_feedback('b8a00000-0000-4000-8000-0000000000ff', 'cash', 'watch', 'right')$$),
    pg_temp.as_user(pg_temp.nobody(), $$select 'set' from metrics.set_business_type('b8a00000-0000-4000-8000-0000000000ff', 'retailer')$$)),
  'nothing ERROR 42501 ERROR 42501',
  'AC-15: a signed-in non-member gets null from health_detail and 42501 from both writes');
-- AC-14: the rating side never reads the business type's answers or the feedback.
select is(pg_temp.q($$select coalesce(string_agg(p.proname, ',' order by p.proname) filter (where pg_get_functiondef(p.oid) ~ '(health_feedback|benchmark_range)'), 'none')
                            || ' of ' || count(*) from pg_proc p
                      where p.pronamespace = 'metrics'::regnamespace
                        and p.proname in ('rate_vitals', 'score_vitals', 'vital_answer', 'health_vitals', 'health_score', 'record_health')$$),
  'none of 6', 'AC-12/AC-14: no function that rates or scores reads health_feedback or benchmark_range');

-- ============================================================================================================
-- Setup (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.h_seed(1), pg_temp.h_seed(2, '{retailer}'),
    pg_temp.q($$insert into auth.users (id, email) values ('a1100000-0000-4000-8000-000000000005', 't11-accountant@nexa.test') returning 'ok'$$),
    pg_temp.q($$insert into app.membership (business_id, user_id, role) values
      ('b8a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'accountant'),
      ('b8a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003', 'sales_staff'),
      ('b8a00000-0000-4000-8000-000000000001', 'a1100000-0000-4000-8000-000000000005', 'accountant') returning 'ok'$$)),
  'ok ok ok ok', 'setup: cases 1 (distributor) and 2 (retailer) of business H; case 1 also has accountants a…02 and t11 and sales_staff a…03') end;

-- ============================================================================================================
-- The page's read (case 1, owner): the rating, its figures, the rule, and nothing that disagrees with Today
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.all4(1, 'pg_temp.dsum'),
     'cash=rated/NULL/watch/15/close_to_bills/none/5k/D margin=rated/NULL/healthy/25/none/last_year/1k/D '
     'collections=rated/NULL/watch/15/overdue_share/prev_3m/3k/D stock=rated/NULL/healthy/25/none/prev_3m/3k/D',
     'AC-9: health_detail gives each vital''s rating, points, test, basis, figures and date (header of business-h: Watch 15, Healthy 25, Watch 15, Healthy 25)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q(format($f$select string_agg(v || ':' || concat_ws('|', j->>'vital', j->>'method_version', j->>'max_points', j->>'business_type', j->>'may_change_type',
                                (j->>'source_as_of')::timestamptz = (select mapped_as_of from app.mapping_state where link_id = %L),
                                j->>'rule' = (select definition->'vitals'->>v from metrics.health_method where version = 1),
                                j->'limits' = (select definition->'limits' from metrics.health_method where version = 1)), ' ' order by o)
                         from unnest(array['cash', 'margin', 'collections', 'stock']) with ordinality u(v, o) cross join lateral (select pg_temp.hd(1, v) j) x$f$,
                        pg_temp.h_lnk(1))),
     'cash:cash|1|25|distributor|true|t|t|t margin:margin|1|25|distributor|true|t|t|t '
     'collections:collections|1|25|distributor|true|t|t|t stock:stock|1|25|distributor|true|t|t|t',
     'AC-9: each vital names method 1, 25 points at most, the business type, that the owner may change it, the Tally sync time, its rule text and the limits') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is((select string_agg(k, ',' order by k) from jsonb_object_keys(pg_temp.hd(1, 'stock')) k),
     'answer,as_of_date,business_type,certification,comparison_basis,figures,history,limits,max_points,may_change_type,method_version,points,range,rating,reason,rule,source_as_of,status,test,vital',
     'AC-9: the read has exactly the page''s 20 parts (certification for AC-8''s provisional line; no other business''s data)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select left(pg_temp.hd(1, 'cash')->>'rule', 54) || ' | ' || left(pg_temp.hd(1, 'stock')->>'rule', 52)$$),
     'Act now when cash and bank together are zero or below, | Act now when more than 25% of stock value has had no',
     'AC-9: the rule in words is the reviewed text of r1-health.yaml for that vital') end;

-- health_detail's rating, points and figures equal health_vitals' for the same moment (one statement), all four
-- vitals, in the base and in four changed states (each rolled back):
--   G1 fails -> collections not rated (G1_bills_not_usable) · G3 fails -> margin and stock not rated ·
--   cash 0 at D -> cash Act now (zero or below) · consent withdrawn -> all four no_data (no_consent).
create function pg_temp.same(p_n int) returns text language sql as $$
  select pg_temp.as_user(pg_temp.owner(), format($f$select string_agg(v.vital || ':' || (
      (d->>'status') is not distinct from v.status and (d->>'reason') is not distinct from v.reason
      and (d->>'rating') is not distinct from v.rating and (d->>'points')::int is not distinct from v.points
      and (d->>'test') is not distinct from v.test and (d->>'comparison_basis') is not distinct from v.comparison_basis
      and (d->'figures') is not distinct from v.figures and (d->>'as_of_date')::date is not distinct from v.as_of_date
      and (d->>'source_as_of')::timestamptz is not distinct from v.source_as_of and (d->>'method_version')::int is not distinct from v.method_version
      and (d->>'certification') is not distinct from v.certification)::text
      || '/' || coalesce(v.rating, v.status), ' ' order by array_position(array['cash', 'margin', 'collections', 'stock'], v.vital))
    from metrics.health_vitals(%1$L) v cross join lateral (select metrics.health_detail(%1$L, v.vital::metrics.health_vital) d) x$f$, pg_temp.h_biz(p_n))) $$;
select skip('hosted: no rows are written', 5) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, 'select pg_temp.same(1)'), v.want, v.descr)
  from (values
    (1, 'select 1', 'cash:true/watch margin:true/healthy collections:true/watch stock:true/healthy',
        'health_detail equals health_vitals for all four vitals (status, reason, rating, points, test, basis, figures, dates, method, certification): base'),
    (2, format('update metrics.data_gate_status set state = ''fail'', reason = ''bills_not_usable'' where business_id = %s and gate = ''G1''', pg_temp.b1()),
        'cash:true/watch margin:true/healthy collections:true/not_enough_data stock:true/healthy',
        'health_detail equals health_vitals: G1 fails, collections not rated'),
    (3, format('update metrics.data_gate_status set state = ''fail'', reason = ''stock_not_usable'' where business_id = %s and gate = ''G3''', pg_temp.b1()),
        'cash:true/watch margin:true/not_enough_data collections:true/watch stock:true/not_enough_data',
        'health_detail equals health_vitals: G3 fails, margin and stock not rated'),
    (4, format('update metrics.metric_snapshot set value = 0 where %s', pg_temp.at_d(1, 'cash_bank_balance')),
        'cash:true/act_now margin:true/healthy collections:true/watch stock:true/healthy',
        'health_detail equals health_vitals: cash 0 at D -> Act now'),
    (5, format('update app.source_consent set revoked_at = now() where business_id = %s', pg_temp.b1()),
        'cash:true/no_data margin:true/no_data collections:true/no_data stock:true/no_data',
        'health_detail equals health_vitals: consent withdrawn, nothing rated')) v(o, change, want, descr)
 where not pg_temp.hosted() order by v.o;

-- ============================================================================================================
-- AC-15: who reads (case 1: owner, accountant; sales staff, non-member; a…02 on case 2 = member of another business)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.all4(1, 'pg_temp.dsum', pg_temp.staff()), '#', pg_temp.all4(1, 'pg_temp.dsum', pg_temp.nobody()), '#',
                    pg_temp.all4(2, 'pg_temp.dsum', pg_temp.acct())),
     'cash=NULL margin=NULL collections=NULL stock=NULL # cash=NULL margin=NULL collections=NULL stock=NULL # cash=NULL margin=NULL collections=NULL stock=NULL',
     'AC-15: sales staff, a non-member and a member of another business get null for every vital') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select ((pg_temp.hd(1, 'cash', pg_temp.acct()) - 'may_change_type') = (pg_temp.hd(1, 'cash') - 'may_change_type')
                          and (pg_temp.hd(1, 'stock', pg_temp.acct()) - 'may_change_type') = (pg_temp.hd(1, 'stock') - 'may_change_type'))::text
                     || '|' || (pg_temp.hd(1, 'cash', pg_temp.acct())->>'may_change_type') || '|' || (pg_temp.hd(1, 'cash')->>'may_change_type')$$),
     'true|false|true', 'AC-15/AC-14: the accountant reads what the owner reads, except that only the owner may change the business type') end;

-- ============================================================================================================
-- AC-11: history (the vital's main figure, business rows, value not null, this business, up to the as-of date)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.all4(1, 'pg_temp.hist'),
     'cash=ME:50000 D:90000 margin=ME:20 D:21 collections=ME:40 D:45 stock=ME:50 D:60',
     'AC-11: each vital''s history is its main figure at ME and D, oldest first (business-h: cash balance, margin %, debtor days, stock days)') end;
-- Extra stock_days rows of case 1 (copied from its D row, so run and sources are valid): ME2 55, ME3 no value, D+1 99,
-- a party row at ME2; and case 2 gets ME2 33. Case 1 must read ME2:55 ME:50 D:60 (ME3 left out, D+1 after the as-of
-- date, the party row not the business's, case 2's not this business's); case 2 reads ME2:33 ME:50 D:60.
create function pg_temp.extra_stock() returns text language sql stable as $$
  select format($f$insert into metrics.metric_snapshot (business_id, code, version, as_of_date, subject_kind, subject_id, value, comparison_value,
                      comparison_basis, inputs, sources, source_as_of, run_id)
    select s.business_id, s.code, s.version, x.d, x.k, x.sid, x.v, null, 'none', s.inputs, s.sources, s.source_as_of, s.run_id
      from metrics.metric_snapshot s cross join (values (%1$L::date, 'business', '', 55), (%2$L::date, 'business', '', null), (%3$L::date, 'business', '', 99),
                                                        (%1$L::date, 'party', 'p1', 7)) x(d, k, sid, v)
     where %4$s;
    insert into metrics.metric_snapshot (business_id, code, version, as_of_date, subject_kind, subject_id, value, comparison_value,
                      comparison_basis, inputs, sources, source_as_of, run_id)
    select s.business_id, s.code, s.version, %1$L::date, 'business', '', 33, null, 'none', s.inputs, s.sources, s.source_as_of, s.run_id
      from metrics.metric_snapshot s where %5$s$f$,
    (date_trunc('month', pg_temp.h_me()) - interval '1 day')::date,
    (date_trunc('month', (date_trunc('month', pg_temp.h_me()) - interval '1 day')::date) - interval '1 day')::date,
    pg_temp.h_day() + 1, pg_temp.at_d(1, 'stock_days'), pg_temp.at_d(2, 'stock_days')) $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(pg_temp.extra_stock(), $$select pg_temp.hist(pg_temp.hd(1, 'stock')) || ' | ' || pg_temp.hist(pg_temp.hd(2, 'stock'))$$),
     'ME2:55 ME:50 D:60 | ME2:33 ME:50 D:60',
     'AC-11: history ordered by date; a month without a value left out; only business rows of this business; nothing after the as-of date') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('update metrics.metric_snapshot set value = null, comparison_value = null, comparison_basis = ''none'' where business_id = %s and code = ''debtor_days'' and as_of_date = %L and subject_kind = ''business''',
                                    pg_temp.b1(), pg_temp.h_me()),
                             $$select pg_temp.hist(pg_temp.hd(1, 'collections')) || ' | ' || pg_temp.dsum(pg_temp.hd(1, 'collections'))$$),
     'D:45 | rated/NULL/watch/15/overdue_share/prev_3m/3k/D',
     'AC-11: debtor days without a value at ME -> collections history has D only (not drawn as zero); the rating is unchanged') end;

-- ============================================================================================================
-- AC-12: sector range by sector and business type; none for cash or distributor_retailer; never changes a rating
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.all4(1, 'pg_temp.rng') || ' | ' || pg_temp.all4(2, 'pg_temp.rng'),
     'cash=null margin=3-6 percent likely collections=38-53 days likely stock=22-62 days likely | '
     'cash=null margin=14-17 percent likely collections=0-9 days likely stock=65-135 days likely',
     'AC-12: a distributor gets the distribution ranges, a retailer the retail ones; cash has none') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select string_agg(k, ',' order by k) || ' ' || (btrim(r->>'source') <> '' and btrim(r->>'source_period') <> '' and btrim(r->>'basis_note') <> '')
                       from (select pg_temp.hd(1, 'collections')->'range' r) x cross join lateral jsonb_object_keys(x.r) k group by r$$),
     'basis_note,confidence,high,low,source,source_period,unit true',
     'AC-9/AC-12: a range carries low, high, unit, source, period, confidence and note (non-empty), and nothing else') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('update app.business set business_type = ''distributor_retailer'' where id = %s', pg_temp.b1()),
                             $$select pg_temp.all4(1, 'pg_temp.rng') || ' # ' || pg_temp.vitals(1)$$),
     'cash=null margin=null collections=null stock=null # cash:watch/15 margin:healthy/25 collections:watch/15 stock:healthy/25 # 80|healthy|4',
     'AC-12: a business that does both gets no range; its ratings and score are unchanged') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' | ',
            pg_temp.in_variant('update metrics.benchmark_range set low = 1000, high = 2000', $$select pg_temp.all4(1, 'pg_temp.rng') || ' # ' || pg_temp.all4(1, 'pg_temp.dsum')$$),
            pg_temp.in_variant('delete from metrics.benchmark_range', $$select pg_temp.all4(1, 'pg_temp.rng') || ' # ' || pg_temp.all4(1, 'pg_temp.dsum')$$)),
     'cash=null margin=1000-2000 percent likely collections=1000-2000 days likely stock=1000-2000 days likely # '
     'cash=rated/NULL/watch/15/close_to_bills/none/5k/D margin=rated/NULL/healthy/25/none/last_year/1k/D '
     'collections=rated/NULL/watch/15/overdue_share/prev_3m/3k/D stock=rated/NULL/healthy/25/none/prev_3m/3k/D | '
     'cash=null margin=null collections=null stock=null # '
     'cash=rated/NULL/watch/15/close_to_bills/none/5k/D margin=rated/NULL/healthy/25/none/last_year/1k/D '
     'collections=rated/NULL/watch/15/overdue_share/prev_3m/3k/D stock=rated/NULL/healthy/25/none/prev_3m/3k/D',
     'AC-12: changed or deleted ranges show at once and change no rating or points') end;

-- ============================================================================================================
-- AC-13: feedback. Saved in order: owner cash watch right, then too_harsh; accountant cash watch too_soft;
-- owner stock healthy right; t11 margin healthy right; owner on case 2 cash watch right.
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.owner(), 1, 'cash', 'watch', 'right'), pg_temp.fb(1), pg_temp.hd(1, 'cash')->>'answer'),
     'saved owner:cash:1:watch:right:D right',
     'AC-13: the owner answers "right" on cash (Watch): one row with method 1, the rating and the figures'' date; the page reads it back') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.owner(), 1, 'cash', 'watch', 'too_harsh'), pg_temp.fb(1), pg_temp.hd(1, 'cash')->>'answer',
                    pg_temp.q(format('select (link_id = %L)::text from metrics.health_feedback where business_id = %s', pg_temp.h_lnk(1), pg_temp.b1()))),
     'saved owner:cash:1:watch:too_harsh:D too_harsh true',
     'AC-13: a changed answer overwrites: still one row, now "too_harsh", kept against the business''s link') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.acct(), 1, 'cash', 'watch', 'too_soft'), pg_temp.fb(1),
                    pg_temp.hd(1, 'cash')->>'answer', pg_temp.hd(1, 'cash', pg_temp.acct())->>'answer'),
     'saved acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D too_harsh too_soft',
     'AC-13: one answer per person: the accountant''s is a separate row, and each reads only their own') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.owner(), 1, 'stock', 'healthy', 'right'), pg_temp.save(pg_temp.t11(), 1, 'margin', 'healthy', 'right'),
                    pg_temp.fb(1), '#', coalesce(pg_temp.hd(1, 'margin')->>'answer', 'null'), pg_temp.hd(1, 'stock')->>'answer'),
     'saved saved acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D # null right',
     'AC-13: one answer per vital; the owner reads no answer on margin (t11''s is not theirs)') end;
-- Per rating: cash 0 at D -> cash Act now (zero or below); the owner is asked again and the Watch answer stays.
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('update metrics.metric_snapshot set value = 0 where %s', pg_temp.at_d(1, 'cash_bank_balance')),
            $$select concat_ws(' ', pg_temp.dsum(pg_temp.hd(1, 'cash')), coalesce(pg_temp.hd(1, 'cash')->>'answer', 'null'),
                               pg_temp.save(pg_temp.owner(), 1, 'cash', 'act_now', 'too_soft'), pg_temp.hd(1, 'cash')->>'answer',
                               pg_temp.q('select string_agg(rating || '':'' || answer, '','' order by rating) from metrics.health_feedback
                                 where business_id = ''b8a00000-0000-4000-8000-000000000001'' and user_id = pg_temp.owner() and vital = ''cash'''))$$),
     'rated/NULL/act_now/5/no_cash/none/5k/D null saved too_soft watch:too_harsh,act_now:too_soft',
     'AC-13: a new rating (cash Act now) shows no earlier answer; its answer is a separate row and the Watch answer stays') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.owner(), 2, 'cash', 'watch', 'right'), pg_temp.fb(2), coalesce(pg_temp.hd(2, 'stock')->>'answer', 'null'), pg_temp.fb(1)),
     'saved owner:cash:1:watch:right:D null acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D',
     'AC-13: answers are per business: case 2 has its own, case 1''s are unchanged and not read on case 2') end;

-- AIB71: the rating the person saw is not the current one -> nothing stored (rows unchanged).
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.owner(), 1, 'cash', 'healthy', 'right'), pg_temp.save(pg_temp.owner(), 1, 'cash', 'act_now', 'right'),
                    pg_temp.save(pg_temp.acct(), 1, 'stock', 'watch', 'too_harsh'), pg_temp.fb(1)),
     'ERROR AIB71 ERROR AIB71 ERROR AIB71 acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D',
     'AC-13: an answer for a rating that is not the current one (cash Healthy or Act now, stock Watch) -> AIB71, nothing stored') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('update metrics.data_gate_status set state = ''fail'', reason = ''stock_not_usable'' where business_id = %s and gate = ''G3''', pg_temp.b1()),
            $$select concat_ws(' ', pg_temp.save(pg_temp.acct(), 1, 'stock', 'healthy', 'right'), pg_temp.save(pg_temp.acct(), 1, 'margin', 'healthy', 'right'), pg_temp.fb(1))$$),
     'ERROR AIB71 ERROR AIB71 acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D',
     'AC-13: an answer on a vital that is no longer rated (G3 fails: stock and margin) -> AIB71, nothing stored') end;
-- 22023: unknown or missing answer.
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.owner(), 1, 'cash', 'watch', 'maybe'), pg_temp.save(pg_temp.owner(), 1, 'cash', 'watch', null),
                    pg_temp.save(pg_temp.owner(), 1, 'cash', 'watch', ''), pg_temp.save(pg_temp.owner(), 1, 'cash', 'watch', 'Right'), pg_temp.fb(1)),
     'ERROR 22023 ERROR 22023 ERROR 22023 ERROR 22023 acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D',
     'AC-13: an unknown answer (maybe, null, empty, Right) -> 22023, nothing stored') end;
-- AC-15 writes: sales staff, a non-member, a member of another business, anon, service_role -> 42501, nothing stored.
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.save(pg_temp.staff(), 1, 'cash', 'watch', 'right'), pg_temp.save(pg_temp.nobody(), 1, 'cash', 'watch', 'right'),
                    pg_temp.save(pg_temp.acct(), 2, 'cash', 'watch', 'right'),
                    pg_temp.as_anon($$select 'saved' from metrics.save_health_feedback('b8a00000-0000-4000-8000-000000000001', 'cash', 'watch', 'right')$$),
                    pg_temp.as_role('service_role', $$select 'saved' from metrics.save_health_feedback('b8a00000-0000-4000-8000-000000000001', 'cash', 'watch', 'right')$$),
                    pg_temp.fb(1), '#', pg_temp.fb(2)),
     'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D # owner:cash:1:watch:right:D',
     'AC-15: sales staff, a non-member, a member of another business, anon and service_role cannot answer (42501); nothing stored') end;

-- ============================================================================================================
-- AC-10: a vital that is not rated gives its reason only: figures as vital_answer gives them (empty), history [],
-- range null, answer null even though an answer is stored (owner: cash Watch, stock Healthy)
-- ============================================================================================================
create function pg_temp.hidden(p_vital text) returns text language sql as $$
  select pg_temp.dsum(pg_temp.hd(1, p_vital)) || ' figures:' || coalesce((pg_temp.hd(1, p_vital)->'figures')::text, 'missing')
      || ' history:' || coalesce((pg_temp.hd(1, p_vital)->'history')::text, 'missing') || ' range:' || coalesce((pg_temp.hd(1, p_vital)->'range')::text, 'missing')
      || ' answer:' || coalesce((pg_temp.hd(1, p_vital)->'answer')::text, 'missing') $$;
select skip('hosted: no rows are written', 5) where pg_temp.hosted();
select is(pg_temp.in_variant(v.change, format('select pg_temp.hidden(%L) || '' | '' || pg_temp.fb(1)', v.vital)),
          v.st || '/NULL/NULL/NULL/NULL/0k/NULL figures:{} history:[] range:null answer:null | '
          'acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D', v.descr)
  from (values
    (1, format('update metrics.data_gate_status set state = ''fail'', reason = ''stock_not_usable'' where business_id = %s and gate = ''G3''', pg_temp.b1()),
        'stock', 'not_enough_data/G3_stock_not_usable', 'AC-10: stock not rated (G3 fails) -> reason only; the stored answer is kept but not given'),
    (2, format('update app.area_result set passed = false, issue_count = 1 where link_id = %L and area = ''cash_bank''', pg_temp.h_lnk(1)),
        'cash', 'being_checked/check_failed', 'AC-10: cash being checked (its area failed) -> reason only, no history, no answer'),
    (3, format('update app.mapping_state set mapped_as_of = now() - interval ''49 hours'' where link_id = %L', pg_temp.h_lnk(1)),
        'stock', 'being_checked/too_old', 'AC-10: Tally not synced for 48 h -> stock gives its reason only'),
    (4, format('update app.source_consent set revoked_at = now() where business_id = %s', pg_temp.b1()),
        'cash', 'no_data/no_consent', 'AC-10: consent withdrawn (before the purge) -> cash gives its reason only'),
    (5, 'delete from metrics.health_certification', 'stock', 'not_certified/NULL', 'AC-10: rules not certified -> stock gives its reason only')) v(o, change, vital, st, descr)
 where not pg_temp.hosted() order by v.o;

-- ============================================================================================================
-- AC-14: business type. Only the owner; the range changes at once; no rating or score changes.
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant('select 1', $$select concat_ws(' ', pg_temp.set_type(pg_temp.owner(), 1, 'retailer'),
              pg_temp.q('select business_type::text from app.business where id = ''b8a00000-0000-4000-8000-000000000001'''), pg_temp.hd(1, 'stock')->>'business_type',
              '#', pg_temp.all4(1, 'pg_temp.rng'), '#', pg_temp.vitals(1), '#', pg_temp.fb(1))$$),
     'set retailer retailer # cash=null margin=14-17 percent likely collections=0-9 days likely stock=65-135 days likely # '
     'cash:watch/15 margin:healthy/25 collections:watch/15 stock:healthy/25 # 80|healthy|4 # '
     'acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D',
     'AC-14: the owner sets retailer: the retail ranges show at once; ratings, points, score and answers are unchanged') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant('select 1', $$select concat_ws(' ', pg_temp.set_type(pg_temp.owner(), 1, 'distributor_retailer'), pg_temp.all4(1, 'pg_temp.rng'), '#', pg_temp.vitals(1))$$),
     'set cash=null margin=null collections=null stock=null # cash:watch/15 margin:healthy/25 collections:watch/15 stock:healthy/25 # 80|healthy|4',
     'AC-14: the owner sets distributor_retailer: no range at all, ratings unchanged') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.set_type(pg_temp.acct(), 1, 'retailer'), pg_temp.set_type(pg_temp.staff(), 1, 'retailer'),
                    pg_temp.set_type(pg_temp.nobody(), 1, 'retailer'), pg_temp.set_type(pg_temp.acct(), 2, 'distributor'),
                    pg_temp.as_anon($$select 'set' from metrics.set_business_type('b8a00000-0000-4000-8000-000000000001', 'retailer')$$),
                    pg_temp.as_role('service_role', $$select 'set' from metrics.set_business_type('b8a00000-0000-4000-8000-000000000001', 'retailer')$$),
                    pg_temp.q('select string_agg(business_type::text, '','' order by id) from app.business where id in (pg_temp.h_biz(1), pg_temp.h_biz(2))')),
     'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 distributor,retailer',
     'AC-14/AC-15: the accountant, sales staff, a non-member, a member of another business, anon and service_role cannot change the type (42501)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is((select case when r like 'ERROR 42883%' then r else left(r, 5) end from pg_temp.set_type(pg_temp.owner(), 1, null) r) || ' ' || pg_temp.q('select business_type::text from app.business where id = pg_temp.h_biz(1)'),
     'ERROR distributor', 'AC-14: a null type is refused, even from the owner (any error but a missing function); the type is unchanged') end;

-- ============================================================================================================
-- Purge: answers go with the link's published mapping (consent withdrawn -> step 3's purge), the business, the user
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('update app.source_consent set revoked_at = now() where business_id = %s', pg_temp.b1()),
            $$select concat_ws(' ', pg_temp.fb(1), '->', (cdm.purge_link('18a00000-0000-4000-8000-000000000001') >= 0)::text,
                               pg_temp.q('select count(*)::text from app.mapping_state where link_id = ''18a00000-0000-4000-8000-000000000001'''), pg_temp.fb(1), '#', pg_temp.fb(2))$$),
     'acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D t11:margin:1:healthy:right:D -> true 0 none # owner:cash:1:watch:right:D',
     'AC-15: consent withdrawn: the purge removes the link''s published mapping and with it every answer of that business; case 2 keeps its own') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('delete from app.source_consent where business_id = %1$s; delete from app.business where id = %1$s', pg_temp.b1()),
                             'select pg_temp.fb(1) || '' # '' || pg_temp.fb(2)'),
     'none # owner:cash:1:watch:right:D',
     'purge: deleting the business (after its consent records, which app.source_consent keeps on delete) deletes its answers; another business keeps its own') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.in_variant(format('delete from auth.users where id = %L', pg_temp.t11()), 'select pg_temp.fb(1)'),
     'acct:cash:1:watch:too_soft:D owner:cash:1:watch:too_harsh:D owner:stock:1:healthy:right:D',
     'purge: deleting a user deletes their answers (t11''s margin answer) and nobody else''s') end;

select * from finish();
rollback;
