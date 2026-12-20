-- M3 (01a): metrics.today_header — the only data source for the Today shell.
-- C1 (Raja, 2026-12-20): businesses ordered by name A→Z, ties by created_at, then id.
create function metrics.today_header(p_business_id uuid default null)
returns table (business_id uuid, business_name text, sector text, role text,
               as_of timestamptz, freshness_status text)
language sql stable security invoker set search_path = '' as $$
  select b.id, b.name, b.sector::text, m.role::text, null::timestamptz, 'not_synced'::text
  from app.business b
  join app.membership m on m.business_id = b.id and m.user_id = (select auth.uid())
  where p_business_id is null or b.id = p_business_id
  order by b.name, b.created_at, b.id $$;
revoke execute on function metrics.today_header(uuid) from public, anon;
grant execute on function metrics.today_header(uuid) to authenticated;
