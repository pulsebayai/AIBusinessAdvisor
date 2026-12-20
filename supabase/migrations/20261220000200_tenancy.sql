-- M2 (01a): tenancy in unexposed schema app — enums, business, membership, RLS, app.is_member.
create type app.sector as enum ('electronics','liquor','edible_oil');
create type app.business_type as enum ('distributor','retailer','distributor_retailer');
create type app.member_role as enum ('owner','accountant','sales_staff');
create table app.business (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 120),
  sector app.sector not null,
  business_type app.business_type not null,
  state_code text not null check (state_code ~ '^[A-Z]{2}$'),  -- ISO 3166-2:IN suffix, e.g. KA
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());
create table app.membership (
  business_id uuid not null references app.business(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role app.member_role not null,
  created_at timestamptz not null default now(),
  primary key (business_id, user_id));
create index membership_user_id_idx on app.membership(user_id);
create function app.set_updated_at() returns trigger language plpgsql set search_path = ''
  as $$ begin new.updated_at := now(); return new; end $$;
create trigger business_set_updated_at before update on app.business
  for each row execute function app.set_updated_at();
alter table app.business enable row level security;
alter table app.membership enable row level security;
-- helper for all later RLS (cdm/metrics): definer avoids per-row policy recursion
create function app.is_member(p_business_id uuid, p_roles app.member_role[] default null)
  returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app.membership m
    where m.business_id = p_business_id and m.user_id = (select auth.uid())
      and (p_roles is null or m.role = any(p_roles))) $$;
revoke execute on function app.is_member(uuid, app.member_role[]) from public, anon;
grant execute on function app.is_member(uuid, app.member_role[]) to authenticated, service_role;
create policy membership_select_own on app.membership for select to authenticated
  using (user_id = (select auth.uid()));
create policy business_select_member on app.business for select to authenticated
  using (app.is_member(id));
grant select on app.business, app.membership to authenticated;
grant all on app.business, app.membership to service_role;
