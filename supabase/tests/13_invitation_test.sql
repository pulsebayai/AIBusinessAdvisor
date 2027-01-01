-- 09 plan step 4: invitation, claim, "Not my company" and removing an owner (AC-11 to AC-15, AC-17, AC-19), as the app's
-- users and in one rolled-back transaction. The Tally side is not called: passed checks are written directly.
begin;
select plan(66);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 66);
\else

create function pg_temp.u(p int) returns uuid language sql immutable as $$ select ('a1300000-0000-4000-8000-0000000000' || lpad(p::text, 2, '0'))::uuid $$;
create function pg_temp.co(p int) returns uuid language sql immutable as $$ select ('c1300000-0000-4000-8000-0000000000' || lpad(p::text, 2, '0'))::uuid $$;
-- 1 and 2 admins, 3 owner to be, 4 stranger, 5 unconfirmed email, 6 owns a real business, 7 second owner to be, 8 owner of the sample
insert into auth.users (id, email, email_confirmed_at)
  select pg_temp.u(n), 't13-' || n || '@nexa.test', case when n <> 5 then now() end from generate_series(1, 8) n;
insert into app.platform_admin (user_id) values (pg_temp.u(1)), (pg_temp.u(2));
insert into app.business (id, name, sector, business_type, state_code, is_sample) values
  ('b1300000-0000-4000-8000-000000000001', 'Taken (test)', 'electronics', 'retailer', 'KA', false),
  ('b1300000-0000-4000-8000-000000000002', 'Sample (test)', 'electronics', 'retailer', 'KA', true);
insert into app.membership (business_id, user_id, role) values ('b1300000-0000-4000-8000-000000000001', pg_temp.u(6), 'owner'),
  ('b1300000-0000-4000-8000-000000000002', pg_temp.u(8), 'owner');
insert into app.source_link (business_id, source_system, source_company_id, sector) values
  ('b1300000-0000-4000-8000-000000000001', 'tally', pg_temp.co(9), 'electronics'), ('b1300000-0000-4000-8000-000000000002', 'tally', pg_temp.co(8), 'electronics');

create function pg_temp.as(p_user int, p_sql text, p_code_age int default 5) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u(p_user), 'role', 'authenticated', 'aal', case when p_user <= 2 then 'aal2' else 'aal1' end,
    'amr', jsonb_build_array(jsonb_build_object('method', 'totp', 'timestamp', floor(extract(epoch from clock_timestamp()))::bigint - p_code_age)))::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
-- A passed check, and the invitation made from it. Returns the code, or the error.
create function pg_temp.check(p_company int, p_admin int default 1, p_passed_ago text default '1 minute') returns uuid language sql as $$
  insert into app.company_check (admin_id, company_id, tally_name, started_at, passed_at)
    values (pg_temp.u(p_admin), pg_temp.co(p_company), 'Tally name ' || p_company, clock_timestamp() - p_passed_ago::interval - interval '1 minute', clock_timestamp() - p_passed_ago::interval) returning id $$;
create function pg_temp.invite(p_check uuid, p_email text, p_admin int default 1, p_name text default 'Zebra Traders', p_sector text default 'electronics',
  p_type text default 'retailer', p_state text default 'ka') returns text language plpgsql as $$
declare r text;
begin
  r := pg_temp.as(p_admin, format('select metrics.admin_invite(%L, %L, %L, %L, %L, %L)', p_check, p_email, p_name, p_sector, p_type, p_state));
  return case when r ~ '^ERROR' then r else r::jsonb ->> 'code' end;
end $$;
create function pg_temp.notified() returns void language sql as $$ update app.company_invite set notified_at = clock_timestamp() where ended_at is null and notified_at is null $$;
create function pg_temp.claim(p_user int, p_code text) returns text language sql as $$ select coalesce(pg_temp.as(p_user, format('select metrics.claim_invitation(%L)', p_code)), 'refused') $$;
create function pg_temp.mine(p_user int) returns text language sql as $$ select pg_temp.as(p_user, 'select metrics.my_invitation()') $$;

-- AC-11 ---------------------------------------------------------------------------------------------------------
select is(pg_temp.invite(gen_random_uuid(), 't13-3@nexa.test'), 'ERROR AIB84 check_needed', 'AC-11 no invitation without a check');
insert into app.company_check (id, admin_id, company_id, tally_name) values ('d1300000-0000-4000-8000-000000000001', pg_temp.u(1), pg_temp.co(1), 'Tally name 1');
select is(pg_temp.invite('d1300000-0000-4000-8000-000000000001', 't13-3@nexa.test'), 'ERROR AIB84 check_needed', 'AC-11 nor with one that has not passed');
select is(pg_temp.invite(pg_temp.check(1, 2), 't13-3@nexa.test', 1), 'ERROR AIB84 check_needed', 'AC-11 nor with the other admin''s check');
select is(pg_temp.invite(pg_temp.check(1, 1, '31 minutes'), 't13-3@nexa.test'), 'ERROR AIB84 check_needed', 'AC-11 nor 31 minutes after it passed');

-- AC-12 and the details -------------------------------------------------------------------------------------------
select is(pg_temp.invite(pg_temp.check(1), ' T13-1@Nexa.test '), 'ERROR AIB86 email_not_usable', 'AC-12 not the admin''s own email');
select is(pg_temp.invite(pg_temp.check(1), 't13-2@nexa.test'), 'ERROR AIB86 email_not_usable', 'AC-12 not the other admin''s email');
select is(pg_temp.invite(pg_temp.check(1), 't13-6@nexa.test'), 'ERROR AIB86 email_not_usable', 'AC-12 not an email that owns a real business');
select is(pg_temp.invite(pg_temp.check(9), 't13-3@nexa.test'), 'ERROR AIB85 not_possible', 'AC-12 not a company that is linked');
select is((select string_agg(pg_temp.invite(pg_temp.check(1), e), ',') from unnest(array[null, '', 'x', 'a@b', 'a b@c.test', 'a@b.test,c@d.test']) e),
  'ERROR AIB87 invalid_details,ERROR AIB87 invalid_details,ERROR AIB87 invalid_details,ERROR AIB87 invalid_details,ERROR AIB87 invalid_details,ERROR AIB87 invalid_details', 'an email that is not one address is refused');
select is(pg_temp.invite(pg_temp.check(1), 't13-3@nexa.test', 1, ' '), 'ERROR AIB87 invalid_details', 'an empty business name is refused');
select is(pg_temp.invite(pg_temp.check(1), 't13-3@nexa.test', 1, 'My Sample shop'), 'ERROR AIB87 invalid_details', 'so is one that says sample');
select is(pg_temp.invite(pg_temp.check(1), 't13-3@nexa.test', 1, 'Zebra', 'bakery'), 'ERROR AIB87 invalid_details', 'so is an unknown sector');
select is(pg_temp.invite(pg_temp.check(1), 't13-3@nexa.test', 1, 'Zebra', 'electronics', null), 'ERROR AIB87 invalid_details', 'so is a missing business type');
select is(pg_temp.invite(pg_temp.check(1), 't13-3@nexa.test', 1, 'Zebra', 'electronics', 'retailer', 'KAR'), 'ERROR AIB87 invalid_details', 'so is a state that is not two letters');
select is((select count(*)::int from app.company_invite), 0, 'none of these left an invitation');

-- The invitation; AC-13, AC-15, AC-16 (it waits for the notice) ----------------------------------------------------
select is(pg_temp.mine(3), 'none', 'the owner to be has no invitation yet');
select set_config('t13.check', pg_temp.check(1)::text, true);
select matches(set_config('t13.code', pg_temp.invite(current_setting('t13.check')::uuid, ' T13-3@Nexa.test'), true), '^[0-9]{8}$', 'AC-11 a passed check gives an invitation with an 8-digit code');
select is(pg_temp.invite(current_setting('t13.check')::uuid, 't13-7@nexa.test'), 'ERROR AIB84 check_needed', 'AC-11 a check works once');
select is((select concat_ws('|', email, role, state_code, invited_by = pg_temp.u(1), expires_at - created_at between interval '13 days 23 hours' and interval '14 days 1 hour') from app.company_invite),
  't13-3@nexa.test|owner|KA|t|t', 'it is for that email, as an owner, for 14 days');
select is((select count(*)::int from app.company_invite i where i::text like '%' || current_setting('t13.code') || '%')
        + (select count(*)::int from app.access_log g where g::text like '%' || current_setting('t13.code') || '%'), 0, 'AC-15 the code is stored nowhere');
select is(pg_temp.invite(pg_temp.check(1), 't13-7@nexa.test'), 'ERROR AIB85 not_possible', 'AC-12 not a company with an open invitation');
select is(pg_temp.invite(pg_temp.check(2), 't13-3@nexa.test'), 'ERROR AIB86 email_not_usable', 'nor an email with one');
select is(pg_temp.mine(3), 'waiting', 'AC-16 it waits for the notice');
select is(pg_temp.claim(3, current_setting('t13.code')), 'refused', 'AC-13 the right code does not work before the notice');
select is((select wrong_tries from app.company_invite), 0, 'and that try is not counted');
select pg_temp.notified();
select is(pg_temp.mine(3), 'ready', 'after the notice it is ready');
select is(pg_temp.mine(4) || pg_temp.mine(5), 'nonenone', 'nobody else is told');
select is(pg_temp.claim(4, current_setting('t13.code')), 'refused', 'AC-13 another person''s right code does not work');
update app.company_invite set email = 't13-5@nexa.test';
select is(pg_temp.mine(5) || pg_temp.claim(5, current_setting('t13.code')), 'nonerefused', 'AC-13 nor does an email that is not confirmed');
update app.company_invite set email = 't13-3@nexa.test';
select is(pg_temp.claim(3, '00000000') || pg_temp.claim(3, null) || pg_temp.claim(3, '') || pg_temp.claim(3, repeat('9', 1000)), 'refusedrefusedrefusedrefused', 'AC-13 wrong codes get the same answer');
select is((select wrong_tries::text || (ended_at is null)::text from app.company_invite), '4true', 'AC-13 four are counted');
savepoint four;
select is(pg_temp.claim(3, '00000000') || pg_temp.claim(3, current_setting('t13.code')) || pg_temp.mine(3), 'refusedrefusedended', 'AC-13 the fifth ends it, also for the right code');
select is((select string_agg(action, ',' order by id) from app.access_log where action in ('code_failed', 'locked')), 'code_failed,code_failed,code_failed,code_failed,code_failed,locked', 'AC-10 every wrong code is logged');
rollback to four;
savepoint four;
update app.company_invite set expires_at = clock_timestamp() - interval '1 second';
select is(pg_temp.claim(3, current_setting('t13.code')) || pg_temp.mine(3), 'refusedended', 'AC-13 an expired one does not work');
select is(pg_temp.invite(pg_temp.check(1), 't13-7@nexa.test') ~ '^[0-9]{8}$', true, 'and leaves room for a new one');
rollback to four;
savepoint four;
insert into app.platform_admin (user_id) values (pg_temp.u(3));
select is(pg_temp.claim(3, current_setting('t13.code')), 'refused', 'AC-12 someone who became an admin cannot claim');
rollback to four;
savepoint four;
insert into app.source_link (business_id, source_system, source_company_id, sector) values ('b1300000-0000-4000-8000-000000000001', 'tally', pg_temp.co(1), 'electronics')
  on conflict do nothing;
update app.source_link set unlinked_at = now() where source_company_id = pg_temp.co(9);
insert into app.source_link (business_id, source_system, source_company_id, sector) select 'b1300000-0000-4000-8000-000000000001', 'tally', pg_temp.co(1), 'electronics'
  where not exists (select from app.source_link where source_company_id = pg_temp.co(1));
select is(pg_temp.claim(3, current_setting('t13.code')), 'refused', 'AC-12 a company linked meanwhile cannot be claimed');
select is((select count(*)::int from app.business where name = 'Zebra Traders'), 0, 'AC-14 a refused claim creates nothing');
rollback to four;

-- The claim ------------------------------------------------------------------------------------------------------
select matches(set_config('t13.biz', pg_temp.claim(3, ' ' || left(current_setting('t13.code'), 4) || ' ' || right(current_setting('t13.code'), 4)), true), '^[0-9a-f-]{36}$', 'AC-13 the right code works, with spaces too');
select is((select concat_ws('|', b.name, b.sector, b.business_type, b.state_code, b.is_sample, m.role, l.source_company_id = pg_temp.co(1)) from app.business b
    join app.membership m on m.business_id = b.id and m.user_id = pg_temp.u(3) join app.source_link l on l.business_id = b.id and l.unlinked_at is null where b.id = current_setting('t13.biz')::uuid),
  'Zebra Traders|electronics|retailer|KA|f|owner|t', 'business, owner and link are created');
select is(pg_temp.claim(3, current_setting('t13.code')) || pg_temp.mine(3), 'refusednone', 'it works once');
select is((select count(*)::int from app.source_consent where business_id = current_setting('t13.biz')::uuid), 0, 'no consent is recorded');

-- AC-17 ----------------------------------------------------------------------------------------------------------
create function pg_temp.company(p_user int) returns text language sql as $$ select coalesce(pg_temp.as(p_user, format('select metrics.consent_company(%L)', current_setting('t13.biz'))), 'none') $$;
select is(pg_temp.company(3)::jsonb, '{"tally_name": "Tally name 1", "rejected": false}'::jsonb, 'AC-17 the owner sees Tally''s own name');
select is(pg_temp.company(4) || pg_temp.company(1), 'nonenone', 'AC-17 nobody else does, not even an admin');
select is(pg_temp.as(8, $$select metrics.consent_company('b1300000-0000-4000-8000-000000000002')$$), null, 'a business set up without an invitation shows none');
select is(pg_temp.as(4, format('select metrics.reject_company(%L)', current_setting('t13.biz'))), 'ERROR AIB81 not_allowed', 'AC-17 a stranger cannot reject it');
select is(pg_temp.as(3, format('select metrics.reject_company(%L)', current_setting('t13.biz'))) || pg_temp.as(3, format('select metrics.reject_company(%L)', current_setting('t13.biz'))), 'recordedrecorded', 'AC-17 the owner can');
select is((select count(*)::int from app.access_log where action = 'company_rejected') || '|' || (select count(*)::int from app.source_consent where business_id = current_setting('t13.biz')::uuid), '1|0', 'AC-17 logged once, and nothing is agreed');
select is(pg_temp.as(1, format($$select x->>'rejected_at' is not null from jsonb_array_elements(metrics.admin_access()->'businesses') x where x->>'id' = %L$$, current_setting('t13.biz'))), 'true', 'AC-17 the admins see it');

-- AC-19 ----------------------------------------------------------------------------------------------------------
create function pg_temp.remove(p_user int, p_business text default current_setting('t13.biz'), p_age int default 5) returns text language sql as $$
  select pg_temp.as(1, format('select metrics.admin_remove_owner(%L, %L)', p_business, pg_temp.u(p_user)), p_age) $$;
select is(pg_temp.remove(4), 'ERROR AIB85 not_possible', 'someone who is not an owner cannot be removed');
select is(pg_temp.remove(8, 'b1300000-0000-4000-8000-000000000002'), 'ERROR AIB85 not_possible', 'the sample company''s owner cannot be removed here');
savepoint r;
select is(pg_temp.remove(3), 'removed_business_deleted', 'a business that never had a consent goes with its last owner');
select is((select count(*)::int from app.business where id = current_setting('t13.biz')::uuid) || pg_temp.invite(pg_temp.check(1), 't13-3@nexa.test') ~ '^0[0-9]{8}$', true, 'and company and email are free again');
rollback to r;
insert into app.source_consent (business_id, source_system, consent_text_version, granted_by) values (current_setting('t13.biz')::uuid, 'tally', 'tally-v1', pg_temp.u(3));
select is(pg_temp.as(3, format('select metrics.reject_company(%L)', current_setting('t13.biz'))), 'ERROR AIB81 not_allowed', 'after agreeing, "Not my company" is no longer the way');
select is(pg_temp.remove(3), 'removed_consent_withdrawn', 'AC-19 removing the last owner withdraws the consent');
select is((select concat_ws('|', count(*), bool_and(revoked_at is not null), bool_and(revoked_by = pg_temp.u(1))) from app.source_consent where business_id = current_setting('t13.biz')::uuid), '1|t|t', 'AC-19 with who and when');
select is((select count(*)::int from app.source_link where business_id = current_setting('t13.biz')::uuid and unlinked_at is null), 1, 'AC-19 business and link stay');
select is(pg_temp.invite(null, 't13-7@nexa.test'), 'ERROR AIB84 check_needed', 'AC-19 a new owner needs a new check');
select set_config('t13.code2', pg_temp.invite(pg_temp.check(1, 2), 't13-7@nexa.test', 2, 'Ignored'), true); select pg_temp.notified();
select is(pg_temp.claim(7, current_setting('t13.code2')), current_setting('t13.biz'), 'AC-19 and gets the same business');
select is((select b.name || '|' || string_agg(m.user_id::text, ',') from app.business b join app.membership m on m.business_id = b.id where b.id = current_setting('t13.biz')::uuid group by b.name), 'Zebra Traders|' || pg_temp.u(7), 'AC-19 with its own name and no trace of the first owner');

-- Cancelling; the log; AC-15 --------------------------------------------------------------------------------------
select set_config('t13.code3', pg_temp.invite(pg_temp.check(3), 't13-4@nexa.test'), true); select pg_temp.notified();
select is(pg_temp.as(2, format('select metrics.admin_cancel(%L)', (select id from app.company_invite where ended_at is null))) || pg_temp.claim(4, current_setting('t13.code3')) || pg_temp.mine(4), 'cancelledrefusedended', 'a cancelled invitation does not work');
select is((select string_agg(action || coalesce(right(actor::text, 1), '-'), ',' order by id) from app.access_log where action not in ('code_failed')),
  'invited1,claimed3,company_rejected3,owner_removed1,consent_withdrawn1,invited2,claimed7,invited1,cancelled2', 'AC-10 every step is logged with who did it');
select throws_ok('update app.access_log set actor = null', 'AIB55', null, 'AC-10 the log cannot be changed');
select throws_ok('delete from app.access_log', 'AIB55', null, 'AC-10 nor deleted');
update app.company_invite set ended_at = ended_at - interval '29 days' where end_reason = 'cancelled';
select app.access_upkeep();
select is((select email from app.company_invite where end_reason = 'cancelled'), 't13-4@nexa.test', 'AC-15 the email is still there after 29 days');
update app.company_invite set ended_at = ended_at - interval '2 days' where end_reason = 'cancelled';
select app.access_upkeep();
select is((select concat_ws('|', email, tally_name) from app.company_invite where end_reason = 'cancelled'), '', 'AC-15 and gone, with Tally''s name, after 30');
\endif
select * from finish();
rollback;
