-- M1 metrics control (04a): role, definitions, certification, runs, values, gates, read functions.
-- Applies after step 3's M8-M12. Reads its published answer only through app.area_status() (03 spec, Contract for 04).
do $$ begin if not exists (select from pg_roles where rolname = 'metrics_job') then
  create role metrics_job nologin noinherit; end if; end $$;
grant metrics_job to postgres;
grant usage on schema app, metrics, cdm to metrics_job;

-- Read access to step 3's records (03 spec, Proposed architecture changes item 3). No write grant on cdm or app.
do $$ declare t text; begin
  foreach t in array array['cdm.ledger','cdm.voucher','cdm.voucher_line','cdm.bill','cdm.bill_allocation','cdm.item',
      'cdm.stock_movement','app.source_link','app.replica_state','app.mapping_state','app.area_result'] loop
    execute format('grant select on %s to metrics_job', t);
    execute format('create policy metrics_job_read on %s for select to metrics_job using (true)', t);
  end loop; end $$;
grant select on cdm.party, cdm.cash_account to metrics_job;
grant execute on function app.area_status(uuid, timestamptz), app.consent_open(uuid), app.cdm_mapping_version(),
  cdm.item_valuation(uuid, date) to metrics_job;

-- Only a sample business may show provisional metrics. authenticated and anon hold no write grant on app.business.
-- service_role held a table-wide one (01a), so it is narrowed to every column except is_sample (AC-10).
alter table app.business add column is_sample boolean not null default false;
revoke insert, update on app.business from service_role;
grant insert (id, name, sector, business_type, state_code, created_at, updated_at),
      update (id, name, sector, business_type, state_code, created_at, updated_at) on app.business to service_role;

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
  -- Step 3 deletes this row when consent is withdrawn or the company is unlinked; runs, values and gates go with it.
  link_id uuid not null references app.mapping_state(link_id) on delete cascade,
  mapping_run_id bigint not null, source_as_of timestamptz not null, as_of_date date not null,
  status text not null check (status in ('ok','failed','superseded')),
  error_sqlstate text check (error_sqlstate ~ '^[0-9A-Z]{5}$'),
  started_at timestamptz not null, finished_at timestamptz not null default clock_timestamp());
create index metric_run_latest_idx on metrics.metric_run (link_id, id desc);

-- One row per business, metric, date and subject; a re-run rewrites only rows that changed.
create table metrics.metric_snapshot (
  business_id uuid not null references app.business(id) on delete cascade,
  code text not null, version int not null, as_of_date date not null,
  subject_kind text not null default 'business' check (subject_kind in ('business','party','ledger','item','bucket')),
  subject_id text not null default '',
  value numeric,                                   -- null = cannot be calculated (see inputs.reason)
  comparison_value numeric,
  comparison_basis text not null default 'none' check (comparison_basis in ('last_year','prev_3m','none')),
  check ((comparison_basis = 'none') = (comparison_value is null)),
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
grant select on app.business to metrics_job;

-- The last good calculation for the active link, and whether it still matches what step 3 has published.
-- Current = same mapping run and same IST date (the Tally sync time can move without a new mapping run).
create function metrics.current_run(p_business_id uuid)
returns table (run_id bigint, as_of_date date, is_current boolean)
language sql stable security definer set search_path = '' as $$
  select r.id, r.as_of_date,
         r.mapping_run_id is not distinct from m.published_run_id
           and r.as_of_date is not distinct from (m.mapped_as_of at time zone 'Asia/Kolkata')::date
    from app.source_link l
    join app.mapping_state m on m.link_id = l.id
    join lateral (select x.* from metrics.metric_run x where x.link_id = l.id and x.status = 'ok' order by x.id desc limit 1) r on true
   where l.business_id = p_business_id and l.source_system = 'tally' and l.unlinked_at is null
   order by l.linked_at desc, l.id limit 1 $$;
revoke execute on function metrics.current_run(uuid) from public, anon, authenticated, service_role;
grant execute on function metrics.current_run(uuid) to metrics_job;

-- The only place that decides whether a figure may be shown. Internal: 05-07 read figures through it.
create function metrics.metric_answer(p_business_id uuid)
returns table (code text, version int, label text, unit text, status text, reason text,
               certification text, value numeric, comparison_value numeric, comparison_basis text, as_of_date date, source_as_of timestamptz)
language sql stable security definer set search_path = '' as $$
  with b as (select z.id, z.is_sample from app.business z where z.id = p_business_id),
  a as materialized (select s.* from app.area_status(p_business_id) s),
  r as materialized (select c.* from metrics.current_run(p_business_id) c),
  j as (
    select d.code, d.version, d.label, d.unit, s.code is not null as stored, s.value, s.comparison_value, s.comparison_basis, r.as_of_date, r.is_current, b.is_sample,
      (select max(c.level) from metrics.metric_certification c
        where c.code = d.code and c.version = d.version and c.revoked_on is null) as cert,
      bad.status as area_status, bad.reason as area_reason,
      (select min(a.as_of) from a) as src_as_of,
      (select g.gate || '_' || coalesce(q.reason, 'not_checked') from unnest(d.gates) g(gate)
        left join metrics.data_gate_status q on q.business_id = b.id and q.gate = g.gate
        where q.state is null or q.state not in ('pass','partial') order by g.gate limit 1) as gate_reason
    from b cross join metrics.metric_definition d left join r on true
    left join metrics.metric_snapshot s on s.business_id = b.id and s.code = d.code and s.version = d.version
      and s.as_of_date = r.as_of_date and s.subject_kind = 'business'
    left join lateral (   -- the worst area this metric needs; an area step 3 does not know counts as not usable.
      -- Ranks 1-8 (link, consent, trust, age) concern the whole business, so they also stop metrics with no area.
      select z.status, z.reason from (
        select coalesce(x.status, 'being_checked') as status, coalesce(x.reason, 'unknown_area') as reason, coalesce(x.reason_rank, 99) as rank
          from unnest(d.areas) n left join a x on x.area = n where x.status is distinct from 'usable'
        union all
        select a.status, a.reason, a.reason_rank from a where a.reason_rank <= 8) z
       order by z.rank limit 1) bad on true
    where d.is_current),
  k as (select j.*, case
      when j.cert is null or (j.cert = 'provisional' and not j.is_sample) then 'not_certified'
      when j.area_status is not null then j.area_status
      when j.is_current is not true or not j.stored then 'pending'   -- also a new version not calculated yet
      when j.gate_reason is not null then 'off'
      when j.value is null then 'no_value'
      else 'ok' end as st from j)
  select k.code, k.version, k.label, k.unit, k.st,
    case when k.st in ('being_checked','no_data') then k.area_reason when k.st = 'off' then k.gate_reason end,
    k.cert::text, case when k.st = 'ok' then k.value end,
    case when k.st = 'ok' then k.comparison_value end, case when k.st = 'ok' then k.comparison_basis end,
    case when k.st = 'ok' then k.as_of_date end, case when k.st = 'ok' then k.src_as_of end
  from k $$;
revoke execute on function metrics.metric_answer(uuid) from public, anon, authenticated, service_role;
grant execute on function metrics.metric_answer(uuid) to metrics_job;

-- App-facing. Owner and accountant only; anyone else gets no rows.
create function metrics.business_metrics(p_business_id uuid, p_codes text[] default null)
returns table (code text, version int, label text, unit text, status text, reason text,
               certification text, value numeric, comparison_value numeric, comparison_basis text, as_of_date date, source_as_of timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.* from metrics.metric_answer(p_business_id) m
  where (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]))
    and (p_codes is null or m.code = any(p_codes))
  order by m.code $$;
revoke execute on function metrics.business_metrics(uuid, text[]) from public, anon, service_role;
grant execute on function metrics.business_metrics(uuid, text[]) to authenticated;

-- No rows without a link and open consent. is_current = false while a newer mapping run is not yet calculated.
create function metrics.data_checks(p_business_id uuid)
returns table (gate text, state text, reason text, measures jsonb, as_of_date date, is_current boolean)
language sql stable security definer set search_path = '' as $$
  select g.gate::text, g.state::text, g.reason, g.measures, c.as_of_date, c.is_current
    from metrics.data_gate_status g cross join metrics.current_run(p_business_id) c
   where g.business_id = p_business_id
     and (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]))
     and (select app.consent_open(p_business_id))
   order by g.gate $$;
revoke execute on function metrics.data_checks(uuid) from public, anon, service_role;
grant execute on function metrics.data_checks(uuid) to authenticated;

-- Rollback: supabase/rollbacks/20261225000100_metrics_control.down.sql, after the later metrics rollbacks.
