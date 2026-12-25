# Spec: Action card rules (06a)
Intent: ./intent.md (approved 2026-12-25) · Status: approved (Raja, 2026-12-25, standing approval: "please approve all your default recommendations", "don't wait for me") · Updated: 2026-12-25
Scope: 06a only: the card rules, the weekly plan, the stored actions, "Why?" and the owner's taps, as database functions. **06a adds no screen.** Today cards are 06b; All insights and All tasks are 06c.
Built on 04a (merged) and 05a's approved design. If 05a changes `metrics.vital_answer` before it merges, only `metrics.action_answer` changes here.

## Changes from the approved intent (for Raja)
- **C1 The 1% minimum applies only to bills and stock, not to the two monthly estimates.** This corrects an error in the approved scope. For Nexa 1% of 90-day sales is ₹1.4L, but a 1.5-point margin fall is worth ₹0.7L a month, so an Act now margin would never have shown a card. [Certain, arithmetic] The margin and sales limits already keep small changes out.
- **C2 A margin at zero or below gets a card without a comparison.** The amount is then the monthly loss, counted from zero or from the comparison if that is higher. Step 5 rates that case Act now. A margin of exactly zero with no higher comparison has no amount, so it has no card.
- **C3 A card held back is stored too,** with the day its problem began. All insights (06c) can show it, and its age is right when it reaches Today.
- **C4 "Undo" works until the end of the same week.** After that the card returns by itself.
- **C5 A card that closes and comes back within 14 days is the same card.** Otherwise a rating moving around its limit would create a new action each time.
- **C6 A "Figure looks wrong" card stays away until someone records that it was checked.** In R1 that is a function run by hand. The alert that one was tapped comes with the screen in 06b.
- **C7 Taps from another state** (settled in PR-B): "undo" on a card that is not answered changes nothing; "done" or "dismiss" on an answered card is refused (`AIB62`), so changing a reason means undo first; "undo" on a closed card is refused (`AIB61`). A rules version without a holiday list is refused.
- **C8 Ties** keep the order of the rules table below.

## Acceptance criteria
- **AC-1 Rules** For each rule there is a case on each side of its limit, and the state and amount equal the tester's hand-worked answer. Exactly on the minimum amount shows a card; exactly 10% below in sales does not.
- **AC-2 Agrees with the rating** Given a vital is Healthy or not applicable, then its rule never fires.
- **AC-3 Supplier bills** The amount is overdue bills only. Bills due in 7 days are a separate value. The minimum and the order use both together, so a card can show no overdue amount and only bills due soon.
- **AC-4 Stock** Items sold in the last 90 days are never in the amount, however old their purchase.
- **AC-5 Order** Act now ranks before Watch, then amount × confidence weight. The order is the same on every run.
- **AC-6 Hidden** Given any figure or rating a rule needs is hidden, then at the next read the card has no amount, rating or figures, gives the reason, and "Why?" and entries return nothing. The action itself is not closed.
- **AC-7 Certification** An uncertified method shows no amounts. A provisional one works only for a sample business. Revoking takes effect at the next read.
- **AC-8 Weekly limit** Never more than 3 distinct actions hold a place in one Monday–Saturday week. Finishing or dismissing one frees no place before the next week.
- **AC-9 Due days** The first is due that day, the next 2 and 4 days later. No two are newly due on one day. None is due on a Sunday, 26 January, 15 August or 2 October. If the week has no free working day left, the card waits.
- **AC-10 Next week** On the first working day with readable figures, places are chosen again in rank order. An open action keeps its due day, so an overdue one stays overdue. One that loses its place is held.
- **AC-11 Stable** New figures update an open action and never create a second for the same rule. A second pass on the same run and day writes nothing, also while some figures are hidden.
- **AC-12 Closing** Given a rule stops firing with readable figures, then its action closes: `confirmed` if it was marked done, otherwise `cleared`.
- **AC-13 Done** A done or already-handled action returns after 14 days if its rule still fires, with the amount at the time it was marked. Not relevant: 30 days. Wrong figure: only after a check says the figure was right. This also holds when the card closes and its problem comes back meanwhile.
- **AC-14 Taps** Only the owner can tap. A repeated tap changes nothing. An unknown tap or reason is refused. Someone else's action and a missing one give the same error.
- **AC-15 "Why?" adds up** The rows, plus one "other" row where needed, sum to the card's amount to the paisa. For bills and stock there is no remainder.
- **AC-16 Entries** The entries of a bill row sum to that row, for suppliers to its overdue and due-soon amounts together. Every entry has the Tally voucher behind it, where Tally holds one.
- **AC-17 Trace** Each as-of date stores the figures, their versions and the method version. Judging again from the stored figures gives the stored amount.
- **AC-18 Isolation** Owner and accountant read their own business only. Sales staff, non-members and `anon` get no rows or `42501`. API roles have no privilege on the seven new tables or the internal functions.
- **AC-19 Consent** Given consent is withdrawn, then nothing is readable at the next read, and step 3's purge removes the actions, their history and figures. Other businesses keep theirs.
- **AC-20 History** Every find, showing, hold, tap and closing is one event with its day. A find, a showing, "done" and "dismissed" also carry the amount, and a showing its due day, so "done by due day" and "looks wrong ÷ shown" can be counted.
- **AC-21 Definitions** Given the rules file changes without a new version, then the unit tests fail. The seeded method equals the file.
- **AC-22 Speed** `actions` < 100 ms server-side p95. One business is planned in ≤ 10 s at Nexa ×20, and within 2 minutes of 04a's run on dev.
- **AC-23 Failure** Given one business's plan fails, then the others are planned, its own actions are unchanged, and the log holds the SQLSTATE only.
- **AC-24 Hosted, nightly on dev** Nexa's latest 04a run is planned, and judging its stored figures gives the same answer. Counts only in logs.

## Rules (method version 1)
The reviewed text is [design/r1-actions.yaml](design/r1-actions.yaml). Figures are 04a's; ratings are 05a's.
| Rule | Fires when | Amount | Kind |
|---|---|---|---|
| `supplier_bills` | cash Watch or Act now | `payables_overdue`; beside it `payables_due_7d` | to pay |
| `overdue_collections` | collections Watch or Act now | `overdue_receivables` | to collect |
| `unsold_stock` | stock Watch or Act now | `stock_unsold_90d` | in stock |
| `margin_fall` | margin Watch or Act now | (comparison − margin) ÷ 100 × `net_sales_90d` ÷ 3 | profit a month |
| `sales_fall` | `net_sales_90d` more than 10% below its comparison, margin above 0 | (comparison − sales) ÷ 3 × margin ÷ 100 | profit a month |

The kind "to collect" replaces the PRD's "cash to free". The amount is what is owed, not what will arrive.

## Data model and interfaces
Exact SQL: [design/m1-action_rules.sql](design/m1-action_rules.sql), rollback [design/m1-action_rules.down.sql](design/m1-action_rules.down.sql).

| Object | Purpose |
|---|---|
| `action_method`, `action_certification` | Versioned rules, and who approved them |
| `action`, `action_event` | One row per problem while it lasts; everything that happened to it |
| `action_record`, `action_driver` | Figures per as-of date (400 days); who or what makes up the amount, current run only |
| `action_plan_state` | What was last planned, so an idle minute writes nothing |
| `judge_actions` | The rules, as a pure function |
| `action_answer`, `calc_drivers`, `plan_actions` | Internal |
| `actions`, `action_why`, `action_entries`, `tap_action` | Called by the app |
| `record_figure_check` | Run by hand after a wrong-figure tap is investigated |
| `run_actions` | pg_cron `aiba-action-plan`, every minute |

- **Amounts are worked out at each read,** so a figure that stops being trusted takes its card's amount with it at once. The stored record is for tracing.
- **Due days use today's date in India; figures use Tally's date.** An action does not become overdue late because a sync was late.
- **Names are never stored.** They are read from step 3's records when "Why?" is opened.
- **M2** seeds the method and one provisional certification, generated from `packages/metrics/r1-actions.yaml` with the same version lock as 04a and 05a.

**Margin "Why?".** An item's part is (its sales − its cost) ÷ all sales, now and in the windows compared with; its cost is opening stock + purchases − closing stock. The parts add up to the whole margin except for amounts not tied to an item, such as freight, which form the "other" row. No price, mix or volume split.

## Scratch test (2026-12-25)
Run on Postgres 16 with all merged migrations, 05a's design and 04a's company M. Ratings were forced by hand-set figures so that every rule fired. [Certain]
- All five rules, a three-week plan with a done, a returned, a held and a cleared action, a holiday and a Sunday behaved as specified. So did a card that closed and came back while the owner's answer still applied, and a second pass wrote nothing.
- Owner, accountant, sales staff and outsider access, repeated and wrong taps, a sync older than 48 hours, and withdrawn consent behaved as specified. The rollback leaves the schema identical.
- **Not tested:** Postgres 17, realistic volume, a real margin fall, and two taps at the same moment.

## Non-functional requirements
- **Security:** write access only through `tap_action`. `run_actions` runs as `metrics_job`.
- **Privacy:** no party or item names in stored actions, events or logs.
- **Accessibility:** no user interface in 06a.

## Existing code affected
New: 2 migrations and rollbacks, `r1-actions.yaml`, a generator, tests, regenerated types. No existing table or function changes. Three tests that list allowed names each gain this step's names (`aiba-action-plan` in `06_cdm_shape_test.sql`, `actions.hosted.ts` in `hosted-config.test.ts`, ten foreign keys in `07_metrics_access_test.sql`), under the standing approval Raja gave on 25 Dec; all stay as strict as before.

## Test strategy
| AC | Level · file |
|---|---|
| 1–5 | pgTAP `supabase/tests/09_action_rules_test.sql`, pure function, hand-worked answers |
| 8–13, 20 | pgTAP `09_action_plan_test.sql`, fixed dates |
| 6, 7, 14, 18, 19 | pgTAP `09_action_access_test.sql` |
| 15–17, 23 | pgTAP `09_action_why_test.sql` |
| 21 | Jest `tests/scripts/action-definitions.test.ts` |
| 22, 24 | `09_action_perf_test.sql` at Nexa ×20; `tests/hosted/actions.hosted.ts` (read-only) |

Prod smoke: unchanged.

## Proposed architecture changes (applied when 06a holds the lock)
Cards read ratings and figures only through `vital_answer` and `metric_answer`; the rules follow the same certification rule; a cron job every minute, `aiba-action-plan`; the owner's taps are the first writes the app makes to `metrics`, only through `tap_action`.

## Risks
- **Three stubborn problems can hold all three places for weeks.** A new one ranks above them only if it is more serious or larger. It is visible in All insights and in the health rating meanwhile.
- **A new Act now problem can wait until Monday** when all places are used. The limit of three is the scope's choice; the health rating shows it at once.
- **A rule hidden on Monday can miss the week.** If its figure becomes readable on Tuesday and three cards already hold places, it waits, for the same reason.
- **A tap can meet the planning job.** The job works for at most about 5 seconds plus one business, and a tap gives up after 3 seconds with an error the app retries (06b). Tested with a real wait in PR-B.
- **Limits are unproven.** The 1% and 10% have no source.

## Out of scope
As in intent.md, plus the watch items and good news (06c), whose limits get their own reviewed text.
