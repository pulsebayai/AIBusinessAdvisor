-- M1 (01a): schemas app, metrics, cdm, src_tally; grants; default privileges (spec A1).
create schema app; create schema metrics; create schema cdm; create schema src_tally;
revoke all on schema app, metrics, cdm, src_tally from public;
grant usage on schema app, metrics to authenticated, service_role;
grant usage on schema cdm, src_tally to service_role;
-- A1 (amended 2026-12-20): per-schema `alter default privileges in schema … revoke` is a no-op
-- (per-schema defaults can only add to the global ones), so the revoke is global for role postgres.
alter default privileges for role postgres revoke execute on functions from public;
