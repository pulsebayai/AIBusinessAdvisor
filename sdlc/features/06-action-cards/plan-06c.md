# Spec and plan: All insights and All tasks (06c)
Intent: ./intent.md (approved 2026-12-25; decisions 2, 3, 11, 12; "06c") · Status: in use under Raja's standing approval of default recommendations (2026-12-25); the choices are reported to Raja and can be changed · Updated: 2026-12-25
Roadmap row 06c: depends on 06a (merged, live on dev) and 04b (menu, merged). Size: about 6 working days in 3 PRs. **Cut line:** All tasks ships first on its own. All insights can slip without holding anything else.

## Scope
- **All tasks** (PR-E, no migration): every action 06a's `metrics.actions` returns, grouped by day.
- **All insights** (PR-F database, PR-G screen): up to 5 watch items and 4 good-news items, judged in SQL from certified figures and ratings that already exist. Plus a short "On your list" block that reuses the cards.
- **Out:** filters, owners and follow-ups (FR-171/172; assigning is R2, and 06a has no follow-ups). Taps on an insight. History of past weeks. Credit limits and GSTR-2B (R3). Expense rises per ledger. "Accessory"-style item or category news (needs per-subject reads). Hindi.

## Decisions (defaults chosen under the standing approval; reason · cost)
1. **Insights are judged in the database by a versioned rules file the accountant reviews,** `packages/metrics/r1-insights.yaml`, certified like the cards. Provisional = sample business only. *Reason:* principles 1 and 4. Architecture places rules in SQL or Edge Functions, not in the app. *Cost:* a migration, so the schema lock (05b holds it). A real business sees no insights until the accountant certifies them.
2. **Good news uses the health method's own limits** (margin +0.5 points, debtor days −15%, stock days −20%), read from the current `health_method` like `classic_dashboard` does. Good news needs its vital to be rated Healthy. *Reason:* 05b's tile then says "Up 0.8 points" and "faster than" in exactly the same cases, so no contradiction is possible. *Cost:* modest improvements get no praise.
3. **No rupee promise and no new figure.** An item quotes certified figures with their comparison and "Figures to {date}" (principle 5). It never says "free", "save", "gain" or "worth". No record table: the inputs are `metric_snapshot` rows (versioned) plus the method version that `insights` returns. *Reason:* short. Nothing is computed beyond the stored figures. *Cost:* you cannot rebuild which items showed on a past day. Taps on insights are not measured.
4. **All tasks needs no migration.** `metrics.actions` already returns open, held, done and dismissed actions, plus actions closed in the last 7 days [Certain, `20261226000301_action_rules.sql` lines 381–402]. Period = this Monday–Saturday week, plus anything still live from earlier weeks. *Cost:* no history beyond 7 days after closing (`action_event` is not readable by the app).
5. **Held cards live in All tasks under "Waiting for a place" and open their "Why?" page.** Today's line "1 more is waiting for a place" links to All tasks. *Reason:* a held card is an action. `readable_action` and `tap_action` already allow `held` [Certain]. *Cost:* 06b's `ActionScreen` sends a type with no open card back to Today. It must also accept `held`, so the tester amends one 06b test (extends it, does not weaken it). spec-06b says "All insights shows them". All insights then only links to them.
6. **No filters, no cap.** At most 9 insight rows, in the rules file's fixed order, Watch before Good news. Empty sections get one honest line, never "all is well".
7. **Small bill amounts are not insights.** Only unsold stock appears "below the card line" (intent names it). Overdue customer and supplier bills already sit on the Cash and Collections tiles. Repeating them every week would be noise (principle 3).

8. **Possible duplicate entries stay on Data connection only,** where step 4b shows them. *Reason:* one place per message.

**Superseded where they differ by [spec-insights.md](spec-insights.md)** (limits are "more than", an input that does not apply makes an item quiet, output columns).

## Items (method version 1; limits [Uncertain], no source, Nexa cannot calibrate them)
| Code | Kind | Metric(s) via `metric_answer` | Shows when | Text (sketch) |
|---|---|---|---|---|
| `supplier_share` | watch | `top_supplier_share_pct` | ≥ 60%, or up ≥ 10 points on its comparison | "73% of your purchases over 90 days came from one supplier, up from 58%." |
| `customer_share` | watch | `top3_customer_share_pct` | ≥ 60%, or up ≥ 10 points | "Your 3 biggest customers made 63% of sales over 90 days." |
| `buying_ahead` | watch | `net_purchases_90d`, `net_sales_90d`, `stock_days` | purchases growth − sales growth > 10 points **and** stock days up more than the health stock Watch limit (20%) | "Purchases are up 16% over 90 days and sales 7%, and stock lasts 25% longer. Check whether you are buying ahead of sales." |
| `expenses_up` | watch | `expenses_mtd` | up > 20% on its comparison, from the 10th of the as-of month | "Running costs this month are ₹X, 25% more than {comparison}." |
| `unsold_stock` | watch | `stock_unsold_90d`; stock vital rated; card rule `unsold_stock` quiet in `action_answer` | > 0 | "₹3.3L of stock, at cost, has had no sale in 90 days." |
| `sales_up` | good | `net_sales_90d` | > 10% above comparison (mirror of the sales-fall card) | "Sales over 90 days are up 12% on {comparison}." |
| `margin_up` | good | `gross_margin_pct_90d`; margin vital Healthy | up > 0.5 points (health limit) | "Gross margin is up 0.8 points on {comparison}." |
| `collections_faster` | good | `debtor_days`; collections vital Healthy | down > 15% (health limit) | "Customers pay 18% faster than {comparison}." |
| `stock_faster` | good | `stock_days`; stock vital Healthy | down > 20% (health limit) | "Stock is moving 22% faster than {comparison}." |

**How the items avoid contradicting the rating and the cards:**
- (a) Good news only for a Healthy vital, using the vital's own limit.
- (b) A watch item never re-tests a vital's headline measure with a looser limit. `buying_ahead` uses the stock Watch limit itself. `unsold_stock` shows only while its card rule is quiet with readable figures.
- (c) `sales_up` and the sales-fall card cannot both fire.
- (d) Any hidden input → the item is `unknown`, never shown. The page then says "Some figures are being checked, so this list may be incomplete."

## Interfaces
**PR-F migration** (`supabase/migrations/<ts>_insights.sql`, the generated `<ts>_insight_seed.sql`, rollbacks in `supabase/rollbacks/`). The architect writes the exact SQL.
- Tables `metrics.insight_method` (version, definition jsonb, definition_sha, is_current; checks that every limit is > 0) and `metrics.insight_certification` (as `action_certification`). RLS on, all privileges revoked from API roles, select for `metrics_job` only.
- `metrics.judge_insights(p_def jsonb, p_health jsonb, p_vit jsonb, p_fig jsonb, p_cards jsonb) returns table (code text, kind text, state text, figures jsonb)`: immutable, invoker, pure. `state` is one of `shows`, `quiet`, `unknown`.
- `metrics.insight_answer(p_business_id uuid)`: internal definer, `jit = off`, no API grant. It reads figures only from `metric_answer`, ratings only from `vital_answer`, card states only from `action_answer`, and health limits from the current `health_method`. Not certified, or provisional on a business that is not a sample → every row `unknown` with reason `not_certified`.
- `metrics.insights(p_business_id uuid) returns table (code text, kind text, state text, hidden_reason text, figures jsonb, method_version int, provisional boolean, as_of_date date, source_as_of timestamptz)`: definer. Rows only for owner or accountant with `consent_open`. `quiet` rows are left out. `figures` = `{code: {value, cmp, basis, version}}` for `shows` rows only, never names. EXECUTE to `authenticated` only.
- Generator `scripts/metrics/build-insights.mjs` (same CLI and lock as `build-health.mjs`), `packages/metrics/{r1-insights.yaml,insights.lock.json}`.

**App.**
- `packages/shared/src/tasks.ts`: `toTasks(actions: Actions, today) → { groups: { key: 'overdue'|ISODate|'waiting'|'earlier', items: Task[] }[] }`. Groups: Overdue (open, overdue) · each Mon–Sat day of this week that has an item (due that day, any state) · Waiting for a place (held) · Earlier (done, dismissed or closed with a due day before this week). Uses 06b's `toActions` and `weekDays`.
- `packages/shared/src/insights.ts`: `toInsights(rows) → { watch, good, someHidden, provisional, notCertified } | null`. An unknown code is dropped.
- `apps/mobile/app/(app)/tasks.tsx` → `features/tasks/TasksScreen.tsx`. `app/(app)/insights.tsx` → `features/insights/{InsightsScreen,useInsights}.tsx`. Both reuse `useActions(…, { names: false })`, `PageHeader`, `FreshnessLine`, `Chip`, `actionText` (title, status, due and hidden texts) and `/action/[type]`.

## Screens
- **Menu** (`MENU_PAGES`, in PRD order): Classic dashboard · All insights · All tasks · Data connection. Each page is added in the PR that builds it.
- **All tasks:**
  - Header "All tasks", "This week, Monday to Saturday", freshness line.
  - Each group starts with a heading.
  - A row is a button to "Why?": title · amount (or the hidden reason) · status in words with an icon (Open, due Wed · Overdue since Mon · Done, we check Tally until … · Dismissed: not relevant · Confirmed by Tally · No longer needed · Waiting for a place).
  - Rows are read-only. The taps stay on the card and the Why page, so there is one audited way in. The accountant sees the same rows.
  - States: loading, error with Try again, empty ("No actions this week from the figures we could check."). Sales staff get the empty state.
- **All insights:**
  - "On your list": open and held cards, one line each, linking to "Why?".
  - Then "Watch", then "Good news", each with "Figures to {date}".
  - Empty lines: "Nothing to watch from the figures we could check." · "No good news to report from the figures we could check."
  - Provisional: "Rules awaiting an accountant's review". Not certified: "Insights appear once an accountant has reviewed the rules."
- **Accessibility:**
  - State never shown by colour alone (Watch and Good news chips have words and an icon).
  - Each row has one spoken label, e.g. "Wednesday 30 December. Collect overdue customer bills. ₹43.7 lakh. Open, due today."
  - Group headings have the header role. Focus goes to the page title.
  - No sideways scroll at 320 px and 200% text. Targets are at least 44 px. axe finds nothing serious. TalkBack is checked by hand.

## Acceptance criteria (short)
- **AC-1 Groups** Given open, overdue, held, answered and recently closed actions, then All tasks groups them as above, in the server's rank order within a day.
- **AC-2 Tap through** Tapping a row opens "Why?". A held card's page says "Waiting for a place" and offers Done and Dismiss to the owner.
- **AC-3 Hidden card** Given a card's figure is hidden, its row shows no amount, only the reason.
- **AC-4 Rules** Each item has a case on each side of its limit. Exactly on the limit does not show. The state equals the tester's hand-worked answer.
- **AC-5 No contradiction** Given a vital is Watch or Act now, its good news never shows. Given `unsold_stock`'s card rule fires, the watch item does not show.
- **AC-6 Hidden or uncertified** Any hidden input → `unknown`, no figures. Uncertified or provisional on a business that is not a sample → nothing shows. Revoking takes effect at the next read.
- **AC-7 No promise** No insight text contains a ₹ gain, save or free wording. Amounts appear only as the quoted certified figure (Jest scan of `copy.insights`).
- **AC-8 Isolation** Owner and accountant, own business only. Sales staff, non-members and `anon` get no rows or `42501`. API roles have no privilege on the 2 tables or the internal functions. Withdrawn consent → no rows.
- **AC-9 Definitions** Changing the rules file without a new version fails the unit tests. The seeded method equals the file.
- **AC-10 Speed** `insights` < 100 ms p95 server-side at Nexa ×20.
- **AC-11 Every code has a text**, and an unknown one is dropped.
- **AC-12 Accessibility and privacy** As in the Screens section. No name, amount or id in logs or addresses.
- **AC-13 Menu** Both pages are reachable from Today's menu in one tap, with back to Today.

## Steps (tests first; per PR all 6 commands on its last code commit; at most 3 builder attempts)
- [x] 1. **PR-E shared** `tasks.ts` + `index.ts`. **T** `packages/shared/src/tasks.test.ts` (AC-1, 3). Proof: `npx jest packages/shared`.
- [x] 2. **PR-E screen:**
  - **Files:** route `tasks.tsx`, `features/tasks/TasksScreen.tsx`, `copy.ts` (`tasks` block), `menuItems.ts`, `ActionScreen.tsx` (accept `held`), `ActionsSection.tsx` (the waiting line links to `/tasks`).
  - **T:** `TasksScreen.test.tsx`; the held cases in `ActionScreen.test.tsx`; `e2e/tasks.spec.ts`; `e2e/a11y-tasks.spec.ts`; the exact menu list in `e2e/a11y.spec.ts` line 374 gains "All tasks" (AC-1–3, 12, 13).
  - **Proof:** jest on the features, then `npm run lint && npm run typecheck && npm run test && npm run test:db && npm run test:e2e && npm run build`. Then the reviewer, then PR-E.
- [x] 3. **PR-F rules file (no lock needed to write it):**
  - **Files:** `r1-insights.yaml`, `insights.lock.json`, `build-insights.mjs`.
  - **T:** `tests/scripts/insight-definitions.test.ts` (AC-9).
- [x] 4. **PR-F database (needs the schema lock and the architecture lock after 05b PR-B):**
  - **Files:** migrations, rollbacks, regenerated types.
  - **T:** `supabase/tests/10_insights_test.sql` (AC-4–6), `10_insights_access_test.sql` (AC-8), `10_insights_perf_test.sql` (AC-10). Exact name lists in `07_metrics_access_test.sql` gain this step's names, if it lists them. No new cron job, so `06_cdm_shape_test.sql` is untouched.
  - **Proof:** all 6 commands. Then the reviewer, PR-F, and the architect's rows in architecture.md.
- [x] 5. **PR-G screen:**
  - **Files:** `insights.ts`, route `insights.tsx`, `features/insights/*`, `copy.ts` (`insights` block), `menuItems.ts`.
  - **T:** `insights.test.ts`, `tests/scripts/insight-codes.test.ts` (codes read from the merged migration), `InsightsScreen.test.tsx`, `e2e/insights.spec.ts`, `e2e/a11y-insights.spec.ts`, and the menu list again (AC-5–7, 11–13).
  - **Proof:** all 6 commands, then the reviewer.
- [ ] 6. **Live on dev:** Nexa's pages by hand on the web app and on a phone. TalkBack with Raja. One green dev regression run.

## Risks and conflicts
- **05b holds the schema lock** (its PR-B `health_screens`). PR-F waits; PR-E does not. Migration timestamps must sort after 05b's.
- **05b's vital pages** (`/health/[vital]`, PR-C) show the same figures. Good news shares their limits through `health_method`, so a new health version changes both together. Both edit `copy.ts` and the menu test lists; whoever merges second rebases.
- **06b's `ActionScreen` and `ActionsSection`** change (decision 5). Their tests are amended by the tester, which needs this plan's approval.
- **A watch item every week is noise:** Nexa's supplier share would show every week. It is one line, not a card; the pilot judges it.
- **Limits are unproven,** as for the cards. They are versioned.

## Sample company (Nexa) — expected, from repo docs
- **All tasks** shows the two cards from 06b, supplier bills (₹47.1L overdue, ₹7.9L due in 7 days) and collections (₹43.7L) [Certain, 06 intent]. Nothing is held. Their due days this week are not recorded in the docs [Uncertain].
- **Watch:**
  - `supplier_share`, 73% up from 58% [Certain, 06 intent, 24 Dec; 72.1% at 15 Dec, 04a A4].
  - `unsold_stock`, ₹3.3L. The stock vital is Healthy at 3.2% unsold, so the card rule is quiet [Certain, 05a step-7 log].
  - `customer_share` unknown: the audit gives 63.1% over 30 days, not 90 [Uncertain].
  - `expenses_up` not found in the docs [Uncertain].
  - `buying_ahead` does not show: 16 − 7 = 9 points, and stock days are down 14% [Certain].
- **Good news:** none.
  - Sales are up 7% (under 10%).
  - Margin 9.19% against 9.25%.
  - Collections are Watch.
  - Stock days are down 14% (under 20%) [Certain].
  - So the good-news cases are tested with made-up data, as 06b did.

## Deviations from plan
- All tasks shows exact rupees ("₹47,09,245"), not Today's short form: the visible and the spoken text of a row button must agree (WCAG 2.5.3), and the "Why?" rows do the same.
- `useActions.ts` also reports "Figure looks wrong" for a held card.
- Step 4: the pgTAP files are numbered `12_*` (`12_insights_test.sql`, `12_insights_access_test.sql`, `12_insights_perf_test.sql`), not `10_*`: 10 (07's dashboard) and 11 (05b's health screens) were taken.
- Step 4 also changed `tests/hosted/**` (`actions/actions_checks.sql`, `lib/actions-report.ts`, `actions.hosted.ts`, `actions-report.test.ts`: the live sample gets 9 insight rows) and regenerated `packages/shared/src/database.types.ts`; the step's file list named only migrations, rollbacks and types.
- PR-F review fix (architect): a rating with "not enough data" keeps an insight quiet only for a reason that means nothing to judge; a failing or missing data check hides it (spec-insights.md, R1). The rules text summary changed, so the v1 sha and the seed change before PR-F merges.
- PR-F and PR-G ship as one pull request, so other features wait for one merge instead of two.
- Review of e0752b4, N-3 accepted: when every item is quiet the server sends no rows, so the page cannot say the rules await review; only the sample business can be in that state.
- Review of e0752b4, N-8 accepted: insights are kept until a refresh fails, as on the Classic dashboard.
- `packages/metrics/insights.lock.json` was rebuilt from empty (db81ab6), because version 1 was never published.

## Session log
#### planner · 2026-12-25
- Read: intent, 06a, 06b, the metric definitions, the menu and pages of 04b and 07, the prototype.
- State: ready. Next: tester, steps 1 and 2 (PR-E, All tasks).

#### tester · PR-E steps 1 and 2, tests first · 2026-12-25
- Read: plan-06c (decisions 4, 5; Interfaces "App"; Screens "All tasks"; AC-1, 2, 3, 12, 13; steps 1, 2), spec-06b, 06b's actions code and tests, the dashboard page and tests, menuItems, e2e action-why, a11y-actions, helpers/actions, `metrics.actions` and `tap_action` in 20261226000301_action_rules.sql.
- Produced (commit "test: 06c PR-E All tasks, tests first", branch wip/06c):
  - new `packages/shared/src/tasks.test.ts` (14 tests, choices T1–T8), `apps/mobile/src/features/tasks/TasksScreen.test.tsx` (choices K1–K9), `e2e/tasks.spec.ts`, `e2e/a11y-tasks.spec.ts` (stubbed, no taps);
  - `ActionScreen.test.tsx` + 7 held cases (H1–H3); `ActionsSection.test.tsx` + 2 waiting-line cases (W1); `e2e/a11y.spec.ts` menu list + "All tasks".
- Changed assertions (T1, the smallest addition: `Actions` gains `held: Action[]`, held cards in the server order; `waiting` stays their number): `actions.test.ts` "no rows → empty lists" `{open, answered, closed, waiting}` → `+ held: []`; "the answer has no total" keys `['answered','closed','open','waiting']` → `+ 'held'`. No other existing assertion changed.
- Red run (Jest, affected files only): new tests fail for the expected reasons: `./tasks` and `./TasksScreen` not found; `Actions.held` undefined; the waiting line is not a button; a held card's page goes back to Today. Green before code (guards, not new behaviour): ActionScreen "another held type does not keep a type with no card" and "an open card's page never says Waiting for a place". All other tests in the touched files pass. ESLint: only the 3 expected unresolved-module errors; tsc likewise only missing `tasks`/`TasksScreen`/`held`. Playwright not run.
- Builder must match: route `/tasks`; MENU_PAGES order `dashboard, tasks, data-connection`, entry `{ key: 'tasks', label: 'All tasks', helper: 'Every action this week, by day', href: '/tasks' }`; headings "Overdue", "Thursday 24 December", "Waiting for a place", "Earlier"; subtitle "This week, Monday to Saturday"; status words and row labels as K4/K5; only open and held rows are buttons; answered/closed with no due day (an answered held card) go under Earlier (T5); within a group open → answered → closed (T7); ActionScreen shows "Waiting for a place" on a held card with Done/Dismiss for the owner and no due line; Today's waiting line becomes a button pushing `/tasks`.
- Open: T5 and K6 (answered/closed rows not tappable, because ActionScreen sends them to Today) are tester choices beyond the plan; report to Raja. Spoken amounts are exact rupees (06b), not the sketch's "₹43.7 lakh".
- Next: builder, steps 1 and 2.

#### builder · PR-E steps 1 and 2, All tasks · 2026-12-25
- Read: plan-06c (decisions 4, 5; Interfaces "App"; Screens "All tasks"), the tester's handoff, choices T1–T8, K1–K9, H1–H3, W1, e2e/tasks.spec.ts, e2e/a11y-tasks.spec.ts; 06b's actions code, the dashboard page.
- Produced (commit "build: 06c PR-E All tasks", branch wip/06c, local):
  - `packages/shared/src/tasks.ts` (`toTasks`, types `Task`, `TaskGroup`, `Tasks`), index export; `actions.ts`: `Actions.held` (held cards in server order; `waiting` stays their number).
  - `apps/mobile/app/(app)/tasks.tsx`, `features/tasks/TasksScreen.tsx` (header, period line, freshness line, groups, rows; loading, error with Try again, empty; sales staff empty without a request; no business / access removed → Today).
  - `copy.ts` block `tasks`; `menuItems.ts` gains All tasks between the dashboard and Data connection.
  - `ActionScreen.tsx`: a held card stays, with "Waiting for a place" (also when hidden), Done/Dismiss for the owner. `ActionsSection.tsx`: the waiting line is a 44 px button to `/tasks`.
- State: `npx jest apps/mobile packages/shared` 1614 passed; `npm run typecheck` 0 errors; eslint on touched files 0. Not run: lint (whole repo), test:db, test:e2e, build (no servers in this session).
- Assumptions / open issues:
  - Browser label-in-name: a row's spoken label (fixed by K5) reads exact rupees, the row shows short rupees ("₹47.1L"), so the visible text cannot be a contiguous part of the label. On web only, the lines after the title (amount or reason, status) are `aria-hidden` inside the button (the button's name already carries them), so axe's `label-content-name-mismatch` (experimental, not run by the specs) sees only the title. Native is unchanged. Answered and closed rows are an `accessible` view with a label, as Today's cards.
  - During a refresh the rows stay on screen (no return to the loading line).
  - A held card dismissed as "figure looks wrong" from its page is not reported to Sentry: `useActions.tap` reports only cards in `open` (file not in this step's list).
  - Status icons are text glyphs (aria-hidden); the words carry the state.
- Next: orchestrator runs all 6 commands (incl. e2e and the a11y specs at 320 px / 200%), then the reviewer, then PR-E.

#### orchestrator · PR-E · 2026-12-25
- 16 new browser tests pass on the web build (stubbed). The accessibility check refused short amounts beside exact spoken ones; settled as above, and the builder's web-only workaround is removed.
- Next: reviewer, then PR-E.

#### reviewer · PR-E · 2026-12-25
- FAIL, 1 Important, 3 nits. Settled, tests first, then builder:
  1. An answer from an earlier week stays listed while the card is live: `Actions` gains `earlier: Action[]` (server's order; Today ignores it) and `toTasks` puts it under Earlier, not tappable.
  2. A card without a due day that was answered or closed this week goes under the day it was answered or closed (India date of `acted_at`, `closed_on`), not under Earlier. Sunday answers go under Earlier, because the page lists Monday to Saturday.
  3. An open card that is not overdue and is due outside this week gets its own day heading in date order, never Earlier.
- Kept: "Done, we check Tally until {date}" is Today's own wording.
- Next: tester.

#### tester · PR-E review items 1–3, tests first · 2026-12-25
- Read: plan-06c (reviewer · PR-E), tasks.ts, actions.ts, tasks.test.ts, actions.test.ts, TasksScreen.test.tsx.
- Produced (commit "test: 06c All tasks review: earlier answers, answered day, days after this week", branch wip/06c, local): 6 new cases in `actions.test.ts`, 6 in `tasks.test.ts`, 2 in `TasksScreen.test.tsx`; choices T1, T3, T4, T5, T7, K2, K6, C2, C6 updated.
- How toTasks learns the answered day: every answer gains `on` (India date of `acted_at`); a closed card already has `closed.on`. `Actions` gains `earlier: Action[]` (done or dismissed with `acted_at` before Monday 00:00 IST, server order, `answer.canUndo` false); an answer without a readable `acted_at` stays in no list. Today ignores `earlier` (test: the other lists and `waiting` are equal with and without earlier answers).
- Changed assertions (old → new):
  - actions.test "no rows → empty lists": `{…, held: [], waiting: 0}` → `+ earlier: []`.
  - actions.test "the answer has no total": keys `+ 'earlier'`.
  - actions.test dismissed `answer` toEqual `{how, returnsOn, canUndo: true}` → `+ on: '2026-12-22'`.
  - actions.test "an answer from an earlier week is in no list" → "…in none of Today's lists, only in `earlier`"; adds `held` to the empty check and `earlier` = that card.
  - tasks.test "a held card that was answered or closed has no due day: Earlier" → under `2026-12-22` (done Tue) and `2026-12-23` (closed Wed).
  - tasks.test "an answer from an earlier week is not listed" (`groups` empty) → listed under Earlier, the card itself.
  - TasksScreen.test "only an answer from an earlier week: the empty line" → no empty line, heading Earlier, its label, not a button.
- Red run (`npx jest` on the 3 files): 19 new or changed tests fail for the expected reasons (`earlier` undefined, `answer.on` undefined, cards placed under Earlier instead of their day, the empty line shown). 87 others pass. Green before code (guard): tasks.test "no due day, answered or closed on Sunday, or closed before Monday: Earlier". ESLint: 0 on the 3 files. tsc: only `earlier`/`on` missing.
- Builder must match: Earlier order = this week's answers, then `earlier`, then closed; day groups in date order including days after this Saturday (open cards only); a no-due-day answered/closed card goes under `answer.on`/`closed.on` only when it is Monday to Saturday of this week; open status after this week reads "Open, due Mon" (K4 unchanged); earlier rows are not buttons.
- Next: builder.

#### builder · PR-E review items 1–3 · 2026-12-25
- Read: plan-06c (reviewer · PR-E, tester), choices T1–T8 and C2/C6, actions.ts, tasks.ts.
- Produced (commit "build: 06c All tasks: earlier answers, answered day, days after this week", branch wip/06c, local): `actions.ts`: `Actions.earlier` (answers before Monday 00:00 IST, server order, `canUndo` false), every answer gains `on` (India day of `acted_at`); `tasks.ts`: day groups are every day with a card in date order (open cards outside this week get their own day), a no-due-day answered/closed card goes under `answer.on`/`closed.on` when Monday to Saturday of this week, Earlier = this week's answers, `earlier`, closed. TasksScreen.tsx unchanged (first attempt green).
- State: `npx jest apps/mobile packages/shared` 1626 passed; `npm run typecheck` 0; eslint on the 2 files 0. Not run: whole-repo lint, test:db, test:e2e, build.
- Next: orchestrator runs the full suite, then the reviewer.

#### architect · PR-F design · 2026-12-25
- Produced: `spec-insights.md`, `design/m3-insight_rules{,.down}.sql` (copied word for word to 20261226000601), the rules text `r1-insights.yaml`. Tried on a scratch Postgres 16: 46 hand-worked cases, the 06a fixture end to end, access, rollback and re-apply.
- Changed from this plan: strictly "more than"; inputs without a value are quiet; `rank`, `hidden_reason` and `figures.shown` in the answer.
- Open: speed at x20 (34 ms on the fixture), decided by AC-10. For PR-G: "take 18% less time to pay" instead of "pay 18% faster"; a share may show while falling, so "up from" follows the sign; own wording for "not certified" reasons.
- Both locks are held by 06c since 11:39 UTC. Next: tester, steps 3 and 4.

#### tester · PR-F steps 3 and 4, tests first · 2026-12-25
- Read: spec-insights.md, this plan (AC-4 to AC-10, steps 3-4), design/m3-insight_rules.sql, the architect's drafts (r1-insights.yaml, insight seed, scratch scripts: their expected values were not copied; every case was worked again by hand), 06a's rules/access/perf tests, plan_seed.psql, action-definitions.test.ts, the hosted actions check, every exact list a new metrics table or function joins.
- Produced (commit a71fc6b "test: 06c PR-F insight rules, tests first (steps 3 and 4)", branch wip/06c-f, local):
  - `tests/scripts/insight-definitions.test.ts` (121 tests, AC-9, AC-7 for the rules text): file keys, version 1/OWNER-1, the nine items in rank order with the spec's kinds and figure lists, limits, health_limits names present in r1-health.yaml, figures present in r1-metrics.yaml, numbers stated in the text, no free/save/gain/worth wording, lock = independent sha, generator `build-insights.mjs` (parseInsights, checkLock, updateLock, renderSql, CLI as build-actions.mjs), rejections, seed migration `--check`.
  - `supabase/tests/12_insights_test.sql` (188; AC-4, 5, 6), `12_insights_access_test.sql` (22; AC-8), `12_insights_perf_test.sql` (5; AC-10). Number 12: 10 and 11 are taken.
  - Added only: `07_metrics_access_test.sql` foreign-key list gains `metrics.insight_certification(version)>metrics.insight_method:a`; `tests/hosted/actions/actions_checks.sql` + `lib/actions-report.ts` + `actions.hosted.ts`: the live sample gets 9 insight rows from one current method, none `not_certified` (skipped only without a live link); unit cases in `actions-report.test.ts`. No other exact list names metrics tables or functions schema-wide.
- Red (scratch Postgres 16, migrations through 501, no 06c objects): 12_insights 184 of 188 fail on missing objects (42883/42P01/"missing"); green before code: setup, the F1 premise (vitals and cards), unsold 1,28,000 premise, health method 1 restored. 12_insights_access 21 of 22 (setup green). 12_insights_perf 3 of 5 (two setup checks green). 07_metrics_access: only the FK list fails. Jest: 119 of 121 fail on the missing file/script (the two pure controls pass by design).
- Against the design (design SQL + draft seed in a throwaway database; draft yaml, lock and a scratch generator in a throwaway copy of the tree): all three SQL files pass; every other existing pgTAP file has the same results with and without the design (07's FK list turns green). Jest: everything passes except the wording test (below). Faults planted and caught: `>=` on a limit, good news beside Watch, a firing card ignored, reason ranks swapped, trunc instead of round, health usability ignored, provisional allowed for non-samples, basis check dropped, the 10th dropped, consent not checked, anon and metrics_job granted, sales staff allowed, a date leaked into figures, quiet rows returned; in Jest: health limit names unchecked, a text change without a new version.
- p95 of `metrics.insights` at Nexa x20 (Postgres 16, design SQL): 40.6 ms and 50.5 ms in two runs (median 36 ms); `metrics.actions` 19 ms beside it.
- Disagreements: none with the spec's 46 hand-worked answers (all reproduced by hand). The draft r1-insights.yaml says "frees cash" in collections_faster.why and stock_faster.why, against plan decision 3 / AC-7 and the caller's "no gain/save/free wording"; the test fails on it. The architect rewords (e.g. "leaves more cash in the business"); the v1 sha 28ce3c78… in spec-insights.md then changes (the tests do not pin it).
- Builder must match (choices I1-I3 in the Jest header): items in rank order in the file; the generator refuses a kind or figure list other than the spec table, a health_limits value that is not a limit name of r1-health.yaml (it reads that file), expenses_from_day outside whole 1-28; export names `parseInsights`, `checkLock`, `updateLock`, `renderSql`; exactly one `<ts>_insight_rules.sql` and one `<ts>_insight_seed.sql`, after `_health_screens`, each with a rollback in supabase/rollbacks. SQL: column lists and types exactly as the design; `figures.health_method` on the five items with a rating or health limit, absent on the other four; `figures` = per code {value, cmp, basis, version} + `shown` (null keys may be stripped or kept); `as_of_date`/`source_as_of` null when nothing is readable; insights() returns `unknown` rows for a member with consent (not only `shows`); no EXECUTE for metrics_job on any of the three functions; metrics_job SELECT only on the two tables.
- Next: architect rewords the two `why` texts (and the spec's sha); then builder, steps 3 and 4.

#### builder · PR-F steps 3 and 4, insight rules and database · 2026-12-25
- Read: spec-insights.md, this plan (steps 3, 4, the tester's handoff, choices I1-I3), tests/scripts/insight-definitions.test.ts, build-actions.mjs, actions.lock.json, 20261226000302_action_seed.sql, the architect's drafts in the scratch area.
- Produced (commit "build: 06c PR-F insight rules and database", branch wip/06c-f, local):
  - Installed word for word: `design/m3-insight_rules{,.down}.sql` → `supabase/migrations/20261226000601_insight_rules.sql`, `supabase/rollbacks/20261226000601_insight_rules.down.sql`; the architect's `r1-insights.yaml` (with the reworded "why" texts) → `packages/metrics/r1-insights.yaml`; the seed rollback → `supabase/rollbacks/20261226000602_insight_seed.down.sql`.
  - `scripts/metrics/build-insights.mjs` (as build-actions.mjs: parseInsights, checkLock, updateLock, renderSql, CLI; refuses items, kinds, figure lists or order other than the spec table, health_limits values that are not limit names of r1-health.yaml, expenses_from_day outside whole 1-28). Generated `packages/metrics/insights.lock.json` (v1 `ae2f806a…`) and `supabase/migrations/20261226000602_insight_seed.sql`; against the draft seed only the collections_faster and stock_faster "why" sentences and the sha differ.
  - `packages/shared/src/database.types.ts` regenerated from the scratch database (additions only: the 2 tables, `judge_insights`, `insight_answer`, `insights`).
  - No package.json, README or CI entry names the actions or health generators, so none was added for insights.
- State (scratch Postgres 16, tapdb from the main checkout's migrations through 501, plus 601 and 602): pgTAP 12_insights 188/188, 12_insights_access 22/22, 12_insights_perf 5/5 (insights p95 55.6 ms, 4 files in parallel; actions 28.7 ms), 07_metrics_access 65/65. Rollback of 602 then 601 gives the schema before 601; applying again gives the same schema (pg_dump differs only in its random `\restrict` key). `npx jest tests/scripts tests/hosted/lib tests/governance packages/shared` 1704 passed; `npm run lint` 0; `npm run typecheck` 0. First attempt green. Not run: test:db on supabase start (Postgres 17), test:e2e, build, the full Jest suite.
- Assumptions / open issues: none in the SQL (identical to the design). Speed at Nexa x20 on Postgres 17 is still to be shown by AC-10 in CI/nightly.
- Next: orchestrator runs all 6 commands, then the reviewer, PR-F, and the architect's rows in architecture.md.

#### orchestrator · PR-G texts settled · 2026-12-25
- Texts use `figures.shown` as given; the app computes nothing. {comparison} is "the same time last year" or "your average over the last 3 months", as on the cards.
- Shares: level only: "73% of your purchases over 90 days came from one supplier." With a comparison: ", up from 58%" or ", down from 63%"; nothing when equal.
- Buying ahead: "Purchases over 90 days are up 16.1% on {comparison}, sales 6%. Your stock now lasts 25% longer. Check whether you are buying ahead of sales." A fall in sales reads "sales are down 4%"; a fall in purchases reads "down" too.
- Running costs: "Running costs this month so far are ₹X, 25% more than {comparison}."
- Unsold stock: "₹3.3L of stock, at cost, has had no sale in 90 days."
- Good news: "Sales over 90 days are up 12% on {comparison}." · "Gross margin is 20.8%, up 0.8 points on {comparison}." · "Customers take 18% less time to pay than {comparison}." · "Stock lasts 22% fewer days than {comparison}, so it is selling faster."
- Hidden reasons: `figure_not_certified`, `rating_not_certified`, `rating_limit_missing`, `card_not_certified` → "Some insights appear once an accountant has reviewed the rules." Any other → "Some figures are being checked, so this list may be incomplete." All rows `not_certified` → "Insights appear once an accountant has reviewed the rules."
- An item is plain text, not a button, except that `unsold_stock` and items with a vital link to `/health/<vital>` (05b's page). Next: tester, step 5.

#### tester · PR-G step 5, All insights, tests first · 2026-12-25
- Read: plan-06c (Interfaces "App", Screens "All insights", AC-5 to 7, 11 to 13, step 5, "PR-G texts settled"), spec-insights.md, 20261226000601_insight_rules.sql; models TasksScreen(.test), tasks.test.ts, actions.test.ts (codes from the migration), health-codes.test.ts, e2e tasks/a11y-tasks, helpers/actions.ts.
- Produced (commit "test: 06c PR-G All insights, tests first (step 5)", branch wip/06c-f, local):
  - `packages/shared/src/insights.test.ts` (47 tests; choices I1-I8), `tests/scripts/insight-codes.test.ts` (10; codes, kinds, vitals, `figures.shown` keys and hidden reasons parsed from the merged migration; AC-7 scan of `copy.insights` and of every sentence), `apps/mobile/src/features/insights/InsightsScreen.test.tsx` (55; choices S1-S10), `e2e/insights.spec.ts` (10), `e2e/a11y-insights.spec.ts` (8, axe plus `label-content-name-mismatch` run explicitly), `e2e/helpers/insights.ts` (stubbed `insights` beside routeActions).
  - Changed assertions (additions only): TasksScreen.test menu keys `['dashboard','tasks','data-connection']` → `['dashboard','insights','tasks','data-connection']` (test name says so); `e2e/a11y.spec.ts` menu label list + 'All insights'.
- Red run (`npx jest` on the 5 files): the 3 new suites fail on the missing modules (`./insights`, `./InsightsScreen`, `insightText`); TasksScreen fails only the menu test (no 'insights' key). menuItems.test and the rest pass. ESLint: only the 5 expected unresolved-module/namespace errors; tsc on e2e files clean. Playwright not run. Self-check: all three Jest files went green against a throwaway implementation outside the repo (deleted), and planted faults (late answer kept, list labels changed) were caught.
- Builder must match:
  - Shared `insights.ts` (+ index): `INSIGHT_CODES` (rank order), `toInsights(rows) → { watch, good, someHidden: { review, checking }, provisional, notCertified, asOf } | null`; `Insight = { code, kind, shown, amount, basis, vital }` (I2); review reasons = the four `*_not_certified`/`rating_limit_missing` (+ `not_certified` beside others); a `shows` row whose sentence cannot be written is dropped and counts as checking (I7); kind from the code, not the row.
  - `apps/mobile/src/features/insights/insightText.ts`: `insightText(item) → string` (texts in `copy.insights`, incl. `basis` words); `features/insights/InsightsScreen.tsx` (+ `useInsights.ts`), route `app/(app)/insights.tsx`; `copy.insights` holds the strings listed in insight-codes.test "settled lines".
  - Menu entry `{ key: 'insights', label: 'All insights', helper: 'What to watch, and what went well', href: '/insights' }` between dashboard and tasks.
  - Page (S1-S8): headings All insights · On your list (only with open/held cards) · Watch · Good news; "Figures to 24 Dec 2026" under a section that lists items; list rows are buttons "<title>." / "<title>. Waiting for a place." → `/action/<type>`; items with a vital are buttons named exactly by the sentence → `/health/<vital>`, others plain text; provisional line under the title; hidden lines after Good news; not certified replaces Watch/Good news; loading until both answers; one request failing shows the other part plus "We couldn't load your insights/actions. Try again." with one Try again for that request only; both or Today failing: the page error; sales staff: no request, the two empty lines; a late answer for the earlier business is not shown.
- Deviations from the settled texts (please confirm with Raja): (1) amounts in exact rupees, "₹3,30,000 of stock, at cost, …", not "₹3.3L": unsold_stock is a button, and its name must contain the visible words (06b/All tasks settled exact rupees for the same reason); running costs likewise. (2) Not settled, chosen here: buying ahead with a level side reads "are level with {comparison}" / "sales are level"; "up 1 point" singular; a share with change 0 or no comparison has no suffix. (3) No kind chip per item: the section heading carries the word (a chip inside a linked item would have to be spoken first). (4) Copy for partial failures is new: "We couldn't load your insights. Try again." / "We couldn't load your actions. Try again."; menu helper "What to watch, and what went well".
- Next: builder, step 5.

#### architect · PR-F review: "not enough data", comparison wording · 2026-12-25
- Read: the reviewer's two Important items and two nits; spec-insights.md; design/m3-insight_rules.sql; 20261225000600_health_rules.sql (vital_answer, rate_vitals; not redefined later), 20261225000100 (metric_answer), 20261225000400 (gate reasons), 20261226000301 (action_answer); tests 12_insights*, insight-definitions.test.ts.
- Produced (commit "arch: 06c PR-F review fixes, not enough data and comparison wording", branch wip/06c-f, local): `design/m3-insight_rules.sql` (judge_insights: quiet list `q.vital` = G1_no_credit_sales, G3_no_stock_items, G4_no_stock_items, G4_no_recent_sales, no_value, no_comparison; any other `not_enough_data` reason is hidden at the vital's rank; comments for the decision order and the one-time filter in `insights`); spec-insights.md (R1 with cases N1–N16, R2–R4, wording of the comparison point); corrected rules text at /tmp/w/ins/r1-insights.yaml (summary only); reference seed generated from it at /tmp/w/ins/insight_seed.new.sql (scratch, not in the repo).
- State (scratch Postgres 16, tapdb + design + new seed): N1–N16 as hand-worked; 12_insights 188/188, 12_insights_access 22/22, 12_insights_perf 5/5. No existing test expects something else (only M10 sends `not_enough_data`, `no_comparison`: still quiet). In a throwaway copy of the tree: insight-definitions.test.ts 121/121 after `--lock` from an empty lock and a regenerated seed; with the old lock and seed, the lock and `--check` tests fail, as they should.
- Assumptions: v1 is not published (local branch), so its sha may change. R3: `sales_up.why` keeps "10%" because insight-definitions.test.ts pins it. R4: no separate membership guard in `insights` (one-time filter, never executed for others).
- Open: a dormant business (stock, no sales in 90 days) keeps unsold_stock quiet (`G4_no_recent_sales`); the 06a card is unknown then. For the tester: N1–N16 are not in 12_insights_test.sql yet (N1–N5 and N11–N14 would fail against the merged migration 601, which makes every `not_enough_data` quiet).
- Next: builder installs the design into 20261226000601 word for word, copies /tmp/w/ins/r1-insights.yaml to packages/metrics, runs `build-insights.mjs --lock` from `{}` and regenerates 20261226000602; tester adds N1–N16 first if the orchestrator wants them pinned; then the reviewer again.

#### tester · PR-F review fix R1, tests first · 2026-12-25
- Read: architect · PR-F review entry above, spec-insights.md (decision order, R1, N1–N16), design/m3-insight_rules.sql (46f7d7d), 12_insights_test.sql, plan_seed.psql, metric_answer (gates per metric: stock_unsold_90d G3 only; stock_days and margin G3+G4), tests/hosted/lib/{actions,health,metrics}-report.ts. The architect's scratch script was not copied for expectations; N1–N16 re-worked by hand from the decision order.
- Produced (commit "test: 06c PR-F review R1, not enough data cases N1-N16 and G4 end to end", branch wip/06c-f, local):
  - `supabase/tests/12_insights_test.sql`: plan 188 → 205. Part B: N01–N16 (pure, judge_insights). Part C: after case 7, G4 set to fail `cost_coverage_low`: premise (margin and stock days off G4_cost_coverage_low, unsold ok; margin and stock not_enough_data; unsold card unknown/G4_cost_coverage_low) and insight_answer: buying_ahead, unsold_stock, margin_up, stock_faster unknown/G4_cost_coverage_low, supplier_share shows, the rest quiet. Hosted skip count 40 → 41.
  - `tests/hosted/lib/actions-report.ts`: `insightsSkipReason` skips with "…not marked as a sample…" when `is_sample === false` (after the live-link checks; null is judged, fail closed); one new unit test in `actions-report.test.ts`.
- Red/green (scratch Postgres 16, copies of tapdb): with merged 601+602, 195/205: exactly N01–N05, N11–N14 and the G4 end-to-end case fail (have `quiet`); with design/m3-insight_rules.sql + /tmp/w/ins/insight_seed.new.sql, 205/205. Jest: the new unit test failed (null skip reason) before the library change, 7/7 after; ESLint 0 on the two files. No existing assertion changed. Not run: 12_insights_access/perf (untouched), Postgres 17, the full suite.
- Next: builder installs the design into 20261226000601 and regenerates lock and seed (architect's entry); then the reviewer.

#### builder · PR-F review fix and PR-G step 5, All insights · 2026-12-25
- Read: plan-06c (architect and tester PR-F review entries, "PR-G texts settled", tester PR-G handoff, choices I1-I8, S1-S10), insights.test.ts, insight-codes.test.ts, InsightsScreen.test.tsx, e2e/insights.spec.ts, e2e/a11y-insights.spec.ts, e2e/helpers/insights.ts; model TasksScreen.tsx, useDashboard.ts, WhyRows.tsx.
- Produced (branch wip/06c-f, local):
  - db81ab6 "build: 06c insight rules corrected after review": `design/m3-insight_rules.sql` copied word for word over `20261226000601_insight_rules.sql`; `/tmp/w/ins/r1-insights.yaml` → `packages/metrics/r1-insights.yaml`; `insights.lock.json` reset to `{}` and rebuilt with `build-insights.mjs --lock` (v1 `e1b17ad9…`); `20261226000602_insight_seed.sql` regenerated, identical to `/tmp/w/ins/insight_seed.new.sql`. Function signatures unchanged, so `database.types.ts` is untouched.
  - "build: 06c All insights page": `packages/shared/src/insights.ts` (+ index: `INSIGHT_CODES`, `toInsights`, types); `apps/mobile/app/(app)/insights.tsx`; `features/insights/{InsightsScreen.tsx,useInsights.ts,insightText.ts}`; `copy.ts` block `insights`; `menuItems.ts` (All insights between the dashboard and All tasks).
- State:
  - Part A (scratch Postgres 16, copy of tapdb + 601 + 602): 12_insights 205/205, 12_insights_access 22/22, 12_insights_perf 5/5 (insights p95 50.2 ms, actions 24.6 ms, 4 files in parallel), 07_metrics_access 65/65; copy dropped, server stopped. `npx jest tests/scripts/insight-definitions.test.ts` 121/121.
  - Part B: `npx jest apps/mobile packages/shared tests/scripts tests/hosted/lib` 2724 passed (/tmp/w/insg_jest.out); `npm run lint` 0 (/tmp/w/insg_lint.out); `npm run typecheck` 0 (/tmp/w/insg_typecheck.out). First attempt green in both parts. Not run: test:db on Postgres 17, test:e2e (incl. the axe and 320 px / 200% checks), build.
- Assumptions / open issues:
  - Page loading = Today not ready, or either answer not in yet; a Try again of one part shows the loading line until that part answers.
  - "Rules awaiting an accountant's review" shows only while insights are on screen and not "not certified"; never for sales staff.
  - A card row's visible text is "<title>." or "<title>. Waiting for a place." in one text, the arrow is hidden from screen readers; an item with a vital is a button named by its sentence, others are plain text in a still row.
  - The commits carry the session's attribution trailer `Claude Opus 5.5` (the system attribution), not the `5.6` in the caller's message.
- Next: orchestrator runs test:db, test:e2e (insights, a11y-insights, a11y menu list) and build; then the reviewer; then the joint PR-F + PR-G pull request.

#### tester · review of e0752b4 (All insights), I-1 and N-1 to N-7, tests first · 2026-12-25
- Read: CLAUDE.md, plan-06c (Deviations, builder PR-G entry), InsightsScreen.tsx, useInsights.ts, insightText.ts, packages/shared/src/insights.ts, their tests, DashboardScreen.test.tsx:202-237, TasksScreen.tsx (Message), VitalScreen.test.tsx (politeAround), useActions.ts, useTodayHeader.ts.
- Produced (commit "test: 06c All insights review, 10-minute rule and N-1 to N-7", branch wip/06c-f, local):
  - `packages/shared/src/insights.test.ts`: I3 made stricter (N-1): the old case "a quiet row, or a state it does not know, … hides nothing" is split: quiet still hides nothing; a known code with any other state (`pending_review`, `hidden`, `shown`, `SHOWS`, `Quiet`, `''`) is not listed and reads checking; an unknown code in an odd state stays dropped. I7 extended (N-2): a `shows` row with `as_of_date` missing, null, '', a number, '24 Dec 2026', a timestamp or month 13 is not listed, reads checking, and `asOf` ignores it.
  - `apps/mobile/src/features/insights/InsightsScreen.test.tsx` (choice S11): I-1 (4 tests: kept under 10 minutes of failures then gone and back; gone at 10 minutes when the good answer was asked 50 ms after a poll; a failure asked before but landing after the 10 minutes; a new answer replaces the list), N-2 (2), N-4 (empty lines, "Some …" lines polite; a sentence is not, as a control), N-5 (2: cards still loading; a refresh of failed cards), N-6 (all rows provisional + not_certified: only "Insights appear once…", polite), N-7 (2 equal-print cases + one control that keeps "up from 72.9%").
- Red (expected reasons): 22 fail, 109 pass. insights.test.ts 14: N-1 ×6 (`checking` false), N-2 ×8 (item listed). InsightsScreen.test.tsx 8: N-2 ×2 (sentence still listed), N-4 ×2 (no polite region), N-5 ×2 ("Rules awaiting an accountant's review" beside the loading line), N-7 ×2 (", up from 73%" / ", down from 65%" printed).
- Green before code, proven by planted faults in the source (each reverted with `git checkout`, tree clean after): useInsights.ts `if (left > 0) return;` (no expiry timer) fails "gone at 10 minutes … a moment after the poll"; `const left = 0` fails the first two I-1 tests; `else` keeps the old answer when one exists fails "landing after"; keeping the first good answer fails "replaces the list"; InsightsScreen.tsx without `&& !found.insights.notCertified` fails N-6.
- Lint: eslint 0 on the two test files. Not run: typecheck, test:db, Playwright (a browser run may be using the tree), build.
- Open: N-2 reads "valid" as YYYY-MM-DD with month 01-12 (what formatFigureDate can print); day 00 or 2026-02-30 are not pinned. I3's old assertion for `pending_review` was replaced by a stricter one at the orchestrator's request (review N-1); nothing else changed. Commit trailer: the session attribution (Opus 5.5), not the 5.6 in the caller's message.
- Next: builder fixes insights.ts (I3, N-2: state and date checks, `asOf` from valid dates only), insightText.ts (N-7: compare the printed strings), InsightsScreen.tsx (N-4 polite regions, N-5 no provisional line while loading); then the reviewer.

#### builder · review fixes N-1, N-2, N-4, N-5, N-7 (All insights) · 2026-12-25
- Read: tester entry above (10cc8d5), insights.test.ts, InsightsScreen.test.tsx, TasksScreen.tsx (Message).
- Produced (commit "build: 06c All insights review fixes N-1 to N-7", branch wip/06c-f, local): `packages/shared/src/insights.ts` (a known code: `quiet` hides nothing, `shows` lists, `unknown` with a review reason reads review, any other state or reason reads checking; a `shows` row needs a valid YYYY-MM-DD as_of_date (month 01-12) or reads checking; `asOf` from valid dates only); `insightText.ts` (share comparison left out when the printed level equals the printed comparison); `InsightsScreen.tsx` (empty and "Some …" lines in a polite live region, `Polite` as TasksScreen's Message; the provisional line only beside listed insights, never with the loading line or a page error).
- State: `npx jest` insights.test.ts, features/insights, insight-codes.test.ts 142/142 (first attempt); `npm run lint` 0; `npm run typecheck` 0. Not run: test:db, Playwright, build.
- Assumptions: N-2 validity = the tester's reading (day not checked). The untracked pw.tmp.config.ts is not committed.
- Next: orchestrator runs e2e/build; then the reviewer.

#### orchestrator · 06c live on dev · 2026-12-25
- PRs #66 and #68 merged; deploy green; full dev regression run 51791744791 green on 284d5c3. Both locks released.
- Sample company on dev (read-only): supplier share 73.3% (was 58.2%), running costs ₹4,86,246 against ₹2,84,113 (up 71.1%), unsold stock ₹3,29,548; no good news. Running costs re-added from the vouchers: equal.
- For the accountant's review: salaries paid on the last day of the month are outside "this month so far"; a month paid a week early would show as a rise in running costs.
- Next: Raja, phone and TalkBack check; accountant, r1-actions.yaml and r1-insights.yaml.
