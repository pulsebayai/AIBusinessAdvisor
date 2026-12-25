# Plan: Action card screens (06b)
Spec: ./spec-06b.md · Status: approved under the same standing approval as the spec; not reviewed by Raja · Updated: 2026-12-25

| Pull request | Contents | Needs |
|---|---|---|
| PR-C Today cards | shared logic, cards, week row, done, dismiss, undo | 06a's database part on main |
| PR-D Why page | the page, entries, admin query | PR-C |

No database lock. Both can be built on top of 06a's branch before it merges.

## Files that change
**T** = tester-owned.
- **PR-C:** new `packages/shared/src/actions.ts`, exported from `index.ts`; new `apps/mobile/src/features/actions/{ActionsSection,ActionCard,WeekRow,DismissSheet}.tsx`, `useActions.ts`, `actionText.ts`; changed `apps/mobile/src/copy.ts` (an `actions` block), `TodayScreen.tsx`, `features/health/{HealthSection,VitalTile}.tsx` (one optional line); new `lib/figureReport.ts` (one Sentry message with the card type). **T** their tests; `e2e/actions.spec.ts`, `e2e/a11y-actions.spec.ts`, `e2e/helpers/actions.ts`; this step's names in `TodayChecks.test.tsx`'s exact list of requests.
- **PR-D:** route `apps/mobile/app/(app)/action/[type].tsx`; `ActionScreen.tsx`, `WhyRows.tsx`, `Entries.tsx`, `useWhy.ts`; `scripts/admin/figure-checks.sql`. **T** their tests.

## Interfaces
`packages/shared/src/actions.ts`, pure, no texts:
- `toActions(rows, today)` → `Actions | null`; null when a row is malformed. `Actions = { open: Action[]; answered: Action[]; closed: Action[]; waiting: number }`, in the server's order.
- `Action = { id, type, vital, status: 'ok'|'hidden'|'updating', reason, rating, amount, amountSoon, kind, estimate, due, overdue, since, comparison, answer: { how: 'done'|'already_handled'|'not_relevant'|'figure_looks_wrong', returnsOn, canUndo } | null, closed: { on, how: 'confirmed'|'cleared' } | null, asOf }`. An unknown type is left out; an unknown reason becomes `other`.
- `toWhy(rows, amount, amountSoon)` → `{ rows, other, addsUp }`, compared in paisa.
- `weekDays(today)` → Mon to Sat with their dates.

`useActions(businessId | null, refreshKey)` → `{ actions, loading, tap(id, tap, reason?), saving, failed }`. Same loading and 10-minute rules as `useHealth`. Names for the open cards come from `action_why` with a limit of 2, after the cards; if that fails, the card shows no names.
`tap` reloads after success and after `AIB61` or `AIB62`; it retries `55P03` twice.

PR-D (step 4), settled 2026-12-25:
- `apps/mobile/app/(app)/action/[type].tsx` renders `features/actions/ActionScreen.tsx`. Slugs are those `ActionsSection` already links to; an unknown slug, or a type with no open card, goes back to Today (replace, not push).
- `ActionScreen` takes the business as Today and `/dashboard` do, loads the cards with `useActions`, finds its card by type, and uses the same tap, failure and answered texts and `DismissSheet` as the card. After a saved tap the page shows the result line with Undo; focus moves to it.
- `useWhy(cardId | null, amount, amountSoon, refreshKey)` → `{ why, state: 'loading'|'ok'|'updating'|'error', retry }`. Asks `action_why` with a limit of 20. If `toWhy().addsUp` is false it reloads the cards and rows once, then gives 'updating' and shows no rows.
- `useEntries(cardId, subjectId)` → `{ entries, state, more, loadMore, retry }`, only once a row is opened, `action_entries` 50 at a time by offset; `more` is true after a full page. A late answer for another card, row or business is dropped.
- `WhyRows` (rows with share of the amount, one open at a time, `aria-expanded`), `Entries`.
- On estimate cards rows are "less profit a month"; an improved item (amount below 0) reads "+₹3,000 a month" and the page says "Some items improved, which lowers the total."
- "How this is worked out" is a disclosure, closed, one text per type, in the words of `packages/metrics/r1-actions.yaml`.
- `scripts/admin/figure-checks.sql`: one read-only select of cards dismissed as "figure looks wrong" with no figure check recorded after it; ids, rule, date and versions, no names.

## Steps
- [x] 1. Shared logic (AC-1, 3 to 6, 14, 15). Tests first. Proof: `npx jest packages/shared`.
- [x] 2. Cards on Today (AC-1 to 11, 14, 16). Tests first. Proof: jest on the feature and Today; earlier Today tests pass with only this step's added names.
- [x] 3. Browser tests (AC-7 to 9, 17, 18), all commands, reviewer, PR-C.
- [x] 4. Why page (AC-12, 13, 17, 18). Tests first, then all commands, reviewer, PR-D.
- [ ] 5. Live on dev: Nexa's cards by hand on a phone and in the web app; TalkBack check with Raja.

## Risks
- **A tap shown before it is saved** would be a false statement. The screen changes only after the server's answer.
- **Rollback:** each pull request can be reverted alone; the stored actions stay valid.

## Deviations from plan
- The browser test with real taps moves from PR-C to PR-D (step 4). Until then the taps are proven by 06a's database tests.
- PR-C also changes `apps/mobile/src/lib/scrub.ts` (**T** `scrub.test.ts`): click and touch trails are dropped from error reports (reviewer I1).
- **T** `TodayConnection.test.tsx` (its exact list gains `actions`) and `e2e/helpers/today-checks.ts` (stubs `actions`) also change.
- PR-C review change 6 also changes `apps/mobile/src/ui/Button.tsx` (an optional `ref` passed to its `Pressable`, nothing else) and `DismissSheet.tsx` gains an optional `onClosed` (the modal's `onDismiss`).
- PR-D: `apps/mobile/tsconfig.json` gains `node` in `types` (beside `jest`): `ActionScreen.test.tsx` is the first app test to read a file (`node:fs`, `node:path`, `__dirname`), and `npm run typecheck` failed on it. Node's types are then visible to app code too (nothing in the app uses them).
- PR-D: `useWhy` takes a fifth argument, `reloadCards` (`useActions`' new `reload`), so it can ask for the cards again when the rows do not add up. `useEntries` is called inside `Entries`, which is mounted only under the open row.

- PR-D also changes `copy.ts`, `packages/shared/src/{actions,index}.ts` and adds `useEntries.ts`. Done and Dismiss sit under the amount, not at the end of the page.
- PR-D review changes: `node` leaves `apps/mobile/tsconfig.json` again (change 9; the test file references it itself). `useActions` takes a third argument `{ names?: boolean }` (the page passes `false`, change 7); `useWhy` also returns `version` (changes with each answer of the rows) and `useEntries` takes it as a third argument `refreshKey` (change 1).

## Session log
#### planner + architect + designer · 2026-12-25
- Read: intent, 06a's functions, 05b's merged section and its plan, 07's page, the UI reference, the prototype.
- State: ready. Next: tester, steps 1 and 2, on top of 06a's branch.

#### tester · steps 1 to 3, tests first · 2026-12-25
- Produced: `actions.test.ts`, `ActionsSection.test.tsx`, `TodayActions.test.tsx`, `figureReport.test.ts`, `e2e/{actions,a11y-actions}.spec.ts`, `e2e/helpers/actions.ts`; `actions` added to TodayChecks' exact list; the e2e helper `routeNoHealth` also answers `actions` with no rows, so earlier browser tests do not depend on the sample company's cards.
- Red: every new file fails only on a missing module. A throwaway version outside the repo passed the shared and section tests.
- Settled: `toActions` takes today's date; a hidden card keeps Dismiss; the choices are listed at the top of each test file.
- Known limits: with certified health rules and uncertified card rules the "no action" line would show, so both are certified together. The browser tests use stubbed answers; the real taps are tested in 06a's database tests and by hand on dev.
- Next: builder, steps 1 and 2.

#### reviewer · PR-C · 2026-12-25
- FAIL, 3 Important: click trails can carry names into error reports; estimate cards list unlabelled amounts; the real-tap browser test is missing. Ten nits.
- Settled by the orchestrator (spec amended). Changes, tests first, then builder:
  1. `scrubBreadcrumb` returns null for categories `ui.*` and `touch`.
  2. `namesOf` keeps only amounts above 0; `largestText` on an estimate card gives "Largest: A, B".
  3. `sinceText` only for an overdue card. Tile line for an overdue card: "On your list, overdue".
  4. After a saved tap whose reload fails, the reload is tried once more; a failed tap also reloads, and its message stays. A "Figure looks wrong" report is sent only if the card was open before the tap.
  5. A change of business frees the buttons at once; the old tap's end changes nothing on the new business.
  6. After Cancel or a failed dismiss, focus returns to that card's Dismiss button.
  7. Texts without a date: "Marked done. We will check Tally.", "Noted. We will check Tally.", "Hidden for a while. It can return if the problem remains."
- Next: tester.

#### tester · PR-C review changes 1 to 7, tests first · 2026-12-25
- Read: plan-06b (reviewer · PR-C), spec-06b AC-5, 6, 8, 10, 17, 18; `useActions`, `ActionsSection`, `ActionCard`, `actionText`, `scrub`.
- Produced: new tests in `lib/scrub.test.ts` (1), `features/actions/ActionsSection.test.tsx` (2, 3, 6, 7; choices C15 to C18), `features/today/TodayActions.test.tsx` (2 to 5, a business switch during a tap, an older poll answer after a tap's reload; choices T7 to T12). Migration name in three headers corrected to `20261226000301_action_rules.sql`; `figureReport.test.ts` imports first (jest.mock is hoisted, no change in meaning). Commit: see `git log` (prefix `test:`).
- Changed assertion: TodayActions "busy (55P03) … the choice stays": `callsTo('actions')` 1 → 2 (a failed tap now reloads), plus "couldn't save" still shown.
- Red: 28 new tests fail on the missing behaviour only. Green before code: "a poll answer arriving after a tap's reload is not shown" (T12, the existing request counter already drops it; kept as a guard).
- Next: builder, the seven changes.

#### builder · PR-C review changes 1 to 7 · 2026-12-25
- Read: plan-06b (reviewer · PR-C, tester · PR-C review changes), choices C15 to C18 and T7 to T12.
- Produced: `lib/scrub.ts` (`ui.*` and exactly `touch` breadcrumbs → null), `copy.ts` (dateless answer texts, `onListOverdue`), `actionText.ts` (`sinceText` only when overdue; `largestText(names, estimate)`), `ActionCard.tsx` (estimate names without amounts; `dismissRef` on Dismiss), `ActionsSection.tsx` (focus back to the card's Dismiss button after Cancel or a failed dismiss), `DismissSheet.tsx` (`onClosed`), `useActions.ts` (names above 0 only; report only for a card open before the tap; every tap reloads, a saved/AIB61/AIB62 tap's failed reload is tried once more at once; a tap token: a business switch frees the buttons in the same render and the old tap's end returns before any reload or state change, so it cannot clear a newer tap's `saving`), `TodayScreen.tsx` ("On your list, overdue"), `ui/Button.tsx` (optional `ref`). Commit: `build:` after the tester's red commit (see `git log`).
- State: `npx jest apps/mobile packages/shared` 1324/1324, `npm run typecheck` 0, eslint on touched files 0 (outputs in /tmp/w/). No Playwright run.
- Assumptions: on web, focus after Cancel is set in the modal's `onDismiss` (react-native-web calls it after its focus trap has restored focus to the element focused when the sheet opened, which would otherwise override ours); on native it is set in an effect once the sheet is closed, as for the result line. A failed dismiss always returns focus to Dismiss (C17 names `why: 'failed'`; `too_late` cannot follow a dismiss). The "Figure looks wrong" report is still sent if the business changed while the tap was out (it was saved). The second reload is immediate, not after 1 s.
- Open: the web focus path is not covered by a Jest test (Platform.OS is ios); proof belongs to step 3's browser tests.
- Next: step 3 (browser tests, all commands, reviewer).

#### orchestrator · step 3 · 2026-12-25
- All 19 card browser tests pass on the web build (stubbed answers), one new: after Cancel, focus lands on that card's Dismiss button.
- One new test corrected before merge: "a hidden card has no amount" looked for ₹ on the whole page and met the Cash tile's own figure; it now looks at the cards only.
- Next: PR-C; then tester, step 4.

#### tester · step 4 (PR-D, the "Why?" page), tests first · 2026-12-25
- Read: spec-06b (AC-11 to 13, 15, 17, 18, "Why page"), this plan ("PR-D (step 4), settled"), 06a's `action_why`, `action_entries`, `tap_action`, `record_figure_check`, `plan_actions`, the jobs' due rules (mapping, metrics refresh, action plan), `features/actions/*` and their tests, `DashboardScreen` and its test, e2e helpers, ci.yml, the seed.
- Produced (commit `test:` on `wip/06b-d`, see `git log`):
  - Jest `apps/mobile/src/features/actions/ActionScreen.test.tsx` (50 tests; choices P1 to P11 at its top), `packages/shared/src/actionsWhy.test.ts` (26; `toWhy` W1 to W5 and a new pure helper `toEntries` E1, E2, both to be exported from `actions.ts` and `index.ts`), `tests/scripts/figure-checks.test.ts` (6).
  - pgTAP `supabase/tests/09_figure_checks_test.sql` (6; holds the statement of `scripts/admin/figure-checks.sql`, which the builder copies word for word: the Jest file compares them).
  - Playwright `e2e/action-why.spec.ts` (13 stubbed + 1 `@local-only` real-tap test), page cases appended to `e2e/a11y-actions.spec.ts` (8); `e2e/helpers/actions.ts` gains `action_entries` routing (`ctl.entries`, `entriesFail`, `entryBodies`), per-test `ctl.why` (rows or a function of the request), margin rows, `due_soon` in the supplier rows (Today's names ignore details), and local-only `localActionBusiness`, `localSql`, `localActionEvents`.
- Red: all 82 new Jest tests fail only on the missing code (`Cannot find module './ActionScreen'`, `toWhy`/`toEntries is not a function`, `figure-checks.sql` missing). Existing Jest: 913 pass in the touched areas, the `tests` project 1502 pass. A throwaway page, hooks and helpers in a copy outside the repo passed all 82; two entry "late answer" tests were strengthened after a mutation run. No Playwright or pgTAP run (no servers here); `tsc -p tsconfig.tests.json` 0, ESLint 0 except the expected unresolved `./ActionScreen`.
- Real taps: the CI-local database (migrations + `fixtures/nexa/seed.sql`, tenancy only, no source stub in the e2e job) gives the sample company no link, figures or cards. Setup chosen: a separate test business per run, from 06a's `plan_seed.psql` committed, plus empty snapshots for every other current metric (else `aiba-metrics-refresh` recalculates from an empty cdm and closes the card), the supplier card written open, due today, this IST week, with its record, and the plan state for today (so `aiba-action-plan` leaves it, and Sundays or holidays do not matter). Owner = a new `.test` user, as 04b's consent test. Unproven locally: it runs first in CI.
- Choices the builder must match: P1 to P11, W1 to W5, E1, E2 (file headers). Notably: `ActionScreen({ slug })`; `useWhy` needs a way to ask for the cards again (`useActions` has no reload today; the builder decides how); rows are buttons with `expanded`, labels with exact amount and whole-percent share; rest row texts; "+₹3,000 a month"; entry label parts; "Show more"; errors "We couldn't load your figures. Try again." and "We couldn't load these entries."; a card answered this week opened by its address goes to Today; `toWhy` also checks `due_soon` against the amount due soon.
- Open: (1) the real-tap test assumes no Vault source secret in the e2e database; locally, after `npm run test:db` on the same stack, the 5-minute pull could mark the test link untrusted (a fresh `supabase start` is safe). (2) `figure-checks.sql`'s columns are the tester's proposal (ids, rule, state, dates, two method versions); the reviewer may want more. (3) If the IST day changes during the real-tap test, its date texts could miss by one day.
- Next: builder, step 4.

#### builder · step 4 (PR-D, the "Why?" page) · 2026-12-25
- Read: spec-06b ("Why page", AC-11 to 13, 15, 17, 18), this plan ("PR-D (step 4), settled", tester's step 4 entry), choices P1 to P11, W1 to W5, E1, E2, `figure-checks.test.ts`, `09_figure_checks_test.sql`, `DashboardScreen`, `features/actions/*`.
- Produced: `packages/shared/src/actions.ts` (`toWhy`, `toEntries`, types `WhyRow`, `WhyRows`, `Entry`; exported from `index.ts`); route `apps/mobile/app/(app)/action/[type].tsx`; `features/actions/ActionScreen.tsx` (reuses `ResultLine`, `amountLines`/`dueText`/`figuresToText`/`hiddenText`/`titleOf`, `DismissSheet`), `WhyRows.tsx`, `Entries.tsx`, `useWhy.ts`, `useEntries.ts`; `useActions.ts` gains `reload()`; `copy.ts` `actions.why` block (rule texts copied word for word from r1-actions.yaml); `scripts/admin/figure-checks.sql` (comments + the pgTAP block's statement); `apps/mobile/tsconfig.json` (see Deviations). Commit: `build:` after the tester's red commit (see `git log`).
- State: `npx jest apps/mobile packages/shared tests/scripts` 2088/2088, `npm run typecheck` 0, eslint on touched files 0 (outputs in /tmp/w/). No Playwright, pgTAP, build or lint of the whole repo run here.
- Assumptions: rows are compared with the card's amount at each render, so after the one re-check the card's new amount is used; a hidden card's page shows the reason only (no Dismiss, P3 read literally; Dismiss stays on Today's card); a supplier row also shows its "₹X more is due in 7 days" line; an improved row has no share; entry parts after the date are shown joined by " · ", the spoken label joins all with ". "; after Undo focus goes to Done; the page's loading text is reused under an open row while its entries load.
- Open: web focus on the title, 320 px / 200% text, 44 px heights and aria-expanded are only proven by the browser tests (not run). Reopening a row briefly shows its earlier entries until the new answer arrives.
- Next: orchestrator: all commands incl. Playwright and pgTAP, reviewer, PR-D.

#### reviewer · PR-D · 2026-12-25
- FAIL, 2 Important, 11 nits. Settled by the orchestrator; changes, tests first, then builder:
  1. A refresh of the rows drops the open row's entries and asks for its first page again; a row that is no longer listed closes for good.
  2. "Try again" also asks Today's header again when only its refresh had failed.
  3. "Some customers bought more, which lowers the total." on sales fall; the items sentence on margin fall.
  4. Stock entries: "2 out" or "5 in", never a sign, and the amount without a sign. On the unsold-stock page an "out" entry shows no amount: it is the sale value, while the card is at cost.
  5. On an estimate card with an improved row, no row shows a share.
  6. `more` comes from the total the server sends, so a list of exactly 50 has no "Show more".
  7. The page does not ask for the cards' largest names (`useActions` option), only Today does.
  8. `figure-checks.sql` gains `figures_as_of` (the day of the record it already picks) and, as a comment, how to see that record's figures.
  9. Node types leave the app's tsconfig; the one test file asks for them itself.
- Kept: Done and Dismiss directly under the amount (N6), so they are reachable without scrolling past the rows; spec to follow. Rows are checked to the paisa and shown in whole rupees (N11).
- Next: tester.

#### tester · PR-D review changes 1 to 9, tests first · 2026-12-25
- Read: plan-06b (reviewer · PR-D), `ActionScreen`, `WhyRows`, `Entries`, `useWhy`, `useEntries`, `useActions`, `useTodayHeader`, 06a's `action_entries`, `figure-checks.sql` and its two tests, the e2e helper and spec.
- Produced (commit `test:` on `wip/06b-d`, see `git log`): `ActionScreen.test.tsx` gains `/// <reference types="node" />` (9) and a "PR-D review changes" block, 14 tests, choices P12 to P18 at its top (1 to 7); `09_figure_checks_test.sql` (statement with `figures_as_of` from a lateral join on the record; a new case: a3 has records before, between and after, plan 6 → 7, hosted skip 3 → 4) and `figure-checks.test.ts` (one test: `as figures_as_of`, and a comment line `select figures from metrics.action_record … figures_as_of`) (8); `e2e/action-why.spec.ts`: the real-tap test uses `{ tag: '@local-only' }` instead of the prefix in its title. No e2e text or stub changes: the entries stub already sends `total`, and no settled change alters a text the specs use.
- Changed assertions: pgTAP column list `…,method_version,record_method_version` → `…,record_method_version,figures_as_of`; `plan(6)` → `plan(7)`, `skip(…, 3)` → `skip(…, 4)`.
- Red: 12 new tests fail on the missing behaviour only (entries not asked again after a refresh; a vanished row reopens; header not asked by Try again; no customers sentence; "Quantity 5" / "−₹30,000"; shares shown; "Show more" after exactly 50 and 100; 42 limit-2 `action_why` calls; script differs from the block and has no `figures_as_of`). Green before code, kept as guards: margin keeps the items sentence; a sales-fall card without an improved row keeps its shares (77%, 23%). Rest of the touched files pass (139). ESLint 0, `tsc -p tsconfig.tests.json` 0; the app typecheck with `types: ["jest"]` only (temp config outside the repo) passes with the reference and fails without it (`node:fs`, `__dirname`).
- Choices the builder must match: P12 to P18 (file header); `figures_as_of` is the last column; the pgTAP block's statement word for word in the script.
- Next: builder, changes 1 to 9 (9: remove `node` from `apps/mobile/tsconfig.json` `types`).

#### builder · PR-D review changes 1 to 9 · 2026-12-25
- Read: plan-06b (reviewer · PR-D, tester's entry), P12 to P18 in `ActionScreen.test.tsx`, `figure-checks.test.ts`, `09_figure_checks_test.sql`.
- Produced (commit `build:` on `wip/06b-d`, see `git log`): `ActionScreen.tsx` (no names asked; Try again also re-asks the header when `couldntRefresh`; a row no longer listed closes for good; entries keyed on the rows' answer), `useWhy.ts` (`version`), `useEntries.ts` (`refreshKey`; `more` from the server's `total`), `Entries.tsx` ("5 in" / "2 out", amount without a sign, no amount for an "out" entry on unsold stock), `WhyRows.tsx` (customers sentence on sales fall; no shares on an estimate card with an improved row), `useActions.ts` (`names` option), `copy.ts` (`improvedCustomers`, `entry.quantityIn/Out` replace `entry.quantity`), `scripts/admin/figure-checks.sql` (the block's statement word for word, comment line to read the record's figures), `apps/mobile/tsconfig.json` (`types: ["jest"]`).
- State: `npx jest apps/mobile packages/shared tests/scripts` 2104/2105, `npm run typecheck` 0, eslint on touched files 0 (outputs in /tmp/w/). No Playwright, pgTAP, build or whole-repo lint run.
- Blocked - needs tester: `ActionScreen.test.tsx` "4: unsold stock: ..." (P15) ends with `none(/30,000/)`, which also matches the unsold-stock page's rest row "₹1,30,000" (`rest(130000, 3)` in `WHY['a-unsold_stock']`), an amount P5 requires on screen. The entry itself shows no amount (its label check passes). Options: anchor the pattern (e.g. `/(^|[^\d,])30,000/`), or give the "out" entry an amount that no row has.
- Assumptions: a numbers-only stock quantity is shown as given without a sign (no rounding); non-stock entries keep their amount as before; the "customers" sentence is chosen by card type (sales fall), the items sentence for every other type.
- Next: tester (the one assertion above), then builder re-run, orchestrator: step 4 stays unticked until all pass.

#### orchestrator · step 4 · 2026-12-25
- The builder's block is settled: the pattern /30,000/ also met another row's 1,30,000; it is now anchored and still catches the amount on an "out" entry.
- 29 stubbed browser tests, 7 figure-check database tests, 2,925 unit tests pass. The real-tap browser test runs first in CI.
- Next: PR-D; then step 5 by hand on dev.
