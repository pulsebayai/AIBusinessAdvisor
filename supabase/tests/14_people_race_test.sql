-- 10 (AC-7, AC-9, AC-11): someone is removed at the same moment as a person they invited joins, or as they invite. Two
-- sessions; rows are committed through a second connection to the local database and removed at the end.
begin;
select plan(9);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 9);
\else
select set_config('t14.dsn', (select decrypted_secret from vault.decrypted_secrets where name = 'tally_advisor_dsn_ci'), true);
create function pg_temp.run(p_conn text, p_sql text) returns text language sql as $$ select replica_dblink.dblink_exec(p_conn, p_sql) $$;
create function pg_temp.get(p_conn text, p_sql text) returns text language sql as $$ select x from replica_dblink.dblink(p_conn, p_sql) t(x text) $$;
create function pg_temp.be(p_conn text, p_user int) returns void language sql as $$
  select pg_temp.run(p_conn, format('reset role; set request.jwt.claims = %L; set role authenticated; begin', jsonb_build_object('sub', 'a1420000-0000-4000-8000-00000000000' || p_user,
    'role', 'authenticated', 'amr', jsonb_build_array(jsonb_build_object('method', 'otp', 'timestamp', floor(extract(epoch from clock_timestamp()))::bigint))))) $$;
\set clean 'alter table app.access_log disable trigger user; delete from app.access_log where business_id = ''b1420000-0000-4000-8000-000000000001''; alter table app.access_log enable trigger user; delete from app.source_consent where business_id = ''b1420000-0000-4000-8000-000000000001''; delete from app.source_link where business_id = ''b1420000-0000-4000-8000-000000000001''; delete from app.business where id = ''b1420000-0000-4000-8000-000000000001''; delete from auth.users where id::text like ''a1420000-%'''
select set_config('t14.clean', :'clean', true);
do $$ begin
  perform replica_dblink.dblink_connect(x, current_setting('t14.dsn')) from unnest(array['a', 'b', 'c']) x;
  perform replica_dblink.dblink_exec('c', current_setting('t14.clean'));
  perform replica_dblink.dblink_exec('c', $q$insert into auth.users (id, email, email_confirmed_at) select ('a1420000-0000-4000-8000-00000000000' || n)::uuid, 't14-race' || n || '@nexa.test', now() from generate_series(1, 3) n;
    insert into app.business (id, name, sector, business_type, state_code) values ('b1420000-0000-4000-8000-000000000001', 'People race (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values ('b1420000-0000-4000-8000-000000000001', 'a1420000-0000-4000-8000-000000000001', 'owner'), ('b1420000-0000-4000-8000-000000000001', 'a1420000-0000-4000-8000-000000000002', 'delegate');
    insert into app.source_link (business_id, source_system, source_company_id, sector) values ('b1420000-0000-4000-8000-000000000001', 'tally', 'c1420000-0000-4000-8000-000000000001', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version, granted_by) select 'b1420000-0000-4000-8000-000000000001', 'tally', t.version, 'a1420000-0000-4000-8000-000000000001' from app.consent_text t where t.is_current;
    insert into app.person_invite (business_id, email, code_hash, invited_by, notified_at) values ('b1420000-0000-4000-8000-000000000001', 't14-race3@nexa.test', extensions.crypt('12345678', extensions.gen_salt('bf', 4)), 'a1420000-0000-4000-8000-000000000002', now())$q$);
end $$;
-- The owner removes delegate 2 while person 3, invited by them, enters the code.
select pg_temp.be('a', 1), pg_temp.be('b', 3);
select is(pg_temp.get('a', $$select metrics.remove_person('b1420000-0000-4000-8000-000000000001', 'a1420000-0000-4000-8000-000000000002')$$), 'removed', 'the owner removes the delegate, not committed yet');
select is(replica_dblink.dblink_send_query('b', $$select coalesce(metrics.claim_invitation('12345678')::text, 'refused')$$), 1, 'someone they invited enters the code');
select pg_sleep(0.5);
select is(replica_dblink.dblink_is_busy('b'), 1, 'and waits');
select pg_temp.run('a', 'commit');
select is((select x from replica_dblink.dblink_get_result('b') t(x text)), 'refused', 'AC-7 then the code is refused');
select count(*) from replica_dblink.dblink_get_result('b') t(x text);
select pg_temp.run('b', 'commit');
select is(pg_temp.get('c', $$select count(*)::text from app.membership where business_id = 'b1420000-0000-4000-8000-000000000001'$$), '1', 'only the owner is left');

-- A delegate invites at the moment they are removed.
select pg_temp.run('c', $q$insert into app.membership (business_id, user_id, role) values ('b1420000-0000-4000-8000-000000000001', 'a1420000-0000-4000-8000-000000000002', 'delegate')$q$);
select pg_temp.be('a', 1), pg_temp.be('b', 2);
select pg_temp.get('a', $$select metrics.remove_person('b1420000-0000-4000-8000-000000000001', 'a1420000-0000-4000-8000-000000000002')$$);
select is(replica_dblink.dblink_send_query('b', $$select metrics.invite_person('b1420000-0000-4000-8000-000000000001', 't14-race3@nexa.test')::text$$), 1, 'the delegate invites while being removed');
select pg_sleep(0.5);
select pg_temp.run('a', 'commit');
select count(*) from replica_dblink.dblink_get_result('b', false) t(x text);
select ok(replica_dblink.dblink_error_message('b') ~ 'not_allowed', 'AC-9 and is refused');
select is(pg_temp.run('c', 'call app.access_tick()'), 'CALL', 'the job runs outside a transaction, as pg_cron calls it');
select pg_temp.run('c', current_setting('t14.clean'));
select is(pg_temp.get('c', $$select ((select count(*) from app.person_invite) + (select count(*) from app.access_log) + (select count(*) from auth.users where id::text like 'a1420000-%'))::text$$), '0', 'nothing is left behind');
select replica_dblink.dblink_disconnect(x) from unnest(array['a', 'b', 'c']) x;
\endif
select * from finish();
rollback;
