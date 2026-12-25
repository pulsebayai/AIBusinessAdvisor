-- 04b A2: agreeing needs an emailed code entered in the last 10 minutes, checked here and never in the app. Withdrawing does not.
-- Same name, arguments, owner and rights as before.
create or replace function metrics.give_consent(p_business_id uuid, p_version text) returns text
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_reviewed boolean; v_sample boolean; v_code_at double precision;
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
