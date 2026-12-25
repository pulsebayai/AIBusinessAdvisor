-- 04b M1 `<date>_data_connection.sql`: consent wording, consent written by the owner, and what the Data connection
-- screen reads. The app writes only through metrics.give_consent and metrics.withdraw_consent.
-- Errors carry a fixed word as message and never a name: not_allowed, not_linked, old_version, text_not_reviewed.

-- ---- Consent wording. Rows are added by migration only; a published text never changes. --------------------------
create table app.consent_text (
  version text primary key check (version ~ '^[a-z0-9-]{3,40}$'),
  source_system app.source_system not null,
  body jsonb not null check (jsonb_typeof(body) = 'object'),   -- {title, sections:[{heading, text}]}
  is_current boolean not null default false,
  reviewed_by_ref text check (reviewed_by_ref ~ '^[A-Z]{2,10}-[0-9]{1,4}$'),   -- a reference, never a name
  reviewed_on date,
  published_at timestamptz not null default now(),
  check ((reviewed_by_ref is null) = (reviewed_on is null)));
create unique index consent_text_one_current on app.consent_text (source_system) where is_current;
alter table app.consent_text enable row level security;
revoke all on app.consent_text from public, anon, authenticated, service_role;

create function app.consent_text_frozen() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' or (new.version, new.source_system, new.body, new.published_at)
                         is distinct from (old.version, old.source_system, old.body, old.published_at) then
    raise exception using errcode = 'AIB55', message = 'consent text is frozen';
  end if;
  return new;
end $$;
revoke execute on function app.consent_text_frozen() from public, anon, authenticated, service_role;
create trigger consent_text_frozen before update or delete on app.consent_text
  for each row execute function app.consent_text_frozen();

-- ---- The only role that writes consent for the app. -----------------------------------------------------------------
do $$ begin
  if not exists (select from pg_roles where rolname = 'consent_writer') then
    create role consent_writer nologin noinherit;
  end if;
end $$;
grant consent_writer to postgres;
grant usage on schema app, metrics to consent_writer;
grant select on app.business, app.source_link, app.source_consent, app.consent_text to consent_writer;
grant insert (business_id, source_system, consent_text_version, granted_at, granted_by) on app.source_consent to consent_writer;
grant update (revoked_at, revoked_by) on app.source_consent to consent_writer;
create policy consent_writer_read on app.business for select to consent_writer using (true);
create policy consent_writer_read on app.source_link for select to consent_writer using (true);
create policy consent_writer_read on app.consent_text for select to consent_writer using (true);
create policy consent_writer_read on app.source_consent for select to consent_writer using (true);
create policy consent_writer_give on app.source_consent for insert to consent_writer
  with check (revoked_at is null and purged_at is null);
create policy consent_writer_withdraw on app.source_consent for update to consent_writer
  using (revoked_at is null) with check (revoked_at is not null);

-- Who is signed in, for functions whose owner has no access to schema auth.
create function app.current_user_id() returns uuid language sql stable security definer set search_path = '' as $$
  select auth.uid() $$;
revoke execute on function app.current_user_id() from public, anon, authenticated, service_role;
grant execute on function app.current_user_id() to consent_writer;
grant execute on function app.is_member(uuid, app.member_role[]) to consent_writer;

-- ---- What the screen reads. ---------------------------------------------------------------------------------------------
create function metrics.consent_text() returns table (version text, body jsonb, reviewed boolean)
language sql stable security definer set search_path = '' as $$
  select t.version, t.body, t.reviewed_on is not null from app.consent_text t
   where t.source_system = 'tally' and t.is_current $$;

-- One row for a member, none for anyone else. can_give: the caller may agree now.
create function metrics.data_connection(p_business_id uuid)
returns table (business_id uuid, linked boolean, consent_state text, agreed_at timestamptz, withdrawn_at timestamptz,
               deleted_at timestamptz, can_manage boolean, can_give boolean, last_tally_sync timestamptz)
language sql stable security definer set search_path = '' as $$
  select b.id, l.id is not null,
         case when c.id is null then 'not_given' when c.revoked_at is null then 'given'
              when c.purged_at is null then 'withdrawn_deleting' else 'withdrawn_deleted' end,
         c.granted_at, c.revoked_at, c.purged_at, o.is_owner,
         o.is_owner and l.id is not null and (c.id is null or c.revoked_at is not null)
           and exists (select from app.consent_text t where t.source_system = 'tally' and t.is_current
                         and (t.reviewed_on is not null or b.is_sample)),
         case when c.revoked_at is null and c.id is not null then m.mapped_as_of end
    from app.business b
   cross join lateral (select app.is_member(b.id, array['owner']::app.member_role[]) as is_owner) o
    left join app.source_link l on l.business_id = b.id and l.source_system = 'tally' and l.unlinked_at is null
    left join app.mapping_state m on m.link_id = l.id
    left join lateral (select x.* from app.source_consent x where x.business_id = b.id and x.source_system = 'tally'
                        order by (x.revoked_at is null) desc, x.granted_at desc, x.id limit 1) c on true
   where b.id = p_business_id and (select app.is_member(p_business_id)) $$;

-- What to fix. Names for the owner and accountant only. The two customer lists use gate G1's own inputs and date, so
-- they cannot disagree with it. Nothing without consent or while the whole business is hidden (ranks 1 to 8).
create function metrics.data_problems(p_business_id uuid)
returns table (problem text, subject_name text, affected int, total int)
language plpgsql stable security definer set search_path = '' set enable_nestloop = off set plan_cache_mode = force_custom_plan as $$
#variable_conflict use_column
declare
  v_link uuid; v_run bigint; v_d date; v_ok boolean; v_bills boolean; v_g1 jsonb; v_current boolean;
begin
  if not coalesce(app.is_member(p_business_id, array['owner','accountant']::app.member_role[]), false) then
    return;
  end if;
  select coalesce(bool_and(a.reason_rank > 8), false), coalesce(bool_or(a.area = 'bills' and a.status = 'usable'), false)
    into v_ok, v_bills from app.area_status(p_business_id) a;
  if not v_ok then
    return;
  end if;
  select l.id, m.published_run_id into v_link, v_run
    from app.source_link l join app.mapping_state m on m.link_id = l.id
   where l.business_id = p_business_id and l.source_system = 'tally' and l.unlinked_at is null;

  -- What stands behind a failed check, where we can say more than "we are looking into it".
  return query
    select x.problem, null::text, sum(c.failed_count)::int, sum(c.failed_count)::int
      from cdm.area_check c
      join (values ('bills', 'B2', 'opening_bills'), ('stock', 'S2', 'stock_method'), ('stock', 'S4', 'stock_method'),
                   ('stock', 'S5', 'stock_method')) x(area, code, problem) on x.area = c.area and x.code = c.check_code
     where c.run_id = v_run and c.link_id = v_link and not c.passed
     group by x.problem;

  select r.as_of_date, r.is_current into v_d, v_current from metrics.current_run(p_business_id) r;
  select g.measures into v_g1 from metrics.data_gate_status g where g.business_id = p_business_id and g.gate = 'G1';
  if not v_bills or not coalesce(v_current, false) or v_g1 is null then
    return;
  end if;

  if (v_g1 ->> 'pct_with_due_date')::numeric < 90 then
    return query
      select 'no_credit_period', g.name, count(*)::int, (count(*) over ())::int
        from cdm.voucher v
        join cdm.ledger g on g.id = v.party_ledger_id and g.link_id = v_link
        left join (select x.voucher_id, count(*) filter (where b.due_date is null) as nodue   -- as calc_gates
                     from cdm.bill_allocation x join cdm.bill b on b.id = x.bill_id and b.link_id = v_link
                    where x.link_id = v_link and x.kind = 'new_ref' and x.date > v_d - 180 and x.date <= v_d
                    group by x.voucher_id) a on a.voucher_id = v.id
       where v.link_id = v_link and v.posts_ledgers and v.base_type = 'Sales' and v.date > v_d - 180 and v.date <= v_d
         and g.account_class = 'customer' and g.is_bill_wise and a.nodue is distinct from 0
       group by g.id, g.name
       order by count(*) desc, g.name limit 10;
  end if;

  if (v_g1 ->> 'pct_untracked')::numeric > 10 then
    return query
      select 'no_bill_tracking', z.name, null::int, (count(*) over ())::int
        from (select g.name, g.opening_balance + coalesce(m.mv, 0) as bal
                from cdm.ledger g
                left join (select x.ledger_id, sum(x.amount) as mv from cdm.voucher_line x
                            where x.link_id = v_link and x.line_class = 'party' and x.date <= v_d
                              and x.ledger_id = any (array(select u.id from cdm.ledger u where u.link_id = v_link
                                                              and u.account_class = 'customer' and not u.is_bill_wise))
                            group by x.ledger_id) m on m.ledger_id = g.id
               where g.link_id = v_link and g.account_class = 'customer' and not g.is_bill_wise) z
       where z.bal < 0
       order by z.bal, z.name limit 10;
  end if;
end $$;

-- ---- What the owner writes. ----------------------------------------------------------------------------------------------
create function metrics.give_consent(p_business_id uuid, p_version text) returns text
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_reviewed boolean; v_sample boolean;
begin
  if not coalesce(app.is_member(p_business_id, array['owner']::app.member_role[]), false) then
    raise exception using errcode = 'AIB51', message = 'not_allowed';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.consent:' || p_business_id::text, 0));
  if exists (select from app.source_consent c where c.business_id = p_business_id and c.source_system = 'tally' and c.revoked_at is null) then
    return 'given';
  end if;
  if not exists (select from app.source_link l where l.business_id = p_business_id and l.source_system = 'tally' and l.unlinked_at is null) then
    raise exception using errcode = 'AIB52', message = 'not_linked';
  end if;
  select t.reviewed_on is not null into v_reviewed from app.consent_text t
   where t.source_system = 'tally' and t.is_current and t.version = p_version;
  if not found then
    raise exception using errcode = 'AIB53', message = 'old_version';
  end if;
  select b.is_sample into v_sample from app.business b where b.id = p_business_id;
  if not v_reviewed and not coalesce(v_sample, false) then
    raise exception using errcode = 'AIB54', message = 'text_not_reviewed';
  end if;
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_at, granted_by)
    values (p_business_id, 'tally', p_version, clock_timestamp(), app.current_user_id());
  return 'given';
end $$;

create function metrics.withdraw_consent(p_business_id uuid) returns text
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
begin
  if not coalesce(app.is_member(p_business_id, array['owner']::app.member_role[]), false) then
    raise exception using errcode = 'AIB51', message = 'not_allowed';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.consent:' || p_business_id::text, 0));
  update app.source_consent c set revoked_at = greatest(clock_timestamp(), c.granted_at), revoked_by = app.current_user_id()
   where c.business_id = p_business_id and c.source_system = 'tally' and c.revoked_at is null;
  return coalesce((select case when c.purged_at is null then 'withdrawn_deleting' else 'withdrawn_deleted' end
                     from app.source_consent c where c.business_id = p_business_id and c.source_system = 'tally'
                    order by c.granted_at desc, c.id limit 1), 'not_given');
end $$;

revoke execute on function metrics.consent_text(), metrics.data_connection(uuid), metrics.data_problems(uuid),
  metrics.give_consent(uuid, text), metrics.withdraw_consent(uuid) from public, anon, authenticated, service_role;
grant create on schema metrics to consent_writer;
alter function metrics.give_consent(uuid, text) owner to consent_writer;
alter function metrics.withdraw_consent(uuid) owner to consent_writer;
revoke create on schema metrics from consent_writer;
grant execute on function metrics.consent_text(), metrics.data_connection(uuid), metrics.data_problems(uuid),
  metrics.give_consent(uuid, text), metrics.withdraw_consent(uuid) to authenticated;
