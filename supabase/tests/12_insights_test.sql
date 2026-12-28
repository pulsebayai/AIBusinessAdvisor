-- 06c All insights, plan step 4 (PR-F database): the insight rules. plan-06c.md AC-4, AC-5, AC-6; spec-insights.md
-- (Semantics, decision order, hidden reasons, settled points, interfaces, test cases); the exact SQL is
-- design/m3-insight_rules.sql (metrics.judge_insights, metrics.insight_answer, metrics.insights); the seed comes from
-- packages/metrics/r1-insights.yaml (method version 1, provisional OWNER-1).
-- File number 12: 10 (07's dashboard) and 11 (05b's health screens) are taken.
-- Parts:
--   A. Structure and the seeded method (also on hosted): the three functions' shape; method 1 carries the file's limits
--      and health limit names; a method with a missing or out-of-range number is refused.
--   B. The pure rules (metrics.judge_insights with the seeded definition and health v1's limits), also on hosted: every
--      item on, just past and exactly on its limit; comparisons 0, null and negative; the decision order; the hidden
--      reasons and their ranking; limits read from the current health method by name; the exact figures; rounding;
--      no contradiction with 05a's rate_vitals and 06a's judge_actions (sweeps); review fix R1, cases N1-N16: which
--      "not enough data" rating is quiet (nothing to judge) and which is hidden (a failing or unrun check).
--   C. End to end through metrics.insight_answer / metrics.insights on the 06a fixture (fixtures/actions/plan_seed.psql
--      plus the four figures only insights read), with ratings from vital_answer and card states from action_answer:
--      F1, F2 of the spec; certification step by step for a business that is not a sample; revocation at the next read;
--      a failed area, a Tally sync over 48 h, a gate that does not apply; AC-5 with real ratings and cards; a new health
--      method version changes the rating and the insight together; R1 end to end: G4 failing while unsold stock is readable.
-- Expected values are hand-worked from the inputs (arithmetic in the comments), never read from function output.
-- Output of a pure case: 'quiet' | 'unknown <reason>' | 'shows {k=v ...}' where {k=v} is figures.shown with keys sorted
-- and numbers without trailing zeros (the spec rounds to 1 decimal and lets the app drop ".0"); null keys are left out.
-- ' !invariant' is added when a row breaks: shows = reason null and figures set; quiet = both null; unknown = reason set,
-- figures null.
-- Hosted dev (`app.test_target = 'hosted'`): parts A and B run (B only reads the seed); C writes rows and skips.
-- Ids: fixture businesses b9a0…NNN (cases 1-12), links d9a0…NNN; users from the Nexa fixture.
begin;
\ir fixtures/provisional_only.psql
select plan(205);
-- Bodies are checked when called, so before the migration each assertion fails on its own missing object.
set local check_function_bodies = off;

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
-- One function: '<args> -> <result>|<volatility>|<definer|invoker>|<sp ok|sp missing>|<jit off|jit on>|api <API roles with EXECUTE>'.
create function pg_temp.fn(p_sig text) returns text language sql as $$
  select coalesce((select concat_ws('|', pg_get_function_arguments(p.oid) || ' -> ' || pg_get_function_result(p.oid), p.provolatile::text,
      case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end,
      case when 'jit=off' = any (coalesce(p.proconfig, '{}')) then 'jit off' else 'jit on' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'))
    from pg_proc p where p.oid = to_regprocedure(p_sig)), 'missing') $$;

-- ============================================================================================================
-- A. Structure and the seeded method
-- ============================================================================================================
select is(pg_temp.fn('metrics.judge_insights(jsonb,jsonb,jsonb,jsonb,jsonb)'),
  'p_def jsonb, p_health jsonb, p_vit jsonb, p_fig jsonb, p_cards jsonb -> TABLE(rank integer, code text, kind text, state text, '
  || 'hidden_reason text, figures jsonb)|i|invoker|sp ok|jit on|api none',
  'judge_insights(p_def, p_health, p_vit, p_fig, p_cards): immutable, invoker, search_path '''', no EXECUTE for API roles');
select is(pg_temp.fn('metrics.insight_answer(uuid)'),
  'p_business_id uuid -> TABLE(rank integer, code text, kind text, state text, hidden_reason text, figures jsonb, method_version integer, '
  || 'provisional boolean, as_of_date date, source_as_of timestamp with time zone)|s|definer|sp ok|jit off|api none',
  'insight_answer(business): stable, definer, search_path '''', jit off, no EXECUTE for API roles (internal)');
select is(pg_temp.fn('metrics.insights(uuid)'),
  'p_business_id uuid -> TABLE(rank integer, code text, kind text, state text, hidden_reason text, figures jsonb, method_version integer, '
  || 'provisional boolean, as_of_date date, source_as_of timestamp with time zone)|s|definer|sp ok|jit off|api authenticated',
  'insights(business): the same columns; stable, definer, search_path '''', EXECUTE for authenticated only');

-- The file's numbers (packages/metrics/r1-insights.yaml: limits, health_limits, the nine items), typed by hand.
select is(pg_temp.q($q$select concat_ws(' | ', m.version, m.is_current, m.definition -> 'limits', m.definition -> 'health_limits',
      (select string_agg(k || ':' || (m.definition #>> array['items', k, 'kind']) || ':' || (m.definition #> array['items', k, 'figures'])::text, ',' order by k)
         from jsonb_object_keys(m.definition -> 'items') k))
    from metrics.insight_method m where m.version = 1$q$),
  '1 | t | {"share_pct": 60, "ahead_points": 10, "sales_up_pct": 10, "expenses_up_pct": 20, "share_up_points": 10, "expenses_from_day": 10} | '
  || '{"margin_up": "margin_watch_points", "buying_ahead": "stock_days_watch_pct", "stock_faster": "stock_days_watch_pct", '
  || '"collections_faster": "debtor_days_watch_pct"} | '
  || 'buying_ahead:watch:["net_purchases_90d", "net_sales_90d", "stock_days"],collections_faster:good:["debtor_days"],'
  || 'customer_share:watch:["top3_customer_share_pct"],expenses_up:watch:["expenses_mtd"],margin_up:good:["gross_margin_pct_90d"],'
  || 'sales_up:good:["net_sales_90d"],stock_faster:good:["stock_days"],supplier_share:watch:["top_supplier_share_pct"],'
  || 'unsold_stock:watch:["stock_unsold_90d"]',
  'seed: method 1 is current and carries the rules file''s limits, health limit names and nine items (kind, figures)');
select is(pg_temp.q($q$select string_agg(concat_ws(':', c.version, c.level, c.approved_by_ref, c.approved_on, coalesce(c.revoked_on::text, '-')), ', ')
    from metrics.insight_certification c$q$),
  '1:provisional:OWNER-1:2026-12-25:-',
  'seed: one certification, provisional OWNER-1 on 2026-12-25, not revoked');
select is(pg_temp.q($q$select string_agg(k, ',' order by k) from metrics.health_method m, jsonb_object_keys(m.definition -> 'limits') k
    where m.version = 1 and k in (select jsonb_array_elements_text(jsonb_path_query_array(i.definition, '$.health_limits.*')) from metrics.insight_method i where i.version = 1)$q$),
  'debtor_days_watch_pct,margin_watch_points,stock_days_watch_pct',
  'every health limit name of method 1 is a limit of health method 1');

-- A method missing any number, or with one out of range, is refused (spec "Interfaces": 6 limits > 0, expenses_from_day
-- 1-28, 4 health_limits strings). Each key removed or changed in turn on a copy of method 1.
select is(pg_temp.q(format($q$insert into metrics.insight_method (version, definition, definition_sha, is_current)
      select 90, m.definition #- %L, repeat('a', 64), false from metrics.insight_method m where m.version = 1 returning 'accepted'$q$, k)),
  'ERROR 23514', format('a method without %s is refused (check_violation)', array_to_string(k::text[], '.')))
  from unnest(array['{limits,share_pct}', '{limits,share_up_points}', '{limits,ahead_points}', '{limits,expenses_up_pct}',
                    '{limits,expenses_from_day}', '{limits,sales_up_pct}', '{health_limits,buying_ahead}', '{health_limits,margin_up}',
                    '{health_limits,collections_faster}', '{health_limits,stock_faster}']) with ordinality u(k, o)
 order by o;
select is(pg_temp.q(format($q$insert into metrics.insight_method (version, definition, definition_sha, is_current)
      select %s, jsonb_set(m.definition, %L, %L), repeat('a', 64), false from metrics.insight_method m where m.version = 1 returning 'accepted'$q$, 100 + o, k, v)),
  e, format('%s = %s: %s', array_to_string(k::text[], '.'), v, case when e = 'accepted' then 'accepted' else 'refused' end))
  from (values (1, '{limits,share_pct}', '0', 'ERROR 23514'), (2, '{limits,sales_up_pct}', '-10', 'ERROR 23514'),
               (3, '{limits,expenses_from_day}', '0', 'ERROR 23514'), (4, '{limits,expenses_from_day}', '29', 'ERROR 23514'),
               (5, '{limits,expenses_from_day}', '28', 'accepted'), (6, '{limits,expenses_from_day}', '1', 'accepted'),
               (7, '{health_limits,margin_up}', '0.5', 'ERROR 23514'), (8, '{limits,ahead_points}', '"10"', 'ERROR 23514'))
       x(o, k, v, e)
 order by o;
select is(pg_temp.q($q$insert into metrics.insight_method (version, definition, definition_sha, is_current)
      select 92, m.definition, 'not a sha', false from metrics.insight_method m where m.version = 1 returning 'accepted'$q$),
  'ERROR 23514', 'a definition_sha that is not 64 hex characters is refused');
select is(pg_temp.q($q$insert into metrics.insight_method (version, definition, definition_sha, is_current)
      select 93, m.definition, repeat('b', 64), true from metrics.insight_method m where m.version = 1 returning 'accepted'$q$),
  'ERROR 23505', 'a second current method is refused (one current version)');
select is(pg_temp.q($q$insert into metrics.insight_certification (version, level, approved_by_ref, approved_on) values (1, 'certified', 'nobody', '2026-12-26') returning 'accepted'$q$)
          || ' ' || pg_temp.q($q$insert into metrics.insight_certification (version, level, approved_by_ref, approved_on, revoked_on) values (1, 'certified', 'CA-1', '2026-12-26', '2026-12-25') returning 'accepted'$q$)
          || ' ' || pg_temp.q($q$insert into metrics.insight_certification (version, level, approved_by_ref, approved_on) values (77, 'certified', 'CA-1', '2026-12-26') returning 'accepted'$q$),
  'ERROR 23514 ERROR 23514 ERROR 23503',
  'a certification needs a reference like CA-1, is not revoked before it was approved, and names an existing method');

-- ============================================================================================================
-- B. The pure rules: metrics.judge_insights with the seeded definition
-- ============================================================================================================
-- Base (spec "Test cases"): all inputs ok with basis prev_3m and as-of 2027-01-15, vitals Healthy, the unsold stock card
-- quiet, health v1 limits (margin 0.5 points, debtor days 15 %, stock days 20 %). Base values: supplier 50 vs 45,
-- top 3 customers 40 vs 40, purchases and sales 10,00,000 vs 10,00,000, stock days 50 vs 50, expenses 1,00,000 vs
-- 1,00,000, unsold stock 0 (no comparison), margin 20 vs 20, debtor days 60 vs 60: every item quiet.
create function pg_temp.h1() returns jsonb language sql stable as $$ select definition -> 'limits' from metrics.health_method where version = 1 $$;
create function pg_temp.def1() returns jsonb language plpgsql stable as $$
begin
  return (select definition from metrics.insight_method where version = 1);
exception when others then
  return null;   -- before the migration: every case then fails on its own (judge_insights is missing too)
end $$;
create function pg_temp.base_fig() returns jsonb language sql immutable as $$
  select jsonb_object_agg(c, jsonb_build_object('status', 'ok', 'reason', null, 'value', v, 'cmp', k,
           'basis', case when k is null then 'none' else 'prev_3m' end, 'version', 1, 'as_of', '2027-01-15'))
    from (values ('top_supplier_share_pct', 50::numeric, 45::numeric), ('top3_customer_share_pct', 40, 40), ('net_purchases_90d', 1000000, 1000000),
                 ('net_sales_90d', 1000000, 1000000), ('stock_days', 50, 50), ('expenses_mtd', 100000, 100000), ('stock_unsold_90d', 0, null),
                 ('gross_margin_pct_90d', 20, 20), ('debtor_days', 60, 60)) x(c, v, k) $$;
create function pg_temp.base_vit() returns jsonb language sql immutable as $$
  select jsonb_object_agg(v, '{"status": "rated", "reason": null, "rating": "healthy"}'::jsonb) from unnest(array['cash', 'margin', 'collections', 'stock']) v $$;
-- a with b laid over it one level deep: b's entry is merged into a's; a JSON null in b removes the entry.
create function pg_temp.merge(a jsonb, b jsonb) returns jsonb language sql immutable as $$
  select (coalesce(a, '{}') - coalesce((select array_agg(k.key) from jsonb_each(coalesce(b, '{}')) k where k.value = 'null'), '{}'))
         || coalesce((select jsonb_object_agg(k.key, coalesce(a -> k.key, '{}') || k.value) from jsonb_each(coalesce(b, '{}')) k where k.value <> 'null'), '{}') $$;
-- figures.shown as 'k=v ...' (keys sorted, trailing zeros dropped, null values left out).
create function pg_temp.shown(p jsonb) returns text language sql immutable as $$
  select '{' || coalesce((select string_agg(k.key || '=' || trim_scale((k.value #>> '{}')::numeric)::text, ' ' order by k.key)
                            from jsonb_each(p) k where k.value <> 'null'), '') || '}' $$;
create function pg_temp.out(p_state text, p_reason text, p_fig jsonb) returns text language sql immutable as $$
  select case p_state when 'shows' then 'shows ' || pg_temp.shown(p_fig -> 'shown') when 'unknown' then 'unknown ' || coalesce(p_reason, '-') else p_state end
      || case when (p_state = 'shows' and (p_reason is not null or p_fig is null)) or (p_state = 'quiet' and (p_reason is not null or p_fig is not null))
                or (p_state = 'unknown' and (p_reason is null or p_fig is not null)) or p_state not in ('shows', 'quiet', 'unknown') then ' !invariant' else '' end $$;
-- One item judged with the base laid under the given changes. p_health: keys replace the base's (version 1, usable,
-- health v1 limits). p_def: the definition to use (default method 1).
create function pg_temp.ij(p_code text, p_fig jsonb default '{}', p_vit jsonb default '{}', p_cards jsonb default '{}',
                           p_health jsonb default '{}', p_def jsonb default null) returns text language plpgsql as $$
declare r text;
begin
  select pg_temp.out(x.state, x.hidden_reason, x.figures) into r
    from metrics.judge_insights(coalesce(p_def, pg_temp.def1()), jsonb_build_object('version', 1, 'usable', true, 'limits', pg_temp.h1()) || p_health,
                                pg_temp.merge(pg_temp.base_vit(), p_vit), pg_temp.merge(pg_temp.base_fig(), p_fig),
                                pg_temp.merge('{"unsold_stock": {"state": "quiet", "reason": null}}', p_cards)) x
   where x.code = p_code;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
-- The full figures of one item (for the exact-figures cases).
create function pg_temp.ifig(p_code text, p_fig jsonb default '{}', p_vit jsonb default '{}', p_health jsonb default '{}') returns jsonb language plpgsql as $$
declare r jsonb;
begin
  select x.figures into r
    from metrics.judge_insights(pg_temp.def1(), jsonb_build_object('version', 1, 'usable', true, 'limits', pg_temp.h1()) || p_health,
                                pg_temp.merge(pg_temp.base_vit(), p_vit), pg_temp.merge(pg_temp.base_fig(), p_fig),
                                '{"unsold_stock": {"state": "quiet", "reason": null}}') x
   where x.code = p_code;
  return r;
exception when others then
  return jsonb_build_object('error', sqlstate);
end $$;

select is(pg_temp.q($q$select string_agg(concat_ws(':', x.rank, x.code, x.kind, pg_temp.out(x.state, x.hidden_reason, x.figures)), ', ' order by x.rank)
    from metrics.judge_insights(pg_temp.def1(), jsonb_build_object('version', 1, 'usable', true, 'limits', pg_temp.h1()), pg_temp.base_vit(),
                                pg_temp.base_fig(), '{"unsold_stock": {"state": "quiet", "reason": null}}') x$q$),
  '1:supplier_share:watch:quiet, 2:customer_share:watch:quiet, 3:buying_ahead:watch:quiet, 4:expenses_up:watch:quiet, 5:unsold_stock:watch:quiet, '
  || '6:sales_up:good:quiet, 7:margin_up:good:quiet, 8:collections_faster:good:quiet, 9:stock_faster:good:quiet',
  'base: one row per item, ranks 1-9 (watch 1-5, good news 6-9), every item quiet');
select is(pg_temp.q($q$select string_agg(x.code || ':' || pg_temp.out(x.state, x.hidden_reason, x.figures), ', ' order by x.rank)
    from metrics.judge_insights(pg_temp.def1(), '{}', '{}', '{}', '{}') x$q$),
  'supplier_share:unknown figure_not_certified, customer_share:unknown figure_not_certified, buying_ahead:unknown figure_not_certified, '
  || 'expenses_up:unknown figure_not_certified, unsold_stock:unknown figure_not_certified, sales_up:unknown figure_not_certified, '
  || 'margin_up:unknown figure_not_certified, collections_faster:unknown figure_not_certified, stock_faster:unknown figure_not_certified',
  'nothing given at all: every item unknown, figure_not_certified first (a missing figure is never a silent "nothing to say")');

select is(pg_temp.ij(c.code, c.fig::jsonb, c.vit::jsonb, c.cards::jsonb, c.health), c.expected, c.n || ' ' || c.code || ': ' || c.label)
  from (values
  -- supplier_share / customer_share: v > 60, or c not null and v - c > 10; shown share, comparison and change, 1 decimal
  ('S01', 'supplier_share', '{"top_supplier_share_pct": {"value": 60, "cmp": 55}}', '{}', '{}', '{}'::jsonb,
   'quiet', 'exactly 60 % (up 5): not more than 60, so no item'),
  ('S02', 'supplier_share', '{"top_supplier_share_pct": {"value": 60.0001, "cmp": 55}}', '{}', '{}', '{}',
   'shows {change_points=5 cmp_pct=55 share_pct=60}', 'just over 60 %: shows; 60.0001 rounds to 60.0, 5.0001 to 5.0'),
  ('S03', 'supplier_share', '{"top_supplier_share_pct": {"value": 55, "cmp": 45}}', '{}', '{}', '{}',
   'quiet', 'up exactly 10 points: not more than 10'),
  ('S04', 'supplier_share', '{"top_supplier_share_pct": {"value": 55.0001, "cmp": 45}}', '{}', '{}', '{}',
   'shows {change_points=10 cmp_pct=45 share_pct=55}', 'up 10.0001 points: shows'),
  ('S05', 'supplier_share', '{"top_supplier_share_pct": {"value": 72.9512, "cmp": 58.04}}', '{}', '{}', '{}',
   'shows {change_points=14.9 cmp_pct=58 share_pct=73}', 'Nexa: 72.9512 -> 73.0, 58.04 -> 58.0, 14.9112 -> 14.9'),
  ('S06', 'supplier_share', '{"top_supplier_share_pct": {"value": 59, "cmp": null, "basis": "none"}}', '{}', '{}', '{}',
   'quiet', '59 % with no comparison: under the level, no change to test'),
  ('S07', 'supplier_share', '{"top_supplier_share_pct": {"value": 61, "cmp": null, "basis": "none"}}', '{}', '{}', '{}',
   'shows {share_pct=61}', '61 % with no comparison: the level test still runs (no comparison, no change in shown)'),
  ('S08', 'supplier_share', '{"top_supplier_share_pct": {"status": "no_value", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'quiet', 'no value: quiet, not hidden'),
  ('S09', 'supplier_share', '{"top_supplier_share_pct": {"status": "being_checked", "reason": "area_failed", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown area_failed', 'being checked: unknown with the figure''s reason'),
  ('S10', 'supplier_share', '{"top_supplier_share_pct": {"status": "not_certified", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown figure_not_certified', 'figure not certified'),
  ('S11', 'supplier_share', '{"top_supplier_share_pct": null}', '{}', '{}', '{}',
   'unknown figure_not_certified', 'figure absent from the answer: counted as not certified'),
  ('S12', 'supplier_share', '{"top_supplier_share_pct": {"value": 60.05, "cmp": 50}}', '{}', '{}', '{}',
   'shows {change_points=10.1 cmp_pct=50 share_pct=60.1}', 'rounding half away from zero: 60.05 -> 60.1, 10.05 -> 10.1'),
  ('S13', 'supplier_share', '{"top_supplier_share_pct": {"status": "off", "reason": "G2_needs_owner_confirmation", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown G2_needs_owner_confirmation', 'off by a gate that applies to the business: hidden with the gate''s reason'),
  ('S14', 'supplier_share', '{"top_supplier_share_pct": {"value": 72.9512, "cmp": 58.04}}', '{}', '{}', '{"usable": false}',
   'shows {change_points=14.9 cmp_pct=58 share_pct=73}', 'health method not usable: a share needs no rating, judged normally'),
  ('C01', 'customer_share', '{"top3_customer_share_pct": {"value": 61, "cmp": 63}}', '{}', '{}', '{}',
   'shows {change_points=-2 cmp_pct=63 share_pct=61}', 'top 3 = 61 % against 63 %: over the level while falling, change -2.0'),
  ('C02', 'customer_share', '{"top3_customer_share_pct": {"value": 61, "cmp": 63.05}}', '{}', '{}', '{}',
   'shows {change_points=-2.1 cmp_pct=63.1 share_pct=61}', 'rounding half away from zero below zero: -2.05 -> -2.1, 63.05 -> 63.1'),
  ('C03', 'customer_share', '{"top3_customer_share_pct": {"value": 50, "cmp": 40}}', '{}', '{}', '{}',
   'quiet', 'up exactly 10 points'),
  ('C04', 'customer_share', '{"top3_customer_share_pct": {"value": 50.0001, "cmp": 40}}', '{}', '{}', '{}',
   'shows {change_points=10 cmp_pct=40 share_pct=50}', 'up 10.0001 points'),
  ('C05', 'customer_share', '{"top3_customer_share_pct": {"value": 45, "cmp": -6}}', '{}', '{}', '{}',
   'shows {change_points=51 cmp_pct=-6 share_pct=45}', 'a point change needs only a comparison, even one below zero: 45 - (-6) = 51 > 10'),
  -- buying_ahead: p_c, s_c, sd_c > 0, same basis; (p - p_c) s_c 100 - (s - s_c) p_c 100 > 10 p_c s_c; sd 100 > sd_c (100 + 20)
  ('B01', 'buying_ahead', '{"net_purchases_90d": {"value": 1160000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}', '{}',
   'quiet', 'p +16 %, s +6 %: the gap is exactly 10 points (1.6e13 - 0.6e13 = 1e13 = 10 x 1e12); sd +25 %'),
  ('B02', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}', '{}',
   'shows {purchases_change_pct=16.1 sales_change_pct=6 stock_days_change_pct=25}', 'p +16.1 %, s +6 %: gap 10.1 > 10; 6250 > 50 x 120 = 6000'),
  ('B03', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 60}}', '{}', '{}', '{}',
   'quiet', 'stock days +20 % exactly: 6000 is not more than 6000'),
  ('B04', 'buying_ahead', '{"net_purchases_90d": {"value": 1160000}, "net_sales_90d": {"value": 1070000}, "stock_days": {"value": 43}}', '{}', '{}', '{}',
   'quiet', 'Nexa: purchases +16 %, sales +7 % (gap 9), stock days down 14 %'),
  ('B05', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000, "basis": "last_year"}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}', '{}',
   'quiet', 'purchases compared with last year, sales with 3 months: not tested'),
  ('B06', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000, "cmp": 0}, "stock_days": {"value": 62.5}}', '{}', '{}', '{}',
   'quiet', 'sales comparison 0: no growth can be worked out, never infinite'),
  ('B07', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000, "cmp": 0}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}', '{}',
   'quiet', 'purchases comparison 0'),
  ('B08', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000, "cmp": -100000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}', '{}',
   'quiet', 'purchases comparison below zero: never sign-flipped into a growth'),
  ('B09', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5, "cmp": 0}}', '{}', '{}', '{}',
   'quiet', 'stock days comparison 0'),
  ('B10', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5, "cmp": null, "basis": "none"}}', '{}', '{}', '{}',
   'quiet', 'stock days without a comparison'),
  ('B11', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}', '{"usable": false}',
   'unknown rating_not_certified', 'health method not usable for this business: it only borrows the limit, still hidden'),
  ('B12', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}',
   jsonb_build_object('limits', pg_temp.h1() - 'stock_days_watch_pct'),
   'unknown rating_limit_missing', 'the current health method lacks stock_days_watch_pct'),
  ('B13', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}',
   jsonb_build_object('limits', pg_temp.h1() || '{"stock_days_watch_pct": 0}'),
   'unknown rating_limit_missing', 'the named health limit is 0'),
  ('B14', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}',
   jsonb_build_object('limits', pg_temp.h1() || '{"stock_days_watch_pct": 30}'),
   'quiet', 'a health method whose stock Watch limit is 30 %: +25 % is not over it (the limit is read from the health method)'),
  ('B15', 'buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}', '{}', '{}',
   jsonb_build_object('limits', pg_temp.h1() || '{"stock_days_watch_pct": 24.9}'),
   'shows {purchases_change_pct=16.1 sales_change_pct=6 stock_days_change_pct=25}', 'stock Watch limit 24.9 %: 6250 > 50 x 124.9 = 6245'),
  ('B16', 'buying_ahead', '{"stock_days": {"status": "off", "reason": "G3_negative_stock", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown G3_negative_stock', 'stock days off by a failing check: hidden with the gate''s reason'),
  ('B17', 'buying_ahead', '{"stock_days": {"status": "off", "reason": "G3_no_stock_items", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'quiet', 'stock days off because the business has no stock items: nothing to judge'),
  ('B18', 'buying_ahead', '{"stock_days": {"status": "off", "reason": "G4_no_stock_items", "value": null, "cmp": null}, '
          '"net_sales_90d": {"status": "being_checked", "reason": "area_failed", "value": null, "cmp": null}}', '{}', '{}', '{"usable": false}',
   'quiet', 'decision order (1): a gate that does not apply wins over a hidden figure and an unusable health method'),
  ('B19', 'buying_ahead', '{"net_purchases_90d": {"status": "no_value", "value": null, "cmp": null}, '
          '"stock_days": {"status": "being_checked", "reason": "stale", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'quiet', 'decision order (1): an input without a value wins over a hidden one'),
  ('B20', 'buying_ahead', '{"net_sales_90d": {"status": "not_certified", "value": null, "cmp": null}}', '{}', '{}', '{"usable": false}',
   'unknown figure_not_certified', 'reasons: figure_not_certified before rating_not_certified'),
  ('B21', 'buying_ahead', '{"stock_days": {"status": "pending", "value": null, "cmp": null}}', '{}', '{}',
   jsonb_build_object('limits', pg_temp.h1() - 'stock_days_watch_pct'),
   'unknown rating_limit_missing', 'reasons: rating_limit_missing before a figure''s own reason'),
  ('B22', 'buying_ahead', '{"net_purchases_90d": {"status": "being_checked", "reason": "stale", "value": null, "cmp": null}, '
          '"net_sales_90d": {"status": "no_data", "reason": "no_link", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown no_link', 'reasons: no_data before being_checked'),
  ('B23', 'buying_ahead', '{"net_purchases_90d": {"status": "pending", "value": null, "cmp": null}, '
          '"net_sales_90d": {"status": "being_checked", "reason": "stale", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown stale', 'reasons: being_checked before pending'),
  ('B24', 'buying_ahead', '{"net_purchases_90d": {"status": "pending", "value": null, "cmp": null}, '
          '"stock_days": {"status": "off", "reason": "G3_negative_stock", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown pending', 'reasons: pending (no reason text: the status) before off'),
  ('B25', 'buying_ahead', '{"net_purchases_90d": {"status": "being_checked", "reason": "too_old", "value": null, "cmp": null}, '
          '"net_sales_90d": {"status": "being_checked", "reason": "area_failed", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'unknown area_failed', 'reasons: a tie of rank broken by reason text (area_failed before too_old)'),
  -- expenses_up: day of its as-of date >= 10; c > 0; v 100 > c 120
  ('E01', 'expenses_up', '{"expenses_mtd": {"value": 120000}}', '{}', '{}', '{}', 'quiet', '1,20,000 against 1,00,000 on the 15th: exactly 20 %'),
  ('E02', 'expenses_up', '{"expenses_mtd": {"value": 120001}}', '{}', '{}', '{}', 'shows {change_pct=20}', '1,20,001: 20.001 % -> 20.0'),
  ('E03', 'expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-01-09"}}', '{}', '{}', '{}', 'quiet', '+25 % on the 9th: before the 10th'),
  ('E04', 'expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-01-10"}}', '{}', '{}', '{}', 'shows {change_pct=25}', '+25 % on the 10th'),
  ('E05', 'expenses_up', '{"expenses_mtd": {"value": 125000, "cmp": -5000}}', '{}', '{}', '{}', 'quiet', 'comparison below zero'),
  ('E06', 'expenses_up', '{"expenses_mtd": {"value": 125000, "cmp": 0}}', '{}', '{}', '{}', 'quiet', 'comparison 0: never infinite'),
  ('E07', 'expenses_up', '{"expenses_mtd": {"value": 125000, "cmp": null, "basis": "none"}}', '{}', '{}', '{}', 'quiet', 'no comparison'),
  ('E08', 'expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-02-28"}}', '{}', '{}', '{}', 'shows {change_pct=25}', 'the 28th of February counts as from the 10th'),
  ('E09', 'expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-01-31"}}', '{}', '{}', '{"usable": false}', 'shows {change_pct=25}',
   'health method not usable: expenses need no rating'),
  -- unsold_stock: v > 0 and the card rule unsold_stock quiet; shown {} (the amount is the figure)
  ('U01', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{}', '{}', '{}', 'shows {}', '3,30,000, stock Healthy, card quiet'),
  ('U02', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{"stock": {"rating": "watch"}}', '{"unsold_stock": {"state": "fires"}}', '{}',
   'quiet', 'the card rule fires (open, held, done or dismissed): the card owns it'),
  ('U03', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{}', '{"unsold_stock": {"state": "unknown", "reason": "not_certified"}}', '{}',
   'unknown card_not_certified', 'card rules not certified'),
  ('U04', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{}', '{"unsold_stock": null}', '{}',
   'unknown card_not_certified', 'no card answer at all: counted as not certified'),
  ('U05', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{}', '{"unsold_stock": {"state": "unknown", "reason": "check_failed"}}', '{}',
   'unknown check_failed', 'card hidden for its own reason: that reason'),
  ('U06', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{"stock": {"status": "not_certified", "rating": null}}', '{}', '{}',
   'unknown rating_not_certified', 'stock rating not certified'),
  ('U07', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{"stock": {"status": "not_certified", "rating": null}}',
   '{"unsold_stock": {"state": "unknown", "reason": "not_certified"}}', '{}',
   'unknown rating_not_certified', 'reasons: rating_not_certified before card_not_certified'),
  ('U08', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{"stock": null}', '{}', '{}',
   'unknown rating_not_certified', 'no stock rating at all: counted as not certified'),
  ('U09', 'unsold_stock', '{"stock_unsold_90d": {"value": 0}}', '{}', '{}', '{}', 'quiet', 'nothing unsold'),
  ('U10', 'unsold_stock', '{"stock_unsold_90d": {"value": -100}}', '{}', '{}', '{}', 'quiet', 'below zero: nothing to show'),
  ('U11', 'unsold_stock', '{"stock_unsold_90d": {"value": 5000}}', '{"stock": {"rating": "watch"}}', '{}', '{}',
   'shows {}', 'stock Watch but the card quiet (under its smallest amount): the watch item shows'),
  ('U12', 'unsold_stock', '{"stock_unsold_90d": {"value": 5000}}', '{"stock": {"status": "not_applicable", "reason": "G3_no_stock_items", "rating": null}}', '{}', '{}',
   'quiet', 'stock not applicable: quiet'),
  ('U13', 'unsold_stock', '{"stock_unsold_90d": {"value": 5000}}', '{"stock": {"status": "being_checked", "reason": "stale", "rating": null}}',
   '{"unsold_stock": {"state": "unknown", "reason": "stale"}}', '{}', 'unknown stale', 'stock rating being checked: the rating''s reason'),
  ('U14', 'unsold_stock', '{"stock_unsold_90d": {"status": "being_checked", "reason": "area_failed", "value": null, "cmp": null}}', '{}',
   '{"unsold_stock": {"state": "unknown", "reason": "not_certified"}}', '{}', 'unknown card_not_certified',
   'reasons: card_not_certified before a figure''s own reason'),
  ('U15', 'unsold_stock', '{"stock_unsold_90d": {"value": 5000}}', '{"stock": {"status": "being_checked", "reason": "zz_rating", "rating": null}}',
   '{"unsold_stock": {"state": "unknown", "reason": "aa_card"}}', '{}', 'unknown zz_rating', 'reasons: the rating''s reason before the card''s, whatever the text'),
  ('U16', 'unsold_stock', '{"stock_unsold_90d": {"value": 5000}}', '{"stock": {"status": "not_certified", "rating": null}}', '{"unsold_stock": {"state": "fires"}}', '{}',
   'quiet', 'decision order (2): a firing card wins over a hidden rating'),
  ('U17', 'unsold_stock', '{"stock_unsold_90d": {"status": "off", "reason": "G3_no_stock_items", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'quiet', 'no stock items: nothing to judge'),
  -- sales_up: c > 0; v 100 > c 110
  ('G01', 'sales_up', '{"net_sales_90d": {"value": 1100000}}', '{}', '{}', '{}', 'quiet', '11,00,000 against 10,00,000: exactly 10 %'),
  ('G02', 'sales_up', '{"net_sales_90d": {"value": 1100001}}', '{}', '{}', '{}', 'shows {change_pct=10}', '11,00,001: 10.0001 % -> 10.0'),
  ('G03', 'sales_up', '{"net_sales_90d": {"value": 1100001, "cmp": null, "basis": "none"}}', '{}', '{}', '{}', 'quiet', 'no comparison'),
  ('G04', 'sales_up', '{"net_sales_90d": {"value": 1100001, "cmp": 0}}', '{}', '{}', '{}', 'quiet', 'comparison 0'),
  ('G05', 'sales_up', '{"net_sales_90d": {"value": 100000, "cmp": -50000}}', '{}', '{}', '{}', 'quiet', 'comparison below zero'),
  ('G06', 'sales_up', '{"net_sales_90d": {"value": 1100500}}', '{}', '{}', '{}', 'shows {change_pct=10.1}', '10.05 % -> 10.1 (half away from zero)'),
  ('G07', 'sales_up', '{"net_sales_90d": {"value": 1100001}}', '{}', '{}', '{"usable": false}', 'shows {change_pct=10}', 'sales need no rating'),
  ('G08', 'sales_up', '{"net_sales_90d": {"status": "off", "reason": "G4_no_recent_sales", "value": null, "cmp": null}}', '{}', '{}', '{}',
   'quiet', 'no recent sales: nothing to judge'),
  -- margin_up: margin rated Healthy; v - c > margin_watch_points (0.5)
  ('M01', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.5}}', '{}', '{}', '{}', 'quiet', '20.5 against 20: exactly 0.5 points'),
  ('M02', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.5001}}', '{}', '{}', '{}', 'shows {change_points=0.5 margin_pct=20.5}', 'up 0.5001 points'),
  ('M03', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8}}', '{"margin": {"rating": "watch"}}', '{}', '{}', 'quiet', 'margin rated Watch: no good news'),
  ('M04', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8}}', '{"margin": {"rating": "act_now"}}', '{}', '{}', 'quiet', 'margin rated Act now: no good news'),
  ('M05', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8}}', '{}', '{}', '{"usable": false}', 'unknown rating_not_certified', 'health method not usable'),
  ('M06', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8}}', '{"margin": {"status": "not_certified", "rating": null}}', '{}', '{}',
   'unknown rating_not_certified', 'margin rating not certified'),
  ('M07', 'margin_up', '{"gross_margin_pct_90d": {"status": "pending", "value": null, "cmp": null}}', '{"margin": {"status": "pending", "rating": null}}', '{}', '{}',
   'unknown pending', 'margin pending'),
  ('M08', 'margin_up', '{"gross_margin_pct_90d": {"value": 1, "cmp": -0.5}}', '{}', '{}', '{}', 'shows {change_points=1.5 margin_pct=1}',
   'comparison below zero: a point change needs only a comparison (1 - (-0.5) = 1.5)'),
  ('M09', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8, "cmp": null, "basis": "none"}}', '{}', '{}', '{}', 'quiet', 'no comparison'),
  ('M10', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8}}', '{"margin": {"status": "not_enough_data", "reason": "no_comparison", "rating": null}}', '{}', '{}',
   'quiet', 'margin cannot be rated: quiet'),
  ('M11', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8}}', '{}', '{}', jsonb_build_object('limits', pg_temp.h1() || '{"margin_watch_points": 1}'),
   'quiet', 'a health method whose margin Watch limit is 1 point: +0.8 is not over it'),
  -- collections_faster: collections Healthy; v > 0, c > 0, v 100 < c (100 - 15)
  ('D01', 'collections_faster', '{"debtor_days": {"value": 51}}', '{}', '{}', '{}', 'quiet', '51 against 60: down exactly 15 % (5100 = 5100)'),
  ('D02', 'collections_faster', '{"debtor_days": {"value": 50.999}}', '{}', '{}', '{}', 'shows {down_pct=15}', '50.999: down 15.0017 % -> 15.0'),
  ('D03', 'collections_faster', '{"debtor_days": {"value": 0}}', '{}', '{}', '{}', 'quiet', 'debtor days 0: no customer credit to speak of'),
  ('D04', 'collections_faster', '{"debtor_days": {"value": -5}}', '{}', '{}', '{}', 'quiet', 'below zero'),
  ('D05', 'collections_faster', '{"debtor_days": {"value": 40, "cmp": 0}}', '{}', '{}', '{}', 'quiet', 'comparison 0'),
  ('D06', 'collections_faster', '{"debtor_days": {"value": 40, "cmp": null, "basis": "none"}}', '{}', '{}', '{}', 'quiet', 'no comparison'),
  ('D07', 'collections_faster', '{"debtor_days": {"value": 40}}', '{"collections": {"status": "not_applicable", "reason": "G1_no_credit_sales", "rating": null}}', '{}', '{}',
   'quiet', 'collections not applicable (no credit sales)'),
  ('D08', 'collections_faster', '{"debtor_days": {"value": 40}}', '{"collections": {"rating": "watch"}}', '{}', '{}', 'quiet', 'collections rated Watch'),
  ('D09', 'collections_faster', '{"debtor_days": {"value": 45}}', '{}', '{}', '{}', 'shows {down_pct=25}', '45 against 60: down 25 %'),
  ('D10', 'collections_faster', '{"debtor_days": {"status": "being_checked", "reason": "area_failed", "value": null, "cmp": null}}',
   '{"collections": {"status": "not_applicable", "reason": "G1_no_credit_sales", "rating": null}}', '{}', '{}',
   'quiet', 'decision order (2) before (3): a rating that does not apply wins over a hidden figure'),
  -- stock_faster: stock Healthy; v > 0, c > 0, v 100 < c (100 - 20)
  ('K01', 'stock_faster', '{"stock_days": {"value": 40}}', '{}', '{}', '{}', 'quiet', '40 against 50: down exactly 20 %'),
  ('K02', 'stock_faster', '{"stock_days": {"value": 39}}', '{}', '{}', '{}', 'shows {down_pct=22}', '39: down 22 %'),
  ('K03', 'stock_faster', '{"stock_days": {"value": 39}}', '{"stock": {"status": "being_checked", "reason": "stale", "rating": null}}', '{}', '{}',
   'unknown stale', 'stock rating being checked'),
  ('K04', 'stock_faster', '{"stock_days": {"value": 39}}', '{"stock": {"rating": "watch"}}', '{}', '{}', 'quiet', 'stock rated Watch'),
  ('K05', 'stock_faster', '{"stock_days": {"status": "off", "reason": "G4_no_stock_items", "value": null, "cmp": null}}', '{}', '{}', '{}', 'quiet', 'no stock items'),
  ('K06', 'stock_faster', '{"stock_days": {"value": 39}}', '{}', '{}', jsonb_build_object('limits', pg_temp.h1() || '{"stock_days_watch_pct": 25}'),
   'quiet', 'a health method whose stock Watch limit is 25 %: down 22 % is not over it'),
  ('K07', 'stock_faster', '{"stock_days": {"status": "being_checked", "reason": "area_failed", "value": null, "cmp": null}}',
   '{"stock": {"status": "being_checked", "reason": "stale", "rating": null}}', '{}', '{}', 'unknown area_failed', 'reasons: the figure''s before the rating''s'),
  ('K08', 'stock_faster', '{"stock_days": {"value": 39}}', '{"stock": {"rating": "healthy"}}', '{}', '{"usable": false}',
   'unknown rating_not_certified', 'health method not usable, even with a Healthy rating given')
  ) c(n, code, fig, vit, cards, health, expected, label)
 order by c.n;

-- The limits come from the definition, and health limits by the names it gives.
select is(pg_temp.ij('expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-02-27"}}', '{}', '{}', '{}',
                     jsonb_set(pg_temp.def1(), '{limits,expenses_from_day}', '28'))
          || ' / ' || pg_temp.ij('expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-02-28"}}', '{}', '{}', '{}',
                     jsonb_set(pg_temp.def1(), '{limits,expenses_from_day}', '28')),
  'quiet / shows {change_pct=25}', 'expenses_from_day is read from the definition: with 28, the 27th is quiet and the 28th shows');
select is(pg_temp.ij('supplier_share', '{"top_supplier_share_pct": {"value": 64, "cmp": 60}}', '{}', '{}', '{}',
                     jsonb_set(pg_temp.def1(), '{limits,share_pct}', '65'))
          || ' / ' || pg_temp.ij('sales_up', '{"net_sales_90d": {"value": 1150000}}', '{}', '{}', '{}', jsonb_set(pg_temp.def1(), '{limits,sales_up_pct}', '15'))
          || ' / ' || pg_temp.ij('buying_ahead', '{"net_purchases_90d": {"value": 1161000}, "net_sales_90d": {"value": 1060000}, "stock_days": {"value": 62.5}}',
                                 '{}', '{}', '{}', jsonb_set(pg_temp.def1(), '{limits,ahead_points}', '10.2'))
          || ' / ' || pg_temp.ij('expenses_up', '{"expenses_mtd": {"value": 125000}}', '{}', '{}', '{}', jsonb_set(pg_temp.def1(), '{limits,expenses_up_pct}', '25')),
  'quiet / quiet / quiet / quiet',
  'share_pct, sales_up_pct, ahead_points and expenses_up_pct are read from the definition (64 % under 65; +15 % not over 15; gap 10.1 under 10.2; +25 % not over 25)');
select is(pg_temp.ij('margin_up', '{"gross_margin_pct_90d": {"value": 21.6}}', '{}', '{}', '{}',
                     jsonb_set(pg_temp.def1(), '{health_limits,margin_up}', '"margin_act_points"'))
          || ' / ' || pg_temp.ij('margin_up', '{"gross_margin_pct_90d": {"value": 21.5}}', '{}', '{}', '{}',
                     jsonb_set(pg_temp.def1(), '{health_limits,margin_up}', '"margin_act_points"'))
          || ' / ' || pg_temp.ij('collections_faster', '{"debtor_days": {"value": 50}}', '{}', '{}', '{}',
                     jsonb_set(pg_temp.def1(), '{health_limits,collections_faster}', '"debtor_days_act_pct"')),
  'shows {change_points=1.6 margin_pct=21.6} / quiet / quiet',
  'a health limit is read by the name in the definition: margin_act_points (1.5) shows +1.6 and not +1.5; debtor_days_act_pct (30) keeps -16.7 % quiet');
select is(pg_temp.ij('stock_faster', '{"stock_days": {"value": 39}}', '{}', '{}', jsonb_build_object('limits', pg_temp.h1() || '{"stock_days_watch_pct": 21.9}'))
          || ' / ' || pg_temp.ij('stock_faster', '{"stock_days": {"value": 39}}', '{}', '{}', jsonb_build_object('limits', pg_temp.h1() || '{"stock_days_watch_pct": 22}'))
          || ' / ' || pg_temp.ij('collections_faster', '{"debtor_days": {"value": 50.999}}', '{}', '{}', jsonb_build_object('limits', pg_temp.h1() || '{"debtor_days_watch_pct": 15.1}')),
  'shows {down_pct=22} / quiet / quiet',
  'good news uses the current health limit exactly: 3900 < 50 x 78.1 = 3905 shows; 3900 < 50 x 78 = 3900 does not; 15.0017 % is under 15.1');

-- Exact figures (spec "Interfaces"): {<code>: {value, cmp, basis, version}, shown: {…}, health_method?: n}; nothing else.
select is(pg_temp.ifig('supplier_share', '{"top_supplier_share_pct": {"value": 72.9512, "cmp": 58.04, "version": 3}}'),
  '{"top_supplier_share_pct": {"value": 72.9512, "cmp": 58.04, "basis": "prev_3m", "version": 3}, "shown": {"share_pct": 73.0, "cmp_pct": 58.0, "change_points": 14.9}}'::jsonb,
  'figures of a share: the figure as given (value, comparison, basis, version; no status, reason or date) and shown; no health_method');
select is(pg_temp.ifig('buying_ahead', '{"net_purchases_90d": {"value": 1161000, "version": 2}, "net_sales_90d": {"value": 1060000, "version": 4}, "stock_days": {"value": 62.5}}',
                       '{}', '{"version": 7}'),
  '{"net_purchases_90d": {"value": 1161000, "cmp": 1000000, "basis": "prev_3m", "version": 2}, '
  '"net_sales_90d": {"value": 1060000, "cmp": 1000000, "basis": "prev_3m", "version": 4}, '
  '"stock_days": {"value": 62.5, "cmp": 50, "basis": "prev_3m", "version": 1}, '
  '"shown": {"purchases_change_pct": 16.1, "sales_change_pct": 6.0, "stock_days_change_pct": 25.0}, "health_method": 7}'::jsonb,
  'figures of buying_ahead: its three figures, shown, and the health method version whose limit it used');
select is(pg_temp.ifig('unsold_stock', '{"stock_unsold_90d": {"value": 330000}}', '{}', '{"version": 7}'),
  '{"stock_unsold_90d": {"value": 330000, "cmp": null, "basis": "none", "version": 1}, "shown": {}, "health_method": 7}'::jsonb,
  'figures of unsold_stock: the figure, an empty shown (the amount is the figure) and the health method version of its rating');
select is(pg_temp.ifig('margin_up', '{"gross_margin_pct_90d": {"value": 20.5001}}', '{}', '{"version": 7}'),
  '{"gross_margin_pct_90d": {"value": 20.5001, "cmp": 20, "basis": "prev_3m", "version": 1}, "shown": {"margin_pct": 20.5, "change_points": 0.5}, "health_method": 7}'::jsonb,
  'figures of margin_up, with the health method version');
select is(pg_temp.ifig('sales_up', '{"net_sales_90d": {"value": 1100001}}', '{}', '{"version": 7}'),
  '{"net_sales_90d": {"value": 1100001, "cmp": 1000000, "basis": "prev_3m", "version": 1}, "shown": {"change_pct": 10.0}}'::jsonb,
  'figures of sales_up: no health_method (it uses no health limit and no rating)');
select is(pg_temp.ifig('expenses_up', '{"expenses_mtd": {"value": 125000, "as_of": "2027-01-10"}}'),
  '{"expenses_mtd": {"value": 125000, "cmp": 100000, "basis": "prev_3m", "version": 1}, "shown": {"change_pct": 25.0}}'::jsonb,
  'figures of expenses_up: no as-of date inside (it is a column of the answer)');

-- AC-5, pure sweeps against the 05a and 06a rules themselves.
-- (a) sales_up never shows while 06a's sales_fall card fires, and both do fire somewhere in the sweep: sales from 8,50,000
--     to 11,50,000 against 10,00,000, step 500, margin 20.
select is(pg_temp.q($q$
  with s as (select v from generate_series(850000, 1150000, 500) v),
  j as (select s.v,
      (select x.state from metrics.judge_insights(pg_temp.def1(), jsonb_build_object('version', 1, 'usable', true, 'limits', pg_temp.h1()), pg_temp.base_vit(),
               pg_temp.merge(pg_temp.base_fig(), jsonb_build_object('net_sales_90d', jsonb_build_object('value', s.v))), '{"unsold_stock": {"state": "quiet"}}') x
        where x.code = 'sales_up') as up,
      (select a.state from metrics.judge_actions((select m.definition from metrics.action_method m where m.version = 1),
               '{"cash": {"status": "rated", "rating": "healthy"}, "margin": {"status": "rated", "rating": "healthy"}, "collections": {"status": "rated", "rating": "healthy"}, "stock": {"status": "rated", "rating": "healthy"}}',
               jsonb_build_object('net_sales_90d', jsonb_build_object('value', s.v, 'cmp', 1000000), 'gross_margin_pct_90d', jsonb_build_object('value', 20, 'cmp', 20))) a
        where a.rule = 'sales_fall') as fall
    from s)
  select concat_ws(' ', count(*) filter (where up = 'shows' and fall = 'fires'), count(*) filter (where up = 'shows'), count(*) filter (where fall = 'fires'), count(*)) from j$q$),
  '0 100 100 601',
  'AC-5: sales_up and the sales fall card never both: of 601 sales values, 100 show sales_up (11,00,500 and up), 100 fire the card (8,99,500 and down), none both');
-- (b) buying_ahead's stock-days half is the health stock Watch test: with purchases ahead (gap 10.1), stock days from 55
--     to 65 against 50, step 0.01, unsold 0: buying_ahead shows exactly where 05a's rate_vitals rates stock Watch or worse.
select is(pg_temp.q($q$
  with s as (select v from generate_series(55::numeric, 65::numeric, 0.01) v),
  j as (select s.v,
      (select x.state from metrics.judge_insights(pg_temp.def1(), jsonb_build_object('version', 1, 'usable', true, 'limits', pg_temp.h1()), pg_temp.base_vit(),
               pg_temp.merge(pg_temp.base_fig(), jsonb_build_object('net_purchases_90d', jsonb_build_object('value', 1161000), 'net_sales_90d', jsonb_build_object('value', 1060000),
                                                                    'stock_days', jsonb_build_object('value', s.v))), '{"unsold_stock": {"state": "quiet"}}') x
        where x.code = 'buying_ahead') as ins,
      (select r.rating::text from metrics.rate_vitals((select h.definition from metrics.health_method h where h.version = 1),
               jsonb_build_object('stock_days', jsonb_build_object('value', s.v, 'cmp', 50), 'stock_value', jsonb_build_object('value', 1000000),
                                  'stock_unsold_90d', jsonb_build_object('value', 0))) r where r.vital = 'stock') as rating
    from s)
  select concat_ws(' ', count(*) filter (where (ins = 'shows') <> (rating <> 'healthy')), count(*) filter (where ins = 'shows'), count(*)) from j$q$),
  '0 500 1001',
  'AC-5: buying_ahead shows exactly where the stock rating is Watch or worse: 500 of 1,001 stock-days values (60.01 to 65), no disagreement');

-- Review fix R1 (spec-insights.md, cases N1-N16): a vital `not_enough_data` is quiet only when its reason means there is
-- nothing to judge (G1_no_credit_sales, G3_no_stock_items, G4_no_stock_items, G4_no_recent_sales, no_value,
-- no_comparison); any other reason (a failing check, a check not run yet, no reason at all) hides the item at the vital's
-- rank: after the figures' reasons, before the card's, whatever the text. The decision order is unchanged: a firing card
-- or an input that does not apply still wins.
select is(pg_temp.ij(c.code, c.fig::jsonb, c.vit::jsonb, c.cards::jsonb), c.expected, c.n || ' ' || c.code || ': ' || c.label)
  from (values
  ('N01', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}, "stock_days": {"status": "off", "reason": "G4_cost_coverage_low", "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_cost_coverage_low", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "G4_cost_coverage_low"}}',
   'unknown G4_cost_coverage_low', 'G4 failing (item costs), unsold 3,30,000 readable: the stock rating cannot be made for a failing check, so hidden, not quiet'),
  ('N02', 'stock_faster', '{"stock_days": {"status": "off", "reason": "G4_cost_coverage_low", "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_cost_coverage_low", "rating": null}}', '{}',
   'unknown G4_cost_coverage_low', 'G4 failing: stock days off and the stock rating not made: hidden'),
  ('N03', 'margin_up', '{"gross_margin_pct_90d": {"status": "off", "reason": "G4_cost_coverage_low", "value": null, "cmp": null}}',
   '{"margin": {"status": "not_enough_data", "reason": "G4_cost_coverage_low", "rating": null}}', '{}',
   'unknown G4_cost_coverage_low', 'G4 failing: margin off and the margin rating not made: hidden'),
  ('N04', 'unsold_stock', '{"stock_unsold_90d": {"status": "off", "reason": "G3_negative_stock", "value": null, "cmp": null}, '
          '"stock_days": {"status": "off", "reason": "G3_negative_stock", "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "G3_negative_stock", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "G3_negative_stock"}}',
   'unknown G3_negative_stock', 'G3 failing (negative stock): figure, rating and card all hidden for it'),
  ('N05', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_not_checked", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "G4_not_checked"}}',
   'unknown G4_not_checked', 'a gate not run yet is not "nothing to judge": hidden'),
  ('N06', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}, "stock_days": {"status": "off", "reason": "G4_no_recent_sales", "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_no_recent_sales", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "G4_no_recent_sales"}}',
   'quiet', 'no recent sales: the gate does not apply, nothing to judge (the known dormant-business edge)'),
  ('N07', 'stock_faster', '{"stock_days": {"status": "off", "reason": "G4_no_recent_sales", "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_no_recent_sales", "rating": null}}', '{}',
   'quiet', 'no recent sales: stock days off for a gate that does not apply: quiet'),
  ('N08', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}',
   '{"stock": {"status": "not_enough_data", "reason": "G3_no_stock_items", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "G3_no_stock_items"}}',
   'quiet', 'stock rating not made because there are no stock items: quiet'),
  ('N09', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}, "stock_days": {"status": "no_value", "reason": null, "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "no_value", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "no_value"}}',
   'quiet', 'stock rating not made because an input has no value: quiet'),
  ('N10', 'margin_up', '{"gross_margin_pct_90d": {"value": 20.8, "cmp": null, "basis": "none"}}',
   '{"margin": {"status": "not_enough_data", "reason": "no_comparison", "rating": null}}', '{}',
   'quiet', 'margin 20.8 without a comparison, rating not made for no_comparison: quiet'),
  ('N11', 'collections_faster', '{"debtor_days": {"value": 40}}',
   '{"collections": {"status": "not_enough_data", "reason": "G1_bills_not_usable", "rating": null}}', '{}',
   'unknown G1_bills_not_usable', 'debtor days 40 against 60 (down 33 %) but the bills check fails: hidden, never good news'),
  ('N12', 'stock_faster', '{"stock_days": {"value": 39}}',
   '{"stock": {"status": "not_enough_data", "reason": null, "rating": null}}', '{}',
   'unknown not_enough_data', 'stock days 39 against 50 with a rating not made for no stated reason: fails closed, the status as reason'),
  ('N13', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}',
   '{"stock": {"status": "not_enough_data", "reason": "zz_gate", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "aa_card"}}',
   'unknown zz_gate', 'reasons: the rating''s not-enough-data reason before the card''s, whatever the text'),
  ('N14', 'unsold_stock', '{"stock_unsold_90d": {"status": "being_checked", "reason": "stale", "value": null, "cmp": null}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_cost_coverage_low", "rating": null}}', '{"unsold_stock": {"state": "unknown", "reason": "stale"}}',
   'unknown stale', 'reasons: the figure''s own reason before the rating''s not-enough-data reason'),
  ('N15', 'unsold_stock', '{"stock_unsold_90d": {"value": 330000}}',
   '{"stock": {"status": "not_enough_data", "reason": "G4_cost_coverage_low", "rating": null}}', '{"unsold_stock": {"state": "fires"}}',
   'quiet', 'decision order (2): a firing card wins over a rating hidden by a failing check'),
  ('N16', 'sales_up', '{"net_sales_90d": {"value": 1100001}, "gross_margin_pct_90d": {"status": "off", "reason": "G4_cost_coverage_low", "value": null, "cmp": null}}',
   '{"margin": {"status": "not_enough_data", "reason": "G4_cost_coverage_low", "rating": null}}', '{}',
   'shows {change_pct=10}', 'sales 11,00,001 against 10,00,000 (10.0001 % -> 10.0) with G4 failing: sales_up reads no rating and no G4 figure, so it shows')
  ) c(n, code, fig, vit, cards, expected, label)
 order by c.n;

-- ============================================================================================================
-- C. End to end: insight_answer and insights on the 06a fixture
-- ============================================================================================================
select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: part C writes rows (rolled back); parts A and B run on hosted', 41);
\else
set local client_min_messages = warning;
\ir fixtures/actions/plan_seed.psql
-- The four figures only insights read (F1 of the spec): supplier 72.9512 % against 58.04 %, top 3 customers 40 % against
-- 41 %, purchases 90,00,000 against 90,00,000, expenses 1,00,000 against 1,00,000.
insert into pg_temp.act_fig0 values ('top_supplier_share_pct', 72.9512, 58.04, 'prev_3m'), ('top3_customer_share_pct', 40, 41, 'prev_3m'),
  ('net_purchases_90d', 9000000, 9000000, 'prev_3m'), ('expenses_mtd', 100000, 100000, 'prev_3m');

-- 'rank code state[/reason]' for every item of case p_n, through insight_answer (as postgres, the owner).
create function pg_temp.ia(p_n int) returns text language sql as $$
  select pg_temp.q(format($f$select string_agg(x.rank || ' ' || x.code || ' ' || x.state || coalesce('/' || x.hidden_reason, ''), '; ' order by x.rank)
    from metrics.insight_answer(%L) x$f$, pg_temp.ab(p_n))) $$;
-- The same through metrics.insights as user p_uid (default the owner), only the rows it returns; 'no rows' if none.
create function pg_temp.ins(p_n int, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns text language sql as $$
  select coalesce(nullif(pg_temp.as_user(p_uid, format($f$select string_agg(x.rank || ' ' || x.code || ' ' || x.state || coalesce('/' || x.hidden_reason, ''), '; ' order by x.rank)
    from metrics.insights(%L) x$f$, pg_temp.ab(p_n))), 'NULL'), 'no rows') $$;
create function pg_temp.vit(p_n int) returns text language sql as $$
  select pg_temp.q(format($f$select string_agg(x.vital || ':' || coalesce(x.rating::text, x.status), ' ' order by x.vital::text) from metrics.vital_answer(%L) x$f$, pg_temp.ab(p_n))) $$;
create function pg_temp.cards(p_n int) returns text language sql as $$
  select pg_temp.q(format($f$select string_agg(x.rule || ':' || x.state || coalesce('/' || x.hidden_reason, ''), ' ' order by x.rule) from metrics.action_answer(%L) x$f$, pg_temp.ab(p_n))) $$;
create function pg_temp.ifigs(p_n int, p_code text) returns jsonb language plpgsql as $$
begin
  return (select x.figures from metrics.insight_answer(pg_temp.ab(p_n)) x where x.code = p_code);
exception when others then
  return jsonb_build_object('error', sqlstate);
end $$;
create function pg_temp.mver(p_code text) returns int language sql stable as $$
  select version from metrics.metric_definition where code = p_code and is_current $$;

select is(concat_ws(' ', pg_temp.act_seed(1) > 0, pg_temp.act_seed(2, '{not_sample}') > 0, pg_temp.act_seed(3, '{too_old}') > 0,
                    pg_temp.act_seed(4) > 0, pg_temp.act_seed(5) > 0, pg_temp.act_seed(6) > 0, pg_temp.act_seed(7) > 0,
                    pg_temp.act_seed(8) > 0, pg_temp.act_seed(9) > 0, pg_temp.act_seed(10) > 0, pg_temp.act_seed(11) > 0, pg_temp.act_seed(12, '{not_sample}') > 0),
  't t t t t t t t t t t t', 'setup: twelve fixture cases seeded (2 and 12 not samples, 3 synced 49 h ago)');

-- ---- F1: the fixture as is ----------------------------------------------------------------------------------------------
-- Ratings (fixture): cash Act now, collections Act now (overdue 60 %), margin Watch (-1 point), stock Watch (unsold 15 %).
-- Cards: all five fire. Insights: supplier 72.9512 > 60 shows; top 3 = 40 vs 41 quiet; buying_ahead: purchases flat,
-- sales -14.3 %, gap 14.3 > 10 but stock days flat (5000 not > 6000): quiet; expenses flat; unsold_stock: the card fires;
-- sales down; margin Watch; collections Act now; stock Watch: all quiet.
select is(pg_temp.vit(1) || ' | ' || pg_temp.cards(1),
  'cash:act_now collections:act_now margin:watch stock:watch | supplier_bills:fires overdue_collections:fires unsold_stock:fires margin_fall:fires sales_fall:fires',
  'F1 premise: 05a and 06a rate and fire as the fixture says');
select is(pg_temp.ia(1),
  '1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; '
  || '7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'F1 insight_answer: only supplier_share shows; unsold stock is the card''s');
select is(pg_temp.ifigs(1, 'supplier_share'),
  jsonb_build_object('top_supplier_share_pct', jsonb_build_object('value', 72.9512, 'cmp', 58.04, 'basis', 'prev_3m', 'version', pg_temp.mver('top_supplier_share_pct')),
                     'shown', '{"share_pct": 73.0, "cmp_pct": 58.0, "change_points": 14.9}'::jsonb),
  'F1 figures of supplier_share: the stored figure with its version, and shown');
select is(pg_temp.q(format($f$select string_agg(distinct concat_ws(' ', x.method_version, x.provisional, x.as_of_date = r.as_of_date, x.source_as_of = m.mapped_as_of), ',')
    from metrics.insight_answer(%L) x cross join metrics.metric_run r cross join app.mapping_state m where r.id = pg_temp.arun(1) and m.link_id = pg_temp.al(1)$f$, pg_temp.ab(1))),
  '1 t t t',
  'F1 every row: method 1, provisional, as_of_date = the figures'' Tally date, source_as_of = the Tally sync time of the published snapshot');
select is(pg_temp.ins(1), '1 supplier_share shows', 'F1 insights() as the owner: quiet items are left out');
select is(pg_temp.q(format($f$select pg_temp.fig(1, 'stock_unsold_90d', 128000)$f$)) || ' ' || pg_temp.vit(1) || ' | ' || pg_temp.cards(1),
  'stock_unsold_90d cash:act_now collections:act_now margin:watch stock:healthy | supplier_bills:fires overdue_collections:fires unsold_stock:quiet margin_fall:fires sales_fall:fires',
  'F1 then: unsold stock 1,28,000 of 40,00,000 = 3.2 % -> stock Healthy (stock days flat), so the card rule is quiet');
select is(pg_temp.ia(1),
  '1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock shows; 6 sales_up quiet; '
  || '7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'F1 then: unsold_stock shows below the card line; stock Healthy but stock days flat, so no stock_faster');
select is(pg_temp.ifigs(1, 'unsold_stock'),
  jsonb_build_object('stock_unsold_90d', jsonb_build_object('value', 128000, 'cmp', null, 'basis', 'none', 'version', pg_temp.mver('stock_unsold_90d')),
                     'shown', '{}'::jsonb, 'health_method', 1),
  'F1 figures of unsold_stock: the figure, an empty shown, health method 1');
select is(pg_temp.ins(1) || ' | ' || pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000002'),
  '1 supplier_share shows; 5 unsold_stock shows | no rows',
  'F1 insights(): the owner sees the two rows in rank order; a user who is not a member sees none');

-- ---- F2: certification and revocation, at the next read ---------------------------------------------------------------
select is(pg_temp.ia(2), (select string_agg(r || ' ' || c || ' unknown/not_certified', '; ' order by r) from unnest(array['supplier_share', 'customer_share',
    'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster']) with ordinality u(c, r)),
  'F2 not a sample (method provisional): every item unknown, not_certified');
select is(pg_temp.q(format($f$select count(*) filter (where x.figures is null) || '/' || count(*) || ' ' || bool_and(x.provisional) || ' ' || min(x.method_version)
    from metrics.insight_answer(%L) x$f$, pg_temp.ab(2))) || ' | ' || pg_temp.ins(2),
  '9/9 true 1 | ' || (select string_agg(r || ' ' || c || ' unknown/not_certified', '; ' order by r) from unnest(array['supplier_share', 'customer_share',
    'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster']) with ordinality u(c, r)),
  'F2 not a sample: no figures on any row; the owner gets the nine unknown rows (so the page can say why)');
select is(pg_temp.q($f$update metrics.insight_certification set revoked_on = '2026-12-26' where version = 1 returning 'revoked'$f$) || ' ' || pg_temp.ia(1),
  'revoked ' || (select string_agg(r || ' ' || c || ' unknown/not_certified', '; ' order by r) from unnest(array['supplier_share', 'customer_share',
    'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster']) with ordinality u(c, r)),
  'F2 AC-6: the insight certification revoked: at the next read every item of the sample is unknown, not_certified');
select is(pg_temp.q($f$update metrics.insight_certification set revoked_on = null where version = 1 returning 'restored'$f$) || ' ' || pg_temp.ins(1),
  'restored 1 supplier_share shows; 5 unsold_stock shows', 'F2: restored, the next read shows them again');
select is(pg_temp.q($f$update metrics.health_certification set revoked_on = '2026-12-26' returning 'revoked'$f$) || ' ' || pg_temp.ia(1),
  'revoked 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead unknown/rating_not_certified; 4 expenses_up quiet; '
  || '5 unsold_stock unknown/rating_not_certified; 6 sales_up quiet; 7 margin_up unknown/rating_not_certified; '
  || '8 collections_faster unknown/rating_not_certified; 9 stock_faster unknown/rating_not_certified',
  'F2: the health method revoked: rows 3, 5, 7, 8, 9 unknown, rating_not_certified; the other four judged normally');
select is(pg_temp.q($f$update metrics.health_certification set revoked_on = null returning 'restored'$f$)
          || ' ' || pg_temp.q($f$update metrics.action_certification set revoked_on = '2026-12-26' returning 'revoked'$f$) || ' ' || pg_temp.ia(1),
  'restored revoked 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock unknown/card_not_certified; '
  || '6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'the card rules revoked: unsold_stock cannot know whether the card applies, so it is unknown, card_not_certified');
select is(pg_temp.q($f$update metrics.action_certification set revoked_on = null returning 'restored'$f$) || ' ' || pg_temp.ia(1),
  'restored 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock shows; 6 sales_up quiet; '
  || '7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet', 'the card rules restored');

-- ---- Hidden inputs (AC-6) -----------------------------------------------------------------------------------------------
-- Case 3: Tally sync 49 h ago: every figure being checked (too_old), every rating and card hidden: all nine unknown, too_old.
select is(pg_temp.ia(3), (select string_agg(r || ' ' || c || ' unknown/too_old', '; ' order by r) from unnest(array['supplier_share', 'customer_share',
    'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster']) with ordinality u(c, r)),
  'AC-6: Tally sync over 48 h old: every item unknown with the reason too_old');
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format($f$select concat_ws(' ', count(*), count(x.figures), count(x.as_of_date), count(x.source_as_of))
    from metrics.insights(%L) x$f$, pg_temp.ab(3))),
  '9 0 0 0', 'too_old as the owner: nine unknown rows, no figures, no as-of date or time (nothing readable)');
-- Case 4: the purchases area fails its checks: supplier share, purchases, stock days and margin are hidden (check_failed).
--   supplier_share, buying_ahead, margin_up, stock_faster unknown check_failed; unsold_stock: its figure is fine but the
--   stock rating (stock days) and the card are hidden, both check_failed; customer share, expenses and sales readable
--   and quiet; collections Act now: quiet.
select is(pg_temp.q(format($f$update app.area_result set passed = false where link_id = %L and area = 'purchases' returning area$f$, pg_temp.al(4))) || ' ' || pg_temp.ia(4),
  'purchases 1 supplier_share unknown/check_failed; 2 customer_share quiet; 3 buying_ahead unknown/check_failed; 4 expenses_up quiet; '
  || '5 unsold_stock unknown/check_failed; 6 sales_up quiet; 7 margin_up unknown/check_failed; 8 collections_faster quiet; 9 stock_faster unknown/check_failed',
  'AC-6: a failed purchases area: every item that needs one of its figures, a rating or a card built on them is unknown, check_failed');
select is(pg_temp.q(format($f$select concat_ws(' ', x.as_of_date = r.as_of_date, x.source_as_of = m.mapped_as_of) from metrics.insight_answer(%L) x
    cross join metrics.metric_run r cross join app.mapping_state m where x.rank = 1 and r.id = pg_temp.arun(4) and m.link_id = pg_temp.al(4)$f$, pg_temp.ab(4))),
  't t', 'a failed area: as_of_date and source_as_of still come from the readable figures');
-- Case 5: no credit sales (G1 not applicable): the collections rating does not apply, so debtor days down 33 % (40 vs
-- 60) is quiet, never unknown; the collections card is quiet too.
select is(pg_temp.q(format($f$update metrics.data_gate_status set state = 'not_applicable', reason = 'no_credit_sales' where business_id = %L and gate = 'G1' returning gate::text$f$, pg_temp.ab(5)))
          || ' ' || pg_temp.fig(5, 'debtor_days', 40, 60) || ' ' || pg_temp.vit(5) || ' | ' || pg_temp.ia(5),
  'G1 debtor_days cash:act_now collections:not_applicable margin:watch stock:watch | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; '
  || '4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'an input that does not apply makes its item quiet: collections not applicable, collections_faster quiet');

-- ---- AC-5 with real ratings and cards -----------------------------------------------------------------------------------
-- Case 6: debtor days 48 against 60 (-20 %) but overdue 15,00,000 of 50,00,000 = 30 % > 25: collections Watch, so no
-- good news; the collections card fires. Then overdue 10,00,000 = 20 %: Healthy, the card is quiet, and
-- collections_faster shows down 20.0 % (1 - 48/60).
select is(pg_temp.fig(6, 'debtor_days', 48, 60) || ' ' || pg_temp.fig(6, 'overdue_receivables', 1500000) || ' ' || pg_temp.vit(6) || ' | '
          || pg_temp.cards(6) || ' | ' || pg_temp.ia(6),
  'debtor_days overdue_receivables cash:act_now collections:watch margin:watch stock:watch | supplier_bills:fires overdue_collections:fires unsold_stock:fires '
  || 'margin_fall:fires sales_fall:fires | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; '
  || '6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'AC-5: customers pay 20 % faster but collections are Watch (30 % overdue): no good news beside the Watch rating and its card');
select is(pg_temp.fig(6, 'overdue_receivables', 1000000) || ' ' || pg_temp.vit(6) || ' | ' || pg_temp.cards(6) || ' | ' || pg_temp.ia(6)
          || ' | ' || pg_temp.shown(pg_temp.ifigs(6, 'collections_faster') -> 'shown'),
  'overdue_receivables cash:act_now collections:healthy margin:watch stock:watch | supplier_bills:fires overdue_collections:quiet unsold_stock:fires '
  || 'margin_fall:fires sales_fall:fires | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; '
  || '6 sales_up quiet; 7 margin_up quiet; 8 collections_faster shows; 9 stock_faster quiet | {down_pct=20}',
  'AC-5: overdue 20 %: collections Healthy, no card, and the good news shows (down 20.0 %)');
-- Case 7: stock days 38 against 50 (-24 %) with unsold 15 %: stock Watch, the unsold card fires: neither stock_faster nor
-- unsold_stock. Then unsold 1,28,000 (3.2 %): stock Healthy (stock days down, not up), card quiet: both show.
select is(pg_temp.fig(7, 'stock_days', 38, 50) || ' ' || pg_temp.ia(7),
  'stock_days 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; '
  || '7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'AC-5: stock moving 24 % faster while stock is Watch (15 % unsold) and the unsold card fires: no good news, no watch item');
select is(pg_temp.fig(7, 'stock_unsold_90d', 128000) || ' ' || pg_temp.vit(7) || ' | ' || pg_temp.ia(7) || ' | ' || pg_temp.shown(pg_temp.ifigs(7, 'stock_faster') -> 'shown'),
  'stock_unsold_90d cash:act_now collections:act_now margin:watch stock:healthy | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; '
  || '4 expenses_up quiet; 5 unsold_stock shows; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster shows | {down_pct=24}',
  'AC-5: stock Healthy: stock_faster (down 24.0 %) and unsold_stock show');
-- R1 end to end, case 7 as just left (stock Healthy, stock_faster and unsold_stock shown): gate G4 now fails for low
-- item-cost coverage. 04a hides margin and stock days (gates G3, G4) as off G4_cost_coverage_low; unsold stock (gate G3
-- only) stays readable. 05a cannot rate margin or stock (not_enough_data, the gate reason); 06a's unsold card is
-- unknown. Insights: buying_ahead (stock days off), unsold_stock (stock rating), margin_up and stock_faster are hidden
-- with G4_cost_coverage_low, not quiet; supplier_share still shows; the rest are judged as before (collections Act
-- now, sales down, customer share and expenses flat: quiet).
select is(pg_temp.q(format($f$update metrics.data_gate_status set state = 'fail', reason = 'cost_coverage_low' where business_id = %L and gate = 'G4' returning gate::text$f$, pg_temp.ab(7)))
          || ' ' || pg_temp.q(format($f$select string_agg(x.code || ':' || x.status || coalesce('/' || x.reason, ''), ' ' order by x.code) from metrics.metric_answer(%L) x
               where x.code in ('gross_margin_pct_90d', 'stock_days', 'stock_unsold_90d')$f$, pg_temp.ab(7)))
          || ' ' || pg_temp.vit(7)
          || ' | ' || pg_temp.q(format($f$select x.rule || ':' || x.state || coalesce('/' || x.hidden_reason, '') from metrics.action_answer(%L) x where x.rule = 'unsold_stock'$f$, pg_temp.ab(7)))
          || ' | ' || pg_temp.ia(7),
  'G4 gross_margin_pct_90d:off/G4_cost_coverage_low stock_days:off/G4_cost_coverage_low stock_unsold_90d:ok '
  || 'cash:act_now collections:act_now margin:not_enough_data stock:not_enough_data | unsold_stock:unknown/G4_cost_coverage_low | '
  || '1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead unknown/G4_cost_coverage_low; 4 expenses_up quiet; '
  || '5 unsold_stock unknown/G4_cost_coverage_low; 6 sales_up quiet; 7 margin_up unknown/G4_cost_coverage_low; 8 collections_faster quiet; '
  || '9 stock_faster unknown/G4_cost_coverage_low',
  'R1 end to end: G4 failing while unsold stock is readable: unsold_stock, margin_up and stock_faster are hidden (being checked), never silently quiet');
-- Case 8: purchases 1,20,00,000 against 1,00,00,000 (+20 %), sales 1,05,00,000 against 1,00,00,000 (+5 %): gap 15;
-- unsold 1,00,000 (2.5 %, and under the unsold card's smallest amount, 1 % x 1,05,00,000 = 1,05,000), stock days 62.5
-- against 50 (+25 % > 20): stock Watch by stock days, so buying_ahead shows {20.0, 5.0, 25.0}. Then stock days 60 (+20 % exactly): stock Healthy and buying_ahead quiet: they change together.
select is(pg_temp.fig(8, 'net_purchases_90d', 12000000, 10000000) || ' ' || pg_temp.fig(8, 'net_sales_90d', 10500000, 10000000) || ' '
          || pg_temp.fig(8, 'stock_unsold_90d', 100000) || ' ' || pg_temp.fig(8, 'stock_days', 62.5, 50) || ' ' || pg_temp.vit(8) || ' | ' || pg_temp.ia(8)
          || ' | ' || pg_temp.shown(pg_temp.ifigs(8, 'buying_ahead') -> 'shown') || ' hm ' || (pg_temp.ifigs(8, 'buying_ahead') ->> 'health_method'),
  'net_purchases_90d net_sales_90d stock_unsold_90d stock_days cash:act_now collections:act_now margin:watch stock:watch | 1 supplier_share shows; '
  || '2 customer_share quiet; 3 buying_ahead shows; 4 expenses_up quiet; 5 unsold_stock shows; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; '
  || '9 stock_faster quiet | {purchases_change_pct=20 sales_change_pct=5 stock_days_change_pct=25} hm 1',
  'AC-5: buying ahead shows together with a stock Watch rating from stock days (+25 %); unsold stock below the card line shows too');
select is(pg_temp.fig(8, 'stock_days', 60, 50) || ' ' || pg_temp.vit(8) || ' | ' || pg_temp.ia(8),
  'stock_days cash:act_now collections:act_now margin:watch stock:healthy | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; '
  || '4 expenses_up quiet; 5 unsold_stock shows; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'AC-5: stock days +20 % exactly: stock Healthy and buying_ahead quiet together');
-- A new health method (version 2: stock Watch at +30 %), current and provisional: case 8 at +25 % is Healthy and quiet;
-- at +31 % (65.5) Watch and buying_ahead shows, recording health method 2. The insight method stays version 1.
select is(pg_temp.q($f$insert into metrics.health_method (version, definition, definition_sha, is_current)
      select 2, jsonb_set(definition, '{limits,stock_days_watch_pct}', '30'), repeat('c', 64), false from metrics.health_method where version = 1 returning 'v2'$f$)
          || ' ' || pg_temp.q($f$update metrics.health_method set is_current = false where version = 1 returning 'x'$f$)
          || pg_temp.q($f$update metrics.health_method set is_current = true where version = 2 returning 'x'$f$)
          || ' ' || pg_temp.q($f$insert into metrics.health_certification (version, level, approved_by_ref, approved_on) values (2, 'provisional', 'OWNER-1', '2026-12-26') returning 'cert'$f$)
          || ' ' || pg_temp.fig(8, 'stock_days', 62.5, 50) || ' ' || pg_temp.vit(8) || ' | ' || pg_temp.ia(8),
  'v2 xx cert stock_days cash:act_now collections:act_now margin:watch stock:healthy | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; '
  || '4 expenses_up quiet; 5 unsold_stock shows; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'health method 2 (stock Watch over 30 %): +25 % is Healthy on the tile and quiet in the insights, at the next read');
select is(pg_temp.fig(8, 'stock_days', 65.5, 50) || ' ' || pg_temp.vit(8) || ' | '
          || pg_temp.q(format($f$select string_agg(x.code || ' ' || x.state || ' hm ' || coalesce(x.figures ->> 'health_method', '-') || ' v' || x.method_version, ', ' order by x.rank)
               from metrics.insight_answer(%L) x where x.state = 'shows'$f$, pg_temp.ab(8))),
  'stock_days cash:act_now collections:act_now margin:watch stock:watch | supplier_share shows hm - v1, buying_ahead shows hm 2 v1, unsold_stock shows hm 2 v1',
  'health method 2: +31 % is Watch and buying_ahead shows, recording health method 2; the insight method is still version 1');
select is(pg_temp.q($f$update metrics.health_method set is_current = false where version = 2 returning 'x'$f$)
          || pg_temp.q($f$update metrics.health_method set is_current = true where version = 1 returning 'x'$f$) || ' ' || pg_temp.vit(8),
  'xx cash:act_now collections:act_now margin:watch stock:watch', 'health method 1 current again (stock days +31 % is Watch under 20 % too)');
-- Case 9: sales 1,15,00,000 against 1,00,00,000 (+15 %): sales_up shows 15.0 and the sales fall card is quiet. Then
-- 85,00,000 (-15 %): the card fires and sales_up is quiet.
select is(pg_temp.fig(9, 'net_sales_90d', 11500000, 10000000) || ' ' || pg_temp.cards(9) || ' | ' || pg_temp.ia(9)
          || ' | ' || pg_temp.shown(pg_temp.ifigs(9, 'sales_up') -> 'shown'),
  'net_sales_90d supplier_bills:fires overdue_collections:fires unsold_stock:fires margin_fall:fires sales_fall:quiet | 1 supplier_share shows; '
  || '2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up shows; 7 margin_up quiet; 8 collections_faster quiet; '
  || '9 stock_faster quiet | {change_pct=15}',
  'AC-5: sales +15 %: good news, no sales fall card');
select is(pg_temp.fig(9, 'net_sales_90d', 8500000, 10000000) || ' ' || pg_temp.cards(9) || ' | ' || pg_temp.ia(9),
  'net_sales_90d supplier_bills:fires overdue_collections:fires unsold_stock:fires margin_fall:fires sales_fall:fires | 1 supplier_share shows; '
  || '2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; '
  || '9 stock_faster quiet',
  'AC-5: sales -15 %: the card fires, no good news about sales');
-- Case 10: margin 21 against 20 (+1 point): margin Healthy, no margin card, margin_up shows {21.0, 1.0}.
select is(pg_temp.fig(10, 'gross_margin_pct_90d', 21, 20) || ' ' || pg_temp.vit(10) || ' | ' || pg_temp.ia(10)
          || ' | ' || pg_temp.shown(pg_temp.ifigs(10, 'margin_up') -> 'shown'),
  'gross_margin_pct_90d cash:act_now collections:act_now margin:healthy stock:watch | 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; '
  || '4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; 7 margin_up shows; 8 collections_faster quiet; 9 stock_faster quiet | {change_points=1 margin_pct=21}',
  'margin up 1 point with margin Healthy: good news (the margin fall card is quiet)');
-- Case 11: expenses 1,25,000 against 1,00,000 (+25 %): shows only from the 10th of the figures' month (the Tally date of
-- the run, not today).
select is(pg_temp.fig(11, 'expenses_mtd', 125000, 100000) || ' ' || pg_temp.q(format($f$select x.state from metrics.insight_answer(%L) x where x.code = 'expenses_up'$f$, pg_temp.ab(11))),
  'expenses_mtd ' || case when extract(day from (select as_of_date from metrics.metric_run where id = pg_temp.arun(11))) >= 10 then 'shows' else 'quiet' end,
  'expenses +25 %: shows when the figures'' Tally date is on or after the 10th of its month, else quiet');

-- ---- Certification step by step, for a business that is not a sample (case 12) ------------------------------------------
-- Everything provisional: every item unknown not_certified (above, case 2). Now each method certified in turn.
select is(pg_temp.q($f$insert into metrics.insight_certification (version, level, approved_by_ref, approved_on) values (1, 'certified', 'CA-1', '2026-12-26') returning 'c'$f$)
          || ' ' || pg_temp.ia(12),
  'c ' || (select string_agg(r || ' ' || c || ' unknown/figure_not_certified', '; ' order by r) from unnest(array['supplier_share', 'customer_share',
    'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster']) with ordinality u(c, r)),
  'insight rules certified, figures still provisional: every item unknown, figure_not_certified');
select is(pg_temp.q($f$insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on)
      select code, version, 'certified', 'CA-1', '2026-12-26' from metrics.metric_definition where is_current returning 'c'$f$) || ' ' || pg_temp.ia(12),
  'c 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead unknown/rating_not_certified; 4 expenses_up quiet; 5 unsold_stock unknown/rating_not_certified; '
  || '6 sales_up quiet; 7 margin_up unknown/rating_not_certified; 8 collections_faster unknown/rating_not_certified; 9 stock_faster unknown/rating_not_certified',
  'figures certified, ratings not: the four items without a rating are judged; the other five unknown, rating_not_certified');
select is(pg_temp.q($f$insert into metrics.health_certification (version, level, approved_by_ref, approved_on) values (1, 'certified', 'CA-1', '2026-12-26') returning 'c'$f$)
          || ' ' || pg_temp.ia(12),
  'c 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock unknown/card_not_certified; '
  || '6 sales_up quiet; 7 margin_up quiet; 8 collections_faster quiet; 9 stock_faster quiet',
  'ratings certified, cards not: unsold_stock unknown, card_not_certified; good news quiet beside Watch and Act now ratings');
select is(pg_temp.q($f$insert into metrics.action_certification (version, level, approved_by_ref, approved_on) values (1, 'certified', 'CA-1', '2026-12-26') returning 'c'$f$)
          || ' ' || pg_temp.ia(12) || ' | ' || pg_temp.ins(12)
          || ' | ' || pg_temp.q(format($f$select string_agg(distinct x.provisional::text, ',') from metrics.insight_answer(%L) x$f$, pg_temp.ab(12))),
  'c 1 supplier_share shows; 2 customer_share quiet; 3 buying_ahead quiet; 4 expenses_up quiet; 5 unsold_stock quiet; 6 sales_up quiet; 7 margin_up quiet; '
  || '8 collections_faster quiet; 9 stock_faster quiet | 1 supplier_share shows | false',
  'everything certified: the business that is not a sample sees its insight; provisional is false');
select is(pg_temp.q($f$update metrics.insight_certification set revoked_on = '2026-12-27' where level = 'certified' returning 'r'$f$) || ' ' || pg_temp.ins(12),
  'r ' || (select string_agg(r || ' ' || c || ' unknown/not_certified', '; ' order by r) from unnest(array['supplier_share', 'customer_share',
    'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster']) with ordinality u(c, r)),
  'AC-6: the certified level revoked: only the provisional one is left, so the non-sample business is back to not_certified at the next read');
\endif

select * from finish();
rollback;
