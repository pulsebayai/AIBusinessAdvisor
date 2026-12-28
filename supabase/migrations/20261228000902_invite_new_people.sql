-- 09 (AC-12): an email that belongs to any business already, the sample included, cannot be invited. The app shows one
-- business per person, so that person would never see the access code page. Only that condition changes.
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
