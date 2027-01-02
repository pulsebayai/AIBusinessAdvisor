# Plan: Staging and production readiness (01c)
Spec: ./spec.md · Status: approved (Raja, 2026-12-25, default recommendations) · Branch: `claude/project-thread-huih1f` · Locks: none held, none needed

## Files that change (PR 1)
- **Tester:** `supabase/tests/08_release_scripts_test.sql` (new; skipped when `app.test_target` = hosted), `tests/scripts/{preflight,db-guard,purge-test-data}.test.ts`, `tests/scripts/{staging-marker,release-migrate}.test.ts` (new), `tests/governance/workflows.test.ts`, `tests/hosted/lib/{hosted-env,admin-target}.test.ts`, `tests/hosted/lib/hosted-env.ts`, `e2e/helpers/target.ts`, `e2e/hosted/sentry-canary.spec.ts`
- **Builder:** `scripts/source/tally-reader.sql`, `scripts/source/tally-reader-prod.sql` + `.down.sql` (new), `scripts/admin/{link-business,mark-staging}.sql` (new), `scripts/db/source-stub.mjs` (stores the new scripts verbatim in `stub_admin.reader_script`), `scripts/hosted/{preflight,db-guard,purge-test-data}.mjs`, `scripts/hosted/staging-marker.mjs` (new), `scripts/release/migrate.mjs` (new), `.github/workflows/regression.yml`, `.github/workflows/deploy-staging.yml` (new), `sdlc/releases/README.md`, `sdlc/releases/_template.md`

## Migrations
None.

## Steps
- [x] 1. SQL scripts (AC-1 to AC-6). Proof: `08_release_scripts_test.sql` and all `05_*` files.
- [x] 2. Target guards (AC-7 to AC-11). Proof: the named Jest files.
- [x] 3. Workflows (AC-12, AC-13). Proof: `workflows.test.ts`.
- [x] 4. Release script (AC-14 to AC-17). Proof: `release-migrate.test.ts`.
- [x] 5. README, full suite, review, PR.
- [x] 6. PR 2: app releases (AC-18 to AC-21): `apps/mobile/eas.json`, `scripts/hosted/check-eas-env.mjs`, `.github/workflows/release-app.yml` (new), README, template; tests `tests/governance/{eas-config,release-app}.test.ts`, `tests/scripts/{check-eas-env,publish-web}.test.ts`. Includes the web thread's branch (PR 49). Merge after the EAS quota resets (2027-01-01).
- [x] 6b. Nexa first in production (AC-22, AC-23): `scripts/source/tally-reader{,-prod}.sql`, `scripts/admin/setup-production-sample.sql` (new), `scripts/db/source-stub.mjs`, `fixtures/source/stub-data.sql`, README.
- [x] 6c. Production database release from GitHub (AC-24 to AC-28): `scripts/release/release-db.mjs` (new), `migrate.mjs` (three helpers exported), `.github/workflows/release-db.yml` (new), README. Proof: `tests/scripts/release-db.test.ts`, `tests/governance/release-db.test.ts`.
- [ ] 7. After Raja creates staging: first deploy, full run green, evidence stored.

## Decisions
- Role names stored in the stub: `tally-reader-prod.sql`, `tally-reader-prod.down.sql`, `link-business.sql`, `mark-staging.sql`.
- `migrate.mjs` exports `run({ argv, env, io, exec })` for tests: `io.isTTY`, `io.print(text)`, `io.ask(question, { hidden })` → Promise<string>; `exec(cmd, args)` → `{ status, stdout, stderr }`. `run` resolves to the exit code. All git, psql and supabase calls go through `exec`; the CLI is called as `npx --no-install supabase …`. The marker query is `select to_regnamespace('aiba_env_staging') is not null` (`t`/`f`).
- `staging-marker.mjs` exports `check(env, exec)` → `{ code, lines }` with the same `exec` shape.

## AC → test map
| AC | Tests |
|---|---|
| 1–4 | `supabase/tests/08_release_scripts_test.sql` (AC-1/2/3/4 blocks; plus all `05_*`) |
| 5 | `08_release_scripts_test.sql` (link-business block) |
| 6 | `08_release_scripts_test.sql` (mark-staging block) |
| 7 | `tests/scripts/preflight.test.ts` (`01c AC-7`) |
| 8 | `tests/scripts/db-guard.test.ts` (`01c AC-8`) |
| 9 | `tests/scripts/staging-marker.test.ts` |
| 10 | `tests/scripts/purge-test-data.test.ts` (`01c AC-10`) |
| 11 | `tests/hosted/lib/{hosted-env,admin-target}.test.ts` (`01c AC-11`) |
| 12 | `tests/governance/workflows.test.ts` (`01c AC-12`, changed AC-10 env assertion) |
| 13 | `tests/governance/workflows.test.ts` (`01c AC-13`) |
| 14–17 | `tests/scripts/release-migrate.test.ts` |
| 22, 23 | `supabase/tests/08_release_scripts_test.sql` (AC-22, AC-23 blocks) |
| 18 | `tests/governance/eas-config.test.ts` |
| 19 | `tests/scripts/check-eas-env.test.ts` (`01c AC-19`) |
| 20, 21 | `tests/governance/release-app.test.ts`; the caller test in `tests/scripts/publish-web.test.ts` |
| 24–27 | `tests/scripts/release-db.test.ts` |
| 28 | `tests/governance/release-db.test.ts` |

- Raja, 2026-12-25: Android first, iPhone later. No iOS work in 01c; `_template.md` marks the iOS checks as deferred for R1. **Flag for architecture.md** (lock with 05): policy 3(c) reads "real device, Android; iOS from the first iPhone release".

## Deviations from plan
- Builder (steps 2 and 4): the `exec` shape gains an optional third argument `opts` (`{ env }`), so psql gets the connection through PG* environment variables, not argv; the test fakes ignore it. `staging-marker.mjs` also exports `markerQuery`, `pgEnv`, `MARKER_SQL` and `spawnExec` (`migrate.mjs` reuses the marker query). `migrate.mjs` `run` takes an optional `which(cmd)` (the CLI passes a PATH lookup) so a missing psql is refused plainly before the URL prompt; tests pass none.
- Builder (step 3): `deploy-staging.yml` sets `E2E_TARGET: staging` at workflow level, so `db-guard.mjs`, `staging-marker.mjs` and the guard inside `check-drift.sh` all see it.
- Builder (step 5 part): `sdlc/releases/README.md` Purge how-to now names the staging purge; "until Maestro in 01c" reads "proposed 01d".
## Session log

#### tester · failing tests for steps 1–4 (AC-1 to AC-17) · 2026-12-25
- Read: CLAUDE.md (+ product, architecture, roadmap), intent, spec, plan; `source-stub.mjs`, `05_replica_isolation_test.sql`, `stub-data.sql`, the hosted guards, `regression.yml`, `deploy-dev.yml` and their tests.
- Produced (commit: see `git log`, prefix `test: 01c`): new `supabase/tests/08_release_scripts_test.sql` (70), `tests/scripts/{staging-marker,release-migrate}.test.ts`, `tests/scripts/helpers/{run-with-exec.mjs,exec-harness.ts}`; additions to `preflight`, `db-guard`, `purge-test-data`, `hosted-env`, `admin-target`, `workflows` tests; `fixtures/source/stub-data.sql` (reader_script name check widened to the 4 new names); AC-11 implemented in `tests/hosted/lib/hosted-env.ts` + `e2e/helpers/target.ts`, AC-12 canary skip in `e2e/hosted/sentry-canary.spec.ts`; spec "Test strategy"; AC → test map.
- Red runs: pgTAP 08: 46 of 70 fail (scripts not stored in the stub, so no production role/policies/marker/link; refusal checks fail). Jest: 75 fail (staging-marker.mjs and migrate.mjs missing; preflight refuses staging full/deploy; db-guard and purge refuse non-dev refs; workflows: no staging-marker step, purges `--target dev` without SUPABASE_REF, envs `dev`, no deploy-staging.yml). AC-11: 3 red before my hosted-env/target change, green after.
- Green before code (by design): 08's session/setup plumbing and invariance checks (AC-2 "dev unchanged", AC-3 "changed nothing", AC-4 after-down equality, "no marker left", "refused runs created no business"); preflight "staging + full/deploy with the dev ref → refused" (refusal kept); purge "`--target dev` unchanged"; db-guard/hosted-env/admin-target "other targets unchanged"; workflows: staging full job set, dev envs/APP_ENV, e2e-after-prepare, prod + full has no secret job, canary skip (implemented here).
- Existing assertions changed (spec allows; each marked `01c`): preflight staging + full and staging + deploy moved from refused to allowed; workflows full-mode job environment = target; purge regexes accept the run's target (resolved value asserted per target in `01c AC-12`).
- Validated satisfiable: 08 went 70/70 with throwaway prototypes loaded into the stub (not committed; stub rebuilt after); staging-marker and migrate tests 48/48 against throwaway prototypes in a scratch copy.
- Assumptions (spec silent): AC-3 overlap is read from policy quals on `tally_companies`; the empty-list error may be any raise but not a syntax/uuid error; "sample" is matched in any letter case; migrate's confirmation prompt contains "apply to"; git checks are `status`/`diff`, `fetch`, then `merge-base --is-ancestor HEAD origin/main` or `branch -r --contains`; the history check uses `migration list` or `supabase_migrations.schema_migrations`; workflows: purge steps carry `SUPABASE_REF` (vars) and `E2E_TARGET`; the marker step is the first DB-URL step after db-guard and gets `E2E_TARGET`; deploy-staging has no app job in PR 1.
- Builder needs: `source-stub.mjs` storing the 4 scripts by those names; `tally-reader.sql` gains the production-list check; nothing else outside the plan's builder list.
- Next: builder, steps 1–4.

#### builder · steps 1–4 (AC-1 to AC-17) + releases README · 2026-12-25
- Read: CLAUDE.md (+ product, architecture, roadmap), intent, spec, plan incl. the tester's handoff; the tests of 6c48c6e; existing reader/admin scripts, guards, `regression.yml`, `deploy-dev.yml` (not touched), `check-drift.sh`.
- Produced: 3134983 step 1 (`tally-reader-prod.sql` + `.down.sql`, production-list check in `tally-reader.sql`, `link-business.sql`, `mark-staging.sql`, `source-stub.mjs` stores the 4 scripts); 6401647 step 2 (`preflight`, `db-guard`, `purge-test-data` staging rules; new `staging-marker.mjs`); 66624ac step 3 (`regression.yml` staging full, new `deploy-staging.yml` preflight → migrate → drift); 25528a2 + f6c2581 step 4 (`scripts/release/migrate.mjs`); dfcb315 `sdlc/releases/README.md` (staging row, staging deploy/full-run how-to, production migration how-to; names only).
- State: pgTAP 08 70/70 and all 05_* (509) pass on a rebuilt stub; Jest affected files (scripts guards, staging-marker, release-migrate, source-stub, hosted/lib, governance, hooks) 986/986; lint 0, typecheck 0. Full suite not run (orchestrator runs it).
- Assumptions: db-guard keeps the local-URL-outside-Actions rule for every E2E_TARGET (unchanged); purge `--target staging` needs `E2E_TARGET=staging` + `SUPABASE_REF` and is otherwise refused; staging environment needs the same secrets as dev's full run minus EAS/Sentry upload tokens (README table).
- Open / untested: nothing ran against a hosted project (staging does not exist yet); `npm run test:hosted` under `E2E_TARGET=staging` may hold dev-only expectations (found at the first staging full run, step 7); `migrate.mjs` real Supabase CLI push and the history query untested against a real DB; hidden prompt checked in a Linux pty (no echo), not on macOS.
- Next: orchestrator full suite, then step 5 (review, PR).

#### reviewer · steps 1–5 · 2026-12-25
- Verdict: no path found from a staging run to an advisor-core production database; the two readers cannot see each other's companies.
- I-1 (Important) `migrate.mjs --target prod` accepted any non-dev, unmarked project, including the Tally sync DB. Fixed: `project-kind.sql` (AC-16).
- I-2 (Important) `mark-staging.sql` could mark any project without `app`/`src_tally`. Fixed: same query (AC-6).
- N-1 hosted tests ran after a failed guard or marker. Fixed (step ids and condition). N-2 staging purge from a terminal with production values. Fixed: Actions only (AC-10). N-3 two concurrent reader scripts could miss each other's list. Fixed: table lock (AC-3).
- N-4 open: nothing stops the production reader's connection string being put in dev's Vault. Needs a check in `src_tally.source_dsn()`, so a migration (schema lock: 05). Follow-up.
- N-5 accepted: the staging ref can appear in public Actions logs (workflow `env:`), as dev's does. It is not a secret (the app's API URL contains it); it still stays out of the repo.
- N-6 `_template.md` note now says Maestro is proposed 01d (its table row keeps "not run (01c)", which an existing test asserts). N-7 README: check that no staging run is in progress before a terminal migration.

#### orchestrator · review fixes · 2026-12-25
- Written in the main session, not by the role agents (small, specified by the review), in separate `test:` and `build:` commits; new Jest tests seen failing first (15). The 08 changes were first run after the code, so not seen red.
- `origin/main` (04b PR-A, 07 PR-A, 01b A19 and A20) merged into the branch, no conflicts.
- Next: PR 1; then step 6 (waits for the EAS quota and the web thread's `app.json` lines) and step 7 (waits for Raja's staging project).

#### reviewer (second, on the wrong-project fix) + orchestrator follow-up · 2026-12-25
- Verdict: nothing Important; PR 45 merged (7587a1c) on Raja's standing approval for green pull requests.
- Nit 1 fixed: storage buckets and scheduled jobs also make a project `other`. Left out on purpose: functions and Vault secrets, because a genuinely new project may hold some [Likely], and a wrong refusal would block the first deploy.
- Nit 2 open: no hosted check yet that dev classifies as `advisor` (fails closed, not open). Nit 3 fixed: `spawnExec` drops inherited `PG*` variables.
- Found by the web thread: a docs-only merge cancelled a waiting code deploy to dev and then deployed nothing on a green run. Fixed with `on.push.paths` in `deploy-dev.yml`. This changes one existing assertion in `workflows.test.ts` (the push trigger, now the exact path list), so it needs Raja's approval.

#### orchestrator · step 6b (AC-22, AC-23) · 2026-12-25
- Written in the main session, tests first: 14 of the new checks failed before the scripts existed, all pass after.
- Step 6 (app releases, AC-18 to AC-21) is built and tested but held back until 2027-01-01: its `eas.json` and `app.json` changes start an Android build, and Expo's free builds are used up until then. It comes in the January pull request.
- Raja, 2026-12-25: production lives in the existing Supabase organisation that holds other products and is connected to Claude. Those products' projects are refused by `project-kind.sql` as soon as they hold any table, account or file store. **Flag for architecture.md.**
- Untested: none of this has run on a hosted project.

#### orchestrator · step 6 (AC-18 to AC-21) · 2026-12-25
- Written in the main session, tests first (21 failed, then passed). One workflow of its own instead of an `app` job in `deploy-staging.yml`: it also serves production and the web app, and `deploy-staging.yml` keeps its tested shape.
- Raja: the web app is a second channel; Expo's free address for the pilot; production in the existing Supabase organisation. Nothing is published before Raja starts the workflow.
- Untested: `eas env:pull` + `eas build` for the new profiles and both publishes have never run for real; first proof is staging (step 7).
- Flag for architecture.md: D4, D5 and the EAS environment names in the environments table.

#### orchestrator · step 6c (AC-24 to AC-28) · 2026-12-26
- Raja chose GitHub over the terminal release that D3 planned. Written in the main session, tests first (64 of 65 failed before the script existed). `tests/scripts/helpers/run-with-exec.mjs` gained answers for `gh`, `supabase` and the history table; nothing existing changed.
- Proof beyond the fakes: the plan and apply steps ran with the real Supabase CLI 3.7.0 and psql against an empty local Postgres, with the files of 732c28a: 32 changes listed, a wrong digest refused, 32 applied, then "nothing to apply".
- Untested: GitHub's own approval step, the environment check against GitHub's real answer, and a hosted project. The check fails closed.
- Open: the workflow cannot tell a dev run from a staging run. architecture.md updated under the lock (`prod-db`).
- Known: two hook fixtures differ only in letter case, which a Mac checkout cannot hold (README, fallback).

#### reviewer · step 6c · 2026-12-26
- Verdict: no leak found; the approvals and the digest hold. Fixed: the branch limit must be exactly `main` (I2); an agent could have approved a waiting deployment through the API, now blocked in the production gate with fixtures (I1); architecture.md (I3); the ref is in the digest, the summary is redacted, a cancelled `apply` warns, no checkout keeps its token (N1, N2, N3, N4, N5, N6).
- Left on purpose: re-runs stay allowed, because a re-run waits for a new approval; "admins may bypass" is not checked, because the only admin path is Raja's own click.

#### orchestrator · production setup with the sample company · 2026-12-27
- Done: the GitHub release, its approvals and the hosted project worked on the first real use (run 52052215765, 32 migrations). Nexa's 35 figures equal dev's; prod smoke 13 of 13 (run 52104589728). Record: `sdlc/releases/2026-12-27-production-setup/`.
- Open: a required reviewer on the `prod` environment (the smoke run asked for none), sign-in email in production, staging (step 7).

#### orchestrator · PR 73 merged · 2027-01-01
- Done: app releases and W4 on dev (deploy run 53083764498): migrations, drift, update and the new Android build started. The `web` job published, then failed its own header check: Expo's host sends the no-embedding header in its policy form. Both checks now accept either form.
- Open: staging project (step 7), and dev's rejected Supabase access token (nightly red since 28 December).

### 2027-01-02
- Done: staging set up by Raja; deploy and full regression green; Nexa linked there, 35 of 35 figures equal to dev. First web release to staging failed: eas-cli joins `--export-dir` to the app folder even when it is absolute, so it looked in a folder that does not exist. `publish-web.mjs` now passes the path from the app folder. Raja approved correcting the two existing assertions that held the absolute path.
- Next step: Raja releases web and Android to staging from the new commit, then the phone checklist.
