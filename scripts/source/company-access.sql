-- 09 (AC-1 to AC-6): the production reader's company list as a table, on the SOURCE (Tally sync
-- DB). Run once by Raja in the Supabase SQL editor, after tally-reader-prod.sql. It takes over the companies on that
-- reader's current list, so no id is typed. One transaction: everything changes or nothing does.
-- Afterwards set the new login's password in a separate query that you do not save:
--   alter role aiba_company_access password '<long random>';
-- From then on tally-reader-prod.sql refuses to run, and tally-reader.sql refuses any company on this list.
begin;
set local lock_timeout = '5s';
-- All the locks at once and without waiting: a sync writing at this moment is never held up or cancelled; run it again.
lock table public.tally_companies, public.tally_masters, public.tally_vouchers, public.sync_runs,
           public.tally_voucher_ledger_entries, public.tally_voucher_inventory_entries in access exclusive mode nowait;

create schema aiba_access;
revoke all on schema aiba_access from public;

create table aiba_access.company (
  company_id uuid primary key references public.tally_companies (id) on delete cascade,
  verified_at timestamptz,              -- the owner's manual sync was seen
  opened_at timestamptz,
  closed_at timestamptz,
  check (closed_at is null or closed_at >= opened_at));
create table aiba_access.log (
  id bigint generated always as identity primary key,
  at timestamptz not null default clock_timestamp(),
  company_id uuid not null,             -- no foreign key: the log outlives the company
  action text not null check (action in ('taken_over', 'checked', 'verified', 'opened', 'closed', 'forgotten')));
alter table aiba_access.company enable row level security;
alter table aiba_access.log enable row level security;

-- Take over the reader's current list from its own policy.
insert into aiba_access.company (company_id, opened_at)
select distinct m[1]::uuid, clock_timestamp()
  from pg_policies p
 cross join lateral regexp_matches(coalesce(p.qual, ''), '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', 'g') m
 where p.schemaname = 'public' and p.tablename = 'tally_companies' and p.policyname = 'aiba_prod_reader_allow';
insert into aiba_access.log (company_id, action) select company_id, 'taken_over' from aiba_access.company;
do $$ begin
  if not exists (select from aiba_access.company) then
    raise exception 'company-access: the production reader has no list; run tally-reader-prod.sql first' using errcode = '22023';
  end if;
end $$;

-- The list as the policies read it: once per query, not once per row.
create function aiba_access.open_companies() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(c.company_id), '{}') from aiba_access.company c
   where c.opened_at is not null and c.closed_at is null $$;

do $$
declare t text; v text;
begin
  foreach t in array array['tally_companies','tally_masters','tally_vouchers','sync_runs','tally_voucher_ledger_entries','tally_voucher_inventory_entries'] loop
    v := case when t = 'tally_companies' then 'id = any ((select aiba_access.open_companies())::uuid[])'
              when t like 'tally\_voucher\_%' then 'exists (select 1 from public.tally_vouchers v where v.id = voucher_id and v.company_id = any ((select aiba_access.open_companies())::uuid[]))'
              else 'company_id = any ((select aiba_access.open_companies())::uuid[])' end;
    execute format('drop policy if exists aiba_prod_reader_allow on public.%I', t);
    execute format('drop policy if exists aiba_prod_reader_only on public.%I', t);
    execute format('create policy aiba_prod_reader_allow on public.%I for select to aiba_tally_reader_prod using (%s)', t, v);
    execute format('create policy aiba_prod_reader_only on public.%I as restrictive for select to aiba_tally_reader_prod using (%s)', t, v);
  end loop;
end $$;

-- Dev's fixed list: a company on it can never be verified or opened here.
create function aiba_access.on_dev_list(p_company uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select from pg_catalog.pg_policies p
                  where p.schemaname = 'public' and p.tablename = 'tally_companies' and p.policyname like 'aiba\_reader\_%'
                    and position(p_company::text in lower(p.qual)) > 0) $$;

-- Search by name: at least 3 characters, at most 20 rows. twin: the same Tally company was synced under another row.
create function aiba_access.find(p_text text)
returns table (company_id uuid, name text, books_from date, last_synced_at timestamptz, twin boolean, is_open boolean)
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_text text := btrim(coalesce(p_text, ''));
begin
  if char_length(v_text) < 3 then
    raise exception using errcode = '22023', message = 'search_too_short';
  end if;
  return query
  select c.id, c.name, c.books_from,
         coalesce((select max(r.finished_at) from public.sync_runs r where r.company_id = c.id and r.status = 'success'), c.last_synced_at),
         exists (select from public.tally_companies o where o.tally_guid = c.tally_guid and o.id <> c.id),
         coalesce(a.opened_at is not null and a.closed_at is null, false)
    from public.tally_companies c left join aiba_access.company a on a.company_id = c.id
   where position(lower(v_text) in lower(c.name)) > 0 and not aiba_access.on_dev_list(c.id)
   order by c.name, c.id limit 20;
end $$;

-- True when someone pressed "sync now" in the sync app at or after p_since (at most 15 minutes ago); then the company
-- is marked verified. The sync app stores such a run with trigger 'manual' when it starts. A first sync is stored as
-- 'initial' and does not count: anyone installing the app causes one. At most 10 different companies a day can be checked,
-- and each check is logged once an hour, so nobody holding this login can quietly wait for any company's next manual sync.
create function aiba_access.verify(p_company uuid, p_since timestamptz) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_since is null or p_since < clock_timestamp() - interval '15 minutes' or p_since > clock_timestamp() then
    raise exception using errcode = '22023', message = 'check_expired';
  end if;
  if aiba_access.on_dev_list(p_company) then
    raise exception using errcode = '42501', message = 'dev_company';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba_access.verify', 0));
  if (select count(distinct l.company_id) from aiba_access.log l
       where l.action = 'checked' and l.company_id <> p_company and l.at > clock_timestamp() - interval '1 day') >= 10 then
    raise exception using errcode = '54000', message = 'daily_limit';
  end if;
  if not exists (select from aiba_access.log l
                  where l.action = 'checked' and l.company_id = p_company and l.at > clock_timestamp() - interval '1 hour') then
    insert into aiba_access.log (company_id, action) select c.id, 'checked' from public.tally_companies c where c.id = p_company;
  end if;
  if not exists (select from public.sync_runs r where r.company_id = p_company and r.trigger = 'manual'
                   and r.started_at >= p_since and r.started_at <= clock_timestamp() + interval '1 minute') then
    return false;
  end if;
  insert into aiba_access.company as c (company_id, verified_at) values (p_company, clock_timestamp())
    on conflict (company_id) do update set verified_at = excluded.verified_at;
  insert into aiba_access.log (company_id, action) values (p_company, 'verified');
  return true;
end $$;

-- Opens a company verified in the last 15 days (an invitation lasts 14), or opened before and closed by a withdrawal, so
-- that an owner can agree again (04b AC-6). At most 5 a day. Already open: no change. A company on dev's list opens only
-- if production had it before this script ran (the shared sample company).
create function aiba_access.open(p_company uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare v aiba_access.company;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('aiba_access.open', 0));
  select * into v from aiba_access.company c where c.company_id = p_company for update;
  if found and v.opened_at is not null and v.closed_at is null then
    return;
  end if;
  if aiba_access.on_dev_list(p_company)
     and not exists (select from aiba_access.log l where l.company_id = p_company and l.action = 'taken_over') then
    raise exception using errcode = '42501', message = 'dev_company';
  end if;
  if v.opened_at is null and (v.verified_at is null or v.verified_at < clock_timestamp() - interval '15 days') then
    raise exception using errcode = '42501', message = 'not_verified';
  end if;
  if (select count(*) from aiba_access.log l where l.action = 'opened' and l.at > clock_timestamp() - interval '1 day') >= 5 then
    raise exception using errcode = '54000', message = 'daily_limit';
  end if;
  update aiba_access.company set opened_at = clock_timestamp(), closed_at = null where company_id = p_company;
  insert into aiba_access.log (company_id, action) values (p_company, 'opened');
end $$;

-- p_forget: the company was unlinked, so opening it again needs a new manual sync.
create function aiba_access.close(p_company uuid, p_forget boolean) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  update aiba_access.company set closed_at = clock_timestamp()
   where company_id = p_company and opened_at is not null and closed_at is null;
  if found then
    insert into aiba_access.log (company_id, action) values (p_company, 'closed');
  end if;
  if p_forget then
    delete from aiba_access.company where company_id = p_company;
    if found then
      insert into aiba_access.log (company_id, action) values (p_company, 'forgotten');
    end if;
  end if;
end $$;

revoke execute on all functions in schema aiba_access from public;
grant usage on schema aiba_access to aiba_tally_reader_prod;
grant execute on function aiba_access.open_companies() to aiba_tally_reader_prod;

create role aiba_company_access login noinherit nocreatedb nocreaterole nobypassrls connection limit 3;
alter role aiba_company_access set statement_timeout = '5s';
alter role aiba_company_access set idle_in_transaction_session_timeout = '30s';
grant usage on schema aiba_access to aiba_company_access;
grant execute on function aiba_access.find(text), aiba_access.verify(uuid, timestamptz), aiba_access.open(uuid),
  aiba_access.close(uuid, boolean) to aiba_company_access;
commit;

-- Shows what else the new login could run: Postgres lets every login run a function unless that was taken away. Each row
-- must be harmless for a login that is nobody in the sync app (no signed-in user). Send the list to the project before
-- setting the password.
select n.nspname as "schema", p.proname as "function", pg_get_function_identity_arguments(p.oid) as "arguments"
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where p.prosecdef and n.nspname not in ('aiba_access', 'pg_catalog', 'information_schema')
   and has_schema_privilege('aiba_company_access', n.oid, 'USAGE') and has_function_privilege('aiba_company_access', p.oid, 'EXECUTE')
 order by 1, 2, 3;
