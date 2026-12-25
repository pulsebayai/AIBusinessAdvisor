# Plan: 04b data-connection
Spec: ./spec.md (approved 2026-12-25; amendment A1 is approved with this plan) · Status: approved (Raja, 2026-12-25, decision card: "Approve plan and test line") · Branch: `claude/project-thread-vj148j`, restarted from main for each pull request

**Order**
| Part | Needs | Can start |
|---|---|---|
| PR-A shared page parts | no lock | on approval of this plan |
| PR-B database | schema and architecture locks. The health score (05a) has them now, and opening bills (03c) asks to be next | when the locks are passed to 04b |
| PR-C screens | built and tested against fixed answers meanwhile; merged after PR-B is live on dev | after PR-A |

If 03c is delayed, 04b's migration can go before it: they share no table or function.

## Files that change
**T** = tester-owned; the builder never edits these.
- **PR-A:** new `apps/mobile/src/ui/PageHeader.tsx`, `apps/mobile/src/navigation/useBackToToday.ts`, `apps/mobile/src/navigation/menuItems.ts`; changed `apps/mobile/src/ui/index.ts`, `apps/mobile/src/copy.ts`, `apps/mobile/src/features/today/TodayScreen.tsx`. **T** `PageHeader.test.tsx`, `useBackToToday.test.tsx`, `menuItems.test.tsx` beside them; `e2e/a11y.spec.ts` (one line, A1-1).
- **PR-B:** migration M1 and its rollback; migration M2 (first wording); `packages/shared/src/database.types.ts` (generated); `scripts/admin/setup-business.sql`; `scripts/admin/link-tally-company.sql` (refuses if a business with real consent wording exists, comment says sample only). **T** `supabase/tests/09_consent_test.sql`, `09_connection_access_test.sql`, `09_data_problems_test.sql`, `09_connection_perf_test.sql`, `tests/scripts/setup-business.test.ts`.
- **PR-C:** new `apps/mobile/app/(app)/{data-connection,consent}.tsx`; `apps/mobile/src/features/connection/{DataConnectionScreen,ConsentScreen,WithdrawSheet,ProblemCard}.tsx`, `useConnection.ts`, `rows.ts`, `problems.ts`; `packages/shared/src/connection.ts` and its export; changed `copy.ts`, `menuItems.ts`, `TodayScreen.tsx`. **T** tests beside them, `packages/shared/src/connection.test.ts`, `tests/scripts/connection-codes.test.ts`, `e2e/data-connection.spec.ts`, `e2e/a11y-connection.spec.ts`.
- **Architect, once 04b holds the lock:** `architecture.md` (spec §Proposed architecture changes).

## Migrations
- **M1** `_data_connection.sql`: verbatim copy of `design/m1-data_connection.sql`; rollback `design/m1-data_connection.down.sql`. It keeps every consent record.
- **M2** `_consent_text_tally_v1.sql`: one insert, `tally-v1`, `is_current`, not reviewed, body from `consent-text.md`. The reviewed wording later comes as its own migration (`tally-v2`) that moves `is_current`.

M1 changes no existing table, function or grant. Checked on a scratch database with Company M: the lists name the two customers with undated bills and the one untracked customer that the 04a fixture plants, are empty when the check passes, and staff see nothing. Giving, withdrawing, repeating, an old version, an unreviewed text, the deletion and the rollback behave as specified.

## Interfaces (fixed; the builder makes no design calls)
- **Database:** exactly the signatures in M1. Error words: `not_allowed`, `not_linked`, `old_version`, `text_not_reviewed`.
- **`PageHeader`** `{ title, titleRef?, freshness?: FreshnessLineProps, onBack }`: a 44 × 44 "Back to Today" button, then the title with role header.
- **`useBackToToday()`** returns `goToday()` = `router.replace('/')`, and handles Android back the same way while the page is open. It works with no history.
- **`menuItems.ts`** exports `MENU_PAGES: { key, label, helper, href }[]`, empty in PR-A. Order comes from the array; Sign out always comes last. PR-C adds "Data connection"; step 7 adds "Classic dashboard" before it.
- **`rows.ts`** `connectionRows(metrics, gates)` returns the seven rows and the duplicates note. `ROW_OF_METRIC: Record<code, row>` covers every code of `r1-metrics.yaml`.
- **`problems.ts`** `problemCards(connection, rows, gates, problems)` returns ordered cards. Every reason code maps to `{ who: 'owner' | 'us' | 'wait', title, body, step }`; an unknown code gives the "We are looking into it" card.
- **`useConnection(businessId)`** loads `data_connection` first, then, only with consent, `business_metrics`, `data_checks` and `data_problems` together. Same 10-second limit, 5-minute refresh and return-to-app refresh as Today. Any failure gives the error state; nothing old is shown as current. Names stay in this state only.
- **Business:** the one Today shows, from `lastBusiness`. None stored: go to Today.
- **Accountant** sees everything except Give and Withdraw. **Sales staff** see the Tally card and "Ask the owner for details", because the figures' states are not theirs to read.
- **Contact:** `EXPO_PUBLIC_SUPPORT_CONTACT`. Empty: no consent button (A1-5). Local and CI use a `.test` address.

## Steps
Per step: the tester commits failing tests and logs why they fail; the builder makes them pass; the verifier checks. At most 3 fix attempts.

**PR-A shared page parts**
- [x] 1. Page header, back to Today, Today's menu from the list, the one test line. Proof: new tests; every existing test passes; Today looks the same.

**PR-B database**
- [x] 2. M1 tables, role and rights. Proof: `09_connection_access_test`: every role against every table and function; a published text cannot change or be deleted; `consent_writer` can change nothing but a withdrawal.
- [x] 3. Give and withdraw, end to end with the test source. Proof: `09_consent_test`: AC-1 to AC-6. Two sessions agree at once; a second session agrees while the deletion runs.
- [x] 4. Lists and speed. Proof: `09_data_problems_test` on Company M and its variants, both limits, over 10 names, another business; p95 under 50 ms on the large company.
- [x] 5. M2, setup script, generated types. Proof: the wording equals `consent-text.md`; the script creates a business without consent and stops on a second run.
- [x] 6. Review, pull request, merge, check on dev: Nexa still reads "given" and all its figures are unchanged. Architecture rows, then pass the locks on.

**PR-C screens**
- [x] 7. Row and problem logic. Proof: codes are read from the migrations and `r1-metrics.yaml`; a missing one fails (AC-7, AC-8, AC-11).
- [x] 8. Data connection screen, menu entry, link or button on Today. Proof: a test per state (AC-12); no name in logs, address or error reports (AC-10).
- [x] 9. Consent page and withdraw sheet. Proof: the button waits for the text; two taps send one request; old version reloads; "Keep my data" has first focus.
- [x] 10. In the browser: agree, withdraw, agree again on a separate test business; axe and keyboard at two widths. On hosted dev these use fixed answers, so no made-up business reaches the replica job.
- [ ] 11. Review, pull request, merge, regression run on dev, screenshots for Raja, one TalkBack check on a phone.
- [x] 12. Fresh emailed code before consent (spec A2), after the schema lock comes back: tests, then the migration replacing `give_consent`, the code step on the consent page, an architecture row. Proof: AC-A2-1 to AC-A2-5; the page is tried in a browser against the real local sign-in and the user stays the same.

## Risks
- **Consent and deletion** are the parts that must not be wrong. Mitigation: they are tested through the real three jobs, not by setting rows by hand.
- **03c changes what B2 and B4 mean.** Texts for `opening_bills` and `no_bill_tracking` are re-read before PR-C merges. Advice to switch on bill-by-bill tracking is not shipped before 03c is live and tried in Tally.
- **Clash on Today** with 05b and step 6. Mitigation: 04b touches three lines there; whoever merges second rebases.
- **The wording is not reviewed when this ships.** Real businesses then see "We are still preparing this step", which blocks the first real pilot, not this feature.
- **Rollback:** the app part by an update; M1 by its rollback file, which keeps consent records.

## Proof of done
AC-1, 5, 6: step 3 · AC-2, 3, 4, 10: steps 2, 3, 4, 8 · AC-7, 8, 11: step 7 · AC-9, 14: step 4 · AC-12: steps 8, 9 · AC-13: steps 10, 11 · AC-15: every pull request. All six commands green before each merge.

## Decisions
1. The read functions belong to `postgres`, as in 04a; only the two writes belong to `consent_writer`.
2. Owner actions are refused by the database, not only hidden in the app.
3. Roles: as in 04a, the main session plays each role in separate `test:`, `build:` and `plan:` commits, and the reviewer is a separate read-only agent.

## Deviations from plan
- `scripts/admin/consent-text-sql.mjs` (new) generates M2 from `consent-text.md`; a test fails when they differ.
- `09_connection_perf_test.sql` is part of `09_data_problems_test.sql`. The admin scripts are tested in `09_admin_scripts_test.sql` and `tests/scripts/admin-scripts.test.ts` (instead of `setup-business.test.ts`), because pgTAP runs in a container that sees only its own folder.
- The screens take the business from the first row of `today_header`, as Today does, instead of a stored last business.
- `e2e/helpers/connection.ts` (new) and one line in `playwright.config.ts` (a `.test` contact address for the test build).
- `data_problems` was first written with a subquery per voucher and ran into the time limit; it now joins as `calc_gates` does. Worst case on a clean database 35 ms p95 (limit 50). Tables full of deleted rows slow it down: watch this number in CI.
- Today's button reads "Check your Tally connection" in every state (stronger when something is missing). Two older browser tests require the same keyboard stops by name in every state, so the second name "Data details" was dropped and the tests stay unedited.
- Review (2026-12-25): the M1 rollback keeps wording that a consent record names; `link-tally-company.sql` refuses on a database without the test users; the buttons to the consent page need a contact address.
- PR-B and PR-C are one pull request: the screens were finished before the lock came free, and `deploy-dev` applies migrations before it publishes the app, so the order the plan wanted still holds.

## Session log
#### planner + architect · plan drafted · 2026-12-25
- Read: spec, Today, menu and navigation code, the merged migrations, the tests that list exact names.
- Checked: M1 and its rollback on a scratch database, see Migrations.
- State: draft. Next: Raja's approval, then step 1.

#### tester, builder, verifier (main session) · step 1 · 2026-12-25
- Tests first: 3 new files failed for the missing modules, then passed. No other test changed except the approved line in `e2e/a11y.spec.ts`.
- Proof: lint, typecheck and build clean; Jest 1,900 of 1,900. Database and browser suites run in the pull request.
- Raja, 2026-12-25 07:50 UTC: "please approve all your default recommendations", "don't wait for me". Later steps follow the recommended option and report it; anything irreversible, costly, on production or a change to an approved rule is still asked.
- Next: PR-A merge; then PR-C logic (step 7) while PR-B waits for the locks.

#### tester, builder, verifier (main session) · steps 2 to 5 and 7 to 10, not merged · 2026-12-25
- Database (local, M1 and M2 applied by hand): access 18, consent 27, lists and speed 19, admin scripts 13, all pass. Consent runs through the real copy, mapping and metrics jobs. Migration files stay out of the branch until 04b holds the schema lock.
- Screens: lint and typecheck clean, Jest 2,063 of 2,063, browser 15 of 15 plus sign-in, including agree, withdraw and agree again on a separate company in the real local database.
- Next: independent review; then PR-B when the lock is free (order: 05, 07, 04b), then PR-C.

#### architect, builder (main session) · wording change before merge · 2026-12-25
- Raja, 2026-12-25 09:22 UTC: production stays in the organisation that Claude is connected to. The "who can see it" part now names Claude and Anthropic; one lawyer question and one fact to confirm added. M2 regenerated by its script; done before the merge because a published wording cannot change.
- Raja, 2026-12-25 09:21 UTC: a fresh emailed code before an owner gives consent. Separate small change after 04b is live. Checked on the server from the time of the last code entry in the sign-in token; withdrawing needs no code.

#### verifier · step 6, live on dev · 2026-12-25
- PR 52 merged and deployed. On dev: both migrations applied, the sample company still has its one open consent (`dev-sample-1`) and the same 377 figures (same fingerprint before and after). [Certain] Locks passed to 03c.

#### tester, builder · step 12, waiting for the schema lock · 2026-12-25
- Red first: 6 of 11 checks in `09_fresh_code_test` failed on the old function, then all passed. The two older database tests that agree now sign in with a fresh code; one line each, no check changed.
- `EmailCodeForm` was taken out of the sign-in screen and is used by both; the sign-in tests are unedited and pass.
- In a browser against the real local sign-in: a sign-in one hour old is refused, a wrong code is refused, the right one agrees for the same user, and withdrawing needs no code.
- Found and fixed: "Go back" and agreeing again within a minute hit the one-email-a-minute limit; the page now keeps using the code already sent.
- The migration gets its final number when the lock is back (order: 03c, 06a, then this).

#### verifier · step 11, regression on dev · 2026-12-25
- Run 51767150334 on `2beee67`: every job green (hosted checks, database, browser, smoke). [Certain] Open in step 11: Raja's TalkBack check on a phone.
- Raja chose the contact address (2026-12-25 10:22 UTC). It is a setting in two places: repository variable `SUPPORT_CONTACT` for the web build, EAS `development` variable `EXPO_PUBLIC_SUPPORT_CONTACT` for Android.

#### verifier · step 12, live on dev · 2026-12-25
- PR 59 merged and deployed. On dev: migration 20261226000401 applied, `give_consent` belongs to `consent_writer` and asks for a fresh code, signed-in users only, the sample company's consent unchanged. [Certain] Both locks passed to 05b.
