-- 02 plan step 7 (M7): metrics.today_header returns the replica's real freshness.
-- AC-7  `today_header` keeps its exact signature and returns `as_of` = min `trusted_as_of` over ACTIVE links
--       (null if none) and `freshness_status`, by precedence:
--         not_synced    no active link · no state · never trusted and not being checked · no known Tally sync
--                       time (trusted_as_of null)
--         being_checked latest attempt `untrusted` or `disconnected` (beats stale and fresh)
--         stale         last trusted pull MORE than 20 minutes ago (exactly 20 min is still fresh)
--         fresh         otherwise, whatever the age of `as_of` (M-2: an old Tally sync alone is not stale)
--       Cases: one per precedence step, the 20-minute edge (both sides, 1 µs apart), a `failed` latest attempt
--       (keeps the last trusted copy, so fresh/stale by age), an inactive link that is ignored, and 2 active
--       links (min `as_of`; the worst link decides). The 01a fixture with no link stays `NULL|not_synced`
--       (also pinned, unchanged, by 03_today_header_test).
-- Rows: links and states are inserted in this rolled-back transaction (spec M-3; never in the seed), on the
-- fixture businesses b…01 Nexa (owner a…01, accountant a…03) and b…02 Other Traders (owner a…02). The 2-link
-- cases drop the R1 index `app.source_link_business_active_r1` inside the transaction (spec FR-5: "dropping
-- it allows more"); the rollback restores it. No source stub: this file never touches src_tally or dblink.
-- Time: `now()` is the transaction start, the same value today_header's `now()` sees, so the 20-minute edge
-- is exact without sleeps or clocks.
-- Hosted dev (`app.test_target = 'hosted'`): signature only; no tenancy rows are written there.
-- Helpers return the first value as text or 'ERROR <sqlstate>', so a missing object fails its own assertion.
-- Links: d7…01 Nexa → stub company A, d7…02 Nexa → C (2nd active link), d7…03 Nexa → X (inactive).
begin;
select plan(37);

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

-- Runs a statement that returns no row; 'ok' or 'ERROR <sqlstate>'.
create function pg_temp.x(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- One business's header row as the given member sees it: '<as_of in UTC or NULL>|<freshness_status>'.
create function pg_temp.hdr(p_uid uuid, p_business uuid) returns text language sql as $$
  select pg_temp.as_user(p_uid, format($f$
    select string_agg(coalesce(to_char(as_of at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), 'NULL')
                      || '|' || freshness_status, ';')
      from metrics.today_header(%L::uuid)$f$, p_business)) $$;

create function pg_temp.nexa() returns text language sql as $$
  select pg_temp.hdr('a0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001') $$;

-- Replaces one link's replica_state row (as postgres, the job's stand-in). Returns 'ok' or 'ERROR <sqlstate>'.
create function pg_temp.state(p_link uuid, p_status text, p_last_trusted timestamptz, p_as_of timestamptz)
returns text language sql as $$
  select pg_temp.x(format($f$
    delete from app.replica_state where link_id = %1$L;
    insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status,
                                   source_last_sync_at, last_trusted_at, trusted_as_of)
    select l.id, l.business_id, 1, now(), %2$L::app.replica_status, %4$L::timestamptz, %3$L::timestamptz,
           %4$L::timestamptz
      from app.source_link l where l.id = %1$L$f$, p_link, p_status, p_last_trusted, p_as_of)) $$;

-- ============================================================================================================
-- AC-7: signature unchanged (runs on hosted too)
-- ============================================================================================================
select is(pg_get_function_result(to_regprocedure('metrics.today_header(uuid)')),
  'TABLE(business_id uuid, business_name text, sector text, role text, as_of timestamp with time zone, freshness_status text)',
  'today_header keeps its exact return shape');
select is((select array_agg(a.grantee::regrole::text order by a.grantee::regrole::text)
             from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = to_regprocedure('metrics.today_header(uuid)')
              and a.privilege_type = 'EXECUTE' and a.grantee <> p.proowner),
  array['authenticated'], 'today_header EXECUTE is still authenticated only (grants kept by create or replace)');

-- ============================================================================================================
-- not_synced: no active link, no state, never trusted
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 4)
  else collect_tap(
    is(pg_temp.nexa(), 'NULL|not_synced', 'no link: NULL|not_synced (01a fixture unchanged)'),
    is(pg_temp.x($$insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
         ('d7000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001', 'tally',
          '5c000000-0000-4000-8000-000000000001', 'electronics')$$), 'ok', 'setup: Nexa linked to company A'),
    is(pg_temp.nexa(), 'NULL|not_synced', 'active link without a replica_state row: NULL|not_synced'),
    is(pg_temp.state('d7000000-0000-4000-8000-000000000001', 'failed', null, null), 'ok',
       'setup: first attempt failed, never trusted')
  ) end;

select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 1)
  else is(pg_temp.nexa(), 'NULL|not_synced', 'never trusted, latest attempt failed: NULL|not_synced') end;

-- ============================================================================================================
-- being_checked: latest attempt untrusted or disconnected (before any trusted pull, and over fresh/stale)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 12)
  else collect_tap(
    is(pg_temp.state('d7000000-0000-4000-8000-000000000001', 'untrusted', null, null), 'ok', 'setup: never trusted, untrusted'),
    is(pg_temp.nexa(), 'NULL|being_checked', 'never trusted, latest attempt untrusted: NULL|being_checked'),
    is(pg_temp.state('d7000000-0000-4000-8000-000000000001', 'disconnected', null, null), 'ok', 'setup: never trusted, disconnected'),
    is(pg_temp.nexa(), 'NULL|being_checked', 'never trusted, latest attempt disconnected: NULL|being_checked'),
    is(pg_temp.state('d7000000-0000-4000-8000-000000000001', 'untrusted', now() - interval '1 minute',
         '2026-12-21 15:30:00+00'), 'ok', 'setup: trusted 1 min ago, then untrusted'),
    is(pg_temp.nexa(), '2026-12-21 15:30:00.000000|being_checked',
       'untrusted beats fresh: as_of = last trusted_as_of, status being_checked'),
    is(pg_temp.state('d7000000-0000-4000-8000-000000000001', 'disconnected', now() - interval '2 hours',
         '2026-12-21 15:30:00+00'), 'ok', 'setup: trusted 2 h ago, then disconnected'),
    is(pg_temp.nexa(), '2026-12-21 15:30:00.000000|being_checked', 'disconnected beats stale: being_checked'),
    -- Members of the business see the same status; other businesses are untouched.
    is(pg_temp.hdr('a0000000-0000-4000-8000-000000000003', 'b0000000-0000-4000-8000-000000000001'),
       '2026-12-21 15:30:00.000000|being_checked', 'the accountant (multi) sees the same Nexa status'),
    is(pg_temp.hdr('a0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000002'),
       'NULL|not_synced', 'Other Traders (no link) stays NULL|not_synced'),
    is(pg_temp.hdr('a0000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000001'),
       NULL, 'a non-member still gets no Nexa row'),
    is(pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now() - interval '5 minutes',
         '2026-12-21 15:30:00+00'), 'ok', 'setup: trusted 5 min ago')
  ) end;

-- ============================================================================================================
-- fresh / stale, incl. the 20-minute edge, M-2 and a failed latest attempt
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 7)
  else collect_tap(
    is(pg_temp.nexa(), '2026-12-21 15:30:00.000000|fresh', 'trusted 5 min ago: as_of = trusted_as_of, fresh'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now() - interval '1 minute',
         '2026-10-01 03:30:00+00') || pg_temp.nexa()),
       'ok2026-10-01 03:30:00.000000|fresh', 'M-2: an old Tally sync (as_of months ago) with a recent pull is fresh'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now() - interval '20 minutes',
         '2026-12-21 15:30:00+00') || pg_temp.nexa()),
       'ok2026-12-21 15:30:00.000000|fresh', '20-minute edge: last trusted pull exactly 20 min ago is still fresh'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now() - interval '20 minutes 0.000001 seconds',
         '2026-12-21 15:30:00+00') || pg_temp.nexa()),
       'ok2026-12-21 15:30:00.000000|stale', '20-minute edge: 20 min + 1 µs ago is stale'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'failed', now() - interval '5 minutes',
         '2026-12-21 15:30:00+00') || pg_temp.nexa()),
       'ok2026-12-21 15:30:00.000000|fresh', 'latest attempt failed, last trusted pull 5 min ago: fresh (copy kept)'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'failed', now() - interval '2 hours',
         '2026-12-21 15:30:00+00') || pg_temp.nexa()),
       'ok2026-12-21 15:30:00.000000|stale', 'latest attempt failed, last trusted pull 2 h ago: stale'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now() - interval '1 minute', null)
         || pg_temp.nexa()),
       'okNULL|not_synced', 'trusted but no known Tally sync time (trusted_as_of null): NULL|not_synced')
  ) end;

-- ============================================================================================================
-- Links: an inactive link is ignored; 2 active links give min(as_of) and the worst status
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 3)
  else collect_tap(
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now() - interval '2 minutes',
          '2026-12-21 15:30:00+00')
        || pg_temp.x($$insert into app.source_link (id, business_id, source_system, source_company_id, sector,
             linked_at, unlinked_at) values ('d7000000-0000-4000-8000-000000000003',
             'b0000000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000004',
             'electronics', now() - interval '30 days', now() - interval '1 day')$$)
        || pg_temp.state('d7000000-0000-4000-8000-000000000003', 'untrusted', now() - interval '3 days',
          '2026-09-01 03:30:00+00')),
       'okokok', 'setup: A trusted 2 min ago; an unlinked link (X) whose last state is untrusted and older'),
    is(pg_temp.nexa(), '2026-12-21 15:30:00.000000|fresh',
       'the unlinked link is ignored: as_of and status come from the active link only'),
    is(pg_temp.x($$insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
         ('d7000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000001', 'tally',
          '5c000000-0000-4000-8000-000000000003', 'electronics')$$),
       'ERROR 23505', 'R1: a second active Tally link for the same business is refused (index source_link_business_active_r1)')
  ) end;

-- Own statement: DROP INDEX fails with 55006 while the same statement has app.source_link open.
select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 1)
  else is(pg_temp.x('drop index app.source_link_business_active_r1'), 'ok',
          'setup: R1 index dropped inside this rolled-back transaction (FR-5: dropping it allows more links)') end;

select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 5)
  else collect_tap(
    is((select pg_temp.x($$insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
             ('d7000000-0000-4000-8000-000000000002', 'b0000000-0000-4000-8000-000000000001', 'tally',
              '5c000000-0000-4000-8000-000000000003', 'electronics')$$)
        || pg_temp.state('d7000000-0000-4000-8000-000000000002', 'trusted', now() - interval '3 minutes',
             '2026-12-20 15:30:00+00')
        || pg_temp.q($$select count(*)::text from app.source_link
             where business_id = 'b0000000-0000-4000-8000-000000000001' and unlinked_at is null$$)),
       'okok2', 'setup: Nexa has 2 active links (A, C), both trusted'),
    is(pg_temp.nexa(), '2026-12-20 15:30:00.000000|fresh', '2 active links, both fresh: as_of = the older (min) trusted_as_of'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000002', 'trusted', now() - interval '25 minutes',
         '2026-12-20 15:30:00+00') || pg_temp.nexa()),
       'ok2026-12-20 15:30:00.000000|stale', '2 active links, one last trusted 25 min ago: stale'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000002', 'untrusted', now() - interval '3 minutes',
         '2026-12-20 15:30:00+00') || pg_temp.nexa()),
       'ok2026-12-20 15:30:00.000000|being_checked', '2 active links, one untrusted: being_checked'),
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'failed', null, null)
        || pg_temp.state('d7000000-0000-4000-8000-000000000002', 'failed', null, null) || pg_temp.nexa()),
       'okokNULL|not_synced', '2 active links, both never trusted: NULL|not_synced')
  ) end;

select case when pg_temp.hosted() then skip('hosted: structure only (no tenancy rows)', 2)
  else collect_tap(
    is((select pg_temp.state('d7000000-0000-4000-8000-000000000001', 'trusted', now(), '2026-12-21 15:30:00+00')
        || pg_temp.state('d7000000-0000-4000-8000-000000000002', 'trusted', now(), '2026-12-21 15:30:00+00')
        || pg_temp.nexa()),
       'okok2026-12-21 15:30:00.000000|fresh', 'setup check: both links trusted now: fresh'),
    is((select pg_temp.x($$update app.source_link set unlinked_at = now()
          where business_id = 'b0000000-0000-4000-8000-000000000001'$$) || pg_temp.nexa()),
       'okNULL|not_synced', 'every link unlinked (states left behind): NULL|not_synced')
  ) end;

select * from finish();
rollback;
