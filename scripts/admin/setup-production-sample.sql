-- 01c AC-23: put the made-up sample company (Nexa) into a NEW production database as its first business, marked as
-- sample, so the setup can be checked with made-up data before any real business is added.
-- Run once by Raja in the production project's SQL editor, after the release. Not a migration; never run in CI.
-- Before running, replace the 2 placeholders in a local copy (never commit the filled-in copy):
--   __OWNER_EMAIL__        your login email (the user must already exist: Authentication, Users)
--   __SAMPLE_COMPANY_ID__  the sample company's id (uuid) in the Tally sync DB
-- Sample means: figures no accountant has certified are shown, and a consent nobody gave in the app is recorded, as
-- `sample-setup-1`. Neither may ever happen to a real company, so it refuses (42501) as soon as any business exists.
-- One statement, so one transaction: everything is created or nothing is. Also raises if a placeholder is left
-- (22023) or the user does not exist (P0002). Error messages name no email or company id.
-- Set up a real company with setup-business.sql, never with this script.
do $$
declare
  v_email    text := btrim('__OWNER_EMAIL__');
  v_company  text := btrim('__SAMPLE_COMPANY_ID__');
  v_company_id uuid;
  v_user     uuid;
  v_business uuid;
begin
  if v_email like '\_\_%\_\_' or v_company like '\_\_%\_\_' then
    raise exception 'setup-production-sample: replace every __PLACEHOLDER__ before running' using errcode = '22023';
  end if;
  lock table app.business in share row exclusive mode;
  if exists (select from app.business) then
    raise exception 'setup-production-sample: refused, this database already holds a business' using errcode = '42501';
  end if;
  v_company_id := v_company::uuid;   -- 22P02 if not a uuid

  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email);
  if v_user is null then
    raise exception 'setup-production-sample: no user with that email' using errcode = 'P0002';
  end if;

  insert into app.business (name, sector, business_type, state_code, is_sample)
    values ('Nexa live sample', 'electronics', 'retailer', 'KA', true)
    returning id into v_business;
  insert into app.membership (business_id, user_id, role) values (v_business, v_user, 'owner');
  insert into app.source_link (business_id, source_system, source_company_id, sector)
    values (v_business, 'tally', v_company_id, 'electronics');
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_by)
    values (v_business, 'tally', 'sample-setup-1', v_user);

  raise notice 'setup-production-sample: created sample business % with owner membership, link and consent', v_business;
end $$;
