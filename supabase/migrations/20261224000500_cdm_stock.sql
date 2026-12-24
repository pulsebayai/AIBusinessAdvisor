-- M12 (03b) `…_cdm_stock.sql`: items and stock movements; mapping version '03b.1'; purge covers items.
-- Exact DDL. map_link's stock part is fixed by spec §Mapping job (03b) and §Checks (stock).
-- Stock signs here are STOCK direction (not Tally's ledger sign): quantity and value > 0 = into stock, < 0 = out.

create table cdm.item (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- stock_item master guid
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  name text not null,
  stock_group text,
  base_unit text,                             -- BASEUNITS, trimmed; null = absent
  costing_method text,                        -- COSTINGMETHOD as given (e.g. 'Avg. Cost', 'FIFO')
  costing_supported boolean not null,         -- true only for 'Avg. Cost' (03b)
  opening_qty numeric,                        -- null = unreadable
  opening_value numeric(20,4),                -- = −OPENINGVALUE (stock sign); null = unreadable
  tally_closing_qty numeric,                  -- Tally's CLOSINGBALANCE quantity; null = unreadable
  tally_closing_value numeric(20,4),          -- = −CLOSINGVALUE; null = unreadable
  unique (link_id, source_record_id));
create index item_link_name_idx on cdm.item (link_id, name);

create table cdm.stock_movement (
  id uuid primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.source_link(id) on delete cascade,
  source_system app.source_system not null,
  source_record_id text not null check (source_record_id <> ''),          -- <voucher guid>:I<line_no>
  ingested_at timestamptz not null,
  source_updated_at timestamptz not null,
  voucher_id uuid not null references cdm.voucher(id) on delete cascade,
  line_no int not null,
  date date,
  item_name text,
  item_id uuid,                               -- null = names no (unique, non-deleted) item
  movement_kind text not null check (movement_kind in ('purchase','sales','sales_return','purchase_return',
    'delivery_note','receipt_note','rejection_in','rejection_out','stock_journal','material_in','material_out','journal')),
  quantity numeric not null,                  -- signed: + in, − out (direction from the sign of Tally's amount)
  value numeric(20,4) not null,               -- = −amount (Tally): + in, − out
  unit text,
  godown text,
  unique (link_id, source_record_id),
  check (value <> 0));                        -- zero-value lines are issues, never rows
create index stock_movement_item_idx on cdm.stock_movement (link_id, item_id, date);
create index stock_movement_voucher_idx on cdm.stock_movement (voucher_id);

do $$ declare t text; begin
  foreach t in array array['item','stock_movement'] loop
    execute format('alter table cdm.%I enable row level security', t);
    execute format('revoke all on cdm.%I from public, anon, authenticated, service_role', t);
    execute format('create policy cdm_mapper_all on cdm.%I for all to cdm_mapper using (true) with check (true)', t);
    execute format('grant select, insert, update, delete on cdm.%I to cdm_mapper', t);
  end loop; end $$;

-- Average-cost valuation as of a date: the only place that values stock (S7 here, 04's stock and margin figures).
-- unit_cost and value are null when the costing method is unsupported, a fact is unreadable, or there is no cost basis.
create function cdm.item_valuation(p_link_id uuid, p_at date)
returns table (item_id uuid, qty numeric, unit_cost numeric, value numeric)
language sql stable security invoker set search_path = '' as $$
  with f as (
    select i.id, i.costing_supported,
           i.opening_qty + coalesce(sum(m.quantity), 0) as q,
           i.opening_qty + coalesce(sum(m.quantity) filter (where m.movement_kind in ('purchase','purchase_return','receipt_note','rejection_out')), 0) as in_q,
           i.opening_value + coalesce(sum(m.value) filter (where m.movement_kind in ('purchase','purchase_return','receipt_note','rejection_out')), 0) as in_v
      from cdm.item i
      left join cdm.stock_movement m on m.link_id = i.link_id and m.item_id = i.id and m.date <= p_at
     where i.link_id = p_link_id
     group by i.id)
  select f.id, f.q, c.cost,
         case when f.costing_supported and f.q = 0 then 0 else round(f.q * c.cost, 2) end
    from f cross join lateral (
      select case when f.costing_supported and f.in_q > 0 then f.in_v / f.in_q end as cost) c $$;
revoke execute on function cdm.item_valuation(uuid, date) from public, anon, authenticated, service_role;
grant execute on function cdm.item_valuation(uuid, date) to cdm_mapper;   -- owner postgres, invoker; 04 grants metrics_job

-- cdm.purge_link(uuid): `create or replace` (same signature; owner cdm_mapper and grants kept) = M10's text plus the
-- item delete after ledgers (03b). stock_movement goes with its voucher by cascade.
create or replace function cdm.purge_link(p_link_id uuid) returns int language plpgsql security definer set search_path = '' as $$
declare
  v_n int := 0;
  v_k int;
begin
  if exists (select from app.source_link l where l.id = p_link_id and l.unlinked_at is null
               and exists (select from app.source_consent c where c.business_id = l.business_id
                             and c.source_system = l.source_system and c.revoked_at is null)
               and not exists (select from app.source_consent c where c.business_id = l.business_id
                             and c.source_system = l.source_system and c.revoked_at is not null and c.purged_at is null)) then
    raise exception using errcode = 'AIB22', message = 'cdm purge refused: link active with consent';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.cdm.link:' || p_link_id::text, 0));
  delete from cdm.voucher v where v.link_id = p_link_id;           -- cascades voucher_line, bill_allocation
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.bill b where b.link_id = p_link_id;
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.ledger l where l.link_id = p_link_id;
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.item i where i.link_id = p_link_id;             -- 03b (stock_movement cascades from voucher)
  get diagnostics v_k = row_count; v_n := v_n + v_k;
  delete from cdm.check_issue i where i.link_id = p_link_id;       -- names and rupee differences
  delete from cdm.area_check c where c.link_id = p_link_id;
  delete from app.area_result r where r.link_id = p_link_id;
  delete from app.mapping_state s where s.link_id = p_link_id;
  return v_n;
end $$;
