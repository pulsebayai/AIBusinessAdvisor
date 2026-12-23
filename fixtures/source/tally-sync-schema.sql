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
-- Owner access "as in production": RLS on every table, one owner policy `tally_owner_all` for `authenticated`
-- (`user_id = auth.uid()`), plus table grants to `authenticated` as Supabase's default privileges give them.
-- The reader script only adds its own policies and grants; AC-16's down test compares against these.
-- Indexes: primary keys, the `(company_id, guid)` uniques, and the source's `voucher_id` index on each line
-- table (`tally_vle_voucher_idx`, `tally_vie_voucher_idx`), as the read-only check of the real source found
-- (2026-12-23, spec A3; plan step 6: the stub mirrors the source's indexes). No other source index is mirrored.

create schema if not exists auth;
-- auth.uid() stub, as on Supabase: the `sub` claim of the request JWT.
create or replace function auth.uid() returns uuid language sql stable
  as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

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

-- Owner access as in production (Supabase Data API, role `authenticated`; the role exists cluster-wide).
do $$
declare t text;
begin
  foreach t in array array['tally_companies', 'tally_masters', 'tally_vouchers',
                           'tally_voucher_ledger_entries', 'tally_voucher_inventory_entries', 'sync_runs'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy tally_owner_all on public.%I for all to authenticated '
                   'using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()))', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
