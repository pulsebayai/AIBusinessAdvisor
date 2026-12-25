-- Rollback of 04b M1. Consent records stay: they are evidence.
drop function if exists metrics.give_consent(uuid, text), metrics.withdraw_consent(uuid), metrics.data_problems(uuid),
  metrics.data_connection(uuid), metrics.consent_text();
drop policy if exists consent_writer_read on app.business;
drop policy if exists consent_writer_read on app.source_link;
drop policy if exists consent_writer_read on app.source_consent;
drop policy if exists consent_writer_give on app.source_consent;
drop policy if exists consent_writer_withdraw on app.source_consent;
drop function if exists app.current_user_id();
drop table if exists app.consent_text;
drop function if exists app.consent_text_frozen();
do $$ begin
  if exists (select from pg_roles where rolname = 'consent_writer') then
    drop owned by consent_writer;
    drop role consent_writer;
  end if;
end $$;
