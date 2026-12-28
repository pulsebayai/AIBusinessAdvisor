# Spec: Certified metrics and data gates (04a)
Intent: ./intent.md (approved 2026-12-24) · Definitions: ./metric-catalogue.md · Status: approved (Raja, 2026-12-24, decision card: "Approve the spec") · Updated: 2026-12-24
Built on step 3's draft spec (`03-cdm-mapping/spec.md`, Contract for 04). If a name there changes before approval, only M1's grants and M2 change here.
**Amendment A1 (approved by Raja 2026-12-24 with plan.md, including the G4 hiding rule)** makes the rules below exact. It is marked A1 where it changes something Raja approved.
Scope: 04a only. The Data connection screen, consent screen and their text are 04b. **04a adds no screen.**

## Changes from the approved intent (C1–C4 accepted by Raja, 2026-12-24, decision card: "Accept all four")
- **C1 G3 drops the "no movement" test.** PRD §8.6 fails a business when over 5% of stock value sits in items with no movement. That is what dead stock looks like, so the check would switch off the dead-stock card for the businesses that need it most. G3 instead requires that stock reconciles, no item is negative, and costing is average cost. The share with no movement is reported, not gated.
- **C2 G1 gets a guard.** Intent recommendation 3 leaves out customers without bill-wise tracking. Alone, that lets a business pass by not tracking its credit customers. G1 therefore also needs those customers to owe ≤ 10% of receivables (Nexa: 1.4%). 10% is a starting value. [Uncertain]
- **C3 Margin is compared over 90 days, not a month.** Nexa's monthly margin moves between 8.8% and 9.9% with no real cause, while the PRD's "Watch" starts at a 0.5-point fall. [Certain for Nexa] The rolling 90-day margin stays between 9.1% and 9.4% at every month-end since June. [Certain for Nexa] Month-to-date margin remains for the dashboard.
- **C4 Two stock-age metrics, not one.** On Nexa, stock older than 90 days is ₹26.4L across 18 items; stock with no sale in 90 days is ₹3.3L in 1 item. Calling the first "cash to free" would mislead, because 17 of those items still sell. Both are defined; 06 chooses the wording.

## Acceptance criteria
- **AC-1 Definitions** Given the definitions YAML, then every catalogue metric has exactly one current version in `metric_definition`, equal to the YAML entry (`definition_sha`). Given the YAML changes without a new version and migration, then the unit tests fail.
- **AC-2 Accuracy** Given the fixture company, when metrics are calculated, then each equals the tester's hand-worked answer: ₹ exact to the paisa, days and percent to 0.1. Answers are stored numbers, never the same formula repeated.
- **AC-3 Payables split (audit 1)** Given a supplier with one overdue bill, one due in 3 days and an on-account payment, then `payables_overdue`, `payables_due_7d` and the unmatched amount are three separate values.
- **AC-4 Days to pay (audit 2)** Given a customer with bills paid in 30 days and one open bill 90 days old and overdue, then `days_to_pay` is above 30. An open bill not yet due does not change it.
- **AC-5 Duplicates (audit 3)** Given one pair of identical vouchers, then `possible_duplicates` = 1. Given three identical, also 1.
- **AC-6 Margin (audit 5)** Given purchases that only build stock, then gross margin does not change.
- **AC-7 Comparison (audit 6)** Basis is `last_year` when the books cover the same period a year earlier, else `prev_3m` (the average at the same day of each of the 3 previous months) when they cover those, else `none` with a null comparison. The metric's whole window must lie inside the books. So a part-month is only ever compared with the same part of earlier months.
- **AC-8 Gates** For each of G1, G3 and G4 there is a fixture on each side of every threshold. A failing gate makes every dependent metric `off` with `value` null and a reason. G2 returns `needs_confirmation` when its automatic parts pass, else `fail`.
- **AC-9 Reconciliation** Given step 3 reports an area not usable (mismatch, or Tally sync over its age limit), then every metric using that area shows `being_checked` (or `no_data`, for example when consent is withdrawn) with a null value at the next read, without waiting for a recalculation. Metrics on other areas are unaffected.
- **AC-10 Certification** An uncertified metric is never returned with a value. A `provisional` one returns a value only when `app.business.is_sample`. Revoking a certification takes effect at the next read. API roles cannot change `is_sample`.
- **AC-11 No back door** `anon`, `authenticated` and `service_role` have no privilege on the five `metrics` tables, and `metric_answer` and `current_run` are not callable by them. This matters because the Data API exposes the `metrics` schema.
- **AC-12 Isolation** Owner and accountant read their own business only. Sales staff, non-members and `anon` get no rows or `42501`.
- **AC-13 Consistency** Given the Tally sync time moves to a new IST date with no new mapping run, then figures are `pending` until recalculated, because overdue days depend on the date. Given a new mapping run publishes during a calculation, then the calculation is discarded (`superseded`), its writes roll back, and the next run succeeds. A reader never sees an answer that does not match the published mapping run (checked through `current_run`; unchanged rows keep the run that first produced them, A1).
- **AC-14 Repeatable** A second calculation on unchanged data changes no `metric_snapshot` or `data_gate_status` row.
- **AC-15 Trace** Each value stores its version, inputs, sources, Tally sync time and run. For every ratio, recalculating from stored inputs gives the stored value.
- **AC-16 Speed** Calculation finishes ≤ 120 s (p95) after mapping on dev, and ≤ 10 s at Nexa ×20 locally. `business_metrics` and `data_checks` stay < 50 ms server-side.
- **AC-17 Consent** Given consent is withdrawn, then no figure or gate result is readable at the next read, and `cdm.purge_link` removes the link's metric runs, values and gate results in the same transaction. Other businesses keep theirs.
- **AC-18 Failure** Given one business's calculation raises an error, then its previous values are untouched, the run is `failed` with SQLSTATE only, and other businesses complete.
- **AC-19 Hosted, nightly on dev** The last calculation matches the latest mapping run. Recalculated as of 15 Dec 2026, the audited Nexa figures match the audit (overdue by customer, one duplicate group, supplier share 72.1% by our definition and 72.4% by the audit's method, A4). Counts only in logs.

## Input contract (step 3's Contract for 04)
| Need | Source |
|---|---|
| May this area be shown? | `app.area_status(business_id)`, only `usable`; includes consent, trust and the 48-hour limit, evaluated at every read |
| Areas | `sales, purchases, party_balances, bills, cash_bank, stock, other` |
| New data signal | `app.mapping_state.published_run_id` (every publish) and `mapped_as_of` (Tally sync time, can move alone) |
| Postings | `cdm.voucher_line` (`line_class`, `amount`, `date`, `ledger_id`, `is_own_transfer`), `cdm.voucher` (`base_type`, `party_ledger_id`) |
| Balances | `cdm.ledger`, `cdm.party`, `cdm.cash_account` |
| Bills | `cdm.bill` (`due_date`, `due_date_origin`), `cdm.bill_allocation` (open at date D = Σ amounts dated ≤ D) |
| Stock | `cdm.item`, `cdm.stock_movement`, and **`cdm.item_valuation(link, date)` as the only valuation** |
| Deletion | `metric_run.link_id` references `app.mapping_state(link_id)` on delete cascade |

**Signs:** ledger amounts keep Tally's sign (credit +, debit −), so a customer's debt is negative. Stock is the reverse (+ = in). Every stored metric is a positive number in its plain meaning.

## Data model
**M1 `…_metrics_control.sql`**: exact SQL in [design/m1-metrics_control.sql](design/m1-metrics_control.sql). Role `metrics_job` with read-only access to step 3's records; `app.business.is_sample`; tables `metric_definition`, `metric_certification`, `metric_run`, `metric_snapshot`, `data_gate_status`; functions `current_run` and `metric_answer` (internal), `business_metrics` and `data_checks` (app).
Tested on a scratch Postgres 16 on top of step 3's own draft SQL (M8–M12): every status, the 48-hour limit, a newer mapping run, a moved sync date, withdrawn consent, the purge leaving the other business intact, owner and staff access, and table privileges. [Certain] Not tested: Postgres 17, and values, which need M2.

**M2 (two files, M2a ledger and bills, M2b stock, margin and gates; A1)**, owned by `metrics_job`, `security definer`, `search_path = ''`, written by the builder from §Formulas and §Rules:
| Function | Purpose |
|---|---|
| `metrics.calc_values(link, date)` | Every metric for any date, from `cdm` only; one `business` row per current definition, value null if not calculable |
| `metrics.calc_gates(link, date)` | G1–G4 with their measures |
| `metrics.refresh_link(link)` | One company in a subtransaction: calculate, write only changed rows, re-read `published_run_id` and `mapped_as_of`; if the run id or the IST date moved, roll back and record `superseded` |
| `metrics.run_refresh()` | Every active company that is due; one run at a time (advisory lock) |

**M3 `…_metrics_seed.sql`**: definitions and provisional certifications, generated from the YAML by `scripts/metrics/build-definitions.mjs`. A unit test regenerates it and compares.

`metrics.maintain()` (daily) deletes runs older than 30 days that no value or gate still points to; without that condition the cascade would delete live values.

`is_sample` is set for Nexa on dev by an admin script that Raja runs. It is never set by the app.

## Rules
- **When:** pg_cron job `aiba-metrics-refresh` runs `metrics.run_refresh()` every minute. A company is due if it has no current run (`current_run`), or a current definition has **no `business` row** in `metric_snapshot` for the as-of date. A row whose value is null counts as calculated (A1); otherwise a metric that is rightly empty would be recalculated every minute. A failed company is retried after 5 minutes. Nothing due means nothing written. A separate job means a metrics fault can never undo step 3's mapping.
- **"As of" date** is the Tally sync time in IST, not today. Otherwise a payment made since the last sync would look overdue.
- **Dates kept:** the current as-of date plus the last 13 month-ends inside the books, recalculated each run because back-dated entries change the past. Comparison dates are calculated but stored only as the comparison. Values per party, item and ledger are kept for the current date only.
- **Start of books** = the earliest posting voucher.
- **Statuses, first match wins:** `not_certified` → `being_checked` or `no_data` (step 3's answer for the areas used) → `pending` (not yet calculated for the published data) → `off` (gate) → `no_value` → `ok`.
- **Complete or failed (A1):** `refresh_link` raises `P0001` unless `calc_values` returns exactly one `business` row per current definition. The company then waits for its retry instead of looping.
- **Changed rows (A1):** a row is rewritten only if `value`, `comparison_value`, `comparison_basis`, `inputs` or `sources` differ, or if its run belongs to another link. `run_id` and `source_as_of` mean "the run that first produced this exact answer". `sources` is the sorted list of step 3 areas the metric uses.
- **Comparison dates (A1):** `last_year` = D − 1 year. `prev_3m` = the same day of each of the 3 previous months, or that month's last day if shorter; the comparison is the simple average of the 3 values, ratios included. If any value needed is null, the basis is `none`. For a balance, the comparison date itself must be inside the books.
- **No names stored:** snapshots hold ids, never party names.

### Formulas
L = `cdm.voucher_line`; D = as-of date. Windows (A1): `90d` is `date > D−90 and date <= D` (exactly 90 days), `30d` likewise, `mtd` is from the 1st of D's month to D, both included. A metric that uses a window, including `stock_over_90d` and `stock_unsold_90d`, is null with reason `before_books` when its first day is before the start of the books, or when there are no posting vouchers. Areas in the last column must all be usable.
| Code | Formula | Gate | Areas |
|---|---|---|---|
| `net_sales_mtd`, `net_sales_90d` | Σ L.amount where class is sales or sales_return | – | sales |
| `net_purchases_mtd`, `net_purchases_90d` | −Σ L.amount where class is purchase or purchase_return | – | purchases |
| `money_in_mtd`, `money_in_30d` | −Σ L.amount < 0 where class is bank_cash and not own transfer | – | cash_bank |
| `money_out_mtd`, `money_out_30d` | Σ L.amount > 0, same filter | – | cash_bank |
| `cash_bank_balance` | −Σ (opening + movements) over cash and bank accounts; overdraft reduces it | – | cash_bank |
| `receivables`, `customer_advances` | Customer ledger balances at D: Σ of debit balances; Σ of credit balances | – | party_balances |
| `payables`, `supplier_advances` | Supplier ledger balances at D: Σ of credit balances; Σ of debit balances | – | party_balances |
| `overdue_receivables` (also per party) | Customer bills open at D with `due_date` < D | G1 | bills |
| `receivables_ageing` (per bucket) | Same bills by D − due date: not due, 1–30, 31–60, 61–90, over 90, no due date | G1 | bills |
| `payables_overdue` (also per party) | Supplier bills open at D with `due_date` < D | – | bills |
| `payables_due_7d` | Supplier bills open at D with `due_date` from D to D+6 | – | bills |
| `payables_no_due_date`, `payables_unmatched` | Open supplier bills with no due date; supplier on-account amounts dated ≤ D, netted per supplier, counting only suppliers who are net paid ahead (A1) | – | bills |
| `debtor_days` | `receivables` ÷ sales including GST in 90d × 90. Sales including GST = −Σ party and bank_cash lines of Sales and Credit Note vouchers, so cash sales count | – | sales, party_balances |
| `days_to_pay` (also per party) | Σ(₹ × days) ÷ Σ ₹ over (a) settlements in 90d: `agst_ref` allocations with amount > 0 (credit notes included) on customer bills of origin `new_ref`, days = settlement date − bill date, never below 0; bills with no bill date are left out; (b) customer bills overdue at D: open amount, D − bill date | G1 | bills |
| `stock_value` | Σ `item_valuation(D).value` | G3 | stock |
| `cogs_90d`, `cogs_mtd` | Stock value on the day **before** the window starts (A1: otherwise purchases on the first day count twice) + net purchases + direct expenses − direct incomes − stock value at D | G3, G4 (A1) | purchases, other, stock |
| `gross_profit_…`, `gross_margin_pct_…` (90d, mtd) | Net sales − cost of goods sold; ÷ net sales × 100 | G3, G4 (A1) | sales, purchases, other, stock |
| `stock_days` | `stock_value` ÷ `cogs_90d` × 90 | G3, G4 (A1) | purchases, other, stock |
| `stock_over_90d` (also per item) | Aged quantity = quantity at D − inward quantity in 90d (`purchase`, `receipt_note`, `rejection_in`), never below 0; × unit cost at D (A1) | G3 | stock |
| `stock_unsold_90d` (also per item) | Value of items with quantity > 0 and no `sales` or `delivery_note` movement in 90d | G3 | stock |
| `top3_customer_share_pct` | Net sales in 90d of the 3 largest customers ÷ net sales. Sales whose party is not a customer in `cdm.party` count only in the total | – | sales |
| `top_supplier_share_pct` | Largest supplier's net purchases in 90d ÷ net purchases | – | purchases |
| `expenses_mtd` (also per ledger) | −Σ L.amount where class is indirect_expense | – | other |
| `possible_duplicates` | Number of groups of 2+ posting vouchers with the same base type, party, date and `cdm.voucher.amount`. No party counts as one party; a null amount never forms a group | – | – |

Bills count as open only in the owed direction, so an advance is never an overdue or undated bill. `possible_duplicates` needs no area, so it can still explain a failed check, but consent, trust and age hide it like any other figure.

**Stock without a cost (A1).** `item_valuation` returns no value for an item with no cost basis, and a plain sum would silently skip it. So an item with quantity 0 counts as 0, and if any other item has no value, the metric is null with reason `no_cost_basis`. This holds at every date used.

A zero or negative divisor gives a null value with a reason, never 0. Rounding happens only when a value is stored: ₹ to 2 places, days and percent to 4.

### Gates
| Gate | Pass | Partial | Fail | Not applicable |
|---|---|---|---|---|
| G1 bill-wise | ≥ 90% of credit-sale bills in 6 months have a bill reference and due date; `bills` area usable; customers without bill tracking owe ≤ 10% of `receivables` | – | otherwise | no credit sales in 6 months |
| G2 cash position | – (R3) | – | `cash_bank` not usable, G1 fails, or > 10% of supplier bills in 6 months lack a due date | – |
| G3 stock | `stock` usable (this already includes average cost and the 0.5% limit) and no item with a negative quantity | – | otherwise | no stock items |
| G4 item cost | sales movements of items with a unit cost cover ≥ 80% of 90-day net sales | – | below 80% | no stock items, or 90-day net sales ≤ 0 (`no_recent_sales`) |

**Exact gate inputs (A1).** "6 months" = the 180 days ending at D. A credit-sale bill = a posting Sales voucher whose party is a customer with bill tracking on; it passes when at least one `new_ref` allocation exists and every such bill has a due date. If `receivables` is 0, the untracked-customer test passes. In G2, G1 `not_applicable` does not count as a failure. A supplier bill = a bill of origin `new_ref` on a supplier, dated in the window.
Measures are counts and percentages only, never rupees or ids: **G1** `credit_sales, with_due_date, pct_with_due_date, pct_untracked`; **G2** `supplier_bills, without_due_date, pct_without_due_date, g1_state, pct_untracked_suppliers` (A3); **G3** `items, negative_items, pct_no_movement`; **G4** `items_sold, items_with_cost, pct_sales_covered`.

**Why G4 now hides figures (A1).** The approved table gave G4 no dependent metric, so AC-8 could not be met and a business with half its costs missing would still see a margin. Cost of goods sold, gross profit, margin and stock days now need G4 as well as G3. Nexa covers 99.8%, so nothing changes for it.

`partial` stays in the type for later calibration. G2 returns `needs_confirmation` when nothing fails. A `not_applicable` gate hides its metrics, and the reason says why (for example, "cash sales only").

### Clarifications (A2, 2026-12-25, from writing the hand-worked answers; no approved rule changes)
- **Subject rows** exist only for a party, item or ledger with a non-zero amount, or with no cost. All 6 ageing buckets always exist. A metric that is `before_books` has no subject rows.
- **Reasons carry over:** a metric that is null because one of its parts is null keeps that part's reason.
- **`possible_duplicates`** counts vouchers dated on or before D and is compared like a balance.
- **G4** counts `sales` movements only, because step 3 also records a movement for an invoice that follows a delivery note. Unit cost is taken at D.
- **`pct_no_movement`** = value of items with stock but no movement of any kind in 90 days, as a share of stock value.
- **Measures** are filled even when a gate does not apply. A percentage with a zero divisor is null, except `pct_untracked` and `pct_without_due_date`, which are 0.
- **Usability inside `calc_gates`** comes from `app.area_status(business, mapped_as_of)`. Age is judged when a figure is read, so a gate result never records "too old".
- **AC-6** holds for purchases at the current average cost or of a new item. Tally's average-cost method revalues stock already held when a purchase price differs, and that does move the margin.
- **`is_sample`:** `service_role` had table-wide write access to `app.business`. M1 narrows it to the other columns; a new column on that table needs its own grant.

### Clarifications (A3, 2026-12-25, from the PR-B review; the certified wording is unchanged)
- **Unreadable balance in G1.** If any customer's opening balance could not be read, what untracked customers owe is unknown, so G1 fails with `untracked_customers` and `pct_untracked` is null. Before, that customer was skipped and G1 could pass.
- **`days_to_pay`** counts a settlement only as far as it reduces the bill: what the bill was charged, less the credits before it. The excess on an overpaid bill has no weight.
- **`stock_over_90d` and `stock_unsold_90d`** have no value if any item with stock has no cost, even one that is not itself aged or unsold.
- **`pending`** also covers a current definition that has no stored row yet, for example after a new version.
- **New G2 measure `pct_untracked_suppliers`:** the share of `payables` owed to suppliers without bill tracking; 0 when nothing is owed, null when a supplier balance could not be read. It changes no state and hides nothing. Step 5's cash rating uses it.
- **Kept as worded, for the accountant to judge:** stock ageing does not take purchase returns off the quantity received; the top 3 customers can include one whose returns exceed its sales when there are fewer than 3 others; a sale to a bill-wise customer that was paid in cash on the same voucher counts as a credit sale without a due date, which can only make G1 stricter.

### Amendment A4 (2026-12-25, from running the calculation read-only on dev)
**AC-19's 72.4% supplier share contradicts the approved definition; the expected figure is 72.1%.** The audit took 90 days of purchase vouchers including GST and ignored returns: ₹99.8L of ₹1.38Cr = 72.4%. The approved definition excludes GST and takes returns off: ₹83.3L of ₹115.5L = 72.1%. The difference is entirely the returns (₹1.3L), since GST at one rate cancels out. The nightly check asserts both, from the same vouchers. The other audited figures match without change: 7 of 7 customers' overdue amounts, and one duplicate group.

## Definitions file
`packages/metrics/r1-metrics.yaml`, Apache Ossie **0.1.1**, the only released version on 24 Dec 2026. The 0.3.0 draft renames keys and says not to use it in production. Ossie expressions describe aggregates and cannot fully express running average cost or first-in-first-out ageing. The YAML therefore holds the reviewed plain-language formula plus an expression where one is possible, and SQL is what runs. AC-1 and AC-2 tie the two together. [Certain on versions; Likely on expressiveness]

## Certification
A certification is a row added by a migration, so each one is a pull request that Raja approves. It stores a reference such as `CA-1`, never a name, because the repo is public. A changed formula is a new version and needs a new certification.

**Recorded 2026-12-28 (CA-1, migration `20261228000100_r1_certification`):** version 1 of the 35 figures, the health ratings, the action cards and the insights. The accountant answered "Keep as it is" to all 12 questions of the review document and approved every rule, as reported by Raja; no change to any rule. The migration stops unless the stored text has the reviewed hash. **Still to come: the signed copy, needed on file before a real company joins.** It is kept in the project files, not in this public repo. After this migration the database shows a real business its figures once it has an open consent and its data checks pass. **The shipped-figure gate (figures reconciled to Tally for that business) is a manual release step; nothing in the database enforces it.** So before this migration is released to production, confirm that no real business has a consent there without that reconciliation and the signed copy on file.

## Non-functional requirements
- **Security:** figures leave the database only through the two app functions. No service-role access.
- **Privacy:** no party names in logs, snapshots or reasons; errors as SQLSTATE only.
- **Accessibility:** no user interface in 04a.

## Existing code affected
New: 5 migrations and rollbacks, `packages/metrics`, `scripts/metrics`, an admin script, tests. Changed: `app.business` (one column with a default), read policies on step 3's tables, `database.types.ts` (regenerated). Existing app builds are unaffected.

## Test strategy
| AC | Level · file |
|---|---|
| 1 | Jest `tests/scripts/metric-definitions.test.ts` |
| 2–7 | pgTAP `supabase/tests/07_metrics_values_test.sql` on company M, a separate hand-worked fixture (plan Decision 1) |
| 8, 9 | pgTAP `07_metrics_gates_test.sql` |
| 10–12 | pgTAP `07_metrics_access_test.sql`; the existing exposure e2e and nightly check |
| 13, 14, 15, 17, 18 | pgTAP `07_metrics_run_test.sql` (a second session for 13) |
| 16 | pgTAP `07_metrics_perf_test.sql`; hosted lag check |
| 19 | `tests/hosted/metrics.hosted.ts` (read-only) |

Existing tests: eight pinned access lists edited in `06_cdm_shape_test` and `06_cdm_stock_test`, each to add exactly the access step 3's spec gives `metrics_job` (approved by Raja, 2026-12-25). Step 3's cron test accepts names starting `aiba-metrics-`; `07_metrics_run_test` asserts exactly two with that prefix, `aiba-metrics-refresh` and `aiba-metrics-maintain`, with their commands. Prod smoke: unchanged.

## Proposed architecture changes (applied when 04 holds the lock, after step 3)
`metrics_job` role; figures are read only through `metric_answer`; the certification rule; Ossie pinned at 0.1.1; `packages/metrics`; job order pull → mapping → metrics.

## Risks
- **Figures blank briefly after each data change,** for up to about a minute, while metrics catch up with mapping. Accepted: the alternative is showing a figure whose checks no longer apply.
- **Thresholds of 90%, 80% and 10% are unproven.** Measure them on real companies before the pilot.
- **Average cost follows Tally's published method,** but how Tally treats sales returns is not documented. Compare with a real company before the pilot. A change affects only step 3's one valuation function.
- **Nexa cannot prove real accuracy.** Its balances were generated from its own vouchers.
- **Opening dues.** Step 3 fails `bills` for any business with opening customer or supplier balances until Tally's opening bill details are copied. Most real businesses have them [Likely], so overdue figures would stay hidden.
- **Many real businesses may fail G1** and see no overdue figures. The Data connection screen (04b) must tell them how to fix it in Tally.

## Decisions for Raja (approving this spec accepts them)
- **D1 Comparison dates.** Without last year's data, a figure is compared with the same day of the previous 3 months, not with full months. On 10 December that means 1–10 November, October and September.
- **D2 Late suppliers' bills.** G2 allows up to 10% of supplier bills without a due date. The PRD gives no number.
- **D3 One-minute gap.** After new data arrives, figures show as pending until recalculated, usually about a minute.

## Out of scope
As in intent.md, plus all of 04b.
