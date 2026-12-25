-- 01c (spec D1, AC-6): mark a NEW, EMPTY Supabase project as staging. Run once by Raja in the staging project's
-- SQL editor, before its first deploy. Not a migration; never run in CI or on production.
-- Every staging job that writes (deploy-staging.yml, regression.yml with target staging, scripts/release/migrate.mjs
-- --target staging) first checks that schema aiba_env_staging exists; the production release refuses a marked database.
-- Refuses (55000) unless the project is new and empty: no tables outside Supabase's own schemas, none of our schemas
-- (a deployed project, e.g. production), no accounts. So the Tally sync DB or another live project cannot be marked.
-- The query is the one in scripts/release/project-kind.sql (a Jest test compares them): change both together.
-- Running it again on a marked, still empty project changes nothing. The schema stays empty with no grants.
do $$
declare
  r text;
  kind text;
begin
  kind := (
select case
  when exists (
    select from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where c.relkind in ('r', 'p', 'v', 'm', 'f')
       and n.nspname !~ '^pg_'
       and n.nspname <> all (array['information_schema', 'auth', 'storage', 'realtime', '_realtime', '_analytics', 'vault',
             'extensions', 'graphql', 'graphql_public', 'pgbouncer', 'pgsodium', 'cron', 'net', 'supabase_functions',
             'supabase_migrations', 'app', 'cdm', 'metrics', 'src_tally'])
       and not exists (select from pg_depend d
                        where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')) then 'other'
  when (select count(*) from pg_namespace where nspname in ('app', 'cdm', 'metrics', 'src_tally')) = 4 then 'advisor'
  when exists (select from pg_namespace where nspname in ('app', 'cdm', 'metrics', 'src_tally')) then 'other'
  when exists (select from unnest(array['auth.users', 'storage.buckets', 'cron.job']) t
                where to_regclass(t) is not null
                  and (xpath('/row/found/text()', query_to_xml(format('select exists (select from %s) as found', t), false, true, '')))[1]::text = 'true') then 'other'
  else 'fresh' end
  );
  if kind is distinct from 'fresh' then
    raise exception 'mark-staging: refused, this project is not new and empty (it has tables, accounts or our schemas)' using errcode = '55000';
  end if;
  if to_regnamespace('aiba_env_staging') is null then
    create schema aiba_env_staging;
    revoke all on schema aiba_env_staging from public;
    foreach r in array array['anon', 'authenticated', 'service_role'] loop
      if exists (select from pg_roles where rolname = r) then
        execute format('revoke all on schema aiba_env_staging from %I', r);
      end if;
    end loop;
    comment on schema aiba_env_staging is 'aiba: this project is staging (scripts/admin/mark-staging.sql)';
  end if;
end $$;
