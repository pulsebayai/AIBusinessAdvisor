-- M5 (02): src_tally landing tables + run history. Exact DDL: spec §Data model M5 = design/m5-src_tally_tables.sql.
create table src_tally.replica_run (
  id bigint generated always as identity primary key,
  trigger text not null check (trigger in ('cron','manual','test')),
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  status text not null check (status in ('running','ok','partial','failed','skipped')),
  error_sqlstate text check (error_sqlstate ~ '^[0-9A-Z]{5}$'));
create table src_tally.replica_company_run (
  run_id bigint not null references src_tally.replica_run(id) on delete cascade,
  link_id uuid not null,
  business_id uuid not null,
  source_company_id uuid not null,
  status text not null check (status in ('trusted','untrusted','failed','disconnected','no_consent','purged')),
  error_sqlstate text check (error_sqlstate ~ '^[0-9A-Z]{5}$'),
  source_snapshot_at timestamptz,
  source_last_sync_at timestamptz,
  source_sync_running boolean,
  masters_upserted int, masters_deleted int, vouchers_upserted int, vouchers_deleted int,
  recon jsonb, recon_ok boolean, hashes_ok boolean, orphan_ledger_lines int,
  source_queries int, source_ms int, lag_seconds int,
  finished_at timestamptz not null default clock_timestamp(),
  primary key (run_id, link_id));
create index replica_company_run_company_idx on src_tally.replica_company_run (source_company_id, finished_at desc);
create table src_tally.company (
  source_company_id uuid primary key,
  name text, tally_guid text, books_from date,
  last_master_alter_id bigint, last_voucher_alter_id bigint, last_synced_at timestamptz,
  last_status text, needs_full_resync boolean,
  source_created_at timestamptz, source_updated_at timestamptz,
  source_missing_since timestamptz,
  batch_id bigint not null, ingested_at timestamptz not null default now());
create table src_tally.master (
  source_company_id uuid not null references src_tally.company on delete cascade,
  guid text not null,
  source_id uuid not null,
  master_type text not null,
  name text, parent text, alter_id bigint,
  is_deleted boolean not null,
  data jsonb not null,
  synced_at timestamptz,
  batch_id bigint not null, ingested_at timestamptz not null default now(),
  primary key (source_company_id, guid));
create table src_tally.voucher (
  source_company_id uuid not null references src_tally.company on delete cascade,
  guid text not null,
  source_id uuid not null,
  voucher_type text, voucher_number text, date date, party_ledger text,
  amount numeric(20,4), alter_id bigint,
  is_cancelled boolean not null, is_optional boolean not null, is_deleted boolean not null,
  data jsonb not null,
  synced_at timestamptz,
  batch_id bigint not null, ingested_at timestamptz not null default now(),
  primary key (source_company_id, guid));
create table src_tally.voucher_ledger_line (
  source_company_id uuid not null, voucher_guid text not null, line_no int not null,
  ledger_name text, amount numeric(20,4), is_debit boolean, bill_allocations jsonb,
  batch_id bigint not null,
  primary key (source_company_id, voucher_guid, line_no),
  foreign key (source_company_id, voucher_guid) references src_tally.voucher on delete cascade);
create table src_tally.voucher_inventory_line (
  source_company_id uuid not null, voucher_guid text not null, line_no int not null,
  stock_item text, quantity numeric, unit text, rate numeric, amount numeric, godown text,
  batch_id bigint not null,
  primary key (source_company_id, voucher_guid, line_no),
  foreign key (source_company_id, voucher_guid) references src_tally.voucher on delete cascade);
create table src_tally.sync_run (
  source_id uuid primary key,
  source_company_id uuid not null references src_tally.company on delete cascade,
  trigger text, status text, started_at timestamptz, finished_at timestamptz,
  batch_id bigint not null);
create index sync_run_company_idx on src_tally.sync_run (source_company_id, finished_at desc);
do $$ declare t text; begin
  foreach t in array array['replica_run','replica_company_run','company','master','voucher',
    'voucher_ledger_line','voucher_inventory_line','sync_run'] loop
    execute format('alter table src_tally.%I enable row level security', t);
    execute format('create policy replica_writer_all on src_tally.%I for all to replica_writer using (true) with check (true)', t);
    execute format('grant select, insert, update, delete on src_tally.%I to replica_writer', t);
  end loop; end $$;
