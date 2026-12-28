-- 09 plan step 4 (AC-14): two sessions claim the same invitation at once. Rows are committed through a second connection to
-- the local database and removed at the end (the log's append-only triggers are switched off there for that).
begin;
select plan(12);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 12);
\else
select set_config('t13.dsn', (select decrypted_secret from vault.decrypted_secrets where name = 'tally_advisor_dsn_ci'), true);
create function pg_temp.run(p_conn text, p_sql text) returns text language sql as $$ select replica_dblink.dblink_exec(p_conn, p_sql) $$;
create function pg_temp.get(p_conn text, p_sql text) returns text language sql as $$ select x from replica_dblink.dblink(p_conn, p_sql) t(x text) $$;
\set clean 'alter table app.access_log disable trigger user; delete from app.access_log where company_id = ''c1320000-0000-4000-8000-000000000001''; alter table app.access_log enable trigger user; delete from app.company_invite where company_id = ''c1320000-0000-4000-8000-000000000001''; delete from app.business where name = ''Race (test)''; delete from auth.users where id = ''a1320000-0000-4000-8000-000000000001'''
select set_config('t13.clean', :'clean', true);
do $$ begin
  perform replica_dblink.dblink_connect('a', current_setting('t13.dsn')), replica_dblink.dblink_connect('b', current_setting('t13.dsn')), replica_dblink.dblink_connect('c', current_setting('t13.dsn'));
  perform replica_dblink.dblink_exec('c', current_setting('t13.clean'));
  perform replica_dblink.dblink_exec('c', $q$insert into auth.users (id, email, email_confirmed_at) values ('a1320000-0000-4000-8000-000000000001', 't13-race@nexa.test', now());
    insert into app.company_invite (email, company_id, tally_name, business_name, sector, business_type, state_code, code_hash, notified_at)
      values ('t13-race@nexa.test', 'c1320000-0000-4000-8000-000000000001', 'Race', 'Race (test)', 'electronics', 'retailer', 'KA', extensions.crypt('12345678', extensions.gen_salt('bf', 4)), now())$q$);
  perform replica_dblink.dblink_exec(x, 'set request.jwt.claims = ''{"sub": "a1320000-0000-4000-8000-000000000001", "role": "authenticated"}''; set role authenticated; begin') from unnest(array['a', 'b']) x;
end $$;
select matches(pg_temp.get('a', $$select metrics.claim_invitation('12345678')::text$$), '^[0-9a-f-]{36}$', 'the first session claims, not committed yet');
select is(replica_dblink.dblink_send_query('b', $$select coalesce(metrics.claim_invitation('12345678')::text, 'refused')$$), 1, 'the second session tries the same code');
select pg_sleep(0.5);
select is(replica_dblink.dblink_is_busy('b'), 1, 'and waits');
select is(pg_temp.run('a', 'commit'), 'COMMIT', 'the first commits');
select is((select x from replica_dblink.dblink_get_result('b') t(x text)), 'refused', 'AC-14 the second is refused, without an error');
select count(*) from replica_dblink.dblink_get_result('b') t(x text);
select is(pg_temp.run('b', 'commit'), 'COMMIT', 'the second session is not broken');
select is(pg_temp.get('c', $$select count(*) || '|' || (select count(*) from app.source_link where source_company_id = 'c1320000-0000-4000-8000-000000000001') || '|'
  || (select count(*) from app.membership where user_id = 'a1320000-0000-4000-8000-000000000001') from app.business where name = 'Race (test)'$$), '1|1|1', 'AC-14 one business, one link, one owner');
select pg_temp.run('c', current_setting('t13.clean'));
select is(pg_temp.get('c', $$select ((select count(*) from app.company_invite) + (select count(*) from app.access_log) + (select count(*) from app.business where name = 'Race (test)'))::text$$), '0', 'nothing is left behind');

-- An owner is removed while they agree: the consent must not open on a business without an owner.
select pg_temp.run('c', $q$insert into auth.users (id, email, email_confirmed_at) values ('a1320000-0000-4000-8000-000000000001', 't13-race@nexa.test', now());
  insert into app.business (id, name, sector, business_type, state_code) values ('b1320000-0000-4000-8000-000000000001', 'Race (test)', 'electronics', 'retailer', 'KA');
  insert into app.membership (business_id, user_id, role) values ('b1320000-0000-4000-8000-000000000001', 'a1320000-0000-4000-8000-000000000001', 'owner')$q$);
select pg_temp.run('a', $q$reset role; begin; do $d$ begin perform pg_advisory_xact_lock(hashtextextended('aiba.consent:b1320000-0000-4000-8000-000000000001', 0)); end $d$$q$);
select pg_temp.run('a', $q$delete from app.membership where user_id = 'a1320000-0000-4000-8000-000000000001'$q$);
select is(replica_dblink.dblink_send_query('b', $$select metrics.give_consent('b1320000-0000-4000-8000-000000000001', 'x')$$), 1, 'the owner agrees while an admin removes them');
select pg_sleep(0.3);
select is(replica_dblink.dblink_is_busy('b'), 1, 'and waits');
select pg_temp.run('a', 'commit');
select count(*) from replica_dblink.dblink_get_result('b', false) t(x text);
select is(replica_dblink.dblink_error_message('b') ~ 'not_allowed', true, 'AC-19 then the server refuses');
select is(pg_temp.run('c', 'call app.access_tick()'), 'CALL', 'the job runs outside a transaction, as pg_cron calls it');
select pg_temp.run('c', current_setting('t13.clean'));
select replica_dblink.dblink_disconnect(x) from unnest(array['a', 'b', 'c']) x;
\endif
select * from finish();
rollback;
