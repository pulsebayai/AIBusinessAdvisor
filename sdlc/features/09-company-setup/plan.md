# Plan: Company setup by a platform admin (09)
Spec: ./spec.md · Status: approved (Raja, 2026-12-28, decision card: "Approve as recommended") · Branch: `claude/project-thread-q1uvla` for every PR, restarted from main after each merge

| Part | Needs | Size |
|---|---|---|
| PR-A Tally side | approval | small, no migration |
| PR-B database: role, checks, invitations, job, notice | schema and architecture locks | large |
| PR-C screens | PR-B | medium |

## Files that change
**T** = tester-owned; the builder never edits these.
- **PR-A:** new `scripts/source/company-access.sql` and `.down.sql` (from `design/`); changed `scripts/source/tally-reader-prod.sql` and its `.down.sql` (AC-6), `scripts/db/source-stub.mjs`, `sdlc/releases/README.md`. **T** `fixtures/source/stub-data.sql`, new `supabase/tests/13_company_access_test.sql`.
- **PR-B:** migration M1 and rollback; new `scripts/admin/platform-admin.sql`; `supabase/config.jsonc` (authenticator on); `packages/shared/src/database.types.ts` (generated); `architecture.md`. **T** new `supabase/tests/13_{admin_access,invitation,invitation_race,notice,access_job}_test.sql`; hosted auth-settings check.
- **PR-C:** new `apps/mobile/app/(app)/platform.tsx`, `apps/mobile/src/features/platform/*`; changed `TodayScreen.tsx`, `NoBusinessScreen.tsx`, `ConsentScreen.tsx`, `menuItems.ts`, `copy.ts`. **T** tests beside them, `e2e/platform.spec.ts`, `e2e/claim.spec.ts`, and the consent tests that gain one step (each change listed for Raja first).

## Migrations
M1 `_company_setup.sql` (PR-B), numbered above the highest on main: extension `http` in private schema `notice_http`, role `access_admin`, the 4 tables, the functions and job `aiba-access`. The architect writes its exact text to `design/` before step 5; the builder copies it.

## Steps
- [x] 1. **Spike, no commit to source:** send one signed SES request from local Postgres with `http` to a stub address and check the signature against Amazon's published example. Stop and ask Raja if it fails.
- [x] 2. Tally side: tests, then the scripts (AC-1 to 6). **Review, open PR-A.**
- [ ] 3. Architect: M1 text and rollback in `design/`, tried on a scratch database.
- [ ] 4. Tests for role, checks, invitations, claim (AC-7 to 15, 19), seen failing.
- [ ] 5. M1 tables and functions until step 4 passes.
- [ ] 6. Notice and job (AC-16, 18, 20). Rollback and re-apply give the same schema. **Review, open PR-B.**
- [ ] 7. Authenticator set-up and the admin page (AC-21, 22).
- [ ] 8. Code entry and the company card on the consent page (AC-13, 17). **Review, open PR-C.**
- [ ] 9. Regression run on dev; phone check with TalkBack.
- [ ] 10. After release: Raja's one-time steps, then the trial with a test Tally company.

## Risks
- **The policies change on the live Tally sync database.** The script waits at most 5 seconds for its lock, changes everything or nothing, and touches only the production reader's policies. Its rollback leaves that reader seeing nothing until `tally-reader-prod.sql` is run again.
- **Nexa stops copying in production.** AC-20 is tested on the stub first; after the script, one copy run is checked before anything else.
- **Two admins act at once.** Unique indexes and one lock per company; two-session test.

## Proof of done
Every AC maps to a test in the spec and is green; one green regression run on dev after PR-C; the production trial recorded.

## Deviations from plan
- Step 2 also changes `scripts/source/tally-reader.sql`. Its check for production companies read the ids from the production policies, which no longer name any after `company-access.sql`; dev could then have been given a real company unnoticed. It now reads the table too, closed companies included.
- Step 2: `tally-reader-prod.down.sql` refuses as well while the list exists.
- The scripts moved from `design/` to `scripts/source/` instead of being copied, so there is one version.

## Session log
#### planner, architect, designer, tester (main session) · intent, spec, plan drafted · 2026-12-27
- Read: 02, 01c and 04b specs and plans, reader and admin scripts, consent, purge and pull functions, sign-in and consent screens, the sync app's scheduler and engine.
- Produced: these files and `design/company-access.sql` with its rollback.
- Checked: the draft script and rollback on local Postgres 16 with the stub schema and the real reader scripts (F3). Not tried: Supabase, the `http` extension, SES.
- State: draft. Next: Raja's approval, then the roadmap row and both locks, then step 1.
#### architect, tester, builder (main session) · steps 1 and 2 · 2026-12-28
- Step 1 PASS on the local stack: the signature equals Amazon's published example, a signed `http` call with a Hindi name was accepted by a stub that recomputes the signature with Amazon's own library, a wrong key was refused, and a dead address gave up after 3 s (`CURLOPT_TIMEOUT_MS`). A timeout raises, so the sender needs an exception block. Not tried: a call to Amazon itself.
- Step 2: `13_company_access_test.sql` seen failing (69 of 82) without the scripts, then 82 of 82.
- Raja, 2026-12-28: a delegate (such as a CFO) may add people, see and act; only the owner consents. That is feature 10. Here, invitations and the log store the role from the start.
- Next: step 3, M1. Its timestamp must be later than 20261228000100 (certification migration in another branch).
#### reviewer (separate agent), then architect, tester, builder · PR-A · 2026-12-28
- No privilege escalation found. Changed after review: at most 10 companies checked a day and checks logged; `open` also checks dev's list; unlinking is logged; every table lock is taken first and without waiting; the script ends by listing the functions of the sync app that any login can run, for Raja to send before setting the password.
- Kept as is: a company closed by a withdrawal can reopen without a time limit, because an owner may agree again months later. The spec's security table now says so.
- State: 92 of 92 in `13_company_access_test.sql`.
