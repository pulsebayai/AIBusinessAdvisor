-- M7 (02): metrics.today_header returns real as_of and freshness_status (AC-7). Same signature, so the
-- 01a grants are kept. Exact body: spec §Data model M7 = design/m7-today_header_freshness.sql.
create or replace function metrics.today_header(p_business_id uuid default null)
returns table (business_id uuid, business_name text, sector text, role text,
               as_of timestamptz, freshness_status text)
language sql stable security invoker set search_path = '' as $$
  select b.id, b.name, b.sector::text, m.role::text, f.as_of, coalesce(f.status, 'not_synced')
  from app.business b
  join app.membership m on m.business_id = b.id and m.user_id = (select auth.uid())
  left join lateral (
    select min(s.trusted_as_of) as as_of,
      case
        when count(s.link_id) = 0 or bool_and(s.last_trusted_at is null) and bool_and(s.last_status <> 'untrusted' and s.last_status <> 'disconnected') then null
        when bool_or(s.last_status in ('untrusted','disconnected')) then 'being_checked'
        when min(s.trusted_as_of) is null then null
        when min(s.last_trusted_at) < now() - interval '20 minutes' then 'stale'
        else 'fresh' end as status
    from app.source_link l
    join app.replica_state s on s.link_id = l.id
    where l.business_id = b.id and l.unlinked_at is null
  ) f on true
  where p_business_id is null or b.id = p_business_id
  order by b.name, b.created_at, b.id $$;
