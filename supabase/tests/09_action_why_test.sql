-- 06a action cards, plan step 6: "Why?", entries, trace and failure. Spec AC-15, AC-16, AC-17, AC-23, §Data model
-- ("Margin Why?"); the exact SQL is design/m1-action_rules.sql (metrics.run_actions, plan_actions, calc_drivers,
-- action_why, action_entries, action_record).
-- Data: fixtures/actions/why_companies.psql, two companies calculated by 04a's real metrics.refresh_link and rated by
--   05a's metrics.vital_answer: W1 (comparison prev_3m: all five cards, a split supplier bill, a supplier bill whose
--   voucher has no number, a bill due on day 7, a customer bill due today, a freight remainder in the margin) and W2
--   (comparison last_year: margin fall with a freight remainder, sales fall with a cash-sale remainder). Every expected
--   value below is hand-worked there or here; none is read from function output.
-- Planning goes through the real job metrics.run_actions (today in India = the as-of date D), so the tests hold on any
--   day: on a Sunday or holiday every card is held, and held cards have "Why?" too. Nothing here depends on which cards
--   hold a place on Today (09_action_plan_test.sql owns that).
-- AC-23: a fault is planted with a trigger (rolled back with everything else) that raises, with a name in its message,
--   while one company is planned. run_actions must plan the other, leave the failing company exactly as it was, and
--   log the SQLSTATE only: the warning text itself cannot be read from SQL, so its source is checked, and no stored row
--   may hold the name.
-- Reads go through the app-facing functions as the owner (Nexa owner user a…01, a member of both companies).
-- Hosted dev (`app.test_target = 'hosted'`): only the source check runs; everything else writes rows and skips.
begin;
select plan(37);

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

create function pg_temp.as_owner(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-4000-8000-000000000001', 'role', 'authenticated')::text, true);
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

-- AC-23 (also on hosted): the job's only log line names the SQLSTATE and nothing else (no SQLERRM, no MESSAGE_TEXT, no
-- figure or name), and every failure, including a cancelled statement, is caught per company.
select is(pg_temp.q($q$select concat_ws(' | ',
      (select string_agg(m[1], ' / ') from regexp_matches(p.prosrc, '(raise\s+\w+\s+[^;]*;)', 'gi') m),
      (p.prosrc ~* 'exception\s+when\s+query_canceled\s+or\s+others\s+then'), (p.prosrc ~* 'sqlerrm|message_text|pg_exception'))
    from pg_proc p where p.oid = to_regprocedure('metrics.run_actions()')$q$),
  'raise warning ''action plan failed: %'', sqlstate; | t | f',
  'AC-23: run_actions catches every failure per company (query_canceled or others) and logs the SQLSTATE only');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: the fixture companies are written rows (rolled back); only the source check runs on hosted', 36);
\else
set local client_min_messages = warning;
\ir fixtures/actions/why_companies.psql
select (now() at time zone 'Asia/Kolkata')::date as d \gset

-- ---- Helpers (owner reads) --------------------------------------------------------------------------------------
-- Bodies are checked when called, not when created, so before the code exists each assertion fails on its own.
set local check_function_bodies = off;
create function pg_temp.biz(p_w int) returns uuid language sql immutable as $$ select ('b6a00000-0000-4000-8000-' || lpad(p_w::text, 12, '0'))::uuid $$;
create function pg_temp.lnk(p_w int) returns uuid language sql immutable as $$ select ('16a00000-0000-4000-8000-' || lpad(p_w::text, 12, '0'))::uuid $$;
create function pg_temp.act(p_w int, p_rule text) returns uuid language plpgsql as $$
begin
  return (select a.id from metrics.action a where a.business_id = pg_temp.biz(p_w) and a.rule::text = p_rule and a.state <> 'closed');
exception when others then
  return null;   -- no table yet: the caller's own assertion fails
end $$;
create function pg_temp.subject(p_w int, p_name text) returns uuid language sql as $$
  select coalesce((select g.id from cdm.ledger g where g.link_id = pg_temp.lnk(p_w) and g.name = p_name),
                  (select i.id from cdm.item i where i.link_id = pg_temp.lnk(p_w) and i.name = p_name)) $$;
-- "Why?" rows in their order: '<name|other> <amount>[ soon <due_soon>][ pts <points>][ count <n>]'.
create function pg_temp.why(p_w int, p_rule text, p_limit int default 20) returns text language sql as $$
  select pg_temp.as_owner(format($q$select string_agg(concat_ws(' ', coalesce(w.name, w.subject_kind), trim_scale(w.amount),
        'soon ' || trim_scale((w.details ->> 'due_soon')::numeric), 'pts ' || trim_scale((w.details ->> 'points')::numeric),
        case when w.subject_kind = 'other' then 'count ' || (w.details ->> 'count') end), '; ' order by w.o)
      from metrics.action_why(%L, %s) with ordinality w(subject_kind, subject_id, name, amount, details, o)$q$, pg_temp.act(p_w, p_rule), p_limit)) $$;
-- Entries of one "Why?" row: '<day - D> <voucher type> <number|no number>[ <bill> due <day - D>][ qty <q>] <amount> of <total>'.
create function pg_temp.ent(p_w int, p_rule text, p_name text) returns text language sql as $$
  select pg_temp.as_owner(format($q$select string_agg(concat_ws(' ', e.entry_date - %L::date, e.voucher_type, coalesce(e.voucher_number, 'no number'),
        e.bill_name, 'due ' || (e.due_date - %L::date), 'qty ' || trim_scale(e.quantity), trim_scale(e.amount), 'of ' || e.total), '; ' order by e.o)
      from metrics.action_entries(%L, %L) with ordinality e(entry_date, voucher_type, voucher_number, bill_name, due_date, quantity, amount, total, o)$q$,
    (now() at time zone 'Asia/Kolkata')::date, (now() at time zone 'Asia/Kolkata')::date, pg_temp.act(p_w, p_rule), pg_temp.subject(p_w, p_name))) $$;
-- Runs a statement (planting or removing a fault); 'done' or 'ERROR <sqlstate>'.
create function pg_temp.run(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'done';
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
-- Every row of a company's action tables and its plan state, as one hash ('ERROR <sqlstate>' if unreadable).
create function pg_temp.rows_of(p_w int) returns text language plpgsql as $$
begin
  return md5(concat_ws('#',
    (select string_agg(a::text, '|' order by a.id) from metrics.action a where a.link_id = pg_temp.lnk(p_w)),
    (select string_agg(e::text, '|' order by e.id) from metrics.action_event e join metrics.action a on a.id = e.action_id where a.link_id = pg_temp.lnk(p_w)),
    (select string_agg(r::text, '|' order by r.action_id, r.as_of_date) from metrics.action_record r join metrics.action a on a.id = r.action_id where a.link_id = pg_temp.lnk(p_w)),
    (select string_agg(k::text, '|' order by k.action_id, k.subject_id) from metrics.action_driver k join metrics.action a on a.id = k.action_id where a.link_id = pg_temp.lnk(p_w)),
    (select s::text from metrics.action_plan_state s where s.link_id = pg_temp.lnk(p_w))));
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
-- '<company>:<planned on the current 04a run>:<planned today>' per plan state row.
create function pg_temp.planned() returns text language sql as $$
  select pg_temp.q($q$select string_agg('W' || right(s.link_id::text, 1) || ':' || (s.run_id = c.run_id) || ':'
        || (s.planned_on = (now() at time zone 'Asia/Kolkata')::date), ', ' order by s.link_id)
      from metrics.action_plan_state s join app.source_link l on l.id = s.link_id cross join lateral metrics.current_run(l.business_id) c
     where s.link_id in ('16a00000-0000-4000-8000-000000000001', '16a00000-0000-4000-8000-000000000002')$q$) $$;

select is(pg_temp.q($q$select metrics.refresh_link('16a00000-0000-4000-8000-000000000001') || ' ' || metrics.refresh_link('16a00000-0000-4000-8000-000000000002')$q$),
  'ok ok', 'W1 and W2: 04a calculates both companies');

-- ============================================================================================================
-- AC-23, first run: W1 fails while it is planned (the fault fires on its plan state, the last thing it writes)
-- ============================================================================================================
create function pg_temp.fail_w1() returns trigger language plpgsql as $$
begin
  if new.link_id = '16a00000-0000-4000-8000-000000000001' then
    raise exception using errcode = 'P0001', message = 'planted fault for Kiran Supplies (W1) 2300';
  end if;
  return new;
end $$;
select pg_temp.run('create trigger aiba_test_fail_w1 before insert or update on metrics.action_plan_state for each row execute function pg_temp.fail_w1()') as planted \gset

set local client_min_messages = error;   -- the job's own warning ("action plan failed: P0001") is expected here
select is(pg_temp.q('select metrics.run_actions()::text'), '1',
  'AC-23: with W1 failing, run_actions itself does not fail and plans one company');
set local client_min_messages = warning;
select is(pg_temp.planned(), 'W2:true:true', 'AC-23: W2 is planned on its current run today; W1 has no plan state');
select is(pg_temp.q($q$select concat_ws('|', (select count(*) from metrics.action a where a.link_id = '16a00000-0000-4000-8000-000000000001'),
      (select count(*) from metrics.action a where a.link_id = '16a00000-0000-4000-8000-000000000002'),
      (select count(*) from metrics.action_record r join metrics.action a on a.id = r.action_id where a.link_id = '16a00000-0000-4000-8000-000000000002'),
      (select count(*) from metrics.action_driver k join metrics.action a on a.id = k.action_id where a.link_id = '16a00000-0000-4000-8000-000000000002'))$q$),
  '0|2|2|3',
  'AC-23: nothing of W1''s half-made plan is kept; W2 has its 2 actions, 2 records and 3 "Why?" rows (2 items, 1 customer)');
select is(pg_temp.q($q$select (select count(*) from metrics.action x where x::text ~* 'planted|kiran')
      + (select count(*) from metrics.action_event x where x::text ~* 'planted|kiran')
      + (select count(*) from metrics.action_record x where x::text ~* 'planted|kiran')
      + (select count(*) from metrics.action_driver x where x::text ~* 'planted|kiran')
      + (select count(*) from metrics.action_plan_state x where x::text ~* 'planted|kiran')$q$),
  '0', 'AC-23: the failure''s message (a name and an amount) is stored nowhere');
select pg_temp.run('drop trigger aiba_test_fail_w1 on metrics.action_plan_state') as removed \gset
select is(pg_temp.q('select metrics.run_actions()::text'), '1', 'AC-23: the next run plans W1 (W2 is idle: nothing changed)');
select is(pg_temp.planned(), 'W1:true:true, W2:true:true', 'both companies are now planned on their current run');

-- ============================================================================================================
-- AC-15 "Why?" adds up (hand-worked: fixtures/actions/why_companies.psql and the lines below)
-- ============================================================================================================
-- W1 suppliers: Kiran KS-5A 2,000 - 500 = 1,500 overdue, KS-5B 1,000 due soon (KS-5C, due D+7, in neither); Lata LT-77
-- 800 overdue, LT-78 300 due today = due soon. 1,500 + 800 = 2,300 and 1,000 + 300 = 1,300: no remainder.
select is(pg_temp.why(1, 'supplier_bills'), 'Kiran Supplies (W1) 1500 soon 1000; Lata Traders (W1) 800 soon 300',
  'W1 supplier "Why?": one row per supplier, overdue with due soon beside it (a bill due today is due soon), adding up to '
  || '2,300 and 1,300; no "other" row');
-- W1 customers: Asha's W1-09 1,200 (due D-5); Bina's W1-10 is due today, so not overdue and not a row.
select is(pg_temp.why(1, 'overdue_collections'), 'Asha Retail (W1) 1200',
  'W1 collections "Why?": Asha 1,200 = the card; Bina''s bill due today is not overdue');
select is(pg_temp.why(1, 'unsold_stock'), 'Wall Fan (W1) 1000',
  'W1 unsold "Why?": Wall Fan 20 x 50 = 1,000 = the card (AC-4: the old stock that still sells is not a row)');
-- W1 margin (prev_3m): each previous window, sales 4,000: Smart Plug (1,500 - 1,000) / 4,000 = 0.125, LED Bulb
-- (2,500 - 2,000) / 4,000 = 0.125. Now, sales 2,000: Smart Plug (1,200 - 1,000) / 2,000 = 0.10, LED Bulb (800 - 640) /
-- 2,000 = 0.08. Rows x 2,000 / 3: LED Bulb 0.045 -> 4.5 points -> 30.00; Smart Plug 0.025 -> 2.5 points -> 16.666.. ->
-- 16.67. Other = 66.67 - 46.67 = 20.00 = the freight, 60 / 2,000 = 3 points x 2,000 / 3 / 100.
select is(pg_temp.why(1, 'margin_fall'), 'LED Bulb (W1) 30 pts 4.5; Smart Plug (W1) 16.67 pts 2.5; other 20 count 0',
  'W1 margin "Why?" (prev_3m): each item''s part of the fall, largest first, and the freight as "other"; 30 + 16.67 + 20 = 66.67');
-- W1 sales fall: Bina 2,500 -> 800: 1,700 / 3 x 15 / 100 = 85.00; Asha 1,500 -> 1,200: 300 / 3 x 15 / 100 = 15.00; sum 100.
select is(pg_temp.why(1, 'sales_fall'), 'Bina Stores (W1) 85; Asha Retail (W1) 15',
  'W1 sales fall "Why?" (prev_3m): per customer, 85 + 15 = 100, so no "other" row');
-- W2 margin (last_year): last year, sales 5,000: Air Cooler (3,000 - 2,000) / 5,000 = 0.20, Table Lamp (2,000 - 1,000) /
-- 5,000 = 0.20. Now, sales 4,000: Air Cooler (2,500 - 2,000) / 4,000 = 0.125, Table Lamp (1,500 - 750) / 4,000 = 0.1875.
-- x 4,000 / 3: Air Cooler 0.075 -> 100.00; Table Lamp 0.0125 -> 16.666.. -> 16.67. Other = 133.33 - 116.67 = 16.66 (the
-- freight, 50 / 4,000 x 4,000 / 3 = 16.666.., less the rounding of the others).
select is(pg_temp.why(2, 'margin_fall'), 'Air Cooler (W2) 100 pts 7.5; Table Lamp (W2) 16.67 pts 1.25; other 16.66 count 0',
  'W2 margin "Why?" (last_year): 100 + 16.67 + 16.66 = 133.33 to the paisa');
-- W2 sales fall: Meera 3,000 -> 2,500: 500 / 3 x 30 / 100 = 50.00; cash sales (no customer) 2,000 -> 1,500 = the other 50.
select is(pg_temp.why(2, 'sales_fall'), 'Meera Mart (W2) 50; other 50 count 0',
  'W2 sales fall "Why?" (last_year): Meera 50, and the cash sales without a customer as "other" 50; 100 in all');
select is(pg_temp.as_owner($q$select string_agg(a.rule || ':' || (s.total = a.amount) || coalesce(':' || (s.soon = a.amount_soon), ''), ', ' order by a.rule)
    from metrics.actions('b6a00000-0000-4000-8000-000000000001') a
    cross join lateral (select sum(w.amount) as total, sum((w.details ->> 'due_soon')::numeric) as soon from metrics.action_why(a.id) w) s$q$),
  'margin_fall:true, overdue_collections:true, sales_fall:true, supplier_bills:true:true, unsold_stock:true',
  'W1 (AC-15): for every card the rows sum to the card''s amount exactly (suppliers: and to its due-soon amount)');
select is(pg_temp.as_owner($q$select string_agg(a.rule || ':' || (s.total = a.amount), ', ' order by a.rule)
    from metrics.actions('b6a00000-0000-4000-8000-000000000002') a
    cross join lateral (select sum(w.amount) as total from metrics.action_why(a.id) w) s$q$),
  'margin_fall:true, sales_fall:true', 'W2 (AC-15): the rows sum to each card''s amount exactly');
select is(pg_temp.why(1, 'supplier_bills', 1), 'Kiran Supplies (W1) 1500 soon 1000; other 800 soon 300 count 1',
  'W1 supplier "Why?" limited to 1 row: the rest (Lata 800 and 300 due soon) is one "other" row that counts it');

-- ============================================================================================================
-- AC-16 entries
-- ============================================================================================================
select is(pg_temp.ent(1, 'supplier_bills', 'Kiran Supplies (W1)'),
  '-40 Journal W1-07 KS-5A due -10 1500 of 2; -40 Journal W1-07 KS-5B due 3 1000 of 2',
  'W1 Kiran entries: the split bill''s two parts, 1,500 overdue + 1,000 due soon = 2,500 = the row''s two amounts, each '
  || 'with its voucher; KS-5C (due on day 7) is not an entry');
select is(pg_temp.ent(1, 'supplier_bills', 'Lata Traders (W1)'), '-50 Journal no number LT-77 due -20 800 of 2; -30 Journal W1-12 LT-78 due 0 300 of 2',
  'W1 Lata entries: LT-77 800 overdue + LT-78 300 due today = the row''s 800 and 300; LT-77''s voucher is given by type '
  || 'although Tally holds no number for it');
select is(pg_temp.ent(1, 'overdue_collections', 'Asha Retail (W1)'), '-10 Sales W1-09 W1-09 due -5 1200 of 1',
  'W1 Asha entries: the overdue bill 1,200 = the row; the bill paid in full is not an entry');
select is(pg_temp.ent(1, 'unsold_stock', 'Wall Fan (W1)'), '-190 Purchase W1-01 qty 20 1000 of 1',
  'W1 Wall Fan entries: the purchase that put the 20 unsold fans in stock');
select is(pg_temp.ent(1, 'margin_fall', 'Smart Plug (W1)'), '-10 Sales W1-09 qty -10 -1200 of 1',
  'W1 Smart Plug margin entries: its stock movements of the last 90 days only (not the sale 100 days ago)');
select is(pg_temp.ent(1, 'margin_fall', 'LED Bulb (W1)'), '-10 Sales W1-10 qty -8 -800 of 1',
  'W1 LED Bulb margin entries: the one sale of the last 90 days');
select is(pg_temp.ent(1, 'sales_fall', 'Asha Retail (W1)'), '-10 Sales W1-09 1200 of 2; -100 Sales W1-02 1500 of 2',
  'W1 Asha sales-fall entries: her sales of the last 180 days, newest first');
select is(pg_temp.ent(2, 'sales_fall', 'Meera Mart (W2)'), '-15 Sales W2-06 2500 of 1',
  'W2 Meera sales-fall entries: only the last 180 days (last year''s sale is not listed)');
select is(pg_temp.ent(1, 'supplier_bills', 'Asha Retail (W1)'), 'NULL',
  'entries for a subject that is not a row of this card: none');
select is(pg_temp.as_owner($q$select string_agg(w.name || ':' || (s.total = w.amount + coalesce((w.details ->> 'due_soon')::numeric, 0)), ', ' order by w.name)
    from metrics.actions('b6a00000-0000-4000-8000-000000000001') a cross join lateral metrics.action_why(a.id) w
    cross join lateral (select sum(e.amount) as total from metrics.action_entries(a.id, w.subject_id) e) s
   where a.rule in ('supplier_bills', 'overdue_collections') and w.subject_id is not null$q$),
  'Asha Retail (W1):true, Kiran Supplies (W1):true, Lata Traders (W1):true',
  'AC-16: the entries of every bill row sum to that row (suppliers: overdue and due soon together)');
select is(pg_temp.as_owner($q$select concat_ws('|', count(*), count(e.voucher_type), count(e.voucher_number))
    from (select x.id from metrics.actions('b6a00000-0000-4000-8000-000000000001') x
          union all select x.id from metrics.actions('b6a00000-0000-4000-8000-000000000002') x) a
    cross join lateral metrics.action_why(a.id) w cross join lateral metrics.action_entries(a.id, w.subject_id) e
   where w.subject_id is not null$q$),
  '15|15|14',
  'AC-16: all 15 entries behind every row of both companies carry their Tally voucher; only LT-77''s has no number in Tally');

-- ============================================================================================================
-- AC-17 trace: the stored figures of today's as-of date, and judging them again
-- ============================================================================================================
-- '<rule>:<method version>:<as of D>:<current run>:<stored figure codes>:<every figure version 1>:rating <rating method>:<amount>/<soon>:<judged again>'
-- The sales fall has no vital, so no rating method (JSON null).
create function pg_temp.trace(p_w int) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(concat_ws(':', a.rule, r.method_version, r.as_of_date = (now() at time zone 'Asia/Kolkata')::date,
        r.run_id = (select c.run_id from metrics.current_run(a.business_id) c),
        (select string_agg(k, ',' order by k) from jsonb_object_keys(r.figures) k),
        (select bool_and(f.value ->> 'version' = '1') from jsonb_each(r.figures) f where f.key <> 'rating_method'),
        'rating ' || (r.figures -> 'rating_method')::text,
        trim_scale(r.amount) || '/' || coalesce(trim_scale(r.amount_soon)::text, '-'),
        trim_scale(j.amount) || '/' || coalesce(trim_scale(j.amount_soon)::text, '-')), ', ' order by a.rule)
      from metrics.action a join metrics.action_record r on r.action_id = a.id
      cross join lateral metrics.judge_actions((select m.definition from metrics.action_method m where m.version = r.method_version),
        (select jsonb_object_agg(v, jsonb_build_object('status', 'rated', 'rating', r.rating)) from unnest(array['cash', 'margin', 'collections', 'stock']) v),
        r.figures - 'rating_method') j
     where a.link_id = %L and j.rule = a.rule$q$, pg_temp.lnk(p_w))) $$;
select is(pg_temp.trace(1),
  'supplier_bills:1:t:t:cash_bank_balance,net_sales_90d,payables_due_7d,payables_overdue,payables_unmatched,rating_method:t:rating 1:2300/1300:2300/1300, '
  || 'overdue_collections:1:t:t:debtor_days,net_sales_90d,overdue_receivables,rating_method,receivables_ageing:t:rating 1:1200/-:1200/-, '
  || 'unsold_stock:1:t:t:net_sales_90d,rating_method,stock_days,stock_unsold_90d,stock_value:t:rating 1:1000/-:1000/-, '
  || 'margin_fall:1:t:t:gross_margin_pct_90d,net_sales_90d,rating_method:t:rating 1:66.67/-:66.67/-, '
  || 'sales_fall:1:t:t:gross_margin_pct_90d,net_sales_90d,rating_method:t:rating null:100/-:100/-',
  'W1 (AC-17): today''s record of every card holds method 1, the current run, each figure it needs with its version and the '
  || 'rating method; judging those figures again gives the stored amount');
select is(pg_temp.trace(2),
  'margin_fall:1:t:t:gross_margin_pct_90d,net_sales_90d,rating_method:t:rating 1:133.33/-:133.33/-, '
  || 'sales_fall:1:t:t:gross_margin_pct_90d,net_sales_90d,rating_method:t:rating null:100/-:100/-',
  'W2 (AC-17): the same for the last-year comparison');
select is(pg_temp.q($q$select r.rating || ' ' || (r.figures -> 'gross_margin_pct_90d') || ' ' || (r.figures -> 'net_sales_90d')
    from metrics.action_record r where r.action_id = pg_temp.act(1, 'margin_fall')$q$),
  'act_now {"cmp": 25.0000, "basis": "prev_3m", "value": 15.0000, "version": 1} {"cmp": 4000.00, "basis": "prev_3m", "value": 2000.00, "version": 1}',
  'W1 margin record (AC-17): the rating and the two figures with comparison, basis and version, as 04a stored them');

-- ============================================================================================================
-- AC-23, second run: both companies have a new 04a run; W1 fails while its records are rewritten
-- ============================================================================================================
select is(pg_temp.q($q$select metrics.refresh_link('16a00000-0000-4000-8000-000000000001') || ' ' || metrics.refresh_link('16a00000-0000-4000-8000-000000000002')$q$),
  'ok ok', 'a new 04a run for both companies (same figures, new run ids), so both are due again');
select pg_temp.rows_of(1) as w1_before \gset
create function pg_temp.fail_w1_record() returns trigger language plpgsql as $$
begin
  if exists (select from metrics.action a where a.id = new.action_id and a.link_id = '16a00000-0000-4000-8000-000000000001') then
    raise exception using errcode = 'P0001', message = 'planted fault for Asha Retail (W1) 1200';
  end if;
  return new;
end $$;
select pg_temp.run('create trigger aiba_test_fail_w1_record before insert or update on metrics.action_record for each row execute function pg_temp.fail_w1_record()') as planted \gset
set local client_min_messages = error;
select is(pg_temp.q('select metrics.run_actions()::text'), '1', 'AC-23: W1 fails again; run_actions plans W2');
set local client_min_messages = warning;
select is(pg_temp.rows_of(1), case when :'w1_before' ~ '^ERROR' then 'W1 readable before the run' else :'w1_before' end,
  'AC-23: W1''s actions, events, records, "Why?" rows and plan state are exactly as before the failed run');
select is(pg_temp.planned(), 'W1:false:true, W2:true:true',
  'AC-23: W2 is planned on its new run; W1 still points at its old run, so the next minute tries it again');
select pg_temp.run('drop trigger aiba_test_fail_w1_record on metrics.action_record') as removed \gset

-- A sales return lowers the customer's sales now. Meera (W2) returns 1 K, 300, on D-14: 2,500 - 300 = 2,200 now against
-- 3,000 last year, so (3,000 - 2,200) / 3 x 30 / 100 = 80.00 instead of 50. The figures are given, not recalculated.
insert into cdm.voucher_line (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at,
                              voucher_id, line_no, date, ledger_name, ledger_id, amount, is_debit, line_class, is_own_transfer)
select '6a420000-0000-4000-8000-000000000999', x.business_id, x.link_id, 'tally', 'W2-return', now(), now(),
       x.voucher_id, 9, :'d'::date - 14, x.ledger_name, x.ledger_id, -300, true, 'sales_return', false
  from cdm.voucher_line x where x.link_id = pg_temp.lnk(2) and x.line_class = 'sales' and x.amount = 2500;
select is(pg_temp.q(format($q$select k.amount::text || ' ' || (k.details ->> 'sales_now') from metrics.calc_drivers(%L, %L, 'sales_fall',
      '{"net_sales_90d": {"value": 3700, "cmp": 5000, "basis": "last_year"}, "gross_margin_pct_90d": {"value": 30}}') k
      join cdm.ledger g on g.id = k.subject_id where g.name = 'Meera Mart (W2)'$q$, pg_temp.lnk(2), :'d')),
  '80.00 2200.00', 'AC-15: a sales return is taken off the customer''s sales in the sales-fall "Why?"');
\endif

select * from finish();
rollback;
