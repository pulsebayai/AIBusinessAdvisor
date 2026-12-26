-- 04a metrics-and-gates, plan steps 7 (M2a: books_start, calc_ledger, calc_bills) and 8 (M2b: calc_stock, calc_values;
-- calc_gates is in 07_metrics_gates_test.sql): spec AC-2 to AC-7 (values only) and AC-15 (inputs), §Formulas, §Rules,
-- §Clarifications A2; plan §Interfaces.
-- Oracle: Company M and its hand-worked answers (supabase/tests/fixtures/metrics/company-m{,.answers,.variants}.psql;
-- fixtures/metrics/company-m*.sql are symlinks to them). Nothing here restates an answer: every expected value is read
-- from company_m_answer, company_m_comparison or the variant tables.
-- Loading: `\ir fixtures/metrics/…` relative to this file. `supabase test db` mounts only supabase/tests into its
--   pg_prove container (checked 2026-12-25: `\ir ../../fixtures/…` is "No such file"), so the canonical files live
--   under supabase/tests/fixtures/ with the extension .psql, which pg_prove does not run as tests.
-- Which function returns which code (plan §Interfaces, read from metric_definition so it has one source): calc_stock =
--   current codes whose areas include stock (stock, cost of goods sold, margin, stock days); calc_bills = codes whose
--   areas include bills (and not stock); calc_ledger = the rest, including possible_duplicates (no area).
-- Comparison rules (AC-2): rows are compared as sets both ways (missing, extra and duplicate rows are named); unit inr
--   = round(value, 2) equals the answer; count exact; days and percent within 0.1; a null answer needs a null value and
--   inputs.reason equal to the answer's reason. Business rows have subject_kind 'business' and subject_id ''.
-- Each variant runs in its own subtransaction (a PL/pgSQL block that applies change_sql, takes its diagnostic and
--   rolls back), so variants never see each other and pgTAP's own result rows are never rolled back.
-- Isolation: company X (business b4a0…058, link 14a0…058) shares no row with M and is loaded before every
--   calculation, so the M comparisons also prove X's rows never enter M's figures; X's own figures are checked once.
-- A missing function fails its own named assertions (errors are caught and shown as 'ERROR <sqlstate> <message>').
-- Hosted dev (`app.test_target = 'hosted'`): the 7 structure checks run; everything that loads Company M skips.
begin;
select plan(66);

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

-- One function's shape: '<arguments> -> <result>|<definer|invoker>|<sp ok|sp missing>|<owner>|<PUBLIC|no PUBLIC>
-- |api <API roles with effective EXECUTE, or none>'.
create function pg_temp.shape(p_sig text) returns text language sql as $$
  select pg_temp.q(format($q$select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid),
      case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end,
      p.proowner::regrole::text,
      case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                         where a.grantee = 0 and a.privilege_type = 'EXECUTE') then 'PUBLIC' else 'no PUBLIC' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'))
    from pg_proc p where p.oid = to_regprocedure(%L)$q$, p_sig)) $$;

-- ============================================================================================================
-- Structure (also on hosted): the 6 M2 functions (plan §Interfaces) and the CREATE grant taken back
-- ============================================================================================================
select is(pg_temp.shape('metrics.books_start(uuid)'),
  'p_link_id uuid -> date|definer|sp ok|metrics_job|no PUBLIC|api none',
  'shape: metrics.books_start(p_link_id) returns date; definer, search_path '''', owner metrics_job, no EXECUTE for PUBLIC or API roles');
select is(pg_temp.shape(f || '(uuid,date)'),
  'p_link_id uuid, p_at date -> TABLE(code text, subject_kind text, subject_id text, value numeric, inputs jsonb)|definer|sp ok|metrics_job|no PUBLIC|api none',
  'shape: ' || f || '(p_link_id, p_at) returns (code, subject_kind, subject_id, value, inputs); definer, search_path '''', owner metrics_job, no EXECUTE for PUBLIC or API roles')
  from unnest(array['metrics.calc_ledger', 'metrics.calc_bills', 'metrics.calc_stock', 'metrics.calc_values']) with ordinality u(f, o)
 order by o;
select is(pg_temp.shape('metrics.calc_gates(uuid,date)'),
  'p_link_id uuid, p_at date -> TABLE(gate metrics.gate, state metrics.gate_state, reason text, measures jsonb)|definer|sp ok|metrics_job|no PUBLIC|api none',
  'shape: metrics.calc_gates(p_link_id, p_at) returns (gate, state, reason, measures); definer, search_path '''', owner metrics_job, no EXECUTE for PUBLIC or API roles');
select is(pg_temp.q($$select has_schema_privilege('metrics_job', 'metrics', 'CREATE')::text$$), 'false',
  'metrics_job has no CREATE on schema metrics after M2 (granted only while the functions are created)');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: Company M is written rows (rolled back); only the structure checks run on hosted', 59);
\else
set local client_min_messages = warning;
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/company-m.answers.psql
\ir fixtures/metrics/company-m.variants.psql

-- ---- Company X: a second business and link sharing nothing with M ---------------------------------------------------
-- Books from 1 Mar 2026 (a capital journal that nets to 0). One credit sale of 1,000 (no GST) on 20 May to customer XC, bill X-1 due 25 May (overdue at
-- 31 May); one item, 5 in opening stock at 100 each, 1 sold. Its own figures at 31 May: sales mtd 1,000, receivables
-- 1,000, overdue 1,000, stock 400, cash and bank 1,000 (opening cash only).
insert into app.business (id, name, sector, business_type, state_code, created_at, updated_at) values
  ('b4a00000-0000-4000-8000-000000000058', 'Company X Electronics (M)', 'electronics', 'distributor', 'KA',
   '2026-01-01 10:00:00+05:30', '2026-01-01 10:00:00+05:30');
insert into app.source_link (id, business_id, source_system, source_company_id, sector, linked_at) values
  ('14a00000-0000-4000-8000-000000000058', 'b4a00000-0000-4000-8000-000000000058', 'tally',
   'c4a00000-0000-4000-8000-000000000058', 'electronics', '2026-01-10 10:00:00+05:30');
insert into app.source_consent (id, business_id, source_system, consent_text_version, granted_at, granted_by) values
  ('d4a00000-0000-4000-8000-000000000058', 'b4a00000-0000-4000-8000-000000000058', 'tally', 'test-v1',
   '2026-01-10 10:00:00+05:30', 'a0000000-0000-4000-8000-000000000001');
insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
                               last_trusted_at, trusted_as_of) values
  ('14a00000-0000-4000-8000-000000000058', 'b4a00000-0000-4000-8000-000000000058', 3002, '2026-05-31 18:35:00+05:30',
   'trusted', '2026-05-31 18:30:00+05:30', '2026-05-31 18:35:00+05:30', '2026-05-31 18:30:00+05:30');
insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status,
                               src_fingerprint, published_run_id, published_version, published_at,
                               mapped_replica_run_id, mapped_as_of) values
  ('14a00000-0000-4000-8000-000000000058', 'b4a00000-0000-4000-8000-000000000058', 3002, 4002,
   '2026-05-31 18:36:00+05:30', 'mapped', '{}'::jsonb, 4002, app.cdm_mapping_version(), '2026-05-31 18:36:00+05:30',
   3002, '2026-05-31 18:30:00+05:30');
insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
select '14a00000-0000-4000-8000-000000000058', 'b4a00000-0000-4000-8000-000000000058', a, true, null, 0, 4002,
       '2026-05-31 18:36:00+05:30'
  from unnest(array['sales','purchases','party_balances','bills','cash_bank','stock','other']) a;
insert into cdm.ledger (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                        name, group_name, reserved_group, account_class, class_issue, opening_balance,
                        tally_closing_balance, is_bill_wise, default_credit_days, gstin_state)
select x.id::uuid, 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058', 'tally', x.src,
       '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', x.name, x.grp, x.grp, x.cls, null, x.opening,
       x.closing, x.bw, x.days, null
  from (values
    ('4a110000-0000-4000-8000-000000000001', 'X-L-CAP',   'Capital (X)',   'Capital Account', 'capital', 1500.00, 1500.00, false, null),
    ('4a110000-0000-4000-8000-000000000002', 'X-L-CASH',  'Cash (X)',      'Cash-in-Hand',    'cash',   -1000.00, -1000.00, false, null),
    ('4a110000-0000-4000-8000-000000000005', 'X-L-SALES', 'Sales (X)',     'Sales Accounts',  'sales',      0.00,  1000.00, false, null),
    ('4a110000-0000-4000-8000-000000000021', 'X-L-XC',    'Customer (X)',  'Sundry Debtors',  'customer',   0.00, -1000.00, true,  5)
  ) x(id, src, name, grp, cls, opening, closing, bw, days);
insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name,
                      stock_group, base_unit, costing_method, costing_supported, opening_qty, opening_value,
                      tally_closing_qty, tally_closing_value)
values ('4a210000-0000-4000-8000-000000000001', 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058',
        'tally', 'X-I-1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Widget (X)', 'Electronics (X)', 'Nos',
        'Avg. Cost', true, 5, 500, 4, 400);
insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                         voucher_type, base_type, voucher_number, date, party_ledger_name, party_ledger_id, amount,
                         is_cancelled, is_optional, posts_ledgers, moves_stock)
values ('4a310000-0000-4000-8000-000000000001', 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058',
        'tally', 'X-V01', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Sales', 'Sales', 'X-01',
        '2026-05-20', 'Customer (X)', '4a110000-0000-4000-8000-000000000021', 1000, false, false, true, true),
       ('4a310000-0000-4000-8000-000000000002', 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058',
        'tally', 'X-V02', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30', 'Journal', 'Journal', 'X-02',
        '2026-03-01', null, null, 100, false, false, true, false);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                              voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class,
                              is_own_transfer)
select x.id::uuid, 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058', 'tally',
       'X-V02:L' || x.ln, '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       '4a310000-0000-4000-8000-000000000002', x.ln, date '2026-03-01', 'Capital (X)',
       '4a110000-0000-4000-8000-000000000001', x.amount, x.amount < 0, 'other', false
  from (values ('4a410000-0000-4000-8000-000000000021', 1, -100.00), ('4a410000-0000-4000-8000-000000000022', 2, 100.00)) x(id, ln, amount);
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                              voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class,
                              is_own_transfer)
select x.id::uuid, 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058', 'tally',
       'X-V01:L' || x.ln, '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
       '4a310000-0000-4000-8000-000000000001', x.ln, date '2026-05-20', x.lname, x.lid::uuid, x.amount, x.amount < 0,
       x.cls, false
  from (values ('4a410000-0000-4000-8000-000000000011', 1, 'Customer (X)', '4a110000-0000-4000-8000-000000000021', -1000.00, 'party'),
               ('4a410000-0000-4000-8000-000000000012', 2, 'Sales (X)',    '4a110000-0000-4000-8000-000000000005',  1000.00, 'sales')
  ) x(id, ln, lname, lid, amount, cls);
insert into cdm.bill (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                      party_ledger_id, bill_name, origin, bill_date, credit_days, due_date, due_date_origin,
                      original_amount, open_amount)
values ('4a510000-0000-4000-8000-000000000001', 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058',
        'tally', 'X-L-XC:B:X-1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
        '4a110000-0000-4000-8000-000000000021', 'X-1', 'new_ref', '2026-05-20', 5, '2026-05-25', 'party_default',
        -1000, -1000);
insert into cdm.bill_allocation (id, business_id, link_id, source_system, source_record_id, ingested_at,
                                 source_updated_at, voucher_id, voucher_line_id, party_ledger_id, bill_id, kind,
                                 bill_name, date, amount, alloc_no)
values ('4a610000-0000-4000-8000-000000000111', 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058',
        'tally', 'X-V01:L1:A1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
        '4a310000-0000-4000-8000-000000000001', '4a410000-0000-4000-8000-000000000011',
        '4a110000-0000-4000-8000-000000000021', '4a510000-0000-4000-8000-000000000001', 'new_ref', 'X-1', '2026-05-20',
        -1000, 1);
insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at,
                                source_updated_at, voucher_id, line_no, date, item_name, item_id, movement_kind,
                                quantity, value, unit, godown)
values ('4a710000-0000-4000-8000-000000000011', 'b4a00000-0000-4000-8000-000000000058', '14a00000-0000-4000-8000-000000000058',
        'tally', 'X-V01:I1', '2026-05-31 18:34:00+05:30', '2026-05-31 18:34:00+05:30',
        '4a310000-0000-4000-8000-000000000001', 1, '2026-05-20', 'Widget (X)', '4a210000-0000-4000-8000-000000000001',
        'sales', -1, -1000, 'Nos', 'Main Location');
reset client_min_messages;

-- ---- Harness ---------------------------------------------------------------------------------------------------------
create temp table got (tag text not null, as_of_date date not null, code text, subject_kind text, subject_id text,
  value numeric, inputs jsonb);
create temp table want (as_of_date date, code text, subject_kind text, subject_id text, value numeric, reason text);

-- Current codes of one function group (see header): 'ledger', 'bills', 'stock', or 'all'.
create function pg_temp.codes(p_group text) returns text[] language sql stable as $$
  select coalesce(array_agg(code order by code), '{}') from metrics.metric_definition
   where is_current and case p_group
     when 'stock' then 'stock' = any (areas)
     when 'bills' then 'bills' = any (areas) and not 'stock' = any (areas)
     when 'ledger' then not ('stock' = any (areas) or 'bills' = any (areas))
     else true end $$;

-- Run metrics.<p_fn>(p_link, d) for each date into got under p_tag; '' or the errors.
create function pg_temp.load(p_tag text, p_fn text, p_link uuid, p_dates date[]) returns text language plpgsql as $$
declare d date; errs text := '';
begin
  delete from pg_temp.got where tag = p_tag and as_of_date = any (p_dates);
  foreach d in array p_dates loop
    begin
      execute format('insert into pg_temp.got select %L, %L::date, r.code, r.subject_kind, r.subject_id, r.value, r.inputs
                        from metrics.%I(%L::uuid, %L::date) r', p_tag, d, p_fn, p_link, d);
    exception when others then
      errs := errs || format('ERROR metrics.%s(link, %s): %s %s; ', p_fn, d, sqlstate, sqlerrm);
    end;
  end loop;
  return errs;
end $$;

-- Expected rows: company_m_answer at the dates for the codes, with a variant's rows replacing (or adding) by key.
create function pg_temp.set_want(p_dates date[], p_codes text[], p_variant text) returns void language plpgsql as $$
begin
  delete from pg_temp.want;
  insert into pg_temp.want
  select coalesce(v.as_of_date, a.as_of_date), coalesce(v.code, a.code), coalesce(v.subject_kind, a.subject_kind),
         coalesce(v.subject_id, a.subject_id), case when v.code is null then a.value else v.value end,
         case when v.code is null then a.reason else v.reason end
    from (select * from pg_temp.company_m_answer where as_of_date = any (p_dates) and code = any (p_codes)) a
    full join (select * from pg_temp.company_m_variant_answer
                where variant = p_variant and as_of_date = any (p_dates) and code = any (p_codes)) v
      on v.as_of_date = a.as_of_date and v.code = a.code and v.subject_kind = a.subject_kind and v.subject_id = a.subject_id;
end $$;

-- AC-2 tolerance by the definition's unit.
create function pg_temp.near(p_code text, p_got numeric, p_want numeric) returns boolean language sql stable as $$
  select case when p_want is null then p_got is null
              when p_got is null then false
              else case (select unit from metrics.metric_definition where code = p_code and is_current)
                     when 'inr' then round(p_got, 2) = p_want
                     when 'count' then p_got = p_want
                     else abs(p_got - p_want) <= 0.1 end end $$;

-- got[p_tag] against want: '' or 'dup …; missing …; extra …; wrong …' (first 40, then a count).
-- A want row with a null value and a null reason checks only that the value is null.
create function pg_temp.diff(p_tag text) returns text language sql stable as $$
  with g as (select * from pg_temp.got where tag = p_tag),
  lines as (
    select 1 o, format('dup %s %s/%s/%s x%s', as_of_date, code, subject_kind, subject_id, count(*)) l
      from g group by as_of_date, code, subject_kind, subject_id having count(*) > 1
    union all
    select 2, format('missing %s %s/%s/%s want %s', w.as_of_date, w.code, w.subject_kind, w.subject_id,
                     coalesce(w.value::text, 'null ' || coalesce(w.reason, '')))
      from pg_temp.want w
     where not exists (select from g where g.as_of_date = w.as_of_date and g.code = w.code
                          and g.subject_kind = w.subject_kind and g.subject_id = w.subject_id)
    union all
    select 3, format('extra %s %s/%s/%s got %s', g.as_of_date, g.code, g.subject_kind, coalesce(g.subject_id, 'NULL'),
                     coalesce(g.value::text, 'null ' || coalesce(g.inputs->>'reason', '(no reason)')))
      from g
     where not exists (select from pg_temp.want w where g.as_of_date = w.as_of_date and g.code = w.code
                          and g.subject_kind = w.subject_kind and g.subject_id = w.subject_id)
    union all
    select 4, format('wrong %s %s/%s/%s got %s want %s', w.as_of_date, w.code, w.subject_kind, w.subject_id,
                     coalesce(g.value::text, 'null ' || coalesce(g.inputs->>'reason', '(no reason)')),
                     coalesce(w.value::text, 'null ' || coalesce(w.reason, '')))
      from g join pg_temp.want w on g.as_of_date = w.as_of_date and g.code = w.code
                                and g.subject_kind = w.subject_kind and g.subject_id = w.subject_id
     where not pg_temp.near(w.code, g.value, w.value)
        or (w.value is null and w.reason is not null and (g.inputs->>'reason') is distinct from w.reason))
  select coalesce(string_agg(l, '; ' order by o, l) filter (where rn <= 40)
                  || case when count(*) > 40 then format('; (+%s more)', count(*) - 40) else '' end, '')
    from (select *, row_number() over (order by o, l) rn from lines) x $$;

-- Load one function for Company M (or p_link) at the dates and compare with the (variant's) answers for its group.
create function pg_temp.cmp(p_tag text, p_fn text, p_dates date[], p_group text, p_variant text default null,
                            p_link uuid default '14a00000-0000-4000-8000-00000000004d') returns text language plpgsql as $$
declare e text;
begin
  e := pg_temp.load(p_tag, p_fn, p_link, p_dates);
  if e <> '' then return e; end if;
  perform pg_temp.set_want(p_dates, pg_temp.codes(p_group), p_variant);
  return pg_temp.diff(p_tag);
end $$;

-- Apply a variant in a subtransaction, evaluate p_check (returns text), roll the variant back, return the text.
create function pg_temp.in_variant(p_variant text, p_check text) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute (select change_sql from pg_temp.company_m_variant where name = p_variant);
    execute p_check into r;
    raise exception using errcode = 'T0R01';
  exception
    when sqlstate 'T0R01' then null;
    when others then r := format('ERROR in variant %s: %s %s', p_variant, sqlstate, sqlerrm);
  end;
  return r;
end $$;

-- Rounded display for named assertions: inr 2 places, count 0, days and percent 1.
create function pg_temp.r(p_code text, p_v numeric) returns text language sql stable as $$
  select case (select unit from metrics.metric_definition where code = p_code and is_current)
           when 'inr' then round(p_v, 2)::text when 'count' then round(p_v, 0)::text else round(p_v, 1)::text end $$;
-- 'code=value …' for the codes from got (any of p_tags) at one date and subject; 'missing' / 'null/<reason>'.
create function pg_temp.fmt(p_tags text[], p_date date, p_codes text[], p_kind text default 'business',
                            p_id text default '') returns text language sql stable as $$
  select string_agg(c || '=' || case when g.found is null then 'missing'
                                     when g.value is null then 'null/' || coalesce(g.inputs->>'reason', '?')
                                     else pg_temp.r(c, g.value) end, ' ' order by c)
    from unnest(p_codes) c
    left join lateral (select true found, value, inputs from pg_temp.got
                        where tag = any (p_tags) and as_of_date = p_date and code = c and subject_kind = p_kind
                          and subject_id = p_id limit 1) g on true $$;
-- The same from the answers (a variant's row replacing M's).
create function pg_temp.fmt_want(p_date date, p_codes text[], p_variant text default null,
                                 p_kind text default 'business', p_id text default '') returns text language sql stable as $$
  select string_agg(c || '=' || case when a.found is null then 'missing'
                                     when a.value is null then 'null/' || coalesce(a.reason, '?')
                                     else pg_temp.r(c, a.value) end, ' ' order by c)
    from unnest(p_codes) c
    left join lateral (select true found, x.value, x.reason from (
                         select 1 o, value, reason from pg_temp.company_m_variant_answer
                          where variant = p_variant and as_of_date = p_date and code = c and subject_kind = p_kind and subject_id = p_id
                         union all
                         select 2, value, reason from pg_temp.company_m_answer
                          where as_of_date = p_date and code = c and subject_kind = p_kind and subject_id = p_id) x
                        order by x.o limit 1) a on true $$;

-- Load several functions ('<tag>:<fn>') for one link and date, then format codes (separate statements, so the
-- formatting sees the loaded rows).
create function pg_temp.lf(p_specs text[], p_link uuid, p_date date, p_codes text[], p_kind text default 'business',
                           p_id text default '') returns text language plpgsql as $$
declare s text; e text := '';
begin
  foreach s in array p_specs loop
    e := e || pg_temp.load(split_part(s, ':', 1), split_part(s, ':', 2), p_link, array[p_date]);
  end loop;
  return e || pg_temp.fmt(array(select split_part(x, ':', 1) from unnest(p_specs) x), p_date, p_codes, p_kind, p_id);
end $$;

-- ============================================================================================================
-- Oracle sanity (green before code by design: checks the fixture, not the functions)
-- ============================================================================================================
select is((select string_agg(d || ':' || n, ' ' order by d) from (
             select a.as_of_date d, count(*) filter (where a.code = any (pg_temp.codes('all')))
                    || '/' || count(*) || '/' || (select count(*) from metrics.metric_definition where is_current) n
               from pg_temp.company_m_answer a where a.subject_kind = 'business' group by a.as_of_date) x),
  '2026-03-31:35/35/35 2026-04-30:35/35/35 2026-05-31:35/35/35',
  'oracle: company_m_answer has one business row per current definition at each of the 3 dates (fixture check)');

-- ============================================================================================================
-- books_start (step 7)
-- ============================================================================================================
select is(pg_temp.q($$select metrics.books_start('14a00000-0000-4000-8000-00000000004d')::text$$), '2026-01-15',
  'books_start(M) = earliest posting voucher, 2026-01-15 (the cancelled copy and stock-only vouchers do not count)');

-- ============================================================================================================
-- AC-2: each function on company M at D1 2026-05-31, D2 2026-04-30, D3 2026-03-31 (steps 7 and 8)
-- ============================================================================================================
select is(pg_temp.cmp(f || ':' || d, 'calc_' || f, array[d::date], f), '',
  format('AC-2 calc_%s on company M at %s equals the hand-worked answers (%s metrics; sets both ways)', f, d,
         case f when 'values' then 'all current' else f end))
  from unnest(array['ledger', 'bills', 'stock', 'values']) with ordinality fu(f, fo)
 cross join unnest(array['2026-05-31', '2026-04-30', '2026-03-31']) with ordinality du(d, dor)
 order by fo, dor;

-- calc_values: exactly one business row per current definition at each date (A1: refresh_link raises otherwise).
select is((select coalesce(string_agg(format('%s %s x%s', d, code, n), '; ' order by d, code), '') from (
             select d, c.code, (select count(*) from pg_temp.got g where g.tag = 'values:' || d and g.as_of_date = d::date
                                   and g.code = c.code and g.subject_kind = 'business') n
               from unnest(array['2026-05-31', '2026-04-30', '2026-03-31']) d
              cross join unnest(pg_temp.codes('all')) c(code)) x where n <> 1)
          || coalesce((select string_agg(format('; %s unknown code %s', g.as_of_date, g.code), '')
                         from pg_temp.got g where g.tag like 'values:%' and g.subject_kind = 'business'
                          and not g.code = any (pg_temp.codes('all'))), ''),
  '', 'calc_values returns exactly one business row per current definition at each date, and no other business code');

-- The three parts are disjoint and their union is calc_values (same rows, values and inputs).
select is((select case when (select count(distinct split_part(tag, ':', 1)) from pg_temp.got
                              where split_part(tag, ':', 1) in ('ledger', 'bills', 'stock')
                                and tag in (select f || ':' || d from unnest(array['ledger', 'bills', 'stock']) f,
                                            unnest(array['2026-05-31', '2026-04-30', '2026-03-31']) d)) < 3
                        then 'not every part returned rows'
                        else coalesce((select string_agg(format('%s in %s', code, parts), '; ' order by code) from (
                               select code, string_agg(distinct split_part(tag, ':', 1), '+') parts from pg_temp.got
                                where split_part(tag, ':', 1) in ('ledger', 'bills', 'stock') group by code
                               having count(distinct split_part(tag, ':', 1)) > 1) x), '') end),
  '', 'calc_ledger, calc_bills and calc_stock are disjoint (no code from two of them)');
select is((with parts as (select as_of_date, code, subject_kind, subject_id, value, inputs from pg_temp.got
                           where split_part(tag, ':', 1) in ('ledger', 'bills', 'stock')),
                 whole as (select as_of_date, code, subject_kind, subject_id, value, inputs from pg_temp.got
                            where split_part(tag, ':', 1) = 'values'),
                 a as (select * from parts except all select * from whole),
                 b as (select * from whole except all select * from parts)
           select case when not exists (select from whole) then 'calc_values returned no rows'
                       else coalesce((select string_agg(format('only in parts %s %s/%s/%s', as_of_date, code, subject_kind, subject_id), '; ') from a), '')
                         || coalesce((select string_agg(format('only in calc_values %s %s/%s/%s', as_of_date, code, subject_kind, subject_id), '; ') from b), '') end),
  '', 'calc_values = calc_ledger ∪ calc_bills ∪ calc_stock at the 3 dates (rows, values and inputs)');

-- Isolation: X's own figures from its own link (M's comparisons above already ran with X loaded).
select is(pg_temp.lf(array['x:calc_ledger', 'x-b:calc_bills', 'x-s:calc_stock'], '14a00000-0000-4000-8000-000000000058',
                     '2026-05-31', array['cash_bank_balance', 'net_sales_mtd', 'overdue_receivables', 'receivables', 'stock_value']),
  'cash_bank_balance=1000.00 net_sales_mtd=1000.00 overdue_receivables=1000.00 receivables=1000.00 stock_value=400.00',
  'isolation: company X''s link gives X''s own figures only, and none of X''s rows enter M''s (M''s comparisons ran with X loaded)');

-- ============================================================================================================
-- Audit fixes (AC-3 to AC-7), named so a failure says which one broke
-- ============================================================================================================
select is(pg_temp.fmt(array['bills:2026-05-31'], '2026-05-31', array['payables_overdue', 'payables_due_7d', 'payables_unmatched']),
          pg_temp.fmt_want('2026-05-31', array['payables_overdue', 'payables_due_7d', 'payables_unmatched']),
  'AC-3 (audit 1): payables overdue, due in 7 days and the on-account amount are three separate values at 31 May');
select is((select pg_temp.fmt(array['bills:2026-05-31'], '2026-05-31', array['days_to_pay'], 'party', '4a100000-0000-4000-8000-000000000022')
                  || ' above30=' || coalesce((value > 30)::text, 'missing')
             from (select (select value from pg_temp.got where tag = 'bills:2026-05-31' and code = 'days_to_pay'
                             and subject_kind = 'party' and subject_id = '4a100000-0000-4000-8000-000000000022') value) x),
          pg_temp.fmt_want('2026-05-31', array['days_to_pay'], null, 'party', '4a100000-0000-4000-8000-000000000022') || ' above30=true',
  'AC-4 (audit 2): Bharat paid in 30 days but has a 90-day-old overdue bill, so days_to_pay is above 30; its open bill not yet due is left out');
select is(pg_temp.fmt(array['ledger:2026-05-31'], '2026-05-31', array['possible_duplicates']),
          pg_temp.fmt_want('2026-05-31', array['possible_duplicates']),
  'AC-5 (audit 3): three identical payments are one possible-duplicate group');
select is(pg_temp.in_variant('duplicate_pair',
            $$select pg_temp.lf(array['v-dup:calc_ledger'], '14a00000-0000-4000-8000-00000000004d', '2026-05-31',
                                array['possible_duplicates'])$$),
          pg_temp.fmt_want('2026-05-31', array['possible_duplicates'], 'duplicate_pair'),
  'AC-5 (audit 3): an identical pair is also one group (variant duplicate_pair)');
select is(pg_temp.in_variant('stock_only_purchase',
            $$select pg_temp.lf(array['v-ac6:calc_stock'], '14a00000-0000-4000-8000-00000000004d', '2026-05-31',
                                array['cogs_90d', 'cogs_mtd', 'gross_profit_90d', 'gross_profit_mtd', 'gross_margin_pct_90d',
                                      'gross_margin_pct_mtd'])$$),
          pg_temp.fmt_want('2026-05-31', array['cogs_90d', 'cogs_mtd', 'gross_profit_90d', 'gross_profit_mtd',
                                               'gross_margin_pct_90d', 'gross_margin_pct_mtd']),
  'AC-6 (audit 5): a purchase that only builds stock leaves cost of goods sold, gross profit and margin as in M (variant stock_only_purchase)');
select is(pg_temp.in_variant('books_from_last_year',
            $$select pg_temp.q($q$select metrics.books_start('14a00000-0000-4000-8000-00000000004d')::text$q$)$$),
  '2025-03-01', 'AC-7 (audit 6): books_start moves back to the 1 Mar 2025 journal (variant books_from_last_year)');

select is(pg_temp.in_variant('over_settled_bill',
            $$select pg_temp.lf(array['v-os:calc_bills'], '14a00000-0000-4000-8000-00000000004d', '2026-05-31', array['days_to_pay'])
                     || ' C2 ' || pg_temp.lf(array['v-os2:calc_bills'], '14a00000-0000-4000-8000-00000000004d', '2026-05-31', array['days_to_pay'], 'party',
                                       '4a100000-0000-4000-8000-000000000022')$$),
          pg_temp.fmt_want('2026-05-31', array['days_to_pay'], 'over_settled_bill') || ' C2 '
          || pg_temp.fmt_want('2026-05-31', array['days_to_pay'], 'over_settled_bill', 'party', '4a100000-0000-4000-8000-000000000022'),
  'A3: a bill paid more than it owed counts only the amount that reduced it in days_to_pay (variant over_settled_bill)');

-- AC-7 last_year: with books from 1 Mar 2025, every value at 31 May 2025 equals the stored last_year comparison;
-- where the basis is none, the value there is null. (Choosing the basis is M4's; this checks the value at that date.)
create function pg_temp.ac7_last_year() returns text language plpgsql as $$
declare e text;
begin
  e := pg_temp.load('v:ly', 'calc_values', '14a00000-0000-4000-8000-00000000004d', array[date '2025-05-31']);
  if e <> '' then return e; end if;
  delete from pg_temp.got where tag = 'v:ly' and subject_kind <> 'business';
  delete from pg_temp.want;
  insert into pg_temp.want
  select date '2025-05-31', code, 'business', '', case when comparison_basis = 'last_year' then comparison_value end, null
    from pg_temp.company_m_variant_comparison where variant = 'books_from_last_year' and as_of_date = '2026-05-31';
  return pg_temp.diff('v:ly');
end $$;
select is(pg_temp.in_variant('books_from_last_year', 'select pg_temp.ac7_last_year()'), '',
  'AC-7 (audit 6) last_year: under books_from_last_year, calc_values at 31 May 2025 gives each stored last_year comparison value (null where the basis is none)');

-- AC-7 prev_3m: the D1 comparison averages 30 Apr, 31 Mar and 28 Feb. 30 Apr and 31 Mar are in company_m_answer, so
-- 28 Feb's value must be 3 × comparison − D2 − D3 (± 0.015 for the 2-place rounding of the average) for every
-- prev_3m metric; for every metric with basis none, one of the three dates has no value.
create function pg_temp.ac7_prev_3m() returns text language plpgsql as $f$
declare e text; r text;
begin
  e := pg_temp.load('feb', 'calc_values', '14a00000-0000-4000-8000-00000000004d', array[date '2026-02-28']);
  if e <> '' then return e; end if;
  select
               format('checked %s; bad: %s', count(*), coalesce(string_agg(format('%s (%s) got %s', c.code, c.comparison_basis,
                        coalesce(g.value::text, case when g.code is null then 'missing' else 'null' end)), ', ' order by c.code)
                        filter (where
                          g.code is null
                          or (c.comparison_basis = 'prev_3m' and (g.value is null or a2.value is null or a3.value is null
                              or abs(g.value - (3 * c.comparison_value - a2.value - a3.value)) > 0.015))
                          or (c.comparison_basis = 'none' and g.value is not null and a2.value is not null and a3.value is not null)),
                        'none'))
               from pg_temp.company_m_comparison c
               left join pg_temp.got g on g.tag = 'feb' and g.code = c.code and g.subject_kind = 'business' and g.subject_id = ''
               left join pg_temp.company_m_answer a2 on a2.as_of_date = '2026-04-30' and a2.code = c.code and a2.subject_kind = 'business'
               left join pg_temp.company_m_answer a3 on a3.as_of_date = '2026-03-31' and a3.code = c.code and a3.subject_kind = 'business'
              where c.as_of_date = '2026-05-31'
    into r;
  return r;
end $f$;
select is(pg_temp.ac7_prev_3m(),
  'checked 35; bad: none',
  'AC-7 (audit 6) prev_3m: calc_values at 28 Feb agrees with every stored prev_3m average, and every basis none lacks a value on one of the 3 dates');

-- ============================================================================================================
-- AC-15: inputs recalculate the values (calc_values rows at the 3 dates)
-- ============================================================================================================
create temp table ratio (code text primary key, factor numeric);
insert into ratio values ('debtor_days', 90), ('stock_days', 90), ('days_to_pay', 1), ('gross_margin_pct_90d', 100),
  ('gross_margin_pct_mtd', 100), ('top3_customer_share_pct', 100), ('top_supplier_share_pct', 100);
select is((select format('checked %s; bad: %s', count(*), coalesce(string_agg(format('%s %s/%s/%s %s (num %s, den %s)',
                 g.as_of_date, g.code, g.subject_kind, g.subject_id, g.value, g.inputs->'numerator', g.inputs->'denominator'), ', ')
                 filter (where not ok), 'none'))
             from (select g.*, coalesce(jsonb_typeof(g.inputs->'numerator') = 'number' and jsonb_typeof(g.inputs->'denominator') = 'number'
                                        and (g.inputs->>'denominator')::numeric > 0
                                        and abs(g.value - (g.inputs->>'numerator')::numeric / nullif((g.inputs->>'denominator')::numeric, 0) * r.factor) <= 0.0001,
                                        false) ok
                     from pg_temp.got g join pg_temp.ratio r using (code)
                    where g.tag like 'values:%' and g.value is not null) g),
          (select format('checked %s; bad: none', count(*)) from pg_temp.company_m_answer a join pg_temp.ratio using (code)
            where a.value is not null),
  'AC-15 every ratio row (business and per party) recalculates from inputs.numerator ÷ inputs.denominator × its factor (90 days, 100 %, or 1)');

-- The operands are the named metrics: debtor_days = receivables ÷ …; stock_days = stock_value ÷ cogs_90d;
-- margin = gross profit ÷ net sales (same window); top-customer share ÷ net_sales_90d; top-supplier ÷ net_purchases_90d.
create temp table operand (ratio text, key text, metric text);
insert into operand values ('debtor_days', 'numerator', 'receivables'), ('stock_days', 'numerator', 'stock_value'),
  ('stock_days', 'denominator', 'cogs_90d'), ('gross_margin_pct_90d', 'numerator', 'gross_profit_90d'),
  ('gross_margin_pct_90d', 'denominator', 'net_sales_90d'), ('gross_margin_pct_mtd', 'numerator', 'gross_profit_mtd'),
  ('gross_margin_pct_mtd', 'denominator', 'net_sales_mtd'), ('top3_customer_share_pct', 'denominator', 'net_sales_90d'),
  ('top_supplier_share_pct', 'denominator', 'net_purchases_90d');
select is((select string_agg(format('%s %s.%s=%s', a.as_of_date, o.ratio, o.key,
                    coalesce(round((g.inputs->>o.key)::numeric, 2)::text, 'missing')), ' ' order by a.as_of_date, o.ratio, o.key)
             from pg_temp.operand o
             join pg_temp.company_m_answer a on a.code = o.ratio and a.subject_kind = 'business' and a.value is not null
             left join pg_temp.got g on g.tag = 'values:' || a.as_of_date and g.code = o.ratio and g.subject_kind = 'business'
                                    and g.subject_id = ''),
          (select string_agg(format('%s %s.%s=%s', a.as_of_date, o.ratio, o.key, m.value), ' ' order by a.as_of_date, o.ratio, o.key)
             from pg_temp.operand o
             join pg_temp.company_m_answer a on a.code = o.ratio and a.subject_kind = 'business' and a.value is not null
             join pg_temp.company_m_answer m on m.code = o.metric and m.as_of_date = a.as_of_date and m.subject_kind = 'business'),
  'AC-15 ratio operands are the named metrics (receivables, stock_value, cogs_90d, gross profit, net sales, net purchases) at the same date');

-- Windowed metrics carry window_start / window_end (ISO dates): 90d = D-89..D, 30d = D-29..D, mtd = 1st..D.
select is((select format('checked %s; bad: %s', count(*), coalesce(string_agg(format('%s %s %s..%s', g.as_of_date, g.code,
                 coalesce(g.inputs->>'window_start', 'none'), coalesce(g.inputs->>'window_end', 'none')), ', ' order by g.as_of_date, g.code)
                 filter (where (g.inputs->>'window_start') is distinct from w.ws::text or (g.inputs->>'window_end') is distinct from g.as_of_date::text),
                 'none'))
             from pg_temp.got g
             cross join lateral (select case when g.code like '%\_mtd' then date_trunc('month', g.as_of_date)::date
                                             when g.code like '%\_30d' then g.as_of_date - 29
                                             else g.as_of_date - 89 end ws) w
            where g.tag like 'values:%' and g.subject_kind = 'business'
              and (g.code ~ '_(mtd|30d|90d)$' or g.code in ('debtor_days', 'days_to_pay', 'stock_days',
                                                            'top3_customer_share_pct', 'top_supplier_share_pct'))),
          (select format('checked %s; bad: none', 3 * count(*)) from unnest(pg_temp.codes('all')) c
            where c ~ '_(mtd|30d|90d)$' or c in ('debtor_days', 'days_to_pay', 'stock_days', 'top3_customer_share_pct',
                                                 'top_supplier_share_pct')),
  'AC-15 every windowed metric''s business row carries inputs.window_start and window_end (90d, 30d, mtd), null values included');

-- Cost of goods sold: the 5 named inputs, and opening + net purchases + direct expense - direct income - closing = value.
select is((select format('checked %s; bad: %s', count(*), coalesce(string_agg(format('%s %s %s', g.as_of_date, g.code, g.inputs), ', ')
                 filter (where not ok), 'none'))
             from (select g.*, coalesce((select bool_and(jsonb_typeof(g.inputs->k) = 'number')
                                           from unnest(array['opening_stock', 'net_purchases', 'direct_expense', 'direct_income',
                                                             'closing_stock']) k)
                                        and round((g.inputs->>'opening_stock')::numeric + (g.inputs->>'net_purchases')::numeric
                                                  + (g.inputs->>'direct_expense')::numeric - (g.inputs->>'direct_income')::numeric
                                                  - (g.inputs->>'closing_stock')::numeric, 2) = round(g.value, 2), false) ok
                     from pg_temp.got g
                    where g.tag like 'values:%' and g.code in ('cogs_90d', 'cogs_mtd') and g.subject_kind = 'business'
                      and g.value is not null) g),
          (select format('checked %s; bad: none', count(*)) from pg_temp.company_m_answer
            where code in ('cogs_90d', 'cogs_mtd') and value is not null),
  'AC-15 cost of goods sold carries opening_stock, net_purchases, direct_expense, direct_income, closing_stock and they recombine to the value');
-- …and they are the right figures: closing_stock = stock_value at D, net_purchases = net_purchases of the same window,
-- opening_stock of the month = stock_value on the previous month-end (A1: the day before the window), where answered.
select is((select coalesce(string_agg(format('%s %s.%s=%s', g.as_of_date, g.code, k.key,
                    coalesce(round((g.inputs->>k.key)::numeric, 2)::text, 'missing')), ' ' order by g.as_of_date, g.code, k.key),
                             'no cost of goods sold rows')
             from pg_temp.got g
             cross join lateral (values ('closing_stock', g.as_of_date, 'stock_value'),
                                        ('net_purchases', g.as_of_date, replace(g.code, 'cogs', 'net_purchases')),
                                        ('opening_stock', case when g.code = 'cogs_mtd' then date_trunc('month', g.as_of_date)::date - 1 end,
                                         'stock_value')) k(key, d, metric)
             join pg_temp.company_m_answer m on m.as_of_date = k.d and m.code = k.metric and m.subject_kind = 'business'
                                             and m.value is not null
            where g.tag like 'values:%' and g.code in ('cogs_90d', 'cogs_mtd') and g.subject_kind = 'business'
              and g.value is not null),
          (select string_agg(format('%s %s.%s=%s', c.as_of_date, c.code, k.key, m.value), ' ' order by c.as_of_date, c.code, k.key)
             from pg_temp.company_m_answer c
             cross join lateral (values ('closing_stock', c.as_of_date, 'stock_value'),
                                        ('net_purchases', c.as_of_date, replace(c.code, 'cogs', 'net_purchases')),
                                        ('opening_stock', case when c.code = 'cogs_mtd' then date_trunc('month', c.as_of_date)::date - 1 end,
                                         'stock_value')) k(key, d, metric)
             join pg_temp.company_m_answer m on m.as_of_date = k.d and m.code = k.metric and m.subject_kind = 'business'
                                             and m.value is not null
            where c.code in ('cogs_90d', 'cogs_mtd') and c.subject_kind = 'business' and c.value is not null),
  'AC-15 cost of goods sold inputs are the stock value at D, the same window''s net purchases, and the previous month-end''s stock value for mtd');

-- ============================================================================================================
-- Stock is valued only through cdm.item_valuation (plan step 8)
-- ============================================================================================================
select is(pg_temp.q($$select (pg_get_functiondef('metrics.calc_stock(uuid,date)'::regprocedure) ~ 'cdm\.item_valuation\(')::text$$),
  'true', 'calc_stock''s text calls cdm.item_valuation');
select is((select format('scanned %s of 6 M2 functions; findings: %s',
                   (select count(*) from unnest(array['metrics.books_start(uuid)', 'metrics.calc_ledger(uuid,date)',
                                                      'metrics.calc_bills(uuid,date)', 'metrics.calc_stock(uuid,date)',
                                                      'metrics.calc_values(uuid,date)', 'metrics.calc_gates(uuid,date)']) s
                     where to_regprocedure(s) is not null),
                   coalesce(string_agg(p.proname || ': ' || x.what, ', ' order by p.proname, x.what), 'none'))
             from pg_proc p
             cross join lateral (select regexp_replace(lower(p.prosrc), '--[^\n]*', '', 'g') src) s
             join (values ('in_v', '\min_v\M'), ('inward value or quantity', 'inward_(value|qty|quantity)'),
                          ('item opening or closing value', '(opening|closing)_value'),
                          ('division by a quantity', '/[\s(]*((nullif|sum|coalesce|greatest)[\s(]*)*[a-z0-9_."]*(qty|quantity)'))
                    x(what, re) on s.src ~ x.re
            where p.pronamespace = 'metrics'::regnamespace),
  'scanned 6 of 6 M2 functions; findings: none',
  'no function in schema metrics computes a cost itself (in_v, inward or opening/closing values, value ÷ quantity): stock is valued only by item_valuation');

-- ============================================================================================================
-- 03c AC-9 (Company M variant opening_bills): a customer whose opening is two opening bills (allocations of kind
-- opening, no voucher), one part paid by an Agst Ref in the 90-day window, one unpaid and overdue. calc_values at
-- 30 Apr and 31 May equals M's answers with the variant's rows (overdue_receivables, receivables_ageing with buckets,
-- days_to_pay, and the receivables and debtor_days the opening balance moves); every other answer as M. The loop
-- below also checks calc_ledger, calc_bills and calc_stock for it. Red until M-03c-2 (kind opening, nullable voucher).
-- ============================================================================================================
select is(pg_temp.in_variant('opening_bills', format('select pg_temp.cmp(%L, %L, %L::date[], %L, %L)', 'v:opening_bills:values',
            'calc_values', array['2026-04-30', '2026-05-31']::date[], 'all', 'opening_bills')), '',
  '03c AC-9 variant opening_bills: calc_values equals M''s answers with the variant''s changes, at 2026-04-30 and 2026-05-31');

-- ============================================================================================================
-- Variants with changed answers: every function at the variant's dates, each variant in its own subtransaction
-- ============================================================================================================
select is(pg_temp.in_variant(v, format('select pg_temp.cmp(%L, %L, %L::date[], %L, %L)', 'v:' || v || ':' || f, 'calc_' || f,
            (select array_agg(distinct as_of_date) from pg_temp.company_m_variant_answer where variant = v), f, v)), '',
  format('AC-2 variant %s: calc_%s equals M''s answers with the variant''s changes, at %s', v, f,
         (select string_agg(distinct as_of_date::text, ', ') from pg_temp.company_m_variant_answer where variant = v)))
  from unnest(array['no_cost_item', 'no_cost_item_sold', 'no_cost_item_received', 'negative_inward_value', 'stock_only_purchase', 'books_from_last_year', 'duplicate_pair',
                    'opening_bills'])
       with ordinality vu(v, vo)
 cross join unnest(array['ledger', 'bills', 'stock']) with ordinality fu(f, fo)
 order by vo, fo;
\endif

select * from finish();
rollback;
