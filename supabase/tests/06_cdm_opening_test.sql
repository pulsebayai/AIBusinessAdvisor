-- 03c opening-bills, plan steps 2 and 3: the copy of opening bills (AC-1, AC-2, AC-14 replica part), their mapping
-- and checks B2-B4 v2 (AC-3 to AC-8), Nexa-like base F and stub A unchanged under 03c.2 (AC-10), tenancy and purge
-- (AC-11), the version (AC-12), the cdm shape (AC-14 cdm part) and Tally's built-in Profit & Loss A/c (A1, AC-15(a)-(i);
-- A3, 2026-12-26: (b), (c) now an info issue profit_and_loss_closing and no fail, (k) p10, (l) p11, C1.v2; (j) dropped)
-- and a bill number used again (A2, AC-16: o10, base F's F-103, o2). AC-9 is in 07_metrics_values_test (Company M
-- variant opening_bills); AC-13 in 05_replica_perf_pull_cache_test.
-- Oracle: fixtures/source/fixture-f.sql header, section "03c opening bills" (hand-worked, 2026-12-25). Every expected
-- value below is a literal from it, never computed by cdm.* functions or SQL over cdm or the copy (the "open at a
-- date" sums and id formulas read cdm rows and compare them with literals).
-- Blocks:
--   S  setup: run lock (session level), stub reset, business b6c3…06 → link d6c3…06 → stub F, business b6c3…01 →
--      link d6c3…01 → stub A (both consented; stub A is AC-11's "business B"), base F and A pulled and mapped.
--   V  AC-12 + AC-10: app.cdm_mapping_version() = '03c.2' (A3); both links' published version set back to '03c.1' (as
--      the A3 migration leaves them): every area of F reads not_yet_mapped; one run_mapping remaps both (cause version,
--      03c.2) writing nothing (rows 0/0/0, xmin of every record row unchanged); F all 7 usable; A's answers as before
--      the remap, its bills still failing B2 opening_bills_missing (no opening list in stub A).
--   R  AC-1, AC-2 (variant o1 and o5): the landed list (array of 3 / lone object → array, keys cut, extra key gone),
--      trusted, every other master's landed data as base; a copy without the key (as landed under 02's source_sql)
--      is re-fetched for exactly that ledger on the next pull, no voucher, trusted. AC-14 replica part: src_tally
--      still has exactly the 8 functions with their owner, rights, proconfig and EXECUTE lists (literal snapshot).
--   M  every 03c variant (o1-o10, o7a-o7e, r1-r5; v1 and h′ for AC-5(c)/(d); p1a-p11, pt) from a clean load: area
--      results, the complete fail list, new bills, opening and synthetic allocations, notes, formula versions,
--      the new ledgers (A1), every C1 issue of any severity and the other-area C1 check (A3), and calc_values for p1a
--      and its twin pt.
--   T  AC-11: stub A's rows unchanged (xmin) while F is mapped; o9 (2 opening + 1 synthetic rows) purged by a consent
--      revoke at the next pull (0 rows left, no FK error), and by unlink + maintain(); purge_link raises AIB22 on a
--      live link; anon and authenticated hold nothing on cdm. AC-14 cdm part: the two constraints by definition, 70
--      area_check rows per mapped link, map_link / purge_link / cdm_mapping_version owners and EXECUTE unchanged.
-- Red on 03b code (expected reasons): no `opening` kind / nullable voucher (no opening rows, constraints differ),
-- version '03b.1', B2-B4 still .v1, BILLALLOCATIONS.LIST not landed, `Profit & Loss A/c` group_missing.
-- Flagged (green on 03b code): AC-14 replica and cdm-function snapshots, AC-11 tenancy/AIB22/no-grant, AC-15(i)
-- twin, the fail lists of variants whose 03b answer equals 03c's (see plan.md session log, tester 03c).
-- A3 (step 10), red on 03c.1 code (expected reasons): version '03c.1' (AC-12, AC-10 runs), C1.v1 on p1a, p2 and p3
-- still failing C1 ledger_closing in other (no info issue). Green before the A3 code (flagged): AC-15(k) p10, (l) p11.
-- Conventions: stub reset first and last through `tally_source_admin_dsn_ci`; tenancy rows in this rolled-back
-- transaction; history filtered by trigger `test`. Hosted dev (`app.test_target = 'hosted'`): the structure checks
-- that read no stub run; every other case skips with the reason.
-- Helpers return the first value as text or 'ERROR <sqlstate>' (never a message: libpq messages name hosts).
begin;
select plan(84);

create temp table t (k text primary key, v text) on commit drop;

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

create function pg_temp.put(p_k text, p_v text) returns void language sql as $$
  insert into pg_temp.t values (p_k, p_v) on conflict (k) do update set v = excluded.v $$;
create function pg_temp.get(p_k text) returns text language sql stable as $$
  select coalesce((select v from pg_temp.t where k = p_k), 'missing ' || p_k) $$;

create function pg_temp.as_role(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

-- Source access as replica_writer through a one-off connection from the admin DSN (never printed).
create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text; c text := current_setting('t06c.admin_dsn', true);
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.load_f(p_variant text) returns text language sql as $$
  select pg_temp.src(format('select ''loaded'' from stub_admin.load_f(%L)', p_variant)) $$;

-- run_pull's result | F's status in that run.
create function pg_temp.pull() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) || '|'
      || coalesce(pg_temp.q($q$select status from src_tally.replica_company_run where link_id = 'd6c30000-0000-4000-8000-000000000006'
                              and run_id = (select max(id) from src_tally.replica_run)$q$), 'NULL') $$;

create function pg_temp.last_map_run() returns bigint language sql stable as $$
  select coalesce(max(id), 0) from cdm.mapping_run where trigger = 'test' $$;

-- One run_mapping('test', false): '<returned>|<run status or norun>|<F: status:cause>|<A: status:cause or -'.
create function pg_temp.map() returns text language plpgsql as $$
declare v_before bigint := pg_temp.last_map_run(); v_after bigint; r text; st text; f text; a text;
begin
  r := pg_temp.q($q$select cdm.run_mapping('test', false)$q$);
  v_after := pg_temp.last_map_run();
  if v_after = v_before then return coalesce(r, 'NULL') || '|norun|none|-'; end if;
  select status into st from cdm.mapping_run where id = v_after;
  select coalesce(string_agg(lr.status || ':' || lr.cause, ','), 'none') into f
    from cdm.mapping_link_run lr where lr.run_id = v_after and lr.link_id = 'd6c30000-0000-4000-8000-000000000006';
  select coalesce(string_agg(lr.status || ':' || lr.cause, ','), '-') into a
    from cdm.mapping_link_run lr where lr.run_id = v_after and lr.link_id = 'd6c30000-0000-4000-8000-000000000001';
  return coalesce(r, 'NULL') || '|' || st || '|' || f || '|' || a;
end $$;

-- A link's 7 area_result rows: '<count> area=t|f[/reason] …'.
create function pg_temp.ar(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($q$select count(*) || ' ' || string_agg(area || '=' || case when passed then 't' else 'f' end || coalesce('/' || reason, ''), ' '
                                                                   order by area collate "C")
                              from app.area_result where link_id = %L$q$, p_link)) $$;

-- Every `fail` issue of the latest test run for F: area check issue subject_kind subject subject_name expected actual difference.
create function pg_temp.fails() returns text language sql as $$
  select case when not exists (select from cdm.mapping_link_run lr where lr.run_id = pg_temp.last_map_run()
                                  and lr.link_id = 'd6c30000-0000-4000-8000-000000000006' and lr.status = 'mapped') then 'no mapped run' else
  pg_temp.q($q$select coalesce(string_agg(concat_ws(' ', i.area, i.check_code, i.issue_code, i.subject_kind, coalesce(i.subject_record_id, 'NULL'),
      coalesce(i.subject_name, 'NULL'), coalesce(i.expected::text, 'NULL'), coalesce(i.actual::text, 'NULL'), coalesce(i.difference::text, 'NULL')),
      E'\n' order by i.area, i.check_code, i.subject_record_id collate "C", i.issue_code), 'none')
    from cdm.check_issue i where i.run_id = pg_temp.last_map_run() and i.link_id = 'd6c30000-0000-4000-8000-000000000006' and i.severity = 'fail'$q$) end $$;

-- F's bills other than base F's 6: srid origin bill_date credit_days due_date due_origin original open.
create function pg_temp.new_bills() returns text language sql as $$
  select pg_temp.q($q$select coalesce(string_agg(concat_ws(' ', b.source_record_id, b.origin, coalesce(b.bill_date::text, 'NULL'),
      coalesce(b.credit_days::text, 'NULL'), coalesce(b.due_date::text, 'NULL'), b.due_date_origin, b.original_amount, b.open_amount),
      E'\n' order by b.source_record_id collate "C"), 'none')
    from cdm.bill b where b.link_id = 'd6c30000-0000-4000-8000-000000000006'
     and b.source_record_id not in ('f-led-07:B:F-101', 'f-led-07:B:F-102', 'f-led-07:B:F-103', 'f-led-08:B:F-101',
                                    'f-led-08:B:ADV-1', 'f-led-09:B:P-501')$q$) $$;

-- F's allocations without a voucher (opening, listed on account) or synthetic (alloc_no 0):
-- srid kind bill_name bill_ok|nobill voucher_ok|novoucher date amount alloc_no id_ok party-guid.
create function pg_temp.new_allocs() returns text language sql as $$
  select pg_temp.q($q$select coalesce(string_agg(concat_ws(' ', a.source_record_id, a.kind, coalesce(a.bill_name, 'NULL'),
      case when a.bill_id is null then 'nobill'
           when a.bill_id = md5(a.link_id::text || '|bill|' || l.source_record_id || ':B:' || a.bill_name)::uuid then 'bill_ok' else 'bill_bad' end,
      case when a.voucher_id is null and a.voucher_line_id is null then 'novoucher'
           when a.voucher_id = md5(a.link_id::text || '|voucher|' || split_part(a.source_record_id, ':', 1))::uuid
            and a.voucher_line_id = md5(a.link_id::text || '|voucher_line|' || split_part(a.source_record_id, ':', 1) || ':'
                                        || split_part(a.source_record_id, ':', 2))::uuid then 'voucher_ok' else 'voucher_bad' end,
      coalesce(a.date::text, 'NULL'), a.amount, a.alloc_no,
      case when a.id = md5(a.link_id::text || '|bill_allocation|' || a.source_record_id)::uuid then 'id_ok' else 'id_bad' end,
      l.source_record_id), E'\n' order by a.source_record_id collate "C"), 'none')
    from cdm.bill_allocation a join cdm.ledger l on l.id = a.party_ledger_id
   where a.link_id = 'd6c30000-0000-4000-8000-000000000006' and (a.voucher_id is null or a.alloc_no = 0)$q$) $$;

-- Σ allocation amounts of one F bill dated <= p_at (0 when none).
create function pg_temp.open_at(p_bill text, p_at date) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(sum(a.amount), 0)::text from cdm.bill_allocation a join cdm.bill b on b.id = a.bill_id
                              where b.link_id = 'd6c30000-0000-4000-8000-000000000006' and b.source_record_id = %L and a.date <= %L$q$, p_bill, p_at)) $$;

-- Non-fail issues of the latest run for F with one issue code: 'check severity subject' lines.
create function pg_temp.notes(p_issue text) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(string_agg(concat_ws(' ', check_code, severity, subject_record_id), E'\n'
                                                          order by subject_record_id collate "C"), 'none')
                              from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6c30000-0000-4000-8000-000000000006'
                               and issue_code = %L$q$, p_issue)) $$;

-- area_check formula versions of the latest run for F: 'code:version' per check code of one area.
create function pg_temp.fv(p_area text, p_prefix text) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(check_code || ':' || formula_version, ' ' order by check_code)
                              from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6c30000-0000-4000-8000-000000000006'
                               and area = %L and check_code like %L$q$, p_area, p_prefix || '%')) $$;

-- A3: every C1 issue (any severity) of the latest run for F, as 'area check severity issue subject_kind subject
-- subject_name expected actual difference detail', then the other-area C1 area_check as 'C1 other passed failed_count'.
create function pg_temp.c1() returns text language sql as $$
  select pg_temp.q($q$select coalesce((select string_agg(concat_ws(' ', i.area, i.check_code, i.severity, i.issue_code, i.subject_kind,
      coalesce(i.subject_record_id, 'NULL'), coalesce(i.subject_name, 'NULL'), coalesce(i.expected::text, 'NULL'),
      coalesce(i.actual::text, 'NULL'), coalesce(i.difference::text, 'NULL'), i.detail::text),
      E'\n' order by i.area, i.subject_record_id collate "C", i.severity, i.issue_code)
    from cdm.check_issue i where i.run_id = pg_temp.last_map_run() and i.link_id = 'd6c30000-0000-4000-8000-000000000006'
     and i.check_code = 'C1'), 'none') || E'\n'
    || coalesce((select concat_ws(' ', c.check_code, c.area, c.passed::text, c.failed_count) from cdm.area_check c
                  where c.run_id = pg_temp.last_map_run() and c.link_id = 'd6c30000-0000-4000-8000-000000000006'
                    and c.area = 'other' and c.check_code = 'C1'), 'no C1 other')$q$) $$;

-- F's added ledgers (A1): name | class | reserved | group | class_issue | opening | closing.
create function pg_temp.pl() returns text language sql as $$
  select pg_temp.q($q$select coalesce(string_agg(concat_ws(' | ', name, coalesce(account_class, 'NULL'), coalesce(reserved_group, 'NULL'),
      coalesce(group_name, 'NULL'), coalesce(class_issue, 'NULL'), coalesce(opening_balance::text, 'NULL'), coalesce(tally_closing_balance::text, 'NULL')),
      E'\n' order by source_record_id), 'none')
    from cdm.ledger where link_id = 'd6c30000-0000-4000-8000-000000000006' and source_record_id in ('f-led-11', 'f-led-12')$q$) $$;

-- metrics.calc_values for F at 31 Dec 2026, one line per row (code kind subject value inputs), as metrics_job.
create function pg_temp.calc() returns text language sql as $$
  select pg_temp.as_role('metrics_job', $q$select count(*) || E'\n' || string_agg(concat_ws(' ', r.code, r.subject_kind, r.subject_id,
      coalesce(r.value::text, 'NULL'), r.inputs::text), E'\n' order by r.code, r.subject_kind, r.subject_id)
    from metrics.calc_values('d6c30000-0000-4000-8000-000000000006', date '2026-12-31') r$q$) $$;

-- 'table:srid:xmin' over the 7 cdm record tables of one link (the AC-10 / AC-11 write detector).
create function pg_temp.sig(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($q$select count(*) || ' ' || md5(string_agg(x, ',' order by x)) from (
      select 'ledger:' || source_record_id || ':' || xmin::text x from cdm.ledger where link_id = %1$L
      union all select 'voucher:' || source_record_id || ':' || xmin::text from cdm.voucher where link_id = %1$L
      union all select 'voucher_line:' || source_record_id || ':' || xmin::text from cdm.voucher_line where link_id = %1$L
      union all select 'bill:' || source_record_id || ':' || xmin::text from cdm.bill where link_id = %1$L
      union all select 'bill_allocation:' || source_record_id || ':' || xmin::text from cdm.bill_allocation where link_id = %1$L
      union all select 'item:' || source_record_id || ':' || xmin::text from cdm.item where link_id = %1$L
      union all select 'stock_movement:' || source_record_id || ':' || xmin::text from cdm.stock_movement where link_id = %1$L) s$q$, p_link)) $$;

-- A link's rows: ledger|voucher|voucher_line|bill|bill_allocation|item|stock_movement|mapping_state|area_result|check_issue.
create function pg_temp.rows(p_link uuid) returns text language sql as $$
  select pg_temp.q(format($f$select concat_ws('|',
      (select count(*) from cdm.ledger where link_id = %1$L), (select count(*) from cdm.voucher where link_id = %1$L),
      (select count(*) from cdm.voucher_line where link_id = %1$L), (select count(*) from cdm.bill where link_id = %1$L),
      (select count(*) from cdm.bill_allocation where link_id = %1$L), (select count(*) from cdm.item where link_id = %1$L),
      (select count(*) from cdm.stock_movement where link_id = %1$L), (select count(*) from app.mapping_state where link_id = %1$L),
      (select count(*) from app.area_result where link_id = %1$L), (select count(*) from cdm.check_issue where link_id = %1$L))$f$, p_link)) $$;

-- Function shape: 'signature|owner|definer|invoker|proconfig|EXECUTE grantees (incl. PUBLIC)'.
create function pg_temp.fshape(p_oid oid) returns text language sql stable as $$
  select concat_ws('|', p.oid::regprocedure::text, p.proowner::regrole::text, case when p.prosecdef then 'definer' else 'invoker' end,
         coalesce(array_to_string(p.proconfig, ';'), 'none'),
         coalesce((select string_agg(distinct a.grantee::regrole::text, ',' order by a.grantee::regrole::text)
                     from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.privilege_type = 'EXECUTE' and a.grantee <> 0), '')
         || case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0) then ',PUBLIC' else '' end)
    from pg_proc p where p.oid = p_oid $$;

-- Local only: the stub admin DSN from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06c.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                    where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Structure (also on hosted)
-- ============================================================================================================
-- AC-12
select is(pg_temp.q($$select app.cdm_mapping_version()$$), '03c.2', 'AC-12 (A3): app.cdm_mapping_version() = ''03c.2''');
-- AC-14 (cdm): the two constraints, by definition (spec §Migration plan M-03c-2)
select is(pg_temp.q($$select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'cdm.bill_allocation'::regclass
                       and conname = 'bill_allocation_kind_check'$$),
  'CHECK ((kind = ANY (ARRAY[''new_ref''::text, ''agst_ref''::text, ''advance''::text, ''on_account''::text, ''opening''::text])))',
  'AC-14: bill_allocation_kind_check allows the 5 kinds new_ref, agst_ref, advance, on_account, opening');
select is(pg_temp.q($$select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'cdm.bill_allocation'::regclass
                       and conname = 'bill_allocation_opening_check'$$),
  'CHECK ((((voucher_id IS NULL) = (voucher_line_id IS NULL)) AND ((voucher_id IS NULL) = (source_record_id ~ '':O[1-9][0-9]*$''::text)) '
  'AND ((kind <> ''opening''::text) OR (voucher_id IS NULL)) AND ((voucher_id IS NOT NULL) OR ((kind = ANY (ARRAY[''opening''::text, '
  '''on_account''::text])) AND (date IS NOT NULL)))))',
  'AC-14: bill_allocation_opening_check as M-03c-2 (no voucher exactly for :O<n> rows; opening never has one; a voucherless row is opening or on_account and dated)');
select is(pg_temp.q($$select pg_get_constraintdef(oid) from pg_constraint where conrelid = 'cdm.bill_allocation'::regclass
                       and conname = 'bill_allocation_check'$$),
  'CHECK (((kind = ''on_account''::text) = (bill_id IS NULL)))', 'AC-14: bill_allocation_check (on_account ⇔ no bill) stays');
-- AC-14 (cdm functions): owners, rights, proconfig and EXECUTE unchanged (snapshot of 03b, 2026-12-25)
select is(pg_temp.fshape('cdm.map_link(bigint,uuid,text)'::regprocedure),
  'cdm.map_link(bigint,uuid,text)|cdm_mapper|definer|search_path=""|cdm_mapper',
  'AC-14: cdm.map_link owner cdm_mapper, definer, search_path '''', EXECUTE cdm_mapper only');
select is(pg_temp.fshape('cdm.purge_link(uuid)'::regprocedure),
  'cdm.purge_link(uuid)|cdm_mapper|definer|search_path=""|cdm_mapper,postgres,replica_writer',
  'AC-14: cdm.purge_link owner cdm_mapper, definer, search_path '''', EXECUTE cdm_mapper, postgres, replica_writer');
select is(pg_temp.fshape('app.cdm_mapping_version()'::regprocedure),
  'app.cdm_mapping_version()|postgres|invoker|search_path=""|authenticated,cdm_mapper,metrics_job,postgres',
  'AC-14: app.cdm_mapping_version owner postgres, invoker, search_path '''', EXECUTE authenticated, cdm_mapper, metrics_job, postgres');
-- AC-14 (replica): exactly the 8 src_tally functions, owner, rights, proconfig, EXECUTE (snapshot of 02, 2026-12-25)
select is(pg_temp.q($$select string_agg(pg_temp.fshape(p.oid), E'\n' order by p.proname) from pg_proc p where p.pronamespace = 'src_tally'::regnamespace$$),
  concat_ws(E'\n',
    'src_tally.data_keys(text)|replica_writer|definer|search_path=""|replica_writer',
    'src_tally.local_hashes(uuid)|replica_writer|definer|search_path="";TimeZone=UTC;DateStyle=ISO, YMD;IntervalStyle=postgres;extra_float_digits=1|replica_writer',
    'src_tally.maintain()|replica_writer|definer|search_path=""|postgres,replica_writer',
    'src_tally.pull_company(bigint,uuid,text)|replica_writer|definer|search_path="";TimeZone=UTC;DateStyle=ISO, YMD;IntervalStyle=postgres;extra_float_digits=1;enable_nestloop=off|replica_writer',
    'src_tally.purge(bigint)|replica_writer|definer|search_path=""|postgres,replica_writer',
    'src_tally.run_pull(text,text)|replica_writer|definer|search_path=""|postgres,replica_writer',
    'src_tally.source_dsn(text)|postgres|definer|search_path=""|postgres,replica_writer',
    'src_tally.source_sql(text,uuid,text[])|replica_writer|definer|search_path=""|replica_writer'),
  'AC-14: src_tally has exactly its 8 functions; owners, definer rights, proconfig (R8 adds no SET) and EXECUTE lists unchanged');
-- AC-11: no new grant
select is(pg_temp.q($$select concat_ws('|', has_schema_privilege('anon', 'cdm', 'USAGE'), has_schema_privilege('authenticated', 'cdm', 'USAGE'),
                       (select count(*) from information_schema.role_table_grants where table_schema = 'cdm' and grantee in ('anon', 'authenticated', 'PUBLIC')))$$),
  'f|f|0', 'AC-11: anon and authenticated hold no USAGE on cdm and no table privilege in it');

-- ============================================================================================================
-- S: setup (local)
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no mapping runs, no run lock needed', 1)
  else is(pg_temp.x($$select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0))$$), 'ok',
          'cdm run lock taken at session level (local pg_cron cannot map during this file)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$) || '|' || pg_temp.load_f('base'), 'reset|loaded',
          'stub reset at the start; base F loaded') end;
select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6c30000-0000-4000-8000-000000000006', 'Opening Bills F (test)', 'electronics', 'retailer', 'KA'),
      ('b6c30000-0000-4000-8000-000000000001', 'Opening Bills A (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6c30000-0000-4000-8000-000000000006', 'b6c30000-0000-4000-8000-000000000006', 'tally', '5c000000-0000-4000-8000-000000000006', 'electronics'),
      ('d6c30000-0000-4000-8000-000000000001', 'b6c30000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000001', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6c30000-0000-4000-8000-000000000006', 'tally', 'test-v1'), ('b6c30000-0000-4000-8000-000000000001', 'tally', 'test-v1')$$), 'ok',
    'setup: business b6c3…06 linked to stub F, b6c3…01 to stub A, both consented') end;
select case when pg_temp.hosted() then skip('hosted: never runs the pull or the mapping', 1)
  else is(pg_temp.pull() || ' ' || pg_temp.map(), 'ok|trusted ok|ok|mapped:new_link|mapped:new_link',
          'setup: base F and stub A pulled (trusted) and mapped (cause new_link)') end;

-- ============================================================================================================
-- V: AC-12 and AC-10 (a published copy of the previous version, 03c.1, is remapped as 03c.2 and nothing changes)
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('f_sig', pg_temp.sig('d6c30000-0000-4000-8000-000000000006'));
    perform pg_temp.put('a_sig', pg_temp.sig('d6c30000-0000-4000-8000-000000000001'));
    perform pg_temp.put('a_ar', pg_temp.ar('d6c30000-0000-4000-8000-000000000001'));
    perform pg_temp.put('v_set', pg_temp.x($q$update app.mapping_state set published_version = '03c.1'
                                              where link_id in ('d6c30000-0000-4000-8000-000000000006', 'd6c30000-0000-4000-8000-000000000001')$q$));
    perform pg_temp.put('v_status', pg_temp.q($q$select string_agg(distinct a.status || '/' || a.reason, ',') || ' ' || count(*)
                                                  from app.area_status('b6c30000-0000-4000-8000-000000000006') a$q$));
    perform pg_temp.put('v_map', pg_temp.map());
    perform pg_temp.put('v_dup', pg_temp.notes('duplicate_new_ref'));
    perform pg_temp.put('v_ar', pg_temp.ar('d6c30000-0000-4000-8000-000000000006'));
    perform pg_temp.put('v_runs', pg_temp.q($q$select string_agg(concat_ws(' ', lr.cause, lr.mapping_version, lr.rows_inserted, lr.rows_updated, lr.rows_deleted),
                                                                  ',' order by lr.link_id desc)
                                                 from cdm.mapping_link_run lr where lr.run_id = pg_temp.last_map_run()$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('v_set') || ' ' || pg_temp.get('v_status'), 'ok no_data/not_yet_mapped 7',
          'AC-12: with the published version older than app.cdm_mapping_version(), every area of F reads not_yet_mapped') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('v_map') || ' ' || pg_temp.get('v_runs'), 'ok|ok|mapped:version|mapped:version version 03c.2 0 0 0,version 03c.2 0 0 0',
          'AC-10/AC-12 (A3): one run remaps F and A (cause version, 03c.2) with 0 rows inserted, updated or deleted') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is((pg_temp.sig('d6c30000-0000-4000-8000-000000000006') = pg_temp.get('f_sig'))::text || ' '
          || (pg_temp.sig('d6c30000-0000-4000-8000-000000000001') = pg_temp.get('a_sig'))::text || ' '
          || split_part(pg_temp.get('f_sig'), ' ', 1) || ' ' || split_part(pg_temp.get('a_sig'), ' ', 1),
          'true true 99 ' || split_part(pg_temp.get('a_sig'), ' ', 1),
          'AC-10: no record row of F (99 = 10 ledgers, 24 vouchers, 32 lines, 6 bills, 15 allocations, 2 items, 10 movements) or A was rewritten (xmin)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ar('d6c30000-0000-4000-8000-000000000006') || ' | ' || (pg_temp.ar('d6c30000-0000-4000-8000-000000000001') = pg_temp.get('a_ar'))::text,
          '7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t stock=t | true',
          'AC-10: base F all 7 areas usable; stub A''s area answers as before the remap') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($$select concat_ws(' ', (select passed::text from app.area_result where link_id = 'd6c30000-0000-4000-8000-000000000001' and area = 'bills'),
            (select string_agg(distinct issue_code, ',') from cdm.check_issue where run_id = pg_temp.last_map_run()
                and link_id = 'd6c30000-0000-4000-8000-000000000001' and check_code = 'B2' and severity = 'fail'),
            (select formula_version from cdm.area_check where run_id = pg_temp.last_map_run()
                and link_id = 'd6c30000-0000-4000-8000-000000000001' and area = 'bills' and check_code = 'B2'))$$),
          'false opening_bills_missing B2.v2', 'AC-10: stub A''s bills still fails B2 opening_bills_missing (its feed has no opening list), now B2.v2') end;

-- ============================================================================================================
-- R: AC-1 and AC-2 (copy)
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    -- every F master's landed data on base, except Asha (f-led-07) and Chand (f-led-09)
    perform pg_temp.put('base_masters', pg_temp.q($q$select md5(string_agg(guid || '=' || data::text, ',' order by guid)) from src_tally.master
                                                      where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid not in ('f-led-07', 'f-led-09')$q$));
    perform pg_temp.put('r_o1', pg_temp.load_f('o1') || '|' || pg_temp.pull());
    perform pg_temp.put('r_o1_list', pg_temp.q($q$select (data -> 'BILLALLOCATIONS.LIST')::text from src_tally.master
                                                   where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-07'$q$));
    perform pg_temp.put('r_o1_eq', pg_temp.q($q$select ((data -> 'BILLALLOCATIONS.LIST') = '[{"NAME": "OB-1", "BILLDATE": "20261015", "BILLCREDITPERIOD": "15 Days",
          "OPENINGBALANCE": "-5000.00", "BILLTYPE": "New Ref", "ISADVANCE": "No"},
         {"NAME": {"#text": "OB-2"}, "BILLDATE": {"#text": "20261110"}, "OPENINGBALANCE": {"#text": "-2000.00"}, "BILLTYPE": "New Ref"},
         {"NAME": "", "OPENINGBALANCE": "0", "BILLTYPE": "New Ref"}]'::jsonb)::text
         || ' ' || ((data - 'BILLALLOCATIONS.LIST') = '{"PARENT": "Walk-in Retail (F)", "OPENINGBALANCE": "-7000.00", "CLOSINGBALANCE": "-10000.00",
                                                      "ISBILLWISEON": "Yes", "BILLCREDITPERIOD": "30 Days"}'::jsonb)::text
        from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-07'$q$));
    perform pg_temp.put('r_o1_others', (pg_temp.q($q$select md5(string_agg(guid || '=' || data::text, ',' order by guid)) from src_tally.master
                                                      where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid not in ('f-led-07', 'f-led-09')$q$)
                                         = pg_temp.get('base_masters'))::text);
    perform pg_temp.put('r_o1_hash', pg_temp.q($q$select concat_ws('|', recon_ok, hashes_ok) from src_tally.replica_company_run
                                                   where link_id = 'd6c30000-0000-4000-8000-000000000006' and run_id = (select max(id) from src_tally.replica_run)$q$));
    -- AC-2: a landed copy without the key (as 02's source_sql left it) and every F row's batch_id before the next pull
    perform pg_temp.put('r_strip', pg_temp.x($q$update src_tally.master set data = data - 'BILLALLOCATIONS.LIST'
                                                where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-07'$q$));
    perform pg_temp.put('r_batches', pg_temp.q($q$select md5(string_agg(k, ',' order by k)) from (
        select 'm:' || guid || ':' || batch_id k from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid <> 'f-led-07'
        union all select 'v:' || guid || ':' || batch_id from src_tally.voucher where source_company_id = '5c000000-0000-4000-8000-000000000006'
        union all select 'l:' || voucher_guid || ':' || line_no || ':' || batch_id from src_tally.voucher_ledger_line where source_company_id = '5c000000-0000-4000-8000-000000000006'
        union all select 'i:' || voucher_guid || ':' || line_no || ':' || batch_id from src_tally.voucher_inventory_line where source_company_id = '5c000000-0000-4000-8000-000000000006') s$q$));
    perform pg_temp.put('r_repull', pg_temp.pull());
    perform pg_temp.put('r_repull_counts', pg_temp.q($q$select concat_ws('|', masters_upserted, masters_deleted, vouchers_upserted, vouchers_deleted)
                                                         from src_tally.replica_company_run where link_id = 'd6c30000-0000-4000-8000-000000000006'
                                                          and run_id = (select max(id) from src_tally.replica_run)$q$));
    perform pg_temp.put('r_repull_batch', pg_temp.q($q$select concat_ws('|',
        (select (m.batch_id = (select max(id) from src_tally.replica_run))::text || ' ' || (m.data ? 'BILLALLOCATIONS.LIST')::text
           from src_tally.master m where m.source_company_id = '5c000000-0000-4000-8000-000000000006' and m.guid = 'f-led-07'),
        (select md5(string_agg(k, ',' order by k)) from (
          select 'm:' || guid || ':' || batch_id k from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid <> 'f-led-07'
          union all select 'v:' || guid || ':' || batch_id from src_tally.voucher where source_company_id = '5c000000-0000-4000-8000-000000000006'
          union all select 'l:' || voucher_guid || ':' || line_no || ':' || batch_id from src_tally.voucher_ledger_line where source_company_id = '5c000000-0000-4000-8000-000000000006'
          union all select 'i:' || voucher_guid || ':' || line_no || ':' || batch_id from src_tally.voucher_inventory_line where source_company_id = '5c000000-0000-4000-8000-000000000006') s)
        = pg_temp.get('r_batches'))$q$));
    -- AC-1: a lone object lands as a one-element array (o5)
    perform pg_temp.put('r_o5', pg_temp.load_f('o5') || '|' || pg_temp.pull());
    perform pg_temp.put('r_o5_eq', pg_temp.q($q$select ((data -> 'BILLALLOCATIONS.LIST')
          = '[{"NAME": "OP-1", "BILLDATE": "20261001", "OPENINGBALANCE": "5000.00", "BILLTYPE": "New Ref"}]'::jsonb)::text
        from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006' and guid = 'f-led-09'$q$));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('r_o1') || ' ' || pg_temp.get('r_o1_hash'), 'loaded|ok|trusted t|t',
          'AC-1 o1: pulled trusted, hash parity and recon hold with the opening list landed') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.get('r_o1_eq'), 'true true',
          'AC-1 o1: Asha''s landed BILLALLOCATIONS.LIST = the 3 elements in source order, values as sent (plain and {"#text"}), cut to the 6 keys (BILLID gone); the rest of its data as sent') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.get('r_o1_others'), 'true', 'AC-1 o1: every other F master''s landed data equals base F''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.get('r_o5') || ' ' || pg_temp.get('r_o5_eq'), 'loaded|ok|trusted true',
          'AC-1 o5: a lone object (no array) lands as a one-element array of the allowed keys; trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.get('r_strip') || ' ' || pg_temp.get('r_repull') || ' ' || pg_temp.get('r_repull_counts'), 'ok ok|trusted 1|0|0|0',
          'AC-2: a copy landed without the key (as under 02''s source_sql): the next pull re-fetches exactly that ledger (1 master, 0 vouchers), trusted') end;
select case when pg_temp.hosted() then skip('hosted: never runs run_pull', 1)
  else is(pg_temp.get('r_repull_batch'), 'true true|t',
          'AC-2: only Asha gets the new batch_id (key back); every other F master, voucher and line keeps its batch_id') end;

-- ============================================================================================================
-- M: every variant from a clean load (load_f → pull → map; F remapped, cause changed)
-- ============================================================================================================
do $$
declare v text;
begin
  if pg_temp.hosted() then return; end if;
  foreach v in array array['o1', 'o2', 'o3', 'o4', 'o5', 'o6', 'o7a', 'o7b', 'o7c', 'o7d', 'o7e', 'o8', 'o9', 'o10',
                           'r1', 'r2', 'r3', 'r4', 'r5', 'v1', 'h′',
                           'p1a', 'p1b', 'p1c', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'p9', 'p10', 'p11', 'pt'] loop
    perform pg_temp.put('map:' || v, pg_temp.load_f(v) || '|' || pg_temp.pull() || ' ' || pg_temp.map());
    perform pg_temp.put('ar:' || v, pg_temp.ar('d6c30000-0000-4000-8000-000000000006'));
    perform pg_temp.put('fails:' || v, pg_temp.fails());
    perform pg_temp.put('bills:' || v, pg_temp.new_bills());
    perform pg_temp.put('allocs:' || v, pg_temp.new_allocs());
    if v like 'p%' then
      perform pg_temp.put('pl:' || v, pg_temp.pl());
      perform pg_temp.put('c1:' || v, pg_temp.c1());
    end if;
    if v = 'o1' then
      perform pg_temp.put('open:o1', concat_ws(' ', pg_temp.open_at('f-led-07:B:OB-1', '2026-11-29'), pg_temp.open_at('f-led-07:B:OB-1', '2026-12-14'),
                                               pg_temp.open_at('f-led-07:B:OB-2', '2026-11-29'), pg_temp.open_at('f-led-07:B:OB-2', '2026-12-14')));
      perform pg_temp.put('fv:o1', pg_temp.fv('bills', 'B'));
      perform pg_temp.put('ac:o1', pg_temp.q($q$select count(*)::text from cdm.area_check where run_id = pg_temp.last_map_run()
                                                and link_id = 'd6c30000-0000-4000-8000-000000000006'$q$));
      perform pg_temp.put('o3:o1', pg_temp.q($q$select (select count(*) from cdm.check_issue where run_id = pg_temp.last_map_run()
                                                         and link_id = 'd6c30000-0000-4000-8000-000000000006' and subject_record_id like 'f-led-07:O%')
                                                || ' ' || (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006'
                                                             and source_record_id = 'f-led-07:O3')$q$));
      perform pg_temp.put('src:o1', pg_temp.q($q$select string_agg(concat_ws(' ', a.source_record_id, a.ingested_at = m.ingested_at,
                                                    to_char(a.source_updated_at at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI:SS')), ',' order by a.source_record_id)
                                                  || ' ' || (select to_char(b.source_updated_at at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI:SS') from cdm.bill b
                                                              where b.link_id = 'd6c30000-0000-4000-8000-000000000006' and b.source_record_id = 'f-led-07:B:OB-1')
                                                 from cdm.bill_allocation a
                                                 join src_tally.master m on m.source_company_id = '5c000000-0000-4000-8000-000000000006' and m.guid = 'f-led-07'
                                                where a.link_id = 'd6c30000-0000-4000-8000-000000000006' and a.voucher_id is null$q$));
      perform pg_temp.put('count:o1', pg_temp.q($q$select (select count(*) from cdm.bill where link_id = 'd6c30000-0000-4000-8000-000000000006') || ' '
                                                    || (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006')$q$));
    elsif v = 'o2' then
      perform pg_temp.put('open:o2', concat_ws(' ', pg_temp.open_at('f-led-07:B:OB-1', '2026-12-20'), pg_temp.open_at('f-led-07:B:OB-1', '2026-12-21')));
      perform pg_temp.put('b5:o2', pg_temp.q($q$select string_agg(check_code || ' ' || passed::text, ',') from cdm.area_check
                                                 where run_id = pg_temp.last_map_run() and link_id = 'd6c30000-0000-4000-8000-000000000006'
                                                   and area = 'bills' and check_code = 'B5'$q$));
      perform pg_temp.put('src:o2', pg_temp.q($q$select to_char(b.source_updated_at at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI:SS') from cdm.bill b
                                                  where b.link_id = 'd6c30000-0000-4000-8000-000000000006' and b.source_record_id = 'f-led-07:B:OB-1'$q$));
    elsif v = 'o10' then
      perform pg_temp.put('dup:o10', pg_temp.notes('duplicate_new_ref'));
      perform pg_temp.put('f101:o10', pg_temp.q($q$select concat_ws(' ', b.origin, coalesce(b.due_date::text, 'NULL'), b.due_date_origin,
                                                     b.original_amount, b.open_amount) from cdm.bill b
                                                   where b.link_id = 'd6c30000-0000-4000-8000-000000000006' and b.source_record_id = 'f-led-07:B:F-101'$q$));
    elsif v = 'o8' then
      perform pg_temp.put('notes:o8', pg_temp.notes('opening_bill_after_start'));
    elsif v in ('r1', 'o9', 'r4') then
      perform pg_temp.put('notes:' || v, pg_temp.notes('on_account_before_bill_detail'));
      perform pg_temp.put('detail:' || v, pg_temp.q($q$select string_agg(concat_ws(' ', severity, subject_record_id, detail::text), ',')
                                                       from cdm.check_issue where run_id = pg_temp.last_map_run()
                                                        and link_id = 'd6c30000-0000-4000-8000-000000000006' and issue_code = 'on_account_before_bill_detail'$q$));
    elsif v = 'h′' then
      perform pg_temp.put('b2:h′', pg_temp.q($q$select string_agg(concat_ws(' ', check_code, issue_code, subject_record_id), ',') from cdm.check_issue
                                                where run_id = pg_temp.last_map_run() and link_id = 'd6c30000-0000-4000-8000-000000000006'
                                                  and check_code = 'B2' and severity = 'fail'$q$));
    elsif v = 'p1a' then
      perform pg_temp.put('calc:p1a', pg_temp.calc());
      perform pg_temp.put('fv:p1a', pg_temp.fv('other', 'C'));
    elsif v = 'p2' then
      perform pg_temp.put('calc:p2', pg_temp.calc());
      perform pg_temp.put('fv1:p2', pg_temp.q($q$select string_agg(area || ':' || formula_version, ' ' order by area)
                              from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6c30000-0000-4000-8000-000000000006'
                               and check_code = 'C1'$q$));
    elsif v = 'pt' then
      perform pg_temp.put('calc:pt', pg_temp.calc());
    end if;
  end loop;
end $$;

-- The same strings for many rows.
create function pg_temp.all_t() returns text language sql immutable as $$
  select '7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t stock=t' $$;
create function pg_temp.bills_f() returns text language sql immutable as $$
  select '7 bills=f cash_bank=t other=t party_balances=t purchases=t sales=t stock=t' $$;
create function pg_temp.six_f() returns text language sql immutable as $$
  select '7 bills=f cash_bank=f other=f party_balances=f purchases=f sales=f stock=t' $$;
create function pg_temp.c3(p_srid text, p_name text, p_issue text) returns text language sql immutable as $$
  select string_agg(format('%s C3 %s ledger %s %s NULL NULL NULL', a, p_issue, p_srid, p_name), E'\n' order by a)
    from unnest(array['bills', 'cash_bank', 'other', 'party_balances', 'purchases', 'sales']) a $$;
create function pg_temp.ob1() returns text language sql immutable as $$
  select 'f-led-07:B:OB-1 new_ref 2026-10-15 15 2026-10-30 bill -5000.0000 -5000.0000' $$;
create function pg_temp.ob2() returns text language sql immutable as $$
  select 'f-led-07:B:OB-2 new_ref 2026-11-10 30 2026-12-10 party_default -2000.0000 -2000.0000' $$;
create function pg_temp.o1_allocs() returns text language sql immutable as $$
  select 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07' || E'\n'
      || 'f-led-07:O2 opening OB-2 bill_ok novoucher 2026-11-30 -2000.0000 2 id_ok f-led-07' $$;
create function pg_temp.b1_asha_8000() returns text language sql immutable as $$
  select 'bills B1 bills_vs_balance party f-led-07 Asha Traders (F) -10000.0000 -8000.0000 -2000.0000' $$;

-- ---- AC-3: opening bills mapped (o1) ------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o1') || ' ' || pg_temp.get('ar:o1') || E'\n' || pg_temp.get('fails:o1'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone',
          'AC-3 o1: Asha''s opening −7,000 listed as OB-1 −5,000 + OB-2 −2,000: mapped, all 7 areas usable, no fail issue') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('bills:o1'), pg_temp.ob1() || E'\n' || pg_temp.ob2(),
          'AC-3 o1: 2 bills, origin new_ref, real bill dates; OB-1 its own 15 days → due 30 Oct (bill); OB-2 the party''s 30 days → due 10 Dec (party_default)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('allocs:o1') || E'\n' || pg_temp.get('count:o1'), pg_temp.o1_allocs() || E'\n8 17',
          'AC-3 o1: 2 allocations of kind opening (ids <ledger>:O1/:O2, stable id, bill of that name), no voucher, dated 30 Nov, full amount, Tally sign; 8 bills, 17 allocations') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('open:o1'), '0 -5000.0000 0 -2000.0000',
          'AC-3 o1: open at 29 Nov (before the opening date) 0 and 0; at 14 Dec OB-1 −5,000, OB-2 −2,000') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('src:o1'), 'f-led-07:O1 t 2026-12-23 18:00:27,f-led-07:O2 t 2026-12-23 18:00:27 2026-12-23 18:00:27',
          'AC-3/R4 o1: opening rows take the ledger master''s ingested_at and synced_at (18:00:27); OB-1 (no voucher yet) takes the ledger''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('o3:o1'), '0 0', 'AC-6 o1: the placeholder element (no name, amount 0) gives no row and no issue') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('fv:o1'), 'B1:B1.v1 B2:B2.v2 B3:B3.v2 B4:B4.v2 B5:B5.v2 B6:B6.v1',
          'R5-R7, R11 (A2): the bills checks carry B2.v2, B3.v2, B4.v2, B5.v2; B1, B6 stay .v1') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('ac:o1'), '70', 'AC-14: a mapped link still writes 70 area_check rows') end;

-- ---- AC-4: settlement (o2, o3) --------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o2') || ' ' || pg_temp.get('ar:o2') || E'\n' || pg_temp.get('fails:o2') || E'\n' || pg_temp.get('bills:o2'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
          || 'f-led-07:B:OB-1 new_ref 2026-10-15 15 2026-10-30 bill -5000.0000 -2000.0000' || E'\n' || pg_temp.ob2(),
          'AC-4 o2: a later receipt Agst Ref OB-1 +3,000 settles it (open −2,000), B5 passes, all 7 usable') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('open:o2') || ' ' || pg_temp.get('src:o2'), '-5000.0000 -2000.0000 2026-12-23 18:27:00',
          'AC-4 o2: OB-1 open −5,000 on 20 Dec, −2,000 from the receipt date 21 Dec; its source_updated_at is V27''s (latest of ledger and vouchers)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o3') || ' ' || pg_temp.get('ar:o3') || E'\n' || pg_temp.get('fails:o3') || E'\n' || pg_temp.get('bills:o3'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B5 agst_ref_matched bill f-led-07:B:OB-9 OB-9 3000.0000 0.0000 3000.0000' || E'\n'
          || pg_temp.ob1() || E'\n' || pg_temp.ob2() || E'\n' || 'f-led-07:B:OB-9 none NULL NULL NULL none 0.0000 3000.0000',
          'AC-4 o3: an Agst Ref naming a bill not in the opening list fails B5 (bills hidden); B1 still passes; OB-1 stays open') end;

-- ---- AC-5: B2 cases ---------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o4') || ' ' || pg_temp.get('ar:o4') || E'\n' || pg_temp.get('fails:o4'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone',
          'AC-5(a) o4: listed bills + listed on-account (+ an advance) = opening −2,500: B2 passes, all 7 usable') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('bills:o4') || E'\n' || pg_temp.get('allocs:o4'),
          concat_ws(E'\n', 'f-led-08:B:OB-ADV advance 2026-11-20 NULL NULL none 500.0000 500.0000',
                           'f-led-08:B:OB-B1 new_ref 2026-11-01 NULL NULL none -2000.0000 -2000.0000',
                           'f-led-08:O1 opening OB-B1 bill_ok novoucher 2026-11-30 -2000.0000 1 id_ok f-led-08',
                           'f-led-08:O2 on_account NULL nobill novoucher 2026-11-30 -1000.0000 2 id_ok f-led-08',
                           'f-led-08:O3 opening OB-ADV bill_ok novoucher 2026-11-30 500.0000 3 id_ok f-led-08'),
          'AC-5(a)/R2 o4: New Ref (ISADVANCE No) → bill new_ref, no period anywhere → no due date; no BILLTYPE + ISADVANCE Yes → advance; the On Account part is kind on_account, no bill, no voucher') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o5') || ' ' || pg_temp.get('ar:o5') || E'\n' || pg_temp.get('fails:o5') || E'\n' || pg_temp.get('bills:o5'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B1 bills_vs_balance party f-led-09 Chand Supplies (F) 21000.0000 18000.0000 3000.0000' || E'\n'
          || 'bills B2 opening_bills_mismatch party f-led-09 Chand Supplies (F) 8000.0000 5000.0000 3000.0000' || E'\n'
          || 'f-led-09:B:OP-1 new_ref 2026-10-01 45 2026-11-15 party_default 5000.0000 5000.0000',
          'AC-5(b) o5: listed 5,000 ≠ opening 8,000: B2 opening_bills_mismatch (expected opening, actual listed, difference 3,000), no left-over invented; B1 fails too') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:v1') || ' ' || pg_temp.get('ar:v1') || E'\n' || pg_temp.get('fails:v1'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) -1000.0000 0.0000 -1000.0000' || E'\n'
          || 'bills B2 opening_bills_missing party f-led-08 Bharat Stores (F) 0.0000 -1000.0000 1000.0000',
          'AC-5(c) v1: opening −1,000 and no list: B2 opening_bills_missing with 03''s fields (expected 0, actual = opening)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('ar:h′') || ' ' || pg_temp.get('b2:h′'),
          '7 bills=f cash_bank=t other=t party_balances=f purchases=t sales=t stock=t B2 unreadable_balance f-led-07',
          'AC-5(d) h′: an unreadable opening fails B2 as unreadable_balance') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o6') || ' ' || pg_temp.get('ar:o6') || E'\n' || pg_temp.get('fails:o6') || E'\n' || pg_temp.get('allocs:o6'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n' || pg_temp.b1_asha_8000() || E'\n'
          || 'bills B2 opening_bills_mismatch party f-led-07 Asha Traders (F) -7000.0000 NULL NULL' || E'\n'
          || 'bills B3 unreadable_amount bill_allocation f-led-07:O2 OB-2 NULL NULL NULL' || E'\n'
          || 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07',
          'AC-5(e) o6: one unreadable element amount: B3 unreadable_amount on :O2 and B2 mismatch with actual null; no row for :O2') end;

-- ---- AC-6: B3 on opening elements (each alone fails bills) -----------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(s.got, s.want, s.what) end
  from (values
    (1, pg_temp.get('map:o7a') || ' ' || pg_temp.get('ar:o7a') || E'\n' || pg_temp.get('fails:o7a') || E'\n' || pg_temp.get('allocs:o7a'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n' || pg_temp.b1_asha_8000() || E'\n'
     || 'bills B3 bill_ref_readable bill_allocation f-led-07:O2 NULL NULL NULL NULL' || E'\n'
     || 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07',
     'AC-6 o7a: an opening bill without NAME (amount −2,000) fails B3 on :O2, no row; B2 passes (−7,000), B1 fails'),
    (2, pg_temp.get('map:o7b') || ' ' || pg_temp.get('ar:o7b') || E'\n' || pg_temp.get('fails:o7b') || E'\n' || pg_temp.get('allocs:o7b'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n' || pg_temp.b1_asha_8000() || E'\n'
     || 'bills B3 opening_bill_date bill_allocation f-led-07:O2 OB-2 NULL NULL NULL' || E'\n'
     || 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07',
     'AC-6 o7b: an opening bill without BILLDATE fails B3 opening_bill_date (no voucher date to fall back on), no row'),
    (3, pg_temp.get('map:o7c') || ' ' || pg_temp.get('ar:o7c') || E'\n' || pg_temp.get('fails:o7c') || E'\n' || pg_temp.get('allocs:o7c'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n' || pg_temp.b1_asha_8000() || E'\n'
     || 'bills B3 opening_bill_date bill_allocation f-led-07:O2 OB-2 NULL NULL NULL' || E'\n'
     || 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07',
     'AC-6 o7c: an unreadable BILLDATE (31 Nov) fails B3 opening_bill_date, no row'),
    (4, pg_temp.get('map:o7d') || ' ' || pg_temp.get('ar:o7d') || E'\n' || pg_temp.get('fails:o7d') || E'\n' || pg_temp.get('allocs:o7d'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n' || pg_temp.b1_asha_8000() || E'\n'
     || 'bills B3 bill_ref_readable bill_allocation f-led-07:O2 OB-2 NULL NULL NULL' || E'\n'
     || 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07',
     'AC-6 o7d: an unknown BILLTYPE fails B3 on :O2, no row'),
    (5, pg_temp.get('map:o7e') || ' ' || pg_temp.get('ar:o7e') || E'\n' || pg_temp.get('fails:o7e') || E'\n' || pg_temp.get('allocs:o7e'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n' || pg_temp.b1_asha_8000() || E'\n'
     || 'bills B3 bill_ref_readable bill_allocation f-led-07:O2 OB-2 NULL NULL NULL' || E'\n'
     || 'f-led-07:O1 opening OB-1 bill_ok novoucher 2026-11-30 -5000.0000 1 id_ok f-led-07',
     'AC-6 o7e: BILLTYPE New Ref with ISADVANCE Yes (they disagree) fails B3 on :O2, no row')
  ) s(o, got, want, what)
 order by s.o;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o8') || ' ' || pg_temp.get('ar:o8') || E'\n' || pg_temp.get('fails:o8') || E'\n' || pg_temp.get('notes:o8')
          || E'\n' || pg_temp.get('bills:o8'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\nB3 warn f-led-07:O2\n'
          || pg_temp.ob1() || E'\n' || 'f-led-07:B:OB-2 new_ref 2026-12-05 30 2027-01-04 party_default -2000.0000 -2000.0000',
          'AC-6 o8: a bill dated after the opening date gives a B3 warn opening_bill_after_start only; all 7 usable') end;

-- ---- AC-16 (A2, R11): a bill number used again -----------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o10') || ' ' || pg_temp.get('ar:o10') || E'\n' || pg_temp.get('fails:o10') || E'\n' || pg_temp.get('f101:o10'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B5 opening_bill_reused bill f-led-07:B:F-101 F-101 -12000.0000 NULL NULL' || E'\n'
          || 'new_ref NULL none -12000.0000 -2000.0000',
          'AC-16 o10: opening bill F-101 (20 Oct) and V1''s New Ref F-101 (1 Dec) merge with dates that disagree: B5 fails once, opening_bill_reused (expected = original −12,000, actual null); bills being_checked') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('dup:o10') || ' | ' || pg_temp.get('v_dup') || ' | ' || pg_temp.get('v_ar'),
          'B5 warn f-led-07:B:F-103 | B5 warn f-led-07:B:F-103 | ' || pg_temp.all_t(),
          'AC-16: two New Refs F-103 with one name and no opening element keep 03''s warn duplicate_new_ref (o10 and base F; base F all 7 usable); F-101 in o10 gets no warn') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('b5:o2'), 'B5 true',
          'AC-16 o2: an opening bill (OB-1) settled only by an Agst Ref of its name: B5 passes') end;

-- ---- AC-7: on account before bill details ---------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:r1') || ' ' || pg_temp.get('ar:r1') || E'\n' || pg_temp.get('fails:r1') || E'\n' || pg_temp.get('allocs:r1'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
          || 'f-vch-027:L1:A0 on_account NULL nobill voucher_ok 2026-12-02 -800.0000 0 id_ok f-led-08',
          'AC-7 r1: a line with no allocations before Bharat''s first bill detail (6 Dec) is one on_account row …:A0 (line amount, voucher date, voucher set); B4 passes') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('notes:r1') || ' | ' || pg_temp.get('detail:r1'), 'B4 info f-led-08 | info f-led-08 {"lines": 1, "total": -800.0000}',
          'AC-7 r1: one info issue on_account_before_bill_detail on Bharat, its detail exactly {"lines": 1, "total": -800.0000} (count and total by key, nothing else)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:r2') || ' ' || pg_temp.get('ar:r2') || E'\n' || pg_temp.get('fails:r2') || E'\n' || pg_temp.get('allocs:r2'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) -800.0000 0.0000 -800.0000' || E'\n'
          || 'bills B4 allocation_sum voucher_line f-vch-027:L1 Bharat Stores (F) 0.0000 -800.0000 800.0000' || E'\n' || 'none',
          'AC-7 r2: the same line dated on the cutoff (6 Dec) gets no on_account row and fails B4') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:r3') || ' ' || pg_temp.get('ar:r3') || E'\n' || pg_temp.get('fails:r3') || E'\n' || pg_temp.get('allocs:r3'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || concat_ws(E'\n',
               'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) -800.0000 -500.0000 -300.0000',
               'bills B1 bills_vs_balance party f-led-10 Dev Kirana (F) -2500.0000 0.0000 -2500.0000',
               'bills B4 allocation_sum voucher_line f-vch-016:L1 Dev Kirana (F) 0.0000 -2500.0000 2500.0000',
               'bills B4 allocation_sum voucher_line f-vch-027:L1 Bharat Stores (F) -500.0000 -800.0000 300.0000') || E'\n' || 'none',
          'AC-7 r3: partial allocations fail B4 at any date; a bill-wise party with no line with bill details (Dev) fails B4; no on_account rows') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:r4') || ' ' || pg_temp.get('ar:r4') || E'\n' || pg_temp.get('fails:r4') || E'\n' || pg_temp.get('allocs:r4')
          || E'\n' || pg_temp.get('notes:r4'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B1 bills_vs_balance party f-led-08 Bharat Stores (F) -1800.0000 -1000.0000 -800.0000' || E'\n'
          || 'bills B4 allocation_sum voucher_line f-vch-027:L1 Bharat Stores (F) 0.0000 -800.0000 800.0000' || E'\n'
          || 'f-led-08:O1 opening OB-B9 bill_ok novoucher 2026-11-30 -1000.0000 1 id_ok f-led-08' || E'\nnone',
          'AC-7/D2 r4: a party with an opening element gets no on-account treatment: the 2 Dec line fails B4, no …:A0 row, no info') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:o9') || ' ' || pg_temp.get('ar:o9') || E'\n' || pg_temp.get('fails:o9') || E'\n' || pg_temp.get('allocs:o9')
          || E'\n' || pg_temp.get('notes:o9'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n' || pg_temp.o1_allocs() || E'\n'
          || 'f-vch-027:L1:A0 on_account NULL nobill voucher_ok 2026-12-02 -800.0000 0 id_ok f-led-08' || E'\nB4 info f-led-08',
          'AC-3/AC-7 o9: Asha''s openings and Bharat''s on-account line before its first bill detail together: all 7 usable') end;

-- ---- AC-8: the wrong-rupee case -------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:r5') || ' ' || pg_temp.get('ar:r5') || E'\n' || pg_temp.get('fails:r5') || E'\n' || pg_temp.get('allocs:r5'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.bills_f() || E'\n'
          || 'bills B1 bills_vs_balance party f-led-07 Asha Traders (F) -3000.0000 -15000.0000 12000.0000' || E'\n'
          || 'bills B4 allocation_sum voucher_line f-vch-003:L2 Asha Traders (F) 0.0000 12000.0000 -12000.0000' || E'\n' || 'none',
          'AC-8 r5: a receipt after Asha''s first detailed sale with its bill details missing fails B4 (bills being checked) and is not made on account; B1''s gap (12,000) is exactly the line, so B1 alone would have passed with it on account') end;

-- ---- AC-15 (A1): Tally's Profit & Loss A/c --------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(s.got, s.want, s.what) end
  from (values
    (1, pg_temp.get('map:p1a') || ' ' || pg_temp.get('ar:p1a') || E'\n' || pg_temp.get('fails:p1a') || E'\n' || pg_temp.get('pl:p1a'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
     || 'Profit & Loss A/c | capital | Profit & Loss A/c | NULL | NULL | 25000.0000 | 25000.0000',
     'AC-15(a) p1a: Profit & Loss A/c with no parent → capital, reserved_group Profit & Loss A/c, no class issue, no C3; C1 passes; all 7 usable'),
    (2, pg_temp.get('map:p1b') || ' ' || pg_temp.get('ar:p1b') || E'\n' || pg_temp.get('fails:p1b') || E'\n' || pg_temp.get('pl:p1b'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
     || 'Profit & Loss A/c | capital | Profit & Loss A/c | NULL | NULL | 25000.0000 | 25000.0000',
     'AC-15(a) p1b: parent '''' (typed and data.PARENT "") reads as no parent → capital, group_name null'),
    (3, pg_temp.get('map:p1c') || ' ' || pg_temp.get('ar:p1c') || E'\n' || pg_temp.get('fails:p1c') || E'\n' || pg_temp.get('pl:p1c'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
     || 'Profit & Loss A/c | capital | Profit & Loss A/c | Primary | NULL | 25000.0000 | 25000.0000',
     'AC-15(a) p1c: parent Primary → capital, group_name Primary as given'),
    (4, pg_temp.get('map:p2') || ' ' || pg_temp.get('ar:p2') || E'\n' || pg_temp.get('fails:p2') || E'\n' || pg_temp.get('pl:p2')
        || E'\n' || pg_temp.get('c1:p2'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
     || 'Profit & Loss A/c | capital | Profit & Loss A/c | NULL | NULL | 25000.0000 | 26000.0000' || E'\n'
     || 'other C1 info profit_and_loss_closing ledger f-led-11 Profit & Loss A/c 26000.0000 25000.0000 1000.0000 {"lines": 0, "opening": 25000.0000, "lines_sum": 0}' || E'\n'
     || 'C1 other true 0',
     'AC-15(b) p2 (A3): closing ≠ opening + its own lines → no fail issue, all 7 areas as p1a; exactly one C1 issue: info profit_and_loss_closing in other (26,000/25,000/1,000, detail as ledger_closing); C1 other passes'),
    (5, pg_temp.get('map:p3') || ' ' || pg_temp.get('ar:p3') || E'\n' || pg_temp.get('fails:p3') || E'\n' || pg_temp.get('pl:p3')
        || E'\n' || pg_temp.get('c1:p3'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
     || 'Profit & Loss A/c | capital | Profit & Loss A/c | NULL | NULL | 25000.0000 | 0.0000' || E'\n'
     || 'other C1 info profit_and_loss_closing ledger f-led-11 Profit & Loss A/c 0.0000 25000.0000 -25000.0000 {"lines": 0, "opening": 25000.0000, "lines_sum": 0}' || E'\n'
     || 'C1 other true 0',
     'AC-15(c) p3 (A3): CLOSINGBALANCE absent → tally_closing_balance 0 ≠ 25,000 → no fail issue, all 7 areas as p1a; exactly one C1 issue: info profit_and_loss_closing in other (0/25,000/-25,000); C1 other passes'),
    (6, pg_temp.get('map:p4') || ' ' || pg_temp.get('ar:p4') || E'\n' || pg_temp.get('fails:p4') || E'\n' || pg_temp.get('pl:p4'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.six_f() || E'\n' || pg_temp.c3('f-led-11', 'Profit and Loss A/c', 'group_missing') || E'\n'
     || 'Profit and Loss A/c | NULL | NULL | NULL | group_missing | 25000.0000 | 25000.0000',
     'AC-15(d) p4: "Profit and Loss A/c" is not the built-in name → group_missing, C3 in all 6 ledger areas'),
    (7, pg_temp.get('map:p5') || ' ' || pg_temp.get('ar:p5') || E'\n' || pg_temp.get('fails:p5') || E'\n' || pg_temp.get('pl:p5'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.six_f() || E'\n' || pg_temp.c3('f-led-11', 'Profit & Loss A/c ', 'group_missing') || E'\n'
     || 'Profit & Loss A/c  | NULL | NULL | NULL | group_missing | 25000.0000 | 25000.0000',
     'AC-15(d) p5: a trailing space (untrimmed match) → group_missing, C3 in all 6 ledger areas'),
    (8, pg_temp.get('map:p6') || ' ' || pg_temp.get('ar:p6') || E'\n' || pg_temp.get('fails:p6') || E'\n' || pg_temp.get('pl:p6'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.six_f() || E'\n' || pg_temp.c3('f-led-11', 'Profit & Loss A/c', 'group_missing') || E'\n'
     || 'Profit & Loss A/c | NULL | NULL | Vanished Group (F) | group_missing | 25000.0000 | 25000.0000',
     'AC-15(e) p6: the built-in name under a named parent that is not found → group_missing, C3 in all 6'),
    (9, pg_temp.get('map:p7') || ' ' || pg_temp.get('ar:p7') || E'\n' || pg_temp.get('fails:p7') || E'\n' || pg_temp.get('pl:p7'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.six_f() || E'\n' || pg_temp.c3('f-led-11', 'Rent (P7)', 'group_missing') || E'\n'
     || 'Rent (P7) | NULL | NULL | NULL | group_missing | 25000.0000 | 25000.0000',
     'AC-15(f) p7: any other groupless ledger still fails C3 in all 6 (group_missing)'),
    (10, pg_temp.get('map:p8') || ' ' || pg_temp.get('ar:p8') || E'\n' || pg_temp.get('fails:p8') || E'\n' || pg_temp.get('pl:p8'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.six_f() || E'\n'
     || (select string_agg(format('%s C3 duplicate_name ledger %s Profit & Loss A/c NULL NULL NULL', a, l), E'\n' order by a, l)
           from unnest(array['bills', 'cash_bank', 'other', 'party_balances', 'purchases', 'sales']) a cross join unnest(array['f-led-11', 'f-led-12']) l) || E'\n'
     || 'Profit & Loss A/c | NULL | NULL | NULL | duplicate_name | 25000.0000 | 25000.0000' || E'\n'
     || 'Profit & Loss A/c | NULL | NULL | NULL | duplicate_name | 25000.0000 | 25000.0000',
     'AC-15(g) p8: two ledgers named Profit & Loss A/c → both duplicate_name (it wins over R10), C3 in all 6'),
    (11, pg_temp.get('map:p9') || ' ' || pg_temp.get('ar:p9') || E'\n' || pg_temp.get('fails:p9') || E'\n' || pg_temp.get('pl:p9'),
     'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
     || 'Profit & Loss A/c | capital | Capital Account | Capital Account | NULL | 25000.0000 | 25000.0000',
     'AC-15(h) p9: Profit & Loss A/c under an existing Capital Account group is classified by its group (reserved_group Capital Account), R10 not applied'),
    (12, pg_temp.get('map:p10') || ' ' || pg_temp.get('ar:p10') || E'\n' || pg_temp.get('fails:p10') || E'\n' || pg_temp.get('pl:p10')
         || E'\n' || pg_temp.get('c1:p10'),
     'loaded|ok|trusted ok|ok|mapped:changed|- 7 bills=t cash_bank=t other=f party_balances=t purchases=t sales=t stock=t' || E'\n'
     || 'other C1 unreadable_balance ledger f-led-11 Profit & Loss A/c NULL 25000.0000 NULL' || E'\n'
     || 'Profit & Loss A/c | capital | Profit & Loss A/c | NULL | NULL | 25000.0000 | NULL' || E'\n'
     || 'other C1 fail unreadable_balance ledger f-led-11 Profit & Loss A/c NULL 25000.0000 NULL {"closing_readable": false, "opening_readable": true}' || E'\n'
     || 'C1 other false 1',
     'AC-15(k) p10 (A3): an unreadable closing on the built-in Profit & Loss A/c still fails C1 unreadable_balance (expected null, actual 25,000, difference null) in other only; no info issue'),
    (13, pg_temp.get('map:p11') || ' ' || pg_temp.get('ar:p11') || E'\n' || pg_temp.get('fails:p11') || E'\n' || pg_temp.get('pl:p11')
         || E'\n' || pg_temp.get('c1:p11'),
     'loaded|ok|trusted ok|ok|mapped:changed|- 7 bills=t cash_bank=t other=f party_balances=t purchases=t sales=t stock=t' || E'\n'
     || 'other C1 ledger_closing ledger f-led-11 Profit & Loss A/c 26000.0000 25000.0000 1000.0000' || E'\n'
     || 'Profit & Loss A/c | capital | Capital Account | Capital Account | NULL | 25000.0000 | 26000.0000' || E'\n'
     || 'other C1 fail ledger_closing ledger f-led-11 Profit & Loss A/c 26000.0000 25000.0000 1000.0000 {"lines": 0, "opening": 25000.0000, "lines_sum": 0}' || E'\n'
     || 'C1 other false 1',
     'AC-15(l) p11 (A3): Profit & Loss A/c under a real Capital Account group with a closing that differs stays strict: C1 ledger_closing fail in other only; no info issue')
  ) s(o, got, want, what)
 order by s.o;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('fv:p1a'), 'C1:C1.v2 C2:C2.v1 C3:C3.v1 C4:C4.v1 C5:C5.v1 C6:C6.v1 C7:C7.v1 C8:C8.v1 C9:C9.v1',
          'AC-15 / R10(c) (A3): area other carries C1.v2 on p1a; every other C check stays .v1') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.get('map:pt') || ' ' || pg_temp.get('ar:pt') || E'\n' || pg_temp.get('fails:pt') || E'\n' || pg_temp.get('pl:pt'),
          'loaded|ok|trusted ok|ok|mapped:changed|- ' || pg_temp.all_t() || E'\nnone\n'
          || 'Retained Profit (F) | capital | Capital Account | Capital Account | NULL | 25000.0000 | 25000.0000',
          'AC-15(i) twin pt: the same ledger named Retained Profit (F) under Capital Account: capital, all 7 usable') end;
select case when pg_temp.hosted() then skip('hosted: never runs the metrics', 1)
  else is(pg_temp.get('calc:p1a'), pg_temp.get('calc:pt'),
          'AC-15(i): metrics.calc_values at 31 Dec 2026 for p1a equals its twin pt answer for answer (no figure reads this ledger)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the metrics', 1)
  else ok(split_part(pg_temp.get('calc:p1a'), E'\n', 1) ~ '^[1-9][0-9]*$',
          'AC-15(i) non-vacuity: calc_values returned rows for p1a (' || split_part(pg_temp.get('calc:p1a'), E'\n', 1) || ')') end;
select case when pg_temp.hosted() then skip('hosted: never runs the metrics', 1)
  else is(pg_temp.get('calc:p2'), pg_temp.get('calc:pt'),
          'AC-15(i), A3: metrics.calc_values for p2 (closing differs, area other now usable) equals the twin pt answer for answer') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.get('fv1:p2'), 'bills:C1.v2 cash_bank:C1.v2 other:C1.v2 party_balances:C1.v2 purchases:C1.v2 sales:C1.v2',
          'A3: C1 is C1.v2 in all 6 ledger areas') end;

-- ============================================================================================================
-- T: AC-11 tenancy and purge
-- ============================================================================================================
do $$ begin
  if not pg_temp.hosted() then
    perform pg_temp.put('t_a_sig', pg_temp.sig('d6c30000-0000-4000-8000-000000000001'));
    perform pg_temp.put('t_o9', pg_temp.load_f('o9') || '|' || pg_temp.pull() || ' ' || pg_temp.map());
    perform pg_temp.put('t_o9_rows', pg_temp.q($q$select concat_ws(' ',
        (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006' and kind = 'opening'),
        (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006' and alloc_no = 0),
        (select count(*) from cdm.bill where link_id = 'd6c30000-0000-4000-8000-000000000006'),
        (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006'))$q$));
    perform pg_temp.put('t_aib22', pg_temp.q($q$select cdm.purge_link('d6c30000-0000-4000-8000-000000000006')::text$q$) || '|'
                                    || pg_temp.as_role('replica_writer', $q$select cdm.purge_link('d6c30000-0000-4000-8000-000000000006')::text$q$));
    perform pg_temp.put('t_revoke', pg_temp.x($q$update app.source_consent set revoked_at = now(), revoked_by = 'a0000000-0000-4000-8000-000000000001'
                                                 where business_id = 'b6c30000-0000-4000-8000-000000000006' and revoked_at is null$q$));
    perform pg_temp.put('t_purge', pg_temp.pull());
    perform pg_temp.put('t_purged_rows', pg_temp.rows('d6c30000-0000-4000-8000-000000000006'));
    perform pg_temp.put('t_a_after', (pg_temp.sig('d6c30000-0000-4000-8000-000000000001') = pg_temp.get('t_a_sig'))::text);
    -- unlink: consent again, pull, map o9, then unlink and maintain()
    perform pg_temp.put('t_regrant', pg_temp.x($q$insert into app.source_consent (business_id, source_system, consent_text_version)
                                                  values ('b6c30000-0000-4000-8000-000000000006', 'tally', 'test-v1')$q$));
    perform pg_temp.put('t_o9b', pg_temp.pull() || ' ' || pg_temp.map());
    perform pg_temp.put('t_o9b_rows', pg_temp.q($q$select concat_ws(' ',
        (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006' and kind = 'opening'),
        (select count(*) from cdm.bill_allocation where link_id = 'd6c30000-0000-4000-8000-000000000006' and alloc_no = 0))$q$));
    perform pg_temp.put('t_unlink', pg_temp.x($q$update app.source_link set unlinked_at = now() where id = 'd6c30000-0000-4000-8000-000000000006'$q$)
                                    || ' ' || pg_temp.x('select src_tally.maintain()')
                                    || ' ' || pg_temp.q($q$select status || coalesce(' ' || error_sqlstate, '') from src_tally.replica_run
                                                          where id = (select max(id) from src_tally.replica_run)$q$));
    perform pg_temp.put('t_unlinked_rows', pg_temp.rows('d6c30000-0000-4000-8000-000000000006'));
  end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.get('t_o9') || ' ' || pg_temp.get('t_o9_rows'), 'loaded|ok|trusted ok|ok|mapped:changed|- 2 1 8 18',
          'AC-11 setup o9: F holds 2 opening and 1 synthetic allocation (8 bills, 18 allocations) before the purge') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.get('t_aib22'), 'ERROR AIB22|ERROR AIB22', 'AC-11: purge_link still raises AIB22 on a live link (as postgres and as replica_writer)') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.get('t_revoke') || ' ' || pg_temp.get('t_purge') || ' ' || pg_temp.get('t_purged_rows'), 'ok ok|purged 0|0|0|0|0|0|0|0|0|0',
          'AC-11: consent revoked → the next pull purges F: no cdm row left (opening and synthetic allocations too), no FK error from the bill delete') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.get('t_a_after'), 'true', 'AC-11: mapping and purging F (with opening rows) left every record row of stub A''s business unchanged (xmin)') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.get('t_regrant') || ' ' || pg_temp.get('t_o9b') || ' ' || pg_temp.get('t_o9b_rows'), 'ok ok|trusted ok|ok|mapped:new_link|- 2 1',
          'AC-11 setup: consent again, F (o9) landed and mapped afresh with its 2 opening and 1 synthetic rows') end;
select case when pg_temp.hosted() then skip('hosted: never runs a purge', 1)
  else is(pg_temp.get('t_unlink') || ' ' || pg_temp.get('t_unlinked_rows'), 'ok ok ok 0|0|0|0|0|0|0|0|0|0',
          'AC-11: unlink → maintain() (run ok) purges F''s cdm rows incl. opening and synthetic allocations') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;
select case when pg_temp.hosted() then skip('hosted: no run lock taken', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released') end;

select * from finish();
rollback;
