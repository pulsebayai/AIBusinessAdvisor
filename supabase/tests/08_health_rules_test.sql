-- 05a health-score, plan step 3 (M1 + M2, rules part): spec AC-1 to AC-6, §Rules (method version 1); the exact SQL is
-- design/m1-health_rules.sql, the reviewed text design/r1-health.yaml.
-- Pure functions: metrics.rate_vitals(p_def, p_fig) and metrics.score_vitals(p_def, p_ratings). Every expected value
-- below is worked out by hand from the spec's Rules table; the working is in the comments next to each case.
-- p_def is the literal pg_temp.def() (the spec's numbers typed in here, not read from the seed), so a wrong seed and
-- a wrong function cannot cancel out; one assertion at the end compares the seeded method with the same literal.
-- Figures: pg_temp.fig(<overrides>) = an all-Healthy base set with some codes replaced. Base (all Healthy):
--   cash 1,000; bills overdue 100 + due in 7 days 100 = 200; unmatched 0     -> 1,000 >= 1.5 x 200 = 300: Healthy
--   margin 20 vs 20 (change 0)                                                 -> Healthy
--   debtor days 40 vs 40 (+0%); overdue 0 of open bills 1,000 (0%)             -> Healthy
--   stock days 60 vs 60 (+0%); unsold 0 of stock value 1,000 (0%)             -> Healthy
-- Output of pg_temp.r(): '<vital>:<rating>/<test>' for the four vitals in enum order, or 'ERROR <sqlstate>' (so a
-- missing function fails its own named assertion).
-- "Exactly on a limit gives the milder rating" (AC-1). The two limits written "<= 0" (cash and margin "zero or below",
-- AC-3, AC-4) include 0 by the spec's own words, so 0 is Act now there and the case just past is 0.01.
-- Hosted dev (`app.test_target = 'hosted'`): pure functions and the seed check run; the method-refusal inserts skip.
begin;
\ir fixtures/provisional_only.psql
select plan(43);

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

-- Method version 1 as the spec states it (§Rules; r1-health.yaml points, bands, min_rated, limits).
create function pg_temp.def() returns jsonb language sql immutable as $$
  select '{"points": {"healthy": 25, "watch": 15, "act_now": 5}, "bands": {"healthy": 75, "fair": 50}, "min_rated": 3,
           "limits": {"cash_watch_ratio": 1.5, "no_due_date_max_pct": 10, "untracked_suppliers_max_pct": 10,
                      "margin_watch_points": 0.5, "margin_act_points": 1.5, "debtor_days_watch_pct": 15, "debtor_days_act_pct": 30,
                      "overdue_watch_pct": 25, "overdue_act_pct": 50, "stock_days_watch_pct": 20, "stock_days_act_pct": 40,
                      "unsold_watch_pct": 10, "unsold_act_pct": 25}}'::jsonb $$;
-- One figure: value, comparison value, basis (none when there is no comparison).
create function pg_temp.v(p_value numeric, p_cmp numeric default null) returns jsonb language sql immutable as $$
  select jsonb_build_object('value', p_value, 'cmp', p_cmp, 'basis', case when p_cmp is null then 'none' else 'prev_3m' end) $$;
create function pg_temp.fig(p_over jsonb default '{}') returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'cash_bank_balance', pg_temp.v(1000), 'payables_overdue', pg_temp.v(100), 'payables_due_7d', pg_temp.v(100),
    'payables_unmatched', pg_temp.v(0), 'gross_margin_pct_90d', pg_temp.v(20, 20), 'debtor_days', pg_temp.v(40, 40),
    'overdue_receivables', pg_temp.v(0), 'receivables_ageing', pg_temp.v(1000), 'stock_days', pg_temp.v(60, 60),
    'stock_value', pg_temp.v(1000), 'stock_unsold_90d', pg_temp.v(0)) || p_over $$;
-- All four vitals, or one ('<rating>/<test>').
create function pg_temp.r(p_fig jsonb, p_def jsonb default pg_temp.def()) returns text language sql as $$
  select pg_temp.q(format($q$select string_agg(vital || ':' || coalesce(rating::text, 'NULL') || '/' || coalesce(test, 'NULL'), ' ' order by vital)
                             from metrics.rate_vitals(%L::jsonb, %L::jsonb)$q$, p_def, p_fig)) $$;
create function pg_temp.r1(p_vital text, p_over jsonb, p_def jsonb default pg_temp.def()) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(rating::text, 'NULL') || '/' || coalesce(test, 'NULL')
                             from metrics.rate_vitals(%L::jsonb, %L::jsonb) where vital::text = %L$q$, p_def, pg_temp.fig(p_over), p_vital)) $$;
-- Several cases of one vital: '<case>=<rating>/<test>' joined by ' '.
-- p_cases is json (not jsonb), so the cases keep the order they are written in.
create function pg_temp.cases(p_vital text, p_cases json, p_def jsonb default pg_temp.def()) returns text language sql as $$
  select string_agg(c.key || '=' || pg_temp.r1(p_vital, c.value::jsonb, p_def), ' ' order by c.ord)
    from json_each(p_cases) with ordinality c(key, value, ord) $$;
-- Score: '<score>/<band>/<rated>'.
create function pg_temp.s(p_ratings text[], p_def jsonb default pg_temp.def()) returns text language sql as $$
  select pg_temp.q(format($q$select coalesce(score::text, 'NULL') || '/' || coalesce(band, 'NULL') || '/' || coalesce(rated::text, 'NULL')
                             from metrics.score_vitals(%L::jsonb, %L::text[]::metrics.health_rating[])$q$, p_def, p_ratings)) $$;

-- ============================================================================================================
-- Shape of the two pure functions (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(p.oid::regprocedure::text || '|' || p.provolatile::text || '|' || case when p.prosecdef then 'definer' else 'invoker' end
                                         || '|' || coalesce(array_to_string(p.proconfig, ','), 'none'), ' ; ' order by p.proname)
                       from pg_proc p where p.pronamespace = 'metrics'::regnamespace and p.proname in ('rate_vitals', 'score_vitals')$$),
  'metrics.rate_vitals(jsonb,jsonb)|i|invoker|search_path="" ; metrics.score_vitals(jsonb,metrics.health_rating[])|i|invoker|search_path=""',
  'rate_vitals and score_vitals exist: immutable, invoker, empty search_path (pure: figures in, ratings out)');
select is(pg_temp.q($$select 'health_vital {' || array_to_string(enum_range(null::metrics.health_vital)::text[], ',') || '} health_rating {'
                            || array_to_string(enum_range(null::metrics.health_rating)::text[], ',') || '}'$$),
  'health_vital {cash,margin,collections,stock} health_rating {healthy,watch,act_now}',
  'enum types metrics.health_vital and metrics.health_rating with the labels in M1 order');

-- ============================================================================================================
-- Base and empty input
-- ============================================================================================================
select is(pg_temp.r(pg_temp.fig()), 'cash:healthy/none margin:healthy/none collections:healthy/none stock:healthy/none',
  'base figures: all four vitals Healthy, test none (nothing fired)');
select is(concat_ws(' | ', pg_temp.r('{}'), pg_temp.r(null)),
  'cash:NULL/NULL margin:NULL/NULL collections:NULL/NULL stock:NULL/NULL | cash:NULL/NULL margin:NULL/NULL collections:NULL/NULL stock:NULL/NULL',
  'no figures (empty object or null): still one row per vital, none rated, no test');

-- ============================================================================================================
-- AC-1: every limit, exactly on it and just past it
-- ============================================================================================================
-- Cash Act now "cash <= 0": no bills due (0 + 0, unmatched 0). 0 -> Act now (zero is named); 0.01 -> 0.01 >= 1.5 x 0: Healthy.
select is(pg_temp.cases('cash', '{"on 0": {"cash_bank_balance": {"value": 0}, "payables_overdue": {"value": 0}, "payables_due_7d": {"value": 0}},
                                  "past 0.01": {"cash_bank_balance": {"value": 0.01}, "payables_overdue": {"value": 0}, "payables_due_7d": {"value": 0}}}'),
  'on 0=act_now/no_cash past 0.01=healthy/none', 'AC-1 cash <= 0: 0 is Act now (no_cash), 0.01 is Healthy');
-- Cash Act now "cash < bills - unmatched": bills 600 + 400 = 1,000, unmatched 100 -> limit 900.
--   900: not < 900, so not Act now; 900 < 1.5 x 1,000 = 1,500 -> Watch.  899.99 < 900 -> Act now.
select is(pg_temp.cases('cash', '{"on 900": {"cash_bank_balance": {"value": 900}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}, "payables_unmatched": {"value": 100}},
                                  "past 899.99": {"cash_bank_balance": {"value": 899.99}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}, "payables_unmatched": {"value": 100}}}'),
  'on 900=watch/close_to_bills past 899.99=act_now/short_of_bills', 'AC-1 cash < bills - unmatched: exactly 900 is Watch, 899.99 is Act now (short_of_bills)');
-- Cash Watch "cash < 1.5 x bills": bills 1,000, unmatched 0 -> 1,500. 1,500 -> Healthy; 1,499.99 -> Watch.
select is(pg_temp.cases('cash', '{"on 1500": {"cash_bank_balance": {"value": 1500}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}},
                                  "past 1499.99": {"cash_bank_balance": {"value": 1499.99}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}}}'),
  'on 1500=healthy/none past 1499.99=watch/close_to_bills', 'AC-1 cash < 1.5 x bills: exactly 1,500 is Healthy, 1,499.99 is Watch (close_to_bills)');
-- Margin Act now "margin <= 0": 0 vs 0 -> Act now; 0.01 vs 0.01 (no change) -> Healthy.
select is(pg_temp.cases('margin', '{"on 0": {"gross_margin_pct_90d": {"value": 0, "cmp": 0, "basis": "prev_3m"}},
                                    "past 0.01": {"gross_margin_pct_90d": {"value": 0.01, "cmp": 0.01, "basis": "prev_3m"}}}'),
  'on 0=act_now/no_margin past 0.01=healthy/none', 'AC-1 margin <= 0: 0 is Act now (no_margin), 0.01 with no change is Healthy');
-- Margin Act now "down > 1.5 points": 18.5 vs 20 = -1.5 -> not Act now, but -1.5 < -0.5 -> Watch; 18.49 = -1.51 -> Act now.
select is(pg_temp.cases('margin', '{"on -1.5": {"gross_margin_pct_90d": {"value": 18.5, "cmp": 20, "basis": "last_year"}},
                                    "past -1.51": {"gross_margin_pct_90d": {"value": 18.49, "cmp": 20, "basis": "last_year"}}}'),
  'on -1.5=watch/margin_down past -1.51=act_now/margin_down', 'AC-1 margin down > 1.5 points: exactly 1.5 is Watch, 1.51 is Act now (margin_down)');
-- Margin Watch "down > 0.5 points": 19.5 vs 20 = -0.5 -> Healthy; 19.49 = -0.51 -> Watch.
select is(pg_temp.cases('margin', '{"on -0.5": {"gross_margin_pct_90d": {"value": 19.5, "cmp": 20, "basis": "last_year"}},
                                    "past -0.51": {"gross_margin_pct_90d": {"value": 19.49, "cmp": 20, "basis": "last_year"}}}'),
  'on -0.5=healthy/none past -0.51=watch/margin_down', 'AC-1 margin down > 0.5 points: exactly 0.5 is Healthy, 0.51 is Watch');
-- Collections Act now "overdue > 50% of open bills": 500 / 1,000 = 50% -> not Act now, > 25% -> Watch; 500.01 = 50.001% -> Act now.
select is(pg_temp.cases('collections', '{"on 50%": {"overdue_receivables": {"value": 500}}, "past 50.001%": {"overdue_receivables": {"value": 500.01}}}'),
  'on 50%=watch/overdue_share past 50.001%=act_now/overdue_share', 'AC-1 overdue > 50%: exactly 50% is Watch, 50.001% is Act now (overdue_share)');
-- Collections Act now "debtor days up > 30%": 130 vs 100 = +30% -> not Act now, > 15% -> Watch; 130.01 = +30.01% -> Act now.
select is(pg_temp.cases('collections', '{"on +30%": {"debtor_days": {"value": 130, "cmp": 100, "basis": "prev_3m"}},
                                         "past +30.01%": {"debtor_days": {"value": 130.01, "cmp": 100, "basis": "prev_3m"}}}'),
  'on +30%=watch/debtor_days_up past +30.01%=act_now/debtor_days_up', 'AC-1 debtor days up > 30%: exactly 30% is Watch, 30.01% is Act now (debtor_days_up)');
-- Collections Watch "overdue > 25%": 250 / 1,000 = 25% -> Healthy; 250.01 = 25.001% -> Watch.
select is(pg_temp.cases('collections', '{"on 25%": {"overdue_receivables": {"value": 250}}, "past 25.001%": {"overdue_receivables": {"value": 250.01}}}'),
  'on 25%=healthy/none past 25.001%=watch/overdue_share', 'AC-1 overdue > 25%: exactly 25% is Healthy, 25.001% is Watch');
-- Collections Watch "debtor days up > 15%": 115 vs 100 = +15% -> Healthy; 115.01 = +15.01% -> Watch.
select is(pg_temp.cases('collections', '{"on +15%": {"debtor_days": {"value": 115, "cmp": 100, "basis": "prev_3m"}},
                                         "past +15.01%": {"debtor_days": {"value": 115.01, "cmp": 100, "basis": "prev_3m"}}}'),
  'on +15%=healthy/none past +15.01%=watch/debtor_days_up', 'AC-1 debtor days up > 15%: exactly 15% is Healthy, 15.01% is Watch');
-- Stock Act now "unsold > 25% of stock value": 250 / 1,000 = 25% -> not Act now, > 10% -> Watch; 250.01 -> Act now.
select is(pg_temp.cases('stock', '{"on 25%": {"stock_unsold_90d": {"value": 250}}, "past 25.001%": {"stock_unsold_90d": {"value": 250.01}}}'),
  'on 25%=watch/unsold_share past 25.001%=act_now/unsold_share', 'AC-1 unsold > 25%: exactly 25% is Watch, 25.001% is Act now (unsold_share)');
-- Stock Act now "stock days up > 40%": 140 vs 100 = +40% -> not Act now, > 20% -> Watch; 140.01 -> Act now.
select is(pg_temp.cases('stock', '{"on +40%": {"stock_days": {"value": 140, "cmp": 100, "basis": "prev_3m"}},
                                   "past +40.01%": {"stock_days": {"value": 140.01, "cmp": 100, "basis": "prev_3m"}}}'),
  'on +40%=watch/stock_days_up past +40.01%=act_now/stock_days_up', 'AC-1 stock days up > 40%: exactly 40% is Watch, 40.01% is Act now (stock_days_up)');
-- Stock Watch "unsold > 10%": 100 / 1,000 = 10% -> Healthy; 100.01 -> Watch.
select is(pg_temp.cases('stock', '{"on 10%": {"stock_unsold_90d": {"value": 100}}, "past 10.001%": {"stock_unsold_90d": {"value": 100.01}}}'),
  'on 10%=healthy/none past 10.001%=watch/unsold_share', 'AC-1 unsold > 10%: exactly 10% is Healthy, 10.001% is Watch');
-- Stock Watch "stock days up > 20%": 120 vs 100 = +20% -> Healthy; 120.01 -> Watch.
select is(pg_temp.cases('stock', '{"on +20%": {"stock_days": {"value": 120, "cmp": 100, "basis": "prev_3m"}},
                                   "past +20.01%": {"stock_days": {"value": 120.01, "cmp": 100, "basis": "prev_3m"}}}'),
  'on +20%=healthy/none past +20.01%=watch/stock_days_up', 'AC-1 stock days up > 20%: exactly 20% is Healthy, 20.01% is Watch');
-- Falling figures never fire an "up" test; a rising margin never fires "down".
select is(concat_ws(' ', pg_temp.cases('margin', '{"up 5": {"gross_margin_pct_90d": {"value": 25, "cmp": 20, "basis": "last_year"}}}'),
                    pg_temp.cases('collections', '{"down 50%": {"debtor_days": {"value": 20, "cmp": 40, "basis": "prev_3m"}}, "0 days": {"debtor_days": {"value": 0, "cmp": 40, "basis": "prev_3m"}}}'),
                    pg_temp.cases('stock', '{"down 50%": {"stock_days": {"value": 30, "cmp": 60, "basis": "prev_3m"}}}')),
  'up 5=healthy/none down 50%=healthy/none 0 days=healthy/none down 50%=healthy/none',
  'AC-1: a rising margin, and falling (or zero) debtor and stock days, are Healthy');
-- The limits come from p_def: with overdue_act_pct 60, 55% overdue is Watch (would be Act now at 50); with
-- cash_watch_ratio 2, cash 1,500 against bills 1,000 is Watch (Healthy at 1.5).
select is(concat_ws(' ', pg_temp.cases('collections', '{"55% at 60": {"overdue_receivables": {"value": 550}}}', jsonb_set(pg_temp.def(), '{limits,overdue_act_pct}', '60')),
                    pg_temp.cases('cash', '{"1500 at x2": {"cash_bank_balance": {"value": 1500}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}}}',
                                  jsonb_set(pg_temp.def(), '{limits,cash_watch_ratio}', '2'))),
  '55% at 60=watch/overdue_share 1500 at x2=watch/close_to_bills', 'the limits are read from the method passed in, not fixed in the function');

-- ============================================================================================================
-- AC-2: two tests of a vital fire -> the worse rating, with the test that caused it
-- ============================================================================================================
-- Cash 500, bills 1,000, unmatched 100: 500 < 900 (Act now) and 500 < 1,500 (Watch) -> Act now, short_of_bills.
select is(pg_temp.cases('cash', '{"short and close": {"cash_bank_balance": {"value": 500}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}, "payables_unmatched": {"value": 100}}}'),
  'short and close=act_now/short_of_bills', 'AC-2 cash: below bills after unmatched (Act now) and below 1.5 x bills (Watch) -> Act now, short_of_bills');
-- Margin 17 vs 20 = -3: both "down > 1.5" and "down > 0.5" fire -> Act now, margin_down.
select is(pg_temp.cases('margin', '{"down 3": {"gross_margin_pct_90d": {"value": 17, "cmp": 20, "basis": "last_year"}}}'),
  'down 3=act_now/margin_down', 'AC-2 margin: down 3 points fires both tests -> Act now, margin_down');
-- Collections: 30% overdue (Watch) + debtor days 135 vs 100 = +35% (Act now) -> Act now by debtor_days_up;
--   60% overdue (Act now) + 120 vs 100 = +20% (Watch) -> Act now by overdue_share.
select is(pg_temp.cases('collections', '{"watch share, act days": {"overdue_receivables": {"value": 300}, "debtor_days": {"value": 135, "cmp": 100, "basis": "prev_3m"}},
                                         "act share, watch days": {"overdue_receivables": {"value": 600}, "debtor_days": {"value": 120, "cmp": 100, "basis": "prev_3m"}}}'),
  'watch share, act days=act_now/debtor_days_up act share, watch days=act_now/overdue_share',
  'AC-2 collections: the Act now test decides and is named, whichever of the two it is');
-- Stock: 15% unsold (Watch) + 145 vs 100 = +45% (Act now) -> stock_days_up; 30% unsold (Act now) + 125 vs 100 = +25% (Watch) -> unsold_share.
select is(pg_temp.cases('stock', '{"watch share, act days": {"stock_unsold_90d": {"value": 150}, "stock_days": {"value": 145, "cmp": 100, "basis": "prev_3m"}},
                                   "act share, watch days": {"stock_unsold_90d": {"value": 300}, "stock_days": {"value": 125, "cmp": 100, "basis": "prev_3m"}}}'),
  'watch share, act days=act_now/stock_days_up act share, watch days=act_now/unsold_share',
  'AC-2 stock: the Act now test decides and is named, whichever of the two it is');

-- ============================================================================================================
-- AC-3 cash, AC-4 no comparison
-- ============================================================================================================
-- Cash 950, bills 600 + 400 = 1,000, unmatched 100: below the bills, but 950 >= 1,000 - 100 = 900 -> not Act now;
--   950 < 1,500 -> Watch (C1). Cash -500 with no bills due at all -> Act now (no_cash).
select is(pg_temp.cases('cash', '{"below bills, not after unmatched": {"cash_bank_balance": {"value": 950}, "payables_overdue": {"value": 600}, "payables_due_7d": {"value": 400}, "payables_unmatched": {"value": 100}},
                                  "negative, no bills": {"cash_bank_balance": {"value": -500}, "payables_overdue": {"value": 0}, "payables_due_7d": {"value": 0}}}'),
  'below bills, not after unmatched=watch/close_to_bills negative, no bills=act_now/no_cash',
  'AC-3: cash below the bills but not once unmatched payments are deducted is Watch; zero or negative cash is Act now even with no bills');
-- Margin without a comparison: 5 -> not rated; 0 and -2 -> Act now (no_margin). A comparison value with basis none
-- does not exist in 04a (none <=> null), so the null comparison is what "no comparison" means.
select is(pg_temp.cases('margin', '{"5, none": {"gross_margin_pct_90d": {"value": 5}}, "0, none": {"gross_margin_pct_90d": {"value": 0}},
                                    "-2, none": {"gross_margin_pct_90d": {"value": -2}}}'),
  '5, none=NULL/NULL 0, none=act_now/no_margin -2, none=act_now/no_margin',
  'AC-4 margin: not rated without a comparison, unless zero or negative (Act now)');
-- Collections without a comparison: rated on the share alone. 30% -> Watch; 10% -> Healthy. A comparison of 0 days
-- cannot be divided by, so it counts as none: 30% -> Watch, not an error.
select is(pg_temp.cases('collections', '{"30%, none": {"overdue_receivables": {"value": 300}, "debtor_days": {"value": 90}},
                                         "10%, none": {"overdue_receivables": {"value": 100}, "debtor_days": {"value": 90}},
                                         "30%, cmp 0": {"overdue_receivables": {"value": 300}, "debtor_days": {"value": 90, "cmp": 0, "basis": "prev_3m"}}}'),
  '30%, none=watch/overdue_share 10%, none=healthy/none 30%, cmp 0=watch/overdue_share',
  'AC-4 collections: rated on the overdue share alone without a comparison (and with a comparison of 0)');
-- Stock without a comparison: 30% unsold -> Act now; 5% -> Healthy; comparison 0 days -> as none.
select is(pg_temp.cases('stock', '{"30%, none": {"stock_unsold_90d": {"value": 300}, "stock_days": {"value": 500}},
                                   "5%, none": {"stock_unsold_90d": {"value": 50}, "stock_days": {"value": 500}},
                                   "30%, cmp 0": {"stock_unsold_90d": {"value": 300}, "stock_days": {"value": 500, "cmp": 0, "basis": "prev_3m"}}}'),
  '30%, none=act_now/unsold_share 5%, none=healthy/none 30%, cmp 0=act_now/unsold_share',
  'AC-4 stock: rated on the unsold share alone without a comparison (and with a comparison of 0)');

-- ============================================================================================================
-- Null and zero inputs: a missing or null figure gives no rating (M1 header; r1-health.yaml: "A vital is not rated
-- while any figure it needs is hidden or missing"); a zero divisor gives a share of 0 (spec §Rules).
-- ============================================================================================================
select is(pg_temp.cases('cash', '{"cash null": {"cash_bank_balance": {"value": null}}, "overdue null": {"payables_overdue": {"value": null}},
                                  "due 7d null": {"payables_due_7d": {"value": null}}, "unmatched null": {"payables_unmatched": {"value": null}},
                                  "cash missing": {"cash_bank_balance": null}, "zero bills": {"payables_overdue": {"value": 0}, "payables_due_7d": {"value": 0}}}'),
  'cash null=NULL/NULL overdue null=NULL/NULL due 7d null=NULL/NULL unmatched null=NULL/NULL cash missing=NULL/NULL zero bills=healthy/none',
  'null inputs, cash: any of its 4 figures null or missing -> not rated; no bills due with cash 1,000 -> Healthy');
select is(pg_temp.cases('margin', '{"margin null": {"gross_margin_pct_90d": {"value": null}}, "margin missing": {"gross_margin_pct_90d": null},
                                    "cmp null": {"gross_margin_pct_90d": {"value": 20, "cmp": null, "basis": "none"}}}'),
  'margin null=NULL/NULL margin missing=NULL/NULL cmp null=NULL/NULL', 'null inputs, margin: a null or missing margin, or a positive margin with no comparison -> not rated');
select is(pg_temp.cases('collections', '{"days null": {"debtor_days": {"value": null}}, "overdue null": {"overdue_receivables": {"value": null}},
                                         "open bills null": {"receivables_ageing": {"value": null}}, "days missing": {"debtor_days": null},
                                         "no open bills": {"overdue_receivables": {"value": 0}, "receivables_ageing": {"value": 0}}}'),
  'days null=NULL/NULL overdue null=NULL/NULL open bills null=NULL/NULL days missing=NULL/NULL no open bills=healthy/none',
  'null inputs, collections: debtor days, overdue or open bills null -> not rated; no open bills -> share 0, Healthy');
select is(pg_temp.cases('stock', '{"days null": {"stock_days": {"value": null}}, "unsold null": {"stock_unsold_90d": {"value": null}},
                                   "value null": {"stock_value": {"value": null}}, "days missing": {"stock_days": null},
                                   "no stock value": {"stock_unsold_90d": {"value": 0}, "stock_value": {"value": 0}}}'),
  'days null=NULL/NULL unsold null=NULL/NULL value null=NULL/NULL days missing=NULL/NULL no stock value=healthy/none',
  'null inputs, stock: stock days, unsold or stock value null -> not rated; no stock value -> share 0, Healthy');
-- The zero divisor must not turn a missing numerator into a rating: no open bills but overdue unknown, and no stock
-- value but unsold unknown, are still "a figure missing" -> not rated.
select is(pg_temp.cases('collections', '{"no open bills, overdue null": {"overdue_receivables": {"value": null}, "receivables_ageing": {"value": 0}},
                                         "no open bills, overdue missing": {"overdue_receivables": null, "receivables_ageing": {"value": 0}}}'),
  'no open bills, overdue null=NULL/NULL no open bills, overdue missing=NULL/NULL',
  'null inputs, collections: open bills 0 with the overdue figure null or missing -> not rated (a missing figure gives no rating)');
select is(pg_temp.cases('stock', '{"no stock value, unsold null": {"stock_unsold_90d": {"value": null}, "stock_value": {"value": 0}},
                                   "no stock value, unsold missing": {"stock_unsold_90d": null, "stock_value": {"value": 0}}}'),
  'no stock value, unsold null=NULL/NULL no stock value, unsold missing=NULL/NULL',
  'null inputs, stock: stock value 0 with the unsold figure null or missing -> not rated (a missing figure gives no rating)');

-- ============================================================================================================
-- AC-5 score, AC-6 honest headline (score_vitals)
-- ============================================================================================================
-- Points 25/15/5, score = round(points x 100 / (rated x 25)).
--   H H H H = 100 -> 100 healthy · H H W A (Nexa: 25 + 25 + 15 + 5) = 70 -> fair
--   3 rated H H W = 65 x 100 / 75 = 86.67 -> 87 healthy · W W A = 35 x 100 / 75 = 46.67 -> 47 needs_attention
--   W W W = 45 x 100 / 75 = 60 -> fair
select is(concat_ws(' ', pg_temp.s('{healthy,healthy,healthy,healthy}'), pg_temp.s('{act_now,healthy,watch,healthy}'),
                    pg_temp.s('{healthy,healthy,watch}'), pg_temp.s('{watch,watch,act_now}'), pg_temp.s('{watch,watch,watch}')),
  '100/healthy/4 70/fair/4 87/healthy/3 47/needs_attention/3 60/fair/3',
  'AC-5: 25/15/5 points scaled to 100 over the rated vitals, rounded (4 rated: 100, 70; 3 rated: 87, 47, 60)');
-- Fewer than 3 rated: no score, no band. Nulls in the list are not rated. min_rated comes from the method (2 here:
-- H W = 40 x 100 / 50 = 80 -> healthy).
select is(concat_ws(' ', pg_temp.s('{healthy,healthy}'), pg_temp.s('{}'), pg_temp.s('{healthy,healthy,null,null}'),
                    pg_temp.s('{healthy,watch}', jsonb_set(pg_temp.def(), '{min_rated}', '2'))),
  'NULL/NULL/2 NULL/NULL/0 NULL/NULL/2 80/healthy/2',
  'AC-5: fewer than 3 rated (nulls do not count) -> no score and no band; the minimum is read from the method');
-- Band edges. Points 25/15/5 cannot reach 75, 74 or 49, so the watch points are changed (bands stay 75/50):
--   watch 12.5: H H W W = 75 -> healthy (on 75); W W W W = 50 -> fair (on 50)
--   watch 12:   H H W W = 74 -> fair;  watch 12.25: W W W W = 49 -> needs_attention.  Defaults: 50 with an Act now
--   (W W W A = 15 x 3 + 5 = 50) -> fair.
select is(concat_ws(' ', pg_temp.s('{healthy,healthy,watch,watch}', jsonb_set(pg_temp.def(), '{points,watch}', '12.5')),
                    pg_temp.s('{healthy,healthy,watch,watch}', jsonb_set(pg_temp.def(), '{points,watch}', '12')),
                    pg_temp.s('{watch,watch,watch,watch}', jsonb_set(pg_temp.def(), '{points,watch}', '12.5')),
                    pg_temp.s('{watch,watch,watch,watch}', jsonb_set(pg_temp.def(), '{points,watch}', '12.25')),
                    pg_temp.s('{watch,watch,watch,act_now}')),
  '75/healthy/4 74/fair/4 50/fair/4 49/needs_attention/4 50/fair/4',
  'AC-5 bands: 75 healthy, 74 fair, 50 fair, 49 needs_attention');
-- AC-6: H H H A = 80 >= 75 but an Act now -> fair. With act_now worth 25, A A A A = 100 -> still fair.
--   3 rated A A A = 15 x 100 / 75 = 20 -> needs_attention (an Act now never raises a band).
select is(concat_ws(' ', pg_temp.s('{healthy,healthy,healthy,act_now}'), pg_temp.s('{act_now,act_now,act_now,act_now}', jsonb_set(pg_temp.def(), '{points,act_now}', '25')),
                    pg_temp.s('{act_now,act_now,act_now}')),
  '80/fair/4 100/fair/4 20/needs_attention/3',
  'AC-6: with any vital at Act now the band is never healthy, whatever the number (80 and even 100 -> fair)');

-- ============================================================================================================
-- A method with any of its 19 numbers missing, not a number, or not positive is refused (M1 checks), so no test can
-- silently never fire. Inserted as version 9x, not current, and rolled back; the seeded v1 is the template.
-- ============================================================================================================
create function pg_temp.try_method(p_def jsonb) returns text language plpgsql as $$
begin
  insert into metrics.health_method (version, definition, definition_sha, is_current) values (99, p_def, repeat('a', 64), false);
  delete from metrics.health_method where version = 99;
  return 'accepted';
exception when others then
  return sqlstate;
end $$;
create function pg_temp.numbers() returns setof text[] language sql immutable as $$
  select array['min_rated'] union all
  select array['points', k] from unnest(array['healthy', 'watch', 'act_now']) k union all
  select array['bands', k] from unnest(array['healthy', 'fair']) k union all
  select array['limits', k] from unnest(array['cash_watch_ratio', 'no_due_date_max_pct', 'untracked_suppliers_max_pct', 'margin_watch_points',
    'margin_act_points', 'debtor_days_watch_pct', 'debtor_days_act_pct', 'overdue_watch_pct', 'overdue_act_pct', 'stock_days_watch_pct',
    'stock_days_act_pct', 'unsold_watch_pct', 'unsold_act_pct']) k $$;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select pg_temp.try_method(definition) || ' ' || pg_temp.try_method(pg_temp.def()) from metrics.health_method where version = 1$$),
     'accepted accepted', 'control: the seeded method and the spec''s numbers alone are accepted as a method') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select count(*) || ' numbers; accepted: ' || coalesce(string_agg(array_to_string(n, '.') || ' ' || x.how, ', ') filter (where x.res <> '23514'), 'none')
                       from metrics.health_method m cross join pg_temp.numbers() n
                      cross join lateral (values
                        ('missing', pg_temp.try_method(m.definition #- n)),
                        ('as text', pg_temp.try_method(jsonb_set(m.definition, n, to_jsonb((m.definition #>> n)::text)))),
                        ('null', pg_temp.try_method(jsonb_set(m.definition, n, 'null'))),
                        ('zero', pg_temp.try_method(jsonb_set(m.definition, n, '0'))),
                        ('negative', pg_temp.try_method(jsonb_set(m.definition, n, '-1')))) x(how, res)
                      where m.version = 1 and m.definition #> n is not null$$),
     '95 numbers; accepted: none',
     'each of the 19 numbers (min_rated, 3 points, 2 bands, 13 limits) missing, as text, null, zero or negative: the method is refused (23514), 19 x 5 = 95') end;
select case when pg_temp.hosted() then skip('hosted: no rows are written', 1)
  else is(pg_temp.q($$select pg_temp.try_method(pg_temp.def() #- '{limits}') || ' ' || pg_temp.try_method(pg_temp.def() #- '{points}')
                            || ' ' || pg_temp.try_method('{}'::jsonb)$$),
     '23514 23514 23514', 'a method without its limits or points block, or empty, is refused (23514)') end;

-- ============================================================================================================
-- The seed (M2) holds exactly the spec's numbers (also on hosted, read-only)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(format('v%s current:%s points:%s bands:%s min_rated:%s limits:%s', version, is_current,
                                               definition->'points' = pg_temp.def()->'points', definition->'bands' = pg_temp.def()->'bands',
                                               definition->'min_rated' = pg_temp.def()->'min_rated', definition->'limits' = pg_temp.def()->'limits'), ' ; ' order by version)
                       from metrics.health_method$$),
  'v1 current:t points:t bands:t min_rated:t limits:t',
  'seed: one method, version 1, current, with exactly the spec''s points, bands, minimum and 13 limits');
select is(pg_temp.q($$select string_agg(format('v%s %s %s %s revoked:%s', version, level, approved_by_ref, approved_on, coalesce(revoked_on::text, 'no')), ' ; ')
                       from metrics.health_certification$$),
  'v1 provisional OWNER-1 2026-12-25 revoked:no', 'seed: one provisional certification (OWNER-1, 2026-12-25), none certified (plan Decision 3)');

select * from finish();
rollback;
