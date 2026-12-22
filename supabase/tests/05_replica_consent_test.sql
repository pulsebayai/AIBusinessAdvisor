-- 02 plan step 8 (M6): consent withdrawal (purge) and pruning.
-- AC-9  Consent revoked ⇒ at the next `run_pull` (or `maintain`): no source query for that business (its link
--       gets exactly one `purged` row with source_queries 0 in that run, never a pull), all its src_tally rows
--       are gone (company and, by cascade, masters, vouchers, lines, sync_runs), its `replica_state` is
--       removed, `purged_at` is set (≥ revoked_at, < 1 day later), the header is `not_synced`; history rows
--       stay (counts only) and other businesses are untouched. The run after that records `no_consent` with
--       0 source queries and does not purge again. With no DSN configured, `run_pull()` returns
--       `not_configured` and writes nothing (AC-13), while `maintain()` still purges.
-- AC-19 `maintain()` deletes src_tally.company rows with no ACTIVE link (rows of active links stay) and runs
--       more than 30 days old (31 d deleted with their company-run rows; 29 d kept). The
--       `aiba-cron-history-prune` job's command, run on synthetic `cron.job_run_details` rows, deletes those
--       that ended more than 7 days ago (8 d deleted, 6 d kept).
-- Source stub: reset through `tally_source_admin_dsn_ci` first and last. Businesses, memberships, links and
-- consents are inserted here and rolled back (spec M-3): b9…01 → stub A, b9…02 → X, b9…03 → Y (owner a…01);
-- links d9…01/02/03.
-- A2-18 (review I-2) purge also clears `recon` (it holds rupee totals): after A's purge (run_pull) and X's
--       purge (maintain), no replica_company_run row of the revoking business has a non-null recon; their
--       statuses, counters and times stay; the other businesses' recon (X before its own revoke, Y) is
--       unchanged. Non-vacuity: before the revoke A and Y have history rows with recon.
-- Hosted dev (`app.test_target = 'hosted'`): structure only (functions exist); never run_pull, maintain,
-- Vault or the stub.
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message).
begin;
select plan(43);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.x(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(current_setting('t05.admin_dsn', true), p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.must(p text) returns text language sql immutable as $$
  select case when p is null or p ~ '^(ERROR|SETUP) ' then 'unavailable: ' || coalesce(p, 'NULL') else p end $$;

create function pg_temp.run() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) $$;

-- Rows of one company: company|masters|vouchers|ledger lines|inventory lines|sync_runs.
create function pg_temp.landed(p_company uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from src_tally.company where source_company_id = %1$L),
      (select count(*) from src_tally.master where source_company_id = %1$L),
      (select count(*) from src_tally.voucher where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_ledger_line where source_company_id = %1$L),
      (select count(*) from src_tally.voucher_inventory_line where source_company_id = %1$L),
      (select count(*) from src_tally.sync_run where source_company_id = %1$L))$f$, p_company)) $$;

-- Company-run rows of a link in the latest run that has any: '<status>|0' (no source query) or '<status>|>0', ','-joined.
create function pg_temp.latest(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($f$select string_agg(status || case when coalesce(source_queries, 0) = 0 then '|0' else '|>0' end, ',') from src_tally.replica_company_run
     where link_id = %1$L and run_id = (select max(run_id) from src_tally.replica_company_run where link_id = %1$L)$f$, p_link)) $$;

create function pg_temp.hdr(p_business uuid) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-4000-8000-000000000001',
                     'role', 'authenticated')::text, true);
  set local role authenticated;
  select coalesce(as_of::text, 'NULL') || '|' || freshness_status into r from metrics.today_header(p_business);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Local only: the stub admin DSN from Vault (never printed).
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Structure (runs on hosted too)
-- ============================================================================================================
select has_function('src_tally', 'purge', array['bigint'], 'src_tally.purge(bigint) should exist');
select has_function('src_tally', 'maintain', array[]::text[], 'src_tally.maintain() should exist');
select has_function('src_tally', 'run_pull', array['text', 'text'], 'src_tally.run_pull(text, text) should exist');

-- ============================================================================================================
-- Setup and first pull (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b9000000-0000-4000-8000-000000000001', 'Consent Test A (test)', 'electronics', 'retailer', 'KA'),
      ('b9000000-0000-4000-8000-000000000002', 'Consent Test X (test)', 'electronics', 'retailer', 'KA'),
      ('b9000000-0000-4000-8000-000000000003', 'Consent Test Y (test)', 'electronics', 'retailer', 'KA');
    insert into app.membership (business_id, user_id, role) values
      ('b9000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner'),
      ('b9000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001', 'owner');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d9000000-0000-4000-8000-000000000001', 'b9000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics'),
      ('d9000000-0000-4000-8000-000000000002', 'b9000000-0000-4000-8000-000000000002', 'tally', '5c000000-0000-4000-8000-000000000004', 'electronics'),
      ('d9000000-0000-4000-8000-000000000003', 'b9000000-0000-4000-8000-000000000003', 'tally', '5c000000-0000-4000-8000-000000000005', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version, granted_at) values
      ('b9000000-0000-4000-8000-000000000001', 'tally', 'test-v1', now() - interval '10 days'),
      ('b9000000-0000-4000-8000-000000000002', 'tally', 'test-v1', now() - interval '10 days'),
      ('b9000000-0000-4000-8000-000000000003', 'tally', 'test-v1', now() - interval '10 days')$$), 'ok',
    'setup: 3 businesses linked to stub companies A, X, Y with open consent') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || ';' || pg_temp.latest('d9000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.latest('d9000000-0000-4000-8000-000000000002') || ';' || pg_temp.latest('d9000000-0000-4000-8000-000000000003'),
          'ok;trusted|>0;trusted|>0;trusted|>0', 'first pull: A, X, Y trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else isnt(split_part(pg_temp.landed('5c000000-0000-4000-8000-000000000001'), '|', 2), '0',
            'non-vacuity: A has landed masters') end;

-- ============================================================================================================
-- AC-19: company rows with no active link are deleted by maintain(); active links' rows stay
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd9000000-0000-4000-8000-000000000003'$$), 'ok',
          'setup: Y''s link unlinked') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000005'), '1|4|2|4|1|0', 'non-vacuity: Y''s rows still there before maintain') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.x('select src_tally.maintain()'), 'ok', 'maintain() runs') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000005'), '0|0|0|0|0|0', 'AC-19: unlinked company Y''s rows deleted') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000001') || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000004'),
          pg_temp.must(pg_temp.src($$select concat_ws('|', 1,
             (select count(*) from public.tally_masters where company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.tally_vouchers where company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.tally_voucher_ledger_entries e join public.tally_vouchers v on v.id = e.voucher_id
               where v.company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.tally_voucher_inventory_entries e join public.tally_vouchers v on v.id = e.voucher_id
               where v.company_id = '5c000000-0000-4000-8000-000000000001'),
             (select count(*) from public.sync_runs where company_id = '5c000000-0000-4000-8000-000000000001'
               and finished_at > now() - interval '30 days'))$$)) || ';1|4|2|4|1|0',
          'AC-19: rows of actively linked companies A and X stay') end;

-- ============================================================================================================
-- AC-9 via run_pull: revoke A's consent
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.history', coalesce(pg_temp.q($q$select count(*)::text || '|' || sum(masters_upserted)
      from src_tally.replica_company_run where link_id = 'd9000000-0000-4000-8000-000000000001' and status = 'trusted'$q$), 'NULL'), true);
    perform set_config('t05.x', pg_temp.landed('5c000000-0000-4000-8000-000000000004'), true);
    perform set_config('t05.maxrun', coalesce(pg_temp.q('select max(id)::text from src_tally.replica_run'), '0'), true);
    perform set_config('t05.a_evidence', coalesce(pg_temp.q($q$select string_agg(concat_ws('/', run_id, status, masters_upserted,
        masters_deleted, vouchers_upserted, vouchers_deleted, source_queries, finished_at), ',' order by run_id)
      from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000001'$q$), 'NULL'), true);
    perform set_config('t05.x_recon', coalesce(pg_temp.q($q$select md5(string_agg(coalesce(recon::text, 'NULL'), ',' order by run_id))
      from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000002'$q$), 'NULL'), true);
    perform set_config('t05.y_recon', coalesce(pg_temp.q($q$select md5(string_agg(coalesce(recon::text, 'NULL'), ',' order by run_id))
      from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000003'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|',
            (select count(*) > 0 from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000001' and recon is not null),
            (select count(*) > 0 from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000003' and recon is not null))$$),
          't|t', 'non-vacuity A2-18: before the revoke A''s and Y''s history rows carry recon') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_consent set revoked_at = now(), revoked_by = 'a0000000-0000-4000-8000-000000000001'
                      where business_id = 'b9000000-0000-4000-8000-000000000001'$$), 'ok', 'setup: A''s business revokes consent') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.hdr('b9000000-0000-4000-8000-000000000001') ~ '\|fresh$', true,
          'non-vacuity: before the next run the header still shows fresh') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run(), 'ok', 'next run_pull after the revoke: ok') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.latest('d9000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.q($$select (max(run_id) = (select max(id) from src_tally.replica_run))::text from src_tally.replica_company_run
                         where link_id = 'd9000000-0000-4000-8000-000000000001'$$),
          'purged|0;true', 'AC-9: exactly one purged row for A''s link in this run, 0 source queries (no pull)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000001'), '0|0|0|0|0|0', 'AC-9: all of A''s src_tally rows are gone') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text from app.replica_state where business_id = 'b9000000-0000-4000-8000-000000000001'$$), '0',
          'AC-9: replica_state of A''s business removed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select concat_ws('|', purged_at is not null, purged_at >= revoked_at, purged_at < revoked_at + interval '1 day')
                       from app.source_consent where business_id = 'b9000000-0000-4000-8000-000000000001'$$),
          't|t|t', 'AC-9: purged_at set, after the revoke and within 1 day') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.hdr('b9000000-0000-4000-8000-000000000001'), 'NULL|not_synced', 'AC-9: header not_synced') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text || '|' || sum(masters_upserted) from src_tally.replica_company_run
                       where link_id = 'd9000000-0000-4000-8000-000000000001' and status = 'trusted'$$),
          pg_temp.must(current_setting('t05.history', true)), 'AC-9: history rows of the earlier pulls stay (counts only)') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q($$select count(*)::text from src_tally.replica_company_run
                       where business_id = 'b9000000-0000-4000-8000-000000000001' and recon is not null$$),
          '0', 'A2-18: after the purge (run_pull) no history row of A''s business keeps a recon') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q(format($f$select string_agg(concat_ws('/', run_id, status, masters_upserted, masters_deleted, vouchers_upserted,
            vouchers_deleted, source_queries, finished_at), ',' order by run_id)
            from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000001' and run_id <= %s$f$,
            current_setting('t05.maxrun', true)::bigint)),
          pg_temp.must(current_setting('t05.a_evidence', true)),
          'A2-18: A''s earlier history rows keep their status, counters, source queries and finish times') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q(format($f$select md5(string_agg(coalesce(recon::text, 'NULL'), ',' order by run_id))
            from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000002' and run_id <= %s$f$,
            current_setting('t05.maxrun', true)::bigint)) || '|'
          || pg_temp.q($$select md5(string_agg(coalesce(recon::text, 'NULL'), ',' order by run_id))
            from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000003'$$),
          pg_temp.must(current_setting('t05.x_recon', true)) || '|' || pg_temp.must(current_setting('t05.y_recon', true)),
          'A2-18: the other businesses'' recon (X, Y) is untouched by A''s purge') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.latest('d9000000-0000-4000-8000-000000000002') || ';' || pg_temp.landed('5c000000-0000-4000-8000-000000000004'),
          'trusted|>0;' || pg_temp.must(current_setting('t05.x', true)), 'AC-9: X (consent open) still pulled and untouched') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.purged_at', coalesce(pg_temp.q($q$select purged_at::text from app.source_consent
      where business_id = 'b9000000-0000-4000-8000-000000000001'$q$), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.run() || ';' || pg_temp.latest('d9000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.landed('5c000000-0000-4000-8000-000000000001') || ';'
          || pg_temp.q($$select purged_at::text from app.source_consent where business_id = 'b9000000-0000-4000-8000-000000000001'$$),
          'ok;no_consent|0;0|0|0|0|0|0;' || pg_temp.must(current_setting('t05.purged_at', true)),
          'AC-9: the run after: no_consent with 0 source queries, nothing landed, not purged again') end;

-- ============================================================================================================
-- AC-9 via maintain() with no DSN configured (AC-13: run_pull() writes nothing then)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: the dev secret may exist', 1)
  else is(pg_temp.q($$select count(*)::text from vault.secrets where name = 'tally_source_dsn'$$), '0',
          'precondition: no Vault secret tally_source_dsn on the local stack') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$update app.source_consent set revoked_at = now() where business_id = 'b9000000-0000-4000-8000-000000000002'$$), 'ok',
          'setup: X''s business revokes consent') end;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t05.runs', coalesce(pg_temp.q('select count(*)::text from src_tally.replica_run'), 'NULL'), true);
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.q('select src_tally.run_pull()') || ';' || pg_temp.q('select count(*)::text from src_tally.replica_run') || ';'
          || pg_temp.landed('5c000000-0000-4000-8000-000000000004'),
          'not_configured;' || pg_temp.must(current_setting('t05.runs', true)) || ';' || pg_temp.must(current_setting('t05.x', true)),
          'AC-13: run_pull() without a DSN returns not_configured, records no run and purges nothing') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.x('select src_tally.maintain()'), 'ok', 'maintain() with no DSN configured runs') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.landed('5c000000-0000-4000-8000-000000000004') || ';'
          || pg_temp.q($$select count(*)::text from app.replica_state where business_id = 'b9000000-0000-4000-8000-000000000002'$$) || ';'
          || pg_temp.q($$select (purged_at is not null)::text from app.source_consent where business_id = 'b9000000-0000-4000-8000-000000000002'$$),
          '0|0|0|0|0|0;0;true', 'AC-9: maintain() purged X: rows gone, state removed, purged_at set') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select count(*)::text || '|' || count(*) filter (where recon is not null)
                       from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000002'
                        and status not in ('purged')$$) ~ '^[1-9][0-9]*\|0$', true,
          'A2-18: after the purge (maintain) X''s history rows remain and none keeps a recon') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select md5(string_agg(coalesce(recon::text, 'NULL'), ',' order by run_id))
            from src_tally.replica_company_run where business_id = 'b9000000-0000-4000-8000-000000000003'$$),
          pg_temp.must(current_setting('t05.y_recon', true)), 'A2-18: Y''s recon is untouched by X''s purge') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select string_agg(c.status, ',') from src_tally.replica_company_run c join src_tally.replica_run r on r.id = c.run_id
                       where c.link_id = 'd9000000-0000-4000-8000-000000000002'
                         and c.run_id = (select max(run_id) from src_tally.replica_company_run where link_id = 'd9000000-0000-4000-8000-000000000002')$$),
          'purged', 'AC-9: maintain() recorded a purged row for X''s link (in a recorded run)') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.hdr('b9000000-0000-4000-8000-000000000002'), 'NULL|not_synced', 'AC-9: X''s header not_synced') end;

-- ============================================================================================================
-- AC-19: runs older than 30 days are deleted
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no run history is written', 1)
  else is(pg_temp.x($$
    with r as (insert into src_tally.replica_run (trigger, started_at, finished_at, status) values
        ('test', now() - interval '31 days', now() - interval '31 days' + interval '1 second', 'ok') returning id)
    insert into src_tally.replica_company_run (run_id, link_id, business_id, source_company_id, status, finished_at)
    select id, 'd9000000-0000-4000-8000-000000000002', 'b9000000-0000-4000-8000-000000000002',
           '5c000000-0000-4000-8000-000000000004', 'trusted', now() - interval '31 days' + interval '1 second' from r;
    insert into src_tally.replica_run (trigger, started_at, finished_at, status) values
        ('test', now() - interval '29 days', now() - interval '29 days' + interval '1 second', 'ok')$$), 'ok',
    'setup: one run 31 days old (with a company-run row) and one 29 days old') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.x('select src_tally.maintain()'), 'ok', 'maintain() runs again') end;
select case when pg_temp.hosted() then skip('hosted: never runs maintain', 1)
  else is(pg_temp.q($$select concat_ws('|',
            (select count(*) from src_tally.replica_run where started_at < now() - interval '30 days'),
            (select count(*) from src_tally.replica_company_run where finished_at < now() - interval '30 days'),
            (select count(*) from src_tally.replica_run where started_at between now() - interval '29 days 1 minute' and now() - interval '28 days'))$$),
          '0|0|1', 'AC-19: the 31-day run and its company-run row are deleted, the 29-day run is kept') end;

-- ============================================================================================================
-- AC-19: the cron history prune job (its exact command, on synthetic job_run_details rows)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: cron history is never written', 1)
  else is(pg_temp.x($$insert into cron.job_run_details (jobid, runid, job_pid, database, username, command, status, return_message, start_time, end_time)
    values (999905, 999905001, 0, 'postgres', 'postgres', 't05 synthetic', 'succeeded', 't05', now() - interval '8 days 1 minute', now() - interval '8 days'),
           (999905, 999905002, 0, 'postgres', 'postgres', 't05 synthetic', 'succeeded', 't05', now() - interval '6 days 1 minute', now() - interval '6 days')$$),
          'ok', 'setup: synthetic cron history 8 and 6 days old') end;
select case when pg_temp.hosted() then skip('hosted: cron history is never written', 1)
  else is(pg_temp.x(coalesce((select command from cron.job where jobname = 'aiba-cron-history-prune'), 'select missing_prune_job')), 'ok',
          'the aiba-cron-history-prune command runs') end;
select case when pg_temp.hosted() then skip('hosted: cron history is never written', 1)
  else is(pg_temp.q($$select string_agg(runid::text, ',' order by runid) from cron.job_run_details where jobid = 999905$$), '999905002',
          'AC-19: cron history older than 7 days deleted, 6 days kept') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;

select * from finish();
rollback;
