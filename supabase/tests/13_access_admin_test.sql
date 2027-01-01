-- 09 plan steps 4 and 6: who may do what (AC-7 to AC-10, AC-21's server side), the search and the phone check against the
-- source stub, and the job that opens and closes Tally access (AC-18, AC-20). This file installs company-access.sql on
-- the stub with commits, because our database reaches it through its own connections, and takes it out again at the end.
-- Our own database is changed only inside this rolled-back transaction.
begin;
select plan(47);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: never touches the source stub', 47);
\else

create function pg_temp.src(p_sql text, p_exec boolean default false) returns text language plpgsql as $$
declare r text; c text := (select decrypted_secret from vault.decrypted_secrets where name = 'tally_source_admin_dsn_ci');
begin
  if p_exec then return replica_dblink.dblink_exec(c, p_sql); end if;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) t(x text);
  return r;
end $$;
create function pg_temp.script(p_name text) returns text language sql as $$ select pg_temp.src(format('select body from stub_admin.reader_script where name = %L', p_name)) $$;
create function pg_temp.co(p int) returns uuid language sql immutable as $$ select ('5c000000-0000-4000-8000-0000000000d' || p)::uuid $$;
create function pg_temp.clean() returns void language plpgsql as $$
begin
  if pg_temp.src($q$select count(*)::text from pg_namespace where nspname = 'aiba_access'$q$) <> '0' then perform pg_temp.src(pg_temp.script('company-access.down.sql'), true); end if;
  if pg_temp.src($q$select count(*)::text from pg_roles where rolname = 'aiba_tally_reader_prod'$q$) <> '0' then perform pg_temp.src(pg_temp.script('tally-reader-prod.down.sql'), true); end if;
  perform pg_temp.src('select ''x'' from stub_admin.reset()');
end $$;
select pg_temp.clean();
-- The production reader starts with B and the sample A, as production does; D1 and D2 are new companies.
select pg_temp.src(replace(replace(pg_temp.script('tally-reader-prod.sql'), '__SAMPLE_COMPANY_ID__', '5c000000-0000-4000-8000-000000000001'), '__COMPANY_IDS__',
  '5c000000-0000-4000-8000-000000000001,5c000000-0000-4000-8000-000000000002'), true);
select pg_temp.src(substring(pg_temp.script('company-access.sql') from '^(.*\ncommit;)\n'), true);
select pg_temp.src('alter role aiba_company_access password ''local-stub-only''; insert into public.tally_companies (id, name, tally_guid, books_from) values '
  || '(''5c000000-0000-4000-8000-0000000000d1'', ''Zebra "O''''Neil" (stub)'', ''d1'', ''2026-04-01''), (''5c000000-0000-4000-8000-0000000000d2'', ''Yak (stub)'', ''d2'', ''2026-04-01'')', true);

create function pg_temp.u(p int) returns uuid language sql immutable as $$ select ('a1330000-0000-4000-8000-00000000000' || p)::uuid $$;
-- 1 admin, 2 removed admin, 3 owner of a real business, 4 the other admin
insert into auth.users (id, email, email_confirmed_at) select pg_temp.u(n), 't13-a' || n || '@nexa.test', now() from generate_series(1, 4) n;
insert into app.platform_admin (user_id, removed_at) values (pg_temp.u(1), null), (pg_temp.u(2), now() + interval '1 second'), (pg_temp.u(4), null);
delete from app.source_consent where business_id in (select business_id from app.source_link where source_system = 'tally');   -- a clean start for the job
delete from app.tally_access;
insert into app.business (id, name, sector, business_type, state_code, is_sample) values ('b1330000-0000-4000-8000-000000000001', 'Old real (test)', 'electronics', 'retailer', 'KA', false),
  ('b1330000-0000-4000-8000-000000000002', 'Sample (test)', 'electronics', 'retailer', 'KA', true);
insert into app.membership (business_id, user_id, role) values ('b1330000-0000-4000-8000-000000000001', pg_temp.u(3), 'owner'), ('b1330000-0000-4000-8000-000000000002', pg_temp.u(3), 'owner');

create function pg_temp.as(p_user int, p_sql text, p_aal text default 'aal2', p_age int default 5, p_method text default 'totp') returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', case when p_user = 0 then '' else jsonb_build_object('sub', pg_temp.u(p_user), 'role', 'authenticated', 'aal', p_aal,
    'amr', jsonb_build_array(jsonb_build_object('method', p_method, 'timestamp', floor(extract(epoch from clock_timestamp()))::bigint - p_age)))::text end, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;

delete from vault.secrets where name in ('aiba_access_dsn', 'aiba_notice');
select vault.create_secret(regexp_replace((select decrypted_secret from vault.decrypted_secrets where name = 'tally_source_admin_dsn_ci'), 'user=''[^'']*''', 'user=''aiba_company_access'''), 'aiba_access_dsn');

-- AC-7 ----------------------------------------------------------------------------------------------------------
create temp table fn (n int, sql text, fresh boolean);
insert into fn values (1, $$select count(*)::text from metrics.admin_find('zebra')$$, false),
  (2, $$select metrics.admin_start_check('5c000000-0000-4000-8000-0000000000d1', 'no such name')::text$$, false),
  (3, $$select metrics.admin_check(gen_random_uuid())$$, false), (4, $$select (metrics.admin_access() is not null)::text$$, false),
  (5, $$select metrics.admin_invite(gen_random_uuid(), 'x@nexa.test', 'n', 'electronics', 'retailer', 'KA')::text$$, true),
  (6, $$select metrics.admin_cancel(gen_random_uuid())$$, true), (7, $$select metrics.admin_remove_owner(gen_random_uuid(), gen_random_uuid())$$, true);
select is((select string_agg(distinct pg_temp.as(3, sql), ';') from fn), 'ERROR AIB81 not_allowed', 'AC-7 an owner can call none of the admin functions');
select is((select string_agg(distinct pg_temp.as(2, sql), ';') from fn), 'ERROR AIB81 not_allowed', 'AC-7 nor can a removed admin');
select is((select string_agg(distinct pg_temp.as(1, sql, 'aal1', 5, 'otp'), ';') from fn), 'ERROR AIB82 authenticator_needed', 'AC-7 nor an admin without an authenticator code');
select is((select string_agg(distinct pg_temp.as(1, sql, 'aal2', 660), ';') from fn where fresh), 'ERROR AIB83 fresh_code_needed', 'AC-7 inviting, cancelling and removing need a code from the last 10 minutes');
select is((select string_agg(distinct pg_temp.as(1, sql, 'aal2', 5, 'otp'), ';') from fn where fresh), 'ERROR AIB83 fresh_code_needed', 'AC-7 an emailed code does not count as one');
select is((select string_agg(pg_temp.as(1, sql, 'aal2', 3600), ';' order by n) from fn where not fresh), '1;ERROR AIB85 not_possible;ERROR AIB81 not_allowed;true', 'AC-7 the others work with an older one');
select is((select string_agg(pg_temp.as(1, sql), ';' order by n) from fn where fresh), 'ERROR AIB84 check_needed;ERROR AIB85 not_possible;ERROR AIB85 not_possible', 'AC-7 with a fresh one the admin gets as far as the rules');
select is((select count(*)::int from pg_proc p cross join lateral aclexplode(p.proacl) a left join pg_roles r on r.oid = a.grantee
            where p.pronamespace in ('metrics'::regnamespace, 'app'::regnamespace) and p.proowner = 'access_admin'::regrole and coalesce(r.rolname, 'anon') in ('anon', 'service_role')), 0, 'signed-out callers and the service key can run none of them');
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.proowner = 'access_admin'::regrole and has_function_privilege('authenticated', p.oid, 'EXECUTE')),
  'admin_access,admin_cancel,admin_check,admin_find,admin_invite,admin_remove_owner,admin_start_check,admin_state,cancel_person_invite,claim_invitation,consent_company,invite_person,my_invitation,people,reject_company,remove_person', 'signed-in users can run exactly these');
select is((select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.proname in ('access_secret', 'user_email', 'user_by_email', 'run_access', 'send_notice', 'notice_post', 'tally_call', 'note_access')
            and p.pronamespace = 'app'::regnamespace and has_function_privilege('authenticated', p.oid, 'EXECUTE')), null, 'and none that reads a secret, an email address or the network');
select is(pg_temp.as(3, 'select metrics.admin_state()::text', 'aal1', 5, 'otp') || pg_temp.as(1, 'select metrics.admin_state()::text') || pg_temp.as(1, 'select metrics.admin_state()::text', 'aal2', 700),
  '{"has_code": false, "is_admin": false, "code_fresh": false}{"has_code": true, "is_admin": true, "code_fresh": true}{"has_code": true, "is_admin": true, "code_fresh": false}', 'AC-21 the app can ask what to show');

-- AC-8, AC-9, AC-10 ----------------------------------------------------------------------------------------------
select is((select string_agg(distinct coalesce(pg_temp.as(1, format('select count(*)::text from %s', f)), 'null'), ';') from unnest(array[
    $$metrics.business_metrics('b1330000-0000-4000-8000-000000000002')$$, $$metrics.data_checks('b1330000-0000-4000-8000-000000000002')$$, $$metrics.health_vitals('b1330000-0000-4000-8000-000000000002')$$,
    $$metrics.health_score('b1330000-0000-4000-8000-000000000002')$$, $$metrics.health_ranges('b1330000-0000-4000-8000-000000000002')$$, $$metrics.actions('b1330000-0000-4000-8000-000000000002')$$,
    $$metrics.data_connection('b1330000-0000-4000-8000-000000000002')$$, $$metrics.data_status('b1330000-0000-4000-8000-000000000002')$$, $$metrics.today_checks('b1330000-0000-4000-8000-000000000002')$$]) f), '0',
  'AC-8 an admin gets no row of a business they do not belong to');
select is(pg_temp.as(1, $$select count(*)::text from metrics.data_problems('b1330000-0000-4000-8000-000000000002')$$) in ('0', 'ERROR 42501 not_allowed'), true, 'AC-8 nor its data problems');
select is((select string_agg(table_schema || '.' || table_name || ':' || privilege_type, ',' order by table_schema, table_name, privilege_type) from information_schema.role_table_grants
            where grantee = 'access_admin' and table_schema not in ('app')), null, 'AC-8 access_admin has no right on any figure, cdm or src_tally table');
select is((select string_agg(n, ',') from unnest(array['src_tally', 'cdm', 'vault', 'auth']) n where has_schema_privilege('access_admin', n, 'USAGE')), null, 'nor on the secrets or the accounts');
select is((select concat_ws('|', rolcanlogin, rolsuper, rolbypassrls, rolcreaterole) from pg_roles where rolname = 'access_admin'), 'f|f|f|f', 'it cannot log in and bypasses nothing');
select is((select string_agg(c.relname, ',') from pg_class c, unnest(array['anon', 'authenticated', 'service_role']) r where c.relnamespace = 'app'::regnamespace
            and c.relname in ('platform_admin', 'company_check', 'company_invite', 'tally_access', 'access_log') and has_table_privilege(r, c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE')), null, 'AC-9, AC-10 no API role reads or changes the new tables');
select is((select has_table_privilege('access_admin', 'app.platform_admin', 'INSERT, UPDATE, DELETE')::text || has_table_privilege('access_admin', 'app.access_log', 'UPDATE, DELETE, TRUNCATE')::text
  || has_column_privilege('access_admin', 'app.business', 'is_sample', 'INSERT, UPDATE')::text || has_table_privilege('access_admin', 'app.source_consent', 'INSERT, DELETE')::text), 'falsefalsefalsefalse',
  'AC-9 the role itself cannot make an admin, change the log, mark a sample or give a consent');

-- Search and check ------------------------------------------------------------------------------------------------
select is(pg_temp.as(1, $$select to_jsonb(f)::text from metrics.admin_find('zebra') f$$)::jsonb - 'last_synced_at',
  '{"name": "Zebra \"O''Neil\" (stub)", "twin": false, "state": "free", "books_from": "2026-04-01", "company_id": "5c000000-0000-4000-8000-0000000000d1"}'::jsonb, 'the search reaches the Tally sync database');
select is(pg_temp.as(1, $$select count(*)::text from metrics.admin_find('ze')$$) || pg_temp.as(1, $$select count(*)::text from metrics.admin_find(null)$$), 'ERROR AIB87 invalid_detailsERROR AIB87 invalid_details', 'at least 3 letters');
select is(pg_temp.as(1, $$select metrics.admin_start_check('5c000000-0000-4000-8000-0000000000d1', 'Yak (stub)')::text$$), 'ERROR AIB85 not_possible', 'a check needs the company''s own name');
select set_config('t13.check', pg_temp.as(1, $$select metrics.admin_start_check('5c000000-0000-4000-8000-0000000000d1', 'Zebra "O''Neil" (stub)')::text$$), true);
create function pg_temp.check(p_user int default 1) returns text language sql as $$ select pg_temp.as(p_user, format('select metrics.admin_check(%L)', current_setting('t13.check'))) $$;
select is((select tally_name from app.company_check), 'Zebra "O''Neil" (stub)', 'a check begins, with Tally''s own name');
select is(pg_temp.check(4), 'ERROR AIB81 not_allowed', 'the other admin cannot use it');
select is(pg_temp.check(), 'waiting', 'waiting for "sync now"');
update app.company_check set started_at = started_at - interval '10 seconds';
select is(pg_temp.check(), 'waiting', 'still waiting');
select pg_temp.src($$insert into public.sync_runs (company_id, trigger, status, started_at) values ('5c000000-0000-4000-8000-0000000000d1', 'manual', 'running', now())$$, true);
select is(pg_temp.check() || pg_temp.check(), 'passedpassed', 'AC-3 the owner''s "sync now" passes it');
insert into app.company_check (id, admin_id, company_id, tally_name, started_at) values ('d1330000-0000-4000-8000-000000000001', pg_temp.u(1), pg_temp.co(2), 'Yak (stub)', clock_timestamp() - interval '15 minutes');
select is(pg_temp.as(1, $$select metrics.admin_check('d1330000-0000-4000-8000-000000000001')$$), 'expired', 'AC-3 a check ends after 15 minutes');
select is((select string_agg(action, ',' order by id) from app.access_log), 'check_started,check_passed', 'AC-10 both are logged');

-- The job (AC-18, AC-20) ----------------------------------------------------------------------------------------------
create function pg_temp.open_now() returns text language sql as $$
  select pg_temp.src($q$select coalesce(string_agg(right(company_id::text, 2), ',' order by company_id), '') from aiba_access.company where opened_at is not null and closed_at is null$q$) $$;
delete from vault.secrets where name in ('aiba_access_dsn', 'aiba_notice');
insert into app.source_link (business_id, source_system, source_company_id, sector) values ('b1330000-0000-4000-8000-000000000001', 'tally', pg_temp.co(1), 'electronics'),
  ('b1330000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics');
insert into app.source_consent (business_id, source_system, consent_text_version) values ('b1330000-0000-4000-8000-000000000002', 'tally', 'tally-v1');
select is(app.run_access(), 'not set up', 'without the secret (dev) the job tells the Tally side nothing');
select is(pg_temp.as(1, $$select count(*)::text from metrics.admin_find('zebra')$$), 'ERROR AIB89 tally_unavailable', 'and the search says it is not available');
select vault.create_secret(regexp_replace((select decrypted_secret from vault.decrypted_secrets where name = 'tally_source_admin_dsn_ci'), 'user=''[^'']*''', 'user=''aiba_company_access'''), 'aiba_access_dsn');
select is(app.run_access() || pg_temp.open_now(), 'told 1, problems 001,02', 'AC-20 the sample company stays open; a company without a consent is not opened');
insert into app.source_consent (business_id, source_system, consent_text_version) values ('b1330000-0000-4000-8000-000000000001', 'tally', 'tally-v1');
select is(app.run_access() || pg_temp.open_now(), 'told 1, problems 001,02,d1', 'AC-18 consent opens access');
select is(app.run_access(), 'told 0, problems 0', 'and an idle minute does nothing');
update app.source_consent set revoked_at = clock_timestamp() where business_id = 'b1330000-0000-4000-8000-000000000001';
select is(app.run_access() || pg_temp.open_now(), 'told 1, problems 001,02', 'AC-18 a withdrawal closes it');
insert into app.source_consent (business_id, source_system, consent_text_version) values ('b1330000-0000-4000-8000-000000000001', 'tally', 'tally-v1');
select is(app.run_access() || pg_temp.open_now(), 'told 1, problems 001,02,d1', 'AC-18 agreeing again opens it again (04b AC-6)');
update app.source_link set unlinked_at = clock_timestamp() where source_company_id = pg_temp.co(1);
select is(app.run_access() || pg_temp.open_now() || pg_temp.src($$select count(*)::text from aiba_access.company where company_id = '5c000000-0000-4000-8000-0000000000d1'$$), 'told 1, problems 001,020', 'AC-18 unlinking closes it and forgets the check');
select is((select string_agg(action, ',' order by id) from app.access_log where action like 'access%' and company_id = pg_temp.co(1)), 'access_opened,access_closed,access_opened,access_closed', 'AC-10 each opening and closing is logged');
insert into app.source_link (business_id, source_system, source_company_id, sector) values ('b1330000-0000-4000-8000-000000000001', 'tally', pg_temp.co(2), 'electronics');
select is(app.run_access(), 'told 0, problems 1', 'the Tally side refuses a company that no check covered');
select is((select state || '|' || problem from app.tally_access where company_id = pg_temp.co(2)), 'closed|check_needed:not_verified', 'it stays closed, and the page can say why');
select is(pg_temp.as(1, $$select x->>'tally_problem' from jsonb_array_elements(metrics.admin_access()->'businesses') x where x->>'id' = 'b1330000-0000-4000-8000-000000000001'$$), 'check_needed:not_verified', 'and it does');
update app.tally_access set told_at = told_at - interval '2 hours' where company_id = '5c000000-0000-4000-8000-000000000001';
select pg_temp.src($$update aiba_access.company set closed_at = now() where company_id = '5c000000-0000-4000-8000-000000000001'$$, true);
select app.run_access();
select is(pg_temp.open_now(), '01,02', 'a list changed by hand repairs itself within the hour');
insert into app.tally_access (company_id, state) values ('5c000000-0000-4000-8000-000000000002', 'open');
select is(app.run_access() || pg_temp.open_now(), 'told 1, problems 001', 'AC-18 a company from before 09 that has no consent is closed');
update app.source_consent set revoked_at = clock_timestamp() where business_id = 'b1330000-0000-4000-8000-000000000002';
select is(app.run_access() || pg_temp.open_now(), 'told 1, problems 0', 'AC-18 the sample company follows the same rule');
update app.tally_access set told_at = told_at - interval '2 hours' where company_id = '5c000000-0000-4000-8000-000000000001';
select pg_temp.src($$update aiba_access.company set closed_at = null where company_id = '5c000000-0000-4000-8000-000000000001'$$, true);
select app.run_access();
select is(pg_temp.open_now(), '', 'AC-18 a company opened by hand is closed again within the hour');
select is(app.run_access(), 'told 0, problems 0', 'a refused opening is not repeated every minute');
select vault.update_secret((select id from vault.secrets where name = 'aiba_access_dsn'), 'host=127.0.0.1 port=9 dbname=x user=secretuser password=x connect_timeout=2');
select is(pg_temp.as(1, $$select count(*)::text from metrics.admin_find('zebra')$$), 'ERROR AIB89 tally_unavailable', 'a connection error names nothing');
select pg_temp.clean();
select is(pg_temp.src($$select (select count(*) from pg_roles where rolname in ('aiba_company_access', 'aiba_tally_reader_prod')) || '|' || (select count(*) from pg_namespace where nspname = 'aiba_access')$$), '0|0', 'the stub is as it was');
\endif
select * from finish();
rollback;
