-- Rollback for M13 20261224000600_area_status_consent_once.sql. Never auto-applied; run by hand only (first of the
-- downs: M13, then M12, M11, M10, M9, M8). Restores app.area_status with M10's exact text (`create or replace`: owner
-- and grants kept), which calls app.consent_open once per area again. No data change.
create or replace function app.area_status(p_business_id uuid, p_at timestamptz default now())
returns table (area text, status text, reason text, reason_rank int, as_of timestamptz, published_at timestamptz,
               mapping_run_id bigint)
language sql stable security invoker set search_path = '' as $$
  with b as (select bz.id from app.business bz where bz.id = p_business_id),
  l as (select sl.id from app.source_link sl
         where sl.business_id = p_business_id and sl.source_system = 'tally' and sl.unlinked_at is null
         order by sl.linked_at desc, sl.id limit 1)
  select a.area,
         case when r.rank = 11 then 'usable' when r.rank in (1, 2, 5, 6, 7) then 'no_data' else 'being_checked' end,
         r.reason, r.rank, m.mapped_as_of, m.published_at, m.published_run_id
    from b
   cross join unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) with ordinality a(area, ord)
    left join l on true
    left join app.replica_state s on s.link_id = l.id
    left join app.mapping_state m on m.link_id = l.id
    left join app.area_result ar on ar.link_id = l.id and ar.area = a.area
   cross join lateral (select x.reason, x.rank from (values
       (1, 'no_link', l.id is null),
       (2, 'no_consent', not coalesce(app.consent_open(p_business_id), false)),
       (3, 'replica_disconnected', s.last_status = 'disconnected'),
       (4, 'replica_untrusted', s.last_status = 'untrusted'),
       (5, 'not_yet_pulled', s.last_trusted_at is null),
       (6, 'not_yet_mapped', m.published_run_id is null or ar.link_id is null
                             or m.published_version is distinct from app.cdm_mapping_version()),
       (7, 'no_tally_sync', m.mapped_as_of is null),
       (8, 'too_old', p_at - m.mapped_as_of > interval '48 hours'),
       (9, 'not_built', ar.reason = 'not_built'),
       (10, 'check_failed', not ar.passed),
       (11, 'ok', true)) x(rank, reason, hit)
     where coalesce(x.hit, false) order by x.rank limit 1) r
   order by a.ord $$;
