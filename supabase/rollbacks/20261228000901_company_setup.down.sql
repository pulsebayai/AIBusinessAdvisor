-- Rollback of 09 M1. Businesses, owners and consents made through invitations stay; copy app.access_log first if it must
-- be kept. Tally access is not changed: on the Tally sync database run company-access.down.sql if that must go back too.
select cron.unschedule('aiba-access') where exists (select from cron.job where jobname = 'aiba-access');
drop procedure if exists app.access_tick();
drop function if exists metrics.admin_state(), metrics.admin_find(text), metrics.admin_start_check(uuid, text), metrics.admin_check(uuid),
  metrics.admin_invite(uuid, text, text, text, text, text), metrics.admin_cancel(uuid), metrics.admin_remove_owner(uuid, uuid), metrics.admin_access(),
  metrics.my_invitation(), metrics.claim_invitation(text), metrics.consent_company(uuid), metrics.reject_company(uuid),
  app.run_access(), app.send_next_notice(int), app.access_upkeep(), app.access_dsn(), app.send_notice(text, text), app.notice_post(text, text, text, text),
  app.aws_signature(text, text, text, text, text, text, text, text, text, text, timestamptz), app.end_expired(), app.company_state(uuid),
  app.tally_find(text), app.tally_call(text), app.tally_error(text, text), app.require_admin(boolean), app.step_age(text),
  app.note_access(text, uuid, uuid, uuid, uuid, uuid, app.member_role), app.user_by_email(text), app.user_email(uuid), app.access_secret(text);
drop table if exists app.access_log, app.tally_access, app.company_invite, app.company_check, app.platform_admin;
drop function if exists app.access_log_frozen();
drop policy if exists access_admin_read on app.business;
drop policy if exists access_admin_add on app.business;
drop policy if exists access_admin_delete on app.business;
drop policy if exists access_admin_read on app.membership;
drop policy if exists access_admin_add on app.membership;
drop policy if exists access_admin_remove on app.membership;
drop policy if exists access_admin_read on app.source_link;
drop policy if exists access_admin_add on app.source_link;
drop policy if exists access_admin_read on app.source_consent;
drop policy if exists access_admin_withdraw on app.source_consent;
drop extension if exists http;
drop schema if exists notice_http;
do $$ begin
  if exists (select from pg_roles where rolname = 'access_admin') then
    drop owned by access_admin;
    drop role access_admin;
  end if;
end $$;
-- give_consent as 04b A2 left it.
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
