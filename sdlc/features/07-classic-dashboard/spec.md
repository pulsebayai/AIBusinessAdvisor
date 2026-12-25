# Spec: Classic dashboard (07)
Intent: ./intent.md (approved by Raja, 2026-12-25, decision card: "Approve as recommended") · Status: approved (Raja, 2026-12-25, project chat: "please approve all your default recommendations", "don't wait for me"; the choices are listed under Decisions) · Date: 2026-12-25

## Decisions (made on the recommended option, reported to Raja)
- **D1 Show the exact rupees too.** This screen is for checking against Tally, and "₹42.4L" cannot be matched to a ledger. Each tile shows ₹42.4L with ₹42,38,008 below it; tables show exact rupees.
- **D2 One database call for the whole screen,** so a total and its table always come from the same moment.
- **D3 The payables split uses the health score's own limits,** read from its current method. If that method changes, both screens change together. The limits apply even before the accountant certifies that method, because they can only hide figures. The rule is written in both functions; a test compares their answers so they cannot drift apart. This needs 05a's database part first.
- **D4 One message instead of nine** when every figure is hidden for the same reason, such as old Tally data.
- **D5 The screen does not wait for 05b.** Step 4b's shared menu list means that Today itself is not edited. This changes the order in the intent, not the scope.

## Acceptance criteria
- **AC-1 Same figures** Given a business with every check passed, then each figure, comparison and date equals `metric_answer`, and month and ageing rows equal step 4's stored values.
- **AC-2 Groups add up** The ageing groups add up to open customer bills, and the four overdue groups to overdue receivables.
- **AC-3 Hidden with a reason** Given a figure is not `ok`, then it has no value, its status and reason come through, and the other figures are unaffected. Past months are given only while this month's sales are `ok`; ageing groups only while ageing is `ok`.
- **AC-4 Payables split** Given more than 10% of supplier bills lack a due date, or more than 10% of payables is owed to untracked suppliers, or either measure or limit is missing, then the three split figures are `off` with that reason and total payables still shows. Exactly 10% shows them.
- **AC-5 Six months** The last 6 calendar months up to the Tally date, oldest first. A month the books do not cover in full is left out, never shown as 0. The current month is marked "so far" and never projected.
- **AC-6 Who** Owner and accountant read their own business only. Sales staff and non-members get no rows; `anon` and `service_role` get `42501`.
- **AC-7 Fast** p95 of 200 calls < 50 ms on 24,000 vouchers.
- **AC-8 Rupees** Under ₹1 lakh in full with Indian commas; from ₹1 lakh as ₹42.4L; from ₹1 crore as ₹3.71Cr. Rounding moves up a unit when needed (₹99,99,999 is ₹1.00Cr). Negatives start with −. Null is never shown as 0.
- **AC-9 Comparison in words** It names what it compares with. Without a comparison: "No comparison yet". When the earlier value is zero or negative, or the change is over 999%, both amounts are given instead of a percentage. No comparison uses red or green.
- **AC-10 Every reason has words** Every status and reason that the database can return has a text; an unknown one reads "Not available right now". A test reads the codes from the migrations.
- **AC-11 In and out** One tap from the menu; "Back to Today" and Android back return to Today, also when the page was opened by its address.
- **AC-12 States** Loading, error with "Try again", no access, sales staff, all hidden, and partly hidden each show their text. After a failed refresh the figures stay for up to 10 minutes; after that they are replaced by the error text.
- **AC-13 Accessible** Headings per section, 44 × 44 targets, 200% text and 320 px width without loss, exact rupees read by screen readers, chart readable as text, axe finds nothing.
- **AC-14 Nothing else changes** All earlier tests pass; the only edit is the added menu name in the lists of allowed names.

## Data model and interface
No table and no calculation. One read-only function: [design/m1-classic_dashboard.sql](design/m1-classic_dashboard.sql), rollback [design/m1-classic_dashboard.down.sql](design/m1-classic_dashboard.down.sql).

`metrics.classic_dashboard(business)` returns `part`, `item`, `status`, `reason`, `value`, `comparison_value`, `comparison_basis`, `as_of_date`, `source_as_of`.
| `part` | `item` | Rows |
|---|---|---|
| `figure` | metric code | 13, always, for a member |
| `month` | `YYYY-MM` | up to 6 |
| `ageing` | `not_due`, `d1_30`, `d31_60`, `d61_90`, `d90_plus`, `no_due_date` | 6 or none |

It reads figures only through `metric_answer`. It reads `metric_snapshot` directly for months and groups, only while their headline figure is `ok`.

**Scratch test (2026-12-25, Postgres 16, step 4's real calculation on made-up companies).** [Certain]
- Figures equal `metric_answer`; the split shows at exactly 10% and hides above it or with a measure missing.
- A failed sales check hides sales, profit and months, and leaves purchases. A failed G1 hides only the ageing groups and total.
- An uncertified, 49-hour-old or consent-withdrawn business gets reasons and no values. Sales staff and non-members get no rows.
- p95 6.8 ms on 24,000 vouchers. The rollback removes the function.
- **Not tested:** Postgres 17, the hosted database.

## Screen (`/dashboard`)
Header: back, "Classic dashboard", the same freshness line as Today. Below it: "Figures to 24 Dec 2026, from your Tally books."

| Section | Content |
|---|---|
| **December so far** | Sales · Purchases · Gross profit, with "9.0% margin" · Money received · Money paid |
| **Balances** | Cash and bank · Customers owe you · You owe suppliers |
| **Monthly sales** | One row per month: name, bar, ₹41.6L. The last row reads "Dec so far" with a lighter bar. A month at or below zero has no bar |
| **Customer bills by age** | Not due yet · 1–30 days late · 31–60 · 61–90 · Over 90 · No due date (only when not 0) · Total open bills |
| **Supplier bills due** | Overdue · Due in 7 days · No due date (only when not 0) |

**Notes under the figures**
- Sales, purchases: "Without GST, after returns." Gross profit: "Sales less the cost of the goods you sold, not all purchases." Money: "Transfers between your own accounts are left out." Cash and bank: "What your books show, after any overdraft. Your bank may differ."
- Customer bills: "Bills only. Balances not linked to a bill are in 'Customers owe you' but not here."
- Supplier bills: "Bills due later, and payments not matched to a bill, are not shown. So this does not add up to 'You owe suppliers'."
- The last note has no amount on purpose: with unmatched payments, the bill rows can exceed the balance. This happened in the scratch test.

**Comparison texts:** "Up 13% vs 3-month average" · "Down 4% vs same date last year" · "No change vs …" · "No comparison yet" · margin: "9.0% margin. Down 0.4 points vs …" · otherwise "3-month average: ₹0". Once at the top, when used: "3-month average: figures up to the same day in each of the last 3 months." (Shortened after seeing the screen: the long form wrapped on every tile.)

**Reasons**
| Status · reason | Text |
|---|---|
| `not_certified` | Waiting for our accountant's sign-off |
| `being_checked` · `too_old` | Waiting for Tally to sync again |
| `being_checked` · other | Being checked against Tally |
| `no_data` · `no_consent` | We don't have permission to read your Tally data |
| `no_data` · other | No Tally data yet |
| `pending` | Updating. Usually ready in a minute |
| `no_value` | Not enough data yet |
| `off` · `G1_no_credit_sales` | No credit sales in the last 6 months |
| `off` · `G1_untracked_customers` | Too many customers are not tracked bill by bill |
| `off` · `G1_too_few_due_dates` | Too few customer bills have a due date |
| `off` · `supplier_due_dates` | Too many supplier bills have no due date |
| `off` · `untracked_suppliers`, `supplier_bills_unknown` | Supplier bills are not complete enough to split |
| `off` · `G3_no_stock_items`, `G4_no_stock_items` | No stock items in Tally |
| `off` · `G4_no_recent_sales` | No sales in the last 90 days |
| `off` · `G4_cost_coverage_low` | Too few items have a known cost |
| `off` · other G1, G3 or G4 | A data check did not pass |

**Other states:** loading "Loading your figures" · error "We couldn't load your figures. Try again." · sales staff "Ask the owner for these figures." · no access or no business: back to Today, which explains it. When 4b's Data connection screen exists, a hidden figure links to it.

**Refresh:** as on Today: every 5 minutes and on return to the app. The screen uses Today's own refresh, so both ask at the same moments.

## Shared code
- `formatRupees` in `packages/shared`, for steps 5, 6 and 7. It merges first.
- Page header, menu list and back behaviour come from 4b's shared parts (PR 38).

## Security and privacy
The function checks membership itself, as `business_metrics` does. No party names. Amounts are never logged or sent to Sentry, and are kept in memory only.

## Test strategy
| AC | Test |
|---|---|
| 1–6 | pgTAP `supabase/tests/10_dashboard_test.sql`, on step 4's Company M |
| 7 | pgTAP `10_dashboard_perf_test.sql`, on the large company |
| 5, 8, 9, 10 | Jest in `packages/shared`; codes read from the migrations in `tests/scripts/dashboard-codes.test.ts` |
| 11, 12 | Jest screen tests; Playwright `e2e/dashboard.spec.ts` |
| 13 | Playwright `e2e/a11y-dashboard.spec.ts` with axe at 320 px and 200% text; TalkBack by hand |
| 14 | full suite |

Prod smoke: unchanged.

## Proposed architecture changes (when 07 holds the lock)
One line: `metrics.classic_dashboard` is an app-facing read; it may read `metric_snapshot` for months and ageing groups only while `metric_answer` gives their headline figure as `ok`. It may also hide the payables split, from G2's measures and the health method's limits; it never shows a figure that `metric_answer` hides.

## Risks
- **A month's sales can change later** when someone back-dates an entry in Tally. That is correct, and the date line covers it.
- **The 10% limits compare measures that step 4 rounds to 4 decimals,** as the health score does. A share of 10.00001% counts as 10%. Accepted.
- **Books that start mid-month** miss that first month, because step 4 gives no value for it.
- **Ageing and the split may be hidden for many real businesses** (see intent).

## Out of scope
As in intent.md.
