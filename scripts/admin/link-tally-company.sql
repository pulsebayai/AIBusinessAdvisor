-- 02: link one Tally sync company to a new "Nexa live sample" business on dev (spec M-3, §API & app impact).
-- Sample data only: it records a consent nobody gave in the app. Set up a real company with setup-business.sql.
-- Run by Raja in the dev SQL editor (plan setup 5), after PR-C merges. Not a migration; never run in CI.
-- Before running, replace the 3 placeholders in a local copy (never commit the filled-in copy):
--   __OWNER_EMAIL__           Raja's dev login email (must already exist in auth.users)
--   __SOURCE_COMPANY_ID__     the source company's id (uuid) in the Tally sync DB
--   __CONSENT_TEXT_VERSION__  consent text version, e.g. dev-sample-1 (1-40 characters)
-- One statement, so one transaction: either the business, owner membership, link and consent are all created,
-- or nothing is. Raises (and creates nothing) if a placeholder is left, the user does not exist, the source
-- company already has an active link, this is not a dev database (it has no test user), or an owner here has already
-- agreed to a reviewed wording. Error messages name no email or company id.
do $$
declare
  v_email   text := btrim('__OWNER_EMAIL__');
  v_company text := btrim('__SOURCE_COMPANY_ID__');
  v_version text := btrim('__CONSENT_TEXT_VERSION__');
  v_user     uuid;
  v_company_id uuid;
  v_business uuid;
begin
  if v_email like '\_\_%\_\_' or v_company like '\_\_%\_\_' or v_version like '\_\_%\_\_' then
    raise exception 'link-tally-company: replace every __PLACEHOLDER__ before running' using errcode = '22023';
  end if;
  if not exists (select from auth.users u where u.email = 'owner@nexa.test') then   -- fixtures are never loaded on prod
    raise exception 'link-tally-company: not a dev database; use setup-business.sql' using errcode = '42501';
  end if;
  if exists (select from app.source_consent c join app.consent_text t on t.version = c.consent_text_version
              where t.reviewed_on is not null) then
    raise exception 'link-tally-company: real owners have agreed here; use setup-business.sql' using errcode = '42501';
  end if;
  v_company_id := v_company::uuid;   -- 22P02 if not a uuid

  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email);
  if v_user is null then
    raise exception 'link-tally-company: no auth user with that email' using errcode = 'P0002';
  end if;

  if exists (select from app.source_link l
             where l.source_system = 'tally' and l.source_company_id = v_company_id and l.unlinked_at is null) then
    raise exception 'link-tally-company: that source company already has an active link' using errcode = '23505';
  end if;

  insert into app.business (name, sector, business_type, state_code)
    values ('Nexa live sample', 'electronics', 'retailer', 'KA')
    returning id into v_business;
  insert into app.membership (business_id, user_id, role) values (v_business, v_user, 'owner');
  insert into app.source_link (business_id, source_system, source_company_id, sector)
    values (v_business, 'tally', v_company_id, 'electronics');
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_by)
    values (v_business, 'tally', v_version, v_user);

  raise notice 'link-tally-company: created business % with owner membership, link and consent', v_business;
end $$;
