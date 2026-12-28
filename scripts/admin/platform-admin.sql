-- 09 (AC-9): make someone a platform admin, or stop them being one. Run by Raja in the SQL editor of the target project;
-- there is no other way. Not a migration; never run in CI.
-- Before adding: the person signs in to the app once and sets up their authenticator there (address /authenticator).
-- Replace the 2 placeholders in a local copy (never commit the filled-in copy):
--   __ADMIN_EMAIL__  the person's login email
--   __ACTION__       add or remove
-- One statement, so one transaction. Error messages name no email. Running it twice changes nothing more.
do $$
declare
  v_email  text := btrim('__ADMIN_EMAIL__');
  v_action text := btrim('__ACTION__');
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
