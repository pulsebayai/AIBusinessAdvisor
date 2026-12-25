-- 01c (spec AC-5): link one Tally sync company to a NEW business with its own name, owner and consent version.
-- STAGING ONLY, for made-up companies: it records a consent nobody gave in the app, so it refuses (42501) on a
-- database without the staging marker (mark-staging.sql). A real company is set up with setup-business.sql, and its
-- owner gives consent in the app.
-- Run by Raja in the staging project's SQL editor. Not a migration; never run in CI.
-- Before running, replace the 6 placeholders in a local copy (never commit the filled-in copy):
--   __OWNER_EMAIL__           the owner's login email (must already exist in auth.users)
--   __SOURCE_COMPANY_ID__     the source company's id (uuid) in the Tally sync DB
--   __BUSINESS_NAME__         the business name shown in the app (1-120 characters; may not contain "sample")
--   __BUSINESS_TYPE__         an app.business_type value, e.g. retailer or distributor
--   __STATE_CODE__            two capital letters, e.g. KA
--   __CONSENT_TEXT_VERSION__  the consent text version the owner accepted (1-40 characters; not dev-…)
-- One statement, so one transaction: either the business (sector electronics, is_sample false), owner membership,
-- link and consent are all created, or nothing is. Raises (and creates nothing) if a placeholder is left (22023),
-- the user does not exist (P0002), the source company already has an active link (23505), the consent version
-- starts with dev- (22023) or the name contains "sample" (22023). Error messages name no email, company id or name.
-- For the synthetic dev sample use link-tally-company.sql instead.
do $$
declare
  v_email   text := btrim('__OWNER_EMAIL__');
  v_company text := btrim('__SOURCE_COMPANY_ID__');
  v_name    text := btrim('__BUSINESS_NAME__');
  v_type    text := btrim('__BUSINESS_TYPE__');
  v_state   text := btrim('__STATE_CODE__');
  v_version text := btrim('__CONSENT_TEXT_VERSION__');
  v_user       uuid;
  v_company_id uuid;
  v_business   uuid;
begin
  if v_email like '\_\_%\_\_' or v_company like '\_\_%\_\_' or v_name like '\_\_%\_\_'
     or v_type like '\_\_%\_\_' or v_state like '\_\_%\_\_' or v_version like '\_\_%\_\_' then
    raise exception 'link-business: replace every __PLACEHOLDER__ before running' using errcode = '22023';
  end if;
  if to_regnamespace('aiba_env_staging') is null then
    raise exception 'link-business: staging only; set up a real company with setup-business.sql' using errcode = '42501';
  end if;
  if lower(v_version) like 'dev-%' then
    raise exception 'link-business: a dev- consent version is for the dev sample only' using errcode = '22023';
  end if;
  if position('sample' in lower(v_name)) > 0 then
    raise exception 'link-business: a real business name may not contain "sample"' using errcode = '22023';
  end if;
  v_company_id := v_company::uuid;   -- 22P02 if not a uuid

  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email);
  if v_user is null then
    raise exception 'link-business: no auth user with that email' using errcode = 'P0002';
  end if;

  if exists (select from app.source_link l
             where l.source_system = 'tally' and l.source_company_id = v_company_id and l.unlinked_at is null) then
    raise exception 'link-business: that source company already has an active link' using errcode = '23505';
  end if;

  insert into app.business (name, sector, business_type, state_code, is_sample)
    values (v_name, 'electronics', v_type::app.business_type, v_state, false)
    returning id into v_business;
  insert into app.membership (business_id, user_id, role) values (v_business, v_user, 'owner');
  insert into app.source_link (business_id, source_system, source_company_id, sector)
    values (v_business, 'tally', v_company_id, 'electronics');
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_by)
    values (v_business, 'tally', v_version, v_user);

  raise notice 'link-business: created business % with owner membership, link and consent', v_business;
end $$;
