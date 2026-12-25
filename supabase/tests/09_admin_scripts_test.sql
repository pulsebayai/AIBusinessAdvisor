-- 04b plan step 5: the two admin scripts, run as they are. Each block below is the script with its placeholders filled in;
-- tests/scripts/admin-scripts.test.ts fails when a block and its script differ.
begin;
select plan(15);
create function pg_temp.setup() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email    text := btrim('Owner@nexa.test');
  v_company  text := btrim('c4b00000-0000-4000-8000-000000000001');
  v_name     text := btrim('Setup Test Traders');
  v_sector   text := btrim('electronics');
  v_type     text := btrim('retailer');
  v_state    text := btrim('KA');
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
$script$; end $f$;
create function pg_temp.setup_sample() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email    text := btrim('Owner@nexa.test');
  v_company  text := btrim('c4b00000-0000-4000-8000-000000000001');
  v_name     text := btrim('Nexa Sample Two');
  v_sector   text := btrim('electronics');
  v_type     text := btrim('retailer');
  v_state    text := btrim('KA');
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
$script$; end $f$;
create function pg_temp.setup_blank() returns void language plpgsql as $f$ begin execute $script$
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
$script$; end $f$;
create function pg_temp.setup_stranger() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email    text := btrim('nobody-04b@nexa.test');
  v_company  text := btrim('c4b00000-0000-4000-8000-000000000001');
  v_name     text := btrim('Setup Test Traders');
  v_sector   text := btrim('electronics');
  v_type     text := btrim('retailer');
  v_state    text := btrim('KA');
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
$script$; end $f$;
create function pg_temp.link_sample() returns void language plpgsql as $f$ begin execute $script$
do $$
declare
  v_email   text := btrim('owner@nexa.test');
  v_company text := btrim('c4b00000-0000-4000-8000-000000000002');
  v_version text := btrim('dev-sample-1');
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
$script$; end $f$;

insert into auth.users (id, email) select 'a9b00000-0000-4000-8000-000000000001', 'owner@nexa.test'
 where not exists (select from auth.users where email = 'owner@nexa.test');
create function pg_temp.made() returns setof app.business language sql as $$ select * from app.business where name = 'Setup Test Traders' $$;

select throws_ok('select pg_temp.setup_blank()', '22023', null, 'setup: a placeholder left in stops it');
select throws_ok('select pg_temp.setup_sample()', '22023', null, 'setup: a sample name stops it');
select throws_ok('select pg_temp.setup_stranger()', 'P0002', null, 'setup: an owner who never signed in stops it');
select is((select count(*) from pg_temp.made()), 0::bigint, 'setup: a stopped run creates nothing');
select lives_ok('select pg_temp.setup()', 'setup: runs once');
select is((select count(*) from pg_temp.made()), 1::bigint, 'setup: one business');
select is((select b.is_sample from pg_temp.made() b), false, 'setup: a real business is not marked as sample');
select is((select string_agg(m.role::text || ' ' || lower(u.email), ',') from app.membership m join pg_temp.made() b on b.id = m.business_id
             join auth.users u on u.id = m.user_id), 'owner owner@nexa.test', 'setup: its only member is the owner');
select is((select string_agg(l.source_company_id::text, ',') from app.source_link l join pg_temp.made() b on b.id = l.business_id and l.unlinked_at is null),
          'c4b00000-0000-4000-8000-000000000001', 'setup: linked to that Tally company');
select is((select count(*) from app.source_consent c join pg_temp.made() b on b.id = c.business_id), 0::bigint, 'setup: no consent is recorded');
select throws_ok('select pg_temp.setup()', '23505', null, 'setup: a second run stops');
select is((select count(*) from pg_temp.made()), 1::bigint, 'setup: and creates nothing');

-- The sample script records a consent nobody gave in the app, so it stops once an owner agreed to a reviewed wording.
update auth.users set email = 'moved-owner@nexa.test' where email = 'owner@nexa.test';
select throws_ok('select pg_temp.link_sample()', '42501', null, 'sample link: refuses on a database without the test users (production)');
update auth.users set email = 'owner@nexa.test' where email = 'moved-owner@nexa.test';
select lives_ok('select pg_temp.link_sample()', 'sample link: runs where nobody has agreed to a reviewed wording');
insert into app.consent_text (version, source_system, body, is_current, reviewed_by_ref, reviewed_on)
  values ('test-reviewed', 'tally', '{"title": "t", "sections": []}', false, 'TEST-1', '2026-12-01');
insert into app.source_consent (business_id, source_system, consent_text_version, granted_by)
  select b.id, 'tally', 'test-reviewed', m.user_id from pg_temp.made() b join app.membership m on m.business_id = b.id;
select throws_ok('select pg_temp.link_sample()', '42501', null, 'sample link: refuses once a real owner has agreed');
select * from finish();
rollback;
