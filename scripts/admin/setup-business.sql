-- 04b: set up one real company: its business, its owner and the link to its Tally sync company. No consent is
-- recorded, on purpose: the owner reads and gives it in the app, and nothing is copied from Tally before that.
-- Run by Raja in the SQL editor of the target project. Not a migration; never run in CI.
-- Before running, replace the 6 placeholders in a local copy (never commit the filled-in copy):
--   __OWNER_EMAIL__        the owner's login email (the owner must have signed in to the app once)
--   __SOURCE_COMPANY_ID__  the source company's id (uuid) in the Tally sync DB
--   __BUSINESS_NAME__      the name the owner sees in the app; may not contain "sample"
--   __SECTOR__             electronics, liquor or edible_oil
--   __BUSINESS_TYPE__      distributor, retailer or distributor_retailer
--   __STATE_CODE__         two letters, e.g. KA
-- One statement, so one transaction: everything is created or nothing is. Raises (and creates nothing) if a
-- placeholder is left, the user does not exist, or the source company already has an active link, so a second run
-- stops. Error messages name no email or company id.
do $$
declare
  v_email    text := btrim('__OWNER_EMAIL__');
  v_company  text := btrim('__SOURCE_COMPANY_ID__');
  v_name     text := btrim('__BUSINESS_NAME__');
  v_sector   text := btrim('__SECTOR__');
  v_type     text := btrim('__BUSINESS_TYPE__');
  v_state    text := btrim('__STATE_CODE__');
  v_company_id uuid;
  v_user     uuid;
  v_business uuid;
begin
  if exists (select from unnest(array[v_email, v_company, v_name, v_sector, v_type, v_state]) x where x = '' or x like '\_\_%\_\_') then
    raise exception 'setup-business: replace every __PLACEHOLDER__ before running' using errcode = '22023';
  end if;
  if position('sample' in lower(v_name)) > 0 then
    raise exception 'setup-business: a real business name may not contain "sample"' using errcode = '22023';
  end if;
  v_company_id := v_company::uuid;   -- 22P02 if not a uuid

  select u.id into v_user from auth.users u where lower(u.email) = lower(v_email);
  if v_user is null then
    raise exception 'setup-business: no user with that email; the owner must sign in to the app once first' using errcode = 'P0002';
  end if;
  if exists (select from app.source_link l
              where l.source_system = 'tally' and l.source_company_id = v_company_id and l.unlinked_at is null) then
    raise exception 'setup-business: that source company already has an active link' using errcode = '23505';
  end if;

  insert into app.business (name, sector, business_type, state_code, is_sample)
    values (v_name, v_sector::app.sector, v_type::app.business_type, v_state, false) returning id into v_business;
  insert into app.membership (business_id, user_id, role) values (v_business, v_user, 'owner');
  insert into app.source_link (business_id, source_system, source_company_id, sector)
    values (v_business, 'tally', v_company_id, v_sector::app.sector);

  raise notice 'setup-business: created business %; it waits for the owner''s consent in the app', v_business;
end $$;
