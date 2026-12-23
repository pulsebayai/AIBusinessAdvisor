-- Source stub (02, spec §Job design "Test source"): the Tally sync DB's `public` schema as the replica job sees it.
-- Tester-owned fixture. Synthetic only: no real company, GSTIN, PAN, phone number or email; no data here
-- (rows come from `fixtures/source/stub-data.sql`).
--
-- Loaded by `scripts/db/source-stub.mjs` (builder) into database `tally_source_stub` on the LOCAL cluster only,
-- as the stub admin role (the role behind Vault secret `tally_source_admin_dsn_ci`), before stub-data.sql and
-- before the real `scripts/source/tally-reader.sql`. That role owns every object here.
--
-- Shape: tables, columns and types follow the source as the 02 spec and `design/` read it (the architect's
-- prototype stub, 2026-12-22). Columns the reader must never see (`user_id`, `connection_id`, `last_error`,
-- `narration`, `cost_allocations`, `batch_allocations`, `counts`, `error`) are present, so a missing column
-- grant shows up as a leak in the tests.
-- Access "as in production" (spec A4, mirrored from the live source, 2026-12-23): RLS on every table and, on
-- each of the 6, one permissive SELECT policy for role `public` with the source's own name ("own companies read",
-- "own masters read", "own vouchers read", "own vle read", "own vie read", "own runs read") and expression
-- `(user_id = (select auth.uid())) or (company_id = any ((select public.portal_member_company_ids())::uuid[]))`
-- (`id` for tally_companies). No write policy for `authenticated` (as at the source). The security-definer
-- `public.portal_member_company_ids()` reads `public.company_members` (RLS on); PUBLIC may not execute it
-- (`authenticated`, `service_role` may), so a role without that grant gets 42501 on any read of the 6 tables
-- (the live failure). `auth.uid()` is Supabase's: `request.jwt.claim.sub`, else `request.jwt.claims` ->> 'sub';
-- PUBLIC keeps EXECUTE on it and only the API roles have USAGE on schema `auth` (the reader gets none).
-- Table grants to `authenticated` as Supabase's default privileges give them.
-- The reader script only adds its own policies and grants; AC-16's down test compares against these.
-- Indexes: primary keys, the `(company_id, guid)` uniques, and the source's `voucher_id` index on each line
-- table (`tally_vle_voucher_idx`, `tally_vie_voucher_idx`), as the read-only check of the real source found
-- (2026-12-23, spec A3; plan step 6: the stub mirrors the source's indexes). No other source index is mirrored.

create schema if not exists auth;
-- auth.uid() as on Supabase: the `sub` claim, from either setting PostgREST may set. PUBLIC keeps EXECUTE.
create or replace function auth.uid() returns uuid language sql stable
  as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''),
                        (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'))::uuid $$;

create table public.tally_companies (
  id uuid primary key default gen_random_uuid(),
  connection_id uuid,
  user_id uuid,
  name text,
  tally_guid text,
  books_from date,
  last_master_alter_id bigint,
  last_voucher_alter_id bigint,
  last_synced_at timestamptz,
  last_status text,
  last_error text,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  needs_full_resync boolean default false,
  unique (user_id, tally_guid)
);

create table public.tally_masters (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.tally_companies (id) on delete cascade,
  user_id uuid,
  master_type text,
  guid text,
  name text,
  parent text,
  alter_id bigint,
  is_deleted boolean default false,
  data jsonb,
  synced_at timestamptz default now(),
  unique (company_id, guid)
);

create table public.tally_vouchers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.tally_companies (id) on delete cascade,
  user_id uuid,
  guid text,
  voucher_type text,
  voucher_number text,
  date date,
  party_ledger text,
  amount numeric(20, 4),
  narration text,
  alter_id bigint,
  is_cancelled boolean default false,
  is_optional boolean default false,
  is_deleted boolean default false,
  data jsonb,
  synced_at timestamptz default now(),
  unique (company_id, guid)
);

-- `company_id` on the line tables may be null on old rows (spec [Uncertain]); the reader's policy joins vouchers.
create table public.tally_voucher_ledger_entries (
  id bigint generated always as identity primary key,
  voucher_id uuid references public.tally_vouchers (id) on delete cascade,
  user_id uuid,
  line_no int,
  ledger_name text,
  amount numeric(20, 4),
  is_debit boolean,
  bill_allocations jsonb,
  cost_allocations jsonb,
  company_id uuid
);

create table public.tally_voucher_inventory_entries (
  id bigint generated always as identity primary key,
  voucher_id uuid references public.tally_vouchers (id) on delete cascade,
  user_id uuid,
  line_no int,
  stock_item text,
  quantity numeric,
  unit text,
  rate numeric,
  amount numeric,
  godown text,
  batch_allocations jsonb,
  company_id uuid
);

create table public.sync_runs (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.tally_companies (id) on delete cascade,
  connection_id uuid,
  user_id uuid,
  trigger text,
  status text,
  started_at timestamptz,
  finished_at timestamptz,
  counts jsonb,
  error text
);

-- The source's voucher_id indexes on the line tables (names as at the source).
create index tally_vle_voucher_idx on public.tally_voucher_ledger_entries (voucher_id);
create index tally_vie_voucher_idx on public.tally_voucher_inventory_entries (voucher_id);

-- Portal members (the source's team access): an active member reads the company's rows.
create table public.company_members (
  id uuid primary key default gen_random_uuid(),
  company_id uuid,
  email text,
  role text,
  status text,
  member_user_id uuid,
  invited_by uuid
);
alter table public.company_members enable row level security;

create function public.portal_member_company_ids() returns uuid[] language sql stable security definer set search_path to 'public' as $$ select coalesce(array_agg(company_id), '{}') from company_members where member_user_id = auth.uid() and status = 'active' $$;
revoke execute on function public.portal_member_company_ids() from public;
grant execute on function public.portal_member_company_ids() to authenticated, service_role;

-- The source's own read policies (role `public`, names and expressions as at the source), RLS on, and the
-- table grants Supabase's default privileges give `authenticated` (the role exists cluster-wide).
do $$
declare t text; pol text; col text;
begin
  for t, pol, col in select * from (values ('tally_companies', 'own companies read', 'id'), ('tally_masters', 'own masters read', 'company_id'),
                            ('tally_vouchers', 'own vouchers read', 'company_id'),
                            ('tally_voucher_ledger_entries', 'own vle read', 'company_id'),
                            ('tally_voucher_inventory_entries', 'own vie read', 'company_id'),
                            ('sync_runs', 'own runs read', 'company_id')) v loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I as permissive for select to public using ((user_id = (select auth.uid())) '
                   'or (%I = any ((select public.portal_member_company_ids())::uuid[])))', pol, t, col);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;
-- Schema auth: USAGE for Supabase's API roles only (as on Supabase); never for the reader.
grant usage on schema auth to anon, authenticated, service_role;
