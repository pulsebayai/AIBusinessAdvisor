-- M1 metrics control (04a): role, definitions, certification, runs, values, gates, read functions.
-- DRAFT. Depends on step 3's read contract: cdm.area_answer(uuid) (assumed name; spec §Input contract).
do $$ begin if not exists (select from pg_roles where rolname = 'metrics_job') then
  create role metrics_job nologin noinherit; end if; end $$;
grant metrics_job to postgres;
grant usage on schema app, metrics, cdm to metrics_job;

-- Only a sample business may show provisional metrics. API roles hold no write grant on app.business.
alter table app.business add column is_sample boolean not null default false;

create type metrics.gate as enum ('G1','G2','G3','G4');
create type metrics.gate_state as enum ('pass','partial','fail','needs_confirmation','not_applicable');
create type metrics.cert_level as enum ('provisional','certified');

create table metrics.metric_definition (
  code text not null check (code ~ '^[a-z][a-z0-9_]{2,40}$'),
  version int not null check (version > 0),
  label text not null, unit text not null check (unit in ('inr','days','percent','count')),
  definition jsonb not null,                       -- the reviewed YAML entry, as JSON
  definition_sha text not null check (definition_sha ~ '^[0-9a-f]{64}$'),
  areas text[] not null,                           -- step 3 areas that must be usable
  gates metrics.gate[] not null default '{}',      -- gates that must be pass or partial
  is_current boolean not null default true,
  primary key (code, version));
create unique index metric_definition_one_current on metrics.metric_definition (code) where is_current;

create table metrics.metric_certification (
  code text not null, version int not null, level metrics.cert_level not null,
  approved_by_ref text not null check (approved_by_ref ~ '^[A-Z]{2,10}-[0-9]{1,4}$'),  -- a reference, never a name
  approved_on date not null, revoked_on date check (revoked_on >= approved_on),
  primary key (code, version, level),
  foreign key (code, version) references metrics.metric_definition);

create table metrics.metric_run (
  id bigint generated always as identity primary key,
  business_id uuid not null references app.business(id) on delete cascade,
  mapping_run_id bigint not null, source_as_of timestamptz not null, as_of_date date not null,
  status text not null check (status in ('ok','failed','superseded')),
  error_sqlstate text check (error_sqlstate ~ '^[0-9A-Z]{5}$'),
  started_at timestamptz not null, finished_at timestamptz not null default clock_timestamp());
create index metric_run_latest_idx on metrics.metric_run (business_id, id desc);

-- One row per business, metric, date and subject; a re-run rewrites only rows that changed.
create table metrics.metric_snapshot (
  business_id uuid not null references app.business(id) on delete cascade,
  code text not null, version int not null, as_of_date date not null,
  subject_kind text not null default 'business' check (subject_kind in ('business','party','ledger','item','bucket')),
  subject_id text not null default '',
  value numeric,                                   -- null = cannot be calculated (see inputs.reason)
  inputs jsonb not null, sources text[] not null, source_as_of timestamptz not null,
  run_id bigint not null references metrics.metric_run(id) on delete cascade,
  primary key (business_id, code, version, as_of_date, subject_kind, subject_id),
  foreign key (code, version) references metrics.metric_definition);

create table metrics.data_gate_status (
  business_id uuid not null references app.business(id) on delete cascade,
  gate metrics.gate not null, state metrics.gate_state not null,
  reason text not null check (reason ~ '^[a-z_]{2,40}$'), measures jsonb not null,
  run_id bigint not null references metrics.metric_run(id) on delete cascade,
  primary key (business_id, gate));

do $$ declare t text; begin
  foreach t in array array['metric_definition','metric_certification','metric_run','metric_snapshot','data_gate_status'] loop
    execute format('alter table metrics.%I enable row level security', t);
    execute format('revoke all on metrics.%I from public, anon, authenticated, service_role', t);
    execute format('create policy metrics_job_all on metrics.%I for all to metrics_job using (true) with check (true)', t);
  end loop; end $$;
grant select on metrics.metric_definition, metrics.metric_certification to metrics_job;
grant select, insert, update, delete on metrics.metric_run, metrics.metric_snapshot, metrics.data_gate_status to metrics_job;
create policy metrics_job_read on app.business for select to metrics_job using (true);
grant select (id, is_sample, sector) on app.business to metrics_job;

-- The only place that decides whether a figure may be shown. Internal: 05-07 read figures through it.
create function metrics.metric_answer(p_business_id uuid)
returns table (code text, version int, label text, unit text, status text, reason text,
               certification text, value numeric, as_of_date date, source_as_of timestamptz)
language sql stable security definer set search_path = '' as $$
  with b as (select id, is_sample from app.business where id = p_business_id),
  a as materialized (select * from cdm.area_answer(p_business_id)),
  r as (select * from metrics.metric_run where business_id = p_business_id and status = 'ok' order by id desc limit 1),
  j as (
    select d.code, d.version, d.label, d.unit, s.value, r.as_of_date, r.source_as_of,
      (select max(c.level) from metrics.metric_certification c
        where c.code = d.code and c.version = d.version and c.revoked_on is null) as cert,
      b.is_sample, r.id as run_id,
      (select x.reason from unnest(d.areas) n left join a x on x.area = n
        where x.usable is not true order by n limit 1) as area_reason,
      exists (select from unnest(d.areas) n left join a x on x.area = n where x.usable is not true) as area_bad,
      exists (select from a where a.mapping_run_id is distinct from r.mapping_run_id) as behind,
      (select g.gate || '_' || coalesce(q.reason, 'not_checked') from unnest(d.gates) g(gate)
        left join metrics.data_gate_status q on q.business_id = b.id and q.gate = g.gate
        where q.state is null or q.state not in ('pass','partial') order by g.gate limit 1) as gate_reason
    from b cross join metrics.metric_definition d left join r on true
    left join metrics.metric_snapshot s on s.business_id = b.id and s.code = d.code and s.version = d.version
      and s.as_of_date = r.as_of_date and s.subject_kind = 'business'
    where d.is_current),
  k as (select j.*, case
      when cert is null or (cert = 'provisional' and not is_sample) then 'not_certified'
      when run_id is null then 'pending'
      when area_bad then 'being_checked'
      when behind then 'pending'
      when gate_reason is not null then 'off'
      when value is null then 'no_value'
      else 'ok' end as st from j)
  select k.code, k.version, k.label, k.unit, k.st,
    case k.st when 'being_checked' then coalesce(k.area_reason, 'not_checked') when 'off' then k.gate_reason end,
    k.cert::text, case when k.st = 'ok' then k.value end,
    case when k.st = 'ok' then k.as_of_date end, case when k.st = 'ok' then k.source_as_of end
  from k $$;
alter function metrics.metric_answer(uuid) owner to postgres;
revoke execute on function metrics.metric_answer(uuid) from public, anon, authenticated, service_role;
grant execute on function metrics.metric_answer(uuid) to metrics_job;

-- App-facing. Owner and accountant only; anyone else gets no rows.
create function metrics.business_metrics(p_business_id uuid, p_codes text[] default null)
returns table (code text, version int, label text, unit text, status text, reason text,
               certification text, value numeric, as_of_date date, source_as_of timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.* from metrics.metric_answer(p_business_id) m
  where (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]))
    and (p_codes is null or m.code = any(p_codes))
  order by m.code $$;
revoke execute on function metrics.business_metrics(uuid, text[]) from public, anon, service_role;
grant execute on function metrics.business_metrics(uuid, text[]) to authenticated;

create function metrics.data_checks(p_business_id uuid)
returns table (gate text, state text, reason text, measures jsonb, source_as_of timestamptz)
language sql stable security definer set search_path = '' as $$
  select g.gate::text, g.state::text, g.reason, g.measures, r.source_as_of
  from metrics.data_gate_status g join metrics.metric_run r on r.id = g.run_id
  where g.business_id = p_business_id
    and (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]))
  order by g.gate $$;
revoke execute on function metrics.data_checks(uuid) from public, anon, service_role;
grant execute on function metrics.data_checks(uuid) to authenticated;
