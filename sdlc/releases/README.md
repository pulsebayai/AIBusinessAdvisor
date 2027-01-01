# Releases: records and evidence

Procedure: architecture.md "Release & regression policy" (Stage 5b). This folder holds one record per release and the evidence copied from GitHub Actions. Names only in this file: no keys, tokens, passwords or connection strings, ever (public repo).

## Record layout
- `sdlc/releases/<Rn>.md` — the release record, copied from `_template.md` (gate, suite table, hosted checks, manual checklist, prod smoke, waivers).
- `sdlc/releases/<Rn>/evidence/` — one folder per regression run cited by the record, named `<yyyy-mm-dd>-<target>-<mode>/` (for example `2026-12-21-staging-full/`), holding that run's `summary.md` (from the `regression-summary` artifact) and any result files the record links to.
- The record links each run URL and the `summary.md` in the evidence folder; the run URL alone is not evidence (Actions artifacts expire).

## How to copy evidence
After a `regression.yml` run you cite (nightly, dispatch, or prod smoke):

```sh
gh run download <id> -n regression-summary -D sdlc/releases/<Rn>/evidence/<yyyy-mm-dd>-<target>-<mode>/
```

`<id>` is the run id from the run URL. Add other artifacts the same way only when the record needs them (`-n static-junit`, `-n db-junit`, `-n e2e-reports`, `-n hosted-reports`). Check the copied files hold no email, code or token before committing (the summary prints test names and counts only). Commit on the release branch with the record.

## Retention
- GitHub Actions artifacts: 90 days (public repo maximum); every upload in `ci.yml` and `regression.yml` sets `retention-days: 90`.
- Repository copy: evidence is kept 1 year in `sdlc/releases/<Rn>/evidence/` (architecture.md "Evidence retention: 1 year"); after that it may be pruned in a docs-only PR.

## Environments and their GitHub configuration
GitHub Environments, each restricted to deployment branch `main`, use the same names so one job definition serves every target. Values live only in GitHub (and EAS / the Supabase dashboard); never here.

| Environment | Variables | Secrets | Used by |
|---|---|---|---|
| `dev` | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `E2E_NATIVE_EMAIL` | `SUPABASE_DB_URL`, `SUPABASE_SECRET_KEY`, `SUPABASE_ACCESS_TOKEN`, `EXPO_TOKEN`, `SENTRY_AUTH_TOKEN`, `SENTRY_API_READ_TOKEN` | `deploy-dev.yml`, `regression.yml` (full + smoke) |
| `staging` (01c) | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `E2E_NATIVE_EMAIL`, `SUPPORT_CONTACT` | `SUPABASE_DB_URL` (session pooler), `SUPABASE_SECRET_KEY`, `SUPABASE_ACCESS_TOKEN`, `EXPO_TOKEN` | `deploy-staging.yml`, `regression.yml` (full + smoke), `release-app.yml` |
| `prod-db` (required reviewer: Raja) | none | `SUPABASE_DB_URL` (production's session pooler, port 5432), `SUPABASE_REF` (a secret here, because the Actions log is public and prints variables) | `release-db.yml` only |
| `prod` (required reviewer: Raja) | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | none, ever | `regression.yml` smoke only |
| `prod-app` (01c; required reviewer: Raja) | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPPORT_CONTACT` | `EXPO_TOKEN` only | `release-app.yml` with target `prod` |

Repository variables: `SENTRY_DSN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL`, `REGRESSION_ASSIGNEE` (and `DEPLOY_DEV_DRY_RUN` only for the first deploy: repository variable or env `dev` variable; read by `migrate` only). `SENTRY_DSN` must be a repository **variable**, not a secret: workflows read it as `vars.SENTRY_DSN`, and a secret of that name is invisible there (A12; `full` preflight refuses an empty DSN). `REGRESSION_ASSIGNEE` (Raja's GitHub login) must be a repository **variable**, not a secret and not an environment variable: `notify` binds to no environment and reads `vars.REGRESSION_ASSIGNEE`. `full` and `smoke` preflight refuse an empty value; if `notify` still cannot assign, it opens the issue unassigned and fails (A14). Branch protection on `main` requires `ci-gate`. `preflight` refuses a target whose variables are missing and lists the missing names.

The EAS `development` environment must hold `EXPO_PUBLIC_SUPABASE_URL` (`https://<dev ref>.supabase.co`), `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` (`sb_publishable_…`), `EXPO_PUBLIC_APP_ENV=dev` and `EXPO_PUBLIC_SENTRY_DSN` (https) as Plain text or Sensitive (not Secret, which builds cannot read). `deploy-dev` checks them before every `eas update` and fails naming the variable (A17).

The EAS environments `preview` (staging) and `production` hold the same names for that project, with `EXPO_PUBLIC_APP_ENV` = `staging` / `production`, plus `EXPO_PUBLIC_SUPPORT_CONTACT` (the monitored contact address owners see with the consent wording). `release-app.yml` checks them before every Android build.

Dev web address (A19): <https://aibusinessadvisor--dev.expo.app>, published by the `web` job of `deploy-dev` after each code merge. It is public and shows dev (sample) data only after sign-in. It is for checking screens, figures and wording; it does not replace the phone check in the release checklist. Dev never uses `eas deploy --prod`; only the production web release does (below).

## Prod smoke how-to
After a prod deploy (Stage 5b, Raja's approval):
1. Actions → `regression.yml` → Run workflow on `main` with `target = prod`, `mode = smoke`, `canary = false`. Agents cannot dispatch a non-dev target (production gate class 7); Raja runs it.
2. `preflight` checks the `prod` variables and that the ref is not the dev ref; `prod` + `full` is always refused.
3. The `smoke` job is read-only and uses no secret: API health, auth redirect, anon RPC denial, `src_*`/`cdm`/`app` not exposed, web build opens. Its write guard fails the run on any write request.
4. Copy the `regression-summary` artifact into `sdlc/releases/<Rn>/evidence/<yyyy-mm-dd>-prod-smoke/` and fill "Prod smoke" in the record. Leave `smoke-reports` in Actions (90 days) and never copy it into the repo: its JUnit can hold the target URL in a failure message, and a staging/prod ref must never enter this public repo.

## Staging deploy and full run how-to (01c)
Staging holds synthetic data only. Raja sets it up once; agents never run anything against staging.
1. Once, on the new, empty staging project: run `scripts/admin/mark-staging.sql` in its SQL editor. It creates the empty schema `aiba_env_staging` (the staging marker) and refuses any project that is not new and empty (tables, accounts or our schemas). Every staging job that writes checks the marker first (`scripts/hosted/staging-marker.mjs`, after `db-guard.mjs`), so a wrong `SUPABASE_DB_URL` in the `staging` environment (for example production, which is never marked) stops before any write.
2. Fill the `staging` GitHub Environment (table above; deployment branch `main` only). `SUPABASE_REF` must not be the dev ref; `SUPABASE_URL` and `SUPABASE_DB_URL` must name that same ref.
3. Deploy: Actions → `deploy-staging.yml` → Run workflow on `main` (no inputs). Jobs `preflight` → `migrate` (`db push --skip-vault`) → `drift`. Alternatively run `scripts/release/migrate.mjs --target staging` from a terminal (same steps as production, below); first check in Actions that no staging deploy or regression run is in progress, because a terminal run is outside their queue.
4. Full run: Actions → `regression.yml` → Run workflow on `main` with `target = staging`, `mode = full`, `canary = false`. `prepare`, `hosted-checks`, `db` and `e2e` run in the `staging` environment; purges use `--target staging`; the Sentry canary test shows as skipped (dev only).
5. Copy the `regression-summary` artifact into `sdlc/releases/<Rn>/evidence/<yyyy-mm-dd>-staging-full/` (How to copy evidence).
6. Linking a synthetic test company to staging: `scripts/admin/link-business.sql`, with its six placeholders filled in a local copy that is never committed (it records the consent itself, so it runs on staging only). The Tally reader for dev and staging is `aiba_tally_reader` (`scripts/source/tally-reader.sql`, synthetic companies only).

## Production migration how-to (01c)
Production migrations are applied only by Raja, from GitHub (Raja, 2026-12-26), after the release gate (Stage 5b). The connection string lives in the environment `prod-db` and nowhere else in GitHub; `prod`, which the read-only check uses, keeps no secrets. Create `prod-db` before the first run (Deployment branches: Selected branches, `main` only; required reviewer Raja, "Prevent self-review" off): GitHub creates a missing environment without protection, so the workflow checks for the reviewer and the branch limit first and refuses without them.
1. Actions → `release-db.yml` ("Release database") → Run workflow on `main`, with the full id of the tested commit.
2. `check` runs by itself: the commit must be on `main` and have a green full run of `regression.yml` on that exact commit.
3. Approve `plan`. It proves the project (same ref as `SUPABASE_REF`, not dev, no staging marker, new and empty or an advisor database) and lists the changes in the run summary. It applies nothing.
4. Read the list. Approve `apply` to apply exactly that list, or reject it. `apply` works the list out again and refuses if production or the files are not what was approved. With nothing to apply, `apply` is skipped.
5. It must end with "Every migration file is in the production history". If the push fails, some migrations may have been applied: check the history before running again.
6. Then run the prod smoke (above).

A release and a prod smoke share one queue, where GitHub keeps one waiting run and cancels an older one. Start one only when the other has finished, and approve or reject promptly. An `apply` that was cancelled or timed out may have applied some migrations: check the history. Agents may not start a release or approve one (production gate class 7).

"Full run" means the hosted database and e2e jobs passed; the workflow cannot tell a dev run from a staging run. From the first real business on, check that the staging run is the one cited (Stage 5b).

Fallback without GitHub, from Raja's terminal: `node scripts/release/migrate.mjs --target prod`, on a clean checkout of `main` with `npm ci` done and `psql` installed. It asks for the connection string in a hidden prompt, makes the same project checks, shows the dry run and applies only after `apply to prod` is typed. On a Mac, first run `git update-index --skip-worktree fixtures/hooks/c7-workflow-run-regression-target-prod-F.json`: two fixture names differ only in letter case, so a Mac's disk keeps one of them and the script would refuse the checkout as changed.

First setup with the sample company only. Raja approved it on 2026-12-25 as a one-time exception to the staging gate: production may hold Nexa's made-up data before staging exists, and no real business may be added until staging exists and its full run has passed. Order matters: the release refuses a project that already has accounts.
1. Release the database (steps 1 to 5 above). Then set Data API → Exposed schemas to `metrics` only.
2. Authentication → Users → Add user: your own email, confirmed automatically.
3. On the Tally sync DB, run `scripts/source/tally-reader-prod.sql` with the sample company's id in both `__COMPANY_IDS__` and `__SAMPLE_COMPANY_ID__`, then set the new login's password in a query you do not save.
4. In the production SQL editor, store the connection in Vault as `tally_source_dsn` (user `aiba_tally_reader_prod`), then run `scripts/admin/setup-production-sample.sql`. The first copy starts within 5 minutes.
5. Check: prod smoke green, figures equal to dev's for the same Tally date, sign-in email arrives. Only then go on to a real company, and keep the sample's id in both places whenever the reader script is run again.

## App release how-to: Android and the web app (01c)
Raja starts every app release; agents never do. Release the database first (above), then the apps, staging before production.
1. Actions → `release-app.yml` → Run workflow on `main`: `target` (`staging` or `prod`), `app` (`android` or `web`) and `commit`, the full id of the commit being released. For production use the commit that passed on staging. Run it once per app. For `prod`, approve the `prod-app` step.
2. **Android, staging:** open the build on expo.dev on the phone and install it. It replaces the dev app on that phone (same package id).
3. **Android, production:** download the app bundle from expo.dev and upload it in Play Console → Testing → Internal testing. Nothing is sent to Play automatically.
4. **Web app:** the run publishes and checks the live address, which can take 10 minutes. Staging: <https://aibusinessadvisor--staging.expo.app>. Production, for the pilot: <https://aibusinessadvisor.expo.app>. Anyone can open these addresses, but data shows only after sign-in.
5. After a production release run the prod smoke and fill both apps' lines in the release record.

To go back to an earlier version, run it again with the earlier commit. The web app changes within minutes. Android needs a new upload to Play, because Play never accepts a lower version number. A commit from before this workflow existed cannot be released.

## Linking a real company
Linking a real company (after the staging gate, see Stage 5b): on the Tally sync DB, `scripts/source/tally-reader-prod.sql` (production reader `aiba_tally_reader_prod`, its own allow-list; refuses a company on dev's list, and dev's script refuses one on the production list; `tally-reader-prod.down.sql` removes it). Once `scripts/source/company-access.sql` has run there (09), the list is a table instead: both prod reader scripts refuse, dev's script refuses every company in the table, and `company-access.down.sql` goes back to a fixed list. Then, in the production SQL editor, `scripts/admin/setup-business.sql` with its six placeholders filled in a local copy that is never committed. It creates the business, its owner and the link, but no consent: nothing is copied from Tally until the owner agrees to the wording in the app. That works only once a reviewed wording is published (04b). `link-business.sql` is for staging only and refuses elsewhere.

## Purge how-to
Removes per-run e2e users (`e2e-<run>-…@….test`) from **dev** (and, inside `regression.yml` staging runs, from staging with `--target staging`, which also needs `E2E_TARGET=staging` and `SUPABASE_REF` and refuses outside GitHub Actions; never prod); the fixture users only with `--include-fixture`; a non-`.test` email is never touched.
1. Needs `SUPABASE_URL` (dev) and `SUPABASE_SECRET_KEY` in the environment; any other target or host is refused before a network call.
2. Dry run first: `npm run purge:dev -- --dry-run` → prints counts only (`listed`, `selected`, `deleted`, `failed`, `remaining_test_users`).
3. Then `npm run purge:dev`. Record the before/after counts, never emails or ids. `regression.yml` runs it in `prepare` and at the end of `e2e`.

## What stays manual
The manual checklist in `_template.md` (staging, real devices): focus ring style, TalkBack/VoiceOver announcements, native OTP autofill, ≤ 2 s warm start, native Back after sign-out (until Maestro, proposed 01d), anything iOS (deferred while releases are Android only: R1, Raja 2026-12-25); plus the real-device SES email check (01b AC-39) and Raja's approval.

Hosted dev runs share the concurrency group `hosted-dev` (`deploy-dev.yml` and the nightly `regression.yml`). GitHub keeps at most one pending run per group: a newer queued run cancels an older pending one before it starts, and a dropped run notifies nothing. So a nightly queued behind a deploy can be dropped by a second merge. Check the date of the last nightly run before a release; if one is missing, re-dispatch `regression.yml` (target dev, mode full). A deploy dropped by a newer deploy is harmless (the newer one applies everything), and a docs-only push starts no deploy run, so it cannot drop one (01c). A nightly run queued after a waiting deploy can still drop it: if a merge does not show on dev, re-dispatch `deploy-dev.yml`.
