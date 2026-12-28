-- Undoes 20261228001002. Delegates lose their access and open invitations end; the enum value stays, unused.
delete from app.membership where role = 'delegate';
create or replace function app.is_member(p_business_id uuid, p_roles app.member_role[] default null)
  returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app.membership m
    where m.business_id = p_business_id and m.user_id = (select auth.uid())
      and (p_roles is null or m.role = any(p_roles))) $$;

create or replace function metrics.tap_action(p_action_id uuid, p_tap text, p_reason text default null) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '3s' as $$
declare a metrics.action; v_def jsonb; v_today date; v_amount numeric; v_reason metrics.dismiss_reason; v_to metrics.action_state;
begin
  select z.* into a from metrics.action z where z.id = p_action_id;
  if not found or not app.is_member(a.business_id, array['owner']::app.member_role[]) or not coalesce(app.consent_open(a.business_id), false) then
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
    'may_change_type', (select app.is_member(p_business_id, array['owner']::app.member_role[])))
    from v join metrics.health_method m on m.version = v.method_version join app.business b on b.id = p_business_id $$;

create or replace function metrics.set_business_type(p_business_id uuid, p_type app.business_type)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_type is null or not coalesce(app.is_member(p_business_id, array['owner']::app.member_role[]), false) then
    raise exception using errcode = '42501', message = 'not allowed'; end if;
  update app.business b set business_type = p_type, updated_at = now() where b.id = p_business_id and b.business_type <> p_type;
end $$;

create or replace function metrics.claim_invitation(p_code text) returns uuid
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_user uuid := app.current_user_id(); v_email text; v app.company_invite; v_business uuid;
begin
  v_email := app.user_email(v_user);
  if v_email is null or not exists (select from app.company_invite i where i.email = v_email and i.ended_at is null) then return null; end if;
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

create or replace function metrics.my_invitation() returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select case when i.end_reason = 'claimed' then 'none' when i.ended_at is not null or i.expires_at <= now() then 'ended'
                               when i.notified_at is null then 'waiting' else 'ready' end
                     from app.company_invite i where i.email = app.user_email(app.current_user_id()) order by i.created_at desc, i.id limit 1), 'none') $$;

create or replace function app.send_notice(p_subject text, p_text text) returns text language plpgsql volatile security definer set search_path = '' as $$
declare c jsonb; v_host text; v_body text; v_at timestamptz := clock_timestamp(); v_status int;
begin
  c := app.access_secret('aiba_notice')::jsonb;    -- {region, key, secret, from, to}
  if c is null then return 'not_set_up'; end if;
  v_host := 'email.' || (c->>'region') || '.amazonaws.com';
  if v_host is null or v_host !~ '^email\.[a-z0-9-]+\.amazonaws\.com$' or coalesce(c->>'key', '') = '' or coalesce(c->>'secret', '') = ''
     or coalesce(c->>'from', '') = '' or coalesce(c->>'to', '') = '' then return 'not_set_up'; end if;
  v_body := jsonb_build_object('FromEmailAddress', c->>'from', 'Destination', jsonb_build_object('ToAddresses', jsonb_build_array(c->>'to')),
    'Content', jsonb_build_object('Simple', jsonb_build_object('Subject', jsonb_build_object('Data', regexp_replace(p_subject, '[[:cntrl:]]+', ' ', 'g'), 'Charset', 'UTF-8'),
      'Body', jsonb_build_object('Text', jsonb_build_object('Data', p_text, 'Charset', 'UTF-8')))))::text;
  v_status := app.notice_post('https://' || v_host || '/v2/email/outbound-emails', to_char(v_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"'),
    app.aws_signature('POST', v_host, '/v2/email/outbound-emails', '', 'application/json', v_body, c->>'region', 'ses', c->>'key', c->>'secret', v_at), v_body);
  return case when v_status = 200 then 'sent' else 'http_' || coalesce(v_status::text, 'none') end;
exception when others then
  return 'error_' || sqlstate;
end $$;

create or replace function app.access_upkeep() returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.end_expired();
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
     or exists (select from app.company_invite i where i.email = v_email and i.ended_at is null) then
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

drop trigger person_invites_end on app.source_consent;
drop function app.end_invites_with_consent(), app.member_email(uuid, uuid), metrics.people(uuid), metrics.invite_person(uuid, text), metrics.cancel_person_invite(uuid), metrics.remove_person(uuid, uuid),
  app.send_next_person_notice(int), app.send_notice_to(jsonb, text, text), app.claim_person(uuid, text, text), app.end_person_invites(),
  app.person_invite_valid(app.person_invite), app.require_person(uuid), app.may_add_people(app.member_role), app.has_consent(uuid);
drop table app.person_invite;
alter policy access_admin_add on app.membership with check (role = 'owner');
alter policy access_admin_remove on app.membership using (role = 'owner');
alter table app.membership drop column added_by;
-- The log is append only and may already hold the new words, so its longer list of allowed words stays.
