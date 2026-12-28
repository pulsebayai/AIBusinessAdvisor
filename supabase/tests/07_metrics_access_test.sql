-- 04a metrics-and-gates, plan steps 4 (M1 and access) and 5 (M3 seed, pgTAP part): spec AC-9 to AC-12, AC-17 (the
-- cascade part), §Rules "Statuses", §Certification; the exact SQL is design/m1-metrics_control.sql.
-- No calculation here (M2 is not built): metric_run, metric_snapshot and data_gate_status rows are seeded in this
-- rolled-back transaction as refresh_link will leave them, beside step 3's published state (app.source_link,
-- source_consent, replica_state, mapping_state, area_result), one business + link per case.
-- Statuses, first match wins (spec §Rules): not_certified → being_checked | no_data (step 3's answer for the areas
--   used; ranks 1-8 also stop a metric with no area) → pending (no current run: another mapping run, or the IST date
--   of mapped_as_of moved) → off (a gate that is not pass/partial, or no gate row) → no_value → ok.
--   Each status alone and each neighbouring pair (the earlier one wins): not_certified + being_checked,
--   being_checked + pending, pending + off, off + no_value.
-- Test definitions (codes t_*, inserted here, so nothing depends on the seed; areas | gates | certification):
--   t_plain v2 sales | - | certified CA-1 (v1 not current) · t_bills bills | G1 | certified · t_g34 stock | G3,G4 |
--   certified · t_gnull bills | G1 | certified, value null · t_noarea none | - | certified · t_null sales | - |
--   certified, value null · t_prov sales | - | provisional OWNER-1 · t_uncert sales | - | none · t_revoked sales | - |
--   certified, revoked · t_both sales | - | provisional + certified · t_unknown sales + an area step 3 does not know.
-- Case seeds (pg_temp.seed): all 7 areas pass, consent open, replica trusted, mapping run 701 published at
--   mapped_as_of (default 1 h ago); one ok metric_run for run 701 at the IST date of mapped_as_of; one business
--   snapshot per t_* code; gates G1 pass, G2 needs_confirmation, G3 pass, G4 pass. Options: sample (is_sample),
--   fail_<area>, too_old (mapped_as_of 49 h ago), revoked (consent), run_old (the metric run is for mapping run 700).
-- Users (fixture): owner a…01 (every case), accountant a…02 and sales_staff a…03 (case 1 only), nomember a…04.
-- Helpers return the value as text or 'ERROR <sqlstate>', so a missing object fails its own named assertion.
-- Hosted dev (`app.test_target = 'hosted'`): structure, privileges, API-role denials and the seed run there; every
-- case that writes rows skips with the reason.
-- Step 5 (M3 seed) assertions come last: one current version for each of the 35 codes, all provisional OWNER-1.
-- Ids: business be70…NNN, link de70…NNN, company 5ce7…NNN (not a stub company: nothing is pulled), NNN = case.
begin;
\ir fixtures/provisional_only.psql
select plan(65);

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

create function pg_temp.biz(p_n int) returns uuid language sql immutable as $$
  select ('be700000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
create function pg_temp.lnk(p_n int) returns uuid language sql immutable as $$
  select ('de700000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;

-- Privileges a role holds on a relation (effective), ','-joined in a fixed order; '-' if none; 'missing' if absent.
create function pg_temp.privs(p_role text, p_rel text) returns text language sql stable as $$
  select case when to_regclass(p_rel) is null then 'missing' else
    coalesce((select string_agg(p, ',' order by o) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                                                      'REFERENCES', 'TRIGGER']) with ordinality u(p, o)
               where has_table_privilege(p_role, to_regclass(p_rel), p)), '-') end $$;

-- One function's shape, as 06_cdm_shape_test: '<arguments> -> <result>|<volatility>|<definer|invoker>|<sp ok|sp missing>
-- |<owner>|<PUBLIC|no PUBLIC>|api <API roles with effective EXECUTE, or none>|acl <every EXECUTE grantee, owner included>'.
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

-- One metric of one case through metric_answer (the job path, as postgres):
-- '<status>|<reason>|<value>|<comparison_value>|<comparison_basis>|<as_of_date set/NULL>|<source_as_of set/NULL>'.
create function pg_temp.ans(p_n int, p_code text) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|', status, coalesce(reason, 'NULL'), coalesce(value::text, 'NULL'),
      coalesce(comparison_value::text, 'NULL'), coalesce(comparison_basis, 'NULL'),
      case when as_of_date is null then 'NULL' else 'set' end, case when source_as_of is null then 'NULL' else 'set' end)
    from metrics.metric_answer(%L::uuid) where code = %L$f$, pg_temp.biz(p_n), p_code)) $$;
-- Status and reason only, for several codes: '<code>:<status>/<reason>' joined by ' '.
create function pg_temp.sts(p_n int, p_codes text[]) returns text language sql as $$
  select pg_temp.q(format($f$select string_agg(code || ':' || status || '/' || coalesce(reason, 'NULL'), ' ' order by code)
    from metrics.metric_answer(%L::uuid) where code = any (%L::text[])$f$, pg_temp.biz(p_n), p_codes)) $$;

-- ============================================================================================================
-- Structure and privileges (also on hosted)
-- ============================================================================================================
select has_role('metrics_job', 'Role metrics_job should exist');
select is(pg_temp.q($$select concat_ws('|', rolcanlogin, rolinherit, rolsuper, rolcreaterole, rolcreatedb, rolbypassrls, rolreplication)
                     from pg_roles where rolname = 'metrics_job'$$),
  'f|f|f|f|f|f|f', 'metrics_job is nologin, noinherit, not superuser, no createrole/createdb, no bypassrls, no replication');
select is(pg_temp.q($$select coalesce(string_agg(distinct m.roleid::regrole::text || '>' || m.member::regrole::text, ','), 'none')
                     from pg_auth_members m where m.roleid = 'metrics_job'::regrole or m.member = 'metrics_job'::regrole$$),
  'metrics_job>postgres', 'metrics_job is granted to postgres only and is a member of no role');
select is(pg_temp.q($$select string_agg(s || ':' || has_schema_privilege('metrics_job', s, 'USAGE')::text, ' ' order by o)
                     from unnest(array['app', 'metrics', 'cdm', 'src_tally', 'replica_dblink', 'auth']) with ordinality u(s, o)$$)
          || ' create:' || pg_temp.q($$select has_schema_privilege('metrics_job', 'metrics', 'CREATE')::text$$),
  'app:true metrics:true cdm:true src_tally:false replica_dblink:false auth:false create:false',
  'metrics_job: USAGE on app, metrics and cdm only (never src_tally, replica_dblink, auth); no CREATE on metrics');

-- AC-10: the sample flag.
select is(pg_temp.q($$select format_type(a.atttypid, a.atttypmod) || case when a.attnotnull then ' NN' else '' end || ' default '
                            || pg_get_expr(d.adbin, d.adrelid)
                       from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                      where a.attrelid = 'app.business'::regclass and a.attname = 'is_sample' and not a.attisdropped$$),
  'boolean NN default false', 'AC-10: app.business.is_sample is boolean not null default false');
select is(pg_temp.q($$select string_agg(r || ':' || has_column_privilege(r, 'app.business', 'is_sample', 'INSERT')::text || '/'
                                         || has_column_privilege(r, 'app.business', 'is_sample', 'UPDATE')::text, ' ' order by o)
                       from unnest(array['anon', 'authenticated', 'service_role', 'metrics_job']) with ordinality u(r, o)$$),
  'anon:false/false authenticated:false/false service_role:false/false metrics_job:false/false',
  'AC-10: no API role (anon, authenticated, service_role) and not metrics_job may INSERT or UPDATE app.business.is_sample');

-- The five tables.
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select relrowsecurity::text from pg_class where oid = to_regclass('metrics.' || t)), 'missing'),
                       ' ' order by t) from unnest(array['data_gate_status', 'metric_certification', 'metric_definition', 'metric_run', 'metric_snapshot']) t$$),
  'data_gate_status:true metric_certification:true metric_definition:true metric_run:true metric_snapshot:true',
  'the five metrics tables exist with row level security on');
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select string_agg(format('%s %s %s %s %s', policyname, cmd, roles::text, qual, with_check), ';' order by policyname)
                                                               from pg_policies where schemaname = 'metrics' and tablename = t), 'none'), ' | ' order by t)
                       from unnest(array['data_gate_status', 'metric_certification', 'metric_definition', 'metric_run', 'metric_snapshot']) t$$),
  (select string_agg(t || ':metrics_job_all ALL {metrics_job} true true', ' | ' order by t)
     from unnest(array['data_gate_status', 'metric_certification', 'metric_definition', 'metric_run', 'metric_snapshot']) t),
  'each of the five tables has exactly one policy, metrics_job_all (ALL, to metrics_job, using/check true)');
select is(pg_temp.q($$select string_agg(t || ' ' || r || ':' || pg_temp.privs(r, 'metrics.' || t), ', ' order by t, o)
                       from unnest(array['data_gate_status', 'metric_certification', 'metric_definition', 'metric_run', 'metric_snapshot']) t
                      cross join unnest(array['anon', 'authenticated', 'service_role']) with ordinality u(r, o)$$),
  (select string_agg(t || ' ' || r || ':-', ', ' order by t, o)
     from unnest(array['data_gate_status', 'metric_certification', 'metric_definition', 'metric_run', 'metric_snapshot']) t
    cross join unnest(array['anon', 'authenticated', 'service_role']) with ordinality u(r, o)),
  'AC-11: anon, authenticated and service_role hold no privilege on any of the five metrics tables');
select is(pg_temp.q($$select string_agg(t || ':' || pg_temp.privs('metrics_job', 'metrics.' || t), ' ' order by t)
                       from unnest(array['data_gate_status', 'metric_certification', 'metric_definition', 'metric_run', 'metric_snapshot']) t$$),
  'data_gate_status:SELECT,INSERT,UPDATE,DELETE metric_certification:SELECT metric_definition:SELECT '
  'metric_run:SELECT,INSERT,UPDATE,DELETE metric_snapshot:SELECT,INSERT,UPDATE,DELETE',
  'metrics_job reads definitions and certifications, and writes runs, snapshots and gates (no TRUNCATE)');
select is(pg_temp.q($$select string_agg(f, '; ' order by f collate "C") from (select format('%s(%s)>%s:%s', c.conrelid::regclass,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n), c.confrelid::regclass, c.confdeltype) f
                     from pg_constraint c join pg_class t on t.oid = c.conrelid
                    where t.relnamespace = 'metrics'::regnamespace and c.contype = 'f') s$$),
  'metrics.action(business_id)>app.business:c; metrics.action(link_id)>app.mapping_state:c; '   -- 06a's ten
  'metrics.action(method_version)>metrics.action_method:a; metrics.action_certification(version)>metrics.action_method:a; '
  'metrics.action_driver(action_id)>metrics.action:c; metrics.action_event(action_id)>metrics.action:c; '
  'metrics.action_event(actor)>auth.users:n; metrics.action_plan_state(link_id)>app.mapping_state:c; '
  'metrics.action_record(action_id)>metrics.action:c; metrics.action_record(method_version)>metrics.action_method:a; '
  'metrics.data_gate_status(business_id)>app.business:c; metrics.data_gate_status(run_id)>metrics.metric_run:c; '
  'metrics.health_certification(version)>metrics.health_method:a; '   -- 05a's four
  'metrics.health_feedback(business_id)>app.business:c; metrics.health_feedback(link_id)>app.mapping_state:c; '   -- 05b's four
  'metrics.health_feedback(method_version)>metrics.health_method:a; metrics.health_feedback(user_id)>auth.users:c; '
  'metrics.health_snapshot(business_id)>app.business:c; metrics.health_snapshot(link_id)>app.mapping_state:c; '
  'metrics.health_snapshot(method_version)>metrics.health_method:a; '
  'metrics.insight_certification(version)>metrics.insight_method:a; '   -- 06c's one
  'metrics.metric_certification(code,version)>metrics.metric_definition:a; '
  'metrics.metric_run(business_id)>app.business:c; metrics.metric_run(link_id)>app.mapping_state:c; '
  'metrics.metric_snapshot(business_id)>app.business:c; metrics.metric_snapshot(code,version)>metrics.metric_definition:a; '
  'metrics.metric_snapshot(run_id)>metrics.metric_run:c',
  'AC-17: foreign keys in metrics as M1: runs cascade from app.mapping_state (the purge signal) and app.business; snapshots and gates from their run');
select is(pg_temp.q($$select 'gate {' || array_to_string(enum_range(null::metrics.gate)::text[], ',') || '}'$$)
          || ' ' || pg_temp.q($$select 'gate_state {' || array_to_string(enum_range(null::metrics.gate_state)::text[], ',') || '}'$$)
          || ' ' || pg_temp.q($$select 'cert_level {' || array_to_string(enum_range(null::metrics.cert_level)::text[], ',') || '}'$$),
  'gate {G1,G2,G3,G4} gate_state {pass,partial,fail,needs_confirmation,not_applicable} cert_level {provisional,certified}',
  'enum types metrics.gate, gate_state and cert_level with the labels in M1 order (certified sorts after provisional)');

-- Read access to step 3's records: exactly the policies and privileges M1 adds.
select is(pg_temp.q($$select string_agg(format('%s.%s %s %s %s %s', schemaname, tablename, cmd, roles::text, qual, with_check), '; '
                                         order by schemaname, tablename)
                       from pg_policies where policyname = 'metrics_job_read' or 'metrics_job' = any (roles)
                        and schemaname <> 'metrics'$$),
  'app.area_result SELECT {metrics_job} true ; app.business SELECT {metrics_job} true ; app.mapping_state SELECT {metrics_job} true ; '
  'app.replica_state SELECT {metrics_job} true ; app.source_link SELECT {metrics_job} true ; cdm.bill SELECT {metrics_job} true ; '
  'cdm.bill_allocation SELECT {metrics_job} true ; cdm.item SELECT {metrics_job} true ; cdm.ledger SELECT {metrics_job} true ; '
  'cdm.stock_movement SELECT {metrics_job} true ; cdm.voucher SELECT {metrics_job} true ; cdm.voucher_line SELECT {metrics_job} true ',
  'metrics_job_read (SELECT, to metrics_job, using true, no check) on exactly the 12 tables in M1, and no other metrics_job policy outside metrics');
select is(pg_temp.q($$select string_agg(t || ':' || pg_temp.privs('metrics_job', t), ' ' order by t)
                       from unnest(array['app.area_result', 'app.business', 'app.mapping_state', 'app.replica_state', 'app.source_link',
                                         'cdm.bill', 'cdm.bill_allocation', 'cdm.cash_account', 'cdm.item', 'cdm.ledger', 'cdm.party',
                                         'cdm.stock_movement', 'cdm.voucher', 'cdm.voucher_line',
                                         'app.membership', 'app.source_consent', 'cdm.area_check', 'cdm.check_issue',
                                         'cdm.mapping_link_run', 'cdm.mapping_run']) t$$),
  'app.area_result:SELECT app.business:SELECT app.mapping_state:SELECT app.membership:- app.replica_state:SELECT '
  'app.source_consent:- app.source_link:SELECT cdm.area_check:- cdm.bill:SELECT cdm.bill_allocation:SELECT '
  'cdm.cash_account:SELECT cdm.check_issue:- cdm.item:SELECT cdm.ledger:SELECT cdm.mapping_link_run:- cdm.mapping_run:- '
  'cdm.party:SELECT cdm.stock_movement:SELECT cdm.voucher:SELECT cdm.voucher_line:SELECT',
  'metrics_job holds only SELECT on step 3''s records, views and state tables, and nothing on membership, consent or cdm history');
select is(pg_temp.q($$select string_agg(f || ':' || has_function_privilege('metrics_job', f, 'EXECUTE')::text, ' ' order by o)
                       from unnest(array['app.area_status(uuid,timestamptz)', 'app.consent_open(uuid)', 'app.cdm_mapping_version()',
                                         'cdm.item_valuation(uuid,date)', 'metrics.current_run(uuid)', 'metrics.metric_answer(uuid)',
                                         'metrics.business_metrics(uuid,text[])', 'metrics.data_checks(uuid)', 'cdm.map_link(bigint,uuid,text)',
                                         'cdm.purge_link(uuid)']) with ordinality u(f, o)$$),
  'app.area_status(uuid,timestamptz):true app.consent_open(uuid):true app.cdm_mapping_version():true cdm.item_valuation(uuid,date):true '
  'metrics.current_run(uuid):true metrics.metric_answer(uuid):true metrics.business_metrics(uuid,text[]):false '
  'metrics.data_checks(uuid):false cdm.map_link(bigint,uuid,text):false cdm.purge_link(uuid):false',
  'metrics_job executes step 3''s 4 read functions, current_run and metric_answer; not the app functions or step 3''s writers');

-- The four functions.
select is(pg_temp.fn('metrics.current_run(uuid)'),
  'p_business_id uuid -> TABLE(run_id bigint, as_of_date date, is_current boolean)|s|definer|sp ok|postgres|no PUBLIC|api none|acl metrics_job,postgres',
  'AC-11: metrics.current_run: stable, definer, search_path '''', owner postgres, EXECUTE metrics_job only (no API role)');
select is(pg_temp.fn('metrics.metric_answer(uuid)'),
  'p_business_id uuid -> TABLE(code text, version integer, label text, unit text, status text, reason text, certification text, '
  'value numeric, comparison_value numeric, comparison_basis text, as_of_date date, source_as_of timestamp with time zone)'
  '|s|definer|sp ok|postgres|no PUBLIC|api none|acl metrics_job,postgres',
  'AC-11: metrics.metric_answer: stable, definer, search_path '''', owner postgres, EXECUTE metrics_job only (no API role)');
select is(pg_temp.fn('metrics.business_metrics(uuid,text[])'),
  'p_business_id uuid, p_codes text[] DEFAULT NULL::text[] -> TABLE(code text, version integer, label text, unit text, status text, '
  'reason text, certification text, value numeric, comparison_value numeric, comparison_basis text, as_of_date date, '
  'source_as_of timestamp with time zone)|s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-11: metrics.business_metrics: stable, definer, search_path '''', owner postgres, EXECUTE authenticated only (not anon, service_role)');
select is(pg_temp.fn('metrics.data_checks(uuid)'),
  'p_business_id uuid -> TABLE(gate text, state text, reason text, measures jsonb, as_of_date date, is_current boolean)'
  '|s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-11: metrics.data_checks: stable, definer, search_path '''', owner postgres, EXECUTE authenticated only (not anon, service_role)');

-- AC-11 in practice: the API roles reach no table and no internal function (no rows needed).
select is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.metric_snapshot$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.metric_definition$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.metric_answer('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.current_run('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_anon($$select count(*)::text from metrics.data_gate_status$$),
    pg_temp.as_anon($$select count(*)::text from metrics.metric_answer('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.metric_run$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.metric_certification$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.metric_answer('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.business_metrics('b0000000-0000-4000-8000-000000000001')$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-11: authenticated, anon and service_role cannot read the tables or call metric_answer/current_run (service_role not business_metrics either): 42501');

-- ============================================================================================================
-- Setup (local): test definitions and cases
-- ============================================================================================================
-- Seeds case p_n (see header). Inputs only; expected values are literals below, never derived from them.
create function pg_temp.seed(p_n int, p_opts text[] default '{}', p_as_of timestamptz default now() - interval '1 hour')
returns text language plpgsql as $$
declare b uuid := pg_temp.biz(p_n); l uuid := pg_temp.lnk(p_n); run bigint;
  mas timestamptz := case when 'too_old' = any (p_opts) then now() - interval '49 hours' else p_as_of end;
begin
  insert into app.business (id, name, sector, business_type, state_code)
    values (b, format('Metrics Case %s (test)', lpad(p_n::text, 3, '0')), 'electronics', 'retailer', 'KA');
  if 'sample' = any (p_opts) then update app.business set is_sample = true where id = b; end if;
  insert into app.membership (business_id, user_id, role) values (b, 'a0000000-0000-4000-8000-000000000001', 'owner');
  insert into app.source_link (id, business_id, source_system, source_company_id, sector, linked_at)
    values (l, b, 'tally', ('5ce70000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid, 'electronics', now() - interval '10 days');
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_at, revoked_at)
    values (b, 'tally', 'test-v1', now() - interval '10 days', case when 'revoked' = any (p_opts) then now() end);
  insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
                                 last_trusted_at, trusted_as_of)
    values (l, b, 601, now() - interval '1 minute', 'trusted', mas, now() - interval '2 minutes', mas);
  insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status,
                                 src_fingerprint, published_run_id, published_version, published_at, mapped_replica_run_id, mapped_as_of)
    values (l, b, 601, 701, now() - interval '30 seconds', 'mapped', '{}'::jsonb, 701, app.cdm_mapping_version(),
            now() - interval '30 seconds', 601, mas);
  insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
    select l, b, a, not (('fail_' || a) = any (p_opts)), null, case when ('fail_' || a) = any (p_opts) then 2 else 0 end,
           701, now() - interval '30 seconds'
      from unnest(array['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'stock', 'other']) a;
  insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
    values (b, l, case when 'run_old' = any (p_opts) then 700 else 701 end, mas, (mas at time zone 'Asia/Kolkata')::date, 'ok',
            now() - interval '20 seconds')
    returning id into run;
  insert into metrics.metric_snapshot (business_id, code, version, as_of_date, value, comparison_value, comparison_basis,
                                       inputs, sources, source_as_of, run_id)
    select b, d.code, d.version, (mas at time zone 'Asia/Kolkata')::date, v.value, v.cmp, v.basis,
           case when v.value is null then '{"reason":"zero_divisor"}'::jsonb else '{}'::jsonb end, d.areas, mas, run
      from metrics.metric_definition d
      join (values ('t_plain', 100.50, 90.25, 'prev_3m'), ('t_bills', 7, null, 'none'), ('t_g34', 3, null, 'none'),
                   ('t_gnull', null, null, 'none'), ('t_noarea', 1, null, 'none'), ('t_null', null, null, 'none'),
                   ('t_prov', 5, null, 'none'), ('t_uncert', 6, null, 'none'), ('t_revoked', 8, null, 'none'),
                   ('t_both', 9, null, 'none'), ('t_unknown', 10, null, 'none')) v(code, value, cmp, basis) on v.code = d.code
     where d.is_current;
  insert into metrics.data_gate_status (business_id, gate, state, reason, measures, run_id) values
    (b, 'G1', 'pass', 'ok', '{}', run), (b, 'G2', 'needs_confirmation', 'needs_owner_confirmation', '{}', run),
    (b, 'G3', 'pass', 'ok', '{}', run), (b, 'G4', 'pass', 'ok', '{}', run);
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.defs() returns text language plpgsql as $$
begin
  insert into metrics.metric_definition (code, version, label, unit, definition, definition_sha, areas, gates, is_current)
  select c, ver, 'Test ' || c, 'inr', jsonb_build_object('code', c, 'version', ver), md5(c || ver) || md5(ver || c), ar::text[], g::metrics.gate[], cur
    from (values ('t_plain', 1, '{sales}', '{}', false), ('t_plain', 2, '{sales}', '{}', true), ('t_bills', 1, '{bills}', '{G1}', true),
                 ('t_g34', 1, '{stock}', '{G3,G4}', true), ('t_gnull', 1, '{bills}', '{G1}', true), ('t_noarea', 1, '{}', '{}', true),
                 ('t_null', 1, '{sales}', '{}', true), ('t_prov', 1, '{sales}', '{}', true), ('t_uncert', 1, '{sales}', '{}', true),
                 ('t_revoked', 1, '{sales}', '{}', true), ('t_both', 1, '{sales}', '{}', true),
                 ('t_unknown', 1, '{sales,nosuch_area}', '{}', true)) v(c, ver, ar, g, cur);
  insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on, revoked_on)
  select c, ver, lvl::metrics.cert_level, ref, date '2026-12-24', rev
    from (values ('t_plain', 1, 'certified', 'CA-1', null::date), ('t_plain', 2, 'certified', 'CA-1', null),
                 ('t_bills', 1, 'certified', 'CA-1', null), ('t_g34', 1, 'certified', 'CA-1', null),
                 ('t_gnull', 1, 'certified', 'CA-1', null), ('t_noarea', 1, 'certified', 'CA-1', null),
                 ('t_null', 1, 'certified', 'CA-1', null), ('t_prov', 1, 'provisional', 'OWNER-1', null),
                 ('t_revoked', 1, 'certified', 'CA-1', date '2026-12-25'), ('t_both', 1, 'provisional', 'OWNER-1', null),
                 ('t_both', 1, 'certified', 'CA-1', null), ('t_unknown', 1, 'certified', 'CA-1', null)) v(c, ver, lvl, ref, rev);
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Start of today in IST, as a timestamptz (case 9 moves mapped_as_of across it).
create function pg_temp.ist_midnight() returns timestamptz language sql stable as $$
  select date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata' $$;

select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.defs(),
    pg_temp.seed(1), pg_temp.seed(2, '{sample}'), pg_temp.seed(3, '{fail_sales}'), pg_temp.seed(4, '{too_old}'),
    pg_temp.seed(5), pg_temp.seed(6, '{revoked}'), pg_temp.seed(7, '{run_old}'), pg_temp.seed(8, '{run_old,fail_sales}'),
    pg_temp.seed(9, '{}', pg_temp.ist_midnight() - interval '1 second'), pg_temp.seed(10), pg_temp.seed(11), pg_temp.seed(12),
    pg_temp.seed(13)),
  'ok ok ok ok ok ok ok ok ok ok ok ok ok ok', 'setup: 12 test definitions with certifications, cases 1-13 seeded') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$
    insert into app.membership (business_id, user_id, role) values
      ('be700000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'accountant'),
      ('be700000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003', 'sales_staff')
    returning 'ok'$$), 'ok', 'setup: case 1 also has accountant a…02 and sales_staff a…03') end;

-- ============================================================================================================
-- Statuses, one each (case 1: everything usable and current, a normal business)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(1, 't_plain'), 'ok|NULL|100.50|90.25|prev_3m|set|set',
          'ok: value, comparison value and basis, as_of_date and source_as_of are returned') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select concat_ws('|', a.version, a.label, a.unit, a.certification,
                              a.as_of_date = (m.mapped_as_of at time zone 'Asia/Kolkata')::date, a.source_as_of = m.mapped_as_of)
                       from metrics.metric_answer('be700000-0000-4000-8000-000000000001') a
                       join app.mapping_state m on m.link_id = 'de700000-0000-4000-8000-000000000001'
                      where a.code = 't_plain'$$),
     '2|Test t_plain|inr|certified|t|t',
     'ok: only the current version (2), its label, unit and certification; as_of_date = IST date of mapped_as_of; source_as_of = mapped_as_of') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select count(*) || ' rows, ' || count(distinct code) || ' codes'
                       from metrics.metric_answer('be700000-0000-4000-8000-000000000001') where code like 't\_%'$$),
     '11 rows, 11 codes', 'metric_answer gives one row per current definition (11 test codes, t_plain v1 not current)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(1, 't_null'), 'no_value|NULL|NULL|NULL|NULL|NULL|NULL', 'no_value: a stored null value, nothing else returned') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(1, 't_noarea'), 'ok|NULL|1|NULL|none|set|set', 'ok: a metric that needs no area, comparison basis none') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(1, 't_unknown'), 'being_checked|unknown_area|NULL|NULL|NULL|NULL|NULL',
          'being_checked: an area step 3 does not know counts as not usable (unknown_area)') end;

-- AC-10: certification.
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.ans(1, 't_uncert'), pg_temp.ans(1, 't_revoked'), pg_temp.ans(1, 't_prov')),
     'not_certified|NULL|NULL|NULL|NULL|NULL|NULL not_certified|NULL|NULL|NULL|NULL|NULL|NULL not_certified|NULL|NULL|NULL|NULL|NULL|NULL',
     'AC-10: uncertified, revoked, and provisional on a normal business are not_certified with no value') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select string_agg(code || ':' || coalesce(certification, 'NULL'), ' ' order by code)
                       from metrics.metric_answer('be700000-0000-4000-8000-000000000001')
                      where code in ('t_both', 't_prov', 't_revoked', 't_uncert')$$),
     't_both:certified t_prov:provisional t_revoked:NULL t_uncert:NULL',
     'AC-10: certification column = the highest unrevoked level (certified beats provisional); none when revoked or absent') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(1, 't_both'), 'ok|NULL|9|NULL|none|set|set', 'AC-10: provisional plus certified on a normal business is ok') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.ans(2, 't_prov'), pg_temp.ans(2, 't_uncert'), pg_temp.ans(2, 't_revoked')),
     'ok|NULL|5|NULL|none|set|set not_certified|NULL|NULL|NULL|NULL|NULL|NULL not_certified|NULL|NULL|NULL|NULL|NULL|NULL',
     'AC-10: on an is_sample business provisional is ok; uncertified and revoked stay not_certified') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select string_agg(code || ':' || certification, ' ' order by code)
                       from metrics.metric_answer('be700000-0000-4000-8000-000000000002') where code = 't_prov'$$),
     't_prov:provisional', 'AC-10: the sample business sees the provisional label') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
      $$update app.business set is_sample = true where id = 'be700000-0000-4000-8000-000000000013' returning 'updated'$$),
    pg_temp.as_anon($$update app.business set is_sample = true where id = 'be700000-0000-4000-8000-000000000013' returning 'updated'$$),
    pg_temp.as_role('service_role', $$update app.business set is_sample = true where id = 'be700000-0000-4000-8000-000000000013' returning 'updated'$$),
    pg_temp.as_role('service_role', $$insert into app.business (name, sector, business_type, state_code, is_sample)
                                      values ('Sample Attempt (test)', 'electronics', 'retailer', 'KA', true) returning 'inserted'$$),
    pg_temp.q($$select is_sample::text from app.business where id = 'be700000-0000-4000-8000-000000000013'$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 false',
  'AC-10: the owner (authenticated), anon and service_role cannot set is_sample by update or insert (42501); it stays false') end;

-- ============================================================================================================
-- AC-9: areas not usable (next read, no recalculation); other areas unaffected
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.ans(3, 't_plain'), pg_temp.ans(3, 't_bills'), pg_temp.ans(3, 't_noarea')),
     'being_checked|check_failed|NULL|NULL|NULL|NULL|NULL ok|NULL|7|NULL|none|set|set ok|NULL|1|NULL|none|set|set',
     'AC-9: sales failed its check: the sales metric is being_checked with no value; bills and no-area metrics stay ok') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.sts(4, array['t_bills', 't_noarea', 't_plain']),
     't_bills:being_checked/too_old t_noarea:being_checked/too_old t_plain:being_checked/too_old',
     'AC-9: Tally sync over 48 h: every metric, including one with no area, is being_checked, too_old') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(4, 't_plain'), 'being_checked|too_old|NULL|NULL|NULL|NULL|NULL', 'AC-9: too_old returns no value, comparison or dates') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' -> ', pg_temp.sts(5, array['t_bills', 't_plain']),
                    pg_temp.q($$update app.area_result set passed = false, issue_count = 1
                                where link_id = 'de700000-0000-4000-8000-000000000005' and area = 'bills' returning 'bills failed'$$),
                    pg_temp.sts(5, array['t_bills', 't_plain'])),
     't_bills:ok/NULL t_plain:ok/NULL -> bills failed -> t_bills:being_checked/check_failed t_plain:ok/NULL',
     'AC-9: step 3 fails bills: the next read hides the bills metric with no recalculation (same run, same snapshots); sales unaffected') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.sts(6, array['t_bills', 't_noarea', 't_plain']), pg_temp.ans(6, 't_noarea')),
     't_bills:no_data/no_consent t_noarea:no_data/no_consent t_plain:no_data/no_consent no_data|no_consent|NULL|NULL|NULL|NULL|NULL',
     'AC-9/AC-17: consent withdrawn: every metric, including one with no area, is no_data, no_consent, with no value') end;

-- ============================================================================================================
-- pending, off, and the neighbouring pairs
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.ans(7, 't_plain'), pg_temp.sts(7, array['t_noarea'])),
     'pending|NULL|NULL|NULL|NULL|NULL|NULL t_noarea:pending/NULL',
     'pending: the last ok run is for another mapping run than the published one; no value') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' -> ', pg_temp.sts(9, array['t_plain']),
                    pg_temp.q($$update app.mapping_state set mapped_as_of = (select pg_temp.ist_midnight())
                                where link_id = 'de700000-0000-4000-8000-000000000009' returning 'date moved'$$),
                    pg_temp.sts(9, array['t_plain'])),
     't_plain:ok/NULL -> date moved -> t_plain:pending/NULL',
     'AC-13 pending: same mapping run, mapped_as_of moves from 23:59:59 to 00:00:00 IST (a new IST date): ok becomes pending') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' -> ',
    pg_temp.q($$delete from metrics.metric_snapshot where business_id = 'be700000-0000-4000-8000-000000000010' and code = 't_plain'
                 returning 'row gone'$$),
    pg_temp.sts(10, array['t_plain'])),
     'row gone -> t_plain:pending/NULL',
     'pending: a current definition with no stored row yet is not calculated, which is not the same as no_value') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.sts(3, array['t_uncert']), pg_temp.sts(3, array['t_prov'])),
     't_uncert:not_certified/NULL t_prov:not_certified/NULL',
     'pair not_certified + being_checked: not_certified wins (sales failed, the metric is uncertified or provisional on a normal business)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.sts(8, array['t_bills', 't_plain']), 't_bills:pending/NULL t_plain:being_checked/check_failed',
     'pair being_checked + pending: being_checked wins (sales failed and the run is stale); the bills metric is pending') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' -> ',
    pg_temp.q($$update metrics.data_gate_status set state = 'fail', reason = 'bills_not_usable'
                where business_id = 'be700000-0000-4000-8000-000000000007' and gate = 'G1' returning 'G1 fail'$$),
    pg_temp.sts(7, array['t_bills', 't_gnull'])),
     'G1 fail -> t_bills:pending/NULL t_gnull:pending/NULL', 'pair pending + off: pending wins (stale run and G1 failed)') end;

-- off: every gate state that is not pass or partial, and a missing gate row; pass and partial let the value through.
create function pg_temp.gate_case(p_n int, p_gate text, p_state text, p_reason text) returns text language plpgsql as $$
begin
  if p_state is null then
    delete from metrics.data_gate_status where business_id = pg_temp.biz(p_n) and gate = p_gate::metrics.gate;
  else
    update metrics.data_gate_status set state = p_state::metrics.gate_state, reason = p_reason
     where business_id = pg_temp.biz(p_n) and gate = p_gate::metrics.gate;
  end if;
  return pg_temp.sts(p_n, array['t_bills', 't_gnull']);
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.gate_case(10, 'G1', 'pass', 'ok'), 't_bills:ok/NULL t_gnull:no_value/NULL',
          'G1 pass: the gated metric is ok; the gated null value is no_value') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.gate_case(10, 'G1', 'partial', 'ok'), 't_bills:ok/NULL t_gnull:no_value/NULL', 'G1 partial: as pass') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.gate_case(10, 'G1', 'fail', 'bills_not_usable'), 't_bills:off/G1_bills_not_usable t_gnull:off/G1_bills_not_usable',
          'G1 fail: off, reason <gate>_<reason>; pair off + no_value: off wins') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.gate_case(10, 'G1', 'needs_confirmation', 'needs_owner_confirmation'),
          't_bills:off/G1_needs_owner_confirmation t_gnull:off/G1_needs_owner_confirmation', 'G1 needs_confirmation: off') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.gate_case(10, 'G1', 'not_applicable', 'no_credit_sales'),
          't_bills:off/G1_no_credit_sales t_gnull:off/G1_no_credit_sales', 'G1 not_applicable: off, and the reason says why') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.gate_case(10, 'G1', null, null), 't_bills:off/G1_not_checked t_gnull:off/G1_not_checked',
          'no G1 row at all: off, G1_not_checked') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.ans(10, 't_bills'), 'off|G1_not_checked|NULL|NULL|NULL|NULL|NULL', 'off returns no value, comparison or dates') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' -> ', pg_temp.sts(10, array['t_g34']),
                    pg_temp.q($$update metrics.data_gate_status set state = 'fail', reason = 'cost_coverage_low'
                                where business_id = 'be700000-0000-4000-8000-000000000010' and gate = 'G4' returning 'G4 fail'$$),
                    pg_temp.sts(10, array['t_g34']),
                    pg_temp.q($$update metrics.data_gate_status set state = 'fail', reason = 'stock_not_usable'
                                where business_id = 'be700000-0000-4000-8000-000000000010' and gate = 'G3' returning 'G3 fail'$$),
                    pg_temp.sts(10, array['t_g34'])),
     't_g34:ok/NULL -> G4 fail -> t_g34:off/G4_cost_coverage_low -> G3 fail -> t_g34:off/G3_stock_not_usable',
     'two gates: G3 and G4 pass → ok; G4 failing alone hides it; with both failing the reason names G3 (gate order)') end;

-- ============================================================================================================
-- AC-12: who reads business_metrics and data_checks
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*) filter (where code like 't\_%') || '|'
       || (select count(*) from metrics.data_checks('be700000-0000-4000-8000-000000000001')) from metrics.business_metrics('be700000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000002', $$select count(*) filter (where code like 't\_%') || '|'
       || (select count(*) from metrics.data_checks('be700000-0000-4000-8000-000000000001')) from metrics.business_metrics('be700000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000003', $$select count(*) || '|'
       || (select count(*) from metrics.data_checks('be700000-0000-4000-8000-000000000001')) from metrics.business_metrics('be700000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000004', $$select count(*) || '|'
       || (select count(*) from metrics.data_checks('be700000-0000-4000-8000-000000000001')) from metrics.business_metrics('be700000-0000-4000-8000-000000000001')$$)),
  '11|4 11|4 0|0 0|0',
  'AC-12: owner and accountant see the 11 metrics and 4 gates; sales_staff and a non-member get no rows') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000002', $$select count(*)::text from metrics.business_metrics('be700000-0000-4000-8000-000000000003')$$),
    pg_temp.as_anon($$select count(*)::text from metrics.business_metrics('be700000-0000-4000-8000-000000000001')$$),
    pg_temp.as_anon($$select count(*)::text from metrics.data_checks('be700000-0000-4000-8000-000000000001')$$)),
  '0 ERROR 42501 ERROR 42501', 'AC-12: the accountant of case 1 sees nothing of case 3; anon cannot execute either function (42501)') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000002', $$
            select string_agg(concat_ws('|', code, version, status, coalesce(reason, 'NULL'), certification, value, comparison_value, comparison_basis), ' ' order by code)
              from metrics.business_metrics('be700000-0000-4000-8000-000000000001', array['t_plain', 't_unknown'])$$),
     't_plain|2|ok|NULL|certified|100.50|90.25|prev_3m t_unknown|1|being_checked|unknown_area|certified',
     'business_metrics = metric_answer for a member, filtered by p_codes, ordered by code') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select string_agg(concat_ws('|', gate, state, reason, measures::text, as_of_date is not null, is_current), ' ' order by gate)
              from metrics.data_checks('be700000-0000-4000-8000-000000000001')$$),
     'G1|pass|ok|{}|t|t G2|needs_confirmation|needs_owner_confirmation|{}|t|t G3|pass|ok|{}|t|t G4|pass|ok|{}|t|t',
     'data_checks: one row per gate with state, reason, measures, as_of_date and is_current') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select string_agg(gate || ':' || is_current, ',' order by gate)
                                                            from metrics.data_checks('be700000-0000-4000-8000-000000000008')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.data_checks('be700000-0000-4000-8000-000000000006')$$)),
  'G1:false,G2:false,G3:false,G4:false 0', 'data_checks: is_current false while a newer mapping run is not calculated; no rows when consent is withdrawn') end;

-- current_run: the latest ok run only (a failed and a superseded run added after it).
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.q($$insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, error_sqlstate, started_at)
                select r.business_id, r.link_id, 701, r.source_as_of, r.as_of_date, v.s, v.e, now()
                  from metrics.metric_run r, (values ('failed', 'P0001'), ('superseded', null)) v(s, e)
                 where r.business_id = 'be700000-0000-4000-8000-000000000001'
                returning 'added'$$),
    pg_temp.q($$select (c.run_id = (select min(x.id) from metrics.metric_run x where x.business_id = 'be700000-0000-4000-8000-000000000001'))::text
                       || '|' || c.is_current::text || '|' || (select count(*) from metrics.metric_run x where x.business_id = 'be700000-0000-4000-8000-000000000001')
                  from metrics.current_run('be700000-0000-4000-8000-000000000001') c$$)),
     'added true|true|3', 'current_run ignores later failed and superseded runs: it returns the last ok run, still current') end;

-- AC-10: revoking a certification takes effect at the next read (all cases; last behavioural check before the purge).
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' -> ', pg_temp.sts(1, array['t_plain']),
                    pg_temp.q($$update metrics.metric_certification set revoked_on = date '2026-12-25'
                                where code = 't_plain' and version = 2 returning 'revoked'$$),
                    pg_temp.sts(1, array['t_plain'])),
     't_plain:ok/NULL -> revoked -> t_plain:not_certified/NULL', 'AC-10: a revoked certification hides the figure at the next read') end;

-- ============================================================================================================
-- AC-17 (part): purge cascade from app.mapping_state
-- ============================================================================================================
create function pg_temp.rows_of(p_n int) returns text language sql as $$
  select pg_temp.q(format($f$select (select count(*) from metrics.metric_run where business_id = %1$L) || '|'
      || (select count(*) from metrics.metric_snapshot where business_id = %1$L) || '|'
      || (select count(*) from metrics.data_gate_status where business_id = %1$L)$f$, pg_temp.biz(p_n))) $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ', pg_temp.rows_of(11), pg_temp.rows_of(12)), '1|11|4 1|11|4', 'setup: cases 11 and 12 each hold 1 run, 11 snapshots, 4 gates') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.q($$delete from app.mapping_state where link_id = 'de700000-0000-4000-8000-000000000011' returning 'deleted'$$),
    pg_temp.rows_of(11), pg_temp.rows_of(12)),
  'deleted 0|0|0 1|11|4', 'AC-17: deleting case 11''s mapping_state removes its runs, snapshots and gates; case 12 keeps all of its rows') end;

-- ============================================================================================================
-- Step 5: the M3 seed (35 definitions, provisional OWNER-1); also on hosted (read-only)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(code, ' ' order by code collate "C") from metrics.metric_definition where is_current and code not like 't\_%'$$),
  'cash_bank_balance cogs_90d cogs_mtd customer_advances days_to_pay debtor_days expenses_mtd gross_margin_pct_90d gross_margin_pct_mtd '
  'gross_profit_90d gross_profit_mtd money_in_30d money_in_mtd money_out_30d money_out_mtd net_purchases_90d net_purchases_mtd '
  'net_sales_90d net_sales_mtd overdue_receivables payables payables_due_7d payables_no_due_date payables_overdue payables_unmatched '
  'possible_duplicates receivables receivables_ageing stock_days stock_over_90d stock_unsold_90d stock_value supplier_advances '
  'top3_customer_share_pct top_supplier_share_pct',
  'AC-1 seed: exactly one current version of each of the 35 catalogue codes');
select is(pg_temp.q($$select count(*) filter (where c.level = 'provisional' and c.approved_by_ref = 'OWNER-1' and c.approved_on = date '2026-12-24'
                                                  and c.revoked_on is null) || ' provisional OWNER-1, '
                            || count(*) filter (where c.level = 'certified') || ' certified, '
                            || (select count(*) from metrics.metric_definition d2 where d2.is_current and d2.code not like 't\_%'
                                  and (select count(*) from metrics.metric_certification c2 where c2.code = d2.code and c2.version = d2.version) <> 1)
                            || ' without exactly one certification'
                       from metrics.metric_definition d join metrics.metric_certification c on c.code = d.code and c.version = d.version
                      where d.is_current and d.code not like 't\_%'$$),
  '35 provisional OWNER-1, 0 certified, 0 without exactly one certification',
  'seed: every current definition has one provisional certification, OWNER-1 on 2026-12-24, unrevoked; none certified');
select is(pg_temp.q($$select count(*) filter (where definition->>'code' = code and definition->>'version' = version::text
                                                  and definition->>'label' = label and definition->>'unit' = unit
                                                  and areas = array(select jsonb_array_elements_text(definition->'areas'))
                                                  and gates::text[] = array(select jsonb_array_elements_text(definition->'gates')))
                            || '/' || count(*) || ', ' || count(distinct definition_sha) || ' distinct sha'
                       from metrics.metric_definition where is_current and code not like 't\_%'$$),
  '35/35, 35 distinct sha',
  'seed: each definition''s code, version, label, unit, areas and gates equal its stored definition JSON; 35 distinct sha (compared with the lock file in metric-definitions.test.ts)');

select * from finish();
rollback;
