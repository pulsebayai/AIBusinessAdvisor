-- Rollback for M8 20261224000100_cdm_control.sql. Never auto-applied; run by hand only (last of the 03a downs:
-- M11, M10, M9, then M8).
drop function if exists app.cdm_mapping_version();
drop table if exists app.area_result, app.mapping_state;
drop policy if exists cdm_mapper_read on app.source_link;
drop policy if exists cdm_mapper_read on app.source_consent;
drop policy if exists cdm_mapper_read on app.replica_state;
revoke select on app.source_link, app.source_consent, app.replica_state from cdm_mapper;
revoke usage on schema cdm, app from cdm_mapper;
revoke cdm_mapper from postgres;
drop role if exists cdm_mapper;
