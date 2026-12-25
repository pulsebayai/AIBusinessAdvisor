# Plan: Classic dashboard (07)
Spec: ./spec.md · Status: approved (Raja, 2026-12-25, project chat: "please approve all your default recommendations", "don't wait for me") · Branch: `claude/project-thread-k8x4ew` for every PR, restarted from main after each merge

| Part | Needs | Can start |
|---|---|---|
| PR-A rupee format and screen logic | nothing | now |
| PR-B database function | 05a's database part merged; schema lock (agreed with step 6: 07 goes before 06) | after 05a |
| PR-C screen | 4b's PR 38 and PR-B merged | now (PR 38 is merged); merge after PR-B |

## Files that change
**T** = tester-owned; the builder never edits these.
- **PR-A:** new `packages/shared/src/{formatRupees,dashboard}.ts`; `packages/shared/src/index.ts`. **T** `formatRupees.test.ts`, `dashboard.test.ts` beside them; `tests/scripts/dashboard-codes.test.ts`.
- **PR-B:** migration M1 and rollback; `packages/shared/src/database.types.ts` (generated); `architecture.md` (one line, with the lock). **T** `supabase/tests/10_dashboard_test.sql`, `10_dashboard_perf_test.sql`.
- **PR-C:** new `apps/mobile/app/(app)/dashboard.tsx`, `apps/mobile/src/features/dashboard/{DashboardScreen,FigureTile,MonthBars,AmountTable}.tsx`, `useDashboard.ts`; changed `copy.ts`, `navigation/menuItems.ts`. **T** tests beside them, `e2e/dashboard.spec.ts`, `e2e/a11y-dashboard.spec.ts`, and one added menu name in `e2e/a11y.spec.ts`.

## Migrations
M1 `_classic_dashboard.sql`: verbatim copy of `design/m1-classic_dashboard.sql`, numbered above the highest on main; rollback `design/m1-classic_dashboard.down.sql`.

## Interfaces (fixed)
- `formatRupees(value: number)` → `{ short, exact }`. `short` as in AC-8; `exact` = whole rupees with Indian commas. Throws on a value that is not finite.
- `toDashboard(rows)` → `{ asOfDate, figures: Record<code, Figure>, months, ageing, hiddenReason }`. `Figure` = `{ status: 'ok', value, comparison } | { status: 'hidden', text }`. `hiddenReason` is set only when all 13 figures are hidden with the same text. No rows → `null`. A missing or repeated code, or an `ok` row without a number, is hidden as "Not available right now", never 0.
- `comparisonText(value, comparison, unit)` and `reasonText(status, reason)` as in the spec.
- `useDashboard(businessId, refreshKey)` → `{ state: 'loading' | 'ready' | 'none' | 'error', dashboard, retry }`. It loads again when `refreshKey` (Today's `lastSuccessAt`) changes; 'none' = no rows.
- `formatFigureDate('2026-12-24')` → `{ day: '24 Dec 2026', month: 'December' }`.

## Steps
Per step: the tester commits failing tests; the builder makes them pass; the verifier runs the proof. While fixing, only failed checks are re-run. All 6 commands run once on each PR's last code commit.
- [x] 1. `formatRupees` (AC-8). Proof: its tests, including every rounding edge.
- [x] 2. `toDashboard`, texts (AC-5, 9, 10). Proof: its tests; every reason in the migrations has a text. **Review, open PR-A.**
- [x] 3. M1 (AC-1 to 6). Proof: `10_dashboard_test`; rollback and re-apply give the same schema.
- [x] 4. Speed (AC-7), generated types. **Review, open PR-B.** After merge: compare with `business_metrics` for Nexa on dev; pass the lock to step 6 with the migration number.
- [x] 5. Screen, menu entry, states (AC-11, 12).
- [x] 6. Browser and accessibility (AC-13, 14), on sample answers until PR-B merges. **Review, open PR-C.** Then a regression run on dev, screenshots and one phone check.

## Risks
- **05a changes the method's field names.** AC-4's tests fail, and the split hides rather than showing a wrong figure.
- **Rollback:** the app by an update; M1 by its rollback file. Nothing else reads the function.

## Proof of done
All 14 ACs map to tests in the spec and are green; one green regression run on dev after PR-C.

## Deviations from plan
- **Wording (step 2):** "No change on …" instead of "Same as …", which read badly with "the same date last year". The spec is updated.
- **Review of PR-A (2026-12-25): no Important finding.** Fixed: a repeated or later month is dropped; ageing groups that do not add up to their total are not shown; the code test reads the gates from the definitions; the SQL always returns 13 figures. For PR-B: `10_dashboard_test` also compares the split's reason with the health score's cash reason, and the code test reads the function from the migrations.
- **One pull request for PR-B and PR-C (2026-12-25).** The screen was finished and reviewed while the database part waited for its slot; the deploy applies migrations before the app, so the order holds and the suite runs once.
- **architecture.md:** the line about `classic_dashboard` goes in with 4b's change, which holds the architecture lock.

## Session log
#### planner, architect, designer, tester · spec and plan · 2026-12-25
- Read: step 4's merged migrations and tests, 05a's M1, 4b's PR 38.
- Agreed: step 6 owns tasks, All tasks and All insights; 4b owns the shared page parts; 07 takes the schema lock after 05a, before 06.
- Scratch databases need `jit = off`, as on dev (checked: off, longest run 0.6 s). With it on, step 4's calculation took over 100 s in compilation. [Certain]
- Next: step 1.

#### tester, builder · steps 1–2 · 2026-12-25
- Produced: `formatRupees`, `dashboard` logic and their tests; red first (modules missing), then green.
- One fix to the new code test before it had ever passed: its pattern stopped at the first line of the figure list.
- Wording: "No change on …" replaces "Same as …", which read badly with "the same date last year".
- Next: review, PR-A.

#### tester, builder · steps 5-6, tests for 3-4 · 2026-12-25
- Produced: the screen, its menu entry, component, browser and accessibility tests; `10_dashboard_test` (23) and `10_dashboard_perf_test` (4). PR-A merged as #39.
- State: the screen's tests pass on the web build. The database tests pass on a scratch Postgres 16 with a stand-in for pgTAP, and 22 of the 23 fail there without the function (the other is setup). p95 7.4 ms. pgTAP itself runs only in CI. [Certain]
- Open: compare the split's reason with the health score's cash reason, once 05a's calculation is merged.
- Next: M1 as soon as 05a's database part is merged and the schema lock is free.

#### reviewer, tester, builder · screen and database tests · 2026-12-25
- One Important finding, fixed: `10_dashboard_test` would have failed on days 1 to 9 of a month (no sale yet, so no margin). One sale now falls on the test's day; run with the clock set to seven dates, including 1 January, 1, 31 March and 29 February. [Certain]
- Nits fixed: kept figures end exactly 10 minutes after the last good answer; an owner or accountant who gets no rows goes to Today; a negative margin uses "−"; screen readers hear the loading and whole-screen messages; no current health-score limits is tested.
- Next: M1, after 05a's database part.
- Checked against 05a's open PR 43 on a scratch database: M1 applies after its two migrations as `20261225000800`, all 24 + 4 tests pass, p95 8.6 ms, and the split's reason equals the health score's cash reason. [Certain; pgTAP itself runs in CI]
- Schema lock order (coordinator, 2026-12-25): 05a, 07, 04b, 06a; 03c takes the next free slot when ready.

#### orchestrator · live on dev, wording after the first look · 2026-12-25
- PR 47 merged and deployed. On dev, all 13 figures equal `metric_answer` for the sample company and both ageing sums are exact. [Certain] Raja opened the screen.
- Wording: gross profit now says it uses the cost of the goods sold, because sales less purchases (₹10.8L) looks like a contradiction beside ₹3.8L; the 3-month average note says "figures up to the same day".
