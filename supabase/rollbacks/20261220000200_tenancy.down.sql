-- Rollback for M2 20261220000200_tenancy.sql. Never auto-applied; run by hand only.
drop table app.membership, app.business;
drop function app.is_member, app.set_updated_at;
drop type app.member_role, app.business_type, app.sector;
