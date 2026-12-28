-- 09, after the review of the screens (AC-12): the app shows one business per person, so an email that belongs to any
-- business, the sample included and whatever the role, cannot be invited; someone who lost their business can.
begin;
select plan(4);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 4);
\else
create function pg_temp.u(p int) returns uuid language sql immutable as $$ select ('a1310000-0000-4000-8000-00000000000' || p)::uuid $$;
insert into auth.users (id, email, email_confirmed_at) select pg_temp.u(n), 't131-' || n || '@nexa.test', now() from generate_series(1, 3) n;
insert into app.platform_admin (user_id) values (pg_temp.u(1));
insert into app.business (id, name, sector, business_type, state_code, is_sample) values
  ('b1310000-0000-4000-8000-000000000001', 'Sample (test)', 'electronics', 'retailer', 'KA', true);
insert into app.membership (business_id, user_id, role) values ('b1310000-0000-4000-8000-000000000001', pg_temp.u(2), 'owner'), ('b1310000-0000-4000-8000-000000000001', pg_temp.u(3), 'accountant');
insert into app.company_check (id, admin_id, company_id, tally_name, started_at, passed_at)
  values ('d1310000-0000-4000-8000-000000000001', pg_temp.u(1), 'c1310000-0000-4000-8000-000000000001', 'Tally name', now() - interval '2 minutes', now() - interval '1 minute');
create function pg_temp.invite(p_email text) returns text language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.u(1), 'role', 'authenticated', 'aal', 'aal2',
    'amr', jsonb_build_array(jsonb_build_object('method', 'totp', 'timestamp', floor(extract(epoch from clock_timestamp()))::bigint - 5)))::text, true);
  set local role authenticated;
  r := metrics.admin_invite('d1310000-0000-4000-8000-000000000001', p_email, 'Zebra Traders', 'electronics', 'retailer', 'KA');
  reset role;
  return case when r ->> 'code' ~ '^\d{8}$' then 'invited' else 'no code' end;
exception when others then
  reset role;
  return sqlstate;
end $$;
select is(pg_temp.invite('t131-2@nexa.test'), 'AIB86', 'not an owner of the sample business');
select is(pg_temp.invite('T131-3@nexa.test'), 'AIB86', 'nor its accountant');
delete from app.membership where user_id = pg_temp.u(2);
select is(pg_temp.invite('t131-2@nexa.test'), 'invited', 'after losing that business, yes');
select is((select count(*)::int from app.company_invite i where i.email like 't131-%'), 1, 'one invitation was made');
\endif
select * from finish();
rollback;
