# Intent: Business health score (05)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-25, decision card: "Approve as recommended") · Date: 2026-12-25
Roadmap item: 05-health-score · Release: R1 · Moves product metric: Health score credibility, and Trust

## Problem
The owner opens the app and still cannot tell whether the business is healthy. The PRD (§8.3) answers with a score out of 100 from four vitals: cash, margin, collections and stock.

**Built exactly as the PRD describes, the score would mislead.** I applied its rules to Nexa's books at 24 Dec (read-only check of dev; the figures are not independently checked).

| Vital | Nexa, 24 Dec | PRD rating | What that rating misses |
|---|---|---|---|
| Cash | ₹44.5L in, ₹36.8L out over 30 days | Healthy | ₹55.0L of supplier bills are overdue or due within 7 days, against ₹47.7L of cash and bank |
| Margin | 9.2%, recent average 9.2% | Healthy as a distributor, **Act now** as a retailer | Same books, opposite answers |
| Collections | 64.8 debtor days, up 29% | Act now | Own history alone says Watch. The sector range alone makes it Act now |
| Stock | 71.5 days, down 14% | Healthy | Nothing: only 3% of stock value had no sale in 90 days |
| **Score** | | **80, "Healthy"** (60 as a retailer) | Healthy headline with one vital at Act now |

Five faults cause this:
1. **The cash fallback rewards paying suppliers late.** The full cash rule needs the forecast, which is planned for R3, so R1 always uses receipts vs payments. Nexa's overdue supplier bills rose from ₹29.6L to ₹47.1L since 30 Nov, and that makes its cash flow look better. [Certain for Nexa]
2. **One vital at Act now still scores 80, "Healthy".** 25 + 25 + 25 + 5 is above the 75 cut-off. [Certain]
3. **Sector ranges are too weak to decide a rating.** They come mostly from companies with sales of ₹2,000 Cr or more. The debtor-days range also uses a different basis: its sales figure excludes GST and ours includes it, so 45–63 days is roughly 38–53 on our basis at 18% GST. [Likely]
4. **Own history measures change, not health.** Without last year's books we compare with the last 3 months. A lasting margin fall then shows at most two-thirds of its size, and disappears after 6 months. A business that has been weak all along rates Healthy. [Certain, arithmetic]
5. **Leaving out a failed vital can raise the score.** If a vital at Act now loses its data, the total is rescaled without it. One usable vital could show 100.

## Proposed outcome
1. The owner sees four vitals, each Healthy, Watch, Act now or Not enough data, with the figure and a one-line reason.
2. When enough vitals are usable, the owner sees one score, its band and how it was added up.
3. Tapping a vital shows its history, the rule and points, the sector range with source, year and confidence, and "Does this rating feel right?"
4. Every rating can be reproduced from its stored rule version and figures.

## Proposed rating rules (starting values)
The first test that fires decides, worst first. "Up" and "down" use step 4's comparison: same period last year, else the average of the last 3 months.

| Vital | Act now | Watch | Needs |
|---|---|---|---|
| Cash | Cash and bank below supplier bills overdue or due in 7 days | Below 1.5× those bills | Cash and bills match Tally; ≤ 10% of supplier bills lack a due date |
| Margin (90 days) | Down more than 1.5 points, or zero or negative | Down more than 0.5 points | G3, G4, a comparison |
| Collections | Debtor days up more than 30%, or over 50% of receivables overdue | Up more than 15%, or over 25% overdue | G1, a comparison |
| Stock | Stock days up more than 40%, or over 25% of stock value unsold for 90 days | Up more than 20%, or over 10% unsold | G3, G4, a comparison |

- The PRD supplies the change limits for margin, collections and stock. The cash, overdue-share and unsold-share limits are mine. [Uncertain] They are round numbers, not fitted to Nexa.
- **Nexa would score 70, "Fair":** cash Act now, margin Healthy, collections Watch (up 29%, 36% overdue), stock Healthy.
- Margin has no level test, so a steady but thin margin rates Healthy. The screen must say "steady", not "good".

## Recommendations (approving accepts them)
1. **Cash compares money held with supplier bills due,** as above. It is labelled "from your books", because unused overdraft limits and expected receipts are not counted.
2. **Sector ranges are shown but never change a rating in R1.** This changes PRD §8.3. Debtor-days ranges are converted to our basis or not shown.
3. **Any vital at Act now caps the headline at "Fair".** The number does not change.
4. **The score needs at least 3 usable vitals.** With fewer, the vitals still show, with "Score needs one more check" and what to fix. **This narrows your 19 Dec decision that every pilot business sees a score.** If the stock check fails, margin and stock both go, so that business gets no score.
5. **"Change vs last month" appears only when both months use the same vitals and rule version.** Otherwise the change comes from the data, not the business.
6. **Business type is one question: distribution, retail or both.** "Both" shows no sector range. Nexa sells to companies, schools and resellers, so neither range clearly fits it. State is dropped until liquor needs it.
7. **The accountant certifies the rating rules together with the 35 definitions,** in one sitting. Until then, only the sample business shows a score.
8. **Split the work.** **05a:** rules, calculation, stored ratings, sector ranges. **05b:** Today section, drill-down, feedback, business type question. Each fits the 2-week limit. [Uncertain]
9. **The fix button and "expected" status move to step 6,** because the actions they link to do not exist yet.

## Success metrics (each becomes an acceptance criterion)
1. **Correct:** for a test company on each side of every limit, the rating equals a hand-worked answer.
2. **Honest headline:** no business with a vital at Act now is shown as "Healthy", and no score appears with fewer than 3 vitals.
3. **Gated:** a failed check, stale data or an uncertified rule gives no rating, no points and a plain reason.
4. **Traceable:** every stored rating can be recalculated from its rule version and inputs.
5. **Sourced:** every sector range shows low, high, source, year and confidence. None appears for "both".
6. **Feedback:** one answer per person, vital and rule version, changeable, visible only within that business.
7. **Private and accessible:** members see only their own business; status is never shown by colour alone.

The product target, 70% of ratings marked "feels right", **cannot be measured in R1** with one or two businesses. It is also biased: an owner is unlikely to dispute a wrong "Healthy". So answers are reported separately for each rating, and an accountant rates each real business without seeing ours.

## Before the spec is final
- **Count how many real companies pass the checks.** Step 2 found a credit period on only about 6% of bill entries across the source. If that holds, cash and collections would be "Not enough data" for most businesses, and no score would show. [Likely] Once this weekend's sync is done, I will prepare a read-only script that returns counts only, for Raja to run.
- **Include last year's entries in the sync where the same Tally company holds them.** That gives a real year-on-year comparison and removes most of fault 4. Companies split by year stay on the 3-month comparison, because R1 links one Tally company per business.

## Dependencies and constraints
- The spec can start after approval. Building 05a needs step 4a's calculations live and its database lock released.
- 05b shares the Today screen with step 6, so 05b goes first.
- The repository is public: Nexa figures only, and no copied PRD text.

## Out of scope
Action cards and rupee impact (06); cash forecast, safety level and what-ifs (R3); liquor and edible-oil ranges; peer benchmarks and company-filing data; owner-set limits; notifications; AI explanations.

## Risks
- **Blank score on real businesses.** This is the largest risk; the count above measures it before we build.
- **The score upsets owners.** The reason, the rule and the feedback question sit next to every rating.
- **Seasonal swings look like trouble.** After Diwali, a 3-month comparison can flag a normal dip. The screen always names the comparison used.
- **Limits are unproven.** Nexa cannot calibrate them because its data is generated. They are versioned, so a change never rewrites past ratings.

## Roadmap proposal (edited on main only, after approval)
Replace row 05 with 05a `health-rules` (depends on 04a) and 05b `health-screens` (depends on 05a). Step 6 depends on 05b.
