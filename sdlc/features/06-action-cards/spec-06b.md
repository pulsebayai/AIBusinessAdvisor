# Spec: Action card screens (06b)
Intent: ./intent.md (approved 2026-12-25) · Status: approved under a standing approval (Raja, 2026-12-25: "please approve all your default recommendations", "don't wait for me"); Raja has not reviewed this text, and D1 to D5 are reported to Raja · Updated: 2026-12-25
Scope: up to three cards on Today, "Why?" with the Tally entries, done, dismiss and undo. Built on 06a's four functions. No migration and no database lock.

## Changes from the approved intent (for Raja)
- **D1 Cards come first on Today, above Business health.** 05b planned them below. Its section fills a phone screen, so an owner would have to scroll to find what to do. Principle 2 says Home opens on what to do today. Without a card, Business health stays on top.
- **D2 The day strip shows the week but does not filter.** With at most three cards, hiding one behind a tap costs more than it gives.
- **D3 The largest names are on the card.** "Largest: A ₹18.2L, B ₹17.1L" is what the owner acts on. It is also in "Why?".
- **D4 The link from a vital to its card is a line of text on the tile** ("On your list, due Wed"). The cards are on the same page. The button comes with 05b's vital page.
- **D5 "Figure looks wrong" reaches us through Sentry,** with the card type only: no business, name or amount. Whoever checks it then reads the database. [Uncertain] Sentry must be set to email on this event; that is one setting for Raja.

## What only you can judge
**The card says who to chase but gives no phone number.** [Certain] Tally's numbers are not copied. Whether owners still act on it is the main question for the pilot.

## Acceptance criteria
- **AC-1 Cards** Given open actions, then Today shows each with title, rupee amount, what kind of money it is, one comparison, the largest names, due day and "Figures to {date}", in 06a's order.
- **AC-2 Nothing to show** Given sales staff, a business without certified rules, or a failed request, then Today looks as it does without cards. A failure never blocks the rest of Today.
- **AC-3 No cards** Given the health section is shown, the answer arrived and no action is open or answered this week, then one line: "No action this week from the figures we could check." Never "all is well".
- **AC-4 Hidden** Given a card's figure is hidden, then the card keeps its title and due day, shows no amount, comparison or name, and says why. "Why?" and "Done" are not offered.
- **AC-5 Estimates** Monthly amounts read "about ₹X a month" with "Estimate". Money to pay is never called a gain. Amounts of different kinds are never added together. On an estimate card the "Largest" line gives names without amounts; on every card only names that add to the amount are listed.
- **AC-6 Overdue** An overdue card says so in words with its due day, and "On your list since {date}" from the second week (overdue cards only). Its vital's tile then says "On your list, overdue".
- **AC-7 Done** One tap. The card shrinks to "Marked done. We will check Tally until {date}." with Undo. No rating changes.
- **AC-8 Dismiss** Three reasons, none chosen beforehand, and Cancel. Each reason has its own text afterwards, saying when the card can return.
- **AC-9 Undo** Offered until the week ends. Too late: "It is too late to undo. The card returns by itself if the problem remains."
- **AC-10 Failed tap** Nothing changes on screen until the server has answered. A busy answer (`55P03`) is tried twice more, one second apart. Then "We couldn't save that. Try again." and the choice stays open. If the action changed elsewhere (`AIB62`), the cards reload.
- **AC-11 Role** The accountant sees the cards and "Why?" but no Done, Dismiss or Undo.
- **AC-12 Why** The rows add up to the card's amount to the paisa; the last row names what is not listed. If they do not add up (data changed between two answers), the app asks once more, then shows "These figures are being updated".
- **AC-13 Entries** Each row opens its bills or entries: date, voucher type and number, bill, due date, amount. An entry without a voucher reads "Opening balance", one without a number "No number in Tally". 50 at a time.
- **AC-14 Cleared** A card that closed in the last 7 days shows one line: after Done, "Confirmed by Tally"; otherwise "No longer needed". No amount is claimed as recovered.
- **AC-15 Every code has a text** Each rule, status, reason and close reason that 06a can return. An unknown one gives a safe general text, never a blank or a code.
- **AC-16 Refresh** The cards refresh with Today. Kept figures are dropped 10 minutes after the last good answer.
- **AC-17 Accessibility** State never by colour alone; a full spoken label for each card; focus moves to the result after a tap and to the title of the page; no sideways scroll at 320 px and 200% text; axe finds nothing serious.
- **AC-18 Private** No name, amount or id in logs, addresses or error reports. Click and touch trails are never attached to an error report, because they quote the text of what was tapped. The page address holds only the card type.

## Today
1. Heading "To do this week" and a row Mon to Sat: today is marked, a day with a card due has a dot and, for screen readers, "Wed 30 Dec, 1 due". Holidays and Sunday are not listed as due days.
2. The open cards. Buttons: **Why?** · **Done** · **Dismiss**.
3. Cards answered or closed this week, one line each.
4. Held cards are not shown: "1 more is waiting for a place" appears under the cards (All tasks shows them from 06c, see plan-06c).

| Card | Title | Under the amount | Comparison |
|---|---|---|---|
| Supplier bills | Decide which supplier bills to pay first | "overdue to suppliers" · "₹7.9L more is due in 7 days" | "Your books show ₹47.7L in cash and bank." |
| Collections | Collect overdue customer bills | "owed to you past the due date" | "That is 37% of open customer bills." |
| Unsold stock | Decide what to do with stock that isn't selling | "of stock, at cost, had no sale in 90 days" | "That is 12% of your stock value." |
| Margin fall | Find out why your margin fell | "about … less profit a month · Estimate" | "9.2% now, 11.0% {comparison}." |
| Sales fall | Find out who is buying less | "about … less profit a month · Estimate" | "Sales over 90 days: ₹1.2Cr, against ₹1.4Cr {comparison}." |

{comparison} is "the same time last year" or "on average over your last 3 months". Bills and stock say "Added up from your Tally books" where the estimates say "Estimate".

| After | Text |
|---|---|
| Done | Marked done. We will check Tally until {date}. |
| Dismissed, already handled | Noted. We will check Tally until {date}. |
| Dismissed, not relevant | Hidden until {date}. |
| Dismissed, figure looks wrong | Thank you. We will check this figure. The card stays away until then. |

Hidden reasons use the health section's texts for the same causes.

## Why page (`/action/supplier-bills`, `overdue-collections`, `unsold-stock`, `margin-fall`, `sales-fall`)
Header with back to Today and the freshness line, then: title and amount; Done and Dismiss; "What makes up this amount", the rows, largest first, each with its share; entries under a row; "How this is worked out", closed, with the rule in the accountant's words.
- A margin or sales row can be negative (an item that improved): it reads "+", and the page says some items improved.
- States: loading · error with Try again · hidden (the reason only) · no such card: back to Today. The same holds for a page opened by its address.

## Interfaces
06a's `actions`, `action_why`, `action_entries` and `tap_action`, unchanged. New: `packages/shared/src/actions.ts` (turns answers into cards, checks sums), `apps/mobile/src/features/actions/`, one route, one block in `TodayScreen`, one optional line in `VitalTile`, one admin query `scripts/admin/figure-checks.sql` (which figures wait for a check; read-only).

## Test strategy
| AC | Test |
|---|---|
| 1, 3–6, 12–15 | Jest `packages/shared/src/actions.test.ts`; codes read from the merged migration |
| 1–4, 7–11, 14, 16 | Jest screen tests |
| 12, 13 | Jest page tests: `features/actions/ActionScreen.test.tsx` (with `useWhy`, `useEntries`), `packages/shared/src/actionsWhy.test.ts` (`toWhy`, `toEntries`); `tests/scripts/figure-checks.test.ts` and pgTAP `09_figure_checks_test.sql` for the admin query |
| 1, 7, 8, 9, 12, 13, 17, 18 | Playwright `e2e/actions.spec.ts` (stubbed answers in PR-C), `e2e/action-why.spec.ts` (the page, stubbed; one real done, undo and dismiss on the local database, `@local-only`) and `e2e/a11y-actions.spec.ts`; TalkBack by hand |

## Risks
- **Clash on Today with 05b.** The cards are one component. 05b's next part changes `VitalTile`; whoever merges second updates.
- **"Done" may be read as solved.** The text says Tally will be checked, and the card returns if nothing changed.
- **The sample company shows two cards,** so three cards, an overdue card and the estimates are tested with made-up data.

## Out of scope
All insights and All tasks (06c); assigning, snooze and notifications (R2); calls and messages (R3); Hindi.
