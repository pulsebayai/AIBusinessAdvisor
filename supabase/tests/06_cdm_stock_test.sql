-- 03b cdm stock (plan steps 17-19; spec §Stock, §Reconciliation checks S1-S7 and the stock parts of C4/C8/C9,
-- §Numbers, §Clarifications A1-3, A1-5, A1-7, A1-11; AC-5, AC-6 (f, g), AC-7, AC-13, AC-20; design/m12).
-- Three blocks, one per plan step, so the builder can go green one step at a time:
--   Block 1 (step 17, M12 tables + cdm.item_valuation + purge_link's item delete; red: has_table('cdm','item')):
--     shape of cdm.item and cdm.stock_movement (columns as design/m12, the 6 provenance columns NOT NULL, keys,
--     indexes, RLS + exactly one cdm_mapper_all policy, privileges, foreign keys; check constraints by behaviour),
--     cdm.item_valuation (signature, stable, invoker, search_path '', owner postgres, EXECUTE cdm_mapper only) and
--     its values on SEEDED rows (no mapping): Fixture F's Widget and Gadget with the oracle's 10 movements, at
--     30 Nov (opening only), 10 Dec, 17 Dec and 'infinity' = the oracle's hand values; unsupported costing → null
--     cost and value; zero or negative denominator with qty ≠ 0 → null; supported with qty 0 → value 0; an
--     unreadable opening value → null; another link's rows never count. Purge: cdm.purge_link (as replica_writer)
--     on an unlinked link removes its items (movements go with their vouchers) and leaves another link's item.
--   Block 2 (step 18, map_link stock increment 1; red: cdm.item count 0): base F mapped: the 2 items with literal
--     facts, the 10 stock_movement rows with literal signed quantity, value, kind, date, item and voucher (V23
--     delivery note, V24 receipt note, V25 stock journal included; V10 sales return +1; V11 purchase return −1);
--     AC-5 and AC-13 for item and stock_movement; cdm.item_valuation on the MAPPED rows at 10 Dec, 17 Dec and
--     'infinity' (AC-20: purchase return changes quantity and the average, sales return quantity only); a forced
--     re-run rewrites no item or movement (xmin); an edit (v8) keeps every id and rewrites only Widget; S1 (v7),
--     S2 (v3), S3 (f), S5 (v5, v6) fail with the item listed. Only S1, S2, S3 and S5 issues are asserted here (S4,
--     S6, S7 come with step 19), and no stock area answer (P2: stock stays not_built until step 19).
--   Block 3 (step 19, stock checks, version, publish; red: app.cdm_mapping_version() = '03a.1', stock not_built):
--     version '03b.1'; base F: all 7 areas usable, area_status all usable, today_checks = passed for a member,
--     70 area_check rows (A1-3) all passing, the stock area's rows C4, C8, C9, S1-S7 with literal counts, C4 and C8
--     in all 7 areas, no fail issue; AC-3 forced re-run writes no item, movement or area_result row; AC-6 g (S6 on
--     Widget only, stock only), v8 (S7 boundary: difference 101.29 = tolerance → passes) and v8x (101.30 → S7 fails:
--     expected 20,258.44, actual 20,157.14, difference 101.30; today_checks partial [stock]); v4 (S4, Widget FIFO,
--     never valued as average), v3, v5, v6, v7, f: stock fails and every other area stays usable, with the
--     named check's issue listing the item; e2 (C4 adds stock, A1-3); an in-test edit (V25 date null) fails C8 in
--     stock only (A1-11: a stock-only voucher touches no ledger area).
--   Block 4 (A1-17 (a)-(e), PR-3 review; tests first): in-test edits of the stub after load_f('base') (no new variant):
--     (a) a supported item that ends at quantity 0 with its opening value unreadable ("-1,000.00"), and with it absent
--     while the opening quantity is 2: S7 fails with the business issue unreadable_balance, expected = Tally's total,
--     actual and difference null; (b) two items off by +200 and −200
--     (each beyond the tolerance 100.79, totals equal) fail S7 on Σ|item difference|, and v8 / v8x stay at the same
--     boundary with detail.sum_abs_difference 101.29 (passes) / 101.30; (c) a negative running inward value (V11's
--     purchase return amount 40,000) gives Widget a null cost and value from 'infinity' (before the return: 21,266.67),
--     S7 no_cost_basis lists Widget; (d) a stock-moving line amount with 5 decimals (V24 −2,100.00001) fails S3 and
--     is not stored; 4 decimals (−2,100.0001) is stored exactly and passes; (e) 53 items without a value: S7's
--     detail.items_without_value lists 50 names, items_without_value_count = 53. Block end: base F again, clean.
-- Oracle (fixtures/source/fixture-f.sql header, spec §Test strategy 2), re-derived by hand by the tester for this
-- file (2026-12-24), no disagreement: Widget opening 5 / ₹9,000; at 10 Dec qty 10 = 5 + 10 − 2 − 2 − 1, inward
-- 15 / ₹29,000 → 19,333.33; at 17 Dec qty 10 (+1 sales return, −1 purchase return), inward 14 / ₹27,000 → 19,285.71;
-- closing 9 → 17,357.14. Gadget at 10 Dec 0 → 0; at 17 Dec 3 × 700 = 2,100.00; closing 4 × 700 = 2,800.00. Filed total
-- 20,157.14 (tolerance 100.79); v8 filed 20,258.43, tolerance round(101.29215, 2) = 101.29, difference 101.29 passes;
-- v8x filed 20,258.44, tolerance round(101.2922, 2) = 101.29, difference 101.30 fails.
-- Expected values are literals; never computed by cdm.* functions or SQL over cdm or the copy (only AC-13's md5
-- expression, which is the contract). Readings where the spec allows two are listed in plan.md's session log
-- (tester, steps 17-19); assertions avoid pinning the alternative they do not take where noted ("not pinned").
-- Conventions (plan §Steps): stub reset through `tally_source_admin_dsn_ci` first and last; the cdm run lock at
-- session level before any mapping, released at the end; mapping history filtered by trigger `test`; tenancy rows
-- in this rolled-back transaction. Business b66…06 → link d66…06 → stub company F (5c…06), open consent; block 1
-- uses b66…0a / d66…0a and b66…0b / d66…0b (no source company, no consent; deleted at the end of block 1).
-- Hosted dev (`app.test_target = 'hosted'`): the structure and privilege checks of block 1 run; every case that
-- writes or maps skips with the reason.
-- Every query that names an M12 object runs through pg_temp.q / as_role (dynamic SQL), so a missing object fails its
-- own named assertion instead of aborting the file.
begin;
select plan(75);

create temp table s_kv (k text primary key, v text) on commit drop;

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
  insert into pg_temp.s_kv values (p_k, p_v) on conflict (k) do update set v = excluded.v $$;
create function pg_temp.get(p_k text) returns text language sql stable as $$
  select coalesce((select v from pg_temp.s_kv where k = p_k), 'unset') $$;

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

-- Source access as replica_writer through a one-off connection from the admin DSN (never printed).
create function pg_temp.src(p_sql text) returns text language plpgsql as $$
declare r text; c text := current_setting('t06.admin_dsn', true);
begin
  set local role replica_writer;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink(c, p_sql) as t(x text);
  reset role;
  return r;
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;

create function pg_temp.load_f(p_variant text) returns text language sql as $$
  select pg_temp.src(format('select ''loaded'' from stub_admin.load_f(%L)', p_variant)) $$;

-- One DML statement at the stub (admin DSN; commits there): the number of rows it touched.
create function pg_temp.edit(p_sql text) returns text language sql as $$
  select pg_temp.src(format('with e as (%s returning 1) select count(*)::text from e', p_sql)) $$;

-- run_pull's result | F's status in that run.
create function pg_temp.pull() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) || '|'
      || coalesce(pg_temp.q($q$select status from src_tally.replica_company_run where link_id = 'd6600000-0000-4000-8000-000000000006'
                              and run_id = (select max(id) from src_tally.replica_run)$q$), 'NULL') $$;

-- plpgsql (never inlined): an assertion that maps and then reads in one statement must see the run it just made.
create function pg_temp.last_map_run() returns bigint language plpgsql volatile as $$
begin
  return (select coalesce(max(id), 0) from cdm.mapping_run where trigger = 'test');
end $$;

-- One run_mapping('test', p_force): '<returned>|<status of the run it recorded, or norun>|<F's link status:cause, or none>'.
create function pg_temp.map_f(p_force boolean) returns text language plpgsql as $$
declare v_before bigint := pg_temp.last_map_run(); v_after bigint; r text; st text; l text;
begin
  r := pg_temp.q(format('select cdm.run_mapping(%L, %L)', 'test', p_force));
  v_after := pg_temp.last_map_run();
  if v_after = v_before then
    return r || '|norun|none';
  end if;
  select status into st from cdm.mapping_run where id = v_after;
  select coalesce(string_agg(lr.status || ':' || lr.cause, ','), 'none') into l
    from cdm.mapping_link_run lr where lr.run_id = v_after and lr.link_id = 'd6600000-0000-4000-8000-000000000006';
  return r || '|' || st || '|' || l;
end $$;

-- load_f(variant), pull, map: 'loaded|ok|trusted ok|ok|mapped:changed' when all went as expected.
create function pg_temp.lpm(p_variant text) returns text language sql as $$
  select pg_temp.load_f(p_variant) || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false) $$;

-- load_f(base) + one edit at the stub, then pull and map: 'loaded <rows> <pull> <map>'.
create function pg_temp.base_edit_map(p_sql text) returns text language sql as $$
  select concat_ws(' ', pg_temp.load_f('base'), pg_temp.edit(p_sql), pg_temp.pull(), pg_temp.map_f(false)) $$;

-- true iff the latest test run mapped F.
create function pg_temp.mapped() returns boolean language plpgsql volatile as $$
begin
  return exists (select from cdm.mapping_link_run lr where lr.run_id = pg_temp.last_map_run()
                    and lr.link_id = 'd6600000-0000-4000-8000-000000000006' and lr.status = 'mapped');
end $$;

-- Columns of a relation in order: 'name type[ NN]', ', '-joined; 'missing' if absent.
create function pg_temp.cols(p_rel text) returns text language sql stable as $$
  select case when to_regclass(p_rel) is null then 'missing' else
    (select string_agg(a.attname || ' ' || format_type(a.atttypid, a.atttypmod) || case when a.attnotnull then ' NN' else '' end,
                       ', ' order by a.attnum)
       from pg_attribute a where a.attrelid = to_regclass(p_rel) and a.attnum > 0 and not a.attisdropped) end $$;

-- Privileges a role holds on a relation (effective), ','-joined in a fixed order; '-' if none; 'missing' if absent.
create function pg_temp.privs(p_role text, p_rel text) returns text language sql stable as $$
  select case when to_regclass(p_rel) is null then 'missing' else
    coalesce((select string_agg(p, ',' order by o) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                                                      'REFERENCES', 'TRIGGER']) with ordinality u(p, o)
               where has_table_privilege(p_role, to_regclass(p_rel), p)), '-') end $$;

-- One function's shape, as in 06_cdm_shape_test (null if the function does not exist).
create function pg_temp.fn(p_sig text) returns text language sql as $$
  select pg_temp.q(format($q$select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid),
      p.provolatile::text,
      case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end,
      p.proowner::regrole::text,
      case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                         where a.grantee = 0 and a.privilege_type = 'EXECUTE') then 'PUBLIC' else 'no PUBLIC' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'),
      'acl ' || coalesce((select string_agg(distinct a.grantee::regrole::text, ',') from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                           where a.privilege_type = 'EXECUTE' and a.grantee <> 0), 'none'),
      'rw ' || has_function_privilege('replica_writer', p.oid, 'EXECUTE'))
    from pg_proc p where p.oid = to_regprocedure(%L)$q$, p_sig)) $$;

-- cdm.item_valuation(link, date) as cdm_mapper, one row per item by name: 'name|qty|unit_cost (6 dp)|value'
-- (trim_scale only drops trailing zeros, so an unrounded value still shows); 'none' if no row.
create function pg_temp.val(p_link text, p_at text) returns text language sql as $$
  select pg_temp.as_role('cdm_mapper', format($q$select coalesce(string_agg(concat_ws('|', coalesce(i.name, 'unknown item'),
      coalesce(trim_scale(v.qty)::text, 'NULL'), coalesce(trim_scale(round(v.unit_cost, 6))::text, 'NULL'),
      coalesce(trim_scale(v.value)::text, 'NULL')), '; ' order by i.name collate "C"), 'none')
    from cdm.item_valuation(%L::uuid, %L::date) v left join cdm.item i on i.id = v.item_id$q$, p_link, p_at)) $$;

-- Local only: the stub admin DSN from Vault, read as postgres before any role switch. Never printed.
do $$ begin
  if not pg_temp.hosted() then
    perform set_config('t06.admin_dsn', coalesce((select decrypted_secret from vault.decrypted_secrets
                                                   where name = 'tally_source_admin_dsn_ci'), ''), true);
  end if;
end $$;

-- ============================================================================================================
-- Setup (local): run lock, stub reset, F's tenancy
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: no mapping runs, no run lock needed', 1)
  else is(pg_temp.x($$select set_config('lock_timeout', '10s', true); select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0));
                      select set_config('lock_timeout', '0', true)$$), 'ok',
          'cdm run lock taken at session level (local pg_cron cannot map during this file)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the start') end;

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$
    insert into app.business (id, name, sector, business_type, state_code) values
      ('b6600000-0000-4000-8000-000000000006', 'Stock Test F (test)', 'electronics', 'retailer', 'KA');
    insert into app.source_link (id, business_id, source_system, source_company_id, sector) values
      ('d6600000-0000-4000-8000-000000000006', 'b6600000-0000-4000-8000-000000000006', 'tally',
       '5c000000-0000-4000-8000-000000000006', 'electronics');
    insert into app.source_consent (business_id, source_system, consent_text_version) values
      ('b6600000-0000-4000-8000-000000000006', 'tally', 'test-v1')$$), 'ok',
    'setup: business b66…06 linked to stub company F with open consent') end;

-- ============================================================================================================
-- BLOCK 1 (plan step 17): M12 tables, cdm.item_valuation, purge_link removes items. No mapping.
-- ============================================================================================================
select has_table('cdm', 'item', 'Table cdm.item should exist');
select has_table('cdm', 'stock_movement', 'Table cdm.stock_movement should exist');

select is(pg_temp.cols('cdm.item'),
  'id uuid NN, business_id uuid NN, link_id uuid NN, source_system app.source_system NN, source_record_id text NN, '
  'ingested_at timestamp with time zone NN, source_updated_at timestamp with time zone NN, name text NN, stock_group text, '
  'base_unit text, costing_method text, costing_supported boolean NN, opening_qty numeric, opening_value numeric(20,4), '
  'tally_closing_qty numeric, tally_closing_value numeric(20,4)',
  'cdm.item columns as design/m12');
select is(pg_temp.cols('cdm.stock_movement'),
  'id uuid NN, business_id uuid NN, link_id uuid NN, source_system app.source_system NN, source_record_id text NN, '
  'ingested_at timestamp with time zone NN, source_updated_at timestamp with time zone NN, voucher_id uuid NN, line_no integer NN, '
  'date date, item_name text, item_id uuid, movement_kind text NN, quantity numeric NN, value numeric(20,4) NN, unit text, godown text',
  'cdm.stock_movement columns as design/m12');
select is(pg_temp.q($$select string_agg(t || ':' || (select count(*) from pg_attribute a where a.attrelid = to_regclass('cdm.' || t) and a.attnotnull
                                                       and a.attname in ('source_system', 'source_record_id', 'ingested_at', 'source_updated_at', 'business_id', 'link_id')),
                                        ' ' order by t) from unnest(array['item', 'stock_movement']) t$$),
  'item:6 stock_movement:6', 'AC-5: source_system, source_record_id, ingested_at, source_updated_at, business_id and link_id are NOT NULL on item and stock_movement');
select is(pg_temp.q($$select string_agg(format('%s %s(%s)', c.conrelid::regclass, c.contype,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n)), '; ' order by c.conrelid::regclass::text, c.contype, 3)
                     from pg_constraint c where c.conrelid in (to_regclass('cdm.item'), to_regclass('cdm.stock_movement')) and c.contype in ('p', 'u')$$),
  'cdm.item p(id); cdm.item u(link_id,source_record_id); cdm.stock_movement p(id); cdm.stock_movement u(link_id,source_record_id)',
  'AC-13: item and stock_movement have primary key (id) and unique (link_id, source_record_id)');
select is(pg_temp.q($$select coalesce(string_agg(i.indexname || ' ' || substring(i.indexdef from 'USING btree (\(.*\))$'), '; ' order by i.indexname), 'none')
                     from pg_indexes i where i.schemaname = 'cdm' and i.tablename in ('item', 'stock_movement')
                      and not exists (select from pg_constraint c where c.conname = i.indexname and c.connamespace = 'cdm'::regnamespace)$$),
  'item_link_name_idx (link_id, name); stock_movement_item_idx (link_id, item_id, date); stock_movement_voucher_idx (voucher_id)',
  'indexes as design/m12: item (link_id, name); stock_movement (link_id, item_id, date) and (voucher_id)');
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select relrowsecurity::text from pg_class where oid = to_regclass('cdm.' || t)), 'missing') || ':'
                       || coalesce((select string_agg(format('%s %s %s %s %s', policyname, cmd, roles::text, qual, with_check), ';' order by policyname)
                                      from pg_policies where schemaname = 'cdm' and tablename = t), 'none'), ' | ' order by t)
                     from unnest(array['item', 'stock_movement']) t$$),
  'item:true:cdm_mapper_all ALL {cdm_mapper} true true;metrics_job_read SELECT {metrics_job} true  | '
  'stock_movement:true:cdm_mapper_all ALL {cdm_mapper} true true;metrics_job_read SELECT {metrics_job} true ',
  'AC-4: RLS on item and stock_movement with exactly two policies, cdm_mapper_all (ALL, to cdm_mapper, using/check true) and 04a''s metrics_job_read (SELECT to metrics_job, true)');
select is(pg_temp.q($$select string_agg(t || ' ' || r || ':' || pg_temp.privs(r, 'cdm.' || t), ', ' order by t, o)
                     from unnest(array['item', 'stock_movement']) t
                    cross join unnest(array['anon', 'authenticated', 'service_role', 'replica_writer', 'cdm_mapper']) with ordinality u(r, o)$$),
  'item anon:-, item authenticated:-, item service_role:-, item replica_writer:-, item cdm_mapper:SELECT,INSERT,UPDATE,DELETE, '
  'stock_movement anon:-, stock_movement authenticated:-, stock_movement service_role:-, stock_movement replica_writer:-, '
  'stock_movement cdm_mapper:SELECT,INSERT,UPDATE,DELETE',
  'AC-4: anon, authenticated, service_role and replica_writer hold no privilege on item or stock_movement; cdm_mapper SIUD');
select is(pg_temp.q($$select string_agg(f, '; ' order by f collate "C") from (select format('%s(%s)>%s:%s', c.conrelid::regclass,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n), c.confrelid::regclass, c.confdeltype) f
                     from pg_constraint c where c.conrelid in (to_regclass('cdm.item'), to_regclass('cdm.stock_movement')) and c.contype = 'f') s$$),
  'cdm.item(business_id)>app.business:c; cdm.item(link_id)>app.source_link:c; '
  'cdm.stock_movement(business_id)>app.business:c; cdm.stock_movement(link_id)>app.source_link:c; cdm.stock_movement(voucher_id)>cdm.voucher:c',
  'foreign keys as design/m12: cascade from business, link and (movements) voucher; item_id has no foreign key');

select has_function('cdm', 'item_valuation', array['uuid', 'date'], 'Function cdm.item_valuation(uuid, date) should exist');
select is(pg_temp.fn('cdm.item_valuation(uuid,date)'),
  'p_link_id uuid, p_at date -> TABLE(item_id uuid, qty numeric, unit_cost numeric, value numeric)'
  '|s|invoker|sp ok|postgres|no PUBLIC|api none|acl cdm_mapper,metrics_job,postgres|rw false',
  'cdm.item_valuation: returns (item_id, qty, unit_cost, value), stable, invoker, search_path '''', owner postgres, EXECUTE cdm_mapper and metrics_job (04a) only, no PUBLIC');

-- Seeded rows (no mapping): link A = Fixture F's two items with the oracle's 10 movements (same dates, kinds, signed
-- quantities and values) plus 4 edge items; link B = one item and a movement that names link A's Widget id.
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($s$
    with b as (insert into app.business (id, name, sector, business_type, state_code) values
        ('b6600000-0000-4000-8000-00000000000a', 'Stock Valuation A (test)', 'electronics', 'retailer', 'KA'),
        ('b6600000-0000-4000-8000-00000000000b', 'Stock Valuation B (test)', 'electronics', 'retailer', 'KA') returning 1),
    l as (insert into app.source_link (id, business_id, source_system, source_company_id, sector)
          select v.id::uuid, v.b::uuid, 'tally', v.c::uuid, 'electronics' from (values
            ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', '5c660000-0000-4000-8000-00000000000a'),
            ('d6600000-0000-4000-8000-00000000000b', 'b6600000-0000-4000-8000-00000000000b', '5c660000-0000-4000-8000-00000000000b')) v(id, b, c)
          where (select count(*) from b) = 2 returning 1)
    select (select count(*) from b) || '|' || (select count(*) from l)$s$) || '|'
       || pg_temp.q($s$
    with it as (insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name,
                                      base_unit, costing_method, costing_supported, opening_qty, opening_value, tally_closing_qty, tally_closing_value)
          select md5(v.link || '|item|' || v.k)::uuid, v.biz::uuid, v.link::uuid, 'tally'::app.source_system, v.k, timestamptz '2026-12-23 13:00:00+00',
                 timestamptz '2026-12-23 12:30:00+00', v.name, 'Nos', v.cm, v.cm = 'Avg. Cost', v.oq, v.ov, null, null
            from (values
              ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-itm-W', 'Widget (F)', 'Avg. Cost', 5::numeric, 9000::numeric),
              ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-itm-G', 'Gadget (F)', 'Avg. Cost', 0, 0),
              ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-itm-U', 'Unsupported (F)', 'FIFO', 5, 9000),
              ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-itm-N', 'No Basis (F)', 'Avg. Cost', 0, 0),
              ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-itm-R', 'Negative Basis (F)', 'Avg. Cost', 0, 0),
              ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-itm-X', 'Unreadable (F)', 'Avg. Cost', 2, null),
              ('d6600000-0000-4000-8000-00000000000b', 'b6600000-0000-4000-8000-00000000000b', 's-itm-O', 'Other Link (F)', 'Avg. Cost', 1, 100)
            ) v(link, biz, k, name, cm, oq, ov) returning 1),
    mv(link, biz, vg, ln, d, k, kind, q, val) as (values
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-01', 1, date '2026-12-01', 's-itm-W', 'sales', -2::numeric, -10000::numeric),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-02', 1, date '2026-12-03', 's-itm-W', 'sales', -2, -10000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-05', 1, date '2026-12-08', 's-itm-W', 'sales', -1, -5000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-10', 1, date '2026-12-14', 's-itm-W', 'sales_return', 1, 5000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-11', 1, date '2026-12-15', 's-itm-W', 'purchase_return', -1, -2000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-12', 1, date '2026-12-02', 's-itm-W', 'purchase', 10, 20000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-23', 1, date '2026-12-18', 's-itm-G', 'delivery_note', -1, -1200),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-24', 1, date '2026-12-17', 's-itm-G', 'receipt_note', 3, 2100),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-25', 1, date '2026-12-19', 's-itm-W', 'stock_journal', -1, -2000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-25', 2, date '2026-12-19', 's-itm-G', 'stock_journal', 2, 2000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-31', 1, date '2026-12-02', 's-itm-U', 'purchase', 10, 20000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-32', 1, date '2026-12-01', 's-itm-N', 'sales', -2, -1000),
      ('d6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000a', 's-vch-33', 1, date '2026-12-01', 's-itm-R', 'purchase_return', -1, -500),
      -- link B: a movement whose item_id is link A's Widget (no FK on item_id): it must never count for either link
      ('d6600000-0000-4000-8000-00000000000b', 'b6600000-0000-4000-8000-00000000000b', 'o-vch-01', 1, date '2026-12-01', 's-itm-W', 'purchase', 100, 1)),
    vo as (insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, voucher_type,
                                    base_type, date, is_cancelled, is_optional, posts_ledgers, moves_stock)
           select distinct md5(link || '|voucher|' || vg)::uuid, biz::uuid, link::uuid, 'tally'::app.source_system, vg,
                  timestamptz '2026-12-23 13:00:00+00', timestamptz '2026-12-23 12:30:00+00', 'Stock Journal', 'Stock Journal', d, false, false, false, true
             from mv returning 1),
    sm as (insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, voucher_id,
                                           line_no, date, item_name, item_id, movement_kind, quantity, value, unit, godown)
           select md5(link || '|stock_movement|' || vg || ':I' || ln)::uuid, biz::uuid, link::uuid, 'tally'::app.source_system, vg || ':I' || ln,
                  timestamptz '2026-12-23 13:00:00+00', timestamptz '2026-12-23 12:30:00+00', md5(link || '|voucher|' || vg)::uuid, ln, d, k,
                  md5('d6600000-0000-4000-8000-00000000000a' || '|item|' || k)::uuid, kind, q, val, 'Nos', 'Main Store (F)'
             from mv where (select count(*) from vo) > 0 returning 1)
    select (select count(*) from it) || '|' || (select count(*) from vo) || '|' || (select count(*) from sm)$s$),
    '2|2|7|13|14',
    'setup: links A (d66…0a) and B (d66…0b); 7 items (6 on A), 13 vouchers (12 on A), 14 movements (13 on A: the oracle''s 10 + 3 edge cases; 1 on B)') end;

select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(concat_ws(' ',
    pg_temp.x($$insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                  voucher_id, line_no, movement_kind, quantity, value)
                values (gen_random_uuid(), 'b6600000-0000-4000-8000-00000000000a', 'd6600000-0000-4000-8000-00000000000a', 'tally', 'z:I1', now(), now(),
                        md5('d6600000-0000-4000-8000-00000000000a|voucher|s-vch-01')::uuid, 9, 'sales', -1, 0)$$),
    pg_temp.x($$insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                  voucher_id, line_no, movement_kind, quantity, value)
                values (gen_random_uuid(), 'b6600000-0000-4000-8000-00000000000a', 'd6600000-0000-4000-8000-00000000000a', 'tally', 'z:I2', now(), now(),
                        md5('d6600000-0000-4000-8000-00000000000a|voucher|s-vch-01')::uuid, 9, 'gift', -1, -1)$$),
    pg_temp.x($$insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name, costing_supported)
                values (gen_random_uuid(), 'b6600000-0000-4000-8000-00000000000a', 'd6600000-0000-4000-8000-00000000000a', 'tally', '', now(), now(), 'Blank (F)', false)$$),
    pg_temp.x($$insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name, costing_supported)
                values (gen_random_uuid(), 'b6600000-0000-4000-8000-00000000000a', 'd6600000-0000-4000-8000-00000000000a', 'tally', 's-itm-W', now(), now(), 'Twin (F)', false)$$),
    pg_temp.x($$insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                  voucher_id, line_no, movement_kind, quantity, value)
                values (gen_random_uuid(), 'b6600000-0000-4000-8000-00000000000a', 'd6600000-0000-4000-8000-00000000000a', 'tally', 'z:I3', now(), now(),
                        md5('d6600000-0000-4000-8000-00000000000a|voucher|s-vch-01')::uuid, 9, 'rejection_in', 1, 1)$$)),
  'ERROR 23514 ERROR 23514 ERROR 23514 ERROR 23505 ok',
  'checks as design/m12: a zero-value movement, an unknown movement_kind and an empty source_record_id are rejected; (link, source_record_id) is unique; a plain movement is accepted') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.x($$delete from cdm.stock_movement where source_record_id = 'z:I3'$$), 'ok', 'the accepted probe movement is removed again') end;

select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.val('d6600000-0000-4000-8000-00000000000a', '2026-11-30'),
          'Gadget (F)|0|NULL|0; Negative Basis (F)|0|NULL|0; No Basis (F)|0|NULL|0; Unreadable (F)|2|NULL|NULL; Unsupported (F)|5|NULL|NULL; Widget (F)|5|1800|9000',
          'item_valuation at 30 Nov (before every movement): opening only; Widget 5 × 9,000/5 = 9,000; qty 0 → value 0; unsupported or unreadable → null; every item listed') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.val('d6600000-0000-4000-8000-00000000000a', '2026-12-10'),
          'Gadget (F)|0|NULL|0; Negative Basis (F)|-1|NULL|NULL; No Basis (F)|-2|NULL|NULL; Unreadable (F)|2|NULL|NULL; Unsupported (F)|15|NULL|NULL; Widget (F)|10|1933.333333|19333.33',
          'item_valuation at 10 Dec: Widget 10 × 29,000/15 = 19,333.33, Gadget 0; zero (No Basis) or negative (Negative Basis) denominator with qty ≠ 0 → null; unsupported costing → null cost') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.val('d6600000-0000-4000-8000-00000000000a', '2026-12-17'),
          'Gadget (F)|3|700|2100; Negative Basis (F)|-1|NULL|NULL; No Basis (F)|-2|NULL|NULL; Unreadable (F)|2|NULL|NULL; Unsupported (F)|15|NULL|NULL; Widget (F)|10|1928.571429|19285.71',
          'item_valuation at 17 Dec: Widget 10 × 27,000/14 = 19,285.71 (sales return +1 qty only; purchase return −1 out of qty and value); Gadget 3 × 700 = 2,100.00') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.val('d6600000-0000-4000-8000-00000000000a', 'infinity'),
          'Gadget (F)|4|700|2800; Negative Basis (F)|-1|NULL|NULL; No Basis (F)|-2|NULL|NULL; Unreadable (F)|2|NULL|NULL; Unsupported (F)|15|NULL|NULL; Widget (F)|9|1928.571429|17357.14',
          'item_valuation at ''infinity'' (S7''s date): Widget 9 × 27,000/14 = 17,357.14 (stock journal −1 qty only), Gadget 4 × 700 = 2,800.00; link B''s movement never counts') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.val('d6600000-0000-4000-8000-00000000000b', 'infinity') || ' / ' || pg_temp.val('d6600000-0000-4000-8000-0000000000ff', 'infinity'),
          'Other Link (F)|1|100|100 / none',
          'item_valuation is per link: link B gives only its own item (a movement naming another link''s item id is ignored); an unknown link gives no row') end;

select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.x($$update app.source_link set unlinked_at = now() where id = 'd6600000-0000-4000-8000-00000000000a'$$) || '|'
          || pg_temp.as_role('replica_writer', $$select (cdm.purge_link('d6600000-0000-4000-8000-00000000000a') > 0)::text$$) || '|'
          || pg_temp.q($$select concat_ws('|',
               (select count(*) from cdm.item where link_id = 'd6600000-0000-4000-8000-00000000000a'),
               (select count(*) from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-00000000000a'),
               (select count(*) from cdm.voucher where link_id = 'd6600000-0000-4000-8000-00000000000a'),
               (select count(*) from cdm.item where link_id = 'd6600000-0000-4000-8000-00000000000b'),
               (select count(*) from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-00000000000b'))$$),
          'ok|true|0|0|0|1|1',
          'purge: cdm.purge_link (as replica_writer) on unlinked link A removes its items, movements and vouchers; link B''s item and movement stay') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.x($$delete from app.business where id in ('b6600000-0000-4000-8000-00000000000a', 'b6600000-0000-4000-8000-00000000000b')$$) || '|'
          || pg_temp.q($$select (select count(*) from cdm.item where link_id::text like 'd6600000-0000-4000-8000-00000000000_')
                         + (select count(*) from cdm.stock_movement where link_id::text like 'd6600000-0000-4000-8000-00000000000_')$$),
          'ok|0', 'block 1 cleanup: businesses A and B deleted (links, items, vouchers and movements cascade)') end;

-- ============================================================================================================
-- BLOCK 2 (plan step 18): items and stock movements of base F; S1, S2, S3, S5 (issues and area_check only).
-- ============================================================================================================
-- F's cdm.item rows: guid | name | base unit | costing | supported | opening qty | opening value | closing qty | closing value.
create function pg_temp.items() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', source_record_id, name, coalesce(base_unit, 'NULL'),
      coalesce(costing_method, 'NULL'), costing_supported::text, coalesce(trim_scale(opening_qty)::text, 'NULL'), coalesce(opening_value::text, 'NULL'),
      coalesce(trim_scale(tally_closing_qty)::text, 'NULL'), coalesce(tally_closing_value::text, 'NULL')), E'\n' order by source_record_id collate "C"), '')
    from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.base_items() returns text language sql immutable as $$
  select concat_ws(E'\n', '2',
    'f-itm-01 | Widget (F) | Nos | Avg. Cost | true | 5 | 9000.0000 | 9 | 17357.1400',
    'f-itm-02 | Gadget (F) | Nos | Avg. Cost | true | 0 | 0.0000 | 4 | 2800.0000') $$;

-- F's cdm.stock_movement rows: id | voucher guid (via voucher_id) | line | date | item name | item guid (via item_id) | kind |
-- signed quantity | value | unit | godown.
create function pg_temp.movements() returns text language sql as $$
  select pg_temp.q($q$select count(*) || E'\n' || coalesce(string_agg(concat_ws(' | ', m.source_record_id,
      coalesce((select v.source_record_id from cdm.voucher v where v.id = m.voucher_id), 'unknown id'), m.line_no::text,
      coalesce(m.date::text, 'NULL'), coalesce(m.item_name, 'NULL'),
      coalesce((select i.source_record_id from cdm.item i where i.id = m.item_id), case when m.item_id is null then 'NULL' else 'unknown id' end),
      m.movement_kind, trim_scale(m.quantity)::text, m.value::text, coalesce(m.unit, 'NULL'), coalesce(m.godown, 'NULL')),
      E'\n' order by m.source_record_id collate "C"), '')
    from cdm.stock_movement m where m.link_id = 'd6600000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.base_movements() returns text language sql immutable as $$
  select concat_ws(E'\n', '10',
    'f-vch-001:I1 | f-vch-001 | 1 | 2026-12-01 | Widget (F) | f-itm-01 | sales | -2 | -10000.0000 | Nos | Main Store (F)',
    'f-vch-002:I1 | f-vch-002 | 1 | 2026-12-03 | Widget (F) | f-itm-01 | sales | -2 | -10000.0000 | Nos | Main Store (F)',
    'f-vch-005:I1 | f-vch-005 | 1 | 2026-12-08 | Widget (F) | f-itm-01 | sales | -1 | -5000.0000 | Nos | Main Store (F)',
    'f-vch-010:I1 | f-vch-010 | 1 | 2026-12-14 | Widget (F) | f-itm-01 | sales_return | 1 | 5000.0000 | Nos | Main Store (F)',
    'f-vch-011:I1 | f-vch-011 | 1 | 2026-12-15 | Widget (F) | f-itm-01 | purchase_return | -1 | -2000.0000 | Nos | Main Store (F)',
    'f-vch-012:I1 | f-vch-012 | 1 | 2026-12-02 | Widget (F) | f-itm-01 | purchase | 10 | 20000.0000 | Nos | Main Store (F)',
    'f-vch-023:I1 | f-vch-023 | 1 | 2026-12-18 | Gadget (F) | f-itm-02 | delivery_note | -1 | -1200.0000 | Nos | Main Store (F)',
    'f-vch-024:I1 | f-vch-024 | 1 | 2026-12-17 | Gadget (F) | f-itm-02 | receipt_note | 3 | 2100.0000 | Nos | Main Store (F)',
    'f-vch-025:I1 | f-vch-025 | 1 | 2026-12-19 | Widget (F) | f-itm-01 | stock_journal | -1 | -2000.0000 | Nos | Main Store (F)',
    'f-vch-025:I2 | f-vch-025 | 2 | 2026-12-19 | Gadget (F) | f-itm-02 | stock_journal | 2 | 2000.0000 | Nos | Main Store (F)') $$;

-- Every `fail` issue of the latest test run for F (optionally only some check codes): area check issue_code
-- [lists <item> | does not list <item>: the item's name appears in subject_name or detail] expected actual difference.
create function pg_temp.sfails(p_codes text[], p_item text) returns text language sql as $$
  select case when not pg_temp.mapped() then 'no mapped run' else
  pg_temp.q(format($q$select coalesce(string_agg(concat_ws(' ', i.area, i.check_code, i.issue_code,
      case when %3$L::text is null then null
           when position(%3$L in coalesce(i.subject_name, '') || ' ' || i.detail::text) > 0 then 'lists ' || %3$L
           else 'does not list ' || %3$L end,
      coalesce(i.expected::text, 'NULL'), coalesce(i.actual::text, 'NULL'), coalesce(i.difference::text, 'NULL')),
      E'\n' order by i.area collate "C", i.check_code collate "C", i.issue_code collate "C", i.subject_record_id collate "C"), 'none')
    from cdm.check_issue i where i.run_id = %1$s and i.link_id = 'd6600000-0000-4000-8000-000000000006' and i.severity = 'fail'
     and (%2$L::text[] is null or i.check_code = any (%2$L::text[]))$q$, pg_temp.last_map_run(), p_codes, p_item)) end $$;

-- The latest test run's area_check rows of F in one area for some check codes: code:checked/failed/passed/abs_difference
-- ('*' for the checked count of the codes in p_unpinned: their subject set has two readings).
create function pg_temp.achecks(p_area text, p_codes text[], p_unpinned text[]) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(string_agg(check_code || ':' || case when check_code = any (%3$L::text[]) then '*' else checked_count::text end
                                                      || '/' || failed_count || '/' || passed::text || '/' || coalesce(abs_difference::text, 'NULL'),
                                                      ' ' order by check_code collate "C"), 'none')
                             from cdm.area_check where run_id = %4$s and link_id = 'd6600000-0000-4000-8000-000000000006'
                              and area = %1$L and check_code = any (%2$L::text[])$q$, p_area, p_codes, p_unpinned, pg_temp.last_map_run())) $$;

-- id:xmin of F's items, movements and area_result rows.
create function pg_temp.sx() returns text language sql as $$
  select pg_temp.q($q$select concat_ws(';',
      (select string_agg(source_record_id || '=' || id || ':' || xmin::text, ',' order by source_record_id) from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006'),
      (select string_agg(source_record_id || '=' || id || ':' || xmin::text, ',' order by source_record_id) from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-000000000006'),
      (select string_agg(area || ':' || xmin::text, ',' order by area) from app.area_result where link_id = 'd6600000-0000-4000-8000-000000000006'))$q$) $$;

-- 'guid=id' of F's items and movements (ids only).
create function pg_temp.sids() returns text language sql as $$
  select pg_temp.q($q$select (select string_agg(source_record_id || '=' || id, ',' order by source_record_id) from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006')
                          || ';' || (select string_agg(source_record_id || '=' || id, ',' order by source_record_id) from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-000000000006')$q$) $$;

-- This transaction's write counters on cdm.item, cdm.stock_movement and app.area_result.
create function pg_temp.wstats() returns text language sql as $$
  select pg_temp.q($q$select string_agg(schemaname || '.' || relname || '=' || n_tup_ins || '/' || n_tup_upd || '/' || n_tup_del, ' ' order by schemaname, relname)
                       from pg_stat_xact_user_tables
                      where (schemaname = 'cdm' and relname in ('item', 'stock_movement')) or (schemaname = 'app' and relname = 'area_result')$q$) $$;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.load_f('base') || '|' || pg_temp.pull() || ' ' || pg_temp.map_f(false), 'loaded|ok|trusted ok|ok|mapped:new_link',
          'block 2: base F loaded, pulled and mapped (cause new_link)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.items(), pg_temp.base_items(),
          'base F: 2 cdm.item rows with literal facts (base unit Nos, Avg. Cost supported; opening 5 / 9,000 and 0 / 0 (absent value, qty 0); filed closing 9 / 17,357.14 and 4 / 2,800.00, stock sign)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.movements(), pg_temp.base_movements(),
          'base F: 10 stock_movement rows: direction from the amount''s sign (quantity and value + in, − out), kind from the base (V5 Counter Sale → sales; V10 sales_return +1; V11 purchase_return −1; V23 delivery note, V24 receipt note, V25 stock journal included)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', i.source_record_id, i.source_system,
            (i.business_id = 'b6600000-0000-4000-8000-000000000006')::text, (i.link_id = 'd6600000-0000-4000-8000-000000000006')::text,
            to_char(i.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (i.ingested_at = (select m.ingested_at from src_tally.master m where m.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and m.guid = i.source_record_id))::text), E'\n' order by i.source_record_id collate "C")
          from cdm.item i where i.link_id = 'd6600000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n', 'f-itm-01 tally true true 2026-12-23 12:30:31 true', 'f-itm-02 tally true true 2026-12-23 12:30:32 true'),
     'AC-5 item: source_system tally, source_record_id = master guid, business and link; source_updated_at = the master''s synced_at, ingested_at = the landing row''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(concat_ws(' ', m.source_record_id, m.source_system,
            (m.business_id = 'b6600000-0000-4000-8000-000000000006')::text, (m.link_id = 'd6600000-0000-4000-8000-000000000006')::text,
            to_char(m.source_updated_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
            (m.ingested_at = (select s.ingested_at from src_tally.voucher s where s.source_company_id = '5c000000-0000-4000-8000-000000000006'
                                and s.guid = split_part(m.source_record_id, ':', 1)))::text), E'\n' order by m.source_record_id collate "C")
          from cdm.stock_movement m where m.link_id = 'd6600000-0000-4000-8000-000000000006'$q$),
     concat_ws(E'\n',
       'f-vch-001:I1 tally true true 2026-12-23 12:31:00 true',
       'f-vch-002:I1 tally true true 2026-12-23 12:32:00 true',
       'f-vch-005:I1 tally true true 2026-12-23 12:35:00 true',
       'f-vch-010:I1 tally true true 2026-12-23 12:40:00 true',
       'f-vch-011:I1 tally true true 2026-12-23 12:41:00 true',
       'f-vch-012:I1 tally true true 2026-12-23 12:42:00 true',
       'f-vch-023:I1 tally true true 2026-12-23 12:53:00 true',
       'f-vch-024:I1 tally true true 2026-12-23 12:54:00 true',
       'f-vch-025:I1 tally true true 2026-12-23 12:55:00 true',
       'f-vch-025:I2 tally true true 2026-12-23 12:55:00 true'),
     'AC-5 stock_movement: source_record_id = <voucher guid>:I<line>; source_updated_at and ingested_at = its voucher''s') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select (select count(*) filter (where id = md5('d6600000-0000-4000-8000-000000000006' || '|' || 'item' || '|' || source_record_id)::uuid)
                                 || '/' || count(*) from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006') || ' '
                         || (select count(*) filter (where id = md5('d6600000-0000-4000-8000-000000000006' || '|' || 'stock_movement' || '|' || source_record_id)::uuid
                                                       and voucher_id = md5('d6600000-0000-4000-8000-000000000006' || '|' || 'voucher' || '|' || split_part(source_record_id, ':', 1))::uuid
                                                       and item_id = md5('d6600000-0000-4000-8000-000000000006' || '|' || 'item' || '|'
                                                                         || case item_name when 'Widget (F)' then 'f-itm-01' when 'Gadget (F)' then 'f-itm-02' end)::uuid)
                                 || '/' || count(*) from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-000000000006')$q$),
          '2/2 10/10', 'AC-13 item and stock_movement: id = md5(link_id || ''|item|'' or ''|stock_movement|'' || source_record_id)::uuid; voucher_id and item_id = their records'' ids') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(concat_ws(' ; ', pg_temp.val('d6600000-0000-4000-8000-000000000006', '2026-12-10'), pg_temp.val('d6600000-0000-4000-8000-000000000006', '2026-12-17'),
                    pg_temp.val('d6600000-0000-4000-8000-000000000006', 'infinity')),
          'Gadget (F)|0|NULL|0; Widget (F)|10|1933.333333|19333.33 ; Gadget (F)|3|700|2100; Widget (F)|10|1928.571429|19285.71 ; '
          'Gadget (F)|4|700|2800; Widget (F)|9|1928.571429|17357.14',
          'AC-20: item_valuation on the mapped base F = the hand values at 10 Dec, 17 Dec and the closing (a purchase return changes qty and the average, a sales return qty only)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.achecks('stock', array['S1', 'S2', 'S3', 'S5'], array['S2']) || ' | ' || pg_temp.sfails(array['S1', 'S2', 'S3', 'S5'], null),
          'S1:0/0/true/NULL S2:*/0/true/NULL S3:10/0/true/NULL S5:0/0/true/NULL | none',
          'base F S1, S2, S3, S5 in stock (A1-3): S1 0 subjects (every line names a unique item), S3 the 10 stock-moving lines, S5 none; no fail issue') end;

do $$ begin
  if not pg_temp.hosted() then perform pg_temp.put('sx', pg_temp.sx()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.map_f(true) || ' ' || (split_part(pg_temp.sx(), ';', 1) || ';' || split_part(pg_temp.sx(), ';', 2)
                                         = split_part(pg_temp.get('sx'), ';', 1) || ';' || split_part(pg_temp.get('sx'), ';', 2))::text || ' '
          || pg_temp.q($q$select (select count(*) from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006') || '/'
                              || (select count(*) from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-000000000006')$q$),
          'ok|ok|mapped:forced true 2/10', 'AC-3/AC-13: a forced re-run on the unchanged copy keeps every item and movement row (id and xmin; 2 items, 10 movements)') end;

do $$ begin
  if not pg_temp.hosted() then perform pg_temp.put('sids', pg_temp.sids()); perform pg_temp.put('sx', pg_temp.sx()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.lpm('v8') || ' ' || (pg_temp.sids() = pg_temp.get('sids'))::text || ' '
          || pg_temp.q(format($q$select coalesce(string_agg(i.source_record_id, ',' order by i.source_record_id), 'none') || ' '
                                     || coalesce(string_agg(i.tally_closing_value::text, ',' order by i.source_record_id), '')
                                from cdm.item i where i.link_id = 'd6600000-0000-4000-8000-000000000006'
                                 and position(i.source_record_id || '=' || i.id || ':' || i.xmin::text in %L) = 0$q$, split_part(pg_temp.get('sx'), ';', 1))) || ' '
          || (split_part(pg_temp.sx(), ';', 2) = split_part(pg_temp.get('sx'), ';', 2))::text,
          'loaded|ok|trusted ok|ok|mapped:changed true f-itm-01 17458.4300 true',
          'AC-13: an edit (v8, Widget CLOSINGVALUE) keeps every item and movement id; only Widget is rewritten (closing value 17,458.43), movements untouched') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v7'), pg_temp.sfails(array['S1', 'S2', 'S3', 'S5'], 'Ghost Item (F)'),
                    pg_temp.achecks('stock', array['S1'], array[]::text[]),
                    pg_temp.q($q$select concat_ws(' | ', item_name, coalesce(item_id::text, 'NULL'), movement_kind, trim_scale(quantity)::text, value::text)
                                 from cdm.stock_movement where link_id = 'd6600000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-023:I1'$q$)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', 'stock S1 item_known lists Ghost Item (F) NULL NULL NULL',
                    'S1:1/1/false/NULL', 'Ghost Item (F) | NULL | delivery_note | -1 | -1200.0000'),
          'AC-20 unknown item (v7: V23 names Ghost Item (F)): S1 fails with the item listed (count-only: no figures); the movement is kept with item_id null') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v3'),
                    pg_temp.q($q$select concat_ws(' ', count(*) > 0, count(*) filter (where position('Gadget (F)' in coalesce(subject_name, '') || ' ' || detail::text) = 0),
                                                  bool_or(issue_code = 'unit_unsupported'), count(*) filter (where area <> 'stock'))
                                 from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006'
                                  and severity = 'fail' and check_code = 'S2'$q$),
                    pg_temp.sfails(array['S1', 'S3', 'S5'], null),
                    pg_temp.q($q$select passed::text from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006'
                                 and area = 'stock' and check_code = 'S2'$q$),
                    pg_temp.q($q$select base_unit from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006' and source_record_id = 'f-itm-02'$q$)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', 't 0 t 0', 'none', 'false', 'Box of 10 Nos'),
          'AC-20 compound unit (v3: Gadget BASEUNITS "Box of 10 Nos"): S2 fails in stock with unit_unsupported, every S2 issue lists Gadget (F); S1, S3, S5 silent') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('f'), pg_temp.sfails(array['S1', 'S2', 'S3', 'S5'], 'Gadget (F)'),
                    pg_temp.achecks('stock', array['S3'], array[]::text[]),
                    pg_temp.q($q$select count(*) || ' ' || count(*) filter (where source_record_id = 'f-vch-024:I1') from cdm.stock_movement
                                 where link_id = 'd6600000-0000-4000-8000-000000000006'$q$)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', 'stock S3 movement_value lists Gadget (F) NULL NULL NULL',
                    'S3:10/1/false/NULL', '9 0'),
          'AC-20 zero-value line (f: V24 amount 0): not stored (9 movements); S3 fails with Gadget (F) listed, 10 lines checked') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v5'), pg_temp.sfails(array['S1', 'S2', 'S3', 'S5'], 'Widget (F)'),
                    pg_temp.achecks('stock', array['S5'], array[]::text[]),
                    pg_temp.q($q$select count(*) || ' ' || count(*) filter (where source_record_id like 'f-vch-026:%') from cdm.stock_movement
                                 where link_id = 'd6600000-0000-4000-8000-000000000006'$q$)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', 'stock S5 voucher_kind lists Widget (F) NULL NULL NULL',
                    'S5:1/1/false/NULL', '10 0'),
          'AC-20 physical stock (v5: V26 Physical Stock, Widget): S5 fails (voucher_kind) with Widget (F) listed; no movement from it') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v6'), pg_temp.sfails(array['S1', 'S2', 'S3', 'S5'], 'Widget (F)'),
                    pg_temp.achecks('stock', array['S5'], array[]::text[]),
                    pg_temp.q($q$select count(*) || ' ' || count(*) filter (where source_record_id like 'f-vch-003:%') from cdm.stock_movement
                                 where link_id = 'd6600000-0000-4000-8000-000000000006'$q$)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', 'stock S5 unexpected_inventory lists Widget (F) NULL NULL NULL',
                    'S5:1/1/false/NULL', '10 0'),
          'AC-20 inventory line on a Receipt (v6: V3): S5 fails (unexpected_inventory) with Widget (F) listed; no movement from it') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('base'), pg_temp.items(), pg_temp.movements(), pg_temp.sfails(array['S1', 'S2', 'S3', 'S5'], null)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.base_items(), pg_temp.base_movements(), 'none'),
          'block 2 end: base F loaded, pulled and mapped again; items and movements as in the oracle, no S1/S2/S3/S5 issue') end;

-- ============================================================================================================
-- BLOCK 3 (plan step 19): S4, S6, S7, C4/C8 stock, version 03b.1, stock published from its checks.
-- Starts from block 2's end state: base F mapped.
-- ============================================================================================================
-- F's 7 area_result rows: '<count> area=t|f[/reason] …'.
create function pg_temp.ar() returns text language sql as $$
  select pg_temp.q($q$select count(*) || ' ' || string_agg(area || '=' || case when passed then 't' else 'f' end || coalesce('/' || reason, ''), ' '
                                                            order by area collate "C")
                       from app.area_result where link_id = 'd6600000-0000-4000-8000-000000000006'$q$) $$;

create function pg_temp.ar_stock_only() returns text language sql immutable as $$
  select '7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t stock=f' $$;
create function pg_temp.ar_all() returns text language sql immutable as $$
  select '7 bills=t cash_bank=t other=t party_balances=t purchases=t sales=t stock=t' $$;

-- 'true' iff some fail issue of the latest run is in area stock under p_code and lists p_item; then the set of areas
-- holding any fail issue.
create function pg_temp.has_issue(p_code text, p_item text) returns text language sql as $$
  select pg_temp.q(format($q$select (count(*) filter (where area = 'stock' and check_code = %L
                                                         and position(%L in coalesce(subject_name, '') || ' ' || detail::text) > 0) > 0)::text
                                  || ' ' || coalesce(string_agg(distinct area, ',' order by area), 'none')
                             from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006'
                              and severity = 'fail'$q$, p_code, p_item)) $$;

-- 03c (spec §Test strategy 3): exact per schema state: '03b.1' without bill_allocation_opening_check, '03c.2' with it
-- (03c A3 changes no table: its migration ships with M-03c-2's constraint already present, so 03c.1 is never final).
select is(pg_temp.q($$select app.cdm_mapping_version()$$),
  case when exists (select 1 from pg_constraint where conrelid = to_regclass('cdm.bill_allocation')
                      and conname = 'bill_allocation_opening_check') then '03c.2' else '03b.1' end,
  'M12: app.cdm_mapping_version() = ''03b.1'' (''03c.2'' once M-03c-2 adds bill_allocation_opening_check and 03c A3 bumps it)');

select case when pg_temp.hosted() then skip('hosted: no tenancy rows are written', 1)
  else is(pg_temp.x($$insert into app.membership (business_id, user_id, role)
                      values ('b6600000-0000-4000-8000-000000000006', 'a0000000-0000-4000-8000-000000000001', 'owner')$$), 'ok',
          'block 3 setup: Nexa owner a…01 (seeded, .test) is made a member of b66…06, so today_checks answers for it') end;

select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.ar() || ' | ' || pg_temp.q($q$select areas_passed::text from cdm.mapping_link_run where run_id = pg_temp.last_map_run()
                                                and link_id = 'd6600000-0000-4000-8000-000000000006'$q$),
          pg_temp.ar_all() || ' | 7', 'AC-7 base F (03b): all 7 area_result rows pass, stock no longer not_built; areas_passed 7') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(area || '=' || status || '/' || reason, ' ' order by area collate "C")
                       from app.area_status('b6600000-0000-4000-8000-000000000006')$q$),
          'bills=usable/ok cash_bank=usable/ok other=usable/ok party_balances=usable/ok purchases=usable/ok sales=usable/ok stock=usable/ok',
          'AC-7 base F (03b): area_status gives all 7 areas usable') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $q$select string_agg(checks_status || '|' || coalesce(reason, 'NULL') || '|'
                                                                     || coalesce(areas_checking::text, 'NULL'), ';')
                                                                   from metrics.today_checks('b6600000-0000-4000-8000-000000000006')$q$),
          'passed|NULL|{}', 'AC-7 base F (03b): today_checks for the member = passed, no reason, no area') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select count(*) || ' ' || count(*) filter (where not passed) || ' ' || count(*) filter (where area = 'stock')
                       from cdm.area_check where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006'$q$),
          '70 0 10', 'A1-3: 70 area_check rows per mapped link in 03b, all passing on base F; 10 in stock (C4, C8, C9, S1-S7)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.achecks('stock', array['C4', 'C8', 'C9', 'S1', 'S2', 'S3', 'S4', 'S5', 'S6', 'S7'], array['C8', 'S2']),
          'C4:0/0/true/NULL C8:*/0/true/NULL C9:16/0/true/NULL S1:0/0/true/NULL S2:*/0/true/NULL S3:10/0/true/NULL S4:2/0/true/NULL '
          'S5:0/0/true/NULL S6:2/0/true/NULL S7:1/0/true/NULL',
          'base F stock checks: C4 none unknown, C9 16, S3 10 lines, S4 the 2 items with movements, S6 2 items, S7 the business total; all pass') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.q($q$select string_agg(check_code || ':' || areas, ' ' order by check_code) from (
                         select check_code, string_agg(area, ',' order by area collate "C") areas from cdm.area_check
                          where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006' and check_code in ('C4', 'C8')
                          group by check_code) s$q$) || ' | ' || pg_temp.sfails(null, null),
          'C4:bills,cash_bank,other,party_balances,purchases,sales,stock C8:bills,cash_bank,other,party_balances,purchases,sales,stock | none',
          'A1-3 (03b): C4 and C8 reach stock as well as the 6 ledger areas; base F has no fail issue in any area') end;

do $$ begin
  if not pg_temp.hosted() then perform pg_temp.put('sx3', pg_temp.sx()); perform pg_temp.put('w3', pg_temp.wstats()); end if;
end $$;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(concat_ws(' ', pg_temp.map_f(true), (pg_temp.sx() = pg_temp.get('sx3'))::text, (pg_temp.wstats() = pg_temp.get('w3'))::text, pg_temp.ar()),
          'ok|ok|mapped:forced true true ' || pg_temp.ar_all(),
          'AC-3 (03b): a forced re-run on the unchanged copy writes no item, movement or area_result row (xmin and pg_stat_xact_user_tables)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('g'), pg_temp.ar(), pg_temp.sfails(null, 'Widget (F)'), pg_temp.achecks('stock', array['S6', 'S7'], array[]::text[])),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'stock S6 stock_qty lists Widget (F) NULL NULL NULL',
                    'S6:2/1/false/NULL S7:1/0/true/NULL'),
          'AC-6 g (Widget CLOSINGBALANCE 10 Nos): only stock fails, by S6 on Widget alone (quantities in detail, no figures, A1-5); S7 still passes') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v8'), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S7'], array[]::text[])),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_all(), 'none', 'S7:1/0/true/NULL'),
          'AC-20 S7 boundary (v8, A1-7): filed 20,258.43, computed 20,157.14, difference 101.29 = tolerance 101.29 → passes, all 7 usable') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v8x'), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S7'], array[]::text[])),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'stock S7 stock_value 20258.4400 20157.1400 101.3000',
                    'S7:1/1/false/101.3000'),
          'AC-20 S7 boundary (v8x, A1-7): filed 20,258.44, tolerance 101.29, difference 101.30 → S7 fails in stock only (expected = Tally''s total, actual = computed)') end;
select case when pg_temp.hosted() then skip('hosted: never runs the mapping', 1)
  else is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $q$select string_agg(checks_status || '|' || coalesce(reason, 'NULL') || '|'
                                                                     || coalesce(areas_checking::text, 'NULL'), ';')
                                                                   from metrics.today_checks('b6600000-0000-4000-8000-000000000006')$q$),
          'partial|check_failed|{stock}', 'v8x: today_checks for the member = partial, check_failed, [stock]') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v4'), pg_temp.ar(), pg_temp.has_issue('S4', 'Widget (F)'),
                    pg_temp.q($q$select costing_method || ' ' || costing_supported from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006'
                                 and source_record_id = 'f-itm-01'$q$),
                    pg_temp.val('d6600000-0000-4000-8000-000000000006', 'infinity')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock', 'FIFO false',
                    'Gadget (F)|4|700|2800; Widget (F)|9|NULL|NULL'),
          'AC-20 FIFO item (v4): only stock fails, S4 lists Widget (F); Widget not supported and never valued as average (null cost and value)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v3'), pg_temp.ar(), pg_temp.has_issue('S2', 'Gadget (F)')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock'),
          'AC-6/AC-20 v3 (compound unit): only stock fails, S2 lists Gadget (F); every other area usable') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v5'), pg_temp.ar(), pg_temp.has_issue('S5', 'Widget (F)')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock'),
          'AC-6/AC-20 v5 (physical stock voucher): only stock fails, S5 lists Widget (F)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v6'), pg_temp.ar(), pg_temp.has_issue('S5', 'Widget (F)')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock'),
          'AC-6/AC-20 v6 (inventory line on a Receipt): only stock fails, S5 lists Widget (F)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v7'), pg_temp.ar(), pg_temp.has_issue('S1', 'Ghost Item (F)')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock'),
          'AC-6/AC-20 v7 (unknown item): only stock fails, S1 lists Ghost Item (F)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('f'), pg_temp.ar(), pg_temp.has_issue('S3', 'Gadget (F)')),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock'),
          'AC-6 f (zero-value inventory line): only stock fails, S3 lists Gadget (F)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('e2'), pg_temp.ar(),
                    pg_temp.q($q$select count(*)::text from cdm.check_issue where run_id = pg_temp.last_map_run()
                                 and link_id = 'd6600000-0000-4000-8000-000000000006' and severity = 'fail' and area = 'stock'
                                 and check_code = 'C4' and subject_record_id = 'f-vch-005'$q$)),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', '7 bills=f cash_bank=t other=t party_balances=f purchases=t sales=f stock=f', '1'),
          'AC-6 e2 (03b): an unknown voucher type with inventory lines adds stock: C4 fails V5 in stock as well (sales, party_balances, bills, stock fail)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.base_edit_map($$update public.tally_vouchers set date = null where id = '5e000006-0000-4000-8000-000000000025'$$),
                    pg_temp.ar(),
                    pg_temp.q($q$select coalesce(string_agg(area || ' ' || coalesce(subject_record_id, 'NULL'), ',' order by area), 'none') from cdm.check_issue
                                 where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006'
                                   and severity = 'fail' and check_code = 'C8'$q$)),
          concat_ws(E'\n', 'loaded 1 ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'stock f-vch-025'),
          'C8 (03b) on a stock-only voucher: V25 (stock journal) without a date fails C8 in stock only (A1-11: it touches no ledger area)') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('base'), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.items(), pg_temp.movements()),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_all(), 'none', pg_temp.base_items(), pg_temp.base_movements()),
          'block 3 end: base F loaded, pulled and mapped again: all 7 areas pass, no fail issue, items and movements as in the oracle') end;

-- ============================================================================================================
-- BLOCK 4 (spec A1-17 (a)-(e), PR-3 review): in-test edits of the stub after load_f('base') (no variant exists).
-- Starts from block 3's end state: base F mapped. Hand values: base filed total 20,157.14, computed 20,157.14,
-- tolerance round(0.005 × 20,157.14, 2) = round(100.7857, 2) = 100.79.
-- ============================================================================================================
-- load_f(base), then each edit at the stub in order, then pull and map: 'loaded <rows> … <pull> <map>'.
create function pg_temp.base_edits_map(p_sqls text[]) returns text language plpgsql as $$
declare r text := pg_temp.load_f('base'); s text;
begin
  foreach s in array p_sqls loop
    r := r || ' ' || pg_temp.edit(s);
  end loop;
  return r || ' ' || pg_temp.pull() || ' ' || pg_temp.map_f(false);
end $$;

-- A stock item master for F, copied from Gadget's row (company, user, sync time) with the given guid, name and data.
create function pg_temp.item_sql(p_guid text, p_name text, p_data text) returns text language sql immutable as $$
  select format($e$insert into public.tally_masters (company_id, user_id, master_type, guid, name, parent, alter_id, is_deleted, data, synced_at)
                   select t.company_id, t.user_id, 'stock_item', %L, %L, 'Primary', 5099, false, %L::jsonb, t.synced_at
                     from public.tally_masters t where t.company_id = '5c000000-0000-4000-8000-000000000006' and t.guid = 'f-itm-02'$e$,
                p_guid, p_name, p_data) $$;

-- V25 (stock journal, no ledger lines) gains line 3: Spare (F) 2 Nos out, amount +1,000.
create function pg_temp.spare_line_sql() returns text language sql immutable as $$
  select $e$insert into public.tally_voucher_inventory_entries (voucher_id, user_id, line_no, stock_item, quantity, unit, rate, amount, godown,
                                                               batch_allocations, company_id)
            select e.voucher_id, e.user_id, 3, 'Spare (F)', 2, 'Nos', 500, 1000, e.godown, null, e.company_id
              from public.tally_voucher_inventory_entries e where e.voucher_id = '5e000006-0000-4000-8000-000000000025' and e.line_no = 1$e$ $$;

-- Spare (F)'s item row: name | opening qty | opening value | closing qty | closing value.
create function pg_temp.spare() returns text language sql as $$
  select pg_temp.q($q$select concat_ws(' | ', name, coalesce(trim_scale(opening_qty)::text, 'NULL'), coalesce(opening_value::text, 'NULL'),
                                       coalesce(trim_scale(tally_closing_qty)::text, 'NULL'), coalesce(tally_closing_value::text, 'NULL'))
                       from cdm.item where link_id = 'd6600000-0000-4000-8000-000000000006' and source_record_id = 'f-itm-03'$q$) $$;

-- detail.sum_abs_difference of the latest run's S7 stock_value issue (trailing zeros dropped), 'NULL' if absent.
create function pg_temp.s7_sum_abs() returns text language sql as $$
  select pg_temp.q($q$select string_agg(coalesce(trim_scale((detail ->> 'sum_abs_difference')::numeric)::text, 'NULL'), ',')
                       from cdm.check_issue where run_id = pg_temp.last_map_run() and link_id = 'd6600000-0000-4000-8000-000000000006'
                        and severity = 'fail' and check_code = 'S7' and issue_code = 'stock_value'$q$) $$;

-- (a) A1-17(a): Spare (F) opening 2 Nos, sold out by V25 line 3, filed closing 0 / 0.00. Hand: S6 2 − 2 = 0 = filed;
-- the item ends at 0, so its computed value is 0 whatever its cost; the opening value is unreadable or absent, so S7
-- fails with the business issue unreadable_balance: expected = Tally's total 17,357.14 + 2,800.00 + 0 = 20,157.14,
-- actual and difference null (A1-17(a)); abs_difference null (no non-null difference, A1-3). Every other area usable.
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edits_map(array[pg_temp.item_sql('f-itm-03', 'Spare (F)',
              '{"PARENT": "Primary", "BASEUNITS": "Nos", "OPENINGBALANCE": "2 Nos", "OPENINGVALUE": "-1,000.00", "CLOSINGBALANCE": "0 Nos", "CLOSINGVALUE": "0.00", "COSTINGMETHOD": "Avg. Cost"}'),
              pg_temp.spare_line_sql()]),
            pg_temp.spare(), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S6', 'S7'], array[]::text[])),
          concat_ws(E'\n', 'loaded 1 1 ok|trusted ok|ok|mapped:changed', 'Spare (F) | 2 | NULL | 0 | 0.0000', pg_temp.ar_stock_only(),
                    'stock S7 unreadable_balance 20157.1400 NULL NULL', 'S6:3/0/true/NULL S7:1/1/false/NULL'),
          'A1-17(a): an item ending at quantity 0 with an unreadable OPENINGVALUE ("-1,000.00") fails S7: one business issue unreadable_balance, expected 20,157.14, actual and difference null; stock only') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edits_map(array[pg_temp.item_sql('f-itm-03', 'Spare (F)',
              '{"PARENT": "Primary", "BASEUNITS": "Nos", "OPENINGBALANCE": "2 Nos", "CLOSINGBALANCE": "0 Nos", "CLOSINGVALUE": "0.00", "COSTINGMETHOD": "Avg. Cost"}'),
              pg_temp.spare_line_sql()]),
            pg_temp.spare(), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S6', 'S7'], array[]::text[])),
          concat_ws(E'\n', 'loaded 1 1 ok|trusted ok|ok|mapped:changed', 'Spare (F) | 2 | NULL | 0 | 0.0000', pg_temp.ar_stock_only(),
                    'stock S7 unreadable_balance 20157.1400 NULL NULL', 'S6:3/0/true/NULL S7:1/1/false/NULL'),
          'A1-17(a): an item ending at quantity 0 with OPENINGVALUE absent while its opening quantity is 2 fails S7 the same way (unreadable_balance, actual and difference null); stock only') end;

-- ------------------------------------------------------------------------------------------------------------
-- (b) A1-17(b) S7 on Σ over items of |filed − computed|.
-- Approved by Raja 2026-12-25 (spec A1-17(b)).
-- Hand: Widget filed 17,557.14 vs computed 17,357.14 → |+200.00|; Gadget filed 2,600.00 vs computed 2,800.00 →
-- |−200.00|; each > tolerance 100.79. Totals: filed 17,557.14 + 2,600.00 = 20,157.14 = computed 20,157.14, so the old
-- rule passes (difference 0). New rule: Σ|…| = 400.00 > 100.79 → fails; expected and actual stay the totals
-- (20,157.14 / 20,157.14), difference 0.00, detail.sum_abs_difference 400.00; abs_difference = |0| = 0 (A1-3).
-- v8 / v8x under the new rule (only Widget differs): Σ|…| = 101.29 ≤ round(0.005 × 20,258.43, 2) = 101.29 → passes;
-- 101.30 > round(0.005 × 20,258.44, 2) = 101.29 → fails, sum_abs_difference 101.30 (the boundary is unchanged).
-- ------------------------------------------------------------------------------------------------------------
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edit_map($$update public.tally_masters set data = jsonb_set(data, '{CLOSINGVALUE}',
                                      case guid when 'f-itm-01' then '"-17557.14"'::jsonb else '"-2600.00"'::jsonb end)
                                    where company_id = '5c000000-0000-4000-8000-000000000006' and guid in ('f-itm-01', 'f-itm-02')$$),
            pg_temp.q($q$select string_agg(tally_closing_value::text, ',' order by source_record_id) from cdm.item
                         where link_id = 'd6600000-0000-4000-8000-000000000006'$q$),
            pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S7'], array[]::text[]), pg_temp.s7_sum_abs()),
          concat_ws(E'\n', 'loaded 2 ok|trusted ok|ok|mapped:changed', '17557.1400,2600.0000', pg_temp.ar_stock_only(),
                    'stock S7 stock_value 20157.1400 20157.1400 0.0000', 'S7:1/1/false/0.0000', '400'),
          'A1-17(b): Widget +200.00 and Gadget −200.00 (each beyond 100.79, totals equal) cancel no more: S7 fails on Σ|item difference| 400.00; expected/actual the totals, difference 0') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v8'), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S7'], array[]::text[])),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_all(), 'none', 'S7:1/0/true/NULL'),
          'A1-17(b): v8 stays on the passing side: Σ|item difference| 101.29 = tolerance 101.29') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('v8x'), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S7'], array[]::text[]),
                    pg_temp.s7_sum_abs()),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'stock S7 stock_value 20258.4400 20157.1400 101.3000',
                    'S7:1/1/false/101.3000', '101.3'),
          'A1-17(b): v8x stays on the failing side: Σ|item difference| 101.30 > 101.29; detail.sum_abs_difference 101.30') end;
-- end of (b) ---------------------------------------------------------------------------------------------------

-- (c) A1-17(c): V11's purchase return amount 2,000 → 40,000 (Widget 1 out, value −40,000). Hand: by 14 Dec (before
-- the return) qty 5 + 10 − 2 − 2 − 1 + 1 = 11, inward 15 / ₹29,000 → 1,933.333333, value 11 × 29,000/15 = 21,266.67;
-- at 'infinity' inward qty 5 + 10 − 1 = 14 > 0 but inward value 9,000 + 20,000 − 40,000 = −11,000 < 0 → null cost and
-- value (never −785.71 a unit); Gadget unchanged 4 × 700 = 2,800. S7 fails with no_cost_basis naming Widget.
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edit_map($$update public.tally_voucher_inventory_entries set amount = 40000
                                    where voucher_id = '5e000006-0000-4000-8000-000000000011' and line_no = 1$$),
            pg_temp.q($q$select trim_scale(quantity)::text || ' ' || value::text from cdm.stock_movement
                         where link_id = 'd6600000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-011:I1'$q$),
            pg_temp.val('d6600000-0000-4000-8000-000000000006', '2026-12-14'),
            pg_temp.val('d6600000-0000-4000-8000-000000000006', 'infinity'),
            pg_temp.ar(),
            pg_temp.q($q$select (count(*) > 0)::text from cdm.check_issue where run_id = pg_temp.last_map_run()
                         and link_id = 'd6600000-0000-4000-8000-000000000006' and severity = 'fail' and area = 'stock' and check_code = 'S7'
                         and issue_code = 'no_cost_basis' and position('Widget (F)' in coalesce(subject_name, '') || ' ' || detail::text) > 0$q$)),
          concat_ws(E'\n', 'loaded 1 ok|trusted ok|ok|mapped:changed', '-1 -40000.0000',
                    'Gadget (F)|0|NULL|0; Widget (F)|11|1933.333333|21266.67',
                    'Gadget (F)|4|700|2800; Widget (F)|9|NULL|NULL', pg_temp.ar_stock_only(), 'true'),
          'A1-17(c): a negative running inward value (purchase return 40,000) gives a null cost and value (no_cost_basis on Widget in S7); before the return the average stands') end;

-- (d) A1-17(d): V24's inventory amount with 5 decimals (−2,100.00001) fails S3 for Gadget and is not stored (a stored
-- row would be rounded to numeric(20,4)); 9 movements. Its companion with 4 decimals (−2,100.0001) is stored exactly
-- (value 2,100.0001) and every check passes (Gadget 4 × 2,100.0001/3 = 2,800.000133 → 2,800.00 = filed).
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edit_map($$update public.tally_voucher_inventory_entries set amount = -2100.00001
                                    where voucher_id = '5e000006-0000-4000-8000-000000000024' and line_no = 1$$),
            pg_temp.ar(), pg_temp.has_issue('S3', 'Gadget (F)'), pg_temp.achecks('stock', array['S3'], array[]::text[]),
            pg_temp.q($q$select count(*) || ' ' || count(*) filter (where source_record_id = 'f-vch-024:I1') from cdm.stock_movement
                         where link_id = 'd6600000-0000-4000-8000-000000000006'$q$)),
          concat_ws(E'\n', 'loaded 1 ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), 'true stock', 'S3:10/1/false/NULL', '9 0'),
          'A1-17(d): a stock-moving line amount with 5 decimals (−2,100.00001) fails S3 with Gadget (F) listed and is not stored rounded (not stored)') end;
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edit_map($$update public.tally_voucher_inventory_entries set amount = -2100.0001
                                    where voucher_id = '5e000006-0000-4000-8000-000000000024' and line_no = 1$$),
            pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.achecks('stock', array['S3'], array[]::text[]),
            pg_temp.q($q$select value::text from cdm.stock_movement
                         where link_id = 'd6600000-0000-4000-8000-000000000006' and source_record_id = 'f-vch-024:I1'$q$)),
          concat_ws(E'\n', 'loaded 1 ok|trusted ok|ok|mapped:changed', pg_temp.ar_all(), 'none', 'S3:10/0/true/NULL', '2100.0001'),
          'A1-17(d) boundary: 4 decimals (−2,100.0001) are stored exactly and pass S3; all 7 areas usable') end;

-- (e) A1-17(e): 53 items "Bulk 01 (F)" … "Bulk 53 (F)", each opening 1 Nos with no OPENINGVALUE (so no value), filed
-- closing 1 Nos / 10.00, no movements (S2, S4, S6 pass). S7's business issue lists at most 50 of them in
-- detail.items_without_value (50 distinct Bulk names) and items_without_value_count = 53; actual null.
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n',
            pg_temp.base_edit_map($e$insert into public.tally_masters (company_id, user_id, master_type, guid, name, parent, alter_id, is_deleted, data, synced_at)
                select t.company_id, t.user_id, 'stock_item', 'f-itm-b' || lpad(g::text, 2, '0'), 'Bulk ' || lpad(g::text, 2, '0') || ' (F)', 'Primary',
                       6000 + g, false,
                       '{"PARENT": "Primary", "BASEUNITS": "Nos", "OPENINGBALANCE": "1 Nos", "CLOSINGBALANCE": "1 Nos", "CLOSINGVALUE": "-10.00", "COSTINGMETHOD": "Avg. Cost"}'::jsonb,
                       t.synced_at
                  from public.tally_masters t cross join generate_series(1, 53) g
                 where t.company_id = '5c000000-0000-4000-8000-000000000006' and t.guid = 'f-itm-02'$e$),
            pg_temp.ar(),
            pg_temp.q($q$select concat_ws(' ', count(*), max(jsonb_array_length(i.detail -> 'items_without_value')),
                                          coalesce(max(i.detail ->> 'items_without_value_count'), 'NULL'),
                                          bool_and((select bool_and(x ~ '^Bulk [0-9]{2} \(F\)$') and count(distinct x) = count(*)
                                                      from jsonb_array_elements_text(i.detail -> 'items_without_value') x))::text,
                                          coalesce(max(i.actual::text), 'NULL'))
                         from cdm.check_issue i where i.run_id = pg_temp.last_map_run() and i.link_id = 'd6600000-0000-4000-8000-000000000006'
                          and i.severity = 'fail' and i.check_code = 'S7' and i.detail ? 'items_without_value'$q$)),
          concat_ws(E'\n', 'loaded 53 ok|trusted ok|ok|mapped:changed', pg_temp.ar_stock_only(), '1 50 53 true NULL'),
          'A1-17(e): 53 items without a value: S7 detail.items_without_value lists 50 distinct names, items_without_value_count 53') end;

select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(concat_ws(E'\n', pg_temp.lpm('base'), pg_temp.ar(), pg_temp.sfails(null, null), pg_temp.items(), pg_temp.movements()),
          concat_ws(E'\n', 'loaded|ok|trusted ok|ok|mapped:changed', pg_temp.ar_all(), 'none', pg_temp.base_items(), pg_temp.base_movements()),
          'block 4 end: base F loaded, pulled and mapped again: all 7 areas pass, no fail issue, items and movements as in the oracle') end;

-- ============================================================================================================
-- End
-- ============================================================================================================
select case when pg_temp.hosted() then skip('hosted: never touches the source stub', 1)
  else is(pg_temp.src($$select 'reset' from stub_admin.reset()$$), 'reset', 'stub reset at the end') end;
select case when pg_temp.hosted() then skip('hosted: no run lock was taken', 1)
  else is(pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), true, 'cdm run lock released') end;

select * from finish();
rollback;
