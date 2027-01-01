-- 09 plan step 6: the notice email (AC-16). Amazon is never called: app.notice_post, the one function that reaches the
-- internet, is replaced inside this rolled-back transaction. Its real body is tried against the local API gateway.
begin;
select plan(21);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 21);
\else
select is(right(app.aws_signature('GET', 'iam.amazonaws.com', '/', 'Action=ListUsers&Version=2010-05-08', 'application/x-www-form-urlencoded; charset=utf-8', '',
    'us-east-1', 'iam', 'AKIDEXAMPLE', 'wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY', '2015-08-30 12:36:00Z'), 64),
  '5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7', 'the signature equals Amazon''s published example');
select is(app.notice_post('http://kong:8000/no-such-path', '20261228T000000Z', 'x', '{"a": "₹"}') between 400 and 499, true, 'the real call sends and returns the status');
select throws_ok($$select app.notice_post('http://127.0.0.1:9/', '20261228T000000Z', 'x', '{}')$$, null, null, 'and raises when nothing answers');
select is((select string_agg(coalesce(r.rolname, 'PUBLIC'), ',' order by r.rolname) from pg_namespace n cross join lateral aclexplode(n.nspacl) a left join pg_roles r on r.oid = a.grantee
            where n.nspname = 'notice_http' and a.grantee <> n.nspowner), 'access_admin', 'only access_admin can reach the http extension');
select is((select string_agg(e.extname || ':' || e.extnamespace::regnamespace, ',') from pg_extension e where e.extname = 'http'), 'http:notice_http', 'it lives in its own schema');

insert into auth.users (id, email, email_confirmed_at) values ('a1310000-0000-4000-8000-000000000001', 't13-admin@nexa.test', now()), ('a1310000-0000-4000-8000-000000000002', 't13-owner@nexa.test', now());
insert into app.company_invite (id, email, company_id, tally_name, business_name, sector, business_type, state_code, code_hash, invited_by, created_at)
  values ('e1310000-0000-4000-8000-000000000001', 't13-owner@nexa.test', gen_random_uuid(), E'Gupta "₹" गुप्ता\r\nBcc: x', 'Gupta (test)', 'electronics', 'retailer', 'KA', 'x', 'a1310000-0000-4000-8000-000000000001', '2026-12-28 06:30Z');
create temp table posted (n int generated always as identity, url text, auth text, body jsonb); grant all on posted to access_admin;
select set_config('t13.status', '200', true);
create or replace function app.notice_post(p_url text, p_date text, p_authorization text, p_body text) returns int language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into pg_temp.posted (url, auth, body) values (p_url, p_authorization, p_body::jsonb);
  if current_setting('t13.status') = 'timeout' then raise exception 'Operation timed out for secret host'; end if;
  return current_setting('t13.status')::int;
end $$;
delete from vault.secrets where name in ('aiba_notice', 'aiba_access_dsn');

select app.send_next_notice(0);
select is((select notice_problem || (notified_at is null)::text from app.company_invite), 'not_set_uptrue', 'without the secret the invitation waits');
select vault.create_secret('{"region": "ap-south-1", "key": "AKIDEXAMPLE", "secret": "s3cr3t-key", "from": "from@nexa.test"}', 'aiba_notice');
select app.send_next_notice(0);
select is((select notice_problem from app.company_invite), 'not_set_up', 'an unfinished secret counts as none');
select vault.update_secret((select id from vault.secrets where name = 'aiba_notice'), '{"region": "ap-south-1", "key": "AKIDEXAMPLE", "secret": "s3cr3t-key", "from": "from@nexa.test", "to": "to@nexa.test"}');
select set_config('t13.status', '403', true); select app.send_next_notice(0);
select is((select notice_problem || (notified_at is null)::text from app.company_invite), 'http_403true', 'AC-16 a refusal by Amazon keeps it waiting');
select set_config('t13.status', 'timeout', true); select app.send_next_notice(0);
select is((select notice_problem || (notified_at is null)::text from app.company_invite), 'error_P0001true', 'AC-16 so does a timeout; only its kind is kept');
select is((select string_agg(action, ',') from app.access_log), 'notice_failed', 'a failing notice is logged once');
select set_config('t13.status', '200', true);
select is(app.send_next_notice(0), 'sent', 'AC-16 the next minute sends it');
select is((select concat_ws('|', notice_problem, notified_at is not null) from app.company_invite), 't', 'AC-16 and the invitation can be used');
select is(app.send_next_notice(0), null, 'it is sent once');
select is((select count(*)::int from posted), 2, 'one call a minute, no more (the row of the timed-out one went with it)');
select is((select url from posted order by n desc limit 1), 'https://email.ap-south-1.amazonaws.com/v2/email/outbound-emails', 'it goes to Amazon SES in the region of the secret');
select is((select body #>> '{Content,Simple,Subject,Data}' from posted order by n desc limit 1), 'Access invitation: Gupta "₹" गुप्ता Bcc: x', 'the subject is one line');
select matches((select body #>> '{Content,Simple,Body,Text,Data}' from posted order by n desc limit 1), '^t13-admin@nexa.test invited an owner .* on 28 Dec 2026, 12:00 \(India time\)', 'AC-16 it says which admin invited which company, and when');
select ok((select bool_and(body::text !~ 't13-owner|s3cr3t|Gupta \(test\)' and auth !~ 's3cr3t' and body #>> '{Destination,ToAddresses}' = '["to@nexa.test"]') from posted), 'AC-16 not the owner''s email, and never the key');

update app.company_invite set ended_at = now(), end_reason = 'claimed', claimed_by = 'a1310000-0000-4000-8000-000000000002', rejected_at = now();
select app.send_next_notice(0);
select is((select body #>> '{Content,Simple,Subject,Data}' from posted order by n desc limit 1), 'Not my company: Gupta "₹" गुप्ता Bcc: x', 'AC-17 "Not my company" is told by email');
select is(app.send_next_notice(0), null, 'once');
select is((select count(*)::int from cron.job where jobname = 'aiba-access' and schedule = '* * * * *' and command = 'call app.access_tick()'), 1, 'the job runs every minute');
\endif
select * from finish();
rollback;
