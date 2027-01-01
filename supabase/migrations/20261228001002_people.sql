-- 10 (spec AC-1 to AC-13): the owner and a delegate add delegates. The owner is emailed before anyone a delegate added
-- can enter; only the owner removes a delegate; consent stays the owner's alone. Functions belong to `access_admin` (09).
-- New error: AIB80 too_many. The others are 09's.

-- ---- What a delegate may do ---------------------------------------------------------------------------------------------
-- Whatever an accountant may (every read, and "feels right?"). What only an owner may stays closed unless it names them.
create or replace function app.is_member(p_business_id uuid, p_roles app.member_role[] default null)
  returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app.membership m
    where m.business_id = p_business_id and m.user_id = (select auth.uid())
      and (p_roles is null or m.role = any(p_roles)
        or (m.role = 'delegate' and 'accountant' = any(p_roles)))) $$;

-- The owner's own acts that a delegate shares: card taps and the business type.
create or replace function metrics.tap_action(p_action_id uuid, p_tap text, p_reason text default null) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '3s' as $$
declare a metrics.action; v_def jsonb; v_today date; v_amount numeric; v_reason metrics.dismiss_reason; v_to metrics.action_state;
begin
  select z.* into a from metrics.action z where z.id = p_action_id;
  if not found or not app.is_member(a.business_id, array['owner','delegate']::app.member_role[]) or not coalesce(app.consent_open(a.business_id), false) then
    raise exception using errcode = '42501', message = 'action: not allowed';   -- the same answer for "not yours" and "not there"
  end if;
  if p_tap is null or p_tap not in ('done','dismiss','undo') or (p_tap = 'dismiss') <> (p_reason is not null)
     or (p_reason is not null and p_reason not in ('already_handled','figure_looks_wrong','not_relevant')) then
    raise exception using errcode = '22023', message = 'action: unknown tap';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.action.' || a.business_id, 0));
  select z.* into a from metrics.action z where z.id = p_action_id for update;
  if not found then raise exception using errcode = '42501', message = 'action: not allowed'; end if;
  v_today := (clock_timestamp() at time zone 'Asia/Kolkata')::date; v_reason := p_reason::metrics.dismiss_reason;
  -- Undo goes back to where it was: a card held back from Today had no due day.
  v_to := case p_tap when 'done' then 'done' when 'dismiss' then 'dismissed' when 'undo' then case when a.due_on is null then 'held' else 'open' end end;
  if a.state = v_to and a.dismiss_reason is not distinct from v_reason then return a.state::text; end if;
  if p_tap = 'undo' then   -- only in the week it held a place; later it returns by itself
    if a.state not in ('done','dismissed') or (a.due_on is not null and a.week_start is distinct from date_trunc('week', v_today)::date) then
      raise exception using errcode = 'AIB61', message = 'action: too late to undo'; end if;
    update metrics.action z set state = v_to, acted_at = null, acted_amount = null, dismiss_reason = null, quiet_until = null where z.id = a.id;
  else
    if a.state not in ('open','held') then raise exception using errcode = 'AIB62', message = 'action: not open'; end if;
    select m.definition into v_def from metrics.action_method m where m.is_current;
    select c.amount + coalesce(c.amount_soon, 0) into v_amount from metrics.action_answer(a.business_id) c where c.rule = a.rule;
    update metrics.action z set state = v_to, acted_at = clock_timestamp(), acted_amount = v_amount, dismiss_reason = v_reason,
      quiet_until = case when v_reason = 'figure_looks_wrong' then null
                         when v_reason = 'not_relevant' then v_today + (v_def #>> '{limits,not_relevant_days}')::int
                         else v_today + (v_def #>> '{limits,wait_days}')::int end where z.id = a.id;
  end if;
  insert into metrics.action_event (action_id, kind, on_day, cycle, due_on, amount, reason, actor)
    values (a.id, case p_tap when 'dismiss' then 'dismissed' when 'undo' then 'undone' else 'done' end, v_today, a.cycle, a.due_on, v_amount, v_reason, (select auth.uid()));
  return v_to::text;
end $$;

create or replace function metrics.health_detail(p_business_id uuid, p_vital metrics.health_vital) returns jsonb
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
    'may_change_type', (select app.is_member(p_business_id, array['owner','delegate']::app.member_role[])))
    from v join metrics.health_method m on m.version = v.method_version join app.business b on b.id = p_business_id $$;

create or replace function metrics.set_business_type(p_business_id uuid, p_type app.business_type)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_type is null or not coalesce(app.is_member(p_business_id, array['owner','delegate']::app.member_role[]), false) then
    raise exception using errcode = '42501', message = 'not allowed'; end if;
  update app.business b set business_type = p_type, updated_at = now() where b.id = p_business_id and b.business_type <> p_type;
end $$;

-- ---- Tables ----------------------------------------------------------------------------------------------------------------
alter table app.membership add column added_by uuid references auth.users(id) on delete set null;
alter policy access_admin_add on app.membership with check (role in ('owner', 'delegate'));
alter policy access_admin_remove on app.membership using (role in ('owner', 'delegate'));

create table app.person_invite (               -- rows go 30 days after they end
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references app.business(id) on delete cascade,
  email text not null check (email = lower(btrim(email))),
  code_hash text not null,
  wrong_tries int not null default 0 check (wrong_tries between 0 and 5),
  invited_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp() + interval '14 days',
  notified_at timestamptz,                     -- made by an owner, or the owners' email was accepted; before that the code does not work
  notice_problem text,
  ended_at timestamptz,
  end_reason text check (end_reason in ('claimed', 'cancelled', 'expired', 'wrong_code', 'stopped')),   -- stopped: consent ended or the inviter left
  check ((ended_at is null) = (end_reason is null)));
create unique index person_invite_one_open_email on app.person_invite (email) where ended_at is null;
create index person_invite_business_idx on app.person_invite (business_id);
alter table app.person_invite enable row level security;
revoke all on app.person_invite from public, anon, authenticated, service_role;
create policy access_admin_all on app.person_invite for all to access_admin using (true) with check (true);
grant select, insert, update, delete on app.person_invite to access_admin;

alter table app.access_log drop constraint access_log_action_check;
alter table app.access_log add constraint access_log_action_check check (action in ('admin_added', 'admin_removed', 'check_started', 'check_passed', 'invited', 'notice_sent',
  'notice_failed', 'code_failed', 'claimed', 'cancelled', 'expired', 'locked', 'company_rejected', 'owner_removed', 'consent_withdrawn',
  'business_deleted', 'access_opened', 'access_closed', 'person_removed', 'person_left', 'refused', 'stopped'));

-- ---- Rules -------------------------------------------------------------------------------------------------------------------
-- The one place that says who may add people. Only the owner: take 'delegate' out.
create function app.may_add_people(p_role app.member_role) returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_role in ('owner', 'delegate'), false) $$;

-- The caller's role when they are an owner or delegate of this business, else an error.
create function app.require_person(p_business_id uuid) returns app.member_role language plpgsql stable security definer set search_path = '' as $$
declare v_role app.member_role;
begin
  select m.role into v_role from app.membership m where m.business_id = p_business_id and m.user_id = app.current_user_id() and m.role in ('owner', 'delegate');
  if v_role is null then raise exception using errcode = 'AIB81', message = 'not_allowed'; end if;
  return v_role;
end $$;

-- Not app.consent_open: that answers only a member, and an invited person or an admin is not one.
create function app.has_consent(p_business_id uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select from app.source_consent c where c.business_id = p_business_id and c.source_system = 'tally' and c.revoked_at is null) $$;

-- Still good: in time, consent open, and the inviter still belongs to the business and may add people.
create function app.person_invite_valid(i app.person_invite) returns boolean language sql stable security definer set search_path = '' as $$
  select i.expires_at > clock_timestamp() and app.has_consent(i.business_id)
     and exists (select from app.membership m where m.business_id = i.business_id and m.user_id = i.invited_by and app.may_add_people(m.role)) $$;

create function app.end_person_invites() returns void language plpgsql volatile security definer set search_path = '' as $$
declare v app.person_invite;
begin
  for v in update app.person_invite i set ended_at = clock_timestamp(), end_reason = case when i.expires_at <= clock_timestamp() then 'expired' else 'stopped' end
            where i.ended_at is null and not app.person_invite_valid(i) returning * loop
    perform app.note_access(v.end_reason, null, null, v.business_id, v.id, null, 'delegate');
  end loop;
end $$;

-- A withdrawal ends the business's open invitations at once, so agreeing again a moment later does not bring them back.
create function app.end_invites_with_consent() returns trigger language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid;
begin
  for v_id in update app.person_invite i set ended_at = clock_timestamp(), end_reason = 'stopped' where i.business_id = new.business_id and i.ended_at is null returning i.id loop
    perform app.note_access('stopped', null, null, new.business_id, v_id, null, 'delegate');
  end loop;
  return null;
end $$;
create trigger person_invites_end after update of revoked_at on app.source_consent
  for each row when (old.revoked_at is null and new.revoked_at is not null) execute function app.end_invites_with_consent();

-- The email of someone who still belongs to the business, else null: nobody is named after they have gone.
create function app.member_email(p_business_id uuid, p_user_id uuid) returns text language sql stable security definer set search_path = '' as $$
  select app.user_email(m.user_id) from app.membership m where m.business_id = p_business_id and m.user_id = p_user_id $$;

-- ---- For the People page -----------------------------------------------------------------------------------------------
-- Null for everyone but an owner or delegate of this business.
create function metrics.people(p_business_id uuid) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'can_add', app.may_add_people(me.role) and app.has_consent(p_business_id),
    'can_remove', me.role = 'owner',
    'people', (select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'email', app.user_email(m.user_id), 'role', m.role, 'is_me', m.user_id = me.user_id,
                      'added_by', app.member_email(p_business_id, m.added_by), 'added_at', m.created_at) order by m.role, m.created_at, m.user_id)
                 from app.membership m where m.business_id = p_business_id and m.role in ('owner', 'delegate')),
    'invitations', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'invited_by', app.member_email(p_business_id, i.invited_by), 'created_at', i.created_at,
                      'expires_at', i.expires_at,
                      'state', case when i.end_reason is not null then i.end_reason when i.expires_at <= now() then 'expired' when not app.person_invite_valid(i) then 'stopped'
                                    when i.notified_at is null then 'waiting_notice' else 'ready' end,
                      'can_cancel', i.ended_at is null and (me.role = 'owner' or i.invited_by = me.user_id)) order by i.created_at desc, i.id)
                 from app.person_invite i where i.business_id = p_business_id and i.end_reason is distinct from 'claimed' and i.end_reason is distinct from 'cancelled'), '[]'))
    from app.membership me where me.business_id = p_business_id and me.user_id = app.current_user_id() and me.role in ('owner', 'delegate') $$;

-- Returns {invite_id, code}. The code is shown once and kept only as a hash. For an email that cannot be used it returns
-- {refused: true} instead of an error, so that the try is counted: 20 a day per business, or anyone could test who has the app.
create function metrics.invite_person(p_business_id uuid, p_email text) returns jsonb
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare
  v_role app.member_role; v_user uuid := app.current_user_id(); v_email text := lower(btrim(coalesce(p_email, '')));
  v_age double precision := app.step_age('otp'); v_other uuid; v_code text; v_id uuid;
begin
  perform app.require_person(p_business_id);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.consent:' || p_business_id::text, 0));   -- a withdrawal waits, or is seen
  v_role := app.require_person(p_business_id);           -- again: they may have been removed while this call waited
  if not app.may_add_people(v_role) then raise exception using errcode = 'AIB81', message = 'not_allowed'; end if;
  if v_age is null or v_age not between -60 and 600 then raise exception using errcode = 'AIB83', message = 'fresh_code_needed'; end if;
  if not app.has_consent(p_business_id) then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  if char_length(v_email) > 254 or v_email !~ '^[^[:space:]@<>"(),;:\\]+@[a-z0-9-]+(\.[a-z0-9-]+)+$' then
    raise exception using errcode = 'AIB87', message = 'invalid_details';
  end if;
  if (select count(*) from app.access_log g where g.business_id = p_business_id and g.role = 'delegate' and g.action in ('invited', 'refused')
        and g.at > clock_timestamp() - interval '24 hours') >= 20 then
    raise exception using errcode = 'AIB88', message = 'daily_limit';
  end if;
  perform app.end_expired();
  perform app.end_person_invites();
  if (select count(*) from app.membership m where m.business_id = p_business_id and m.role = 'delegate')
     + (select count(*) from app.person_invite i where i.business_id = p_business_id and i.ended_at is null) >= 10 then
    raise exception using errcode = 'AIB80', message = 'too_many';
  end if;
  v_other := app.user_by_email(v_email);
  if exists (select from app.platform_admin a where a.user_id = v_other and a.removed_at is null)
     or exists (select from app.membership m where m.user_id = v_other)
     or exists (select from app.company_invite i where i.email = v_email and i.ended_at is null)
     or exists (select from app.person_invite i where i.email = v_email and i.ended_at is null) then
    perform app.note_access('refused', v_user, null, p_business_id, null, null, 'delegate');
    return jsonb_build_object('refused', true);
  end if;
  v_code := lpad(((('x' || encode(extensions.gen_random_bytes(7), 'hex'))::bit(56)::bigint) % 100000000)::text, 8, '0');
  insert into app.person_invite (business_id, email, code_hash, invited_by, notified_at)
    values (p_business_id, v_email, extensions.crypt(v_code, extensions.gen_salt('bf', 8)), v_user, case when v_role = 'owner' then clock_timestamp() end)
    returning id into v_id;
  perform app.note_access('invited', v_user, null, p_business_id, v_id, null, 'delegate');
  return jsonb_build_object('invite_id', v_id, 'code', v_code);
end $$;

create function metrics.cancel_person_invite(p_invite_id uuid) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_user uuid := app.current_user_id(); v app.person_invite; v_role app.member_role;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  select * into v from app.person_invite i where i.id = p_invite_id for update;
  if not found then raise exception using errcode = 'AIB81', message = 'not_allowed'; end if;
  v_role := app.require_person(v.business_id);
  if v_role <> 'owner' and v.invited_by is distinct from v_user then raise exception using errcode = 'AIB81', message = 'not_allowed'; end if;
  if v.ended_at is not null then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  update app.person_invite i set ended_at = clock_timestamp(), end_reason = 'cancelled' where i.id = v.id;
  perform app.note_access('cancelled', v_user, null, v.business_id, v.id, null, 'delegate');
  return 'cancelled';
end $$;

-- The owner removes a delegate, or a delegate leaves (their own id). An owner is removed only by a platform admin.
create function metrics.remove_person(p_business_id uuid, p_user_id uuid) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_user uuid := app.current_user_id(); v_role app.member_role;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  v_role := app.require_person(p_business_id);
  if v_role <> 'owner' and p_user_id is distinct from v_user then raise exception using errcode = 'AIB81', message = 'not_allowed'; end if;
  delete from app.membership m where m.business_id = p_business_id and m.user_id = p_user_id and m.role = 'delegate';
  if not found then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  perform app.note_access(case when p_user_id = v_user then 'person_left' else 'person_removed' end, v_user, null, p_business_id, null, p_user_id, 'delegate');
  perform app.end_person_invites();                      -- those they made
  return 'removed';
end $$;

-- ---- The invited person: same screen and same answers as an invited owner (09) --------------------------------------------
create function app.claim_person(p_user uuid, p_email text, p_code text) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v app.person_invite; v_business uuid;
begin
  if not exists (select from app.person_invite i where i.email = p_email and i.ended_at is null) then return null; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  select i.business_id into v_business from app.person_invite i where i.email = p_email and i.ended_at is null;
  if not found then return null; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.consent:' || v_business::text, 0));   -- a withdrawal waits, or is seen
  select * into v from app.person_invite i where i.email = p_email and i.ended_at is null and i.notified_at is not null and app.person_invite_valid(i) for update;
  if not found then return null; end if;
  if extensions.crypt(left(regexp_replace(coalesce(p_code, ''), '[[:space:]-]', '', 'g'), 20), v.code_hash) is distinct from v.code_hash then
    update app.person_invite i set wrong_tries = i.wrong_tries + 1,
        ended_at = case when i.wrong_tries >= 4 then clock_timestamp() end, end_reason = case when i.wrong_tries >= 4 then 'wrong_code' end
      where i.id = v.id;
    perform app.note_access('code_failed', p_user, null, v.business_id, v.id, p_user, 'delegate');
    if v.wrong_tries >= 4 then perform app.note_access('locked', null, null, v.business_id, v.id, p_user, 'delegate'); end if;
    return null;
  end if;
  if exists (select from app.platform_admin a where a.user_id = p_user and a.removed_at is null)
     or exists (select from app.membership m where m.user_id = p_user) then return null; end if;
  insert into app.membership (business_id, user_id, role, added_by) values (v.business_id, p_user, 'delegate', v.invited_by);
  update app.person_invite i set ended_at = clock_timestamp(), end_reason = 'claimed' where i.id = v.id;
  perform app.note_access('claimed', p_user, null, v.business_id, v.id, p_user, 'delegate');
  return v.business_id;
end $$;
create or replace function metrics.claim_invitation(p_code text) returns uuid
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_user uuid := app.current_user_id(); v_email text; v app.company_invite; v_business uuid;
begin
  v_email := app.user_email(v_user);
  if v_email is null or not exists (select from app.company_invite i where i.email = v_email and i.ended_at is null) then
    return app.claim_person(v_user, v_email, p_code);
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  select * into v from app.company_invite i where i.email = v_email and i.ended_at is null and i.expires_at > clock_timestamp() and i.notified_at is not null for update;
  if not found then return null; end if;
  if extensions.crypt(left(regexp_replace(coalesce(p_code, ''), '[[:space:]-]', '', 'g'), 20), v.code_hash) is distinct from v.code_hash then
    update app.company_invite i set wrong_tries = i.wrong_tries + 1,
        ended_at = case when i.wrong_tries >= 4 then clock_timestamp() end, end_reason = case when i.wrong_tries >= 4 then 'wrong_code' end
      where i.id = v.id;
    perform app.note_access('code_failed', v_user, v.company_id, v.business_id, v.id, v_user, v.role);
    if v.wrong_tries >= 4 then perform app.note_access('locked', v_user, v.company_id, v.business_id, v.id, v_user, v.role); end if;
    return null;
  end if;
  -- What was true at the invitation must still be true.
  if exists (select from app.platform_admin a where a.user_id = v_user and a.removed_at is null)
     or exists (select from app.membership m join app.business b on b.id = m.business_id where m.user_id = v_user and m.role = 'owner' and not b.is_sample) then
    return null;
  end if;
  if v.business_id is not null then
    if exists (select from app.membership m where m.business_id = v.business_id and (m.role = 'owner' or m.user_id = v_user)) then return null; end if;
    v_business := v.business_id;
  else
    if exists (select from app.source_link l where l.source_system = 'tally' and l.source_company_id = v.company_id and l.unlinked_at is null) then return null; end if;
    insert into app.business (name, sector, business_type, state_code) values (v.business_name, v.sector, v.business_type, v.state_code) returning id into v_business;
    insert into app.source_link (business_id, source_system, source_company_id, sector) values (v_business, 'tally', v.company_id, v.sector);
  end if;
  insert into app.membership (business_id, user_id, role) values (v_business, v_user, v.role);
  update app.company_invite i set ended_at = clock_timestamp(), end_reason = 'claimed', claimed_by = v_user, business_id = v_business where i.id = v.id;
  perform app.note_access('claimed', v_user, v.company_id, v_business, v.id, v_user, v.role);
  return v_business;
end $$;

-- none, waiting, ready or ended, for the newest invitation of either kind.
create or replace function metrics.my_invitation() returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select x.state from (
      select i.created_at, i.id, case when i.end_reason = 'claimed' then 'none' when i.ended_at is not null or i.expires_at <= now() then 'ended'
                                when i.notified_at is null then 'waiting' else 'ready' end as state
        from app.company_invite i where i.email = app.user_email(app.current_user_id())
      union all
      select i.created_at, i.id, case when i.end_reason = 'claimed' then 'none' when i.ended_at is not null or not app.person_invite_valid(i) then 'ended'
                                when i.notified_at is null then 'waiting' else 'ready' end
        from app.person_invite i where i.email = app.user_email(app.current_user_id())) x
     order by x.created_at desc, x.id limit 1), 'none') $$;

-- ---- The owners' notice, by 09's sender ---------------------------------------------------------------------------------
-- p_to: a list of addresses; null is Raja's address from Vault.
create or replace function app.send_notice_to(p_to jsonb, p_subject text, p_text text) returns text language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb; v_host text; v_body text; v_at timestamptz := clock_timestamp(); v_status int;
begin
  c := app.access_secret('aiba_notice')::jsonb;    -- {region, key, secret, from, to}
  if c is null then return 'not_set_up'; end if;
  v_host := 'email.' || (c->>'region') || '.amazonaws.com';
  if v_host is null or v_host !~ '^email\.[a-z0-9-]+\.amazonaws\.com$' or coalesce(c->>'key', '') = '' or coalesce(c->>'secret', '') = ''
     or coalesce(c->>'from', '') = '' or coalesce(c->>'to', '') = '' then return 'not_set_up'; end if;
  v_body := jsonb_build_object('FromEmailAddress', c->>'from', 'Destination', jsonb_build_object('ToAddresses', coalesce(p_to, jsonb_build_array(c->>'to'))),
    'Content', jsonb_build_object('Simple', jsonb_build_object('Subject', jsonb_build_object('Data', regexp_replace(p_subject, '[[:cntrl:]]+', ' ', 'g'), 'Charset', 'UTF-8'),
      'Body', jsonb_build_object('Text', jsonb_build_object('Data', p_text, 'Charset', 'UTF-8')))))::text;
  v_status := app.notice_post('https://' || v_host || '/v2/email/outbound-emails', to_char(v_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"'),
    app.aws_signature('POST', v_host, '/v2/email/outbound-emails', '', 'application/json', v_body, c->>'region', 'ses', c->>'key', c->>'secret', v_at), v_body);
  return case when v_status = 200 then 'sent' else 'http_' || coalesce(v_status::text, 'none') end;
exception when others then
  return 'error_' || sqlstate;
end $$;

create or replace function app.send_notice(p_subject text, p_text text) returns text language sql volatile security definer set search_path = '' as $$
  select app.send_notice_to(null, p_subject, p_text) $$;

create function app.send_next_person_notice(p_skip int) returns text language plpgsql volatile security definer set search_path = '' as $$
declare v app.person_invite; v_to jsonb; v_name text; v_result text;
begin
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access.notice', 0)) then return null; end if;
  select * into v from app.person_invite i where i.ended_at is null and i.notified_at is null and app.person_invite_valid(i)
   order by i.created_at, i.id offset p_skip limit 1;
  if not found then return null; end if;
  select b.name into v_name from app.business b where b.id = v.business_id;
  select jsonb_agg(o.email) into v_to from (select app.user_email(m.user_id) as email from app.membership m where m.business_id = v.business_id and m.role = 'owner') o where o.email is not null;
  v_result := case when v_to is null then 'no_owner_email' else app.send_notice_to(v_to, 'New person for ' || v_name,
    coalesce(app.user_email(v.invited_by), 'Someone') || ' invited ' || v.email || ' as a delegate of ' || v_name || ' in AI Business Advisor.'
    || E'\n\nA delegate sees all figures and can act on the cards. They cannot give or withdraw consent.'
    || E'\n\nIf you do not want this, open the app, go to People, and cancel the invitation or remove the person.') end;
  if v_result = 'sent' then
    update app.person_invite i set notified_at = clock_timestamp(), notice_problem = null where i.id = v.id;
    perform app.note_access('notice_sent', null, null, v.business_id, v.id, null, 'delegate');
  else
    update app.person_invite i set notice_problem = v_result where i.id = v.id;
    if v.notice_problem is null then perform app.note_access('notice_failed', null, null, v.business_id, v.id, null, 'delegate'); end if;
  end if;
  return v_result;
end $$;

-- ---- 09's functions that must know about people --------------------------------------------------------------------------
create or replace function app.access_upkeep() returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.end_expired();
  perform app.end_person_invites();
  delete from app.person_invite i where i.ended_at < clock_timestamp() - interval '30 days';
  update app.company_invite i set email = null where i.email is not null and i.ended_at < clock_timestamp() - interval '30 days';
  update app.company_invite i set tally_name = null where i.tally_name is not null and i.ended_at < clock_timestamp() - interval '30 days'
     and (i.end_reason <> 'claimed' or i.business_id is null or exists (select from app.source_consent c where c.business_id = i.business_id));
  delete from app.company_check c where c.started_at < clock_timestamp() - interval '30 days';
end $$;

create or replace procedure app.access_tick() language plpgsql as $$
declare v_result text; n_failed int := 0;
begin
  perform app.access_upkeep();
  commit;
  perform app.run_access();
  commit;
  for i in 1..5 loop
    v_result := app.send_next_notice(n_failed);
    commit;
    exit when v_result is null;
    if v_result <> 'sent' then n_failed := n_failed + 1; end if;
  end loop;
  n_failed := 0;
  for i in 1..5 loop
    v_result := app.send_next_person_notice(n_failed);
    commit;
    exit when v_result is null;
    if v_result <> 'sent' then n_failed := n_failed + 1; end if;
  end loop;
end $$;

create or replace function metrics.admin_invite(p_check_id uuid, p_email text, p_name text, p_sector text, p_type text, p_state text) returns jsonb
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare
  v_admin uuid := app.require_admin(true);
  v_email text := lower(btrim(coalesce(p_email, '')));
  c app.company_check; b app.business; v_state text; v_user uuid; v_code text; v_id uuid;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  perform app.end_expired();
  perform app.end_person_invites();
  select * into c from app.company_check x where x.id = p_check_id and x.admin_id = v_admin for update;
  if not found or c.passed_at is null or c.used_at is not null or c.passed_at < clock_timestamp() - interval '30 minutes' then
    raise exception using errcode = 'AIB84', message = 'check_needed';
  end if;
  v_state := app.company_state(c.company_id);
  if v_state not in ('free', 'no_owner') then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  if v_state = 'no_owner' then
    select x.* into b from app.business x join app.source_link l on l.business_id = x.id
     where l.source_system = 'tally' and l.source_company_id = c.company_id and l.unlinked_at is null;
    if b.is_sample then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  else
    begin
      b.name := btrim(p_name); b.sector := p_sector::app.sector; b.business_type := p_type::app.business_type; b.state_code := upper(btrim(p_state));
    exception when invalid_text_representation then
      raise exception using errcode = 'AIB87', message = 'invalid_details';
    end;
    if b.name is null or char_length(b.name) not between 1 and 120 or b.name ~ '[[:cntrl:]]' or position('sample' in lower(b.name)) > 0
       or b.sector is null or b.business_type is null or b.state_code is null or b.state_code !~ '^[A-Z]{2}$' then
      raise exception using errcode = 'AIB87', message = 'invalid_details';
    end if;
  end if;
  if char_length(v_email) > 254 or v_email !~ '^[^[:space:]@<>"(),;:\\]+@[a-z0-9-]+(\.[a-z0-9-]+)+$' then
    raise exception using errcode = 'AIB87', message = 'invalid_details';
  end if;
  v_user := app.user_by_email(v_email);
  if exists (select from app.platform_admin a where a.user_id = v_user and a.removed_at is null)
     or exists (select from app.membership m where m.user_id = v_user)
     or exists (select from app.company_invite i where i.email = v_email and i.ended_at is null)
     or exists (select from app.person_invite i where i.email = v_email and i.ended_at is null) then
    raise exception using errcode = 'AIB86', message = 'email_not_usable';
  end if;
  v_code := lpad(((('x' || encode(extensions.gen_random_bytes(7), 'hex'))::bit(56)::bigint) % 100000000)::text, 8, '0');
  insert into app.company_invite (email, company_id, tally_name, business_id, business_name, sector, business_type, state_code, code_hash, invited_by)
    values (v_email, c.company_id, c.tally_name, b.id, b.name, b.sector, b.business_type, b.state_code, extensions.crypt(v_code, extensions.gen_salt('bf', 8)), v_admin)
    returning id into v_id;
  update app.company_check x set used_at = clock_timestamp() where x.id = c.id;
  perform app.note_access('invited', v_admin, c.company_id, b.id, v_id, null, 'owner');
  return jsonb_build_object('invite_id', v_id, 'code', v_code);
end $$;

create or replace function metrics.admin_remove_owner(p_business_id uuid, p_user_id uuid) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_admin uuid := app.require_admin(true); v_company uuid;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.consent:' || p_business_id::text, 0));
  if not exists (select from app.business b where b.id = p_business_id and not b.is_sample) then
    raise exception using errcode = 'AIB85', message = 'not_possible';
  end if;
  delete from app.membership m where m.business_id = p_business_id and m.user_id = p_user_id and m.role = 'owner';
  if not found then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  select l.source_company_id into v_company from app.source_link l where l.business_id = p_business_id and l.source_system = 'tally' and l.unlinked_at is null;
  perform app.note_access('owner_removed', v_admin, v_company, p_business_id, null, p_user_id, 'owner');
  if exists (select from app.membership m where m.business_id = p_business_id and m.role = 'owner') then return 'removed'; end if;
  -- 10: a new owner must not inherit people they never chose, nor see whom the last one invited.
  perform app.note_access('person_removed', v_admin, v_company, p_business_id, null, m.user_id, m.role) from app.membership m where m.business_id = p_business_id and m.role = 'delegate';
  delete from app.membership m where m.business_id = p_business_id and m.role = 'delegate';
  delete from app.person_invite i where i.business_id = p_business_id;
  if not exists (select from app.source_consent c where c.business_id = p_business_id) then
    delete from app.business b where b.id = p_business_id;
    perform app.note_access('business_deleted', v_admin, v_company, p_business_id);
    return 'removed_business_deleted';
  end if;
  update app.source_consent c set revoked_at = greatest(clock_timestamp(), c.granted_at), revoked_by = v_admin
   where c.business_id = p_business_id and c.source_system = 'tally' and c.revoked_at is null;
  if found then perform app.note_access('consent_withdrawn', v_admin, v_company, p_business_id); end if;
  return 'removed_consent_withdrawn';
end $$;

-- A business shows how many delegates it has, never who; what they did is not in the admins' log.
create or replace function metrics.admin_access() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.require_admin(false);
  return jsonb_build_object(
    'invitations', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'tally_name', i.tally_name, 'business_name', i.business_name,
        'invited_by', app.user_email(i.invited_by), 'created_at', i.created_at, 'expires_at', i.expires_at, 'notice_problem', i.notice_problem,
        'state', case when i.end_reason is not null then i.end_reason when i.expires_at <= now() then 'expired'
                      when i.notified_at is null then 'waiting_notice' else 'ready' end) order by i.created_at desc)
        from (select * from app.company_invite x where x.ended_at is null or x.ended_at > now() - interval '30 days' order by x.created_at desc limit 100) i), '[]'),
    'businesses', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'is_sample', b.is_sample,
        'owners', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'email', app.user_email(m.user_id)) order by m.created_at, m.user_id)
                              from app.membership m where m.business_id = b.id and m.role = 'owner'), '[]'),
        'people', (select count(*)::int from app.membership m where m.business_id = b.id and m.role = 'delegate'),
        'linked', l.id is not null,
        'consent', case when c.id is null then 'not_given' when c.revoked_at is null then 'given' when c.purged_at is null then 'withdrawn_deleting' else 'withdrawn_deleted' end,
        'tally_access', coalesce(t.state, 'closed'), 'tally_problem', t.problem,
        'rejected_at', (select max(i.rejected_at) from app.company_invite i join app.membership m on m.business_id = i.business_id and m.user_id = i.claimed_by
                         where i.business_id = b.id)) order by b.name, b.id)
        from app.business b
        left join app.source_link l on l.business_id = b.id and l.source_system = 'tally' and l.unlinked_at is null
        left join app.tally_access t on t.company_id = l.source_company_id
        left join lateral (select x.* from app.source_consent x where x.business_id = b.id and x.source_system = 'tally'
                            order by (x.revoked_at is null) desc, x.granted_at desc, x.id limit 1) c on true), '[]'),
    'log', coalesce((select jsonb_agg(jsonb_build_object('at', g.at, 'action', g.action, 'by', app.user_email(g.actor),
        'about', coalesce(b.name, i.business_name, k.tally_name)) order by g.id desc)
        from (select * from app.access_log x where x.role is distinct from 'delegate' order by x.id desc limit 100) g
        left join app.business b on b.id = g.business_id left join app.company_invite i on i.id = g.invite_id
        left join lateral (select z.tally_name from app.company_check z where z.company_id = g.company_id order by z.started_at desc limit 1) k on true), '[]'));
end $$;

-- ---- Owners and rights ----------------------------------------------------------------------------------------------------
grant create on schema app, metrics to access_admin;
do $$ declare f regprocedure; begin
  foreach f in array array['app.may_add_people(app.member_role)', 'app.has_consent(uuid)', 'app.require_person(uuid)', 'app.person_invite_valid(app.person_invite)', 'app.end_person_invites()', 'app.end_invites_with_consent()', 'app.member_email(uuid, uuid)',
    'app.claim_person(uuid, text, text)', 'app.send_notice_to(jsonb, text, text)', 'app.send_next_person_notice(int)',
    'metrics.people(uuid)', 'metrics.invite_person(uuid, text)', 'metrics.cancel_person_invite(uuid)', 'metrics.remove_person(uuid, uuid)']::regprocedure[] loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f);
    execute format('alter function %s owner to access_admin', f);
    if f::text like 'metrics.%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
revoke create on schema app, metrics from access_admin;
grant execute on function app.send_next_person_notice(int) to postgres;
