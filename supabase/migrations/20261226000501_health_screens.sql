-- 05b M3 health screens: feedback on a rating, everything the vital page needs in one read, and the owner's business type.
-- Applies after 05a's M1 and M2. No calculation and no change to an existing object.

-- One answer per person, vital, rule version and rating. A rating that changes asks again; a changed mind overwrites.
create table metrics.health_feedback (
  business_id uuid not null references app.business(id) on delete cascade,
  link_id uuid not null references app.mapping_state(link_id) on delete cascade,   -- consent withdrawn => answers go
  user_id uuid not null references auth.users(id) on delete cascade,
  vital metrics.health_vital not null, method_version int not null references metrics.health_method,
  rating metrics.health_rating not null, answer text not null check (answer in ('right','too_harsh','too_soft')),
  as_of_date date not null, answered_at timestamptz not null default now(),
  primary key (business_id, user_id, vital, method_version, rating));
alter table metrics.health_feedback enable row level security;   -- no policy: only the definer functions below reach it
revoke all on metrics.health_feedback from public, anon, authenticated, service_role;

-- One call, so the rating, its history, range and answer come from the same moment. Owner and accountant; else null.
-- History, range and answer are given only while the vital is rated, so a hidden figure hides its past too.
create function metrics.health_detail(p_business_id uuid, p_vital metrics.health_vital) returns jsonb
language sql stable security definer set jit = off set search_path = '' as $$
  with ok as (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]) as yes),
  v as materialized (select x.* from metrics.vital_answer(p_business_id) x where (select ok.yes from ok) and x.vital = p_vital),
  main as (select case p_vital when 'cash' then 'cash_bank_balance' when 'margin' then 'gross_margin_pct_90d'
                               when 'collections' then 'debtor_days' else 'stock_days' end as code)
  select jsonb_build_object(
    'vital', v.vital, 'status', v.status, 'reason', v.reason, 'rating', v.rating, 'points', v.points, 'test', v.test,
    'comparison_basis', v.comparison_basis, 'figures', v.figures, 'as_of_date', v.as_of_date, 'source_as_of', v.source_as_of,
    'method_version', v.method_version, 'certification', v.certification, 'rule', m.definition -> 'vitals' ->> p_vital::text, 'limits', m.definition -> 'limits',
    'max_points', m.definition #> '{points,healthy}',
    'history', case when v.status = 'rated' then coalesce((
        select jsonb_agg(jsonb_build_object('date', s.as_of_date, 'value', s.value) order by s.as_of_date)
          from main join metrics.metric_definition d on d.code = main.code and d.is_current
          join metrics.metric_snapshot s on s.code = d.code and s.version = d.version and s.business_id = p_business_id
           and s.subject_kind = 'business' and s.value is not null and s.as_of_date <= v.as_of_date), '[]') else '[]' end,
    'range', case when v.status = 'rated' then (
        select to_jsonb(r) - array['vital','sector','business_type'] from metrics.benchmark_range r
         where r.vital = p_vital and r.sector = b.sector and r.business_type = b.business_type) end,
    'answer', case when v.status = 'rated' then (
        select f.answer from metrics.health_feedback f where f.business_id = p_business_id and f.user_id = (select auth.uid())
           and f.vital = p_vital and f.method_version = v.method_version and f.rating = v.rating) end,
    'business_type', b.business_type,
    'may_change_type', (select app.is_member(p_business_id, array['owner']::app.member_role[])))
    from v join metrics.health_method m on m.version = v.method_version join app.business b on b.id = p_business_id $$;

-- p_rating is the rating the person saw. If it is no longer the rating, nothing is stored and the page loads again.
create function metrics.save_health_feedback(p_business_id uuid, p_vital metrics.health_vital, p_rating metrics.health_rating, p_answer text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(app.is_member(p_business_id, array['owner','accountant']::app.member_role[]), false) then
    raise exception using errcode = '42501', message = 'not allowed'; end if;
  if p_answer is null or p_answer not in ('right','too_harsh','too_soft') then
    raise exception using errcode = '22023', message = 'unknown answer'; end if;
  insert into metrics.health_feedback as f (business_id, link_id, user_id, vital, method_version, rating, answer, as_of_date)
  select p_business_id, l.id, auth.uid(), v.vital, v.method_version, v.rating, p_answer, v.as_of_date
    from metrics.vital_answer(p_business_id) v
    join app.source_link l on l.business_id = p_business_id and l.unlinked_at is null and l.source_system = 'tally'
   where v.vital = p_vital and v.status = 'rated' and v.rating = p_rating
  on conflict (business_id, user_id, vital, method_version, rating) do update
    set answer = excluded.answer, link_id = excluded.link_id, as_of_date = excluded.as_of_date, answered_at = now();
  if not found then raise exception using errcode = 'AIB71', message = 'rating changed'; end if;
end $$;

-- Only decides which sector range is shown; no rating reads it.
create function metrics.set_business_type(p_business_id uuid, p_type app.business_type)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_type is null or not coalesce(app.is_member(p_business_id, array['owner']::app.member_role[]), false) then
    raise exception using errcode = '42501', message = 'not allowed'; end if;
  update app.business b set business_type = p_type, updated_at = now() where b.id = p_business_id and b.business_type <> p_type;
end $$;

revoke execute on function metrics.health_detail(uuid, metrics.health_vital), metrics.set_business_type(uuid, app.business_type),
  metrics.save_health_feedback(uuid, metrics.health_vital, metrics.health_rating, text) from public, anon, authenticated, service_role;
grant execute on function metrics.health_detail(uuid, metrics.health_vital), metrics.set_business_type(uuid, app.business_type),
  metrics.save_health_feedback(uuid, metrics.health_vital, metrics.health_rating, text) to authenticated;
