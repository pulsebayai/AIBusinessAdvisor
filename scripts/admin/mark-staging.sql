-- 01c (spec D1, AC-6): mark a NEW, EMPTY Supabase project as staging. Run once by Raja in the staging project's
-- SQL editor, before its first deploy. Not a migration; never run in CI or on production.
-- Every staging job that writes (deploy-staging.yml, regression.yml with target staging, scripts/release/migrate.mjs
-- --target staging) first checks that schema aiba_env_staging exists; the production release refuses a marked database.
-- Refuses (55000) on a project that already has schema app or src_tally (a deployed project, e.g. production).
-- Running it again on a marked, still empty project changes nothing. The schema stays empty with no grants.
do $$
declare r text;
begin
  if to_regnamespace('app') is not null or to_regnamespace('src_tally') is not null then
    raise exception 'mark-staging: refused, this project already has the app or src_tally schema' using errcode = '55000';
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
