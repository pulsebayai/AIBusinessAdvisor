# Intent: Action cards (06)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-25, decision card: "Approve as recommended") · Date: 2026-12-25
Roadmap item: 06-action-cards · Release: R1 · Moves product metrics: Habit, Trust

## Problem
The app can now calculate trusted figures, but it does not tell the owner what to do with them. This step turns them into at most three actions a week, each with a rupee amount, a reason and a due day.

**Built exactly as the PRD describes, the cards would misdirect the owner.** I applied its rules to Nexa's figures at 24 Dec (read-only check of dev).

| Fault | On Nexa | Certainty |
|---|---|---|
| **1. The most urgent problem has no card.** Rules ADV-01 to 09 have none for supplier bills; the nearest needs the cash forecast (R3) | ₹47.1L of supplier bills overdue and ₹7.9L due within 7 days, against ₹47.7L of cash and bank. Step 5 rates cash Act now, with nothing to tap | Certain |
| **2. The stock rule counts stock that is selling.** It uses stock bought over 90 days ago | It would say "free ₹26.7L" from 19 items. 18 of them sold in the last 90 days. Unsold stock is ₹3.3L, one item | Certain |
| **3. Six of the nine rules have no rupee formula** (ADV-01 to 06), so they cannot be ranked | Supplier share is 73%, up from 58%. That is worth knowing, but it has no rupee value | Certain |
| **4. "Purchases growing faster than sales" can be a false alarm** | Purchases up 16%, sales up 7% (90 days), yet stock value is down 7% | Certain |
| **5. A one-off sum always outranks a monthly one** | ₹43.7L overdue would always sit above a 1.5-point margin fall, worth about ₹0.7L every month | Certain, arithmetic |
| **6. Nothing says what happens after "Done"** | Customer bills have been overdue at every month-end since May. A card marked done would return the next day, or never | Likely |

## Proposed outcome
1. Today shows up to three actions, each with a rupee amount, cause, due day, comparison, confidence and "as of" time.
2. "Why?" shows who or what makes up the amount, adding up to the headline, and the Tally entries behind it.
3. The owner marks an action done, or dismisses it with a reason. Tally then confirms whether the money moved.
4. All insights holds the watch items and good news. All tasks lists every action by day.

## Proposed cards
| Card | Appears when | Rupee amount | "Why?" lists |
|---|---|---|---|
| Supplier bills (new) | Cash vital is Watch or Act now, and bills are overdue or due in 7 days | Overdue, with due in 7 days shown separately. Labelled "to pay", never "to free" | Suppliers and bills |
| Overdue collections (ADV-07) | Collections vital is Watch or Act now, and bills are overdue | Overdue customer bills | Customers and bills |
| Unsold stock (ADV-08) | Stock vital is Watch or Act now, and stock is unsold | Stock with no sale in 90 days | Items |
| Margin fall (ADV-09) | Margin vital is Watch or Act now, and margin is down | Margin points lost × average monthly sales. "Estimate", per month | Items whose margin fell most |
| Sales fall (ADV-01) | 90-day sales down more than 10% [Uncertain limit] | Monthly sales lost × margin. "Estimate", per month | Customers who bought less |

A card for bills or stock also needs an amount of at least 1% of 90-day sales (₹1.4L for Nexa). [Uncertain] This is a starting value. The two monthly estimates have no minimum (corrected in spec C1).

**Nexa today would show two cards:** supplier bills (₹47.1L overdue, ₹7.9L due within 7 days), then collections (₹43.7L, of which two customers owe 81%). The ₹3.3L of unsold stock goes to All insights. Applying the same limits by hand to the month-ends from June to November gives 1, 0, 1, 1, 2 and 3 cards. [Likely]

## Recommendations (approving accepts them)
1. **Add the supplier bills card.** It says "decide who to pay first", never "pay everything": paying it all would leave Nexa with almost no cash.
2. **Cards follow the health ratings.** One set of limits means a card can never contradict the score. The cost: a healthy business will often see no cards, and small amounts stay in All insights.
3. **No rupee amount, no card.** Purchases growth, customer share, supplier share, unusual entries and expense rises become watch items. Purchases growth shows only when stock days have also risen.
4. **Rank Act now before Watch, then by rupees × confidence** (High 1.0, Medium 0.6). This changes the PRD's ranking and fixes fault 5.
5. **Confidence has a fixed rule.** Amounts added up from bills or stock are High. Estimates are Medium.
6. **At most three actions, new or continuing, a week, and at most one falls due per day.** Finishing one early does not bring in another until Monday. The first is due the day it appears, the next ones two and four days later. Sundays and the three national holidays are skipped. The owner cannot set other holidays in R1.
7. **"Done" means "waiting for Tally".** The card leaves Today for 14 days. If Tally shows the amount has gone, it closes as confirmed. If not, the same action returns, saying how long it has been open.
8. **Bring dismiss with a reason forward from R2.** Your Trust metric counts "Figure looks wrong" dismissals, so without this R1 cannot measure it. Assigning stays in R2; until then every action is the owner's.
9. **Do not show an "expected" better rating after Done** (PRD FR-122). It would raise the score on a tap, not on evidence. The rating shows "action done, waiting for Tally" instead.
10. **Leave the price, mix and volume split out of R1.** It needs its own calculation and accountant review. The margin card names the items instead.
11. **The accountant certifies the card rules** in the same sitting as the 35 definitions and the rating rules. Until then, only the sample business sees cards.
12. **Split the work in three.**
    - **06a:** rules, calculation and stored actions. No screen.
    - **06b:** Today cards, day strip, "Why?", Tally entries, done and dismiss, and the "fix" link on each vital.
    - **06c:** All insights (watch items, good news) and All tasks. This part can slip without holding up the cards.

## What R1 cards cannot do
**They say who to chase, but cannot call or message anyone.** Customer phone numbers are not copied from Tally, and WhatsApp reminders are planned for R3. The owner acts outside the app, then taps Done. This is the weakest point against the product's promise that owners can act on what they see. Notifications follow in R2.

## Success metrics (each becomes an acceptance criterion)
1. **Correct:** on a test company, each card's amount equals a hand-worked answer, and "Why?" adds up to it.
2. **Traceable:** every amount can be recalculated from its stored rule version and figures, and every listed entry exists in Tally's data.
3. **Hidden when unsure:** a failed check, stale data, withdrawn consent or an uncertified rule removes the card at the next read.
4. **Short:** never more than three advisor actions in a week, or more than one newly due on a day. None is due on a Sunday or national holiday.
5. **Stable:** a new sync updates an open action, and never creates a second one for the same problem.
6. **Honest:** estimates are labelled. One-off cash, monthly profit and money to pay are never added together.
7. **Measurable:** actions shown, done by due day and dismissed by reason are recorded.
8. **Private and accessible:** members see only their own business; status is never shown by colour alone.

The product targets (40% done by due day, under 1% "looks wrong") are recorded in R1, but one or two businesses are too few to judge them.

## Dependencies and constraints
- **06a** needs step 5's ratings on dev and its database lock released. **06b** follows step 5's screens, because both change Today. **06c** follows step 4b, which adds the menu.
- **Agreed with step 7:** step 6 owns the action records, All insights and All tasks. Step 7 is the classic dashboard only.
- **Real businesses with opening balances on bill-tracked accounts get no collections or supplier card** until step 3's opening bills fix is live. [Certain]
- The repository is public: Nexa figures only, and no copied PRD text.

## Out of scope
Notifications, snooze, assigning, Impact, Ask AI and AI-written text (R2); reminders, credit limits and cash forecast (R3); liquor and edible-oil rules; owner-set limits and holidays.

## Risks
- **The same card every week becomes noise.** By the same hand check, Nexa's collections card would have shown since October. It continues as one action with its age, but only pilot use will show whether that is enough.
- **Marking Done without acting.** The 14-day Tally check exposes it.
- **Limits are unproven.** Nexa's data is generated and cannot calibrate them. They are versioned, so a change never rewrites past actions.
- **Size.** This is the largest step in R1. Finishing all three parts by 31 December is possible only with same-day approvals and step 5 on time. [Uncertain]

## Roadmap proposal (edited on main only, after approval)
Replace row 06 with 06a `action-rules` (depends on 05a), 06b `action-screens` (depends on 06a, 05b) and 06c `insights-and-tasks` (depends on 06a, 04b). Row 07 becomes the classic dashboard only. Dismiss moves from R2 to 06b.
