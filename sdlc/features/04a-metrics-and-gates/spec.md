# Spec: Certified metrics and data gates (04a)
Intent: ./intent.md (approved 2026-12-24) · Definitions: ./metric-catalogue.md · Status: **draft, not ready for approval** · Updated: 2026-12-24
Blocked on: step 3's final table and field names (§Input contract). Everything else is ready for review.
Scope: 04a only. The Data connection screen, consent screen and their text are 04b. **04a adds no screen.**

## Changes from the approved intent (C1–C4 accepted by Raja, 2026-12-24, decision card: "Accept all four")
- **C1 G3 drops the "no movement" test.** PRD §8.6 fails a business when over 5% of stock value sits in items with no movement. That is what dead stock looks like, so the check would switch off the dead-stock card for the businesses that need it most. G3 instead requires that stock reconciles, no item is negative, and costing is average cost. The share with no movement is reported, not gated.
- **C2 G1 gets a guard.** Intent recommendation 3 leaves out customers without bill-wise tracking. Alone, that lets a business pass by not tracking its credit customers. G1 therefore also needs those customers to owe ≤ 10% of receivables (Nexa: 1.4%). 10% is a starting value. [Uncertain]
- **C3 Margin is compared over 90 days, not a month.** Nexa's monthly margin moves between 8.8% and 9.9% with no real cause, while the PRD's "Watch" starts at a 0.5-point fall. [Certain for Nexa] The rolling 90-day margin stays at roughly 9.1–9.4%. [Likely, from averaging months] Month-to-date margin remains for the dashboard.
- **C4 Two stock-age metrics, not one.** On Nexa, stock older than 90 days is ₹26.4L across 18 items; stock with no sale in 90 days is ₹3.3L in 1 item. Calling the first "cash to free" would mislead, because 17 of those items still sell. Both are defined; 06 chooses the wording.

## Acceptance criteria
- **AC-1 Definitions** Given the definitions YAML, then every catalogue metric has exactly one current version in `metric_definition`, equal to the YAML entry (`definition_sha`). Given the YAML changes without a new version and migration, then the unit tests fail.
- **AC-2 Accuracy** Given the fixture company, when metrics are calculated, then each equals the tester's hand-worked answer: ₹ exact to the paisa, days and percent to 0.1. Answers are stored numbers, never the same formula repeated.
- **AC-3 Payables split (audit 1)** Given a supplier with one overdue bill, one due in 3 days and an on-account payment, then `payables_overdue`, `payables_due_7d` and the unmatched amount are three separate values.
- **AC-4 Days to pay (audit 2)** Given a customer with bills paid in 30 days and one open bill 90 days old and overdue, then `days_to_pay` is above 30. An open bill not yet due does not change it.
- **AC-5 Duplicates (audit 3)** Given one pair of identical vouchers, then `possible_duplicates` = 1. Given three identical, also 1.
- **AC-6 Margin (audit 5)** Given purchases that only build stock, then gross margin does not change.
- **AC-7 Comparison (audit 6)** Basis is `last_year` when the books cover the same period a year earlier, else `prev_3m` when they cover the 3 previous months, else `none` with a null comparison. A part-month is compared with the same day count.
- **AC-8 Gates** For each of G1, G3 and G4 there is a fixture on each side of every threshold. A failing gate makes every dependent metric `off` with `value` null and a reason. G2 returns `needs_confirmation` when its automatic parts pass, else `fail`.
- **AC-9 Reconciliation** Given step 3 reports an area not usable (mismatch, or Tally sync over its age limit), then every metric using that area is `being_checked` with a null value at the next read, without waiting for a recalculation. Metrics on other areas are unaffected.
- **AC-10 Certification** An uncertified metric is never returned with a value. A `provisional` one returns a value only when `app.business.is_sample`. Revoking a certification takes effect at the next read. API roles cannot change `is_sample`.
- **AC-11 No back door** `anon`, `authenticated` and `service_role` have no privilege on the five `metrics` tables, and `metric_answer` is not callable by them. This matters because the Data API exposes the `metrics` schema.
- **AC-12 Isolation** Owner and accountant read their own business only. Sales staff, non-members and `anon` get no rows or `42501`.
- **AC-13 Consistency** Given a new mapping run publishes during a calculation, then the calculation is discarded (`superseded`), its writes roll back, and the next run succeeds. A reader never sees values from two mapping runs.
- **AC-14 Repeatable** A second calculation on unchanged data changes no `metric_snapshot` or `data_gate_status` row.
- **AC-15 Trace** Each value stores its version, inputs, sources, Tally sync time and run. For every ratio, recalculating from stored inputs gives the stored value.
- **AC-16 Speed** Calculation finishes ≤ 120 s (p95) after mapping on dev, and ≤ 10 s at Nexa ×20 locally. `business_metrics` and `data_checks` stay < 50 ms server-side.
- **AC-17 Consent** Given consent is withdrawn, when step 3 deletes the business's records, then its metric runs, values and gate results are gone in the same or the next run.
- **AC-18 Failure** Given one business's calculation raises an error, then its previous values are untouched, the run is `failed` with SQLSTATE only, and other businesses complete.
- **AC-19 Hosted, nightly on dev** The last calculation matches the latest mapping run. Recalculated as of 15 Dec 2026, the audited Nexa figures match the audit (overdue by customer, 72.4% supplier share, one duplicate group). Counts only in logs.

## Input contract (step 3 supplies; names are assumptions)
| Need | Assumed shape |
|---|---|
| Area result, evaluated at read time including the 48-hour limit | `cdm.area_answer(business_id) → area, usable, reason, mapping_run_id`; no row = not usable |
| Areas | `sales, purchases, balances, bills, cash_bank, stock, other_accounts` |
| Voucher lines | date, account class (sale, sale return, purchase, purchase return, direct expense, indirect expense, tax, party, cash or bank), signed amount, own-transfer flag |
| Bills and settlements | party, bill date, due date and its origin, original amount; dated settlements; on-account amounts separate |
| Party | kind, bill-wise flag |
| Stock | per movement: item, date, signed quantity, value, and **running quantity and average cost after it**; opening figures; costing method |

Two requests to step 3: (1) own the average-cost valuation, so that the stock check and the stock metrics can never disagree; (2) provide a published-run id that changes with every publish.

If a name changes, only the calculation functions (M2) and one call in `metric_answer` change.

## Data model
**M1 `…_metrics_control.sql`**: exact draft in [design/m1-metrics_control.sql](design/m1-metrics_control.sql). Role `metrics_job`; `app.business.is_sample`; tables `metric_definition`, `metric_certification`, `metric_run`, `metric_snapshot`, `data_gate_status`; functions `metric_answer` (internal), `business_metrics` and `data_checks` (app). Tested on Postgres 16 with a stand-in for step 3: statuses, isolation, sales-staff denial, certification and table privileges behave as in AC-8 to AC-12. Still to do: Postgres 17, and the rollback file.

**M2 `…_metrics_calc.sql`** (written once step 3's names are fixed), owned by `metrics_job`, `security definer`, `search_path = ''`:
| Function | Purpose |
|---|---|
| `metrics.calc_values(business, as_of_date)` | All metrics for any date, from `cdm` only |
| `metrics.calc_gates(business, as_of_date)` | G1–G4 with their measures |
| `metrics.refresh_business(business)` | One business: calculate, write changes, recheck the mapping run id, else roll back |
| `metrics.run_refresh()` | Loops over businesses whose mapping run is newer than their last calculation; one at a time (advisory lock) |

**M3 `…_metrics_seed.sql`**: definitions and provisional certifications, generated from the YAML by `scripts/metrics/build-definitions.mjs`. A unit test regenerates it and compares.

`is_sample` is set for Nexa on dev by an admin script that Raja runs. It is never set by the app.

## Rules
- **When:** pg_cron runs `metrics.run_refresh()` every minute; it does nothing when no mapping run is newer. A separate job means a metrics fault can never undo step 3's mapping.
- **"As of" date** is the Tally sync time in IST, not today. Otherwise a payment made since the last sync would look overdue.
- **Dates kept:** the current as-of date plus the last 13 month-ends, recalculated each run because back-dated entries change the past. Values for parties, items and ledgers are kept for the current date only.
- **Statuses, first match wins:** `not_certified` → `pending` (never calculated) → `being_checked` → `pending` (newer mapping not yet calculated) → `off` (gate) → `no_value` → `ok`.
- **No names stored:** snapshots hold ids, never party names.

### Gates
| Gate | Pass | Partial | Fail | Not applicable |
|---|---|---|---|---|
| G1 bill-wise | ≥ 90% of credit-sale bills in 6 months have a bill reference and due date; `bills` area usable; untracked customers owe ≤ 10% of receivables | – | otherwise | no credit sales in 6 months |
| G2 cash position | – (R3) | – | `cash_bank` not usable, G1 fails, or supplier bills lack due dates | – |
| G3 stock | `stock` usable, no negative item, average cost for all | – | otherwise | no stock items |
| G4 item cost | cost known for ≥ 80% of 90-day sales value | – | below 80% | no stock items |

`partial` stays in the type for later calibration. G2 returns `needs_confirmation` when nothing fails. A `not_applicable` gate hides its metrics, and the reason says why (for example, "cash sales only").

## Definitions file
`packages/metrics/r1-metrics.yaml`, Apache Ossie **0.1.1**, the only released version on 24 Dec 2026. The 0.3.0 draft renames keys and says not to use it in production. Ossie expressions describe aggregates and cannot fully express running average cost or first-in-first-out ageing. The YAML therefore holds the reviewed plain-language formula plus an expression where one is possible, and SQL is what runs. AC-1 and AC-2 tie the two together. [Certain on versions; Likely on expressiveness]

## Certification
A certification is a row added by a migration, so each one is a pull request that Raja approves. It stores a reference such as `CA-1`, never a name, because the repo is public. A changed formula is a new version and needs a new certification. **An accountant is still to be found; without one, no real business can see a figure.**

## Non-functional requirements
- **Security:** figures leave the database only through the two app functions. No service-role access.
- **Privacy:** no party names in logs, snapshots or reasons; errors as SQLSTATE only.
- **Accessibility:** no user interface in 04a.

## Existing code affected
New: 3 migrations and rollbacks, `packages/metrics`, `scripts/metrics`, an admin script, tests. Changed: `app.business` (one column with a default), `database.types.ts` (regenerated). Existing app builds are unaffected.

## Test strategy
| AC | Level · file |
|---|---|
| 1 | Jest `tests/scripts/metric-definitions.test.ts` |
| 2–7 | pgTAP `supabase/tests/07_metrics_values_test.sql` on step 3's hand-worked fixture company, extended with the cases above |
| 8, 9 | pgTAP `07_metrics_gates_test.sql` |
| 10–12 | pgTAP `07_metrics_access_test.sql`; the existing exposure e2e and nightly check |
| 13, 14, 15, 17, 18 | pgTAP `07_metrics_run_test.sql` (a second session for 13) |
| 16 | pgTAP `07_metrics_perf_test.sql`; hosted lag check |
| 19 | `tests/hosted/metrics.hosted.ts` (read-only) |

Existing tests: none edited. Prod smoke: unchanged.

## Proposed architecture changes (applied when 04 holds the lock, after step 3)
`metrics_job` role; figures are read only through `metric_answer`; the certification rule; Ossie pinned at 0.1.1; `packages/metrics`; job order pull → mapping → metrics.

## Risks
- **Figures blank briefly after each data change,** for up to about a minute, while metrics catch up with mapping. Accepted: the alternative is showing a figure whose checks no longer apply.
- **Thresholds of 90%, 80% and 10% are unproven.** Measure them on real companies before the pilot.
- **Average-cost method is unsettled.** Averaging after each purchase and averaging over the whole period differ by 0.07% on Nexa. Real Tally books may follow either [Uncertain], and rising or falling prices widen the gap. Step 3 owns the choice; compare with a real company before the pilot.
- **Nexa cannot prove real accuracy.** Its balances were generated from its own vouchers.
- **Many real businesses may fail G1** and see no overdue figures. The Data connection screen (04b) must tell them how to fix it in Tally.

## Out of scope
As in intent.md, plus all of 04b.
