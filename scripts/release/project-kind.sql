-- 01c AC-16: what kind of Supabase project is this? Read-only: one row, one value. Used by scripts/release/migrate.mjs.
-- The script scripts/admin/mark-staging.sql holds the same query (a Jest test compares them), so change both together.
--   advisor = our four schemas exist and nothing else holds tables
--   fresh   = no tables outside Supabase's own schemas, none of our schemas, no accounts, storage buckets
--             or scheduled jobs
--   other   = anything else (for example the Tally sync DB, or another product's live project): never touched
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
