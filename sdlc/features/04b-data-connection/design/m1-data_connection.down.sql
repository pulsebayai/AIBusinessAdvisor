-- Rollback of 04b M1. Consent records stay: they are evidence. So does the wording once a record names it: the table and
-- its trigger are then kept (unreadable for the app), and applying M1 again needs its `create table` part left out.
drop function if exists metrics.give_consent(uuid, text), metrics.withdraw_consent(uuid), metrics.data_problems(uuid),
  metrics.data_connection(uuid), metrics.consent_text();
drop policy if exists consent_writer_read on app.business;
drop policy if exists consent_writer_read on app.source_link;
drop policy if exists consent_writer_read on app.source_consent;
drop policy if exists consent_writer_give on app.source_consent;
drop policy if exists consent_writer_withdraw on app.source_consent;
drop function if exists app.current_user_id();
do $$ begin
  if to_regclass('app.consent_text') is null then
    return;
  end if;
  if exists (select from app.source_consent c join app.consent_text t on t.version = c.consent_text_version) then
    drop policy if exists consent_writer_read on app.consent_text;
    raise notice 'app.consent_text is kept: consent records name its wording';
  else
    drop table app.consent_text;
    drop function app.consent_text_frozen();
  end if;
end $$;
do $$ begin
  if exists (select from pg_roles where rolname = 'consent_writer') then
    drop owned by consent_writer;
    drop role consent_writer;
  end if;
end $$;
