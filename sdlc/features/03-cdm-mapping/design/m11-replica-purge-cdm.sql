-- M11 (03a) `…_replica_purge_cdm.sql`: src_tally.purge and src_tally.maintain also delete the cdm rows of a purged or
-- unlinked link, in the same transaction that deletes its landing copy (spec §Consent and unlink). `create or replace`
-- by postgres (a member of replica_writer) keeps owner replica_writer and the existing EXECUTE grants [Certain].
-- Changes against 02 M6 are marked `-- 03:`. Everything else is 02's text, unchanged.
create or replace function src_tally.purge(p_run_id bigint) returns int
language plpgsql security definer set search_path = '' as $fn$
declare
  v_c record;
  v_l record;
  v_n int := 0;
begin
  for v_c in select sc.id, sc.business_id, sc.source_system from app.source_consent sc
              where sc.revoked_at is not null and sc.purged_at is null order by sc.id loop
    for v_l in select l.id, l.source_company_id from app.source_link l
                where l.business_id = v_c.business_id and l.source_system = v_c.source_system order by l.id loop
      perform cdm.purge_link(v_l.id);   -- 03: first, so a running mapping of this link finishes before the copy goes
      delete from src_tally.company c
       where c.source_company_id = v_l.source_company_id
         and not exists (select from app.source_link o where o.source_system = v_c.source_system
                           and o.source_company_id = v_l.source_company_id and o.unlinked_at is null
                           and o.business_id <> v_c.business_id);
      delete from app.replica_state s where s.link_id = v_l.id;
      insert into src_tally.replica_company_run (run_id, link_id, business_id, source_company_id, status, source_queries, finished_at)
      values (p_run_id, v_l.id, v_c.business_id, v_l.source_company_id, 'purged', 0, clock_timestamp())
      on conflict (run_id, link_id) do nothing;
    end loop;
    -- A2-18: recon holds rupee totals; statuses, times and counters stay as evidence
    update src_tally.replica_company_run c set recon = null
     where c.business_id = v_c.business_id and c.recon is not null;
    update app.source_consent sc set purged_at = clock_timestamp() where sc.id = v_c.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $fn$;

create or replace function src_tally.maintain() returns void
language plpgsql security definer set search_path = '' as $fn$
declare
  v_run bigint;
  v_err text;
  v_lt text;
begin
  insert into src_tally.replica_run (trigger, status) values ('cron', 'running') returning id into v_run;
  begin
    -- A2-17: the wait is bounded at lock_timeout 15min, only when the caller set none (0); a shorter caller value
    -- stays. Set inside this block, so a 55P03 rolls the setting back; restored right after the lock is taken.
    v_lt := current_setting('lock_timeout');
    if v_lt = '0' then
      perform set_config('lock_timeout', '15min', true);
    end if;
    -- A2-15: wait for the run lock (as run_pull's, held to commit), so no pull is in flight while revoked consents are purged
    perform pg_advisory_xact_lock(hashtextextended('aiba.src_tally.run_pull', 0));
    if v_lt = '0' then
      perform set_config('lock_timeout', v_lt, true);
    end if;
    perform src_tally.purge(v_run);
    perform cdm.purge_link(l.id) from app.source_link l where l.unlinked_at is not null;   -- 03: unlinked links lose cdm rows
    delete from src_tally.company c
     where not exists (select from app.source_link l where l.source_system = 'tally'
                         and l.source_company_id = c.source_company_id and l.unlinked_at is null);
    delete from src_tally.replica_run r where r.started_at < now() - interval '30 days';
    update src_tally.replica_run set status = 'ok', finished_at = clock_timestamp() where id = v_run;
  exception when others then
    v_err := sqlstate;
    update src_tally.replica_run set status = 'failed', error_sqlstate = v_err, finished_at = clock_timestamp() where id = v_run;
  end;
end $fn$;

-- Rollback (<M11>.down.sql): re-create both functions with 02 M6's exact text (`create or replace`, same signatures).
