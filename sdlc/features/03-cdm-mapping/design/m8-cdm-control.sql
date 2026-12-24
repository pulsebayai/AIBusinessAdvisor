-- M8 (03a) `…_cdm_control.sql`: role cdm_mapper, its read access to src_tally/app, the published state in `app`
-- (mapping_state, area_result), the mapping version. Exact DDL (spec §Data model). Builder copies it verbatim.
do $$ begin if not exists (select from pg_roles where rolname = 'cdm_mapper') then
  create role cdm_mapper nologin noinherit; end if; end $$;          -- cluster-wide: survives db reset
grant cdm_mapper to postgres;                                         -- lets postgres set owner (as replica_writer, 02)
grant usage on schema cdm, app to cdm_mapper;                         -- no USAGE on src_tally, replica_dblink, metrics, auth

-- cdm_mapper never reads src_tally tables: it calls the read functions cdm.src_* (M10), owned by replica_writer.
-- (02's tests pin src_tally to one policy per table and exactly 8 functions; 03 adds nothing there.)
grant select on app.source_link, app.source_consent, app.replica_state to cdm_mapper;
create policy cdm_mapper_read on app.source_link for select to cdm_mapper using (true);
create policy cdm_mapper_read on app.source_consent for select to cdm_mapper using (true);
create policy cdm_mapper_read on app.replica_state for select to cdm_mapper using (true);

-- Published mapping state per link (one row per link that was ever mapped). Members read it (RLS).
create table app.mapping_state (
  link_id uuid primary key references app.source_link(id) on delete cascade,
  business_id uuid not null references app.business(id) on delete cascade,
  seen_replica_run_id bigint,                 -- replica_state.last_run_id last looked at
  last_run_id bigint,                         -- cdm.mapping_run of the last attempt
  last_attempt_at timestamptz,
  last_status text check (last_status in ('mapped','failed','retry')),
  last_error_sqlstate text check (last_error_sqlstate ~ '^[0-9A-Z]{5}$'),
  src_fingerprint jsonb,                      -- cdm.src_fingerprint() of the published snapshot
  published_run_id bigint,                    -- cdm.mapping_run that published the current cdm rows
  published_version text,                     -- app.cdm_mapping_version() at publish
  published_at timestamptz,
  mapped_replica_run_id bigint,               -- replica run whose trusted snapshot is published (or refreshed)
  mapped_as_of timestamptz);                  -- Tally sync time T of that snapshot (replica_state.trusted_as_of)
create index mapping_state_business_id_idx on app.mapping_state (business_id);

-- Published check answer per link and area (exactly 7 rows per published link).
create table app.area_result (
  link_id uuid not null references app.source_link(id) on delete cascade,
  business_id uuid not null references app.business(id) on delete cascade,
  area text not null check (area in ('sales','purchases','party_balances','bills','cash_bank','stock','other')),
  passed boolean not null,
  reason text check (reason in ('not_built')),  -- 03a: stock = not_built; null otherwise
  issue_count int not null check (issue_count >= 0),
  run_id bigint not null,                      -- mapping run that first produced this exact answer
  published_at timestamptz not null,
  primary key (link_id, area),
  check (reason is null or not passed));
create index area_result_business_id_idx on app.area_result (business_id);

alter table app.mapping_state enable row level security;
alter table app.area_result enable row level security;
revoke all on app.mapping_state, app.area_result from public, anon, authenticated, service_role;
grant select on app.mapping_state, app.area_result to authenticated;
grant select, insert, update, delete on app.mapping_state, app.area_result to cdm_mapper;
create policy mapping_state_select_member on app.mapping_state for select to authenticated using (app.is_member(business_id));
create policy area_result_select_member on app.area_result for select to authenticated using (app.is_member(business_id));
create policy cdm_mapper_all on app.mapping_state for all to cdm_mapper using (true) with check (true);
create policy cdm_mapper_all on app.area_result for all to cdm_mapper using (true) with check (true);

-- Mapping version: bumped by every migration that changes mapping or check logic (03a: '03a.1'; 03b: '03b.1').
-- In `app` (not `cdm`) because app.area_status (security invoker) runs as `authenticated`, which has no USAGE on cdm.
create function app.cdm_mapping_version() returns text language sql immutable security invoker set search_path = ''
  as $$ select '03a.1'::text $$;
revoke execute on function app.cdm_mapping_version() from public, anon, authenticated, service_role;
grant execute on function app.cdm_mapping_version() to authenticated, cdm_mapper;

-- Rollback (supabase/rollbacks/<M8>.down.sql), after M10/M9 downs:
--   drop function if exists app.cdm_mapping_version();
--   drop table if exists app.area_result, app.mapping_state;
--   drop policy if exists cdm_mapper_read on app.source_link; drop policy if exists cdm_mapper_read on app.source_consent;
--   drop policy if exists cdm_mapper_read on app.replica_state;
--   revoke select on app.source_link, app.source_consent, app.replica_state from cdm_mapper;
--   revoke usage on schema cdm, app from cdm_mapper; revoke cdm_mapper from postgres; drop role if exists cdm_mapper;
