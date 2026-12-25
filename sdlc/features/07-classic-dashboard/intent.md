# Intent: Classic dashboard (07)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-25, decision card: "Approve as recommended") · Date: 2026-12-25
Roadmap item: 07-classic-dashboard · Release: R1 · Moves product metric: Trust

## Problem
Today will open on a health score and actions, not on the numbers owners know from Tally. An owner who cannot find this month's sales, or what customers owe, has no quick way to check the advice against their books. They go back to Tally or stop trusting the app.

This screen is for checking. It gives no advice, so it should be small and exactly right.

## Proposed outcome
From the ☰ menu, the owner opens one screen of standard figures, each with its date and a comparison, and returns to Today in one tap.

| Part | What it shows | Nexa on dev, 24 Dec |
|---|---|---|
| This month so far | Sales, purchases, gross profit and margin | ₹42.4L, ₹31.6L, ₹3.8L (9.0%) |
| Money this month | Received, paid | ₹35.7L, ₹26.3L |
| Balances | Cash and bank, receivables, payables | ₹47.7L, ₹1.20Cr, ₹87.6L |
| Monthly sales | Last 6 months, with the current month marked "so far" | July ₹41.6L, October ₹49.6L (highest), November ₹43.4L |
| Receivables ageing | Not yet due, 1–30, 31–60, 61–90 and over 90 days overdue, no due date | ₹74.4L not yet due, ₹43.7L overdue |
| Payables due | Overdue, due in 7 days, no due date | ₹47.1L, ₹7.9L, ₹0 |

These come from a read-only check of step 4's stored results on 25 Dec. The ageing groups add up exactly to open customer bills (₹1.18Cr), and the overdue groups to overdue receivables. The figures have not been compared with Tally's own reports.

## What is already there, and what is missing
- **Every figure above is already calculated.** No new formula is needed, so the accountant has nothing extra to certify.
- **The app cannot read two of them yet:** the past months' sales and the ageing groups. Step 4 stores both but gives the app only today's headline figures. One new read-only database function fixes this.

## Recommendations (approving accepts them)
1. **Move All tasks to step 6.** The roadmap puts it here, but it lists step 6's actions and follow-ups, so it cannot be built or tested before they exist. The step 6 thread agrees. Step 6 also keeps All insights.
2. **Add money received and money paid.** PRD FR-170 leaves them out, but your 19 Dec decision (C6) moved four figures here from Home: sales, purchases, receipts and payments.
3. **Do not project the current month,** as the prototype does. Scaling Nexa's 24 days to 31 gives ₹54.7L, more than any month this year. That is a guess drawn like a fact. The bar shows sales so far.
4. **Keep "not yet due" apart from overdue.** The prototype starts at "0–30 days", which mixes the two. For Nexa, 63% of open customer bills are not due yet.
5. **Hide the payables split when too many supplier bills have no due date,** using the health score's two 10% limits (bills with no due date, and suppliers whose bills are not tracked). Otherwise a business that never enters due dates would see "Overdue ₹0". Total payables still shows.
6. **Say what the tables leave out.** Nexa's payables rows cover ₹55.0L of ₹87.6L; the rest is due later or not matched to a bill. Its receivables are ₹1.8L more than its open bills. One line under each table explains the gap in words. A "due later" row would need a new certified figure, so it waits.
7. **No good or bad colours.** Higher purchases or payables can be either. Changes read "up 13% on the average of the last 3 months to this day".

## Success metrics (each becomes an acceptance criterion)
1. **Same figures:** every number equals step 4's stored result for that business and date, and the same figure never differs between this screen and Today.
2. **Hidden when untrusted:** a figure that fails its check, is too old or is not certified shows a plain reason and no number, while the others still show. Past months and ageing groups follow the same rule as their headline figure.
3. **Dated:** the screen shows the Tally date, and every comparison names what it compares with.
4. **Quick:** one tap from the menu, and one tap or Android back to Today. The new database read meets the existing 50 ms limit.
5. **Private:** owners and accountants see only their own business; sales staff see nothing.
6. **Accessible:** the chart can also be read as text, and no meaning depends on colour alone.

"Trust" itself is not measured here. The PRD's "Classic dashboard share" needs usage tracking, which R1 does not have. With one or two pilot businesses, asking the owners is enough.

## Dependencies and order
- **Database part:** needs the schema lock for one small migration, after the health score's (05a) and in an order agreed with step 6.
- **Screen part:** goes after the health score screens (05b), because both change Today. It adds the menu entry and the first screen beyond Today; step 6 and the Data connection screen then add theirs.
- **Rupee format** (₹44.5L, ₹3.71Cr) is one shared helper, written by whichever step merges first, most likely 05b.
- **Size:** two pull requests, well within the 2-week limit. [Likely]

## Out of scope
All tasks and All insights (06); period selector (P1); cash forecast (R3); customer, supplier and item lists; tapping a figure to see its Tally entries; stock figures; export; usage tracking; any change to step 4's formulas.

## Risks
- **Blank for a real business until the accountant certifies the definitions.** Only the sample company shows figures before then.
- **Ageing and the payables split may be hidden for many real businesses.** Step 2 found a credit period on only about 6% of bill entries across the source. [Likely] The screen will say what to fix in Tally. The company count planned for step 5 will show how common this is.
- **Owners may compare with a different Tally report,** for example sales including GST. Each label says what is included.

## Roadmap proposal (edited on main only, after approval)
Row 07: "Classic dashboard (FR-170)", depends on 04a and 05b. Row 06: add All tasks (FR-172).
