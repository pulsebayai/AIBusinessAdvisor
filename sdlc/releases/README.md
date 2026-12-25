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
| `staging` (01c) | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | defined by 01c | `regression.yml` smoke (full from 01c) |
| `prod` (required reviewer: Raja) | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | none, ever | `regression.yml` smoke only |

Repository variables: `SENTRY_DSN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL`, `REGRESSION_ASSIGNEE` (and `DEPLOY_DEV_DRY_RUN` only for the first deploy: repository variable or env `dev` variable; read by `migrate` only). `SENTRY_DSN` must be a repository **variable**, not a secret: workflows read it as `vars.SENTRY_DSN`, and a secret of that name is invisible there (A12; `full` preflight refuses an empty DSN). `REGRESSION_ASSIGNEE` (Raja's GitHub login) must be a repository **variable**, not a secret and not an environment variable: `notify` binds to no environment and reads `vars.REGRESSION_ASSIGNEE`. `full` and `smoke` preflight refuse an empty value; if `notify` still cannot assign, it opens the issue unassigned and fails (A14). Branch protection on `main` requires `ci-gate`. `preflight` refuses a target whose variables are missing and lists the missing names.

The EAS `development` environment must hold `EXPO_PUBLIC_SUPABASE_URL` (`https://<dev ref>.supabase.co`), `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` (`sb_publishable_…`), `EXPO_PUBLIC_APP_ENV=dev` and `EXPO_PUBLIC_SENTRY_DSN` (https) as Plain text or Sensitive (not Secret, which builds cannot read). `deploy-dev` checks them before every `eas update` and fails naming the variable (A17).

Dev web address (A19): <https://aibusinessadvisor--dev.expo.app>, published by the `web` job of `deploy-dev` after each code merge. It is public and shows dev (sample) data only after sign-in. It is for checking screens, figures and wording; it does not replace the phone check in the release checklist. `eas deploy --prod` is never used.

## Prod smoke how-to
After a prod deploy (Stage 5b, Raja's approval):
1. Actions → `regression.yml` → Run workflow on `main` with `target = prod`, `mode = smoke`, `canary = false`. Agents cannot dispatch a non-dev target (production gate class 7); Raja runs it.
2. `preflight` checks the `prod` variables and that the ref is not the dev ref; `prod` + `full` is always refused.
3. The `smoke` job is read-only and uses no secret: API health, auth redirect, anon RPC denial, `src_*`/`cdm`/`app` not exposed, web build opens. Its write guard fails the run on any write request.
4. Copy the `regression-summary` artifact into `sdlc/releases/<Rn>/evidence/<yyyy-mm-dd>-prod-smoke/` and fill "Prod smoke" in the record. Leave `smoke-reports` in Actions (90 days) and never copy it into the repo: its JUnit can hold the target URL in a failure message, and a staging/prod ref must never enter this public repo.

## Purge how-to
Removes per-run e2e users (`e2e-<run>-…@….test`) from **dev only**; the fixture users only with `--include-fixture`; a non-`.test` email is never touched.
1. Needs `SUPABASE_URL` (dev) and `SUPABASE_SECRET_KEY` in the environment; any other target or host is refused before a network call.
2. Dry run first: `npm run purge:dev -- --dry-run` → prints counts only (`listed`, `selected`, `deleted`, `failed`, `remaining_test_users`).
3. Then `npm run purge:dev`. Record the before/after counts, never emails or ids. `regression.yml` runs it in `prepare` and at the end of `e2e`.

## What stays manual
The manual checklist in `_template.md` (staging, real devices): focus ring style, TalkBack/VoiceOver announcements, native OTP autofill, ≤ 2 s warm start, native Back after sign-out (until Maestro in 01c), anything iOS; plus the real-device SES email check (01b AC-39) and Raja's approval.

Hosted dev runs share the concurrency group `hosted-dev` (`deploy-dev.yml` and the nightly `regression.yml`). GitHub keeps at most one pending run per group: a newer queued run cancels an older pending one before it starts, and a dropped run notifies nothing. So a nightly queued behind a deploy can be dropped by a second merge. Check the date of the last nightly run before a release; if one is missing, re-dispatch `regression.yml` (target dev, mode full). A dropped deploy is harmless (the next one applies everything).
