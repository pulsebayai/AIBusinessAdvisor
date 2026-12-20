-- Synthetic Nexa sample org for local/CI databases (01a, plan step 4, FR-7, AC-24).
-- Loaded by `supabase db reset` / `supabase start` via supabase/config.jsonc
-- db.seed.sql_paths. Tester-owned (fixtures/**). Never load into staging or prod.
-- 01b AC-18: idempotent (every insert `on conflict do nothing`), so the regression
-- `prepare` job can load it on dev before every run via fixtures/hosted/tenancy.sql;
-- loading it twice leaves every row exactly once.
--
-- Data hygiene: synthetic names only, `.test` emails only, no GSTIN, PAN,
-- phone numbers or real Tally data. No passwords (sign-in is email OTP).
--
-- C1 pin: business NAME order is the reverse of CREATED order, so the
-- "name A→Z" rule and a "created first" rule pick different businesses for
-- multi@nexa.test:
--   name order:    Nexa Electronics (sample)  <  Other Traders (test)
--   created order: Other Traders (test) 2026-01-05  <  Nexa Electronics (sample) 2026-02-10
--
-- Fixed, readable UUIDs:
--   users      a0000000-0000-4000-8000-00000000000{1..4}
--   businesses b0000000-0000-4000-8000-00000000000{1,2}

-- Users ------------------------------------------------------------------
-- Token/change columns are '' (not NULL): GoTrue scans them into Go strings.
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  confirmation_token, recovery_token, email_change_token_new, email_change,
  email_change_token_current, phone_change, phone_change_token, reauthentication_token,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
select '00000000-0000-0000-0000-000000000000'::uuid, u.id, 'authenticated', 'authenticated',
       u.email, '', '2026-01-01 09:00:00+05:30'::timestamptz,
       '', '', '', '', '', '', '', '',
       '{"provider": "email", "providers": ["email"]}'::jsonb, '{}'::jsonb,
       '2026-01-01 09:00:00+05:30'::timestamptz, '2026-01-01 09:00:00+05:30'::timestamptz
from (values
  ('a0000000-0000-4000-8000-000000000001'::uuid, 'owner@nexa.test'),     -- owner of Nexa
  ('a0000000-0000-4000-8000-000000000002'::uuid, 'other@nexa.test'),     -- owner of Other Traders
  ('a0000000-0000-4000-8000-000000000003'::uuid, 'multi@nexa.test'),     -- member of both (C1)
  ('a0000000-0000-4000-8000-000000000004'::uuid, 'nomember@nexa.test')   -- no membership (S8)
) as u(id, email)
on conflict do nothing;

insert into auth.identities (
  id, provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at
)
select u.id, u.id::text, u.id,
       jsonb_build_object('sub', u.id::text, 'email', u.email,
                          'email_verified', true, 'phone_verified', false),
       'email', null, u.created_at, u.updated_at
from auth.users u
where u.id in ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002',
               'a0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000004')
on conflict do nothing;

-- Businesses (inserted in created order; name order is the reverse) -------
insert into app.business (id, name, sector, business_type, state_code, created_at, updated_at) values
  ('b0000000-0000-4000-8000-000000000002', 'Other Traders (test)',      'electronics', 'retailer',
   'MH', '2026-01-05 10:00:00+05:30', '2026-01-05 10:00:00+05:30'),
  ('b0000000-0000-4000-8000-000000000001', 'Nexa Electronics (sample)', 'electronics', 'distributor',
   'KA', '2026-02-10 10:00:00+05:30', '2026-02-10 10:00:00+05:30')
on conflict do nothing;

-- Memberships ------------------------------------------------------------
insert into app.membership (business_id, user_id, role, created_at) values
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner',      '2026-02-10 10:00:00+05:30'),
  ('b0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'owner',      '2026-01-05 10:00:00+05:30'),
  ('b0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000003', 'owner',      '2026-01-05 10:05:00+05:30'),
  ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003', 'accountant', '2026-02-10 10:05:00+05:30')
on conflict do nothing;
