# Spec (PR-F database): All insights rules (06c)
Exact SQL: `20261226000601_insight_rules.sql` (+ `supabase/rollbacks/…601_insight_rules.down.sql`), generated `…602_insight_seed.sql` (+ down). Rules text: `packages/metrics/r1-insights.yaml`. Scratch-tested on Postgres 16 (2026-12-25): 46 judge cases, fixture end to end, access, rollback leaves the schema identical. Not tested: Postgres 17, Nexa ×20.

## Semantics (all tests exact: multiplied out, no division, no rounding; "more than", so exactly on a limit never shows)
| Code | Inputs (`metric_answer`; rating `vital_answer`; card `action_answer`) | Shows when (v = value, c = comparison) | `figures.shown` |
|---|---|---|---|
| `supplier_share` | `top_supplier_share_pct` | v > 60, or c not null and v − c > 10 | `share_pct`, `cmp_pct`, `change_points` |
| `customer_share` | `top3_customer_share_pct` | same | same |
| `buying_ahead` | `net_purchases_90d` (p), `net_sales_90d` (s), `stock_days` (sd); health limit `stock_days_watch_pct` (H) | p_c, s_c, sd_c > 0; p and s on the same basis; (p−p_c)·s_c·100 − (s−s_c)·p_c·100 > 10·p_c·s_c; sd·100 > sd_c·(100+H) (= rate_vitals' stock_days_up) | `purchases_change_pct`, `sales_change_pct`, `stock_days_change_pct` |
| `expenses_up` | `expenses_mtd` | day of its as-of date ≥ 10; c > 0; v·100 > c·120 | `change_pct` |
| `unsold_stock` | `stock_unsold_90d`; stock vital; card rule `unsold_stock` | v > 0 and card rule `quiet` | `{}` (amount = the figure) |
| `sales_up` | `net_sales_90d` | c > 0; v·100 > c·110 | `change_pct` |
| `margin_up` | `gross_margin_pct_90d`; margin vital Healthy; health `margin_watch_points` | v − c > limit | `margin_pct`, `change_points` |
| `collections_faster` | `debtor_days`; collections vital Healthy; health `debtor_days_watch_pct` | v > 0, c > 0, v·100 < c·(100 − limit) (= 05b's "faster") | `down_pct` |
| `stock_faster` | `stock_days`; stock vital Healthy; health `stock_days_watch_pct` | same | `down_pct` |

**Decision order per item:** (1) an input `no_value`, or `off` because its gate does not apply (`G1_no_credit_sales`, `G3_no_stock_items`, `G4_no_stock_items`, `G4_no_recent_sales`) → `quiet`; (2) vital `not_applicable`/`not_enough_data`, a good-news vital rated but not Healthy, or the card rule `fires` (whatever the stored action's state: open, held, done, dismissed) → `quiet`; (3) anything hidden → `unknown`; (4) the test. Before all of it: insight method uncertified, revoked, or provisional on a non-sample business → every row `unknown`/`not_certified`, no figures.
**Hidden reasons, first wins:** `not_certified` (insight method) · `figure_not_certified` · `rating_not_certified` (current health method not usable for this business; also when an item only borrows its limit) · `rating_limit_missing` (health_limits names a limit the current health method lacks or ≤ 0) · `card_not_certified` · the figure's own reason (`no_data`, then `being_checked`, `pending`, `off` ranks; area or gate reason text, else the status) · the vital's reason · the card's reason. Ties by reason text.
**Settled points.** *Comparison 0, null, negative:* a relative test needs c > 0, else it does not fire (quiet, not hidden: nothing is being checked; never infinite or sign-flipped). Point changes (shares, margin) need only c not null. Without a comparison the level test of a share still runs (as 05a). *Percentages:* computed in SQL (`shown`), rounded to 1 decimal half away from zero; the app prints them as given (may drop ".0") and never recomputes; a value just over a limit may print as the limit ("60.0%"). *10th:* day-of-month of `expenses_mtd`'s as-of date (Tally date, not today), limit `expenses_from_day` (1–28 by check); before it the item is quiet. *unsold_stock:* follows the card *rule*, not the stored action: while the rule fires the card owns it (held → "On your list"; done/dismissed → the owner answered, repeating it would undo the dismissal). *buying_ahead:* the stock-days half is exactly the health stock Watch test, so it shows only with a stock rating of Watch or worse. *Health method change:* limits and ratings are read from the current `health_method` at each read; tiles and insights change together; `figures.health_method` records the version; the insight version does not change (its text names the limit, not the number). *Metric certified, rating not:* `unknown`/`rating_not_certified` for margin_up, collections_faster, stock_faster, buying_ahead and unsold_stock; the other four judge normally.

## Interfaces
- `judge_insights(p_def, p_health {version, usable, limits}, p_vit {vital: {status, reason, rating}}, p_fig {code: {status, reason, value, cmp, basis, version, as_of}}, p_cards {rule: {state, reason}})` → `(rank, code, kind, state, hidden_reason, figures)`; immutable invoker, `search_path = ''`, no grant.
- `insight_answer(business)` → `(rank, code, kind, state, hidden_reason, figures, method_version, provisional, as_of_date, source_as_of)`; stable definer, `jit = off`; no grant (no job uses it).
- `insights(business)`: same columns, `quiet` rows left out, ordered by `rank` (1–5 watch, 6–9 good); rows only for owner/accountant with `consent_open`; EXECUTE `authenticated` only. `figures` (shows rows only) = `{<code>: {value, cmp, basis, version}, shown: {…}, health_method?: n}`; no names, no ids. `as_of_date` = latest, `source_as_of` = earliest of the readable inputs.
- Tables `insight_method` (checks: 6 limits > 0, `expenses_from_day` 1–28, 4 `health_limits` strings) and `insight_certification`: RLS on, one policy `metrics_job_all`, no API-role privilege, SELECT for `metrics_job`.
- Generator `build-insights.mjs` as `build-actions.mjs`: keys exactly as the YAML (9 items, each `kind`, `figures`, `limit`, `rule`, `why`; kinds and figure lists equal the table above); `health_limits` values must be limit names in `r1-health.yaml`; definition = `method` minus version/ref/date; sha `28ce3c78…eb912` for v1 as drafted.

## Non-functional
Speed: fixture 34 ms/call (`actions` 15 ms): `metric_answer` runs 4 times (direct, in `vital_answer`, in `action_answer` twice). AC-10 at ×20 decides; fallback (needs a spec amendment): judge the card with `judge_actions` on figures already read. Privacy: nothing stored; no names. Accessibility: n/a.

## Test cases (hand-worked; base: all inputs `ok`, basis prev_3m, as-of 2027-01-15, vitals Healthy, card quiet; health v1 limits)
| Case | Input change | Expected |
|---|---|---|
| S1/S2 | supplier 60 (c 55) / 60.0001 | quiet / shows `{share_pct 60.0, cmp_pct 55.0, change_points 5.0}` |
| S3/S4 | supplier 55 vs 45 / 55.0001 vs 45 | quiet / shows (`change_points 10.0`) |
| S5 | supplier 72.9512 vs 58.04 | shows `{73.0, 58.0, 14.9}` |
| S6–S9 | 59, no comparison / `no_value` / `being_checked` reason `area_failed` / `not_certified` | quiet / quiet / unknown `area_failed` / unknown `figure_not_certified` |
| C1 | top 3 = 61 vs 63 | shows, `change_points −2.0` (text must not say "up") |
| B1/B2 | p 11.6L, s 10.6L (both c 10L), sd 62.5 vs 50 / p 11.61L | quiet (gap exactly 10) / shows `{16.1, 6.0, 25.0}` |
| B3–B6 | B2 with sd 60 (+20% exactly) / Nexa 16%, 7%, sd 43 / p basis last_year / s c = 0 | quiet ×4 |
| B7/B10 | B2 with health unusable / health limits without `stock_days_watch_pct` | unknown `rating_not_certified` / `rating_limit_missing` |
| B8/B9 | sd `off` `G3_negative_stock` / `off` `G3_no_stock_items` | unknown `G3_negative_stock` / quiet |
| E1–E5 | 1,20,000 vs 1L on 15th / 1,20,001 / 1,25,000 on 9th / on 10th / c −5,000 | quiet / shows `change_pct 20.0` / quiet / shows `25.0` / quiet |
| U1–U6 | 3,30,000 card quiet / card fires / card unknown `not_certified` / stock vital `not_certified` / 0 / stock Watch, card quiet | shows / quiet / unknown `card_not_certified` / unknown `rating_not_certified` / quiet / shows |
| G1–G3 | sales 11L / 11,00,001 / no comparison | quiet / shows `10.0` / quiet |
| M1–M5 | margin 20.5 vs 20 / 20.5001 / 20.8 rated Watch / 20.8 health unusable / `pending` | quiet / shows `{20.5, 0.5}` / quiet / unknown `rating_not_certified` / unknown `pending` |
| D1–D4 | debtor days 51 vs 60 / 50.999 / 0 / collections `not_applicable` | quiet / shows `down_pct 15.0` / quiet / quiet |
| K1–K3 | stock days 40 vs 50 / 39 / 39 with stock vital `being_checked` `stale` | quiet / shows `22.0` / unknown `stale` |
| F1 | `plan_seed.psql` case 1 + supplier 72.9512/58.04, top3 40/41, purchases 90L/90L, expenses 1L/1L | only `supplier_share` shows; then `stock_unsold_90d` = 1,28,000 → `unsold_stock` shows |
| F2 | F1 non-sample; cert revoked; health cert revoked | all unknown `not_certified`; same; rows 3, 5, 7, 8, 9 `rating_not_certified` |

## Rows for architecture.md (06c holds both locks since 2026-12-25)
- Core entities, L3, after Actions: "**Insights (06c):** `insight_method`, `insight_certification` (versioned, from `packages/metrics/r1-insights.yaml`); nothing stored. Read only through `metrics.insights` (owner and accountant, open consent), worked out at each read by `insight_answer` from `metric_answer`, `vital_answer` and `action_answer`; good-news and stock limits are the current health method's own."
- Decision log: "2026-12-2x · 06c: insights are judged at each read by versioned, certified rules; good news only for a Healthy vital with the health method's own limit; an item never repeats a card that applies · One set of limits, no contradiction, no new figure · Cost: nothing to rebuild a past page; about 2× the read time of `actions`."
