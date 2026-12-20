-- Step 3 (01a): schemas exist, are locked down, and default privileges keep
-- new functions in app/metrics away from PUBLIC.
-- AC-19 (schema part): anon cannot reach app (no USAGE), so no app table is readable.
-- AC-20 (pgTAP part): anon/authenticated hold nothing on src_tally/cdm;
--                     authenticated holds USAGE only on app/metrics.
-- Privilege checks use schema_privs_are, which FAILS on a missing schema
-- (never a bare `not has_schema_privilege`, which could pass before M1).
begin;
select plan(16);

-- Schemas (M1)
select has_schema('app');
select has_schema('metrics');
select has_schema('cdm');
select has_schema('src_tally');

-- AC-20: source and mapping layers are unreachable for API roles
select schema_privs_are('src_tally', 'anon',          array[]::text[], 'anon holds no privileges on schema src_tally');
select schema_privs_are('src_tally', 'authenticated', array[]::text[], 'authenticated holds no privileges on schema src_tally');
select schema_privs_are('cdm',       'anon',          array[]::text[], 'anon holds no privileges on schema cdm');
select schema_privs_are('cdm',       'authenticated', array[]::text[], 'authenticated holds no privileges on schema cdm');

-- AC-19 / AC-20: anon holds nothing on app or metrics
select schema_privs_are('app',     'anon', array[]::text[], 'anon holds no privileges on schema app');
select schema_privs_are('metrics', 'anon', array[]::text[], 'anon holds no privileges on schema metrics');

-- authenticated: USAGE only (no CREATE) on app and metrics
select schema_privs_are('app',     'authenticated', array['USAGE'], 'authenticated holds only USAGE on schema app');
select schema_privs_are('metrics', 'authenticated', array['USAGE'], 'authenticated holds only USAGE on schema metrics');

-- Default privileges (pg_default_acl): functions that the migration role
-- (postgres) creates in app/metrics must not grant EXECUTE to PUBLIC.
-- Effective default = global entry for the role (or the built-in acldefault,
-- which grants EXECUTE to PUBLIC) plus the per-schema entry.
select is(
  (select count(*)::int
     from aclexplode(
            coalesce((select d.defaclacl from pg_default_acl d
                       where d.defaclrole = 'postgres'::regrole
                         and d.defaclnamespace = 0
                         and d.defaclobjtype = 'f'),
                     acldefault('f', 'postgres'::regrole))
         || coalesce((select d.defaclacl from pg_default_acl d
                        join pg_namespace n on n.oid = d.defaclnamespace
                       where d.defaclrole = 'postgres'::regrole
                         and n.nspname = 'app'
                         and d.defaclobjtype = 'f'),
                     '{}'::aclitem[])) a
    where a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0,
  'pg_default_acl: functions created by postgres in schema app grant no EXECUTE to PUBLIC'
);
select is(
  (select count(*)::int
     from aclexplode(
            coalesce((select d.defaclacl from pg_default_acl d
                       where d.defaclrole = 'postgres'::regrole
                         and d.defaclnamespace = 0
                         and d.defaclobjtype = 'f'),
                     acldefault('f', 'postgres'::regrole))
         || coalesce((select d.defaclacl from pg_default_acl d
                        join pg_namespace n on n.oid = d.defaclnamespace
                       where d.defaclrole = 'postgres'::regrole
                         and n.nspname = 'metrics'
                         and d.defaclobjtype = 'f'),
                     '{}'::aclitem[])) a
    where a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0,
  'pg_default_acl: functions created by postgres in schema metrics grant no EXECUTE to PUBLIC'
);

-- Behavioural cross-check: a probe function created now (rolled back below)
-- carries no PUBLIC EXECUTE. Created only if the schema exists, so a missing
-- schema fails this assertion instead of aborting the file.
set local role postgres;
do $$
declare s text;
begin
  foreach s in array array['app', 'metrics'] loop
    if exists (select 1 from pg_namespace where nspname = s) then
      execute format('create function %I.__default_acl_probe() returns int language sql as ''select 1''', s);
    end if;
  end loop;
end $$;
reset role;

select ok(
  exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname = '__default_acl_probe')
  and not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace,
           aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
     where n.nspname = 'app' and p.proname = '__default_acl_probe'
       and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  'a new function in schema app is not executable by PUBLIC'
);
select ok(
  exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'metrics' and p.proname = '__default_acl_probe')
  and not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace,
           aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
     where n.nspname = 'metrics' and p.proname = '__default_acl_probe'
       and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  'a new function in schema metrics is not executable by PUBLIC'
);

select * from finish();
rollback;
