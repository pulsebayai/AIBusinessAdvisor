# Intent: Certified metrics and data gates (04)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-24, decision card: "Approve as recommended") · Date: 2026-12-24
Roadmap item: 04-metrics-and-gates · Release: R1 · Moves product metric: Trust (principle 1). The score (05), action cards (06) and dashboard (07) may only use figures defined here.
Companion: [metric-catalogue.md](metric-catalogue.md), the draft definitions for review.

## Problem
The app has no figures, and the obvious way to calculate some of them is wrong. The 15 Dec audit found the old portal's arithmetic correct but several definitions misleading. On Nexa's data to 23 Dec [Certain, read-only check of dev, 24 Dec]:

| Figure | Simple definition | Corrected definition |
|---|---|---|
| Gross margin since 1 Apr | 23.7% (sales − purchases) | 9.3% (after stock change) |
| Lakeview's average days to pay | 34 (paid bills only) | 61 (plus overdue open bills) |
| Payables "due" in 7 days | ₹52.9L in one figure | ₹47.1L already overdue + ₹5.8L due |

Each would have produced a confident, wrong action card.

## Proposed outcome
1. Each R1 metric is defined once: formula, inputs, exclusions, comparison, version and who certified it. Uncertified metrics never reach the app.
2. After each successful mapping run (03), the metrics are calculated and stored with formula version, inputs, source and "as of".
3. Gates G1–G4 are evaluated per business. A failed gate or reconciliation hides the figure and gives a plain reason.
4. The owner sees this in a **Data connection** screen: Tally status, each check as On / Partial / Off and why, and consent.

## What Nexa's data supports today
| Gate | Result | Why |
|---|---|---|
| G1 bill-wise | Pass, **if counter sales are excluded** | All 211 credit sales in 6 months have a bill and due date. Counting all 333 sales gives 63% and fails the 90% rule |
| G2 cash position | Not confirmed | Bank and cash match Tally; the PRD also needs the owner's confirmation |
| G3 stock | **Fail** | Stock differs from Tally by 3.5% (limit 0.5%) |
| G4 item cost | Pass | 99.8% of sales value has an item cost |

- **G3 fails because of our sample feed.** Calculated quantities match Tally for 40 of 40 items on 14 Dec, but only 10 of 40 on 23 Dec. The daily feed adds vouchers without updating item closing stock. [Certain] Unfixed, Nexa shows no stock vital, stock cards or gross margin. All 61 ledger balances match.
- **There is no last year.** Nexa's books start on 1 Apr 2026, but the PRD rates margin and collections against the same period last year. Real companies split by financial year will hit this too. [Likely]
- **Real companies may often fail G1.** Step 02's check of the source found a credit period on only about 6% of bill entries, and about 9% with no bill name. [Certain for the counts; Likely for the consequence] Nexa cannot show this.

**Update, 24 Dec, after approval:** the sample feed is fixed. All 40 items now match on dev, so Nexa's stock no longer fails G3 for this reason. Its stock values are generated from its own vouchers, so the match proves the method, not real-world accuracy.

## Recommendations (approving accepts them)
1. **Split the work.** **04a** (about 2 weeks): definitions, calculation, gates, audit fixes. **04b** (about 1 week): Data connection screen and consent. 05–07 need only 04a.
2. **Certification.** Raja approves definitions provisionally, for Nexa only. A practising accountant certifies them before any real business sees a figure. The system enforces the difference.
3. **G1 counts credit sales only** (customers with bill-wise tracking on). Counter-sale balances appear separately as "not linked to bills".
4. **Due dates:** the bill's own credit period, else the customer's default in Tally, else "no due date", which counts against G1. We never assume a bill is due on its bill date, because that overstates overdue money.
5. **Comparison order:** same period last year, else the average of the previous 3 full months, else "not enough history". The app always says which one it used.
6. **G2 stays "needs confirmation" in R1.** Only the cash forecast (R3) needs it. The cash vital uses receipts vs payments, as PRD §8.3 allows.
7. **Audit fixes go into the new metrics only.** The old portal is on the live Tally database and is not touched.
8. **Ossie format, pinned to a released version.** The current spec is a draft marked not for production. The YAML is the reviewed definition; SQL calculates it, and a test fails if their versions differ.

## Success metrics (each becomes an acceptance criterion)
1. **Accuracy:** every metric matches an independent recalculation from Nexa's raw entries, to the paisa for ₹ and 0.1 for days and %.
2. **Audit:** fixes 1, 2, 3 and 5 each have a test that fails under the old definition. Fix 6 (month-on-month) is covered by the comparison rule. Fix 4 ("1 days") moves to 06 with the card text.
3. **Gating:** for each gate, a failing test company shows no dependent figure and a reason. No figure appears after a failed reconciliation.
4. **Certification:** an uncertified or provisional metric is never returned for a non-sample business.
5. **Traceability:** every stored value can be reproduced from its version and inputs.
6. **Speed:** calculated within 2 minutes of mapping; app reads < 50 ms p95 on the server (existing limit).
7. **Isolation:** members see only their own business's figures.

## Dependencies and constraints
- **Step 03** supplies the cleaned data and reconciliation results. Its names are not settled, so the catalogue's inputs are assumptions until both threads agree them, before the spec is final.
- 04 takes the architecture and schema locks after 03. No code before Raja approves the plan.
- The repo is public: Nexa data only, and no PRD text. Consent wording needs legal review before any real business.

## Out of scope
Score, thresholds and benchmarks (05); rules, ₹ impact and card text (06); dashboard (07); cash forecast and G2 confirmation (R3); accountant login and team invites (P1); other sources; changes to the old portal.

## Risks
- **Provisional definitions become permanent.** Mitigation: the block in success metric 4. An accountant must still be found before the pilot.
- **Nexa is too clean** to prove the gates. Mitigation: failing test companies now; PRD §15.2's five real companies before release.
- **Costing methods:** R1 supports Tally's average cost only. Other methods fail G3 instead of showing a wrong margin.

## Roadmap proposal (edited on main only, after approval)
Replace row 04 with 04a `metrics-and-gates` (depends on 03) and 04b `data-connection` (depends on 04a). 05, 06 and 07 depend on 04a.
