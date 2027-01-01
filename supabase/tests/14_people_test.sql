-- 10 (AC-1 to AC-11, 13): owners and delegates add people, as the app's users, in one rolled-back transaction.
begin;
select plan(70);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 70);
\else
create function pg_temp.u(p int) returns uuid language sql immutable as $$ select ('a1400000-0000-4000-8000-0000000000' || lpad(p::text, 2, '0'))::uuid $$;
create function pg_temp.b(p int) returns uuid language sql immutable as $$ select ('b1400000-0000-4000-8000-00000000000' || p)::uuid $$;
-- 1 owner, 2 delegate to be, 3 added by the delegate, 4 stranger, 5 admin, 6 accountant, 7 sales staff, 8 owner of business 2, 9 spare; 20 to 29 for the limit
insert into auth.users (id, email, email_confirmed_at) select pg_temp.u(n), 't14-' || n || '@nexa.test', now() from generate_series(1, 29) n;
insert into app.platform_admin (user_id) values (pg_temp.u(5));
insert into app.business (id, name, sector, business_type, state_code) values (pg_temp.b(1), 'Zebra (test)', 'electronics', 'retailer', 'KA'), (pg_temp.b(2), 'Yak (test)', 'electronics', 'retailer', 'KA');
insert into app.membership (business_id, user_id, role) values (pg_temp.b(1), pg_temp.u(1), 'owner'), (pg_temp.b(1), pg_temp.u(6), 'accountant'),
  (pg_temp.b(1), pg_temp.u(7), 'sales_staff'), (pg_temp.b(2), pg_temp.u(8), 'owner');
insert into app.source_link (business_id, source_system, source_company_id, sector) select pg_temp.b(n), 'tally', ('c1400000-0000-4000-8000-00000000000' || n)::uuid, 'electronics' from generate_series(1, 2) n;
insert into app.source_consent (business_id, source_system, consent_text_version, granted_at, granted_by)
  select pg_temp.b(n), 'tally', (select t.version from app.consent_text t where t.is_current), now() - interval '1 day', pg_temp.u(1) from generate_series(1, 2) n;

create function pg_temp.as(p_user int, p_sql text, p_code_age int default 5) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u(p_user), 'role', 'authenticated', 'aal', case when p_user = 5 then 'aal2' else 'aal1' end,
    'amr', jsonb_build_array(jsonb_build_object('method', case when p_user = 5 then 'totp' else 'otp' end, 'timestamp', floor(extract(epoch from clock_timestamp()))::bigint - p_code_age)))::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.invite(p_user int, p_email text, p_age int default 5, p_b int default 1) returns text language plpgsql as $$
declare r text;
begin
  r := pg_temp.as(p_user, format('select metrics.invite_person(%L, %L)', pg_temp.b(p_b), p_email), p_age);
  return case when r ~ '^ERROR' then r when r::jsonb ? 'refused' then 'refused' else r::jsonb ->> 'code' end;
end $$;
create function pg_temp.claim(p_user int, p_code text) returns text language sql as $$ select coalesce(pg_temp.as(p_user, format('select metrics.claim_invitation(%L)', p_code)), 'refused') $$;
create function pg_temp.mine(p_user int) returns text language sql as $$ select pg_temp.as(p_user, 'select metrics.my_invitation()') $$;
create function pg_temp.people(p_user int, p_b int default 1) returns jsonb language sql as $$ select pg_temp.as(p_user, format('select metrics.people(%L)', pg_temp.b(p_b)))::jsonb $$;
create function pg_temp.remove(p_user int, p_who int) returns text language sql as $$ select pg_temp.as(p_user, format('select metrics.remove_person(%L, %L)', pg_temp.b(1), pg_temp.u(p_who))) $$;
create function pg_temp.open_id(p_email text) returns uuid language sql as $$ select i.id from app.person_invite i where i.email = p_email and i.ended_at is null $$;
create function pg_temp.role(p_user int) returns text language sql as $$ select coalesce((select m.role::text from app.membership m where m.business_id = pg_temp.b(1) and m.user_id = pg_temp.u(p_user)), 'none') $$;
create temp table mail (at int generated always as identity, host text, body jsonb);
grant all on mail to access_admin;

-- AC-4, AC-5: who may invite whom ------------------------------------------------------------------------------------
select is(pg_temp.invite(4, 't14-2@nexa.test'), 'ERROR AIB81 not_allowed', 'a stranger may not invite');
select is(pg_temp.invite(6, 't14-2@nexa.test'), 'ERROR AIB81 not_allowed', 'nor an accountant');
select is(pg_temp.invite(7, 't14-2@nexa.test'), 'ERROR AIB81 not_allowed', 'nor sales staff');
select is(pg_temp.invite(8, 't14-2@nexa.test'), 'ERROR AIB81 not_allowed', 'nor the owner of another business');
select is(pg_temp.invite(5, 't14-2@nexa.test'), 'ERROR AIB81 not_allowed', 'nor a platform admin');
select is(pg_temp.invite(1, 't14-2@nexa.test', 601), 'ERROR AIB83 fresh_code_needed', 'AC-4 the emailed code must be from the last 10 minutes');
select is(pg_temp.invite(1, 'not an email'), 'ERROR AIB87 invalid_details', 'an email that is none is refused');
select is(pg_temp.invite(1, 'T14-1@nexa.test '), 'refused', 'AC-5 not yourself');
select is(pg_temp.invite(1, 't14-8@nexa.test'), 'refused', 'AC-5 not a member of another business');
select is(pg_temp.invite(1, 't14-5@nexa.test'), 'refused', 'AC-5 not a platform admin');
select set_config('t14.code', pg_temp.invite(1, ' T14-2@Nexa.test '), true);
select ok(current_setting('t14.code') ~ '^\d{8}$', 'AC-4 the owner invites and sees an 8-digit code');
select is(pg_temp.invite(1, 't14-2@nexa.test'), 'refused', 'AC-5 not an email with an open invitation');
select is((select count(*)::int from app.person_invite i where i::text like '%' || current_setting('t14.code') || '%')
        + (select count(*)::int from app.access_log g where g::text like '%' || current_setting('t14.code') || '%'), 0, 'the code is stored nowhere');

-- Joining --------------------------------------------------------------------------------------------------------------
select is(pg_temp.mine(2), 'ready', 'an owner''s invitation can be used at once');
select is(pg_temp.mine(4), 'none', 'nobody else sees one');
select is(pg_temp.claim(4, current_setting('t14.code')), 'refused', 'the code is bound to the email');
select is(pg_temp.claim(2, '1'), 'refused', 'a wrong code is refused');
select is(pg_temp.claim(2, current_setting('t14.code')), pg_temp.b(1)::text, 'the right one joins the business');
select is(pg_temp.role(2), 'delegate', 'as a delegate');
select is((select m.added_by from app.membership m where m.user_id = pg_temp.u(2)), pg_temp.u(1), 'and it is kept who added them');
select is(pg_temp.claim(2, current_setting('t14.code')), 'refused', 'the code works once');
select is(pg_temp.mine(2), 'none', 'and nothing waits any more');

-- AC-1 to AC-3: what a delegate may do ----------------------------------------------------------------------------------
select is((select string_agg(p.oid::regprocedure::text, ', ') from pg_proc p where p.pronamespace in ('metrics'::regnamespace, 'app'::regnamespace) and p.prosrc ~ '''accountant'''
            and p.proname not in ('business_metrics', 'data_checks', 'health_vitals', 'health_ranges', 'health_score', 'classic_dashboard', 'data_problems', 'actions', 'readable_action',
                                  'health_detail', 'save_health_feedback', 'insights', 'is_member')), null, 'AC-1 every function that names the accountant is known here: a delegate passes there too');
create function pg_temp.member(p_user int, p_roles text) returns text language sql as $$ select pg_temp.as(p_user, format('select app.is_member(%L, %L)', pg_temp.b(1), p_roles)) $$;
select is(pg_temp.member(2, '{owner,accountant}'), 'true', 'AC-1 a delegate reads what owner and accountant read');
select is(pg_temp.member(2, '{owner}'), 'false', 'AC-3 what only the owner may stays closed');
select is(pg_temp.member(2, '{sales_staff}'), 'false', 'and a delegate is no sales staff');
select is(pg_temp.member(6, '{owner,delegate}'), 'false', 'an accountant gains nothing');
select is(pg_temp.as(2, format('select app.is_member(%L)', pg_temp.b(2))), 'false', 'AC-1 nothing of another business');
select is(pg_temp.as(2, 'select string_agg(business_name || role::text, '','') from metrics.today_header()'), 'Zebra (test)delegate', 'Today opens on their business');
select is(pg_temp.as(2, format('select metrics.give_consent(%L, %L)', pg_temp.b(1), 'x')), 'ERROR AIB51 not_allowed', 'AC-3 a delegate cannot give consent');
select is(pg_temp.as(2, format('select metrics.withdraw_consent(%L)', pg_temp.b(1))), 'ERROR AIB51 not_allowed', 'AC-3 nor withdraw it');
select is(pg_temp.as(2, format('select metrics.reject_company(%L)', pg_temp.b(1))), 'ERROR AIB81 not_allowed', 'AC-3 nor say whose company it is');
select is(pg_temp.as(2, format('select can_manage::text || can_give::text from metrics.data_connection(%L)', pg_temp.b(1))), 'falsefalse', 'AC-3 and the app is told so');
select is(pg_temp.as(2, format('select metrics.set_business_type(%L, %L)', pg_temp.b(1), 'distributor')), '', 'AC-2 a delegate sets the business type');
select is(pg_temp.as(6, format('select metrics.set_business_type(%L, %L)', pg_temp.b(1), 'retailer')), 'ERROR 42501 not allowed', 'an accountant still does not');
select ok((select p.prosrc like '%array[''owner'',''delegate'']%' from pg_proc p where p.oid = 'metrics.tap_action(uuid, text, text)'::regprocedure), 'AC-2 card taps name both roles');

-- AC-6: a delegate invites; the owner hears first -----------------------------------------------------------------------
select set_config('t14.code3', pg_temp.invite(2, 't14-3@nexa.test'), true);
select ok(current_setting('t14.code3') ~ '^\d{8}$', 'AC-4 a delegate invites');
select is(pg_temp.mine(3) || pg_temp.claim(3, current_setting('t14.code3')), 'waitingrefused', 'AC-6 not usable before the owner was emailed');
create or replace function app.access_secret(p_name text) returns text language sql stable security definer set search_path = '' as $$
  select '{"region":"ap-south-1","key":"k","secret":"s","from":"a@nexa.test","to":"raja@nexa.test"}' $$;
create or replace function app.notice_post(p_url text, p_date text, p_authorization text, p_body text) returns int language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into pg_temp.mail (host, body) values (p_url, p_body::jsonb);
  return case when (select count(*) from pg_temp.mail) = 1 then 500 else 200 end;
end $$;
select is(app.send_next_person_notice(0), 'http_500', 'AC-6 a failed email is seen');
select is(pg_temp.mine(3), 'waiting', 'and the code still does not work');
insert into app.membership (business_id, user_id, role) values (pg_temp.b(1), pg_temp.u(9), 'owner');
select is(app.send_next_person_notice(0), 'sent', 'it is tried again');
select is((select body #> '{Destination,ToAddresses}' from mail order by at desc limit 1), '["t14-1@nexa.test", "t14-9@nexa.test"]'::jsonb, 'AC-6 to every owner, not to Raja');
select ok((select body::text like '%t14-2@nexa.test%t14-3@nexa.test%' and body::text not like '%' || current_setting('t14.code3') || '%' from mail order by at desc limit 1), 'AC-6 naming both people, without the code');
select is(app.send_next_person_notice(0), null, 'once');
delete from app.membership where user_id = pg_temp.u(9);
select is(pg_temp.claim(3, current_setting('t14.code3')), pg_temp.b(1)::text, 'AC-6 then it works');

-- The page ---------------------------------------------------------------------------------------------------------------
select is((select string_agg(concat_ws('|', p->>'email', p->>'role', p->>'is_me', coalesce(p->>'added_by', '-')), ',') from jsonb_array_elements(pg_temp.people(2)->'people') p),
  't14-1@nexa.test|owner|false|-,t14-2@nexa.test|delegate|true|t14-1@nexa.test,t14-3@nexa.test|delegate|false|t14-2@nexa.test', 'the list: who, role, added by whom');
select is((pg_temp.people(1)->>'can_remove') || (pg_temp.people(2)->>'can_remove') || (pg_temp.people(2)->>'can_add'), 'truefalsetrue', 'only the owner removes, both add');
select is(concat(pg_temp.people(6), pg_temp.people(7), pg_temp.people(4), pg_temp.people(5), pg_temp.people(1, 2)), '', 'AC-12 null for everyone else');

-- AC-7, AC-8, AC-9: taking away ----------------------------------------------------------------------------------------------
select is(pg_temp.remove(3, 2), 'ERROR AIB81 not_allowed', 'AC-8 a delegate cannot remove a delegate, not even who added them');
select is(pg_temp.remove(2, 1), 'ERROR AIB81 not_allowed', 'AC-8 nor the owner');
select is(pg_temp.remove(1, 1), 'ERROR AIB85 not_possible', 'AC-8 an owner is not removed here');
select set_config('t14.code4', pg_temp.invite(2, 't14-4@nexa.test'), true);
update app.person_invite set notified_at = clock_timestamp() where email = 't14-4@nexa.test';
select is(pg_temp.as(3, format('select metrics.cancel_person_invite(%L)', pg_temp.open_id('t14-4@nexa.test'))), 'ERROR AIB81 not_allowed', 'a delegate cancels only their own invitation');
select is(pg_temp.remove(1, 2), 'removed', 'AC-8 the owner removes a delegate');
select is(pg_temp.as(2, format('select app.is_member(%L)', pg_temp.b(1))) || coalesce(pg_temp.people(2)::text, '-'), 'false-', 'AC-9 who sees nothing at once');
select is(pg_temp.mine(4) || pg_temp.claim(4, current_setting('t14.code4')), 'endedrefused', 'AC-7 and whose open invitations have ended');
select is(pg_temp.remove(3, 3) || pg_temp.role(3), 'removednone', 'AC-8 a delegate leaves');
select set_config('t14.code2', pg_temp.invite(1, 't14-2@nexa.test'), true);
select is(pg_temp.as(1, format('select metrics.cancel_person_invite(%L)', pg_temp.open_id('t14-2@nexa.test'))) || pg_temp.claim(2, current_setting('t14.code2')), 'cancelledrefused', 'a cancelled code is dead');

-- AC-5 limits, five wrong codes, AC-10 consent, AC-11 last owner ---------------------------------------------------------
select is((select count(*)::int from generate_series(20, 29) n where pg_temp.invite(1, 't14-' || n || '@nexa.test') ~ '^\d{8}$'), 10, 'AC-5 ten are possible');
select is(pg_temp.invite(1, 't14-4@nexa.test') || pg_temp.invite(1, 't14-8@nexa.test'), 'ERROR AIB80 too_manyERROR AIB80 too_many', 'AC-5 an eleventh is not, whoever it is');
select is((select string_agg(pg_temp.claim(20, 'x'), '') from generate_series(1, 5)) || pg_temp.mine(20), 'refusedrefusedrefusedrefusedrefusedended', 'five wrong codes end an invitation');
select set_config('t14.code5', pg_temp.invite(1, 't14-4@nexa.test'), true);
select is(pg_temp.claim(4, current_setting('t14.code5')), pg_temp.b(1)::text, 'its place is free again');
do $$ begin for i in 1..20 loop perform pg_temp.remove(1, 4), pg_temp.invite(1, 't14-8@nexa.test'); end loop; end $$;
select is((select count(*)::int from app.access_log g where g.business_id = pg_temp.b(1) and g.action in ('invited', 'refused')), 20, 'AC-5 refused tries are counted');
select is(pg_temp.invite(1, 't14-8@nexa.test') || pg_temp.invite(1, 't14-3@nexa.test'), 'ERROR AIB88 daily_limitERROR AIB88 daily_limit', 'AC-5 and 20 a day is the limit');
insert into app.membership (business_id, user_id, role) values (pg_temp.b(1), pg_temp.u(4), 'delegate');
select set_config('t14.at22', pg_temp.mine(22), true);
update app.source_consent set revoked_at = clock_timestamp(), revoked_by = pg_temp.u(1) where business_id = pg_temp.b(1);
select is(pg_temp.mine(21) || pg_temp.role(4) || pg_temp.invite(1, 't14-3@nexa.test'), 'endeddelegateERROR AIB85 not_possible', 'AC-10 without consent invitations end, people stay, nobody is added');
update app.source_consent set revoked_at = null, revoked_by = null where business_id = pg_temp.b(1);
select is(current_setting('t14.at22') || pg_temp.mine(22), 'readyended', 'AC-10 agreeing again does not bring them back');
update app.person_invite set invited_by = pg_temp.u(2) where email = 't14-22@nexa.test';
select is((select i->>'invited_by' from jsonb_array_elements(pg_temp.people(1)->'invitations') i where i->>'email' = 't14-22@nexa.test'), null, 'someone who left is not named any more');
select is(pg_temp.as(5, format('select metrics.admin_remove_owner(%L, %L)', pg_temp.b(1), pg_temp.u(1))) || pg_temp.role(4), 'removed_consent_withdrawnnone', 'AC-11 with the last owner the delegates go too');
select is((select count(*)::int from app.person_invite i where i.business_id = pg_temp.b(1)), 0, 'AC-11 and every invitation, so a new owner sees no email of before');
select ok(pg_temp.as(5, 'select metrics.admin_access()') !~ 't14-(2|3|4)@', 'platform admins are not told who the delegates were');
select pg_temp.invite(8, 't14-23@nexa.test', 5, 2), pg_temp.invite(8, 't14-24@nexa.test', 5, 2);
update app.person_invite set created_at = created_at - interval '40 days', ended_at = clock_timestamp() - interval '31 days', end_reason = 'cancelled' where email = 't14-23@nexa.test';
select app.access_upkeep();
select is((select count(*)::int from app.person_invite i where i.business_id = pg_temp.b(2)), 1, 'AC-13 ended invitations are deleted after 30 days, open ones stay');
\endif
select * from finish();
rollback;
