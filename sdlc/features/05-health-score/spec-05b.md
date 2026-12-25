# Spec: Health score screens (05b)
Intent: ./intent.md (approved 2026-12-25) · Status: approved under a standing approval (Raja, 2026-12-25: "please approve all your default recommendations", "don't wait for me"); Raja has not reviewed this text, and D1 to D4 are reported to Raja · Updated: 2026-12-25
Scope: the health section on Today, a page for each vital, "Does this rating feel right?", and the business type. Built on 05a (live on dev), 4b's shared page parts and 7's rupee format.

## Changes from the approved intent (for Raja)
- **D1 Business type is a line on the vital page, not a question the owner must answer.** Set-up already stores a type for every business, and it only chooses which sector range is shown. So the range says "Compared with distributors" and the owner can change it there. This removes a step at first sign-in.
- **D2 Feedback is kept for each rating, not only for each vital.** If Collections moves from Watch to Act now, the owner is asked again, because the earlier answer was about a different rating. Without this, answers for different ratings cannot be reported separately, as you asked.
- **D3 No "Going well" line.** The PRD has one. The Healthy tiles already say it, and praise beside an unproven rule is a claim we cannot support.
- **D4 The Today section is built first, without the database lock.** It needs only what is already live. The vital page needs one small migration, and three other steps are ahead of it in the lock order.

## What only you can judge
**A real business sees none of this until the accountant certifies the rules.** [Certain] Until then its Today page stays as it is now. The screens can be finished and tested on the sample company, but R1's exit test needs that certificate, and for most real companies also the opening-bills work (03c). [Likely]

## Acceptance criteria
- **AC-1 Section** Given at least one vital is rated, then Today shows the score or why there is none, and all four vitals in a fixed order, each with its rating in words, an icon, the figure and a one-line reason.
- **AC-2 Nothing to show** Given no vital is rated, or the reader is sales staff, or the request fails, then Today looks exactly as it does now. A failure never blocks the rest of Today.
- **AC-3 Adds up** The points shown for the vitals add up to the score by the rule on screen. If they do not (the data changed between two answers), the app asks once more, then shows the vitals without a score.
- **AC-4 No score** Given fewer than 3 vitals are rated, then "No score yet" says how many are rated and that 3 are needed.
- **AC-5 Held at Fair** Given the score is 75 or more and a vital is at Act now, then the section says it is held at Fair and names that vital.
- **AC-6 Last month** The change is shown with its date only when 05a gives a previous score.
- **AC-7 Reasons** Every test, status and reason that 05a can return has its own text. An unknown one gives "Not enough data yet", never a blank or a code.
- **AC-8 Honest words** A steady margin says "Steady", never "Good". Without a comparison, the text says so. Cash says "from your books". While the rules are only provisional, the section says "Rules awaiting an accountant's review".
- **AC-9 Vital page** It shows the figure, the reason, points out of 25, the rule in words, the history, the sector range with source, period, confidence and note, and the date of the figures.
- **AC-10 Hidden means hidden** Given a vital is not rated, then its page shows the reason only: no figure, history, range or feedback question. This also holds for a page opened by its address.
- **AC-11 History** One value for each month-end kept, up to 13, plus today. Months without a value are left out, not drawn as zero. Fewer than 2 values: no chart.
- **AC-12 Range** Shown as information, with "does not change your rating". None for a business that does both, or for cash, and the page says why.
- **AC-13 Feedback** Three answers: Yes, Too harsh, Too soft. One per person, vital, rule version and rating; it can be changed. If the rating changed meanwhile, nothing is stored and the page loads the new rating.
- **AC-14 Business type** Only the owner can change it. No rating changes. The range changes at once.
- **AC-15 Isolation** Owner and accountant, own business only. Others get nothing from the read, and `42501` from the two writes. API roles have no privilege on the table. Consent withdrawal removes the answers.
- **AC-16 Refresh** The section refreshes with Today: every 5 minutes and on return to the app. Kept figures are dropped 10 minutes after the last good answer.
- **AC-17 Accessibility** Rating never by colour alone; tiles are buttons with a full spoken label (on the web the label is the tile's visible words in order, so voice control matches); the three answers are one tab stop with arrow keys between them; focus goes to the page title; no sideways scroll at 320 px and 200% text; axe finds nothing serious.
- **AC-18 Speed** `health_detail` < 50 ms server-side p95 at Nexa ×20.
- **AC-19 Private** No figure or rating in logs, addresses or error reports. The page address holds only the vital's name.

## Today section
Above everything else on Today; it replaces the "Your advice will appear here" box.
1. Eyebrow "Business health", then **"70 of 100"** and the band: Healthy, Fair or Needs attention. A plain bar shows the score; no ring.
2. One line, the first that applies: "Held at Fair because Cash needs action now." · "Up 5 since 30 Nov." · nothing.
3. Four tiles, two per row (one per row at large text): name, rating chip, figure, reason.
4. "How this is worked out" opens the points table: each vital, its rating, its points, the total, and "Vitals that cannot be rated are left out."

| Vital | Figure | Act now | Watch | Healthy |
|---|---|---|---|---|
| Cash | ₹47.7L | "Your books show ₹47.7L. Supplier bills overdue or due in 7 days come to ₹53.7L after unmatched payments." · "Your books show no money in cash and bank." | "Less than 1.5 times the ₹X of supplier bills overdue or due in 7 days." | "More than enough for supplier bills due in 7 days." |
| Margin | 9.2% | "Down 1.8 points on {comparison}." · "You sold at or below cost over 90 days." | "Down 0.8 points on {comparison}." | "Steady on {comparison}." · "Up 0.8 points on {comparison}." |
| Collections | 65 days | "55% of open customer bills are overdue." · "Customers take 35% longer to pay than {comparison}." | same words | "Customers pay about as fast as {comparison}." |
| Stock | 72 days | "30% of stock value had no sale in 90 days." · "Stock lasts 45% longer than {comparison}." | same words | "Stock is moving about as fast as {comparison}." |

{comparison} is "the same time last year" or "your last 3 months". Without one: "No earlier period to compare with yet."
"Steady" covers a change within 0.5 points. For Collections and Stock, a fall of more than 15% or 20% reads "faster than".

**Not rated**
| Cause | Text |
|---|---|
| Figures being checked | Being checked against Tally |
| Tally not synced for 48 h | Waiting for Tally to sync again |
| New figures being worked out | Updating. This takes about a minute |
| Cash sales only | Cash sales only. Left out of the score |
| No comparison (margin) | Needs more months in your books to compare |
| Supplier due dates | Too many supplier bills have no due date in Tally |
| Suppliers without bills | Some supplier accounts do not track bills in Tally |
| Customer bills | Too many customer bills have no due date or are not matched in Tally |
| Item cost or stock | Some stock items have no usable cost in Tally |
| Anything else | Not enough data yet |

When 4b's Data connection page exists, these texts link to it.

## Vital page (`/health/cash`, `margin`, `collections`, `stock`)
Header with back to Today and the freshness line, then:
1. **Rating:** chip, figure, reason, "15 of 25 points", and "Figures to 24 Dec 2026, from your Tally books".
2. **What would change it:** the limits as one line each, with where the business stands. For example, "Watch: more than 25% overdue. You: 37%." Cash and margin start with their zero line: "Act now: zero or below. You: ₹47.7L." · "Act now: 0% or below. You: 9.2%." (margin also without a comparison). Other wording: "Act now: less than ₹53.7L, the supplier bills overdue or due in 7 days after unmatched payments. You: ₹47.7L." · "Act now: debtor days up more than 30%. You: up 8%." · "stock days up more than 40%". A figure that still reads as its limit at one more decimal is "just over 25%" or "just under 25%"; a share with a total of 0 reads 0%.
3. **Your history:** the same bars as the Classic dashboard, each with its value.
4. **Sector range:** "Distributors: 38 to 53 days", source, period, "Likely", the note, and "For information. It does not change your rating." Below it: "Compared with distributors. Change" (owner only); after a change, "Changed." (announced politely).
5. **"Does this rating feel right?"** Yes · Too harsh · Too soft. After an answer: "Thanks. You can change your answer."
6. "Full rule", closed: the text the accountant reviews.

Cash adds: "Not counted: unused overdraft, salaries, taxes and money you expect from customers."
**States:** loading "Loading this rating" · error "We couldn't load this rating. Try again." · not rated: the reason only · no access: back to Today. A failed answer keeps the choice open: "We couldn't save that. Try again." A saved type whose page did not load again: "Saved. We couldn't load the page again. Try again." After "This rating has just changed", the answers wait for the new rating; if it does not load: "We couldn't load this rating. Try again."

## Data model and interfaces
Exact SQL: [design/m3-health_screens.sql](design/m3-health_screens.sql), rollback beside it. One table and three functions; no existing object changes.

| Object | Purpose |
|---|---|
| `health_feedback` | The answers, with the rating judged and the date of its figures |
| `health_detail(business, vital)` | Everything the page needs in one read, so its parts cannot disagree |
| `save_health_feedback(business, vital, rating, answer)` | Stores or changes an answer; `AIB71` if the rating has changed |
| `set_business_type(business, type)` | Owner only |

The Today section uses 05a's `health_vitals` and `health_score` as they are.
App: `packages/shared/src/health.ts` (turns answers into tiles and texts, checks that points add up), `apps/mobile/src/features/health/`, one route, and one line in `TodayScreen`.

**Reading the feedback:** a counts-only admin query, by vital and rating. No screen. Answers are few and biased in R1, so no percentage is shown as a result.

## Scratch test (2026-12-25)
On Postgres 16 with all merged migrations and 05a's test business: the page read, a changed answer, a refused answer after a rating change, an unknown answer, a non-member, a type change and a consent withdrawal behaved as specified. The rollback leaves the schema identical. [Certain] **Not tested:** Postgres 17, speed at volume.

## Existing code and tests affected
- `TodayScreen` gains the section. Everything else on Today stays.
- `TodayChecks.test.tsx` lists Today's requests exactly; it gains this step's two. Other tests on exact lists gain this step's names in the same way, under Raja's approval of 25 Dec.
- 06b places its cards below this section. 4b adds its link.

## Test strategy
| AC | Test |
|---|---|
| 3–8, 11 | Jest `packages/shared/src/health.test.ts`; every code read from the merged migrations |
| 3, 8 | Jest `tests/scripts/health-method.test.ts`: the method numbers the app uses (`HEALTH_METHOD`) and the copy's points rule and "1.5 times" equal `packages/metrics/r1-health.yaml` and its published version |
| 1, 2, 9, 10, 12–14, 16 | Jest screen tests |
| 10, 13–15 | pgTAP `supabase/tests/11_health_screens_test.sql`; 18 in `11_health_screens_perf_test.sql` |
| 1, 9, 17, 19 | Playwright `e2e/health.spec.ts` and `e2e/a11y-health.spec.ts`; TalkBack by hand |

## Proposed architecture changes (when 05b holds the lock)
Entity and function names; `health_detail` may read `metric_snapshot` history only while the vital is rated.

## Risks
- **Owners read "Healthy" as "good".** The texts say steady, and the vital page shows the sector range beside it.
- **History can disagree with last month's view.** A back-dated Tally entry changes past values. The date line covers it.
- **Clash on Today with 4b and 06b.** The section is one component and one line; whoever merges second updates.
- **The sample company cannot tell us whether ratings feel right,** because its data is generated.

## Out of scope
Links from a vital to its action (06b); "expected" ratings; a feedback report; sharing the score; Hindi.
