-- Rollback for M7 20261222000300_today_header_freshness.sql. Never auto-applied; run by hand only (first of the
-- 02 downs: M7, M5, M4). Restores the 01a M3 body; same signature, so the 01a grants are kept.
create or replace function metrics.today_header(p_business_id uuid default null)
returns table (business_id uuid, business_name text, sector text, role text,
               as_of timestamptz, freshness_status text)
language sql stable security invoker set search_path = '' as $$
  select b.id, b.name, b.sector::text, m.role::text, null::timestamptz, 'not_synced'::text
  from app.business b
  join app.membership m on m.business_id = b.id and m.user_id = (select auth.uid())
  where p_business_id is null or b.id = p_business_id
  order by b.name, b.created_at, b.id $$;
