-- Rollback for M12 20261224000500_cdm_stock.sql. Never auto-applied; run by hand only (first of the downs: M12,
-- then M11, M10, M9, M8). Restores cdm.purge_link with M10's exact text (`create or replace`, owner and grants
-- kept), then drops the valuation function and the two stock tables.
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
  -- 03b adds: delete from cdm.item i where i.link_id = p_link_id;   (stock_movement cascades from voucher)
  delete from cdm.check_issue i where i.link_id = p_link_id;       -- names and rupee differences
  delete from cdm.area_check c where c.link_id = p_link_id;
  delete from app.area_result r where r.link_id = p_link_id;
  delete from app.mapping_state s where s.link_id = p_link_id;
  return v_n;
end $$;
drop function if exists cdm.item_valuation(uuid, date);
drop table if exists cdm.stock_movement, cdm.item;
