-- 09 AC-9: platform-admin.sql, run as it is. Each block below is the script with its placeholders filled in;
-- tests/scripts/admin-scripts.test.ts fails when a block and the script differ.
begin;
select plan(11);
select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 11);
\else
create function pg_temp.add() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email  text := btrim('Admin-t13@nexa.test');
  v_action text := btrim('add');
  v_user   uuid;
begin
  if v_email = '' or v_email like '\_\_%\_\_' or v_action not in ('add', 'remove') then
    raise exception 'platform-admin: replace both placeholders before running; the action is add or remove' using errcode = '22023';
  end if;
  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email) and u.email_confirmed_at is not null;
  if v_user is null then
    raise exception 'platform-admin: no user with that email; they must sign in to the app once first' using errcode = 'P0002';
  end if;
  if v_action = 'remove' then
    update app.platform_admin a set removed_at = clock_timestamp() where a.user_id = v_user and a.removed_at is null;
    if found then insert into app.access_log (action, subject) values ('admin_removed', v_user); end if;
    raise notice 'platform-admin: not an admin any more';
    return;
  end if;
  if not exists (select from auth.mfa_factors f where f.user_id = v_user and f.factor_type = 'totp' and f.status = 'verified') then
    raise exception 'platform-admin: they must set up their authenticator in the app first' using errcode = '55000';
  end if;
  if exists (select from app.membership m join app.business b on b.id = m.business_id where m.user_id = v_user and m.role = 'owner' and not b.is_sample) then
    raise exception 'platform-admin: an owner of a real business cannot be an admin with the same email' using errcode = '22023';
  end if;
  insert into app.platform_admin as a (user_id) values (v_user)
    on conflict (user_id) do update set added_at = clock_timestamp(), removed_at = null where a.removed_at is not null;
  if found then insert into app.access_log (action, subject) values ('admin_added', v_user); end if;
  raise notice 'platform-admin: is an admin';
end $$;
$script$; end $f$;
create function pg_temp.add_nobody() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email  text := btrim('nobody-t13@nexa.test');
  v_action text := btrim('add');
  v_user   uuid;
begin
  if v_email = '' or v_email like '\_\_%\_\_' or v_action not in ('add', 'remove') then
    raise exception 'platform-admin: replace both placeholders before running; the action is add or remove' using errcode = '22023';
  end if;
  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email) and u.email_confirmed_at is not null;
  if v_user is null then
    raise exception 'platform-admin: no user with that email; they must sign in to the app once first' using errcode = 'P0002';
  end if;
  if v_action = 'remove' then
    update app.platform_admin a set removed_at = clock_timestamp() where a.user_id = v_user and a.removed_at is null;
    if found then insert into app.access_log (action, subject) values ('admin_removed', v_user); end if;
    raise notice 'platform-admin: not an admin any more';
    return;
  end if;
  if not exists (select from auth.mfa_factors f where f.user_id = v_user and f.factor_type = 'totp' and f.status = 'verified') then
    raise exception 'platform-admin: they must set up their authenticator in the app first' using errcode = '55000';
  end if;
  if exists (select from app.membership m join app.business b on b.id = m.business_id where m.user_id = v_user and m.role = 'owner' and not b.is_sample) then
    raise exception 'platform-admin: an owner of a real business cannot be an admin with the same email' using errcode = '22023';
  end if;
  insert into app.platform_admin as a (user_id) values (v_user)
    on conflict (user_id) do update set added_at = clock_timestamp(), removed_at = null where a.removed_at is not null;
  if found then insert into app.access_log (action, subject) values ('admin_added', v_user); end if;
  raise notice 'platform-admin: is an admin';
end $$;
$script$; end $f$;
create function pg_temp.remove() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email  text := btrim('admin-t13@nexa.test');
  v_action text := btrim('remove');
  v_user   uuid;
begin
  if v_email = '' or v_email like '\_\_%\_\_' or v_action not in ('add', 'remove') then
    raise exception 'platform-admin: replace both placeholders before running; the action is add or remove' using errcode = '22023';
  end if;
  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email) and u.email_confirmed_at is not null;
  if v_user is null then
    raise exception 'platform-admin: no user with that email; they must sign in to the app once first' using errcode = 'P0002';
  end if;
  if v_action = 'remove' then
    update app.platform_admin a set removed_at = clock_timestamp() where a.user_id = v_user and a.removed_at is null;
    if found then insert into app.access_log (action, subject) values ('admin_removed', v_user); end if;
    raise notice 'platform-admin: not an admin any more';
    return;
  end if;
  if not exists (select from auth.mfa_factors f where f.user_id = v_user and f.factor_type = 'totp' and f.status = 'verified') then
    raise exception 'platform-admin: they must set up their authenticator in the app first' using errcode = '55000';
  end if;
  if exists (select from app.membership m join app.business b on b.id = m.business_id where m.user_id = v_user and m.role = 'owner' and not b.is_sample) then
    raise exception 'platform-admin: an owner of a real business cannot be an admin with the same email' using errcode = '22023';
  end if;
  insert into app.platform_admin as a (user_id) values (v_user)
    on conflict (user_id) do update set added_at = clock_timestamp(), removed_at = null where a.removed_at is not null;
  if found then insert into app.access_log (action, subject) values ('admin_added', v_user); end if;
  raise notice 'platform-admin: is an admin';
end $$;
$script$; end $f$;
create function pg_temp.no_action() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email  text := btrim('admin-t13@nexa.test');
  v_action text := btrim('promote');
  v_user   uuid;
begin
  if v_email = '' or v_email like '\_\_%\_\_' or v_action not in ('add', 'remove') then
    raise exception 'platform-admin: replace both placeholders before running; the action is add or remove' using errcode = '22023';
  end if;
  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email) and u.email_confirmed_at is not null;
  if v_user is null then
    raise exception 'platform-admin: no user with that email; they must sign in to the app once first' using errcode = 'P0002';
  end if;
  if v_action = 'remove' then
    update app.platform_admin a set removed_at = clock_timestamp() where a.user_id = v_user and a.removed_at is null;
    if found then insert into app.access_log (action, subject) values ('admin_removed', v_user); end if;
    raise notice 'platform-admin: not an admin any more';
    return;
  end if;
  if not exists (select from auth.mfa_factors f where f.user_id = v_user and f.factor_type = 'totp' and f.status = 'verified') then
    raise exception 'platform-admin: they must set up their authenticator in the app first' using errcode = '55000';
  end if;
  if exists (select from app.membership m join app.business b on b.id = m.business_id where m.user_id = v_user and m.role = 'owner' and not b.is_sample) then
    raise exception 'platform-admin: an owner of a real business cannot be an admin with the same email' using errcode = '22023';
  end if;
  insert into app.platform_admin as a (user_id) values (v_user)
    on conflict (user_id) do update set added_at = clock_timestamp(), removed_at = null where a.removed_at is not null;
  if found then insert into app.access_log (action, subject) values ('admin_added', v_user); end if;
  raise notice 'platform-admin: is an admin';
end $$;
$script$; end $f$;

insert into auth.users (id, email, email_confirmed_at) values ('a1340000-0000-4000-8000-000000000001', 'admin-t13@nexa.test', now());
select throws_ok('select pg_temp.add_nobody()', 'P0002', null, 'someone who never signed in is refused');
select throws_ok('select pg_temp.no_action()', '22023', null, 'the action is add or remove');
select throws_ok('select pg_temp.add()', '55000', null, 'AC-9 someone without an authenticator is refused');
insert into auth.mfa_factors (id, user_id, factor_type, status, created_at, updated_at) values (gen_random_uuid(), 'a1340000-0000-4000-8000-000000000001', 'totp', 'unverified', now(), now());
select throws_ok('select pg_temp.add()', '55000', null, 'AC-9 so is one who has not finished setting it up');
update auth.mfa_factors set status = 'verified' where user_id = 'a1340000-0000-4000-8000-000000000001';
savepoint s;
insert into app.business (id, name, sector, business_type, state_code) values ('b1340000-0000-4000-8000-000000000001', 'Own (test)', 'electronics', 'retailer', 'KA');
insert into app.membership (business_id, user_id, role) values ('b1340000-0000-4000-8000-000000000001', 'a1340000-0000-4000-8000-000000000001', 'owner');
select throws_ok('select pg_temp.add()', '22023', null, 'an owner of a real business is refused');
rollback to s;
select lives_ok('select pg_temp.add(), pg_temp.add()', 'then they are added');
select is((select count(*)::int from app.platform_admin where user_id = 'a1340000-0000-4000-8000-000000000001' and removed_at is null), 1, 'once');
select lives_ok('select pg_temp.remove(), pg_temp.remove()', 'and removed');
select is((select removed_at is not null from app.platform_admin where user_id = 'a1340000-0000-4000-8000-000000000001'), true, 'the row stays, marked removed');
select lives_ok('select pg_temp.add()', 'and can come back');
select is((select string_agg(action, ',' order by id) from app.access_log where subject = 'a1340000-0000-4000-8000-000000000001'), 'admin_added,admin_removed,admin_added', 'AC-10 each change is logged once');
\endif
select * from finish();
rollback;
