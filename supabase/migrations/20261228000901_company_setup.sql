-- 09 M1 (spec §Data model, AC-7 to AC-20): platform admins find a Tally company, check its owner and invite them; the
-- owner claims the business with a code; Tally access opens and closes by itself; Raja gets an email about each invitation.
-- The app calls only the `metrics` functions below. They belong to `access_admin`, which has no right on src_tally, cdm
-- or any figure. Errors carry a fixed word and name no one:
--   AIB81 not_allowed          AIB82 authenticator_needed  AIB83 fresh_code_needed  AIB84 check_needed
--   AIB85 not_possible         AIB86 email_not_usable      AIB87 invalid_details    AIB88 daily_limit   AIB89 tally_unavailable

-- ---- The role and its network extensions (architecture: own private schema, USAGE for the job role only) --------------
do $$ begin
  if not exists (select from pg_roles where rolname = 'access_admin') then
    create role access_admin nologin noinherit;
  end if;
end $$;
grant access_admin to postgres;
create schema notice_http;
revoke all on schema notice_http from public;
create extension http with schema notice_http;
grant usage on schema app, metrics, extensions, notice_http, replica_dblink to access_admin;

-- ---- Tables: no API role has any right on them ---------------------------------------------------------------------
create table app.platform_admin (              -- written only by scripts/admin/platform-admin.sql
  user_id uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now(),
  removed_at timestamptz,
  check (removed_at is null or removed_at >= added_at));

create table app.company_check (               -- one ownership check by phone; rows go after 30 days
  id uuid primary key default gen_random_uuid(),
  admin_id uuid not null references auth.users(id) on delete cascade,
  company_id uuid not null,                    -- the company's id in the Tally sync database
  tally_name text not null,
  started_at timestamptz not null default clock_timestamp(),
  passed_at timestamptz,
  used_at timestamptz,
  check (used_at is null or passed_at is not null));
create index company_check_admin_idx on app.company_check (admin_id, started_at desc);

create table app.company_invite (
  id uuid primary key default gen_random_uuid(),
  role app.member_role not null default 'owner' check (role = 'owner'),   -- 10 widens this check
  email text check (email = lower(btrim(email))),                         -- null 30 days after the end
  company_id uuid not null,
  tally_name text,
  business_id uuid references app.business(id) on delete set null,        -- set at the claim, or before it for a new owner of an existing business
  business_name text not null check (char_length(btrim(business_name)) between 1 and 120),
  sector app.sector not null,
  business_type app.business_type not null,
  state_code text not null check (state_code ~ '^[A-Z]{2}$'),
  code_hash text not null,
  wrong_tries int not null default 0 check (wrong_tries between 0 and 5),
  invited_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp() + interval '14 days',
  notified_at timestamptz,                     -- the notice was accepted for sending; before that the code does not work
  notice_problem text,                         -- why the last try failed: a status, never a message
  claimed_by uuid references auth.users(id) on delete set null,
  rejected_at timestamptz,                     -- the owner said "Not my company"
  reject_notified_at timestamptz,
  ended_at timestamptz,
  end_reason text check (end_reason in ('claimed', 'cancelled', 'expired', 'wrong_code')),
  check ((ended_at is null) = (end_reason is null)));
create unique index company_invite_one_open_company on app.company_invite (company_id) where ended_at is null;
create unique index company_invite_one_open_email on app.company_invite (email) where ended_at is null;
create index company_invite_business_idx on app.company_invite (business_id);

create table app.tally_access (                -- what the Tally sync database was last told
  company_id uuid primary key,
  state text not null check (state in ('open', 'closed')),
  told_at timestamptz,
  problem text);                               -- a fixed word or an SQLSTATE
-- Companies linked before this feature count as open, so the first run closes any that has no open consent.
insert into app.tally_access (company_id, state) select distinct l.source_company_id, 'open' from app.source_link l where l.source_system = 'tally';

create table app.access_log (                  -- append only; ids without names, so it can outlive what it names
  id bigint generated always as identity primary key,
  at timestamptz not null default clock_timestamp(),
  actor uuid,                                  -- null: the job
  action text not null check (action in ('admin_added', 'admin_removed', 'check_started', 'check_passed', 'invited', 'notice_sent',
    'notice_failed', 'code_failed', 'claimed', 'cancelled', 'expired', 'locked', 'company_rejected', 'owner_removed', 'consent_withdrawn',
    'business_deleted', 'access_opened', 'access_closed')),
  role app.member_role,
  company_id uuid, business_id uuid, invite_id uuid, subject uuid);        -- subject: the person it is about
create function app.access_log_frozen() returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception using errcode = 'AIB55', message = 'the access log is append only';
end $$;
create trigger access_log_frozen before update or delete on app.access_log for each row execute function app.access_log_frozen();
create trigger access_log_no_truncate before truncate on app.access_log for each statement execute function app.access_log_frozen();

do $$ declare t text; begin
  foreach t in array array['platform_admin', 'company_check', 'company_invite', 'tally_access', 'access_log'] loop
    execute format('alter table app.%I enable row level security', t);
    execute format('revoke all on app.%I from public, anon, authenticated, service_role', t);
    execute format('create policy access_admin_all on app.%I for all to access_admin using (true) with check (true)', t);
  end loop;
end $$;
grant select on app.platform_admin to access_admin;
grant select, insert, update, delete on app.company_check, app.company_invite, app.tally_access to access_admin;
grant select, insert on app.access_log to access_admin;

-- On the existing tables: exactly what an invitation needs. It cannot mark a business as a sample or give a consent.
grant select, delete on app.business to access_admin;
grant insert (name, sector, business_type, state_code) on app.business to access_admin;
grant select, insert, delete on app.membership to access_admin;
grant select on app.source_link, app.source_consent to access_admin;
grant insert (business_id, source_system, source_company_id, sector) on app.source_link to access_admin;
grant update (revoked_at, revoked_by) on app.source_consent to access_admin;
create policy access_admin_read on app.business for select to access_admin using (true);
create policy access_admin_add on app.business for insert to access_admin with check (not is_sample);
create policy access_admin_delete on app.business for delete to access_admin      -- only one that never had a consent
  using (not is_sample and not exists (select from app.source_consent c where c.business_id = business.id));
create policy access_admin_read on app.membership for select to access_admin using (true);
create policy access_admin_add on app.membership for insert to access_admin with check (role = 'owner');
create policy access_admin_remove on app.membership for delete to access_admin using (role = 'owner');
create policy access_admin_read on app.source_link for select to access_admin using (true);
create policy access_admin_add on app.source_link for insert to access_admin with check (unlinked_at is null);
create policy access_admin_read on app.source_consent for select to access_admin using (true);
create policy access_admin_withdraw on app.source_consent for update to access_admin using (revoked_at is null) with check (revoked_at is not null);

-- ---- Owned by postgres: the only ways to a secret or an email address -------------------------------------------------
create function app.access_secret(p_name text) returns text language sql stable security definer set search_path = '' as $$
  select s.decrypted_secret from vault.decrypted_secrets s where s.name = p_name and p_name in ('aiba_access_dsn', 'aiba_notice') $$;
create function app.user_email(p_user uuid) returns text language sql stable security definer set search_path = '' as $$
  select lower(btrim(u.email)) from auth.users u where u.id = p_user and u.email_confirmed_at is not null $$;
create function app.user_by_email(p_email text) returns uuid language sql stable security definer set search_path = '' as $$
  select u.id from auth.users u where lower(btrim(u.email)) = lower(btrim(p_email)) order by u.created_at limit 1 $$;

-- ---- Owned by access_admin ---------------------------------------------------------------------------------------------
create function app.note_access(p_action text, p_actor uuid, p_company uuid default null, p_business uuid default null, p_invite uuid default null,
  p_subject uuid default null, p_role app.member_role default null) returns void language sql volatile security definer set search_path = '' as $$
  insert into app.access_log (action, actor, company_id, business_id, invite_id, subject, role)
    values (p_action, p_actor, p_company, p_business, p_invite, p_subject, p_role) $$;

-- Seconds since the newest sign-in step of this kind in the token; null when there is none or it cannot be read.
create function app.step_age(p_method text) returns double precision language plpgsql stable security definer set search_path = '' as $$
begin
  return (select extract(epoch from clock_timestamp()) - max((a.x->>'timestamp')::double precision)
            from jsonb_array_elements(nullif(current_setting('request.jwt.claims', true), '')::jsonb -> 'amr') a(x)
           where a.x->>'method' = p_method);
exception when data_exception then
  return null;
end $$;

-- The caller, or an error. p_fresh: the authenticator code must be from the last 10 minutes.
create function app.require_admin(p_fresh boolean) returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v_user uuid := app.current_user_id(); v_age double precision;
begin
  if v_user is null or not exists (select from app.platform_admin a where a.user_id = v_user and a.removed_at is null) then
    raise exception using errcode = 'AIB81', message = 'not_allowed';
  end if;
  if coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'aal', '') <> 'aal2' then
    raise exception using errcode = 'AIB82', message = 'authenticator_needed';
  end if;
  v_age := app.step_age('totp');
  if p_fresh and (v_age is null or v_age not between -60 and 600) then
    raise exception using errcode = 'AIB83', message = 'fresh_code_needed';
  end if;
  return v_user;
end $$;

-- One call to the Tally sync database's four functions, as its login. Known refusals keep their word; the rest is
-- `tally_unavailable` with the SQLSTATE only, because a connection error could name the host.
create function app.tally_error(p_state text, p_message text) returns void language plpgsql immutable set search_path = '' as $$
begin
  if p_message = 'daily_limit' then raise exception using errcode = 'AIB88', message = 'daily_limit'; end if;
  if p_message in ('dev_company', 'not_verified', 'check_expired') then raise exception using errcode = 'AIB84', message = 'check_needed', detail = p_message; end if;
  if p_message = 'search_too_short' then raise exception using errcode = 'AIB87', message = 'invalid_details'; end if;
  raise exception using errcode = 'AIB89', message = 'tally_unavailable', detail = p_state;
end $$;
-- With time limits, so a Tally database that does not answer cannot hold the job or a page (its login also stops each query after 5 s).
create function app.access_dsn() returns text language sql stable security definer set search_path = '' as $$
  select app.access_secret('aiba_access_dsn') || ' connect_timeout=5 tcp_user_timeout=10000' $$;
create function app.tally_call(p_sql text) returns text language plpgsql volatile security definer set search_path = '' as $$
declare r text; v_dsn text := app.access_dsn();
begin
  if v_dsn is null then raise exception using errcode = 'AIB89', message = 'tally_unavailable', detail = 'not_set_up'; end if;
  begin
    select t.x into r from replica_dblink.dblink(v_dsn, p_sql) as t(x text);
  exception when others then
    perform app.tally_error(sqlstate, sqlerrm);
  end;
  return r;
end $$;
create function app.tally_find(p_text text)
returns table (company_id uuid, name text, books_from date, last_synced_at timestamptz, twin boolean, is_open boolean)
language plpgsql volatile security definer set search_path = '' as $$
declare v_dsn text := app.access_dsn();
begin
  if v_dsn is null then raise exception using errcode = 'AIB89', message = 'tally_unavailable', detail = 'not_set_up'; end if;
  begin
    return query select t.* from replica_dblink.dblink(v_dsn, format('select * from aiba_access.find(%L)', p_text))
      as t(a uuid, b text, c date, d timestamptz, e boolean, f boolean);
  exception when others then
    perform app.tally_error(sqlstate, sqlerrm);
  end;
end $$;

-- free, invited, linked (it has an owner) or no_owner (linked, its last owner was removed).
create function app.company_state(p_company uuid) returns text language sql stable security definer set search_path = '' as $$
  select case
    when exists (select from app.company_invite i where i.company_id = p_company and i.ended_at is null and i.expires_at > now()) then 'invited'
    when l.business_id is null then 'free'
    when exists (select from app.membership m where m.business_id = l.business_id and m.role = 'owner') then 'linked'
    else 'no_owner' end
   from (select 1) one
   left join app.source_link l on l.source_system = 'tally' and l.source_company_id = p_company and l.unlinked_at is null $$;

create function app.end_expired() returns int language plpgsql volatile security definer set search_path = '' as $$
declare v app.company_invite; n int := 0;
begin
  for v in update app.company_invite i set ended_at = i.expires_at, end_reason = 'expired'
            where i.ended_at is null and i.expires_at <= clock_timestamp() returning * loop
    perform app.note_access('expired', null, v.company_id, v.business_id, v.id, null, v.role);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---- For the admin page ------------------------------------------------------------------------------------------------
create function metrics.admin_state() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'is_admin', exists (select from app.platform_admin a where a.user_id = app.current_user_id() and a.removed_at is null),
    'has_code', coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'aal', '') = 'aal2',
    'code_fresh', coalesce(app.step_age('totp') between -60 and 600, false)) $$;

create function metrics.admin_find(p_text text)
returns table (company_id uuid, name text, books_from date, last_synced_at timestamptz, twin boolean, state text)
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.require_admin(false);
  if char_length(btrim(coalesce(p_text, ''))) not between 3 and 200 then
    raise exception using errcode = 'AIB87', message = 'invalid_details';
  end if;
  return query select f.company_id, f.name, f.books_from, f.last_synced_at, f.twin, app.company_state(f.company_id) from app.tally_find(p_text) f;
end $$;

-- p_name is the full name the search gave. It is looked up again, so what is stored is Tally's own name.
create function metrics.admin_start_check(p_company_id uuid, p_name text) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare v_admin uuid := app.require_admin(false); v_name text; v_id uuid;
begin
  if app.company_state(p_company_id) = 'invited' then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  select f.name into v_name from app.tally_find(p_name) f where f.company_id = p_company_id;
  if v_name is null then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  insert into app.company_check (admin_id, company_id, tally_name) values (v_admin, p_company_id, v_name) returning id into v_id;
  perform app.note_access('check_started', v_admin, p_company_id);
  return v_id;
end $$;

-- waiting, passed or expired. The page asks every few seconds while the owner presses "sync now".
create function metrics.admin_check(p_check_id uuid) returns text language plpgsql volatile security definer set search_path = '' as $$
declare v_admin uuid := app.require_admin(false); c app.company_check; v_age interval;
begin
  select * into c from app.company_check x where x.id = p_check_id and x.admin_id = v_admin for update;
  if not found then raise exception using errcode = 'AIB81', message = 'not_allowed'; end if;
  if c.passed_at is not null then return 'passed'; end if;
  v_age := clock_timestamp() - c.started_at;
  if v_age > interval '15 minutes' - interval '5 seconds' then return 'expired'; end if;
  if v_age < interval '3 seconds' then return 'waiting'; end if;      -- the two servers' clocks may differ a little
  if app.tally_call(format('select aiba_access.verify(%L, %L)::text', c.company_id, c.started_at)) is distinct from 'true' then return 'waiting'; end if;
  update app.company_check x set passed_at = clock_timestamp() where x.id = c.id;
  update app.tally_access t set problem = null, told_at = null where t.company_id = c.company_id;   -- the job tries again at once
  perform app.note_access('check_passed', v_admin, c.company_id);
  return 'passed';
end $$;

-- Returns {invite_id, code}. The code is shown once and kept only as a hash. For a company whose last owner was removed,
-- the new owner gets the existing business and the business details given here are ignored.
create function metrics.admin_invite(p_check_id uuid, p_email text, p_name text, p_sector text, p_type text, p_state text) returns jsonb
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
     or exists (select from app.membership m join app.business x on x.id = m.business_id where m.user_id = v_user and m.role = 'owner' and not x.is_sample)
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

create function metrics.admin_cancel(p_invite_id uuid) returns text
language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_admin uuid := app.require_admin(true); v app.company_invite;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access', 0));
  update app.company_invite i set ended_at = clock_timestamp(), end_reason = 'cancelled' where i.id = p_invite_id and i.ended_at is null returning * into v;
  if not found then raise exception using errcode = 'AIB85', message = 'not_possible'; end if;
  perform app.note_access('cancelled', v_admin, v.company_id, v.business_id, v.id, null, v.role);
  return 'cancelled';
end $$;

-- Without its last owner a business loses its consent, so our copy is deleted as after a withdrawal. One that never had
-- a consent holds nothing and is deleted, which frees the company and the email for a new invitation.
create function metrics.admin_remove_owner(p_business_id uuid, p_user_id uuid) returns text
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

create function metrics.admin_access() returns jsonb language plpgsql stable security definer set search_path = '' as $$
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
        from (select * from app.access_log x order by x.id desc limit 100) g
        left join app.business b on b.id = g.business_id left join app.company_invite i on i.id = g.invite_id
        left join lateral (select z.tally_name from app.company_check z where z.company_id = g.company_id order by z.started_at desc limit 1) k on true), '[]'));
end $$;

-- ---- For the invited owner ---------------------------------------------------------------------------------------------
-- none, waiting (the notice is not sent yet), ready or ended. Only for the caller's own confirmed email; names nothing.
create function metrics.my_invitation() returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select case when i.end_reason = 'claimed' then 'none' when i.ended_at is not null or i.expires_at <= now() then 'ended'
                               when i.notified_at is null then 'waiting' else 'ready' end
                     from app.company_invite i where i.email = app.user_email(app.current_user_id()) order by i.created_at desc, i.id limit 1), 'none') $$;

-- The new business, or null for every refusal (an error would undo the counting of wrong codes). Five wrong codes end it.
create function metrics.claim_invitation(p_code text) returns uuid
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

-- {tally_name, rejected} for the owner who claimed this business with an invitation; null for everyone else.
create function metrics.consent_company(p_business_id uuid) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('tally_name', i.tally_name, 'rejected', i.rejected_at is not null)
    from app.company_invite i
   where i.business_id = p_business_id and i.claimed_by = app.current_user_id() and i.end_reason = 'claimed' and i.tally_name is not null
     and app.is_member(p_business_id, array['owner']::app.member_role[])
   order by i.ended_at desc, i.id limit 1 $$;

-- "Not my company": nothing is agreed or copied; the admins see it and Raja gets an email. Once.
create function metrics.reject_company(p_business_id uuid) returns text language plpgsql volatile security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_user uuid := app.current_user_id(); v app.company_invite;
begin
  select i.* into v from app.company_invite i where i.business_id = p_business_id and i.claimed_by = v_user and i.end_reason = 'claimed'
     and app.is_member(p_business_id, array['owner']::app.member_role[]) order by i.ended_at desc, i.id limit 1 for update;
  if not found or exists (select from app.source_consent c where c.business_id = p_business_id and c.revoked_at is null) then
    raise exception using errcode = 'AIB81', message = 'not_allowed';
  end if;
  if v.rejected_at is null then
    update app.company_invite i set rejected_at = clock_timestamp() where i.id = v.id;
    perform app.note_access('company_rejected', v_user, v.company_id, p_business_id, v.id, v_user, v.role);
  end if;
  return 'recorded';
end $$;

-- ---- The notice (AC-16): one signed request to Amazon SES. The key in Vault can only send. ------------------------------
-- AWS Signature Version 4 with the headers content-type, host and x-amz-date.
create function app.aws_signature(p_method text, p_host text, p_path text, p_query text, p_type text, p_body text,
  p_region text, p_service text, p_key text, p_secret text, p_at timestamptz) returns text language plpgsql immutable set search_path = '' as $$
declare
  v_at text := to_char(p_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"');
  v_scope text := left(v_at, 8) || '/' || p_region || '/' || p_service || '/aws4_request';
  v_request text; k bytea;
begin
  v_request := concat_ws(E'\n', p_method, p_path, p_query, 'content-type:' || p_type, 'host:' || p_host, 'x-amz-date:' || v_at, '',
    'content-type;host;x-amz-date', encode(sha256(convert_to(p_body, 'UTF8')), 'hex'));
  k := extensions.hmac(convert_to(left(v_at, 8), 'UTF8'), convert_to('AWS4' || p_secret, 'UTF8'), 'sha256');
  k := extensions.hmac(convert_to(p_region, 'UTF8'), k, 'sha256');
  k := extensions.hmac(convert_to(p_service, 'UTF8'), k, 'sha256');
  k := extensions.hmac(convert_to('aws4_request', 'UTF8'), k, 'sha256');
  return 'AWS4-HMAC-SHA256 Credential=' || p_key || '/' || v_scope || ', SignedHeaders=content-type;host;x-amz-date, Signature='
    || encode(extensions.hmac(convert_to(concat_ws(E'\n', 'AWS4-HMAC-SHA256', v_at, v_scope, encode(sha256(convert_to(v_request, 'UTF8')), 'hex')), 'UTF8'), k, 'sha256'), 'hex');
end $$;

-- The only place that reaches the internet. Returns the HTTP status; raises on a timeout (5 s) or no connection.
create function app.notice_post(p_url text, p_date text, p_authorization text, p_body text) returns int
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform notice_http.http_set_curlopt('CURLOPT_TIMEOUT_MS', '5000');
  return (select r.status from notice_http.http(('POST', p_url,
    array[notice_http.http_header('x-amz-date', p_date), notice_http.http_header('authorization', p_authorization)],
    'application/json', p_body)::notice_http.http_request) r);
end $$;

-- 'sent', or why not: not_set_up, http_<status> or error_<sqlstate>. Never the answer's text.
create function app.send_notice(p_subject text, p_text text) returns text language plpgsql volatile security definer set search_path = '' as $$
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

-- ---- The job, every minute. It works from state, so a missed minute loses nothing. --------------------------------------
-- Ends what has expired and deletes what is no longer needed. Tally's name stays until the owner has agreed once, because
-- the consent page shows it.
create function app.access_upkeep() returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app.end_expired();
  update app.company_invite i set email = null where i.email is not null and i.ended_at < clock_timestamp() - interval '30 days';
  update app.company_invite i set tally_name = null where i.tally_name is not null and i.ended_at < clock_timestamp() - interval '30 days'
     and (i.end_reason <> 'claimed' or i.business_id is null or exists (select from app.source_consent c where c.business_id = i.business_id));
  delete from app.company_check c where c.started_at < clock_timestamp() - interval '30 days';
end $$;

-- Tally access: open for a linked company with an open consent, closed for every other company we opened. Told again once
-- an hour, so a list changed by hand repairs itself. A refused opening waits 15 minutes; a failed closing does not wait.
-- Without the secret (dev) nothing is told.
create function app.run_access() returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  r record; v_problem text; t0 timestamptz := clock_timestamp(); n_told int := 0; n_problem int := 0;
begin
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access.job', 0)) then return 'busy'; end if;
  if app.access_dsn() is null then return 'not set up'; end if;
  for r in
    select * from (
      select coalesce(w.company_id, t.company_id) as company_id, w.business_id, t.state, t.told_at, t.problem, w.company_id is not null as want_open,
             not exists (select from app.source_link l where l.source_system = 'tally' and l.source_company_id = t.company_id and l.unlinked_at is null) as forget
        from (select l.source_company_id as company_id, l.business_id from app.source_link l join app.source_consent c on c.business_id = l.business_id
               where l.source_system = 'tally' and l.unlinked_at is null and c.source_system = 'tally' and c.revoked_at is null) w
        full join app.tally_access t on t.company_id = w.company_id) x
     where x.told_at is null or x.told_at < t0 - interval '1 hour'
        or case when x.want_open then (x.state = 'closed' and x.problem is null)
                                   or (x.problem is not null and (x.problem like 'tally_unavailable%' or x.told_at < t0 - interval '15 minutes'))
                else x.state = 'open' or x.problem is not null or x.forget end
     order by x.want_open, x.told_at nulls first limit 20 loop           -- closings first
    exit when clock_timestamp() - t0 > interval '20 seconds';
    begin
      if r.want_open then
        perform app.tally_call(format('select ''done'' from aiba_access.open(%L)', r.company_id));
        insert into app.tally_access as t (company_id, state, told_at) values (r.company_id, 'open', clock_timestamp())
          on conflict (company_id) do update set state = 'open', told_at = excluded.told_at, problem = null;
      else
        perform app.tally_call(format('select ''done'' from aiba_access.close(%L, %L)', r.company_id, r.forget));
        if r.forget then
          delete from app.tally_access t where t.company_id = r.company_id;
        else
          update app.tally_access t set state = 'closed', told_at = clock_timestamp(), problem = null where t.company_id = r.company_id;
        end if;
      end if;
      if r.want_open is distinct from (coalesce(r.state, 'closed') = 'open') then
        perform app.note_access(case when r.want_open then 'access_opened' else 'access_closed' end, null, r.company_id, r.business_id);
      end if;
      n_told := n_told + 1;
    exception when others then
      get stacked diagnostics v_problem = pg_exception_detail;
      v_problem := case when sqlstate like 'AIB%' then concat_ws(':', sqlerrm, nullif(v_problem, '')) else 'error_' || sqlstate end;
      insert into app.tally_access as t (company_id, state, told_at, problem) values (r.company_id, coalesce(r.state, 'closed'), clock_timestamp(), v_problem)
        on conflict (company_id) do update set told_at = excluded.told_at, problem = excluded.problem;
      n_problem := n_problem + 1;
    end;
  end loop;
  return format('told %s, problems %s', n_told, n_problem);
end $$;

-- Sends the oldest waiting notice after skipping p_skip (those that just failed): an invitation, or "Not my company".
-- 'sent', the problem, or null when none waits.
create function app.send_next_notice(p_skip int) returns text language plpgsql volatile security definer set search_path = '' as $$
declare v app.company_invite; v_result text; v_who text;
begin
  if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('aiba.access.notice', 0)) then return null; end if;
  select * into v from app.company_invite i
   where (i.ended_at is null and i.expires_at > clock_timestamp() and i.notified_at is null) or (i.rejected_at is not null and i.reject_notified_at is null)
   order by i.created_at, i.id offset p_skip limit 1;
  if not found then return null; end if;
  v_who := coalesce(app.user_email(v.invited_by), 'a former admin');
  if v.rejected_at is null then
    v_result := app.send_notice('Access invitation: ' || coalesce(v.tally_name, 'a Tally company'),
      v_who || ' invited an owner for the Tally company "' || coalesce(v.tally_name, '?') || '" on ' || to_char(v.created_at at time zone 'Asia/Kolkata', 'DD Mon YYYY, HH24:MI') || ' (India time).'
      || E'\n\nThe invitation can be used from now until ' || to_char(v.expires_at at time zone 'Asia/Kolkata', 'DD Mon YYYY') || '.'
      || E'\nIf you did not expect this, cancel it in the app under Platform access.');
    if v_result = 'sent' then
      update app.company_invite i set notified_at = clock_timestamp(), notice_problem = null where i.id = v.id;
      perform app.note_access('notice_sent', null, v.company_id, v.business_id, v.id);
    else
      update app.company_invite i set notice_problem = v_result where i.id = v.id;
      if v.notice_problem is null then perform app.note_access('notice_failed', null, v.company_id, v.business_id, v.id); end if;
    end if;
  else
    v_result := app.send_notice('Not my company: ' || coalesce(v.tally_name, 'a Tally company'),
      'The owner invited by ' || v_who || ' says that the Tally company "' || coalesce(v.tally_name, '?') || '" is not theirs. Nothing was agreed or copied.'
      || E'\n\nCheck with them by phone, then remove the owner in the app under Platform access.');
    if v_result = 'sent' then update app.company_invite i set reject_notified_at = clock_timestamp() where i.id = v.id; end if;
  end if;
  return v_result;
end $$;

-- Each part is committed on its own: a slow or failing one cannot undo a notice that was sent, and no row stays locked
-- while the next part waits for a network. A procedure that commits can be neither definer nor have its own search_path.
create procedure app.access_tick() language plpgsql as $$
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

-- ---- An owner removed while agreeing (04b's give_consent): the owner check is repeated once the lock is held --------------
create or replace function metrics.give_consent(p_business_id uuid, p_version text) returns text
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_reviewed boolean; v_sample boolean; v_code_at double precision;
begin
  if not coalesce(app.is_member(p_business_id, array['owner']::app.member_role[]), false) then
    raise exception using errcode = 'AIB51', message = 'not_allowed';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aiba.consent:' || p_business_id::text, 0));
  if not coalesce(app.is_member(p_business_id, array['owner']::app.member_role[]), false) then   -- 09: removed while this call waited
    raise exception using errcode = 'AIB51', message = 'not_allowed';
  end if;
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
  -- The newest emailed code in the sign-in token. A token refresh keeps this time, so an old sign-in stays old.
  begin
    select max((a.x->>'timestamp')::double precision) into v_code_at
      from jsonb_array_elements(nullif(current_setting('request.jwt.claims', true), '')::jsonb -> 'amr') a(x)
     where a.x->>'method' = 'otp';
  exception when data_exception then
    v_code_at := null;
  end;
  if v_code_at is null or v_code_at not between extract(epoch from clock_timestamp()) - 600 and extract(epoch from clock_timestamp()) + 60 then
    raise exception using errcode = 'AIB56', message = 'fresh_code_needed';
  end if;
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_at, granted_by)
    values (p_business_id, 'tally', p_version, clock_timestamp(), app.current_user_id());
  return 'given';
end $$;

-- ---- Owners and rights ----------------------------------------------------------------------------------------------------
revoke execute on function app.access_log_frozen(), app.access_secret(text), app.user_email(uuid), app.user_by_email(text) from public, anon, authenticated, service_role;
grant execute on function app.access_secret(text), app.user_email(uuid), app.user_by_email(text), app.current_user_id(), app.is_member(uuid, app.member_role[]) to access_admin;
grant create on schema app, metrics to access_admin;
do $$ declare f regprocedure; begin
  foreach f in array array[
    'app.note_access(text, uuid, uuid, uuid, uuid, uuid, app.member_role)', 'app.step_age(text)', 'app.require_admin(boolean)', 'app.tally_error(text, text)',
    'app.tally_call(text)', 'app.tally_find(text)', 'app.company_state(uuid)', 'app.end_expired()', 'app.send_notice(text, text)',
    'app.aws_signature(text, text, text, text, text, text, text, text, text, text, timestamptz)', 'app.notice_post(text, text, text, text)', 'app.access_dsn()', 'app.access_upkeep()', 'app.run_access()', 'app.send_next_notice(int)',
    'metrics.admin_state()', 'metrics.admin_find(text)', 'metrics.admin_start_check(uuid, text)', 'metrics.admin_check(uuid)',
    'metrics.admin_invite(uuid, text, text, text, text, text)', 'metrics.admin_cancel(uuid)', 'metrics.admin_remove_owner(uuid, uuid)', 'metrics.admin_access()',
    'metrics.my_invitation()', 'metrics.claim_invitation(text)', 'metrics.consent_company(uuid)', 'metrics.reject_company(uuid)']::regprocedure[] loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f);
    execute format('alter function %s owner to access_admin', f);
    if f::text like 'metrics.%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
revoke create on schema app, metrics from access_admin;
grant execute on function app.access_upkeep(), app.run_access(), app.send_next_notice(int) to postgres;
revoke execute on procedure app.access_tick() from public, anon, authenticated, service_role;
select cron.schedule('aiba-access', '* * * * *', $$call app.access_tick()$$);
