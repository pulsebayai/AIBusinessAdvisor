# Spec: Staging and production readiness (01c)
Intent: ./intent.md · Status: approved (Raja, 2026-12-25, default recommendations)

## Design
**D1 Staging marker.** The staging ref may not enter this public repo, so no allow-list can name it. Instead a staging database carries a marker: the empty schema `aiba_env_staging`, created once by `scripts/admin/mark-staging.sql`, which refuses a project that already has schema `app` or `src_tally`. Every staging job that writes checks the marker first. The production release refuses a marked database. A wrong `SUPABASE_DB_URL` in the `staging` environment therefore stops before any write.
**D2 Two readers.** `aiba_tally_reader` (dev, staging: Nexa only) and `aiba_tally_reader_prod` (real companies), each with its own policies. Each script refuses a company the other one lists.
**D3 Production migrations are run by Raja**, from a terminal, by a script that prompts for the connection string. GitHub's `prod` environment keeps no secrets. **Changed 2026-12-26 (Raja: "yes i want it from github"):** they are released by `release-db.yml` with the connection string in a new environment, `prod-db`; `prod` still keeps none. The terminal script stays as the fallback.
**D4 Two PRs.** `apps/mobile/app.json` and `eas.json` feed the native fingerprint, and the free EAS build quota was used up in December. App builds go in a second PR so this one cannot turn dev deploys red.

## Acceptance criteria
### Tally reader (scripts/source/)
- **AC-1** `tally-reader-prod.sql` (placeholder `__COMPANY_IDS__`, one transaction, `lock_timeout 5s`) creates `aiba_tally_reader_prod` with exactly the attributes, settings, column grants and EXECUTE of `aiba_tally_reader`, and policies `aiba_prod_reader_allow` (permissive) and `aiba_prod_reader_only` (restrictive) on the same 6 tables. An empty list raises. Re-running replaces only its own list.
- **AC-2** With both installed for different companies, each reader sees only its own companies in all 6 tables, and dev's role, grants and policies are identical before and after.
- **AC-3** `tally-reader-prod.sql` raises `company is on the dev reader list` and changes nothing if any id is in an `aiba_reader_*` policy on `tally_companies`; `tally-reader.sql` raises `company is on the production reader list` symmetrically. Neither message names an id. Both scripts take the same lock on `tally_companies` first, so two concurrent runs cannot miss each other's list.
- **AC-4** `tally-reader-prod.down.sql` removes the production role, policies and grants, and nothing of dev's.
### Linking (scripts/admin/)
- **AC-5** (changed 2026-12-25: staging only, refused with 42501 without the staging marker, because 04b lets the owner give consent in the app; real companies use `setup-business.sql`) `link-business.sql` has placeholders `__OWNER_EMAIL__`, `__SOURCE_COMPANY_ID__`, `__BUSINESS_NAME__`, `__BUSINESS_TYPE__`, `__STATE_CODE__`, `__CONSENT_TEXT_VERSION__`. One statement creates business (sector `electronics`, `is_sample` false), owner membership, link and consent, or nothing. It raises on: a placeholder left (22023), an unknown owner (P0002), an active link for that company (23505), a consent version starting `dev-` (22023), a business name containing "sample" (22023). No message names an email, company id or business name.
- **AC-6** `mark-staging.sql` creates `aiba_env_staging` (no grants to PUBLIC, anon, authenticated, service_role) only on a new, empty project (`project-kind.sql` says `fresh`, AC-16), else raises 55000; so the Tally sync DB or another live project cannot be marked. Running it again on a marked, still empty project changes nothing.
### Staging targets
- **AC-7** `preflight.mjs`: staging + `full` and staging + `deploy` pass with the same required names as dev; `prod` stays smoke only; the dev ref is refused for staging, as today.
- **AC-8** `db-guard.mjs`: with `E2E_TARGET=staging`, accepts a hosted URL whose ref equals `SUPABASE_REF` and is not a dev ref; refuses a dev ref; any other `E2E_TARGET` (unset, dev, prod, unknown) behaves exactly as today. Same masking.
- **AC-9** `staging-marker.mjs`: `E2E_TARGET` other than `staging` → exit 0 `staging-marker: not a staging run`, with no connection. For staging it asks the database (`psql`, URL from env and never printed) whether the marker exists: yes → exit 0; no, error or unreadable output → exit 1, one line, no value.
- **AC-10** `purge-test-data.mjs --target staging` runs only in GitHub Actions, when `E2E_TARGET=staging` and the URL host ref equals `SUPABASE_REF` and is not a dev ref. dev is unchanged; prod is always refused.
- **AC-11** `assertAdminTarget` and `hostedEnv` accept staging under the same rule as AC-10, and refuse it otherwise. dev rules are unchanged.
- **AC-12** `regression.yml`: `prepare`, `hosted-checks`, `db`, `e2e` use environment `inputs.target || 'dev'`; each job that uses the DB URL runs `db-guard.mjs`, then `staging-marker.mjs`, before anything else touches the database; `e2e` runs only after `prepare` succeeded. Purges use the run's target. `EXPO_PUBLIC_APP_ENV` is the target. The Sentry canary test runs on dev only and shows as skipped with its reason on staging. prod + full still runs no job that has a secret.
- **AC-13** `deploy-staging.yml`: `workflow_dispatch` only, no inputs, environment `staging`, concurrency `hosted-staging`, permissions `contents: read`; jobs preflight → migrate → drift; the guard and marker run first; `db push --skip-vault`; same CLI pin as dev.
### Release script
- **AC-14** `scripts/release/migrate.mjs --target <staging|prod>` refuses, before asking for the URL: an unknown target, CI, no terminal, uncommitted changes, or a HEAD that is not on `origin/main` after a fetch.
- **AC-15** It reads the session pooler URL from a hidden prompt (never argv or env), and refuses a URL that is not hosted, a dev ref, or a ref that differs from the one the user types.
- **AC-16** It refuses prod on a marked database and staging on an unmarked one, and refuses if the marker cannot be read. It then classifies the project read-only with `scripts/release/project-kind.sql`: `fresh` (no tables outside Supabase's own schemas, none of our schemas, no accounts, storage buckets or scheduled jobs) or `advisor` (all four of our schemas, no other tables) go on; anything else, or an unreadable answer, is refused before the dry run. `mark-staging.sql` holds the same query.
- **AC-17** It shows the dry run, applies only after the exact words `apply to <target>`, passes `--skip-vault`, then checks that every migration file is in the target's history. No output contains the URL or password, including child-process output. It says "nothing was applied" only on refusals and cancellations before the push.

### App releases: Android and the web app (second pull request)
- **AC-18** `eas.json` gains `staging` (APK, channel `staging`, EAS environment `preview`) and `production` (Play app bundle, channel `production`, EAS environment `production`, version code raised by EAS). `dev` is unchanged. No iOS profile, no store submission, no hosted value in the file.
- **AC-19** `check-eas-env.mjs --target staging|prod` checks the values a release build will use: right project (never dev), `EXPO_PUBLIC_APP_ENV` `staging`/`production`, publishable key, Sentry DSN and support contact. It prints names, never values. Without `--target` nothing changes.
- **AC-20** `release-app.yml` is started by hand on `main` with a target, one app (`android` or `web`) and the full commit id, which must be on `main`, so production gets the version tested on staging. It runs in the environment `staging`, or in `prod-app` for production. Android: AC-19 on the pulled EAS environment, then `eas build`, waiting for the result. Web: `build:web` with public values, then `publish-web.mjs` (08 W6). The only secret is `EXPO_TOKEN`.
- **AC-21** No other workflow builds these profiles, calls the publish step or uses `prod-app`, and none submits to a store.

### Production with the sample company first (Raja, 2026-12-25)
Raja: "let us get the setup going with nexa in production. once first setup is verified, we can take this production." (AC-18 to AC-21 are the app releases, in the January pull request.)
Exception to the release policy, approved by Raja on 2026-12-25 (decision card): this first setup goes ahead before staging exists. It ends with the first real business, which needs staging and its full green run.
- **AC-22** `tally-reader-prod.sql` accepts one company that is also on dev's list, only when it is named a second time as the sample and is on dev's list already; every other dev company is still refused. `tally-reader.sql` can be run again for a company already on its own list, and still refuses any other company of the production list.
- **AC-23** `setup-production-sample.sql` creates the first business of a production database, marked as sample, with owner, link and the consent version `sample-setup-1`. It refuses as soon as any business exists, so it can never mark or stand beside a real company.

### Production database release from GitHub (Raja, 2026-12-26)
Accepted by Raja after the trade-off was explained: whoever controls `main` and an approval in `prod-db` can now write to production. In return there is a log of every release and no prepared Mac.
- **AC-24** `scripts/release/release-db.mjs --step plan|apply` refuses, before any database call: outside Actions, not on `main`, a commit id that is not 40 characters, a missing secret, a URL that is not a hosted session pooler address, a ref other than `SUPABASE_REF`, a dev ref. It then refuses a marked, foreign or unreadable project (AC-16's query), a production ahead of the commit, and a dry run that lists other files than the ones missing. The password, URL and ref appear in no log, summary or output.
- **AC-25** `plan` applies nothing; it writes the project kind, the commit and the ordered list of missing migrations to the run summary, and hands on their count and a digest of the project ref, the commit, the project's kind and history, and every migration file.
- **AC-26** `apply` recalculates the digest and refuses if it is not the approved one; otherwise it pushes with `--skip-vault` and checks that every migration file is in the history. "Nothing was applied" is said only before the push.
- **AC-27** `check` (no secrets) refuses a commit that is not on `main` or has no successful `regression.yml` run in which the hosted database and e2e jobs passed, and refuses if `prod-db` has no required reviewer or is not limited to exactly the branch `main`.
- **AC-28** `release-db.yml`: started by hand only, one input (`commit`); `check` → `plan` → `apply`, the last two in `prod-db`, so each waits for an approval; the script comes from `main` and the commit supplies files only; actions pinned to full commit ids; no other workflow uses `prod-db`.

## Test strategy
- Second pull request: `tests/governance/{eas-config,release-app}.test.ts`, `tests/scripts/{check-eas-env,publish-web}.test.ts`. No real EAS build or publish runs before Raja starts one.
- pgTAP `08_release_scripts_test.sql` (local only; hosted skips all): the four scripts are read verbatim from `stub_admin.reader_script`. Reader scripts run in rolled-back remote transactions of the stub admin (readers exercised with `set role`, never a login); `mark-staging.sql` and `project-kind.sql` run on the stub (refused with its Tally tables, accepted once emptied in a rolled-back transaction) and on the advisor DB (refused, `advisor`); `link-business.sql` runs on the advisor DB inside the test transaction. The AC-3 "changes nothing" probe runs the production script verbatim and cleans up with its down script.
- Jest: guards through their exported functions and CLIs (synthetic refs, run-time passwords); `staging-marker` and `migrate` through `tests/scripts/helpers/run-with-exec.mjs` (fake `exec`/`io` whose child output carries the URL and password); workflows by parsing YAML and evaluating `if:`/expressions per scenario.

## Non-functional
Existing guards for dev stay byte-for-byte equal in behaviour. No new dependency.

## Existing tests changed (planned by 01b: "ships with 01c")
preflight: staging + full and staging + deploy move from refused to allowed. workflows: full-mode jobs' environment is the target, and purge's target is the run's. Nothing else is relaxed.
Second pull request (Raja's approval needed): `eas-config.test.ts` said `dev` is the only build profile and now lists exactly three; `publish-web.test.ts` said no workflow calls the web publish step and now names `release-app.yml` as the only one.

## Proposed architecture changes (flag; the lock is with 05)
Applied 2026-12-26 with step 6c, under the lock: environments row prod (`prod-db`) and the decision row that supersedes "prod cannot be written from CI". Still to apply: environments row staging: GitHub `staging`, EAS `preview`; decision rows D1–D3; Maestro to 01d.
- **D4** New GitHub Environment `prod-app` (branch `main`, required reviewer Raja) with one secret, `EXPO_TOKEN`, for production app releases. `prod` keeps no secrets. An Expo token cannot reach a database, but it can publish an app, hence the reviewer.
- **D5** Production lives in the existing Supabase organisation that also holds other products and is connected to Claude (Raja, 2026-12-25). Dev and staging stay under the separate dev login, so the access token in GitHub cannot reach production. Agents still never write to production; reading it is technically possible, and the consent wording must say so.

## Risks
- Nexa is read by dev and production alike. It is made-up data, so nothing real crosses; the rule "real data only in production" is unchanged.
- Staging and dev Android apps share one package id, so a phone holds one of them at a time.
- Source maps of staging and production Android builds are not uploaded, so Sentry shows minified names for them.
- Someone could mark an empty production project as staging. The production release then refuses it, so the mistake is visible before any data exists.
- The connection string is visible in the local process list while the Supabase CLI runs. Accepted: Raja's own machine, short-lived.
