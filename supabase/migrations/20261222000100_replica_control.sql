-- M4 (02): replica control — role replica_writer, dblink fenced in its own schema (spec A1), pg_cron,
-- app.source_link / app.source_consent / app.replica_state with RLS. Exact DDL: spec §Data model M4.
do $$ begin if not exists (select from pg_roles where rolname = 'replica_writer') then
  create role replica_writer nologin noinherit; end if; end $$;   -- cluster-wide: survives db reset
grant replica_writer to postgres;                                  -- lets postgres set owner (PG16+ SET option)
create schema replica_dblink;                                      -- A1: dblink's own schema; never exposed, no API-role USAGE
revoke all on schema replica_dblink from public;
create extension dblink with schema replica_dblink;                -- A1: no `if not exists`; dblink present in any schema => 42710
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema replica_dblink, app, src_tally to replica_writer;   -- dblink EXECUTE comes from its PUBLIC grant (A1)
create type app.source_system as enum ('tally');
create type app.replica_status as enum ('trusted','untrusted','failed','disconnected');
create table app.source_link (id uuid primary key default gen_random_uuid(),
  business_id uuid not null references app.business(id) on delete cascade, source_system app.source_system not null,
  source_company_id uuid not null, sector app.sector not null,  -- sector of the books in this company (a later 2nd link may differ)
  linked_at timestamptz not null default now(), unlinked_at timestamptz, check (unlinked_at is null or unlinked_at >= linked_at));
create unique index source_link_company_active on app.source_link (source_system, source_company_id) where unlinked_at is null;
create unique index source_link_business_active_r1 on app.source_link (business_id, source_system) where unlinked_at is null;
create table app.source_consent (id uuid primary key default gen_random_uuid(),
  business_id uuid not null references app.business(id) on delete restrict,   -- consent evidence outlives casual deletes
  source_system app.source_system not null,
  consent_text_version text not null check (char_length(btrim(consent_text_version)) between 1 and 40),
  granted_at timestamptz not null default now(), granted_by uuid references auth.users(id) on delete set null,
  revoked_at timestamptz, revoked_by uuid references auth.users(id) on delete set null, purged_at timestamptz,
  check (revoked_at is null or revoked_at >= granted_at), check (purged_at is null or revoked_at is not null));
create unique index source_consent_one_open on app.source_consent (business_id, source_system) where revoked_at is null;
create table app.replica_state (link_id uuid primary key references app.source_link(id) on delete cascade,
  business_id uuid not null references app.business(id) on delete cascade, last_run_id bigint not null,
  last_attempt_at timestamptz not null, last_status app.replica_status not null, source_last_sync_at timestamptz,
  last_trusted_at timestamptz, trusted_as_of timestamptz);
create index replica_state_business_id_idx on app.replica_state (business_id);
alter table app.source_link enable row level security; alter table app.source_consent enable row level security;
alter table app.replica_state enable row level security;
grant all on app.source_link, app.replica_state to service_role;
revoke all on app.source_consent from service_role;               -- A2-19: clears any default-privilege grant first
grant select, insert, update on app.source_consent to service_role; -- A2-19: no DELETE (a revoke record must survive)
grant select on app.source_link, app.replica_state to authenticated;
grant select on app.source_link, app.source_consent to replica_writer;
grant update (purged_at) on app.source_consent to replica_writer;
grant select, insert, update, delete on app.replica_state to replica_writer;
create policy source_link_select_member on app.source_link for select to authenticated using (app.is_member(business_id));
create policy replica_state_select_member on app.replica_state for select to authenticated using (app.is_member(business_id));
create policy replica_writer_read on app.source_link for select to replica_writer using (true);
create policy replica_writer_read on app.source_consent for select to replica_writer using (true);
create policy replica_writer_purge on app.source_consent for update to replica_writer using (revoked_at is not null) with check (revoked_at is not null);
create policy replica_writer_all on app.replica_state for all to replica_writer using (true) with check (true);
