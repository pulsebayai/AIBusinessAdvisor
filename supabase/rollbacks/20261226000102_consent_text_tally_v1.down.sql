-- Rollback of 04b M2: a published wording is never deleted (consent records name it); it only stops being offered.
update app.consent_text set is_current = false where version = 'tally-v1';
