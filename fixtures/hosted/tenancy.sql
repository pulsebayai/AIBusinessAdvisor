-- 01b AC-18: hosted fixture for the regression `prepare` job (dev only; DML only, no DDL).
-- Tester-owned (fixtures/**). Run with psql, never via `supabase db push`/`config push`:
--   psql "$SUPABASE_DB_URL" -X -v ON_ERROR_STOP=1 -v native_email="$E2E_NATIVE_EMAIL" \
--        -f fixtures/hosted/tenancy.sql
-- 1. Loads the synthetic Nexa fixture (fixtures/nexa/seed.sql: 4 `.test` users with fixed UUIDs,
--    2 businesses, 4 memberships), idempotently.
-- 2. Ensures the native test user (D2: the AWS SES mailbox simulator address, or a `.test`
--    address for local dry-runs) exists and is an owner member of "Nexa Electronics (sample)".
-- Idempotent: every insert is `on conflict do nothing`; two loads leave every row exactly once.
-- Refuses (error, nothing written) when native_email is unset or is not the SES simulator or a
-- `.test` address: a real person's address never enters the fixture.
\set ON_ERROR_STOP 1

\if :{?native_email}
\else
  do $$ begin raise exception 'tenancy.sql: pass -v native_email=<address> (E2E_NATIVE_EMAIL)'; end $$;
\endif

begin;

select set_config('fixture.native_email', :'native_email', true) \g /dev/null

do $$
begin
  if current_setting('fixture.native_email') !~ '^[a-z0-9._+-]+@(simulator\.amazonses\.com|[a-z0-9-]+(\.[a-z0-9-]+)*\.test)$' then
    raise exception 'tenancy.sql: native_email must be the SES mailbox simulator or a .test address';
  end if;
end $$;

\ir ../nexa/seed.sql

-- Native test user: fixed id unless the address already has a user (then that user is used).
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  confirmation_token, recovery_token, email_change_token_new, email_change,
  email_change_token_current, phone_change, phone_change_token, reauthentication_token,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
select '00000000-0000-0000-0000-000000000000'::uuid, 'a0000000-0000-4000-8000-000000000005'::uuid,
       'authenticated', 'authenticated', current_setting('fixture.native_email'), '',
       '2026-01-01 09:00:00+05:30'::timestamptz, '', '', '', '', '', '', '', '',
       '{"provider": "email", "providers": ["email"]}'::jsonb, '{}'::jsonb,
       '2026-01-01 09:00:00+05:30'::timestamptz, '2026-01-01 09:00:00+05:30'::timestamptz
where not exists (select 1 from auth.users where lower(email) = lower(current_setting('fixture.native_email')))
on conflict do nothing;

insert into auth.identities (
  id, provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at
)
select u.id, u.id::text, u.id,
       jsonb_build_object('sub', u.id::text, 'email', u.email,
                          'email_verified', true, 'phone_verified', false),
       'email', null, u.created_at, u.updated_at
from auth.users u
where u.id = 'a0000000-0000-4000-8000-000000000005'
on conflict do nothing;

insert into app.membership (business_id, user_id, role, created_at)
select 'b0000000-0000-4000-8000-000000000001', u.id, 'owner', '2026-02-10 10:10:00+05:30'
from auth.users u
where lower(u.email) = lower(current_setting('fixture.native_email'))
on conflict do nothing;

commit;
