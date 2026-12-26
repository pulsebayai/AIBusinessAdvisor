-- 04b A2: an owner agrees only with an emailed code entered in the last 10 minutes; the server reads its time from the
-- sign-in token. Everything runs in a rolled-back transaction; on hosted dev nothing is written.
begin;
select plan(11);

select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 11);
\else

insert into auth.users (id, email) values ('a9f00000-0000-4000-8000-000000000001', 't09-fresh-1@nexa.test'), ('a9f00000-0000-4000-8000-000000000002', 't09-fresh-2@nexa.test');
insert into app.business (id, name, sector, business_type, state_code, is_sample)
  values ('b9f00000-0000-4000-8000-000000000001', 'Fresh code (test)', 'electronics', 'retailer', 'KA', true);
insert into app.membership (business_id, user_id, role) values
  ('b9f00000-0000-4000-8000-000000000001', 'a9f00000-0000-4000-8000-000000000001', 'owner'),
  ('b9f00000-0000-4000-8000-000000000001', 'a9f00000-0000-4000-8000-000000000002', 'accountant');
insert into app.source_link (business_id, source_system, source_company_id, sector)
  values ('b9f00000-0000-4000-8000-000000000001', 'tally', 'c9f00000-0000-4000-8000-000000000001', 'electronics');

-- p_amr is the token's `amr` claim; null = no such claim.
create function pg_temp.as(p_user int, p_amr text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', (jsonb_build_object('sub', 'a9f00000-0000-4000-8000-00000000000' || p_user, 'role', 'authenticated')
    || coalesce(jsonb_build_object('amr', p_amr::jsonb), '{}'))::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.code(p_seconds_ago int, p_method text default 'otp') returns text language sql as $$
  select jsonb_build_array(jsonb_build_object('method', p_method, 'timestamp', floor(extract(epoch from clock_timestamp()))::bigint - p_seconds_ago))::text $$;
create function pg_temp.give(p_amr text, p_user int default 1, p_version text default 'tally-v1') returns text language sql as $$
  select pg_temp.as(p_user, p_amr, format('select metrics.give_consent(''b9f00000-0000-4000-8000-000000000001'', %L)', p_version)) $$;

select is(pg_temp.give(pg_temp.code(660)), 'ERROR AIB56 fresh_code_needed', 'AC-A2-1: a code from 11 minutes ago is too old');
select is(pg_temp.give(pg_temp.code(-120)), 'ERROR AIB56 fresh_code_needed', 'a time in the future is not fresh');
select is(pg_temp.give(pg_temp.code(5, 'password')), 'ERROR AIB56 fresh_code_needed', 'another way of signing in is not an emailed code');
select is((select string_agg(distinct pg_temp.give(x), ' ; ') from unnest(array[null, 'null', '[]', '{}', '"otp"', '["otp"]', '[{"method": "otp"}]', '[{"method": "otp", "timestamp": "soon"}]']) x),
  'ERROR AIB56 fresh_code_needed', 'a missing or unreadable claim is not fresh, and is not another error');
select is((select count(*)::int from app.source_consent where business_id = 'b9f00000-0000-4000-8000-000000000001'), 0, 'AC-A2-1: nothing was recorded');
select is(pg_temp.give(pg_temp.code(5), 2) || ' ; ' || pg_temp.give(null, 2), 'ERROR AIB51 not_allowed ; ERROR AIB51 not_allowed', 'a fresh code gives nobody else the right');
select is(pg_temp.give(null, 1, 'old-v0'), 'ERROR AIB53 old_version', 'an old wording is reported before a code is asked for');
select is(pg_temp.give((pg_temp.code(86400)::jsonb || pg_temp.code(540)::jsonb)::text), 'given', 'AC-A2-2: the newest code counts, up to 10 minutes');
select is((select concat_ws('|', count(*), min(granted_by::text)) from app.source_consent where business_id = 'b9f00000-0000-4000-8000-000000000001' and revoked_at is null),
  '1|a9f00000-0000-4000-8000-000000000001', 'AC-A2-2: recorded once, for that person');
select is(pg_temp.give(pg_temp.code(86400)), 'given', 'already given: no code is needed');
select is(pg_temp.as(1, pg_temp.code(86400), $$select metrics.withdraw_consent('b9f00000-0000-4000-8000-000000000001')$$), 'withdrawn_deleting', 'AC-A2-4: withdrawing needs no fresh code');
\endif

select * from finish();
rollback;
