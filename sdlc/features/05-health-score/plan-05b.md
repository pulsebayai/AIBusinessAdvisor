# Plan: Health score screens (05b)
Spec: ./spec-05b.md · Status: approved under the same standing approval as the spec; not reviewed by Raja · Updated: 2026-12-25

| Pull request | Contents | Needs |
|---|---|---|
| PR-A Today section | shared logic, section on Today, points table | nothing: 05a's functions are live |
| PR-B database | `health_screens` migration, access and speed tests | the schema lock, after 04b, 03c and 06a |
| PR-C vital page | the page, feedback, business type, tiles become buttons | PR-B live on dev |

## Files that change
**T** = tester-owned.
- **PR-A:** new `packages/shared/src/health.ts`, exported from `index.ts`; new `apps/mobile/src/features/health/{HealthSection,VitalTile,PointsTable}.tsx`, `useHealth.ts`, `healthText.ts`; changed `apps/mobile/src/copy.ts` (a `health` block), `apps/mobile/src/features/today/TodayScreen.tsx`. **T** `packages/shared/src/health.test.ts`, `tests/scripts/health-codes.test.ts`, `HealthSection.test.tsx`, `TodayHealth.test.tsx`, `e2e/health.spec.ts`, `e2e/a11y-health.spec.ts`; two names in `TodayChecks.test.tsx`.
- **PR-B:** the migration, its rollback, generated types. **T** `supabase/tests/11_health_screens{,_perf}_test.sql`; names in tests that keep exact lists.
- **PR-C:** route `apps/mobile/app/(app)/health/[vital].tsx`; `VitalScreen.tsx`, `useVital.ts`, `Feedback.tsx`, `BusinessType.tsx`; `VitalTile` opens the page. **T** their tests.

## Interfaces (PR-A)
`packages/shared/src/health.ts`, pure, no texts:
- `VITALS = ['cash','margin','collections','stock']`.
- `toHealth(vitalRows, scoreRows)` → `Health | null`; null when no vital is rated, or a row is missing or malformed.
- `Health = { vitals: Vital[4] in VITALS order; score: { value, band, previous: { value, date } | null } | null; rated: number; needed: number; provisional: boolean; heldBy: VitalKey[]; mismatch: boolean; asOf: string }`.
- `Vital = { key, rating: 'healthy'|'watch'|'act_now'|null, points: number|null, figure: { kind: 'rupees'|'percent'|'days', value }|null, why: Why }`.
- `Why` = `{ code, basis?, …numbers }`:
  - Cash: `no_cash`; `short_of_bills {cash, due}` (due = overdue + due in 7 days − unmatched payments); `close_to_bills {due}` (due before unmatched payments); `cash_ok`.
  - Margin: `no_margin`; `margin_down {points}`; `margin_steady` (change within 0.5); `margin_up {points}`.
  - Collections: `overdue_share {percent}`; `debtor_days_up {percent}`; `collections_ok {pace: 'same'|'faster'|'unknown'}`.
  - Stock: `unsold_share {percent}`; `stock_days_up {percent}`; `stock_ok {pace}`.
  - Not rated: `being_checked`, `waiting_for_tally` (reason `too_old`), `updating`, `cash_only`, `no_comparison`, `supplier_due_dates`, `untracked_suppliers`, `customer_bills` (G1 reasons), `item_costs` (G3, G4), `not_enough` (anything else).
  - `basis` is `last_year`, `prev_3m` or `none`. `pace` is `faster` when days fell by more than the Watch limit's size (15% debtors, 20% stock) and `unknown` when basis is `none`.
- `mismatch` = the points do not give the score: `round(sum × 100 / (rated × 25))`. Then `score` is null. Fewer than `needed` rated is not a mismatch.
- `heldBy` = the vitals at Act now, only when the score is 75 or more.

`healthText.ts`: `whyText(why)` → the spec's sentence, from `copy.health`. Amounts through `formatRupees`; percentages whole, margin one decimal, days whole.
`useHealth(businessId | null, refreshKey)` → `{ health: Health | null, loading: boolean }`. Asks for `health_vitals` and `health_score` together, with Today's 10 s limit. Loads again when `refreshKey` (Today's `lastSuccessAt`) changes. On `mismatch`, one more try. On failure, keeps the last answer until it is 10 minutes old, then null. Another business: null at once.
`HealthSection({ health })`. `TodayScreen` shows it in place of the empty box when `health` is not null, and asks only when the header status is `fresh` or `stale`.

## Interfaces (PR-C)
`packages/shared/src/healthDetail.ts`, pure, no texts. Reuses `health.ts`'s row checks (export what is needed; do not copy).
- `toVitalDetail(json: unknown, key: VitalKey)` → `VitalDetail | null`. Null for: not an object (no access), another vital, `method_version` not 1, malformed.
- `VitalDetail = { vital: Vital; maxPoints: number; provisional: boolean; asOf: string | null; limits: Limit[]; history: { date: string; value: number }[]; range: { low, high, unit: 'percent'|'days', confidence, source, sourcePeriod, basisNote } | null; answer: 'right'|'too_harsh'|'too_soft'|null; businessType: 'distributor'|'retailer'|'distributor_retailer'; mayChangeType: boolean; rule: string }`.
- Not rated: `limits`, `history` empty, `range`, `answer`, `asOf` null, `rule` '' whatever the server sent (AC-10).
- `Limit = { rating: 'act_now'|'watch'; test; limit: number; you: number }`, Act now first, numbers from the answer's `limits`, never constants:
  - Cash: `no_cash` first (Act now, limit 0, always there for a rated cash), then `short_of_bills` (limit = overdue + due in 7 days − unmatched), `close_to_bills` (limit = `cash_watch_ratio` × (overdue + due in 7 days)); you = cash. Those two are left out at or below 0. (Review fix B.)
  - Margin: `no_margin` first (Act now, limit 0, you = the margin %; also without a comparison), then `margin_down` twice (`margin_act_points`, `margin_watch_points`); you = fall in points (negative = risen). No `margin_down` without a comparison. (B.)
  - Collections: `overdue_share` twice, then `debtor_days_up` twice; you = percent. Stock: `unsold_share`, `stock_days_up`. The "up" ones only with a comparison above 0. A share whose total is 0 is 0%, as `metrics.rate_vitals` rates it (fix F; was: left out).
  - Wording (fixes D, E, J): "Act now: zero or below. You: ₹47.7L." · "Act now: 0% or below. You: 9.2%." · "Act now: less than ₹53.7L, the supplier bills overdue or due in 7 days after unmatched payments. You: ₹47.7L." · "Act now: debtor days up more than 30%. You: up 8%." · "… stock days up more than 40%. …"; the margin line says "down" for a fall and "up" for a rise; a "you" that still reads as the limit at one more decimal is "just over 25%" / "just under 25%", never "25.00%"; exactly equal stays "25%".
- `history`: malformed or null values left out, sorted by date. The last entry is today's when its date is the as-of date.

`apps/mobile/src/features/health/`:
- `useVital(businessId | null, key, refreshKey)` → `{ state: 'loading'|'ready'|'none'|'error', detail: VitalDetail | null, retry(), reload(): Promise<boolean> }`; one call, `health_detail { p_business_id, p_vital }`, 10 s limit, refresh, 10-minute drop and forgetting exactly as `useHealth` after its review fixes. `none` = server gave null. `reload()` resolves only when the load it started has settled: true for a good answer, false otherwise; a null business resolves false at once (fix A).
- `VitalScreen({ vital })`: same frame as `DashboardScreen` (`useTodayHeader`, `PageHeader`, back to Today, freshness line, error with "Try again"). An unknown name in the address, no access, no business or sales staff: `router.replace('/')`. Header `being_checked` or `not_synced`: no call; the text "Being checked against Tally" / "Waiting for Tally to sync again" matches the header's state.
- `Bars({ items: { key, label, value, shown, spoken, latest }[] })`: horizontal bars, one row per month with its value, as `MonthBars`; `MonthBars` itself is not changed. Fewer than 2 values: no history block, one line "Not enough months yet to show your history.". Zero or negative: value without a bar.
- `Feedback({ detail, businessId, onChanged })`: three buttons as a radio group, `save_health_feedback { p_business_id, p_vital, p_rating, p_answer }`; one request at a time; `AIB71` → `reload()` and "This rating has just changed. Please look again."; any other failure → "We couldn't save that. Try again." and the choice stays open. After `AIB71` the old choices stay disabled until the new rating has arrived; if that load fails, "We couldn't load this rating. Try again." with "Try again" (reloads). A save that finishes after the rating shown has changed does not mark the new rating as answered (fixes A, C). Web: arrow keys move focus between the three without choosing or sending, one tab stop, the group not named twice (labelled by its heading or not at all) (fix H).
- `BusinessType({ detail, businessId, onChanged })`: "Compared with distributors." and for the owner a "Change" button that opens three choices (Distributor, Retailer, Both); `set_business_type { p_business_id, p_type }`, then `reload()`. Failure: same text as feedback. After a good save the choices stay disabled until the new detail arrives; saved but the reload failed → "Saved. We couldn't load the page again. Try again." with "Try again" (reloads); a good change → "Changed." in a polite live region. The current type is selected (`accessibilityState.selected`, `aria-pressed`); "Change" exposes expanded (fixes A, G).
- Range block: cash "There is no sector range for cash: what is enough depends on your own bills." · both types "There is no single range for a business that does both." · none for the sector "No sector range yet."
- `VitalTile` becomes a button (role, the same full label, focus ring) that opens `/health/<vital>`; also for an unrated vital. On the web only its `aria-label` is the tile's visible words in visible order joined by single spaces ("Cash Act now ₹47.7L From your books Your books show …"; axe label-content-name-mismatch, voice control); on Android the label keeps the exact rupee amount (fix I).
- Route `apps/mobile/app/(app)/health/[vital].tsx` renders `VitalScreen` with the address part. No analytics, nothing logged.
- Provisional: "Rules awaiting an accountant's review", as in the section.

## Steps
- [x] 1. Shared logic (AC-3 to AC-8). Tests first; codes read from the merged migrations. Proof: `npx jest packages/shared tests/scripts/health-codes`.
- [x] 2. Section and Today (AC-1, 2, 16, 17, 19). Tests first. Proof: jest on the feature and Today; every earlier Today test passes with only the two added names.
- [x] 3. Browser tests, all commands, reviewer, PR-A.
- [x] 4. PR-B: tests first (AC-10, 13 to 15, 18), then the migration.
- [x] 5. PR-C: page, feedback, business type (AC-9 to AC-14, 17).
- [ ] 6. Live on dev with the sample company; TalkBack check with Raja; then close 05. (Live on dev and regression green, 2026-12-25; TalkBack check open.)

## Risks
- **The section arrives after the header.** The empty box stays until the first health answer, so existing tests hold and nothing blocks; the change is announced politely.
- **Rollback:** each pull request can be reverted alone; nothing else reads them.

## Deviations from plan
- Test files outside the "Files that change" list (tester-owned): `e2e/helpers/health.ts` (`routeHealth`, beside `routeToday`) and `tests/scripts/health-method.test.ts` (drift guard against `r1-health.yaml`).
- `health.ts` exports `HEALTH_METHOD` (version 1 points, bands, Watch limits; review fix), used by `toHealth` and by `PointsTable`'s maximum points. `toHealth` also returns null for any row whose `method_version` is not 1, and treats a server band that does not follow from the vitals shown as a mismatch (the plan's Interfaces named only the score check).
- `useHealth`: the 10-minute limit runs from when a good answer was asked for, by a timer on the shown answer plus an age check on AppState `active`, whether or not another load happens (the plan said "on failure"). A null `businessId` forgets the kept answer (render-time reset on change of `businessId`).
- `TodayScreen` also skips the health calls for header role `sales_staff` (as `DashboardScreen` does).
- `HealthSection`'s "How this is worked out" button passes `aria-expanded={open}` beside `accessibilityState`, because react-native-web ignores `accessibilityState`.
- PR-B: `health_detail` also returns `certification`, so the vital page can say the rules await review (AC-8); found while writing PR-C's interfaces.
- `whyText` `short_of_bills` writes both amounts exactly when their short forms are equal.
- PR-C: `Limit` also carries `ratio` (the answer's `cash_watch_ratio`) on the cash Watch line, because its sentence names it and the limit alone cannot give it back. `health.ts` exports its row helpers (`toVital`, `figureOf`, `MAIN`, `isNumber`, `isObject`, `clean`) for `healthDetail.ts`; not in `index.ts`.
- PR-C: `useHealth.ts` now holds `useKeptAnswer` (load, refresh, 10-minute drop, forget on null business), used by `useHealth` (behaviour unchanged) and `useVital`; it adds `retry` and `reload` (reload keeps the page shown and resolves when its load settles). The three new functions are typed in one place, `vitalRpc` in `useVital.ts`, with one cast until PR-B's generated types replace it. A malformed answer is a load failure (error state); after the 10-minute drop the page shows the load error.
- PR-C wording not fixed by spec or tests (all in `copy.health.page`): limit lines as the orchestrator gave them (stock: "more than 25% of stock value with no sale in 90 days"); "How sure: Likely", "Source: …", "Period: …"; history labels "30 Nov 2026" and "24 Dec 2026, latest"; a business set as both: "Your business is set as both a distributor and a retailer."; "What kind of business is this?" above the three type choices. The cash page has no business-type line (no range for cash); a not-rated page shows the reason only (no provisional line, no type). Choosing the current type closes the choices without a call.
- PR-C review fixes A to J: `apps/mobile/src/ui/Button.tsx` (not in the file list) gains optional `selected` and `expanded` (in `accessibilityState`, and `aria-pressed` / `aria-expanded` on the web only, since react-native-web ignores `accessibilityState`), used by the type choices and "Change". `reload()` also settles when a newer load overtakes its own (with that load's result); a server null counts as not good. The feedback radios are disabled only after `AIB71` until the new rating arrives (not during an ordinary save, which stays one request at a time); "Try again" there reloads and, when good, shows "This rating has just changed. Please look again.". The radio group is named by its heading (`aria-labelledby` on the web, `accessibilityLabelledBy` on Android); on the web the tab stop is the checked answer, else the one last focused, else the first. The margin "you" ends in "points" ("You: down 0.8 points."); a change that rounds to 0 at its decimals stays "no change". Fix F changes the limit lines only; `health.ts`'s Today reason is unchanged (a Watch/Act now share at a total of 0 stays malformed there).

- On the web a tile has no `aria-label`: the browser names it by its visible words. A label with the same words still failed axe, which joins neighbouring texts without a space ("47.7LFrom"). Android keeps the exact rupee amount. The 05b browser tests find tiles by accessible name instead of the attribute.
- PR-B and PR-C go in one pull request: both are ready, and `deploy-dev` applies migrations before the app, so the page never meets a database without its functions.

## Session log
#### planner · 2026-12-25
- Read: spec, Today's code and tests, 07's dashboard screen and hook, 05a's functions.
- Next: tester, steps 1 and 2.

#### tester · steps 1–3 tests first (PR-A) · 2026-12-25
- Read: CLAUDE.md, spec-05b, plan-05b, 05a's merged migrations (`health_vitals`, `health_score`, `rate_vitals`), `packages/metrics/r1-health.yaml`, Today's code and tests.
- Produced: commit 47d8028 (`test: 05b Today health section (red)`): `packages/shared/src/health.test.ts`, `tests/scripts/health-codes.test.ts`, `apps/mobile/src/features/health/HealthSection.test.tsx`, `apps/mobile/src/features/today/TodayHealth.test.tsx`, `e2e/health.spec.ts`, `e2e/a11y-health.spec.ts`, new helper `e2e/helpers/health.ts` (`routeHealth`: page.route for both health calls beside `routeToday`), and the two health names added to `TodayChecks.test.tsx`'s exact list of Today requests.
- State: red before code (modules missing); the builder's commit 5239fc2 then built PR-A against them. The exact red output of that session was not recorded here.
- Assumptions: the "Choices" listed at the top of each test file (e.g. `no_data` reads "not enough", a fall reads "Down 8 since 30 Nov.").
- Next: builder, steps 1–2.

#### tester · review defects, failing tests (PR-A) · 2026-12-25
- Read: the review findings (via the orchestrator), `useHealth.ts`, `TodayScreen.tsx`, `useTodayHeader.ts`, `health.ts`, `healthText.ts`, `HealthSection.tsx`, `copy.ts`, `r1-health.yaml`, `health.lock.json`, the e2e helpers and every spec that stubs `today_header`.
- Produced (commit: see `git log`, `test: 05b review defects (red)`):
  - `packages/shared/src/health.test.ts`: any row (vital, rated or not, or score) whose `method_version` is not 1 → null (8 cases); the band must follow from the vitals shown (healthy ≥ 75 with no Act now, fair ≥ 50, else needs attention), every other band → mismatch (16 cases, incl. H,H,H,Act now = 80 'healthy'); 8 "accepted band" cases are green guards.
  - New `tests/scripts/health-method.test.ts`: `HEALTH_METHOD` exported from `health.ts` equals the yaml (version = latest in `health.lock.json`, points, bands, margin / debtor-days / stock-days Watch limits, no other keys); the copy's points rule and the "1.5 times" sentence equal the yaml (these two are green guards).
  - `TodayHealth.test.tsx`: header polls failing → section there at 9 min 59 s, gone at 10 min after the health answer was asked for; back from background with the clock moved 11 min and no timer fired → no section (9 min control stays green); fresh → being_checked → fresh: old ratings not drawn while the new load is pending or after it fails (a good answer brings it back: green guard); header role `sales_staff` → no health call, across a poll.
  - `HealthSection.test.tsx`: cash 53,65,000 vs due 53,69,641 (both "₹53.7L") → the sentence uses the exact forms for both, in `whyText` and on the tile; different short forms stay short (green guard).
  - e2e: `routeToday` now also answers `health_vitals` / `health_score` with `[]` (`routeNoHealth`, registered first, so `routeHealth` still wins); `today-freshness.spec.ts` and `a11y-freshness.spec.ts` (their own fresh/stale header stubs) call it. No assertion changed.
- State: red run (one jest run of the 5 affected files): 37 failed, 179 passed. Reasons: `toHealth` returns a Health for version ≠ 1 rows and accepts any listed band; `HEALTH_METHOD` is undefined; the section stays at 10 min / after waking (no expiry without a new load); `useHealth` keeps the earlier answer for the same business across a null business; sales staff are asked (1 `health_vitals` call); `whyText` gives "₹53.7L … ₹53.7L". Lint and both typechecks clean. No Playwright or Docker run.
- Assumptions: "10 minutes" counts from when the last good health answer was asked for (as the existing hook test does); a wake-up older than 10 min is judged at the AppState `active` event even though no timer fired; `method_version` must be the number 1 (the string "1" also hides).
- Open issues: (1) no cheap unit test for `aria-expanded` on "How this is worked out": React Native's `View` folds `aria-expanded` into `accessibilityState`, so the host props in Jest never show it; `e2e/health.spec.ts:44` is the proof. (2) `withOne('watch')` in `health.test.ts` (and health-codes' fixed `band: 'fair'`) send a band that becomes a mismatch under the new rule; those tests only read `why` and still pass, so left as they are. (3) The earlier sales-staff test ("sales staff get no rows → the empty box") does not assert the calls, so it stays true and unchanged.
- Next: builder: fix `toHealth` (version, band), export `HEALTH_METHOD` and use it, `useHealth`/`TodayScreen` expiry and same-business reset and sales staff, the exact-rupee case, `aria-expanded`; then the full Jest suite and `npm run test:e2e`.

#### builder · steps 1–2, Today health section (PR-A) · 2026-12-25
- Read: CLAUDE.md, spec-05b, plan-05b, the tester's tests (47d8028), Today's and 07's dashboard code.
- Produced: commit 5239fc2 (`build: 05b Today health section`): `packages/shared/src/health.ts` (+ `index.ts` exports), `apps/mobile/src/features/health/{HealthSection,VitalTile,PointsTable}.tsx`, `useHealth.ts`, `healthText.ts`, the `health` block in `copy.ts`, the section in `TodayScreen.tsx`. (Entry written afterwards, in the review-fix session; that session left no log.)
- State: the step 1–2 Jest tests passed at that commit; the review then found the defects the tester turned into failing tests (3de67f6).
- Assumptions: none recorded.
- Next: reviewer (done), tester (review defects).

#### builder · review fixes, steps 1–2 (PR-A) · 2026-12-25
- Read: CLAUDE.md, plan-05b, the tester's last entry and its tests (3de67f6), `health.ts`, `useHealth.ts`, `TodayScreen.tsx`, `DashboardScreen.tsx`, `healthText.ts`, `HealthSection.tsx`, `PointsTable.tsx`, `r1-health.yaml`.
- Produced: commit after this entry (`build: 05b review fixes`, see `git log`): `HEALTH_METHOD` exported and used (incl. `PointsTable`), version ≠ 1 → null, band rule → mismatch; `useHealth` expiry by timer and on AppState `active`, forget on null business, listeners and timers cleaned up, race guard kept; no health calls for `sales_staff`; exact rupees in `short_of_bills` when the short forms match; `aria-expanded` on "How this is worked out".
- State: `npx jest packages/shared/src/health.test.ts tests/scripts/health-method.test.ts tests/scripts/health-codes.test.ts apps/mobile/src/features/health apps/mobile/src/features/today` → 12 suites, 634 passed (the 37 red cases green). `npm run typecheck` clean; eslint on the changed files clean. Not run: full Jest suite, `test:db`, `test:e2e` (incl. `e2e/health.spec.ts:44` for `aria-expanded`), `build`.
- Assumptions: an answer of "nothing to show" (`toHealth` null) has no expiry to run; a failed load leaves the shown answer to its own expiry.
- Open issues: `aria-expanded` is proven only by `e2e/health.spec.ts:44` (orchestrator to run).
- Next: step 3: full suite, `npm run test:e2e`, reviewer, PR-A.

#### reviewer · step 3 · 2026-12-25
- Read: diff against main, spec-05b.md, plan-05b.md, REVIEW.md, r1-health.yaml, 20261225000600_health_rules.sql
- Produced: 5 findings to fix (4 Important, 1 near-Important), 4 nits; all fixed except N1
- State: done
- Assumptions / open issues: N1 not fixed: a share of 50.4% reads "50%" and can rate Act now ("more than 50%"); the tile's sentence does not state the limit
- Next: verifier

#### verifier (run by the orchestrator) · step 3 · 2026-12-25
- Read: the branch after the review fixes, merged with main
- Produced: lint 0, typecheck 0, Jest 73 suites / 2,542 tests passed, build exit 0; 59 browser tests (health, checks, freshness) passed on the web build with stubbed answers and a made-up session, because this machine has no Docker
- State: PASS locally; the real local stack runs first in CI
- Next: orchestrator: PR, merge when green

#### orchestrator · step 3 · 2026-12-25
- Produced: PR 54 merged with every check green, and deployed to dev (run 51764449634)
- Mistake: the green run was on a base three commits old. Main already had 04b's button on Today, so two tests failed on main (`TodayConnection.test.tsx` lists the exact requests; `a11y-health.spec.ts` counted one button). The app was not affected. Both repaired in PR 56
- Rule from now on: merge current main into the branch, wait for green on that commit, then merge
- 05a: full dev regression run 51760622286 green, including `tests/hosted/health.hosted.ts`
- State: done
- Next: tester and builder: PR-B (step 4), when the schema lock arrives

#### tester · step 4 tests first (PR-B, database) · 2026-12-25
- Read: CLAUDE.md, spec-05b, plan-05b, design/m3-health_screens.sql and its rollback, 08_health_access/rules/perf/record tests, fixtures/health/business-h.psql, 04a's metrics job (kept dates), 07_metrics_access_test.
- Produced (commit: see `git log`, `test: 05b health screens pgTAP (red)`):
  - New `supabase/tests/11_health_screens_test.sql` (53 tests; on hosted 12 run, 41 skip): table shape, RLS on, no policy, owner-only ACL, FKs (business, mapping_state, user cascade; method), primary key; the three functions' shape (definer, empty search_path, EXECUTE authenticated only); API roles refused on the table and anon/service_role on the functions (AC-15); health_detail per vital against business H's hand-worked ratings, its 19 keys, rule and limits; health_detail = health_vitals for all four vitals in the base and 4 changed states; who reads (owner, accountant; staff, non-member, member of another business null); history (AC-11: order, null left out, business rows of this business only, nothing after the as-of date); ranges (AC-12: by type, none for cash and distributor_retailer, never change a rating); feedback (AC-13: save, overwrite, per person / vital / rating / business, AIB71 incl. an unrated vital, 22023); unrated vitals give the reason only (AC-10, 5 causes, answer stored but not given); business type (AC-14: owner only, range changes, ratings and score do not, null refused); purge via cdm.purge_link after consent withdrawal, business delete, user delete.
  - New `supabase/tests/11_health_screens_perf_test.sql` (4 tests): AC-18 health_detail, each vital 200 timed calls as the owner at x20 (08_health_perf_test's company), p95 < 50 ms.
  - `07_metrics_access_test.sql` test 11: the four health_feedback foreign keys added to the exact list (Raja's approval of 25 Dec); nothing else changed.
- State: red on t1 (migrations without the draft): main 51 fail / 2 pass, perf 2 fail / 2 pass; reasons 42P01 (no health_feedback), 42883 (no health_detail / save_health_feedback / set_business_type), null shapes. Green before code by design: test 12 (rating functions read neither health_feedback nor benchmark_range) and test 13 (setup); perf tests 1–2 (setup). Green on w2 (all migrations + the draft): 53/53, perf 4/4 (p95 about 12–17 ms per vital), 07_metrics_access 65/65; hosted simulation (`app.test_target = hosted`) 53 ok (41 skipped) and 4 skipped. Also run on w2, unchanged and green: 01_schemas, 08_health_access, 09_connection_access; 06_cdm_shape only its known cron 91–92. Not runnable on this scratch (dblink stub, vault, pgTAP version): 02_rls_isolation, 05_replica_isolation, 06_cdm_purge, 09_consent.
- Assumptions: a null business type may be refused with any error code (spec names none; the draft gives 42501); history length is what 04a keeps (D + 13 month-ends), not cut by health_detail itself.
- Open issues (draft, no defect against an AC): (1) set_business_type(null) raises 42501, not 22023; (2) health_detail still returns rule, limits and max_points for an unrated vital (the page must show the reason only, AC-10); (3) a business cannot be deleted while it has app.source_consent rows (restrict FK, existing), so the business-delete purge test deletes consent first.
- Next: builder: add the draft as a migration when the schema lock arrives, generated types, then `npm run test:db`.

#### tester · step 5 tests first (PR-C, vital page) · 2026-12-25
- Read: CLAUDE.md, spec-05b (AC-8 to 14, 16, 17, 19, "Vital page"), plan-05b "Interfaces (PR-C)", design/m3-health_screens.sql (with `certification`), r1-health.yaml, `health.ts`, `useHealth.ts`, `DashboardScreen` and its test, `TodayHealth.test.tsx`, the e2e health helpers and specs.
- Produced (commit: see `git log`, `test: 05b vital page (red)`):
  - New `packages/shared/src/healthDetail.test.ts` (60 tests): `toVitalDetail` for the four vitals with hand-worked limits and "you" values (the vital equals what `toHealth` reads for the same row), limits read from the answer (other numbers move every line; missing or non-numeric limit → null), boundaries (cash limit at or below 0 left out, margin risen = negative, on-the-limit values, no comparison, comparison 0, total 0), null for null / non-object / other vital / method_version ≠ 1 / 13 malformed shapes, not rated drops limits, history, range, answer, as-of and rule whatever the server sent (7 causes), history sorted with null and malformed entries left out (0 and negatives kept).
  - New `apps/mobile/src/features/health/VitalScreen.test.tsx` (55 tests, harness as `TodayHealth.test.tsx` and `DashboardScreen.test.tsx`): content of a rated page per vital (points, date line, "What would change it" lines, history, range with source, period, "Likely", note, info line, "Compared with distributors."), full rule closed, provisional line, fewer than 2 history values, range variants (cash, both, none, retailer), not rated (4 causes, nothing else drawn even if sent), loading, error and Try again, 10 s limit, malformed, Today failing, no access / sales staff / no business / access removed / 5 unknown address names → `router.replace('/')` without a call, header being_checked / not_synced without a call; refresh at the poll, 10-minute drop (failing refresh, Today failing, back from background at 11 and 9 min), access gone at a refresh, header turning being_checked; feedback (each answer, change, AIB71 reload and message, 3 failures keep the choice open, double tap and a second answer while saving send one request, accountant); business type (owner change and new range at once, rating unchanged, "Both", failure, accountant without Change); nothing logged.
  - `HealthSection.test.tsx`: the one "tiles are not buttons yet" test replaced by: 5 buttons, each tile's read-out item is the button with its full label; each tile opens `/health/<vital>` by `router.push` or `navigate` (never `replace`); an unrated tile too (3 tests + 4 cases). `expo-router` mocked in this file. Header comment updated. Nothing else changed.
  - `e2e/a11y-health.spec.ts`: the PR-A tile test now expects role button and 6 buttons in Today's body (4 tiles, "How this is worked out", "Check your Tally connection"); new "vital page a11y" block: axe, 320 px and 200 % text on a rated page with range, cash and a not-rated page; focus on the title by address; tile → page by keyboard with focus on the title; one radio group of 3; Back, the answers and Change ≥ 44 px; an answer chosen with Enter.
  - `e2e/health.spec.ts`: new "vital page" block (from a tile with nothing but the name in the address, by address, not rated by address, unknown name → Today, save and change an answer, AIB71, failed save, business type change) and signed-out redirect. `e2e/helpers/health.ts`: `routeVital`, `vitalDetail`, `notRatedDetail` (page.route for `health_detail`, `save_health_feedback`, `set_business_type`).
  - `supabase/tests/11_health_screens_test.sql`: the exact key list now has 20 parts with `certification` (test 16, description updated), and `pg_temp.same` also compares `certification` with `health_vitals`.
- State: red as expected. `npx jest packages/shared/src/healthDetail.test.ts apps/mobile/src/features/health`: 3 suites failed; healthDetail and VitalScreen cannot find `./healthDetail` / `./VitalScreen` (missing modules); HealthSection 6 failed (no button for a tile, 1 button instead of 5), 53 passed. With a throwaway stub screen outside the repo, all 55 VitalScreen tests fail on assertions (no harness error); two that were green on the stub were tightened. With a throwaway `toVitalDetail` outside the repo, the 60 shared tests pass, so the hand-worked numbers are consistent. pgTAP on w2 (draft with `certification`): 53/53. eslint clean apart from the two unresolved imports; `tsc -p tsconfig.tests.json` clean. No Playwright or Docker run.
- Assumptions: page title = the vital's name; limit lines start "Act now:" / "Watch:" (spec example); "Act now first" per test (collections: overdue act, watch, then debtor days act, watch); a present but malformed range or an unknown business type makes the answer malformed; a malformed answer shows the error or goes to Today; after the 10-minute drop the page shows the load error (as the dashboard); feedback buttons are role radio, in one radiogroup, named Yes / Too harsh / Too soft; a type choice saves at once; history values read as the figure ("52 days"); the retailer range line contains "retailer" and "0 to 9 days"; "Compared with retailers" after the change.
- Open issues (copy not given by spec or plan, asserted by behaviour only): the wording of limit lines other than "Watch: more than 25% overdue. You: 30%.", the retailer and percent range lines, the "Compared with" line for a business that does both, history row labels, title text. Enter on a react-native-web radio may need explicit key handling.
- Next: builder: `healthDetail.ts` (+ index exports), `useVital`, `VitalScreen`, `Bars`, `Feedback`, `BusinessType`, the route, tiles as buttons; then the full Jest suite, `npm run test:db` with the migration, `npm run test:e2e`.

#### builder · step 5, vital page (PR-C) · 2026-12-25
- Read: CLAUDE.md, plan-05b (Interfaces PR-C, last tester entry), spec-05b "Vital page", design/m3-health_screens.sql, the tester's tests (8f4542a), `health.ts`, `useHealth.ts`, `healthText.ts`, `DashboardScreen`, `MonthBars`, `PageHeader`, 04b's consent screens, react-native-web's press handling.
- Produced: commit after this entry (`build: 05b vital page`, see `git log`): `packages/shared/src/healthDetail.ts` (+ `index.ts`), helpers exported from `health.ts`; `apps/mobile/src/features/health/{VitalScreen,Bars,Feedback,BusinessType}.tsx`, `useVital.ts`, `useKeptAnswer` in `useHealth.ts`, limit/range/history texts in `healthText.ts`, `copy.health.page`; `VitalTile` is a button to `/health/<vital>`; route `apps/mobile/app/(app)/health/[vital].tsx`. No migration, `database.types.ts` untouched.
- State: `npx jest apps/mobile/src/features/health apps/mobile/src/features/today packages/shared/src/health packages/shared/src/healthDetail.test.ts tests/scripts/health*` → 16 suites, 849 passed (healthDetail 60, VitalScreen 55, HealthSection incl. the tile buttons). `npm run typecheck` 0; eslint on the changed files 0. Not run: full Jest, `test:db` (needs PR-B's migration), `test:e2e` (incl. Enter/Space on the radios, focus ring, axe on the page), `build`.
- Assumptions: radios answer Space through an `onKeyDown` on web (react-native-web presses only button roles with Space; Enter works for any role); `aria-checked`, `aria-busy`, `aria-expanded` passed beside `accessibilityState`.
- Open issues: the page cannot work on dev until PR-B's migration is live; the e2e and a11y specs are the only proof of keyboard and axe. No test found wrong.
- Next: orchestrator: PR-B migration and types (step 4), then the full suite and `npm run test:e2e`, reviewer.

#### tester · PR-C agreed review fixes, failing tests · 2026-12-25
- Read: the agreed fixes A to J (via the orchestrator), plan-05b "Interfaces (PR-C)", spec-05b "Vital page", `healthDetail.ts`, `useHealth.ts` (`useKeptAnswer`), `useVital.ts`, `VitalScreen.tsx`, `Feedback.tsx`, `BusinessType.tsx`, `VitalTile.tsx`, `healthText.ts`, `copy.health.page`, `metrics.rate_vitals` (20261225000600_health_rules.sql: a total of 0 rates the share `part * 0`), the 05b tests and e2e helpers.
- Produced (commit: see `git log`, `test: 05b PR-C review fixes (red)`):
  - `packages/shared/src/healthDetail.test.ts`: B, the zero lines first (cash `no_cash` limit 0 you = cash, also negative; margin `no_margin` limit 0 you = margin %, also without a comparison) in every cash and margin expectation; F, a total of 0 gives the share lines with you = 0 (also with a part above 0). 2 new tests, 7 changed only by the added lines; the case "rated Watch for an overdue share whose total is 0" stays malformed (renamed only).
  - `VitalScreen.test.tsx`: AC-9 per vital now asserts the agreed words (D: debtor days, stock days, the cash short line; B: zero line first; J: "down 0.8"); 17 new tests: B (2), J (2), E (5: just over, just under, equal, 25.3%, far from a limit), F (2), feedback A (choices disabled until the new rating; reload failing → "We couldn't load this rating. Try again." + Try again), C (save ending after a refresh on return to the app, clock +2 min with no timer, so the save's 10 s limit does not fire), business type G (selected, collapsed/expanded), A (choices disabled until the new detail, "Changed." in a polite live region; saved but not reloaded → "Saved. We couldn't load the page again. Try again." + Try again).
  - `HealthSection.test.tsx`: I, the Android label stays exactly "Cash: Act now. ₹47,73,350. From your books. …" (green guard; web proved by e2e).
  - `e2e/a11y-health.spec.ts`: I, the web `aria-label` of the Cash and Margin tiles equals their visible words in order; H, one tab stop, arrows move focus without checking or saving, Tab leaves the group, the radiogroup has no `aria-label`; G, `aria-expanded` on Change and `aria-pressed` on the three types.
- State: one Jest run of the 3 files: 25 failed, 169 passed. Reasons: `toVitalDetail` has no `no_cash`/`no_margin` lines and leaves out share lines at a total of 0 (9 shared); the page shows "up more than 30%" without "debtor days" / "stock days" and "the supplier bills due after unmatched payments"; "You: 25.00%" instead of "just over/under 25%"; no zero lines, no 0% share lines; radios never disabled after AIB71 and no load-failure message; a late save checks the new rating; Change has no expanded state; the type choices close at once because `reload()` resolves when the previous load's cleanup runs, not with its own load; no "Saved. …" or "Changed." texts. Green guards: J (2), E equal / 25.3% / far (3), Android label (1). eslint on the 4 changed files and `tsc -p tsconfig.tests.json` clean. No Playwright run (H, I, G e2e expected red: 3 tab stops, no arrow handling, `aria-label` = question; tile label = the spoken sentence; no `aria-expanded`/`aria-pressed`).
- Assumptions: E is tested on the overdue share only (one rule in `near`); a negative total is left unasserted (the server divides, the page leaves the line out); the feedback load-failure message sits in the feedback block (exactly one such text and one "Try again" on screen); after AIB71 with a failed load the choices stay disabled until Try again succeeds; "reload resolves false for a null business" is not reachable from the screen and has no test.
- Open issues: the margin unit in "You: down 0.8" ("points" or not) is not fixed by the agreed wording and is not asserted.
- Next: builder: fixes A to J against these tests; then the full Jest suite and `npm run test:e2e` (incl. the 3 new a11y tests).

#### builder · PR-C agreed review fixes A to J · 2026-12-25
- Read: CLAUDE.md, /tmp/fixes.md (A to J), plan-05b "Interfaces (PR-C)" and the last tester entry, the tester's tests (7ec8c29) incl. `e2e/a11y-health.spec.ts`, `metrics.rate_vitals` (20261225000600_health_rules.sql: total 0 → `part * 0`), react-native-web's Pressable, focus and press handling.
- Produced: commit after this entry (`build: 05b PR-C review fixes`, see `git log`): `packages/shared/src/healthDetail.ts` (B zero lines, F 0% at a total of 0; a negative total still leaves the share out); `healthText.ts` (D wording, E just over/under, J direction, margin "points"); `copy.ts`; `useHealth.ts` (`reload()` → `Promise<boolean>`, settles with its own load; false at once without a business and on unmount), `useVital.ts`; `Feedback.tsx` (A lock after `AIB71` + load-failure message and Try again, C a late save does not answer a new rating, H web arrow keys / one tab stop / labelled by the heading); `BusinessType.tsx` (A disabled until the new detail, "Saved. We couldn't load the page again. Try again." + Try again, "Changed." in a polite live region; G); `VitalTile.tsx` (I web label = visible words, Android unchanged); `VitalScreen.tsx` (types); `ui/Button.tsx` (`selected`, `expanded`). No migration, `database.types.ts` untouched, no test path edited.
- State: `npx jest packages/shared/src/health apps/mobile/src/features/health apps/mobile/src/features/today` → 13 suites, 765 passed. `npm run typecheck` 0; eslint on the 10 changed files 0. Not run: full Jest (incl. `apps/mobile/src/ui` after the Button change), `test:db`, `test:e2e` (the H, I, G browser tests are the only proof of arrows, tab stop, `aria-pressed`/`aria-expanded` and the web tile label), `build`.
- Assumptions: see the last "Deviations from plan" item (radios disabled only after `AIB71`, labelled by heading, tab stop rule, "points", overtaken reloads).
- Open issues: none found in the tests.
- Next: orchestrator: `npm run test:e2e` (a11y-health incl. H, I, G), full suite, reviewer; step 5 stays unticked.

#### reviewer, then orchestrator · step 5 · 2026-12-25
- Reviewer: 2 Important (reload resolved too early; limits left out "zero or below") and 8 nits. All taken except N8 (a narrow owner role for the three functions): the access checks sit inside the functions and are tested.
- Orchestrator, small change made directly after the browser run (one code file, two 05b browser test files, separate commits): the web tile name, see Deviations.
- Proof: 28 browser tests (health, a11y-health) passed on the web build with stubbed answers; axe finds nothing on Today or the vital page.
- Next: migration when the schema lock arrives: number it, generate types, remove the local rpc typing, full suite, pull request.

#### orchestrator · step 6 · 2026-12-25
- PR #61 merged (c9d8eb1) with main up to date and every check green on that commit; dev deploy run 51777923913 green.
- First run on Postgres 17 failed one 05b database test: it compared the raw grant text, and Postgres 17 gives the owner one more letter (maintain). The test now compares which roles hold a grant; the table was right.
- One browser-check job was re-run once: its database could not start (port in use) and no test had run.
- One 06b browser check (`e2e/actions.spec.ts`) now finds the Cash tile as a button by its visible words, because the web tile has no `aria-label` any more. It still requires "Act now".
- Dev, read only: the migration is applied, only the owner holds a grant on `health_feedback`, the three functions are open to signed-in users only, the sample company's four ratings and its points (70) are as before.
- Full dev regression run 51781566909 on 314a60b: green.
- Next: TalkBack check with Raja on an Android phone, then close 05. Raja has not reviewed spec-05b or plan-05b.
