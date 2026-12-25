-- M9 (03a) `…_cdm_tables.sql`: cdm records (ledger, voucher, voucher_line, bill, bill_allocation; views party,
-- cash_account) and mapping history (mapping_run, mapping_link_run, area_check, check_issue). Exact DDL.
-- Every record table carries the 4 source fields (NOT NULL) plus business_id and link_id (the source company).
-- id = md5(link_id || '|' || <kind> || '|' || source_record_id)::uuid, computed by the mapping (stable; spec §Stable ids).
-- Money: numeric(20,4), Tally sign (credit positive, debit negative) unless a column says otherwise.

create table cdm.ledger (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- ledger master guid
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  name text not null,
  group_name text,
  reserved_group text,                       -- nearest reserved ancestor (Tally @RESERVEDNAME); null if unclassified
  account_class text check (account_class in ('sales','purchase','direct_expense','indirect_expense','direct_income',
    'indirect_income','tax','customer','supplier','bank','bank_od','cash','capital','loan_liability','other_liability',
    'other_asset','fixed_asset','investment','stock','suspense','branch')),
  class_issue text check (class_issue in ('group_missing','group_cycle','reserved_unknown','no_reserved_ancestor',
    'duplicate_group','duplicate_name')),
  opening_balance numeric(20,4),             -- null = present but unreadable (area fails)
  tally_closing_balance numeric(20,4),       -- Tally's own CLOSINGBALANCE; null = unreadable
  is_bill_wise boolean not null,
  default_credit_days int check (default_credit_days >= 0),
  gstin_state text check (gstin_state ~ '^[0-9]{2}$'),
  unique (link_id, source_record_id),
  check ((account_class is null) = (class_issue is not null)));
create index ledger_link_name_idx on cdm.ledger (link_id, name);
create index ledger_business_class_idx on cdm.ledger (business_id, account_class);

create table cdm.voucher (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- voucher guid
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  voucher_type text,                         -- Tally voucher type name as entered (may be custom)
  base_type text,                            -- predefined base type; null if unclassified
  voucher_number text,
  date date,
  party_ledger_name text,
  party_ledger_id uuid,                      -- cdm.ledger.id when the name resolves; else null
  amount numeric(20,4),
  is_cancelled boolean not null,
  is_optional boolean not null,
  posts_ledgers boolean not null,            -- has voucher_line rows (accounting entry in the books)
  moves_stock boolean not null,              -- has stock_movement rows (03b)
  unique (link_id, source_record_id));
create index voucher_business_date_idx on cdm.voucher (business_id, date);

create table cdm.voucher_line (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- <voucher guid>:L<line_no>
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  voucher_id uuid not null references cdm.voucher(id) on delete cascade,
  line_no int not null,
  date date,                                 -- the voucher's date
  ledger_name text,
  ledger_id uuid,                            -- null = names no (unique, non-deleted) ledger
  amount numeric(20,4) not null,
  is_debit boolean,
  line_class text check (line_class in ('sales','sales_return','purchase','purchase_return','direct_expense',
    'indirect_expense','direct_income','indirect_income','tax','party','bank_cash','other')),
  is_own_transfer boolean not null,
  unique (link_id, source_record_id));
create index voucher_line_voucher_idx on cdm.voucher_line (voucher_id);
create index voucher_line_ledger_idx on cdm.voucher_line (link_id, ledger_id, date);
create index voucher_line_business_class_idx on cdm.voucher_line (business_id, line_class, date);

create table cdm.bill (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- <party ledger guid>:B:<bill name>
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  party_ledger_id uuid not null,
  bill_name text not null check (bill_name <> ''),
  origin text not null check (origin in ('new_ref','advance','none')),
  bill_date date,
  credit_days int check (credit_days >= 0),
  due_date date,
  due_date_origin text not null check (due_date_origin in ('bill','party_default','none')),
  original_amount numeric(20,4) not null,    -- Σ New Ref + Advance allocations
  open_amount numeric(20,4) not null,        -- Σ all allocations of the bill (New Ref, Advance, Agst Ref), all dates
  unique (link_id, source_record_id),
  check ((due_date is null) = (due_date_origin = 'none')));
create index bill_party_idx on cdm.bill (link_id, party_ledger_id);

create table cdm.bill_allocation (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- <voucher guid>:L<line_no>:A<ordinal>
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  voucher_id uuid not null references cdm.voucher(id) on delete cascade,
  voucher_line_id uuid not null references cdm.voucher_line(id) on delete cascade,
  party_ledger_id uuid not null,
  bill_id uuid references cdm.bill(id),      -- null exactly for on_account (no ON DELETE: mapping deletes allocations first)
  kind text not null check (kind in ('new_ref','agst_ref','advance','on_account')),
  bill_name text,
  date date,                                 -- settlement date = the voucher's date
  amount numeric(20,4) not null,
  alloc_no int not null,
  unique (link_id, source_record_id),
  check ((kind = 'on_account') = (bill_id is null)));
create index bill_allocation_bill_idx on cdm.bill_allocation (bill_id, date);
create index bill_allocation_line_idx on cdm.bill_allocation (voucher_line_id);
create index bill_allocation_party_idx on cdm.bill_allocation (link_id, party_ledger_id, date);

create view cdm.party with (security_invoker = true) as
  select l.id as ledger_id, l.business_id, l.link_id, l.name,
         case l.account_class when 'customer' then 'customer' else 'supplier' end as party_kind,
         l.is_bill_wise, l.default_credit_days, l.gstin_state, l.opening_balance, l.tally_closing_balance,
         l.source_system, l.source_record_id, l.ingested_at, l.source_updated_at
    from cdm.ledger l where l.account_class in ('customer','supplier');
create view cdm.cash_account with (security_invoker = true) as
  select l.id as ledger_id, l.business_id, l.link_id, l.name, l.account_class as kind,
         l.opening_balance, l.tally_closing_balance,
         l.source_system, l.source_record_id, l.ingested_at, l.source_updated_at
    from cdm.ledger l where l.account_class in ('bank','bank_od','cash');

-- History (pruned after 30 days by cdm.maintain; check rows of a link are deleted by cdm.purge_link).
create table cdm.mapping_run (
  id bigint generated always as identity primary key,
  trigger text not null check (trigger in ('cron','manual','test')),
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  status text not null check (status in ('running','ok','partial','failed','skipped')),
  error_sqlstate text check (error_sqlstate ~ '^[0-9A-Z]{5}$'));
create table cdm.mapping_link_run (
  run_id bigint not null references cdm.mapping_run(id) on delete cascade,
  link_id uuid not null,                     -- no FK: history outlives links (as 02)
  business_id uuid not null,
  status text not null check (status in ('mapped','failed','retry')),
  cause text not null check (cause in ('changed','version','retry','new_link','forced')),
  error_sqlstate text check (error_sqlstate ~ '^[0-9A-Z]{5}$'),
  mapping_version text not null,
  replica_run_id bigint,                     -- replica_state.last_run_id read at start
  mapped_as_of timestamptz,
  rows_inserted int, rows_updated int, rows_deleted int,   -- cdm record tables only; null unless mapped
  areas_passed int,
  duration_ms int,
  lag_seconds int,                           -- finished_at − replica_company_run.finished_at; only cause 'changed'
  finished_at timestamptz not null default clock_timestamp(),
  primary key (run_id, link_id));
create index mapping_link_run_link_idx on cdm.mapping_link_run (link_id, finished_at desc);
create table cdm.area_check (
  run_id bigint not null references cdm.mapping_run(id) on delete cascade,
  link_id uuid not null,
  business_id uuid not null,
  area text not null check (area in ('sales','purchases','party_balances','bills','cash_bank','stock','other')),
  check_code text not null,
  formula_version text not null,
  passed boolean not null,
  checked_count int not null,
  failed_count int not null,
  abs_difference numeric(20,4),              -- Σ |difference| over failing subjects (rupees; null for count-only checks)
  primary key (run_id, link_id, area, check_code));
create index area_check_link_idx on cdm.area_check (link_id);
create table cdm.check_issue (
  id bigint generated always as identity primary key,
  run_id bigint not null references cdm.mapping_run(id) on delete cascade,
  link_id uuid not null,
  business_id uuid not null,
  area text not null check (area in ('sales','purchases','party_balances','bills','cash_bank','stock','other')),
  check_code text not null,
  severity text not null check (severity in ('fail','warn','info')),
  issue_code text not null,
  subject_kind text not null check (subject_kind in ('ledger','party','bill','bill_allocation','voucher','voucher_line',
    'group','voucher_type','item','stock_movement','company')),
  subject_record_id text,                    -- source_record_id of the subject
  subject_name text,
  expected numeric(20,4), actual numeric(20,4), difference numeric(20,4),   -- difference = expected − actual
  detail jsonb not null default '{}'::jsonb);  -- inputs (formula inputs, raw unreadable text ≤ 64 chars)
create index check_issue_run_link_idx on cdm.check_issue (run_id, link_id, area);
create index check_issue_link_idx on cdm.check_issue (link_id);

do $$ declare t text; begin
  foreach t in array array['ledger','voucher','voucher_line','bill','bill_allocation',
                           'mapping_run','mapping_link_run','area_check','check_issue'] loop
    execute format('alter table cdm.%I enable row level security', t);
    execute format('revoke all on cdm.%I from public, anon, authenticated, service_role', t);
    execute format('create policy cdm_mapper_all on cdm.%I for all to cdm_mapper using (true) with check (true)', t);
    execute format('grant select, insert, update, delete on cdm.%I to cdm_mapper', t);
  end loop; end $$;
revoke all on cdm.party, cdm.cash_account from public, anon, authenticated, service_role;
grant select on cdm.party, cdm.cash_account to cdm_mapper;

-- Rollback (<M9>.down.sql), after M10's down:
--   drop view if exists cdm.cash_account, cdm.party;
--   drop table if exists cdm.check_issue, cdm.area_check, cdm.mapping_link_run, cdm.mapping_run,
--     cdm.bill_allocation, cdm.bill, cdm.voucher_line, cdm.voucher, cdm.ledger;
