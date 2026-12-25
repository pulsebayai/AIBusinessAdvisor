# Spec: Health rating rules (05a)
Intent: ./intent.md (approved 2026-12-25) · Status: approved (Raja, 2026-12-25, decision card: "Approve the spec") · Updated: 2026-12-25
Scope: 05a only: the rules, their calculation, the daily record and the sector ranges. **05a adds no screen.** The Today section, drill-down, feedback and business type question are 05b, with their own spec.
Built on 04a's approved spec. If 04a changes a name listed under "Input contract", only M1 changes here.

## Changes from the approved intent (for Raja)
- **C1 Unmatched supplier payments soften the cash rating.** Money already paid to suppliers but not set against a bill would otherwise count as still owed. Act now therefore needs cash to be short even after deducting it. Nexa stays at Act now: ₹47.7L against ₹53.7L.
- **C2 Collections and stock can be rated without a comparison,** on their level tests alone (share overdue, share unsold), and the answer says so. The intent required a comparison. A company that starts new Tally books each 1 April has none until about 29 September, so it would lose three of its four vitals, and its score, for half of every year. [Certain, from the window lengths] Margin still needs a comparison.
- **C3 Share overdue is measured against open customer bills,** not all receivables, so both sides come from bills and the share cannot pass 100%.
- **C4 A cash-only shop shows "Cash sales only" for collections.** It is left out of the score, not counted as missing data. The score still needs 3 rated vitals.

## Blocker found for real businesses
**A business with opening customer or supplier balances on bill-tracked accounts cannot get a score today.** Step 3 hides all bill figures for it, because Tally's opening bill details are not copied yet. Cash and collections both need bills, which leaves at most two vitals. [Certain, from step 3's check B2] Most trading companies carry balances forward, so this probably affects most of them. [Likely]

This does not block 05a, and Nexa is unaffected. It does block R1's exit test on a real business. The fix is a separate piece of work in step 3: copy the opening bill details and map them. [readiness_check.sql](readiness_check.sql) counts how many companies are affected. **Recommendation:** run it after this weekend's sync, and add that work to the roadmap if any pilot company is affected.

## Amendment A1 (approved by Raja 2026-12-25 with plan.md)
- **Two existing tests need one added name each.** `06_cdm_shape_test` rejects any unknown `aiba-*` job, so it must allow `aiba-health-record`. `hosted-config.test` lists the hosted check files exactly, so it must list `health.hosted.ts`. Both stay as strict as before.
- **The reviewed text exists:** [design/r1-health.yaml](design/r1-health.yaml), copied unchanged into `packages/metrics/`.
- **Retested on 04a's real calculations** (its merged code plus its open PR 34, on its example company): figures flow through, old data hides every rating, the record is idle on a second pass, and re-rating stored inputs gives the same answers. [Certain]

## Amendment A2 (2026-12-25, under Raja's approval of all recommended options)
- **A third existing test gains names:** `07_metrics_access_test` lists every foreign key in the `metrics` schema; it now includes 05a's four and stays an exact list.
- **One gap in the rules closed.** With no open bills, or no stock value, `rate_vitals` rated a vital Healthy even when the overdue or unsold figure itself was missing. It now gives no rating, as the reviewed text says. No limit or text changes, so the method stays version 1. The app could not have shown this, because `vital_answer` hides the vital first.

## Acceptance criteria
- **AC-1 Rules** For each limit there is a case exactly on it and one just past it, and the rating equals the tester's hand-worked answer. Exactly on a limit gives the milder rating.
- **AC-2 Worst first** Given two tests of a vital fire, then the worse rating is given, with the test that caused it.
- **AC-3 Cash** Given cash is below the bills due but not once unmatched payments are deducted, then Watch. Given cash and bank are zero or negative, then Act now, even with no bills due.
- **AC-4 No comparison** Given no comparison, then margin is not rated (`no_comparison`) unless it is zero or negative, which is Act now. Collections and stock are rated on their level test, with basis `none`.
- **AC-5 Score** 25/15/5 points, scaled to 100 over the rated vitals. Fewer than 3 rated: no score and no band.
- **AC-6 Honest headline** Given any vital at Act now, then the band is never `healthy`, whatever the number.
- **AC-7 Hidden figures** Given any figure a vital needs is not `ok` in 04a's answer, then at the next read the vital has no rating, points or figures, and gives the reason. The other vitals are unaffected.
- **AC-8 Supplier bills** Given more than 10% of supplier bills lack a due date, or more than 10% of payables is owed to suppliers without bill tracking, or either measure is missing, then cash is not rated.
- **AC-9 Certification** An uncertified method rates nothing. A provisional one rates only a sample business. Revoking takes effect at the next read.
- **AC-10 Last month** The previous score is given only when each vital rated now could also be rated at the last month-end, on the same kind of comparison. It always uses the current rules.
- **AC-11 Record** Each calculation stores one row per vital with its method version and every input. Re-rating from the stored inputs gives the stored rating. A second pass writes nothing. Rows of earlier dates are never rewritten.
- **AC-12 Isolation** Owner and accountant read their own business only. Sales staff, non-members and `anon` get no rows or `42501`. API roles have no privilege on the four new tables or the internal functions.
- **AC-13 Consent** Given consent is withdrawn, then nothing is readable at the next read, and step 3's purge removes the recorded rows. Other businesses keep theirs.
- **AC-14 Sector ranges** Every range has low, high, unit, source, period, confidence and a basis note. A `distributor_retailer` gets none. Changing or deleting a range changes no rating.
- **AC-15 Definitions** Given the rules file changes without a new version, then the unit tests fail. The seeded method equals the file.
- **AC-16 Speed** `health_score` and `health_vitals` < 50 ms server-side p95. A calculation is recorded within 2 minutes of 04a's run on dev.
- **AC-17 Failure** Given one business's record fails, then the others are recorded, and the log holds the SQLSTATE only.
- **AC-18 Hosted, nightly on dev** Nexa's latest 04a run is recorded, and re-rating it gives the same answer.

## Rules (method version 1)
| Vital | Act now | Watch | Figures from 04a |
|---|---|---|---|
| Cash | cash ≤ 0, or cash < (overdue + due in 7 days − unmatched payments) | cash < 1.5 × (overdue + due in 7 days) | `cash_bank_balance`, `payables_overdue`, `payables_due_7d`, `payables_unmatched` |
| Margin | margin ≤ 0, or down > 1.5 points | down > 0.5 points | `gross_margin_pct_90d` |
| Collections | overdue > 50% of open bills, or debtor days up > 30% | > 25%, or up > 15% | `debtor_days`, `overdue_receivables`, `receivables_ageing` |
| Stock | unsold in 90 days > 25% of stock value, or stock days up > 40% | > 10%, or up > 20% | `stock_days`, `stock_value`, `stock_unsold_90d` |

- "Down" and "up" compare with 04a's own comparison value. If no bills are open, or there is no stock value, the share is 0.
- **Bands:** ≥ 75 `healthy`, 50–74 `fair`, below 50 `needs_attention`. Any Act now turns `healthy` into `fair`.
- **Vital status:** `rated`, `not_enough_data`, `not_applicable`, `being_checked`, `no_data`, `pending` or `not_certified`. The last four pass through from 04a.

## Input contract (from 04a)
| Need | Source |
|---|---|
| Figures, statuses, comparisons | `metrics.metric_answer`, the only way ratings read current figures |
| Current calculation | `metrics.current_run` |
| Last month-end | `metrics.metric_snapshot`, `business` rows |
| Supplier bill quality | G2 measures `pct_without_due_date` and **`pct_untracked_suppliers`, added by 04a's amendment A3** (PR 33, merged). Null means a supplier balance could not be read, so cash is not rated |

## Data model and interfaces
Exact SQL: [design/m1-health_rules.sql](design/m1-health_rules.sql), rollback [design/m1-health_rules.down.sql](design/m1-health_rules.down.sql).

| Object | Purpose |
|---|---|
| `health_method`, `health_certification` | Versioned rules, and who approved them |
| `benchmark_range` | Sector ranges; not read by any rating function |
| `health_snapshot` | What was rated on each date, with its inputs. Kept 400 days |
| `rate_vitals`, `score_vitals` | The rules, as pure functions |
| `vital_answer` | Internal: current ratings, always through 04a's hiding rules |
| `health_vitals`, `health_score`, `health_ranges` | Called by the app |
| `record_health` | pg_cron `aiba-health-record`, every minute |

- **Ratings are worked out at each read, not read from the record.** A figure that stops being trusted therefore takes its rating with it at once. The record is only for history and calibration.
- **M2** seeds the method, one provisional certification and the ranges. It is generated from `packages/metrics/r1-health.yaml`, the text the accountant reviews, with the same version lock as 04a's definitions.
- **Business type already exists** as `app.business.business_type` (`distributor`, `retailer`, `distributor_retailer`), so 05a adds no profile table.

## Sector ranges (electronics)
| Vital | Distribution | Retail | Confidence | Note shown with it |
|---|---|---|---|---|
| Margin | 3–6% | 14–17% | likely | Much larger companies |
| Collections | 38–53 days | 0–9 days | likely | Published 45–63 and 0–11, converted to include 18% GST. The distribution range is for IT distributors; mobile distributors collect faster |
| Stock | 22–62 days | 65–135 days | likely | Wide spread between companies |

Sources and periods are in `benchmarks/sector_benchmarks_v1.md`, kept in the project files, not in this repository. All are rated `likely` at best, even where that file says certain, because the sources are certain about large companies, not about small traders. Cash has no sector range.

## Scratch test (2026-12-25)
Run on Postgres 16 with all merged migrations and 04a's M1; the figures were entered by hand, because 04a's calculations are not merged. [Certain]
- Nexa: cash Act now, margin Healthy, collections Watch, stock Healthy; **70, "Fair"**, and also 70 at 30 Nov.
- Every limit was checked on and just past. A failed stock check, a failed bills area, a cash-only shop, no comparison, a missing supplier measure, an uncertified business, sales staff and a consent purge all behaved as specified.
- The rollback leaves the schema identical. Reads took about 20 ms.
- **Not tested:** Postgres 17, a non-superuser owner and realistic volume.

## Non-functional requirements
- **Security:** answers leave the database only through the three app functions. `record_health` runs as `metrics_job`.
- **Privacy:** no party names in ratings, reasons, records or logs.
- **Accessibility:** no user interface in 05a.

## Existing code affected
New: 2 migrations and rollbacks, `r1-health.yaml`, an extension of the definitions generator, tests, regenerated types. No existing table or function changes. Three existing tests that list allowed names gain 05a's entries (A1, A2).

## Test strategy
| AC | Level · file |
|---|---|
| 1–6 | pgTAP `supabase/tests/08_health_rules_test.sql`, pure functions, hand-worked answers |
| 7–10, 12, 14 | pgTAP `08_health_access_test.sql` on 04a's company M |
| 11, 13, 17 | pgTAP `08_health_record_test.sql` |
| 15 | Jest `tests/scripts/health-definitions.test.ts` |
| 16, 18 | pgTAP perf test at Nexa ×20; `tests/hosted/health.hosted.ts` (read-only) |

Prod smoke: unchanged.

## Proposed architecture changes (applied when 05a holds the lock)
Ratings are read only through `vital_answer`; the one read of `metric_snapshot` outside `metric_answer` is last month-end's score, given only while today's figures are shown; the method follows the same certification rule as metrics; sector ranges never affect a rating in R1.

## Risks
- **Few real businesses may get a score** (see Blocker). Measured by the count before the build starts.
- **Limits are unproven.** The cash, overdue and unsold limits have no source. The accountant reviews them, and a change is a new version.
- **Customer payments not set against bills** inflate the overdue share. G1 limits this but does not remove it.
- **The cash rating leaves out** overdraft limits, salaries, GST and expected receipts. 05b must say so next to the rating.

## Out of scope
As in intent.md, plus all of 05b.
