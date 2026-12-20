-- Rollback for M1 20261220000100_schemas.sql. Never auto-applied; run by hand only.
alter default privileges for role postgres grant execute on functions to public;
drop schema src_tally, cdm, metrics, app cascade;
