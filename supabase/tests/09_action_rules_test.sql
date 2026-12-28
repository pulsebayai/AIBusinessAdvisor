-- 06a action cards, plan step 3: the card rules. Spec AC-1 to AC-5, §Rules, C1 and C2; packages/metrics/r1-actions.yaml
-- (method version 1); the exact SQL is design/m1-action_rules.sql (metrics.judge_actions, metrics.action_answer,
-- metrics.plan_actions, metrics.actions).
-- Parts:
--   A. Structure and the seeded method (also on hosted): judge_actions' shape; method 1 carries the file's numbers;
--      a method with a missing number is refused.
--   B. The pure rules (metrics.judge_actions, seeded definition): each limit on and just past, each vital status,
--      hidden (absent) figures, zero and negative margins, the rank value. Hand-worked; inputs are literals.
--   C. Through metrics.action_answer, with ratings from 05a's real metrics.vital_answer over hand-set 04a figures
--      (metric_run + metric_snapshot rows as refresh_link leaves them, beside step 3's published state):
--      AC-2 (Healthy / not applicable never fire), hidden sales (the smallest-amount test is left out), AC-5 order
--      and ties through metrics.plan_actions (a fixed Monday) and metrics.actions.
--   D. Through 04a's real calculation (metrics.refresh_link) of fixtures/actions/why_companies.psql: all five rules on
--      real books, both comparison kinds, AC-3 (overdue and due-soon apart) and AC-4 (stock sold in 90 days is out).
-- Expected values are hand-worked from the inputs (arithmetic in the comments), never read from function output.
-- Ties (AC-5): the spec says only "the same on every run". The design breaks a tie by the rule's place in the enum
--   (supplier_bills, overdue_collections, unsold_stock, margin_fall, sales_fall), in plan_actions and in actions alike;
--   these tests pin that order.
-- Helpers return text or 'ERROR <sqlstate>', so a missing object fails its own named assertion.
-- Hosted dev (`app.test_target = 'hosted'`): part A runs; B-D write rows (B only reads, but needs the M1 seed, which
--   hosted has) - B also runs on hosted; C and D skip.
-- Ids: hand-set cases business b6b0…NNN, link 16b0…NNN, company c6b0…NNN; fixture companies b6a0…001/002.
begin;
\ir fixtures/provisional_only.psql
select plan(92);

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

-- ============================================================================================================
-- A. Structure and the seeded method
-- ============================================================================================================
select is(pg_temp.q($q$select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid),
      p.provolatile, case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'))
    from pg_proc p where p.oid = to_regprocedure('metrics.judge_actions(jsonb,jsonb,jsonb)')$q$),
  'p_def jsonb, p_vit jsonb, p_fig jsonb -> TABLE(rule metrics.action_rule, vital metrics.health_vital, state text, '
  || 'rating metrics.health_rating, amount numeric, amount_soon numeric, kind text, confidence text, rank_value numeric)'
  || '|i|invoker|sp ok|api none',
  'judge_actions(p_def, p_vit, p_fig): immutable, invoker, search_path '''', no EXECUTE for API roles');

-- The file's numbers (packages/metrics/r1-actions.yaml, method: weights, holidays, limits), typed by hand.
select is(pg_temp.q($q$select concat_ws(' | ', m.version, m.is_current, m.definition -> 'limits', m.definition -> 'weights',
      m.definition -> 'holidays', (select string_agg(k, ',' order by k) from jsonb_object_keys(m.definition -> 'rules') k))
    from metrics.action_method m where m.version = 1$q$),
  '1 | t | {"day_gap": 2, "wait_days": 14, "reopen_days": 14, "max_per_week": 3, "min_amount_pct": 1, "sales_fall_pct": 10, '
  || '"not_relevant_days": 30} | {"high": 1, "medium": 0.6} | ["01-26", "08-15", "10-02"] | '
  || 'margin_fall,overdue_collections,sales_fall,supplier_bills,unsold_stock',
  'seed: method 1 is current and carries the rules file''s limits, weights, holidays and five rules');
select is(pg_temp.q($q$select string_agg(concat_ws(':', c.version, c.level, c.approved_by_ref, c.approved_on, coalesce(c.revoked_on::text, '-')), ', ')
    from metrics.action_certification c$q$),
  '1:provisional:OWNER-1:2026-12-25:-',
  'seed: one certification, provisional OWNER-1 on 2026-12-25 (the file''s provisional_ref and provisional_on), not revoked');
select is(pg_temp.q($q$select string_agg(e::text, ',' order by n) from unnest(enum_range(null::metrics.action_rule)) with ordinality u(e, n)$q$),
  'supplier_bills,overdue_collections,unsold_stock,margin_fall,sales_fall',
  'the five rule codes, in the order that breaks ties (AC-5)');

-- A method missing any number is refused (plan step 3): each key removed in turn from a copy of method 1.
select is(pg_temp.q(format($q$insert into metrics.action_method (version, definition, definition_sha, is_current)
      select 90, m.definition #- %L, repeat('a', 64), false from metrics.action_method m where m.version = 1 returning 'accepted'$q$, k)),
  'ERROR 23514', format('a method without %s is refused (check_violation)', array_to_string(k::text[], '.')))
  from unnest(array['{limits,min_amount_pct}', '{limits,sales_fall_pct}', '{limits,max_per_week}', '{limits,day_gap}',
                    '{limits,wait_days}', '{limits,not_relevant_days}', '{limits,reopen_days}', '{weights,high}',
                    '{weights,medium}', '{holidays}']) with ordinality u(k, o)
 order by o;
select is(pg_temp.q($q$insert into metrics.action_method (version, definition, definition_sha, is_current)
      select 91, jsonb_set(m.definition, '{limits,sales_fall_pct}', '0'), repeat('a', 64), false
        from metrics.action_method m where m.version = 1 returning 'accepted'$q$),
  'ERROR 23514', 'a method whose sales fall limit is 0 is refused (a zero limit would fire on any change)');

-- ============================================================================================================
-- B. The pure rules: metrics.judge_actions with the seeded definition
-- ============================================================================================================
-- p_vit: one entry per vital; 'watch' | 'act_now' | 'healthy' = rated with that rating, anything else = that status
-- with no rating, null = the vital is absent.
create function pg_temp.vit(p_cash text, p_margin text, p_coll text, p_stock text) returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(v, case when s in ('watch', 'act_now', 'healthy') then jsonb_build_object('status', 'rated', 'rating', s)
                                           else jsonb_build_object('status', s, 'rating', null) end), '{}'::jsonb)
    from (values ('cash', p_cash), ('margin', p_margin), ('collections', p_coll), ('stock', p_stock)) x(v, s) where s is not null $$;
-- p_fig: a null value = the figure is hidden, so it is absent (action_answer passes only figures with status ok).
create function pg_temp.fig(sup numeric, soon numeric, cust numeric, unsold numeric, gm numeric, gm_cmp numeric,
                            sales numeric, sales_cmp numeric) returns jsonb language sql as $$
  select coalesce(jsonb_object_agg(c, jsonb_build_object('value', v, 'cmp', k)) filter (where v is not null), '{}'::jsonb)
    from (values ('payables_overdue', sup, null::numeric), ('payables_due_7d', soon, null), ('overdue_receivables', cust, null),
                 ('stock_unsold_90d', unsold, null), ('gross_margin_pct_90d', gm, gm_cmp), ('net_sales_90d', sales, sales_cmp)) x(c, v, k) $$;
-- 'state rating amount amount_soon rank_value' of one rule; '-' = null; numbers without trailing zeros.
create function pg_temp.j(p_rule text, p_vit jsonb, p_fig jsonb) returns text language plpgsql as $$
declare r text;
begin
  select concat_ws(' ', x.state, coalesce(x.rating::text, '-'), coalesce(trim_scale(x.amount)::text, '-'),
                   coalesce(trim_scale(x.amount_soon)::text, '-'), coalesce(trim_scale(x.rank_value)::text, '-')) into r
    from metrics.judge_actions((select m.definition from metrics.action_method m where m.version = 1), p_vit, p_fig) x
   where x.rule::text = p_rule;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

-- Base: every vital Watch; overdue 600 + due soon 400, collections 1,000, unsold 1,000, margin 20 vs 21, sales 100,000
-- vs 100,000. Smallest amount for bills and stock = 1 % x 100,000 = 1,000. Weights: high 1 (bills, stock), medium 0.6.
select is(pg_temp.j(c.rule, c.vit, c.fig), c.expected, c.n || ' ' || c.rule || ': ' || c.label)
  from (values
  -- supplier_bills: amount = overdue; due soon beside it; minimum and rank use both (AC-3)
  ('B01', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'fires watch 600 400 1000', 'exactly on the minimum: 600 + 400 = 1,000 = 1 % of 100,000 -> card; rank (600+400) x 1'),
  ('B02', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 399.99, 1000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'one paisa under the minimum: 999.99 < 1,000 -> no card'),
  ('B03', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(0, 1000, 1000, 1000, 20, 21, 100000, 100000),
   'fires watch 0 1000 1000', 'nothing overdue, 1,000 due soon: a card with no overdue amount, only bills due soon (AC-3)'),
  ('B04', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(999.99, 0, 1000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'overdue alone just under the minimum, nothing due soon -> no card'),
  ('B05', 'supplier_bills', pg_temp.vit('act_now', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'fires act_now 600 400 1000', 'cash Act now -> the card is Act now'),
  ('B06', 'supplier_bills', pg_temp.vit('healthy', 'watch', 'watch', 'watch'), pg_temp.fig(50000, 400, 1000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'cash Healthy: no card however large the bills (AC-2)'),
  ('B07', 'supplier_bills', pg_temp.vit('not_applicable', 'watch', 'watch', 'watch'), pg_temp.fig(50000, 400, 1000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'cash not applicable: no card, and not "hidden" either (AC-2)'),
  ('B08', 'supplier_bills', pg_temp.vit('not_enough_data', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'unknown - - - -', 'cash cannot be rated: unknown, never a card or a silent "no problem"'),
  ('B09', 'supplier_bills', pg_temp.vit(null, 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'unknown - - - -', 'no cash rating at all: unknown'),
  ('B10', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(null, 400, 1000, 1000, 20, 21, 100000, 100000),
   'unknown - - - -', 'payables overdue hidden: unknown'),
  ('B11', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, null, 1000, 1000, 20, 21, 100000, 100000),
   'unknown - - - -', 'payables due in 7 days hidden: unknown (the minimum needs both)'),
  ('B12', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(3, 2, 1000, 1000, 20, 21, null, null),
   'fires watch 3 2 5', 'sales hidden: the smallest-amount test is left out, so 3 + 2 still gives a card'),
  ('B13', 'supplier_bills', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(0, 0, 1000, 1000, 20, 21, null, null),
   'quiet - - - -', 'sales hidden and nothing owed: no amount, no card'),
  -- overdue_collections
  ('B14', 'overdue_collections', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'fires watch 1000 - 1000', 'exactly on the minimum (1,000) -> card; rank 1,000 x 1'),
  ('B15', 'overdue_collections', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 999.99, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'one paisa under the minimum -> no card'),
  ('B16', 'overdue_collections', pg_temp.vit('watch', 'watch', 'act_now', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'fires act_now 1000 - 1000', 'collections Act now -> the card is Act now'),
  ('B17', 'overdue_collections', pg_temp.vit('watch', 'watch', 'healthy', 'watch'), pg_temp.fig(600, 400, 50000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'collections Healthy: no card (AC-2)'),
  ('B18', 'overdue_collections', pg_temp.vit('watch', 'watch', 'not_applicable', 'watch'), pg_temp.fig(600, 400, 50000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'collections not applicable (no credit sales): no card (AC-2)'),
  ('B19', 'overdue_collections', pg_temp.vit('watch', 'watch', 'being_checked', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'unknown - - - -', 'collections being checked: unknown'),
  ('B20', 'overdue_collections', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, null, 1000, 20, 21, 100000, 100000),
   'unknown - - - -', 'overdue receivables hidden: unknown'),
  -- unsold_stock
  ('B21', 'unsold_stock', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'fires watch 1000 - 1000', 'exactly on the minimum (1,000) -> card; rank 1,000 x 1'),
  ('B22', 'unsold_stock', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 999.99, 20, 21, 100000, 100000),
   'quiet - - - -', 'one paisa under the minimum -> no card'),
  ('B23', 'unsold_stock', pg_temp.vit('watch', 'watch', 'watch', 'healthy'), pg_temp.fig(600, 400, 1000, 50000, 20, 21, 100000, 100000),
   'quiet - - - -', 'stock Healthy: no card (AC-2)'),
  ('B24', 'unsold_stock', pg_temp.vit('watch', 'watch', 'watch', 'not_applicable'), pg_temp.fig(600, 400, 1000, 50000, 20, 21, 100000, 100000),
   'quiet - - - -', 'stock not applicable: no card (AC-2)'),
  ('B25', 'unsold_stock', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, null, 20, 21, 100000, 100000),
   'unknown - - - -', 'unsold stock hidden: unknown'),
  -- margin_fall: (comparison - margin) / 100 x sales / 3; no smallest amount (C1); from zero when margin <= 0 (C2)
  ('B26', 'margin_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'fires watch 333.33 - 199.998', '(21 - 20) / 100 x 100,000 / 3 = 333.333.. -> 333.33; rank 333.33 x 0.6 = 199.998'),
  ('B27', 'margin_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 20.01, 300, 300),
   'fires watch 0.01 - 0.006', 'tiny: 0.01 / 100 x 300 / 3 = 0.01, under 1 % of sales (3) and still a card (C1: no minimum)'),
  ('B28', 'margin_fall', pg_temp.vit('watch', 'healthy', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'margin Healthy: no card although the margin fell (AC-2)'),
  ('B29', 'margin_fall', pg_temp.vit('watch', 'not_applicable', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 100000, 100000),
   'quiet - - - -', 'margin not applicable: no card (AC-2)'),
  ('B30', 'margin_fall', pg_temp.vit('watch', 'act_now', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, -2, null, 90000, 90000),
   'fires act_now 600 - 360', 'margin -2 with no comparison: loss from zero, (0 + 2) / 100 x 90,000 / 3 = 600; rank 360 (C2)'),
  ('B31', 'margin_fall', pg_temp.vit('watch', 'act_now', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, -2, 5, 90000, 90000),
   'fires act_now 2100 - 1260', 'margin -2, comparison 5 (higher than zero): (5 + 2) / 100 x 90,000 / 3 = 2,100'),
  ('B32', 'margin_fall', pg_temp.vit('watch', 'act_now', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, -2, -5, 90000, 90000),
   'fires act_now 600 - 360', 'margin -2, comparison -5 (lower than zero): counted from zero, 600'),
  ('B33', 'margin_fall', pg_temp.vit('watch', 'act_now', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 0, null, 90000, 90000),
   'quiet - - - -', 'margin exactly 0 with no higher comparison: no amount, so no card (C2)'),
  ('B34', 'margin_fall', pg_temp.vit('watch', 'act_now', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 0, 3, 90000, 90000),
   'fires act_now 900 - 540', 'margin 0, comparison 3: 3 / 100 x 90,000 / 3 = 900'),
  ('B35', 'margin_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 22, 21, 100000, 100000),
   'quiet - - - -', 'margin above its comparison: a negative amount is no card'),
  ('B36', 'margin_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, null, null, 100000, 100000),
   'unknown - - - -', 'margin hidden: unknown'),
  ('B37', 'margin_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, null, null),
   'unknown - - - -', 'sales hidden: the amount cannot be worked out, unknown'),
  -- sales_fall: more than 10 % below the comparison and margin above 0; (comparison - sales) / 3 x margin / 100; no vital
  ('B38', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 90000, 100000),
   'quiet - - - -', 'exactly 10 % below (90,000 vs 100,000) -> no card (AC-1)'),
  ('B39', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 89999.99, 100000),
   'fires watch 666.67 - 400.002', 'one paisa past 10 %: 10,000.01 / 3 x 20 / 100 = 666.667.. -> 666.67; rank x 0.6 = 400.002'),
  ('B40', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 15, 21, 80000, 100000),
   'fires watch 1000 - 600', '20 % below at margin 15: 20,000 / 3 x 15 / 100 = 1,000'),
  ('B41', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 0, 21, 80000, 100000),
   'quiet - - - -', 'margin exactly 0: nothing to lose, no card'),
  ('B42', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, -3, 21, 80000, 100000),
   'quiet - - - -', 'margin below 0: no card'),
  ('B43', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, 50000, null),
   'quiet - - - -', 'no comparison: nothing to show'),
  ('B44', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, 20, 21, null, null),
   'unknown - - - -', 'sales hidden: unknown'),
  ('B45', 'sales_fall', pg_temp.vit('watch', 'watch', 'watch', 'watch'), pg_temp.fig(600, 400, 1000, 1000, null, null, 80000, 100000),
   'unknown - - - -', 'margin hidden while there is a comparison: unknown'),
  ('B46', 'sales_fall', pg_temp.vit('healthy', 'healthy', 'healthy', 'healthy'), pg_temp.fig(600, 400, 1000, 1000, 15, 15, 80000, 100000),
   'fires watch 1000 - 600', 'no vital of its own: fires with every vital Healthy, always at Watch'),
  ('B47', 'sales_fall', pg_temp.vit('act_now', 'act_now', 'act_now', 'act_now'), pg_temp.fig(600, 400, 1000, 1000, 15, 21, 80000, 100000),
   'fires watch 1000 - 600', 'always Watch, even when every vital is Act now')
  ) c(n, rule, vit, fig, expected, label)
 order by c.n;

select is(pg_temp.q($q$select string_agg(concat_ws(':', x.rule, coalesce(x.vital::text, '-'), x.kind, x.confidence), ', ' order by x.rule)
    from metrics.judge_actions((select m.definition from metrics.action_method m where m.version = 1), '{}', '{}') x$q$),
  'supplier_bills:cash:to_pay:high, overdue_collections:collections:to_collect:high, unsold_stock:stock:in_stock:high, '
  || 'margin_fall:margin:profit_month:medium, sales_fall:-:profit_month:medium',
  'one row per rule: its vital, kind and confidence (spec §Rules: high for bills and stock, medium for the two estimates)');

-- ============================================================================================================
-- C. Through action_answer and the weekly plan, with ratings from 05a's vital_answer
-- ============================================================================================================
select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: parts C and D write rows (rolled back); only parts A and B run on hosted', 29);
\else
set local client_min_messages = warning;

create function pg_temp.biz(p_n int) returns uuid language sql immutable as $$
  select ('b6b00000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
create function pg_temp.lnk(p_n int) returns uuid language sql immutable as $$
  select ('16b00000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;

-- A sample business (method 1 and every metric are provisional) synced an hour ago, all 7 areas passed unless
-- 'fail_sales'; one ok 04a run; one snapshot per current metric (value 1 unless given: {"code": [value, cmp]}, a cmp
-- means basis prev_3m); gates G1 pass (or not_applicable with 'g1_na'), G2 needs_confirmation with clean supplier
-- measures, G3 and G4 pass. Owner: the Nexa owner user. Returns the run id.
create function pg_temp.rseed(p_n int, p_figs jsonb, p_opts text[] default '{}') returns bigint language plpgsql as $$
declare b uuid := pg_temp.biz(p_n); l uuid := pg_temp.lnk(p_n); run bigint; mas timestamptz := now() - interval '1 hour';
begin
  insert into app.business (id, name, sector, business_type, state_code, is_sample)
    values (b, format('Rules Case %s (test)', p_n), 'electronics', 'distributor', 'KA', true);
  insert into app.membership (business_id, user_id, role) values (b, 'a0000000-0000-4000-8000-000000000001', 'owner');
  insert into app.source_link (id, business_id, source_system, source_company_id, sector, linked_at)
    values (l, b, 'tally', ('c6b00000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid, 'electronics', now() - interval '10 days');
  insert into app.source_consent (business_id, source_system, consent_text_version, granted_at)
    values (b, 'tally', 'test-v1', now() - interval '10 days');
  insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at, last_trusted_at, trusted_as_of)
    values (l, b, 601, now() - interval '1 minute', 'trusted', mas, now() - interval '2 minutes', mas);
  insert into app.mapping_state (link_id, business_id, seen_replica_run_id, last_run_id, last_attempt_at, last_status, src_fingerprint,
                                 published_run_id, published_version, published_at, mapped_replica_run_id, mapped_as_of)
    values (l, b, 601, 701, now() - interval '30 seconds', 'mapped', '{}', 701, app.cdm_mapping_version(), now() - interval '30 seconds', 601, mas);
  insert into app.area_result (link_id, business_id, area, passed, reason, issue_count, run_id, published_at)
    select l, b, a, not (('fail_' || a) = any (p_opts)), null, 0, 701, now() - interval '30 seconds'
      from unnest(array['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'stock', 'other']) a;
  insert into metrics.metric_run (business_id, link_id, mapping_run_id, source_as_of, as_of_date, status, started_at)
    values (b, l, 701, mas, (mas at time zone 'Asia/Kolkata')::date, 'ok', now() - interval '20 seconds') returning id into run;
  insert into metrics.metric_snapshot (business_id, code, version, as_of_date, value, comparison_value, comparison_basis, inputs, sources, source_as_of, run_id)
    select b, d.code, d.version, (mas at time zone 'Asia/Kolkata')::date, coalesce((p_figs -> d.code ->> 0)::numeric, 1),
           (p_figs -> d.code ->> 1)::numeric, case when (p_figs -> d.code ->> 1) is null then 'none' else 'prev_3m' end, '{}', d.areas, mas, run
      from metrics.metric_definition d where d.is_current;
  insert into metrics.data_gate_status (business_id, gate, state, reason, measures, run_id) values
    (b, 'G1', case when 'g1_na' = any (p_opts) then 'not_applicable' else 'pass' end::metrics.gate_state,
              case when 'g1_na' = any (p_opts) then 'no_credit_sales' else 'ok' end, '{}', run),
    (b, 'G2', 'needs_confirmation', 'needs_owner_confirmation', '{"pct_untracked_suppliers": 0, "pct_without_due_date": 0}', run),
    (b, 'G3', 'pass', 'ok', '{}', run), (b, 'G4', 'pass', 'ok', '{}', run);
  return run;
end $$;

-- 'rule state rating amount soon rank [hidden_reason]' for every rule of a business, in rule order.
create function pg_temp.answer(p_b uuid) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(concat_ws(' ', x.rule, x.state, coalesce(x.rating::text, '-'), coalesce(trim_scale(x.amount)::text, '-'),
      coalesce(trim_scale(x.amount_soon)::text, '-'), coalesce(trim_scale(x.rank_value)::text, '-'), x.hidden_reason), '; ' order by x.rule)
    from metrics.action_answer(%L) x$q$, p_b)) $$;
create function pg_temp.vitals(p_b uuid) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(x.vital || ':' || coalesce(x.rating::text, x.status), ' ' order by x.vital::text)
    from metrics.vital_answer(%L) x$q$, p_b)) $$;

-- The next Monday after today (India) on which neither Monday, Wednesday nor Friday is a holiday of method 1, so the
-- three due days are always Monday +0, +2, +4, and in the future (nothing is overdue when actions() is read).
select min(m::date) as monday from generate_series((now() at time zone 'Asia/Kolkata')::date + 1, (now() at time zone 'Asia/Kolkata')::date + 50, interval '1 day') m
 where extract(isodow from m) = 1
   and not exists (select from unnest(array[0, 2, 4]) o where to_char(m::date + o, 'MM-DD') in ('01-26', '08-15', '10-02')) \gset

-- ---- R1: five cards, a tie and a weight that turns the order ----------------------------------------------------------
-- Figures: cash 1,200; overdue bills 900 + due soon 100; margin 10 vs 12; sales 90,000 vs 135,000; debtor days 40;
-- overdue receivables 1,000 of 1,500; stock days 100, stock 2,000 of which 1,000 unsold.
-- Ratings (05a): cash 1,200 < 1,000 x 1.5 and not < 1,000 -> watch; margin -2 points -> act_now; collections
-- 1,000/1,500 = 66.7 % > 50 -> act_now; stock 1,000/2,000 = 50 % > 25 -> act_now.
-- Cards (minimum 1 % x 90,000 = 900): supplier watch 900 + 100, rank 1,000 · collections act_now 1,000, rank 1,000 ·
-- unsold act_now 1,000, rank 1,000 · margin act_now (12 - 10) / 100 x 90,000 / 3 = 600, rank 360 · sales_fall watch
-- (135,000 - 90,000) / 3 x 10 / 100 = 1,500, rank 900.
-- Order: Act now first: collections and unsold tie at 1,000 (rule order: collections first), then margin 360; then Watch:
-- supplier 1,000 before sales_fall 900, although the sales fall's own amount (1,500) is larger (weight 0.6).
select pg_temp.rseed(1, '{"cash_bank_balance": [1200], "payables_overdue": [900], "payables_due_7d": [100], "payables_unmatched": [0],
  "gross_margin_pct_90d": [10, 12], "net_sales_90d": [90000, 135000], "debtor_days": [40], "overdue_receivables": [1000],
  "receivables_ageing": [1500], "stock_days": [100], "stock_value": [2000], "stock_unsold_90d": [1000]}') as r1_run \gset
select is(pg_temp.vitals(pg_temp.biz(1)), 'cash:watch collections:act_now margin:act_now stock:act_now',
  'R1 premise: 05a rates cash Watch and margin, collections and stock Act now');
select is(pg_temp.answer(pg_temp.biz(1)),
  'supplier_bills fires watch 900 100 1000; overdue_collections fires act_now 1000 - 1000; unsold_stock fires act_now 1000 - 1000; '
  || 'margin_fall fires act_now 600 - 360; sales_fall fires watch 1500 - 900',
  'R1 action_answer: five cards with the hand-worked rating, amount, due-soon amount and rank value (AC-1, AC-3)');
select is(pg_temp.q(format($q$select metrics.plan_actions(%L, %s, %L)::text$q$, pg_temp.lnk(1), :r1_run, :'monday')), '',
  'R1: plan_actions on a Monday runs');
select is(pg_temp.q(format($q$select string_agg(a.rule || ':' || a.state || ':' || coalesce((a.due_on - %L::date)::text, '-'), ', '
      order by a.due_on nulls last, a.rule) from metrics.action a where a.link_id = %L$q$, :'monday', pg_temp.lnk(1))),
  'overdue_collections:open:0, unsold_stock:open:2, margin_fall:open:4, supplier_bills:held:-, sales_fall:held:-',
  'R1 plan (AC-5): Act now before Watch, the tie broken by rule order, so collections is due Monday, unsold Wednesday, '
  || 'margin Friday; the two Watch cards wait');
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format($q$select string_agg(a.rank || ':' || a.rule, ', ' order by a.rank)
    from metrics.actions(%L) a$q$, pg_temp.biz(1))),
  '1:overdue_collections, 2:unsold_stock, 3:margin_fall, 4:supplier_bills, 5:sales_fall',
  'R1 actions() rank (AC-5): the three on Today in plan order, then Watch by amount x weight: supplier (1,000 x 1) before '
  || 'the larger sales fall (1,500 x 0.6 = 900)');

-- ---- R2: a tie across rules whose order is not alphabetical ------------------------------------------------------------
-- cash 500 < 900 + 100 -> act_now; supplier act_now rank 1,000; collections act_now 1,000 (66.7 %); margin 10 vs 10 ->
-- healthy; sales 90,000 vs 90,000 -> no fall; stock unsold 0 -> no amount. Tie at 1,000: rule order puts supplier_bills
-- first (alphabetically it would be second).
select pg_temp.rseed(2, '{"cash_bank_balance": [500], "payables_overdue": [900], "payables_due_7d": [100], "payables_unmatched": [0],
  "gross_margin_pct_90d": [10, 10], "net_sales_90d": [90000, 90000], "debtor_days": [40], "overdue_receivables": [1000],
  "receivables_ageing": [1500], "stock_days": [100], "stock_value": [2000], "stock_unsold_90d": [0]}') as r2_run \gset
select is(pg_temp.answer(pg_temp.biz(2)),
  'supplier_bills fires act_now 900 100 1000; overdue_collections fires act_now 1000 - 1000; unsold_stock quiet - - - -; '
  || 'margin_fall quiet - - - -; sales_fall quiet - - - -',
  'R2 action_answer: two Act now cards tied at 1,000; nothing unsold, margin steady and sales flat give no card');
select is(pg_temp.q(format($q$select metrics.plan_actions(%L, %s, %L)::text$q$, pg_temp.lnk(2), :r2_run, :'monday')), '',
  'R2: plan_actions on the same Monday runs');
select is(pg_temp.q(format($q$select string_agg(a.rule || ':' || (a.due_on - %L::date), ', ' order by a.due_on)
    from metrics.action a where a.link_id = %L$q$, :'monday', pg_temp.lnk(2))),
  'supplier_bills:0, overdue_collections:2',
  'R2 plan (AC-5): the tie is broken the same way every run, by rule order: supplier due Monday, collections Wednesday');
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format($q$select string_agg(a.rank || ':' || a.rule, ', ' order by a.rank)
    from metrics.actions(%L) a$q$, pg_temp.biz(2))),
  '1:supplier_bills, 2:overdue_collections',
  'R2 actions() rank: the same tie order as the plan');
select is(pg_temp.q(format($q$select metrics.plan_actions(%L, %s, %L)::text$q$, pg_temp.lnk(2), :r2_run, :'monday')), '',
  'R2: a second pass on the same Monday runs');
select is(pg_temp.q(format($q$select string_agg(a.rule || ':' || (a.due_on - %L::date), ', ' order by a.due_on)
    from metrics.action a where a.link_id = %L$q$, :'monday', pg_temp.lnk(2))),
  'supplier_bills:0, overdue_collections:2',
  'R2: after the second pass the order and due days are the same');

-- ---- R3: sales hidden (the sales area fails its checks) ---------------------------------------------------------------
-- cash 1 < 3 + 2 -> act_now; stock 5 unsold of 10 -> 50 % -> act_now. Net sales, margin and debtor days need the sales
-- area, so they are hidden: margin, sales fall and collections are unknown ('check_failed'), and the smallest-amount
-- test is left out, so overdue 3 + due soon 2 and unsold 5 still give cards.
select pg_temp.rseed(3, '{"cash_bank_balance": [1], "payables_overdue": [3], "payables_due_7d": [2], "payables_unmatched": [0],
  "gross_margin_pct_90d": [10, 12], "net_sales_90d": [90000, 135000], "debtor_days": [40], "overdue_receivables": [1000],
  "receivables_ageing": [1500], "stock_days": [100], "stock_value": [10], "stock_unsold_90d": [5]}', '{fail_sales}') as r3_run \gset
select is(pg_temp.answer(pg_temp.biz(3)),
  'supplier_bills fires act_now 3 2 5; overdue_collections unknown - - - - check_failed; unsold_stock fires act_now 5 - 5; '
  || 'margin_fall unknown - - - - check_failed; sales_fall unknown - - - - check_failed',
  'R3 sales hidden: bills and stock cards without the smallest-amount test; the rules that need sales are unknown with the reason');
-- R4: the same figures with sales readable (90,000; minimum 900): the small amounts give no card.
select pg_temp.rseed(4, '{"cash_bank_balance": [1], "payables_overdue": [3], "payables_due_7d": [2], "payables_unmatched": [0],
  "gross_margin_pct_90d": [10, 10], "net_sales_90d": [90000, 90000], "debtor_days": [40], "overdue_receivables": [1000],
  "receivables_ageing": [1500], "stock_days": [100], "stock_value": [10], "stock_unsold_90d": [5]}') as r4_run \gset
select is(pg_temp.answer(pg_temp.biz(4)),
  'supplier_bills quiet - - - -; overdue_collections fires act_now 1000 - 1000; unsold_stock quiet - - - -; '
  || 'margin_fall quiet - - - -; sales_fall quiet - - - -',
  'R4 control: with sales readable, 3 + 2 and 5 are under the minimum (900) and give no card');

-- ---- R5: AC-2 with real ratings: Healthy and not applicable, amounts well above the minimum -----------------------------
-- cash 100,000 vs bills 900 + 100 -> healthy; margin 20 vs 20.4 (-0.4, not past -0.5) -> healthy although the margin rule
-- would give (20.4 - 20) / 100 x 90,000 / 3 = 120; collections: G1 does not apply -> not applicable; stock 1,000 unsold of
-- 10,000 = 10 %, not past 10 -> healthy, with 1,000 >= the minimum 900; sales flat.
select pg_temp.rseed(5, '{"cash_bank_balance": [100000], "payables_overdue": [900], "payables_due_7d": [100], "payables_unmatched": [0],
  "gross_margin_pct_90d": [20, 20.4], "net_sales_90d": [90000, 90000], "debtor_days": [40], "overdue_receivables": [1000],
  "receivables_ageing": [1500], "stock_days": [100], "stock_value": [10000], "stock_unsold_90d": [1000]}', '{g1_na}') as r5_run \gset
select is(pg_temp.vitals(pg_temp.biz(5)), 'cash:healthy collections:not_applicable margin:healthy stock:healthy',
  'R5 premise: 05a rates cash, margin and stock Healthy and collections not applicable');
select is(pg_temp.answer(pg_temp.biz(5)),
  'supplier_bills quiet - - - -; overdue_collections quiet - - - -; unsold_stock quiet - - - -; margin_fall quiet - - - -; '
  || 'sales_fall quiet - - - -',
  'R5 (AC-2): a Healthy or not-applicable vital never fires its rule, and not applicable is no card rather than hidden');
select is(pg_temp.q(format($q$select metrics.plan_actions(%L, %s, %L)::text$q$, pg_temp.lnk(5), :r5_run, :'monday')), '',
  'R5: plan_actions runs');
select is(pg_temp.q(format($q$select count(*)::text from metrics.action a where a.link_id = %L$q$, pg_temp.lnk(5))), '0',
  'R5: the plan stores no action for it');

-- ============================================================================================================
-- D. Real books: fixtures/actions/why_companies.psql, calculated by 04a's refresh_link (hand-worked in the fixture)
-- ============================================================================================================
\ir fixtures/actions/why_companies.psql
select is(pg_temp.q($q$select metrics.refresh_link('16a00000-0000-4000-8000-000000000001') || ' ' || metrics.refresh_link('16a00000-0000-4000-8000-000000000002')$q$),
  'ok ok', 'W1 and W2: 04a calculates both companies');
select is(pg_temp.vitals('b6a00000-0000-4000-8000-000000000001'), 'cash:watch collections:act_now margin:act_now stock:act_now',
  'W1 premise: cash Watch (4,440 < 3,600 x 1.5); margin, collections and stock Act now');
select is(pg_temp.answer('b6a00000-0000-4000-8000-000000000001'),
  'supplier_bills fires watch 2300 1300 3600; overdue_collections fires act_now 1200 - 1200; unsold_stock fires act_now 1000 - 1000; '
  || 'margin_fall fires act_now 66.67 - 40.002; sales_fall fires watch 100 - 60',
  'W1 (AC-1, prev_3m): suppliers 2,300 overdue + 1,300 due soon; customers 1,200; unsold 1,000; margin (25 - 15) / 100 x '
  || '2,000 / 3 = 66.67; sales fall (4,000 - 2,000) / 3 x 15 / 100 = 100');
select is(pg_temp.q($q$select string_agg(x.rule || ':' || (x.figures -> 'net_sales_90d' ->> 'basis') || ':' || trim_scale((x.figures -> 'net_sales_90d' ->> 'cmp')::numeric)
      || ':' || coalesce(trim_scale((x.figures -> 'gross_margin_pct_90d' ->> 'cmp')::numeric)::text, '-'), ', ' order by x.rule)
    from metrics.action_answer('b6a00000-0000-4000-8000-000000000001') x where x.rule in ('margin_fall', 'sales_fall')$q$),
  'margin_fall:prev_3m:4000:25, sales_fall:prev_3m:4000:25',
  'W1: both estimates compare with the average of the 3 previous months (sales 4,000, margin 25)');
select is(pg_temp.answer('b6a00000-0000-4000-8000-000000000002'),
  'supplier_bills quiet - - - -; overdue_collections quiet - - - -; unsold_stock quiet - - - -; '
  || 'margin_fall fires act_now 133.33 - 79.998; sales_fall fires watch 100 - 60',
  'W2 (AC-1, last_year): margin (40 - 30) / 100 x 4,000 / 3 = 133.33, rank x 0.6 = 79.998; sales fall (5,000 - 4,000) / 3 '
  || 'x 30 / 100 = 100; no bills, nothing unsold, no credit sales: no other card');
select is(pg_temp.q($q$select string_agg(x.rule || ':' || (x.figures -> 'net_sales_90d' ->> 'basis') || ':' || trim_scale((x.figures -> 'net_sales_90d' ->> 'cmp')::numeric)
      || ':' || trim_scale((x.figures -> 'gross_margin_pct_90d' ->> 'cmp')::numeric), ', ' order by x.rule)
    from metrics.action_answer('b6a00000-0000-4000-8000-000000000002') x where x.rule in ('margin_fall', 'sales_fall')$q$),
  'margin_fall:last_year:5000:40, sales_fall:last_year:5000:40',
  'W2: both estimates compare with the same date last year (sales 5,000, margin 40)');
-- AC-3 on real bills: KS-5A 2,000 - 500 paid (due D-10) + LT-77 800 (due D-20) overdue; KS-5B 1,000 (due D+3) + LT-78
-- 300 (due D, today) due soon; KS-5C 400 (due D+7) in neither.
select is(pg_temp.q($q$select concat_ws(' ', trim_scale(x.amount), trim_scale(x.amount_soon), trim_scale(x.amount + x.amount_soon))
    from metrics.action_answer('b6a00000-0000-4000-8000-000000000001') x where x.rule = 'supplier_bills'$q$),
  '2300 1300 3600',
  'W1 supplier card (AC-3): overdue bills only (1,500 + 800); the 1,300 due within 7 days (1,000 + the bill due today) beside it; the bill due on day 7 in neither');
-- AC-4: A (Smart Plug) and B (LED Bulb) were bought 190 days ago and sold 10 days ago; only U (Wall Fan, 20 x 50) is unsold.
select is(pg_temp.q($q$select string_agg(i.name || ' ' || trim_scale(s.value), ', ' order by i.name)
    from metrics.metric_snapshot s join cdm.item i on i.id = s.subject_id::uuid
   where s.business_id = 'b6a00000-0000-4000-8000-000000000001' and s.code = 'stock_unsold_90d' and s.subject_kind = 'item'
     and s.as_of_date = (now() at time zone 'Asia/Kolkata')::date$q$),
  'Wall Fan (W1) 1000',
  'W1 (AC-4): of three items bought 190 days ago, only the one with no sale in 90 days is in the unsold amount');
select is(pg_temp.q($q$select trim_scale(x.amount)::text from metrics.action_answer('b6a00000-0000-4000-8000-000000000001') x where x.rule = 'unsold_stock'$q$),
  '1000', 'W1 unsold card (AC-4): 1,000 = Wall Fan only, never the old stock that still sells');
select is(pg_temp.q(format($q$select metrics.plan_actions('16a00000-0000-4000-8000-000000000001', c.run_id, %L)::text
    from metrics.current_run('b6a00000-0000-4000-8000-000000000001') c$q$, :'monday')), '',
  'W1: plan_actions on the Monday runs');
select is(pg_temp.q(format($q$select string_agg(a.rule || ':' || a.state || ':' || coalesce((a.due_on - %L::date)::text, '-'), ', ' order by a.due_on nulls last, a.rule)
    from metrics.action a where a.link_id = '16a00000-0000-4000-8000-000000000001'$q$, :'monday')),
  'overdue_collections:open:0, unsold_stock:open:2, margin_fall:open:4, supplier_bills:held:-, sales_fall:held:-',
  'W1 plan on a Monday (AC-5): the three Act now cards by amount x weight (1,200; 1,000; 66.67 x 0.6); the Watch supplier '
  || 'card waits although its 3,600 is the largest');
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $q$select string_agg(a.rank || ':' || a.rule, ', ' order by a.rank)
    from metrics.actions('b6a00000-0000-4000-8000-000000000001') a$q$),
  '1:overdue_collections, 2:unsold_stock, 3:margin_fall, 4:supplier_bills, 5:sales_fall',
  'W1 actions() rank: Watch supplier (3,600) before Watch sales fall (100 x 0.6 = 60)');
\endif

select * from finish();
rollback;
