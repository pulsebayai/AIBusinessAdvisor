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

## Steps
- [ ] 1. Shared logic (AC-1, 3 to 6, 14, 15). Tests first. Proof: `npx jest packages/shared`.
- [ ] 2. Cards on Today (AC-1 to 11, 14, 16). Tests first. Proof: jest on the feature and Today; earlier Today tests pass with only this step's added names.
- [ ] 3. Browser tests (AC-7 to 9, 17, 18), all commands, reviewer, PR-C.
- [ ] 4. Why page (AC-12, 13, 17, 18). Tests first, then all commands, reviewer, PR-D.
- [ ] 5. Live on dev: Nexa's cards by hand on a phone and in the web app; TalkBack check with Raja.

## Risks
- **A tap shown before it is saved** would be a false statement. The screen changes only after the server's answer.
- **Rollback:** each pull request can be reverted alone; the stored actions stay valid.

## Deviations from plan
(none yet)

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
