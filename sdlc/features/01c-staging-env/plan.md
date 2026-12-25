# Plan: Staging and production readiness (01c)
Spec: ./spec.md · Status: approved (Raja, 2026-12-25, default recommendations) · Branch: `claude/project-thread-huih1f` · Locks: none held, none needed

## Files that change (PR 1)
- **Tester:** `supabase/tests/08_release_scripts_test.sql` (new; skipped when `app.test_target` = hosted), `tests/scripts/{preflight,db-guard,purge-test-data}.test.ts`, `tests/scripts/{staging-marker,release-migrate}.test.ts` (new), `tests/governance/workflows.test.ts`, `tests/hosted/lib/{hosted-env,admin-target}.test.ts`, `tests/hosted/lib/hosted-env.ts`, `e2e/helpers/target.ts`, `e2e/hosted/sentry-canary.spec.ts`
- **Builder:** `scripts/source/tally-reader.sql`, `scripts/source/tally-reader-prod.sql` + `.down.sql` (new), `scripts/admin/{link-business,mark-staging}.sql` (new), `scripts/db/source-stub.mjs` (stores the new scripts verbatim in `stub_admin.reader_script`), `scripts/hosted/{preflight,db-guard,purge-test-data}.mjs`, `scripts/hosted/staging-marker.mjs` (new), `scripts/release/migrate.mjs` (new), `.github/workflows/regression.yml`, `.github/workflows/deploy-staging.yml` (new), `sdlc/releases/README.md`

## Migrations
None.

## Steps
- [ ] 1. SQL scripts (AC-1 to AC-6). Proof: `08_release_scripts_test.sql` and all `05_*` files.
- [ ] 2. Target guards (AC-7 to AC-11). Proof: the named Jest files.
- [ ] 3. Workflows (AC-12, AC-13). Proof: `workflows.test.ts`.
- [ ] 4. Release script (AC-14 to AC-17). Proof: `release-migrate.test.ts`.
- [ ] 5. README, full suite, review, PR.
- [ ] 6. PR 2: app builds (`staging`, `production` profiles, iOS bundle id, `check-eas-env` per target, `app` job in deploy-staging). Merge after the EAS quota resets.
- [ ] 7. After Raja creates staging: first deploy, full run green, evidence stored.

## Decisions
- Role names stored in the stub: `tally-reader-prod.sql`, `tally-reader-prod.down.sql`, `link-business.sql`, `mark-staging.sql`.
- `migrate.mjs` exports `run({ argv, env, io, exec })` for tests: `io.isTTY`, `io.print(text)`, `io.ask(question, { hidden })` → Promise<string>; `exec(cmd, args)` → `{ status, stdout, stderr }`. `run` resolves to the exit code. All git, psql and supabase calls go through `exec`; the CLI is called as `npx --no-install supabase …`. The marker query is `select to_regnamespace('aiba_env_staging') is not null` (`t`/`f`).
- `staging-marker.mjs` exports `check(env, exec)` → `{ code, lines }` with the same `exec` shape.

## Deviations from plan
## Session log
