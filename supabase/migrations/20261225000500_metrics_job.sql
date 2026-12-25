-- M4 (04a) `…_metrics_job.sql`: the job that calculates and stores every company's figures (spec §Rules, §Data model,
-- amendment A1; plan Decisions 2 and 3, §Interfaces). Order (plan §Interfaces): CREATE on metrics granted → create
-- → revoke EXECUTE from API roles → owner → CREATE revoked → EXECUTE for postgres (pg_cron) → 2 cron jobs.
-- A later migration that changes a calc_* function must also make companies due again (delete their metric_run rows),
-- because a company is recalculated only when its data, its Tally date or the set of definitions changes.

grant create on schema metrics to metrics_job;

-- Same answer as M2a's `min(date)`, but the first row of an index on (business_id, date) instead of a read of every
-- voucher: the job asks for it 3 times per date. Owner and grants are kept.
create or replace function metrics.books_start(p_link_id uuid) returns date
language sql stable security definer set search_path = '' as $$
  select v.date from cdm.voucher v
   where v.business_id = (select l.business_id from app.source_link l where l.id = p_link_id)
     and v.link_id = p_link_id and v.posts_ledgers
   order by v.date limit 1 $$;

-- One company: calculate, write only what changed, and keep nothing if the mapping moved meanwhile.
-- Returns ok | failed | superseded. Raises only when its run row cannot be written: the company was purged (23502,
-- 23503) or is being purged (55P03, 40P01).
-- force_custom_plan: a plan cached for a small company is up to 4x slower on a large one (step 3's measurement).
create function metrics.refresh_link(p_link_id uuid) returns text
language plpgsql security definer set search_path = '' set plan_cache_mode = force_custom_plan as $$
declare
  v_business uuid;
  v_map bigint;
  v_as_of timestamptz;
  v_map2 bigint;
  v_as_of2 timestamptz;
  v_d date;
  v_books date;
  v_run bigint;
  v_state text;
  v_bad bigint;
begin
  select m.business_id, m.published_run_id, m.mapped_as_of into v_business, v_map, v_as_of
    from app.mapping_state m where m.link_id = p_link_id;
  v_d := (v_as_of at time zone 'Asia/Kolkata')::date;
  insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
    values (v_business, p_link_id, v_map, v_as_of, v_d, 'ok', clock_timestamp()) returning id into v_run;
  begin
    v_books := metrics.books_start(p_link_id);

    -- One statement, so every date is calculated from one snapshot of the data.
    with kept as (            -- D and the last 13 month-ends before it that are inside the books
      select v_d as d
      union
      select x.e from (select (date_trunc('month', v_d::timestamp) - make_interval(months => n))::date - 1 as e
                         from generate_series(0, 12) n) x
       where x.e >= v_books),
    dates as (                -- plus the comparison dates inside the books: a year earlier, and the same day of each of
      select x.d, bool_or(x.is_kept) as is_kept   -- the 3 previous months (its last day if the month is shorter). The
                                                  -- 3 months are left out where a year earlier serves every figure: the
                                                  -- longest window (90 days, metrics.calc_*) is inside the books there
        from (select k.d, true as is_kept from kept k
              union all
              select (k.d - o.i)::date, false from kept k
               cross join (values (interval '1 year'), (interval '1 month'), (interval '2 months'), (interval '3 months')) o(i)
               where (k.d - o.i)::date >= v_books
                 and (o.i = interval '1 year' or (k.d - interval '1 year')::date - 89 < v_books)) x
       group by x.d),
    vals as materialized (    -- per party, ledger, item and bucket: only for D
      select t.d, t.is_kept, r.code, r.subject_kind, r.subject_id, r.value, r.inputs
        from dates t cross join lateral metrics.calc_values(p_link_id, t.d) r
       where r.subject_kind = 'business' or t.d = v_d),
    cmp as materialized (     -- values a figure may be compared with: the metric's whole window is inside the books
      select v.code, v.d, v.value from vals v
       where v.subject_kind = 'business' and v.inputs->>'reason' is distinct from 'before_books'),
    -- Comparison (AC-7): last_year when a year earlier is covered, else the average of the 3 previous months when all
    -- are, else none. A null value at a date needed gives none; there is no fall-back from last_year to prev_3m.
    figures as materialized (
      select v.d, v.code, f.version, v.subject_kind, v.subject_id, v.value, v.inputs,
             array(select a from unnest(f.areas) a order by a) as sources,
             round(c.val, case f.unit when 'inr' then 2 else 4 end) as cmp,
             case when c.val is null then 'none' when y.code is not null then 'last_year' else 'prev_3m' end as basis
        from vals v
        join metrics.metric_definition f on f.code = v.code and f.is_current
        left join cmp y on v.subject_kind = 'business' and y.code = v.code and y.d = (v.d - interval '1 year')::date
        left join cmp p1 on v.subject_kind = 'business' and p1.code = v.code and p1.d = (v.d - interval '1 month')::date
        left join cmp p2 on v.subject_kind = 'business' and p2.code = v.code and p2.d = (v.d - interval '2 months')::date
        left join cmp p3 on v.subject_kind = 'business' and p3.code = v.code and p3.d = (v.d - interval '3 months')::date
       cross join lateral (select case when y.code is not null then y.value else (p1.value + p2.value + p3.value) / 3 end as val) c
       where v.is_kept),
    gone as (
      delete from metrics.metric_snapshot s
       where s.business_id = v_business
         and not exists (select from figures r
                          where r.code = s.code and r.version = s.version and r.d = s.as_of_date
                            and r.subject_kind = s.subject_kind and r.subject_id = s.subject_id)),
    written as (              -- run_id and source_as_of keep naming the run that first produced this exact answer
      insert into metrics.metric_snapshot as s (business_id, code, version, as_of_date, subject_kind, subject_id, value,
                                                comparison_value, comparison_basis, inputs, sources, source_as_of, run_id)
        select v_business, r.code, r.version, r.d, r.subject_kind, r.subject_id, r.value, r.cmp, r.basis, r.inputs, r.sources,
               v_as_of, v_run
          from figures r
        on conflict (business_id, code, version, as_of_date, subject_kind, subject_id) do update
           set value = excluded.value, comparison_value = excluded.comparison_value,
               comparison_basis = excluded.comparison_basis, inputs = excluded.inputs, sources = excluded.sources,
               source_as_of = excluded.source_as_of, run_id = excluded.run_id
         where (s.value, s.comparison_value, s.comparison_basis, s.inputs, s.sources)
               is distinct from (excluded.value, excluded.comparison_value, excluded.comparison_basis, excluded.inputs, excluded.sources)
            or not exists (select from metrics.metric_run o where o.id = s.run_id and o.link_id = p_link_id))
    -- Complete or failed (A1): exactly one business row per current definition and kept date (more than one fails on
    -- the primary key).
    select count(*) into v_bad
      from kept k cross join metrics.metric_definition f
     where f.is_current
       and not exists (select from figures r where r.d = k.d and r.code = f.code and r.subject_kind = 'business' and r.subject_id = '');
    if v_bad > 0 then
      raise exception using errcode = 'P0001', message = 'metrics: incomplete calculation';
    end if;

    insert into metrics.data_gate_status as g (business_id, gate, state, reason, measures, run_id)
      select v_business, c.gate, c.state, c.reason, c.measures, v_run from metrics.calc_gates(p_link_id, v_d) c
      on conflict (business_id, gate) do update
         set state = excluded.state, reason = excluded.reason, measures = excluded.measures, run_id = excluded.run_id
       where (g.state, g.reason, g.measures) is distinct from (excluded.state, excluded.reason, excluded.measures)
          or not exists (select from metrics.metric_run o where o.id = g.run_id and o.link_id = p_link_id);

    -- AC-13: a mapping published meanwhile, or a sync time on another IST date, makes all of this stale. So does a
    -- problem step 3 now reports for the whole business (rank 8 or lower): the gates above would be stored as failed
    -- and stay so after it clears. Age is left out (judged at the sync time), because figures are hidden by it at read.
    select m.published_run_id, m.mapped_as_of into v_map2, v_as_of2 from app.mapping_state m where m.link_id = p_link_id;
    if v_map2 is distinct from v_map or (v_as_of2 at time zone 'Asia/Kolkata')::date is distinct from v_d
       or exists (select from app.area_status(v_business, v_as_of2) a where a.reason_rank <= 8) then
      raise exception using errcode = 'AIB41', message = 'metrics: superseded';
    end if;
  exception
    -- query_canceled is named because `others` does not include it: dev cancels a statement after 120 s.
    when query_canceled or others then
      get stacked diagnostics v_state = returned_sqlstate;   -- SQLSTATE only: messages can carry figures or names
  end;
  update metrics.metric_run r
     set status = case when v_state is null then 'ok' when v_state = 'AIB41' then 'superseded' else 'failed' end,
         error_sqlstate = case when v_state <> 'AIB41' then v_state end,
         finished_at = clock_timestamp()
   where r.id = v_run;
  return case when v_state is null then 'ok' when v_state = 'AIB41' then 'superseded' else 'failed' end;
end $$;

-- Every company that is due, one run at a time. Returns idle | ok | partial | failed | skipped; idle writes nothing.
create function metrics.run_refresh() returns text
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
declare
  v_started timestamptz := clock_timestamp();
  v_budget_ms int := coalesce(nullif(current_setting('aiba.metrics_run_budget_ms', true), '')::int, 30000);
  v_due uuid[];
  v_res text;
  v_ok int := 0;
  v_failed int := 0;
  v_gone int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('aiba.metrics.run_refresh', 0)) then
    return 'skipped';
  end if;

  -- Due: published, no current run for that mapping and date, or a current definition without its row. A failure waits
  -- 5 minutes. Not while step 3 reports a problem with the whole business (rank 8 or lower): a gate judged then could
  -- stay failed after the problem clears (plan Decision 2). Oldest run first, never-run ones before all others.
  select array_agg(x.id order by x.last_at nulls first, x.id) into v_due
    from (select l.id, r.started_at as last_at
            from app.source_link l
            join app.mapping_state m on m.link_id = l.id
            left join lateral (select q.status, q.started_at, q.finished_at from metrics.metric_run q
                                where q.link_id = l.id order by q.id desc limit 1) r on true
            left join lateral (select c.as_of_date, c.is_current from metrics.current_run(l.business_id) c) c on true
           where l.source_system = 'tally' and l.unlinked_at is null and m.published_run_id is not null
             and m.mapped_as_of is not null
             and coalesce(app.consent_open(l.business_id), false)
             and not (r.status is not distinct from 'failed' and r.finished_at > clock_timestamp() - interval '5 minutes')
             and (c.is_current is not true
                  or exists (select from metrics.metric_definition d
                              where d.is_current
                                and not exists (select from metrics.metric_snapshot s
                                                 where s.business_id = l.business_id and s.code = d.code and s.version = d.version
                                                   and s.as_of_date = c.as_of_date and s.subject_kind = 'business')))
             and not exists (select from app.area_status(l.business_id) a where a.reason_rank <= 8)) x;
  if v_due is null then
    return 'idle';
  end if;

  for i in 1 .. cardinality(v_due) loop
    -- Dev cancels a statement after 120 s and would undo every company, so none is started after 30 s; the next
    -- minute takes the rest.
    exit when clock_timestamp() - v_started >= make_interval(secs => v_budget_ms / 1000.0);
    -- Consent, link and health again, because the companies before this one took time. A purge follows a committed
    -- revoke or unlink, so this also keeps the run from waiting on one; if it still meets one, it gives up after 5 s.
    if not exists (select from app.source_link l where l.id = v_due[i] and l.unlinked_at is null
                      and coalesce(app.consent_open(l.business_id), false)
                      and not exists (select from app.area_status(l.business_id) a where a.reason_rank <= 8)) then
      v_gone := v_gone + 1;
      continue;
    end if;
    begin
      v_res := metrics.refresh_link(v_due[i]);
    exception
      when foreign_key_violation or not_null_violation or lock_not_available or deadlock_detected then
        v_res := 'gone';   -- purged, or being purged, since the list was read
    end;
    if v_res = 'ok' then
      v_ok := v_ok + 1;
    elsif v_res = 'gone' then
      v_gone := v_gone + 1;
    elsif v_res = 'failed' then
      v_failed := v_failed + 1;
      exit when (select r.error_sqlstate from metrics.metric_run r where r.link_id = v_due[i] order by r.id desc limit 1) = '57014';
    end if;
  end loop;
  return case when v_ok + v_gone = cardinality(v_due) then 'ok'
              when v_ok = 0 and v_failed > 0 then 'failed'
              else 'partial' end;
end $$;

-- Daily: runs older than 30 days, except those a value or gate still points to (the cascade would delete live
-- figures) and each company's latest good run (it is what current_run compares with the mapping).
create function metrics.maintain() returns void
language sql security definer set search_path = '' as $$
  delete from metrics.metric_run r
   where r.started_at < now() - interval '30 days'
     and not exists (select from metrics.metric_snapshot s where s.run_id = r.id)
     and not exists (select from metrics.data_gate_status g where g.run_id = r.id)
     and r.id <> coalesce((select max(o.id) from metrics.metric_run o where o.link_id = r.link_id and o.status = 'ok'), 0) $$;

revoke execute on function metrics.refresh_link(uuid), metrics.run_refresh(), metrics.maintain()
  from public, anon, authenticated, service_role;
alter function metrics.refresh_link(uuid) owner to metrics_job;
alter function metrics.run_refresh() owner to metrics_job;
alter function metrics.maintain() owner to metrics_job;
revoke create on schema metrics from metrics_job;
grant execute on function metrics.run_refresh(), metrics.maintain() to postgres;

-- maintain() and the foreign keys look runs up by run_id.
create index metric_snapshot_run_idx on metrics.metric_snapshot (run_id);
create index data_gate_status_run_idx on metrics.data_gate_status (run_id);

select cron.schedule('aiba-metrics-refresh', '* * * * *', $$select metrics.run_refresh()$$);
select cron.schedule('aiba-metrics-maintain', '47 20 * * *', $$select metrics.maintain()$$);

-- Rollback: supabase/rollbacks/20261225000500_metrics_job.down.sql, before M2b's.
