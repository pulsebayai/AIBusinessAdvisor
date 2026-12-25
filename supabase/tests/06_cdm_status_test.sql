-- 03 cdm-mapping, plan step 5: read-time status and the 2 RPCs (AC-9, AC-17; spec §Area status, §API, design/m10).
-- No mapping runs here: replica_state, mapping_state and area_result rows are seeded in this rolled-back transaction
-- (one business + link per case), as the job and 02 would leave them.
-- AC-17 precedence (rank: reason → status; first match wins):
--   1 no_link → no_data · 2 no_consent → no_data · 3 replica_disconnected → being_checked · 4 replica_untrusted →
--   being_checked · 5 not_yet_pulled → no_data · 6 not_yet_mapped → no_data · 7 no_tally_sync → no_data ·
--   8 too_old → being_checked · 9 not_built → being_checked · 10 check_failed → being_checked · 11 ok → usable.
--   Each reason alone (one condition broken from an all-usable baseline), the other ways to reach ranks 2, 5 and 6
--   (no consent row; no replica_state row; no mapping_state row, published_run_id null, the area's row missing), the
--   two non-reasons of D1 (a failed pull after a trusted one; a late pull, 02's stale) staying usable,
--   and every pair of conditions 1-10 that can hold together (all 45 pairs except 3+4 and 7+8, which are one
--   column, and 9+10, because not_built always fails its area): the lower rank wins.
--   Condition seeds: 1 the link is unlinked (its rows stay); 2 consent revoked; 3 replica_state disconnected;
--   4 untrusted; 5 never trusted (last_trusted_at and trusted_as_of null, status failed); 6 published_version of an
--   older mapping version; 7 mapped_as_of null; 8 mapped_as_of 49 h ago; 9 stock published not_built;
--   10 bills published failed. The case's area is bills (stock when 9 is set).
-- AC-9 the 48-hour boundary, with literal times: mapped_as_of T = 2026-12-20 15:30:00Z, stock not_built (as 03a
--   publishes it): at T + 48 h every passing area is usable and stock not_built; at T + 48 h + 1 s every area is
--   being_checked, too_old; as_of = T and mapping_run_id = published_run_id on every row.
-- AC-17 RPCs, as owner a…01 (member of every case business): metrics.today_checks gives passed / partial /
--   being_checked / none, areas_checking = the areas that are not usable in the order sales, purchases,
--   party_balances, bills, cash_bank, other, stock (empty unless partial), reason = the highest-precedence reason
--   among them (null when passed), as_of = mapped_as_of; same business order as today_header; metrics.data_status
--   gives one row per area. Both give 0 rows to a non-member (nomember a…04) and to a member of other businesses;
--   anon cannot execute them (42501). app.consent_open: null for a non-member with a JWT, the consent for a member
--   and for a job role (no JWT).
-- Expected values are literals from the spec tables (the pair cases take the lower rank of the literal table).
-- Conventions: stub reset first and last and the cdm run lock at session level (plan §Steps; nothing here maps, so
-- both only keep the file isolated from a concurrent pg_cron tick). Hosted dev: signatures and EXECUTE only; every
-- seeded case skips with the reason. Helpers return the value as text or 'ERROR <sqlstate>', so a missing function
-- fails each assertion by name instead of aborting the file.
-- A1-18 (local only, last case): one app.area_status call calls app.consent_open exactly once (counting stand-in, restored).
-- Ids: business b8…NNN, link d8…NNN (company 5c80…NNN, not a stub company: nothing is pulled), NNN = case number.
begin;
select plan(99);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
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

create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.as_anon(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  set local role anon;
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.biz(p_n int) returns uuid language sql immutable as $$
  select ('b8000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
create function pg_temp.lnk(p_n int) returns uuid language sql immutable as $$
  select ('d8000000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;

-- Seeds case p_n: a business (owner a…01 a member), a link, open consent, a trusted replica_state, a published
-- mapping (version = the current one, mapped_as_of = p_as_of, run 801) and 7 passing area_result rows; then breaks
-- the conditions in p_flags (1-10, see header) and the extras: no_consent_row, no_state, no_mapping, run_null,
-- no_bills_row, stock_not_built, fail_<area>, failed_after_trust, late_pull. Inputs only; expected values are never derived from them.
create function pg_temp.seed(p_n int, p_flags int[], p_extra text[] default '{}', p_as_of timestamptz default now() - interval '1 hour')
returns text language plpgsql as $$
declare b uuid := pg_temp.biz(p_n); l uuid := pg_temp.lnk(p_n);
begin
  insert into app.business (id, name, sector, business_type, state_code)
    values (b, format('Status Case %s (test)', lpad(p_n::text, 3, '0')), 'electronics', 'retailer', 'KA');
  insert into app.membership (business_id, user_id, role) values (b, 'a0000000-0000-4000-8000-000000000001', 'owner');
  insert into app.source_link (id, business_id, source_system, source_company_id, sector, linked_at, unlinked_at)
    values (l, b, 'tally', ('5c800000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid, 'electronics',
            now() - interval '10 days', case when 1 = any (p_flags) then now() end);
  if not 'no_consent_row' = any (p_extra) then
    insert into app.source_consent (business_id, source_system, consent_text_version, granted_at, revoked_at)
      values (b, 'tally', 'test-v1', now() - interval '10 days', case when 2 = any (p_flags) then now() end);
  end if;
  if not 'no_state' = any (p_extra) then
    insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
                                   last_trusted_at, trusted_as_of)
      values (l, b, 701, now() - interval '1 minute',
              case when 3 = any (p_flags) then 'disconnected' when 4 = any (p_flags) then 'untrusted'
                   when 5 = any (p_flags) or 'failed_after_trust' = any (p_extra) then 'failed' else 'trusted' end::app.replica_status,
              p_as_of, case when 5 = any (p_flags) then null when 'late_pull' = any (p_extra) then now() - interval '2 hours'
                            else now() - interval '2 minutes' end,
              case when 5 = any (p_flags) then null else p_as_of end);
  end if;
  if not 'no_mapping' = any (p_extra) then
    insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status,
                                   src_fingerprint, published_run_id, published_version, published_at, mapped_replica_run_id, mapped_as_of)
      values (l, b, 701, 801, now() - interval '30 seconds', 'mapped', '{}'::jsonb,
              case when 'run_null' = any (p_extra) then null else 801 end,
              case when 6 = any (p_flags) then '00x.0' else app.cdm_mapping_version() end,
              now() - interval '30 seconds', 701,
              case when 7 = any (p_flags) then null when 8 = any (p_flags) then now() - interval '49 hours' else p_as_of end);
  end if;
  insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
    select l, b, a, x.passed, x.reason, x.issues, 801, now() - interval '30 seconds'
      from unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) a
     cross join lateral (select
         not ((a = 'stock' and (9 = any (p_flags) or 'stock_not_built' = any (p_extra)))
              or (a = 'bills' and 10 = any (p_flags)) or ('fail_' || a) = any (p_extra)) as passed,
         case when a = 'stock' and (9 = any (p_flags) or 'stock_not_built' = any (p_extra)) then 'not_built' end as reason,
         case when (a = 'bills' and 10 = any (p_flags)) or ('fail_' || a) = any (p_extra) then 2 else 0 end as issues) x
     where not (a = 'bills' and 'no_bills_row' = any (p_extra));
  return 'ok';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- One area of a case as postgres (the job path): '<status>|<reason>'.
create function pg_temp.st(p_n int, p_area text) returns text language sql as $$
  select pg_temp.q(format($f$select status || '|' || reason from app.area_status(%L::uuid) where area = %L$f$, pg_temp.biz(p_n), p_area)) $$;

-- today_checks of one case as owner a…01: '<checks_status>|<reason>|<areas_checking>|<as_of = mapped_as_of seed: t/f>'.
create function pg_temp.tc(p_n int) returns text language sql as $$
  select pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format($f$
    select string_agg(checks_status || '|' || coalesce(reason, 'NULL') || '|' || coalesce(areas_checking::text, 'NULL'), ';')
      from metrics.today_checks(%L::uuid)$f$, pg_temp.biz(p_n))) $$;

-- ============================================================================================================
-- Structure (also on hosted)
-- ============================================================================================================
select has_function('app', 'area_status', array['uuid', 'timestamp with time zone'], 'Function app.area_status(uuid, timestamptz) should exist');
select has_function('app', 'consent_open', array['uuid'], 'Function app.consent_open(uuid) should exist');
select has_function('metrics', 'today_checks', array['uuid'], 'Function metrics.today_checks(uuid) should exist');
select has_function('metrics', 'data_status', array['uuid'], 'Function metrics.data_status(uuid) should exist');
select is(pg_temp.q($$select string_agg(f || ':' || has_function_privilege('anon', f, 'EXECUTE')::text, ' ' order by f)
                     from unnest(array['app.area_status(uuid,timestamptz)', 'app.consent_open(uuid)', 'metrics.data_status(uuid)',
                                       'metrics.today_checks(uuid)']) f$$),
  'app.area_status(uuid,timestamptz):false app.consent_open(uuid):false metrics.data_status(uuid):false metrics.today_checks(uuid):false',
  'AC-17: anon holds no EXECUTE on area_status, consent_open, data_status or today_checks');

-- ============================================================================================================
-- Setup (local)
-- ============================================================================================================
create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text; c text := current_setting('t06s.admin_dsn', true);
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06s.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                    where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: no run lock needed', 1)
  else is(pg_temp.x($$select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0))$$), 'ok',
          'cdm run lock taken at session level') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

-- Rank table (spec §Area status), literal.
create temp table rk (rank int primary key, reason text not null, status text not null) on commit drop;
insert into rk values (1, 'no_link', 'no_data'), (2, 'no_consent', 'no_data'), (3, 'replica_disconnected', 'being_checked'),
  (4, 'replica_untrusted', 'being_checked'), (5, 'not_yet_pulled', 'no_data'), (6, 'not_yet_mapped', 'no_data'),
  (7, 'no_tally_sync', 'no_data'), (8, 'too_old', 'being_checked'), (9, 'not_built', 'being_checked'),
  (10, 'check_failed', 'being_checked'), (11, 'ok', 'usable');

-- Cases: 1-11 alone (11 = baseline), 12-16 other ways to ranks 2, 5, 6, 17-18 non-reasons (D1), then the 42 pairs from 101 on.
create temp table sc (n int primary key, flags int[] not null, extra text[] not null, area text not null,
                      expected text not null, label text not null, seeded text, got text) on commit drop;
insert into sc (n, flags, extra, area, expected, label)
select r.rank, case when r.rank = 11 then '{}'::int[] else array[r.rank] end, '{}',
       case when r.rank = 9 then 'stock' else 'bills' end, r.status || '|' || r.reason,
       format('rank %s alone: %s', r.rank, r.reason)
  from rk r;
insert into sc (n, flags, extra, area, expected, label) values
  (12, '{}', '{no_consent_row}', 'bills', 'no_data|no_consent', 'no consent row at all: no_data, no_consent'),
  (13, '{}', '{no_state}', 'bills', 'no_data|not_yet_pulled', 'no replica_state row: no_data, not_yet_pulled'),
  (14, '{}', '{no_mapping}', 'bills', 'no_data|not_yet_mapped', 'no mapping_state row: no_data, not_yet_mapped (beats no_tally_sync)'),
  (15, '{}', '{run_null}', 'bills', 'no_data|not_yet_mapped', 'published_run_id null: no_data, not_yet_mapped'),
  (16, '{}', '{no_bills_row}', 'bills', 'no_data|not_yet_mapped', 'no area_result row for the area: no_data, not_yet_mapped'),
  (17, '{}', '{failed_after_trust}', 'bills', 'usable|ok', 'D1: a failed pull after an earlier trusted one is not a reason: usable, ok'),
  (18, '{}', '{late_pull}', 'bills', 'usable|ok', 'D1: a late pull (last trusted 2 h ago, 02''s stale) is not a reason: usable, ok');
insert into sc (n, flags, extra, area, expected, label)
select 100 + row_number() over (order by a.rank, b.rank), array[a.rank, b.rank], '{}',
       case when b.rank = 9 then 'stock' else 'bills' end, a.status || '|' || a.reason,
       format('pair %s + %s: %s wins', a.reason, b.reason, a.reason)
  from rk a join rk b on b.rank > a.rank
 where a.rank <= 10 and b.rank <= 10 and (a.rank, b.rank) not in ((3, 4), (7, 8), (9, 10));

do $$ declare r record; begin
  if not pg_temp.hosted() then
    for r in select * from sc order by n loop
      update sc set seeded = pg_temp.seed(r.n, r.flags, r.extra) where n = r.n;
    end loop;
    update sc set got = pg_temp.st(n, area);
  end if;
end $$;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is((select count(*) || ' cases, ' || coalesce(string_agg(n || ' ' || seeded, ', ') filter (where seeded is distinct from 'ok'), 'all seeded')
             from sc), '60 cases, all seeded', 'setup: 60 precedence cases seeded (11 alone, 7 extra, 42 pairs)') end;

-- ============================================================================================================
-- AC-17: each reason alone, the extras, every pair (one assertion per case)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(s.got, s.expected, s.label) end
  from (select * from sc order by n) s;

-- ============================================================================================================
-- AC-9: the 48-hour boundary (literal times)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.seed(200, '{}', '{stock_not_built}', '2026-12-20 15:30:00+00'), 'ok',
          'setup: case 200, mapped_as_of 2026-12-20 15:30:00Z, stock not_built, run 801') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.q($$select string_agg(concat_ws('|', area, status, reason, reason_rank, to_char(as_of at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
                                                   mapping_run_id), E'\n')
                       from app.area_status('b8000000-0000-4000-8000-000000000200', '2026-12-22 15:30:00+00')$$),
     concat_ws(E'\n',
       'sales|usable|ok|11|2026-12-20 15:30:00|801', 'purchases|usable|ok|11|2026-12-20 15:30:00|801',
       'party_balances|usable|ok|11|2026-12-20 15:30:00|801', 'bills|usable|ok|11|2026-12-20 15:30:00|801',
       'cash_bank|usable|ok|11|2026-12-20 15:30:00|801', 'stock|being_checked|not_built|9|2026-12-20 15:30:00|801',
       'other|usable|ok|11|2026-12-20 15:30:00|801'),
     'AC-9: at t + 48 h exactly every passing area is usable (stock not_built); 7 rows in area order, as_of = t, mapping_run_id = 801') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.q($$select string_agg(concat_ws('|', area, status, reason, reason_rank, to_char(as_of at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
                                                   mapping_run_id), E'\n')
                       from app.area_status('b8000000-0000-4000-8000-000000000200', '2026-12-22 15:30:01+00')$$),
     concat_ws(E'\n',
       'sales|being_checked|too_old|8|2026-12-20 15:30:00|801', 'purchases|being_checked|too_old|8|2026-12-20 15:30:00|801',
       'party_balances|being_checked|too_old|8|2026-12-20 15:30:00|801', 'bills|being_checked|too_old|8|2026-12-20 15:30:00|801',
       'cash_bank|being_checked|too_old|8|2026-12-20 15:30:00|801', 'stock|being_checked|too_old|8|2026-12-20 15:30:00|801',
       'other|being_checked|too_old|8|2026-12-20 15:30:00|801'),
     'AC-9: at t + 48 h + 1 s every area is being_checked, too_old (beats not_built)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.q($$select count(*)::text from app.area_status('b8000000-0000-4000-8000-000000000200')
                       where status = 'being_checked' and reason = 'too_old'$$),
     '7', 'AC-9: with the default p_at (now) the 2026-12-20 snapshot is too old in all 7 areas') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.q($$select concat_ws('|', count(*), count(distinct published_at)) from app.area_status('b8000000-0000-4000-8000-000000000200')
                       where published_at = (select published_at from app.mapping_state where link_id = 'd8000000-0000-4000-8000-000000000200')$$),
     '7|1', 'area_status returns the link''s published_at on every row') end;

-- ============================================================================================================
-- AC-17: metrics.today_checks
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.seed(300, '{}'), pg_temp.seed(301, '{}', '{stock_not_built}'),
    pg_temp.seed(302, '{}', '{stock_not_built,fail_sales,fail_bills,fail_other}'),
    pg_temp.seed(303, '{}', '{stock_not_built,no_bills_row}'), pg_temp.seed(304, '{8}'),
    pg_temp.seed(305, '{2}'), pg_temp.seed(306, '{}', '{no_mapping}'),
    pg_temp.seed(307, '{}', '{fail_sales,fail_purchases,fail_party_balances,no_bills_row,fail_cash_bank,fail_other,stock_not_built}'),
    pg_temp.seed(308, '{3}'), pg_temp.seed(309, '{}', '{fail_cash_bank,fail_purchases}'),
    pg_temp.seed(310, '{}')),
  'ok ok ok ok ok ok ok ok ok ok ok', 'setup: today_checks cases 300-310') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(300), 'passed|NULL|{}', 'today_checks: all 7 usable → passed, reason null, areas_checking empty') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(301), 'partial|not_built|{stock}', 'today_checks: stock not_built only (03a base) → partial, not_built, [stock]') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(302), 'partial|not_built|{sales,bills,other,stock}',
          'today_checks: areas_checking in the fixed order (other before stock); reason = highest precedence (not_built beats check_failed)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(309), 'partial|check_failed|{purchases,cash_bank}',
          'today_checks: purchases and cash_bank failed → partial, check_failed, [purchases, cash_bank]') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(303), 'partial|not_yet_mapped|{bills,stock}',
          'today_checks: a missing bills row (not_yet_mapped, rank 6) outranks stock not_built in reason') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(304), 'being_checked|too_old|{}', 'today_checks: too old → being_checked, too_old, areas_checking empty') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(308), 'being_checked|replica_disconnected|{}', 'today_checks: disconnected copy → being_checked, replica_disconnected') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(307), 'being_checked|not_yet_mapped|{}',
          'today_checks: none usable, one no_data area and six being_checked → being_checked, reason from the no_data area (rank 6)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(305), 'none|no_consent|{}', 'today_checks: consent revoked → none (all no_data), no_consent') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.tc(306), 'none|not_yet_mapped|{}', 'today_checks: nothing published yet → none, not_yet_mapped') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select string_agg(concat_ws('|', t.business_id, t.checks_status,
                                        t.as_of = (select m.mapped_as_of from app.mapping_state m where m.link_id = 'd8000000-0000-4000-8000-000000000310')), ';')
              from metrics.today_checks('b8000000-0000-4000-8000-000000000310') t$$),
     'b8000000-0000-4000-8000-000000000310|passed|t',
     'today_checks: one row for the business, as_of = the published mapped_as_of (read by the member from mapping_state)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select coalesce(to_char(as_of, 'x'), 'NULL') from metrics.today_checks('b8000000-0000-4000-8000-000000000306')$$),
     'NULL', 'today_checks: as_of is null when nothing is published') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select (select array_agg(business_id order by o) from metrics.today_checks() with ordinality t(business_id, a, b, c, d, o))::text
                || ' = ' || (select array_agg(business_id order by o) from metrics.today_header() with ordinality h(business_id, n, s, r, a, f, o))::text$$)
          ~ '^(\{[^}]+\}) = \1$', true,
     'today_checks(null): one row per member business, in the same order as today_header') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select count(*)::text from metrics.today_checks() where business_id::text like 'b8000000-%'$$),
     (select (count(*) + 1 + 11)::text from sc), 'today_checks(null) covers every business the owner is a member of (case count + 1 + 11)') end;

-- ============================================================================================================
-- AC-17: metrics.data_status
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select string_agg(concat_ws('|', area, status, reason, to_char(as_of at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS')), E'\n' order by area)
              from metrics.data_status('b8000000-0000-4000-8000-000000000200')$$),
     concat_ws(E'\n', 'bills|being_checked|too_old|2026-12-20 15:30:00', 'cash_bank|being_checked|too_old|2026-12-20 15:30:00',
       'other|being_checked|too_old|2026-12-20 15:30:00', 'party_balances|being_checked|too_old|2026-12-20 15:30:00',
       'purchases|being_checked|too_old|2026-12-20 15:30:00', 'sales|being_checked|too_old|2026-12-20 15:30:00',
       'stock|being_checked|too_old|2026-12-20 15:30:00'),
     'data_status: one row per area for the member (case 200 at now: too_old everywhere, as_of = t)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$
            select string_agg(concat_ws('|', business_id, area, status, reason), E'\n' order by area)
              from metrics.data_status('b8000000-0000-4000-8000-000000000309')$$),
     concat_ws(E'\n', 'b8000000-0000-4000-8000-000000000309|bills|usable|ok', 'b8000000-0000-4000-8000-000000000309|cash_bank|being_checked|check_failed',
       'b8000000-0000-4000-8000-000000000309|other|usable|ok', 'b8000000-0000-4000-8000-000000000309|party_balances|usable|ok',
       'b8000000-0000-4000-8000-000000000309|purchases|being_checked|check_failed', 'b8000000-0000-4000-8000-000000000309|sales|usable|ok',
       'b8000000-0000-4000-8000-000000000309|stock|usable|ok'),
     'data_status: per-area status and reason as the member sees them (case 309)') end;

-- ============================================================================================================
-- AC-17: members only; anon cannot execute
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000004', $$
            select (select count(*) from metrics.today_checks('b8000000-0000-4000-8000-000000000300')) || '|'
                || (select count(*) from metrics.data_status('b8000000-0000-4000-8000-000000000300')) || '|'
                || (select count(*) from metrics.today_checks()) || '|' || (select count(*) from metrics.data_status()) || '|'
                || (select count(*) from app.area_status('b8000000-0000-4000-8000-000000000300'))$$),
     '0|0|0|0|0', 'AC-17: a user with no membership gets 0 rows from today_checks, data_status (by id and all) and area_status') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000002', $$
            select (select count(*) from metrics.today_checks('b8000000-0000-4000-8000-000000000300')) || '|'
                || (select count(*) from metrics.data_status('b8000000-0000-4000-8000-000000000300')) || '|'
                || (select count(*) from metrics.today_checks() where business_id::text like 'b8000000-%')$$),
     '0|0|0', 'AC-17: a member of another business (other a…02) gets 0 rows for these businesses') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(concat_ws(' ', pg_temp.q($$select count(*)::text from pg_proc where oid in (to_regprocedure('metrics.today_checks(uuid)'),
                      to_regprocedure('metrics.data_status(uuid)'), to_regprocedure('app.area_status(uuid,timestamptz)'),
                      to_regprocedure('app.consent_open(uuid)'))$$),
                    pg_temp.as_anon($$select count(*)::text from metrics.today_checks()$$),
                    pg_temp.as_anon($$select count(*)::text from metrics.data_status()$$),
                    pg_temp.as_anon($$select count(*)::text from app.area_status('b8000000-0000-4000-8000-000000000300')$$),
                    pg_temp.as_anon($$select app.consent_open('b8000000-0000-4000-8000-000000000300')::text$$)),
     '4 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501', 'AC-17: the 4 functions exist and anon cannot execute today_checks, data_status, area_status or consent_open (42501)') end;

-- ============================================================================================================
-- app.consent_open
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.q($$select app.consent_open('b8000000-0000-4000-8000-000000000300')::text$$),
    pg_temp.q($$select app.consent_open('b8000000-0000-4000-8000-000000000305')::text$$),
    pg_temp.q($$select app.consent_open('b8000000-0000-4000-8000-000000000012')::text$$)),
     'true false false', 'consent_open as a job role (no JWT): open → true, revoked → false, no consent row → false') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select app.consent_open('b8000000-0000-4000-8000-000000000300')::text$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select app.consent_open('b8000000-0000-4000-8000-000000000305')::text$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000004', $$select app.consent_open('b8000000-0000-4000-8000-000000000300')::text$$)),
     'true false NULL', 'consent_open as authenticated: the member gets the consent, a non-member gets null (no answer)') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from app.source_consent$$), 'ERROR 42501',
     'authenticated still cannot read app.source_consent directly (consent only through consent_open)') end;

-- ============================================================================================================
-- A1-18: one app.area_status call reads app.consent_open once (not once per area)
-- ============================================================================================================
-- Local only: app.consent_open is swapped for a counting stand-in with the same answer (volatile plpgsql, nextval on a
-- temp sequence; same signature, definer rights and empty search_path, so grants and callers are unchanged), one
-- area_status call is made as postgres (the job path) for case 300 (a linked business), then the original definition
-- (saved before the swap via pg_get_functiondef) is restored. Any error rolls the swap back with the subtransaction.
-- Returns '<consent_open calls>|<area_status rows>|<restored: t/f>'. Hosted: never replaces a function.
create function pg_temp.consent_calls(p_business_id uuid) returns text language plpgsql as $fn$
declare orig text := pg_get_functiondef('app.consent_open(uuid)'::regprocedure); n bigint; calls bigint;
begin
  create temp sequence t06_consent_calls;
  execute $f$create or replace function app.consent_open(p_business_id uuid) returns boolean language plpgsql volatile
    security definer set search_path = '' as $b$
    begin
      perform nextval('pg_temp.t06_consent_calls');
      return case when (select auth.uid()) is not null and not app.is_member(p_business_id) then null
                  else exists (select from app.source_consent c where c.business_id = p_business_id
                                 and c.source_system = 'tally' and c.revoked_at is null) end;
    end $b$ $f$;
  select count(*) into n from app.area_status(p_business_id);
  select case when is_called then last_value else 0 end into calls from pg_temp.t06_consent_calls;
  execute orig;
  drop sequence pg_temp.t06_consent_calls;
  return concat_ws('|', calls, n, pg_get_functiondef('app.consent_open(uuid)'::regprocedure) = orig);
exception when others then
  return 'ERROR ' || sqlstate;
end $fn$;
select case when pg_temp.hosted() then skip('hosted: never replaces a function', 1)
  else is(pg_temp.consent_calls('b8000000-0000-4000-8000-000000000300'), '1|7|t',
          'A1-18: one area_status call (case 300, 7 rows) calls consent_open exactly once; original consent_open restored') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;
select case when pg_temp.hosted() then skip('hosted: no run lock was taken', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released') end;

select * from finish();
rollback;
