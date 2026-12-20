# Spec: 01b regression kit
Intent: ./intent.md (approved 2026-12-20) · Status: approved (Raja, 2026-12-20; D1–D8 resolved, see "Spec decisions"; Maestro/native ACs moved to 01c) · Date: 2026-12-20 · Needs: **architecture lock** (not yet granted on main) · Schema lock: **not needed** (no migration; see Data model changes)
Architect draft: technical sections and the gate ACs. Designer and tester sections are stubs to fill. Confidence tags: [Certain] checked in this repo or with the pinned tool; [Likely] documented behaviour not run here; [Uncertain] needs a proof or a decision.

## User stories & acceptance criteria
### User stories
- **US-1** As Raja, I learn within 15 min when the nightly regression fails, without opening GitHub every morning.
- **US-2** As a builder, merging to `main` puts my migrations on dev and my JS on the dev build without manual steps.
- **US-3** As Raja, at release time I have a smoke suite I can run against any environment that cannot write data, and an evidence summary I can commit.
- **US-4** As Raja, I see app crashes from testers' phones and the web build, with no owner email, code or token in them.

### Acceptance criteria (gate ACs; numbering is 01b-local)
"Dev" = environment `dev` = Supabase ref `yyzwkuhxkuodzpatpkfc`. "Proof" ACs are proven by recorded runs (URL in plan.md), not by a test file. **Phase 1** = provable before the 01b PR merges (PR CI and local). **Phase 2** = provable only on `main` after merge (`schedule` and `workflow_dispatch` need the workflow on the default branch [Likely]; see D1).

**Carried from 01a**
- **AC-1** (01a AC-28, proof, done) A docs-only PR runs `docs-only`, skips static/db/e2e and gets a green `ci-gate` in ≤ 2 min. Proven by PR #8 (head `e9861701`). The verifier records the run URL and wall time in plan.md. No new work.
- **AC-2** (01a AC-29, Phase 1/2) `node scripts/ci-timing.mjs --workflow ci.yml --last 10` prints the median wall time (run start → last job end) of the last 10 completed `ci.yml` runs on `pull_request` whose `changes` job output was `code=true`, and exits 1 if the median > 10 min or fewer than 10 such runs exist (then it prints how many it found). The median is ≤ 10 min (recorded). The pure function `median(runs)` is unit-tested with fixture JSON (even/odd counts, docs-only runs excluded).

**Dev deploy (`deploy-dev.yml`)**
- **AC-3** (Phase 2) A merge to `main` that changes code paths (same filter as `ci.yml` `changes`, incl. the A7 governance re-include) runs `deploy-dev.yml`: `preflight` → `migrate` → `drift` → `app`, in that order, with no manual step and no approval prompt. Pending migrations are on dev and the `eas update` for channel `dev` is published within ≤ 20 min of the merge commit. The next nightly's drift check (AC-14) is green.
- **AC-4** (Phase 2) A docs-only merge to `main` runs only `changes` in `deploy-dev.yml`: no migrate, no update (log shows the skip).
- **AC-5** (Phase 1) Static check (`tests/governance/workflows.test.ts`): no file in `.github/workflows/**` or `scripts/**` contains `config push`, `--include-seed`, `--include-all`, `db reset` without `--local`, or `supabase link`. Every `db push` carries `--skip-vault`. `deploy-dev.yml` triggers only on `push` to `main` and `workflow_dispatch` (no inputs: target is always dev).
- **AC-6** (Phase 1 unit, Phase 2 proof) `scripts/eas-fingerprint-gate.mjs` compares the current Android fingerprint (`npx expo-updates fingerprint:generate --platform android`, [Likely]) with the fingerprint of the newest finished EAS build on profile `dev` (`eas build:list --profile dev --platform android --status finished --limit 1 --json --non-interactive`). Equal → output `build=false`. Different, or no build yet → `build=true`, and `deploy-dev` runs `eas build --profile dev --platform android --non-interactive --no-wait`. Unit tests cover equal, different, none-yet and unreadable JSON (→ `build=true`, fail-safe towards a fresh build, never towards a skipped one).
- **AC-7** (Phase 1) `apps/mobile/eas.json` defines exactly one build profile, `dev` (`distribution: internal`, `channel: dev`, `environment: development`, `android.buildType: apk`), and no `production`, `staging` or `preview` profile. `app.json` has `runtimeVersion.policy = "fingerprint"`, `updates.url = https://u.expo.dev/<projectId>`, `extra.eas.projectId`, `android.package = "ai.business.advisor"` (D4) and the plugins `expo-router` and `@sentry/react-native/expo`. `expo-updates` and `@sentry/react-native` are exact pins of the versions `npx expo install` resolves for SDK 58 (`~58.0.24` and `~8.28.1` in `expo/bundledNativeModules.json` [Certain]). Asserted by `tests/governance/eas-config.test.ts`.

**Regression workflow (`regression.yml`)**
- **AC-8** (Phase 1) `regression.yml` triggers on `schedule` (`30 21 * * *` = 03:00 IST) and `workflow_dispatch` with inputs `target` (choice `dev|staging|prod`, default `dev`), `mode` (choice `full|smoke`, default `full`) and `canary` (boolean, default `false`). A scheduled run resolves to `dev` + `full` + no canary. Asserted by `tests/governance/workflows.test.ts` (parses the YAML).
- **AC-9** (Phase 1 unit, Phase 2 proof) `scripts/hosted/preflight.mjs --target <t> --mode <full|smoke|deploy>` (`deploy` = `deploy-dev.yml`, target `dev` only) exits 1 with a one-line reason, and no later job runs, when: `prod` + `full` ("prod accepts smoke only"); `staging` + `full` ("staging full regression ships with 01c"); any of `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` is empty for the target environment (the reason lists the missing **names**, never values: "environment 'prod' is not configured: SUPABASE_URL, … missing; see sdlc/releases/README.md"); the URL host is not `<SUPABASE_REF>.supabase.co`; target `dev` and `SUPABASE_REF` is not in `.claude/hooks/refs.json` `dev`; target `staging`/`prod` and `SUPABASE_REF` **is** in `refs.json` `dev`. Otherwise it exits 0 and writes `target`, `mode`, `ref` to `$GITHUB_OUTPUT`. Unit tests (`tests/scripts/preflight.test.ts`) cover every rule. Phase 2 proof: a `prod`+`full` dispatch and a `prod`+`smoke` dispatch both end red at `preflight` with the expected message.
- **AC-10** (Phase 1) Job graph (governance test): `smoke` mode runs only `preflight`, `smoke`, `summary`, `notify`. `full` mode adds `static`, `prepare`, `hosted-checks`, `db`, `e2e`, `maestro` (**`maestro`: moved to 01c**, see Spec decisions). The `smoke` job references no `secrets.*`. Workflow `permissions: contents: read`; only `notify` adds `issues: write` and only `summary` adds `actions: read`. Every job has `timeout-minutes` (≤ 20, `maestro` = 45). `concurrency.group` = `hosted-<target>` with `cancel-in-progress: false`, the same group `deploy-dev.yml` uses (`hosted-dev`). Jobs that use dev secrets declare `environment: dev` (staging/prod jobs: `environment: ${{ target }}`).
- **AC-11** (Phase 2 proof) A `dev`+`full` dispatch on `main` is green and uploads artifacts `static-junit`, `db-junit`, `e2e-reports`, `hosted-reports`, `maestro-reports`, `regression-summary` (retention 90 days). (**`maestro-reports`: moved to 01c**, see Spec decisions.)
- **AC-12** (Phase 2 proof) The scheduled run is green on 5 consecutive nights (run URLs recorded).
- **AC-13** (Phase 2 proof) A dispatch with `canary: true` fails (a dedicated `canary` job exits 1) and, within ≤ 15 min of the run ending, an open issue labelled `regression-failure` titled `Regression failing: dev` exists, assigned to `vars.REGRESSION_ASSIGNEE`, linking the run. A second failing run comments on the same issue (no duplicate). The next green run on that target comments "Recovered: <run URL>" and closes it.

**Hosted-only checks (nightly, dev, `full`)**
- **AC-14** (Phase 2 proof, incl. a red proof) `hosted-checks` fails when any of: a migration file is not in dev's migration history; dev's history has a version with no file; `supabase db diff --remote="$SUPABASE_DB_URL" --schema app,metrics,cdm,src_tally` prints any SQL statement. Red proof: create `src_tally.__drift_canary(id int)` on dev (MCP `execute_sql` on the dev ref is allowed by the gate), dispatch → red naming the object; drop it, dispatch → green. Both URLs recorded.
- **AC-15** (Phase 1 unit, Phase 2 proof) `checkAuthConfig(json)` (pure, in `tests/hosted/lib/auth-config.ts`) returns no findings for the expected dev auth config and one finding per field otherwise. Expected: `disable_signup = false`, `external_email_enabled = true`, `external_phone_enabled = false`, `mailer_otp_length = 6`, `mailer_otp_exp = 600`, `smtp_host` matches `^email-smtp\.[a-z0-9-]+\.amazonaws\.com$` (AWS SES SMTP endpoint, D2) and `smtp_admin_email` non-empty (custom SMTP on), `rate_limit_email_sent` ≤ `HOSTED_EMAIL_RATE_MAX` (= 100, D6; the local 1000 must never reach dev), `mailer_subjects_magic_link = "Your AI Business Advisor sign-in code"`, `mailer_templates_magic_link_content` equal to `supabase/templates/otp.html` after whitespace normalisation, `site_url` not loopback. Field names per the Management API `GET /v1/projects/{ref}/config/auth` [Likely]; the tester confirms them on the first hosted run and the spec is amended if any differ. A finding names the field and, for numbers/booleans only, the value; strings are reported as "differs" (the body holds SMTP user names and template HTML). The hosted test (`tests/hosted/config.hosted.ts`) calls the API with `SUPABASE_ACCESS_TOKEN` and never prints the response.
- **AC-16** (Phase 2 proof) Exposure on dev: Management API `GET /v1/projects/{ref}/postgrest` has `db_schema` equal to `metrics` exactly (after splitting on `,` and trimming) [Likely field name]; and `e2e/api/exposure.spec.ts` passes against dev (profiles `src_tally`, `cdm`, `app`, `public`, `graphql_public` → 406 `PGRST106`; `metrics` accepted; anon `POST /rpc/today_header` → 401 `42501`).
- **AC-17** (Phase 2 proof) Perf: `tests/hosted/perf.hosted.ts` runs `tests/hosted/perf/today_header_p95.sql` with `psql "$SUPABASE_DB_URL" -X -v ON_ERROR_STOP=1 --single-transaction` ending in `rollback`. Inside: load `fixtures/perf/scale.sql` (D5 dataset), `analyze` the touched tables, then as `authenticated` with the claims of `owner@nexa.test` and of `perf-multi@nexa.test` (20 memberships): 20 warm-up calls, then 200 timed calls of `select * from metrics.today_header()`, each timed with `clock_timestamp()` deltas. p95 (`percentile_cont(0.95)`) < **50 ms** for each user. Writes `reports/hosted/perf.json` `{ formula: "p95 of 200 server-side calls after 20 warm-up", dataset: "<D5 id>", results: [{ rpc, user, p50_ms, p95_ms, max_ms, threshold_ms, pass }] }`. A count of `app.business` taken before and after the script is equal (the rollback held).
- **AC-18** (Phase 2 proof) `prepare` loads the hosted fixture idempotently: after two consecutive loads the Nexa users, businesses and memberships exist exactly once each, with the fixed UUIDs from `fixtures/nexa/seed.sql`, and the native test user (D2) is an owner member of "Nexa Electronics (sample)".
- **AC-19** (Phase 2 proof) `db` runs every `supabase/tests/*_test.sql` against dev and passes. Assertions that need a database holding only the fixture (e.g. `00_fixture_test.sql` "auth.users holds exactly the 4 fixture emails") run unchanged locally and are `skip`ped with a reason only when `current_setting('app.test_target', true) = 'hosted'` (set via `PGOPTIONS='-c app.test_target=hosted'`). The pgTAP extension is dropped at the end of the job (`if: always()`).
- **AC-20** (Phase 1 local, Phase 2 proof) Hosted e2e (`E2E_TARGET=dev`): the browser never sends a request to `/auth/v1/otp` (the helper fulfils it with `200 {}` via `page.route`, and a counter asserts zero requests reached the network); the code comes from admin `POST /auth/v1/admin/generate_link` (`type: magiclink`, `email_otp`) and is verified through the UI against real dev auth. Admin helpers run only when the URL is loopback or (`E2E_TARGET=dev` and the URL ref is in `refs.json` `dev`); any other host throws before a request. Tests tagged `@local-only` (need Mailpit or real sends) are excluded with `--grep-invert @local-only`, and `summary` lists how many were excluded. Hosted runs set `trace: 'off'`, `video: 'off'`. 01a AC-27 (no email, code or token in console or test logs) holds in hosted mode.

**Smoke suite (read-only, any target)**
- **AC-21** (Phase 1 local, Phase 2 proof) Playwright project `smoke` = `e2e/smoke/**` plus `e2e/api/exposure.spec.ts`, no `setup` dependency, no admin key, no Mailpit. Cases: (a) `GET /auth/v1/health` → 200; (b) `GET /rest/v1/__exposure_probe` with `Accept-Profile: metrics` answers with a PostgREST error code, not 5xx; (c) the web build opens on Sign-in with no page errors (01a `app-opens`); (d) signed out, `/` and a deep link (`/?from=smoke`) land on Sign-in (auth redirect); (e) anon RPC denied; (f) `src_tally`, `cdm`, `app`, `public`, `graphql_public` not exposed. `regression.yml` `dev`+`smoke` is green (Phase 2).
- **AC-22** (Phase 1) Write guard: a Playwright fixture used by every smoke test records each request from `page` and from the `request` fixture. After each test it fails if any request has a method other than `GET`, `HEAD`, `OPTIONS`, except exactly `POST <SUPABASE_URL>/rest/v1/rpc/today_header` (the anon-denial probe). A self-test (`e2e/smoke/write-guard.selftest.spec.ts`, local project only, not in `smoke`) proves a `POST /rest/v1/…` makes the fixture fail.

**Maestro (nightly, Android emulator) — moved to 01c (Raja, 2026-12-20)**
- **AC-23** (**moved to 01c**; was Phase 2 proof) Flows `.maestro/01-request-code.yaml` and `.maestro/02-verify-today-signout.yaml` run on the emulator against dev with the native test user (D2): open app → Sign-in → enter email → "Send code" → OTP screen with S2; then `tests/hosted/helpers/mint-otp.mjs` mints the code and flow 02 enters it → Today shows "Nexa Electronics (sample)" and S6 → ☰ → "Sign out" → Sign-in with S9 → Android Back → still Sign-in (Today not shown). JUnit at `reports/junit/maestro.xml`. When green, "Native back after sign-out" leaves the manual checklist (Android only; iOS stays manual).
- **AC-24** (**moved to 01c**; was Phase 1 static, Phase 2 proof) The `maestro` job: `timeout-minutes: 45`; Maestro CLI downloaded as a pinned release zip and checked against a sha256 written in the workflow (no `curl | bash`); emulator via `reactivecircus/android-emulator-runner@v2` with a fixed API level; APK built on the runner (`expo prebuild -p android --clean` + `./gradlew :app:assembleRelease`), not on EAS. The minted code is registered with `::add-mask::` before use and passed only via `maestro test -e OTP=…`. Uploaded artifacts are only `reports/junit/maestro.xml` and failure screenshots (never `~/.maestro/tests/**`). No retry: a flaky pass is not possible (one attempt).

**Sentry (web + native)**
- **AC-25** (Phase 1 unit) `apps/mobile/src/lib/sentry.ts` calls `Sentry.init` once with: `dsn` = `EXPO_PUBLIC_SENTRY_DSN`; `enabled` = DSN non-empty **and** `EXPO_PUBLIC_APP_ENV` ∈ {`dev`, `staging`, `production`}; `environment` = `EXPO_PUBLIC_APP_ENV`; `sendDefaultPii: false`; `tracesSampleRate: 0`; `replaysSessionSampleRate: 0`; `replaysOnErrorSampleRate: 0`; `attachScreenshot: false`; `attachViewHierarchy: false`; `beforeSend: scrubEvent`; `beforeBreadcrumb: scrubBreadcrumb`. With no DSN or `APP_ENV` unset/`local` (local dev, PR CI, Jest), Sentry is disabled and sends nothing. Unit test mocks `@sentry/react-native`.
- **AC-26** (Phase 1 unit) `scrubEvent`/`scrubBreadcrumb` (`apps/mobile/src/lib/scrub.ts`, pure, never throws; on an internal error it returns `null`, i.e. drops the event) replace with `[redacted]`: email addresses; any `\b\d{6}\b`; JWT-shaped strings (`eyJ…\.eyJ…\.…`); `sb_publishable_…`/`sb_secret_…`; values of keys matching `/(e-?mail|otp|code|token|access_token|refresh_token|apikey|authorization|password|cookie|session)/i` at any depth in `request`, `extra`, `contexts`, `tags`, `breadcrumbs[].data`; query strings of every URL (`request.url`, breadcrumb `data.url`, `data.to`/`from`), except the `sentry_canary` nonce. They delete `event.user` entirely and drop `request.data` and `request.cookies`. Messages, exception values and breadcrumb messages are scrubbed in place. The canary nonce and non-PII text (e.g. "TypeError: x is undefined") survive. Tests use synthetic `.test` emails and JWTs built at run time (no literals; 01a AC-25 rule).
- **AC-27** (Phase 2 proof) Web canary: `e2e/hosted/sentry-canary.spec.ts` (`@hosted-only`) opens the dev web build at `/?sentry_canary=<16 hex nonce>&sentry_payload=<url-encoded planted text>` where the planted text holds a `.test` email, a 6-digit number and a run-time JWT. Within ≤ 5 min the Sentry API returns an event with tag `canary=<nonce>`, `environment=dev`, and the JSON of the full event contains none of the planted email, number or JWT (nor its payload segment). The canary handler (`apps/mobile/src/lib/sentryCanary.ts`) acts only when `EXPO_PUBLIC_APP_ENV === 'dev'` and the nonce matches `^[a-f0-9]{16}$`; otherwise it does nothing (unit-tested).
- **AC-28** (**moved to 01c**; was Phase 2 proof) Native canary: flow 02 ends by opening `aiba:///?sentry_canary=<nonce>&sentry_payload=…`, and the same Sentry API check passes for an event with `contexts.os.name = "Android"`.
- **AC-29** (Phase 1) `npm run build` exits 0 with no `SENTRY_*` variables and makes no upload (PR CI sets `SENTRY_DISABLE_AUTO_UPLOAD=true` [Likely variable name; builder confirms with the pinned SDK]). `scripts/check-bundle-secrets.mjs` gains marker type `sentry_token` = `/sntry[su]_[A-Za-z0-9_+/=-]{20,}/` [Likely prefixes for org/user tokens], with the same redacted output as A7. The DSN is allowed in the bundle (public by design). Tester extends `tests/scripts/check-bundle-secrets.test.ts` (token built at run time).

**Evidence**
- **AC-30** (Phase 1 unit) `node scripts/regression-summary.mjs <artifacts-dir> --run-url <url> --target <t> --mode <m> --sha <sha> [--out <file>]` reads every `**/*.xml` JUnit file (Jest, tap-junit pgTAP, Playwright, Maestro) and every `reports/hosted/*.json`, and writes Markdown: header (target, mode, sha, run URL, UTC date), one row per suite `Suite | Env | Passed | Failed | Skipped | Errors`, up to 20 failing test names per suite (names only, never `<failure>` bodies or `<system-out>`), a hosted-checks table, the perf table (from `perf.json`), the excluded `@local-only` count, and (when given `--ci-median <json>`) the AC-2 line. Exit 1 when it finds no report at all, or a file is not parseable (names the file). Fixture artifacts live in `fixtures/junit/**`.
- **AC-31** (Phase 2 proof) The `summary` job (`if: always()`) downloads all artifacts of the run, runs the script, appends the output to `$GITHUB_STEP_SUMMARY` and uploads it as `regression-summary` (`summary.md`).
- **AC-32** (Phase 1) `sdlc/releases/README.md` exists with sections: Record layout (`<Rn>.md` + `<Rn>/evidence/`), How to copy evidence (`gh run download <id> -n regression-summary -D sdlc/releases/<Rn>/evidence/<yyyy-mm-dd>-<target>-<mode>/`), Retention (Actions 90 days, repo 1 year), Environments and their GitHub configuration (names only), Prod smoke how-to, Purge how-to, What stays manual. `_template.md` gains a hosted-checks table, the Maestro row (env dev until 01c), a link field for `summary.md`, and the manual list per intent "Still manual after 01b". Asserted by `tests/governance/releases.test.ts` (headings present).

**Purge of `.test` users**
- **AC-33** (Phase 1 unit) `scripts/hosted/purge-test-data.mjs --target <t> [--include-fixture] [--dry-run]` exits 2 with a reason **before any network call** (unit test asserts the mocked `fetch` was never called) when: `--target` is not `dev` (incl. `prod`, `staging`, `local`, missing); `SUPABASE_URL` host is not `<ref>.supabase.co` with `ref` in `refs.json` `dev`; `SUPABASE_SECRET_KEY` is empty.
- **AC-34** (Phase 1 unit) It lists users with `GET /auth/v1/admin/users?page=<n>&per_page=1000` until a page is short, and selects only emails ending in `.test` that match `^e2e-[a-z0-9]+-` (per-run users) — plus the 4 fixture emails with `--include-fixture`. A non-`.test` email is never selected, whatever the flags. `--dry-run` deletes nothing. Deletion: `DELETE /auth/v1/admin/users/<id>` (memberships cascade). Output is counts only: `listed`, `selected`, `deleted`, `failed`, then `remaining_test_users` from a re-list; never an email or id. Exit 1 if any delete failed.
- **AC-35** (Phase 2 proof) On dev: counts before/after recorded in plan.md; `prepare` runs the purge (no flags) before the suites and the `e2e` job runs it again at the end (`if: always()`).

**Production gate (agent sessions)**
- **AC-36** (Phase 1) The hook exits 2 with a reason for: `supabase config push` with any target, incl. dev and `--local` (class 2b); `eas build` without `--profile` (EAS's default profile is `production` [Likely]) or with a profile other than `dev` (class 3); `eas update` without `--channel dev` or `--branch dev`, incl. `--auto` (class 3); any `eas` subcommand not on the EAS allowlist (e.g. `channel:edit`, `channel:create`, `update:republish`, `update:roll-back-to-embedded`, `update:delete`, `branch:delete`, `env:create`, `env:update`, `env:delete`, `secret:create`, `credentials`, `device:create`) (class 3); `gh workflow run` (or `gh workflow run` via `--ref`) of a workflow not in {`ci.yml`, `regression.yml`, `deploy-dev.yml`}; `gh workflow run regression.yml` with `target` ≠ `dev` given by `-f`/`--raw-field`/`-F`/`--field` (incl. `target=prod`, `target=staging`) or with `--json` (input unreadable → fail closed); `gh api` with method other than GET to a path containing `/dispatches`, `/actions/secrets`, `/actions/variables`, `/environments` (class 7); `gh secret set|delete|remove` and `gh variable set|delete` (class 7).
- **AC-37** (Phase 1) The hook exits 0 for: `eas build --profile dev --platform android`, `eas update --channel dev --message x`, `eas whoami`, `eas build:list --profile dev --json`, `eas update:list`, `eas channel:list`, `npx eas-cli@28.5.0 whoami`; `gh workflow run regression.yml`, `gh workflow run regression.yml -f target=dev -f mode=smoke`, `gh workflow run ci.yml`, `gh run list|view|download|watch`, `gh secret list`, `gh variable list`, `gh api repos/{owner}/{repo}/actions/runs`; `supabase db push --remote=postgresql://postgres.yyzwkuhxkuodzpatpkfc:x@<pooler-host>:5432/postgres` (dev ref read from the pooler user `postgres.<ref>` or host `db.<ref>.supabase.co`) — and exits 2 for the same command with a non-dev 20-letter ref.
- **AC-38** (Phase 1) `.claude/hooks/refs.json` is byte-identical to `{ "dev": ["yyzwkuhxkuodzpatpkfc"] }` (+ newline). Every 01a AC-30/31 hook case still passes. `tests/governance/no-foreign-refs.test.ts` scans the tracked tree (`git ls-files`, excluding `node_modules`) with the hook's `REF_PATTERNS` and finds no Supabase ref other than the dev ref.

**Hosted auth email**
- **AC-39** (Phase 2, manual, recorded) On the EAS dev build on a real Android phone, Raja requests a code with his own address and receives it from the custom SMTP sender within 2 min; the message headers show SPF and DKIM pass for the sending domain (Raja's verified SES domain). [Uncertain] If the SES account is still in the sandbox, Raja's address must first be a verified SES identity, or the send is rejected. The verifier records date, device and "pass" in plan.md, never the address.

## Functional requirements
- **FR-1 Dev deploy.** `deploy-dev.yml` applies migrations to dev and publishes an EAS update on channel `dev` on every code merge to `main`; it starts a new EAS dev build only when the native fingerprint changed (AC-3–AC-7).
- **FR-2 Regression.** `regression.yml` runs nightly (dev, full) and on dispatch (target × mode), fails closed for unconfigured or forbidden combinations, uploads evidence and notifies Raja through a GitHub issue (AC-8–AC-13).
- **FR-3 Hosted-only checks.** Drift, auth config, exposure and perf on dev (AC-14–AC-17); hosted fixture, pgTAP and e2e (AC-18–AC-20).
- **FR-4 Smoke.** Read-only, secret-free suite for any target (AC-21, AC-22).
- **FR-5 Native (moved to 01c).** Maestro sign-in → Today → sign-out → Back on an Android emulator (AC-23, AC-24).
- **FR-6 Error tracking.** Sentry on web and native with PII scrubbing and a dev-only canary (AC-25–AC-29).
- **FR-7 Evidence and hygiene.** Summary script, releases README/template, purge (AC-30–AC-35).
- **FR-8 Governance.** Production-gate additions; no new refs (AC-36–AC-38).

## Non-functional requirements
- **Security.** All hosted credentials live in GitHub **Environments** (`dev` now; `staging`, `prod` later), each restricted to deployment branch `main`, so no PR or feature-branch run can read them. `prod` never holds a secret: prod is smoke-only and smoke uses only the URL and the publishable key. Jobs request the narrowest `permissions`. No secret is passed on a command line where it could echo; values go through `env:`. Admin helpers and scripts check the target ref against `refs.json` before any request (positive allowlist; a prod ref can never match because it is never written in the repo). The Supabase personal access token is account-wide [Likely]: it is stored only in the `dev` environment, and only if the dev account holds no other project (D3).
- **Privacy.** No email, OTP, token, key, DSN-less event or Sentry payload is printed in CI logs; the summary script prints test names and counts only. Sentry sends no user object, IP-derived user, request body, cookie, replay or screenshot. Test identities are `.test` addresses except the native test user (D2), which is the AWS SES mailbox simulator address `success@simulator.amazonses.com`, not a person.
- **Performance.** `today_header` server-side p95 < 50 ms on the D5 dataset (AC-17). Deploy ≤ 20 min (AC-3). PR CI median ≤ 10 min (AC-2); 01b adds nothing to PR CI except Jest/governance tests and the Sentry/expo-updates deps (≤ 1 min [Likely]).
- **Reliability.** No retries into green: Playwright keeps `failOnFlakyTests` in CI; Maestro runs once. Nightly and deploy share the `hosted-dev` concurrency group (never interleave a migration with a test run). Scheduled workflows are disabled by GitHub after 60 days without repo activity [Likely]; the summary of the last nightly is the canary for that (Risks).
- **Cost.** Public repo: standard runners free [Likely]. Nightly ≈ 30–60 runner-min (Maestro ≤ 45, the rest in parallel ≤ 20). EAS: one cloud build per native change; updates per merge.
- **Accessibility.** No new UI.

## Data model changes
**None. No migration, so 01b does not need the schema lock.** [Certain for the design below] Data touched on dev without DDL:
- Hosted fixture (AC-18): DML only, idempotent (`on conflict do nothing`), same fixed UUIDs as `fixtures/nexa/seed.sql`. Users: preferred via admin `POST /auth/v1/admin/users` with fixed `id` and `email_confirm: true` (stable contract) [Uncertain that hosted accepts `id`; fallback: the `auth.users`/`auth.identities` inserts of `seed.sql`, made idempotent]; `app.business`/`app.membership` rows via `psql` (`fixtures/hosted/tenancy.sql`, `-v native_email=…` for D2).
- Perf dataset (AC-17): inside one transaction that rolls back; nothing persists.
- pgTAP extension: created for the `db` job, dropped at the end (`if: always()`); not in our schemas, so the drift check ignores it.
- Per-run e2e users: removed by purge (AC-35).
Any step that needs a function, table, grant or extension that persists on dev is out of spec and comes back to the architect (and then needs the schema lock).

## Existing code affected
- `.github/workflows/ci.yml`: `static` job env adds `SENTRY_DISABLE_AUTO_UPLOAD: 'true'` and `EXPO_PUBLIC_APP_ENV` unset (Sentry off). No other change.
- `.claude/hooks/production-gate.mjs`: classes 2b, 3 (EAS allowlist), new class 7 (`gh`), `--remote=<url>` ref extraction (AC-36/37). `refs.json` unchanged.
- `scripts/check-bundle-secrets.mjs`: `sentry_token` marker (AC-29).
- `apps/mobile/app.json`, new `apps/mobile/eas.json`, new `apps/mobile/metro.config.js` (Sentry `getSentryExpoConfig` [Likely]), `apps/mobile/app/_layout.tsx` (init + `Sentry.wrap` + canary hook), new `apps/mobile/src/lib/{sentry,scrub,sentryCanary}.ts`, `apps/mobile/package.json` (deps).
- `.gitignore`: `apps/mobile/android/`, `apps/mobile/ios/` (prebuild output, never committed).
- `jest.config.js`: `tests` project `testPathIgnorePatterns` adds `/tests/hosted/` (hosted tests run only via `test:hosted`).
- `playwright.config.ts`: hosted mode (`E2E_TARGET`): `trace`/`video` off, `smoke` project scope (AC-21), webServer env adds `EXPO_PUBLIC_APP_ENV`/`EXPO_PUBLIC_SENTRY_DSN` when set.
- Tester paths (tester edits; builder never): `e2e/helpers/users.ts` (`assertAdminTarget` replaces `assertLocalSupabase`), `e2e/helpers/test.ts` (hosted sign-in via intercept + `generate_link`), `e2e/auth.setup.ts`, `@local-only` tags, `supabase/tests/00_fixture_test.sql` hosted skips (AC-19), `fixtures/nexa/seed.sql` idempotent.
- `sdlc/releases/_template.md`, new `sdlc/releases/README.md`.

## Backward compatibility & data migration
- No schema change. The first `deploy-dev` run applies 01a's three migrations to dev for the first time. [Uncertain] dev must have no conflicting objects; `preflight` for deploy prints `migration list` first, and the builder's first run is a dispatch whose `migrate` job runs `db push --dry-run` only (input-less: a repo variable `DEPLOY_DEV_DRY_RUN=true` for the first run, then removed).
- Adding `expo-updates` and `@sentry/react-native` changes the native fingerprint: the first deploy starts the first EAS dev build (there is no earlier build to break).
- Hook behaviour change: `eas build` without `--profile`, `eas update` without `--channel dev`, and `supabase config push` to dev are now blocked in agent sessions (were allowed). No 01a workflow or script uses them [Certain, grep].
- Rule from now on (for 02+): migrations deploy before the app update, so each migration must keep the previous app version working (expand, then contract in a later release).

## API / interfaces
### GitHub configuration (exact names; values never in the repo)
| Scope | Kind | Name | Content |
|---|---|---|---|
| Environment `dev` (deployment branches: `main` only) | variable | `SUPABASE_REF` | `yyzwkuhxkuodzpatpkfc` |
| | variable | `SUPABASE_URL` | `https://<ref>.supabase.co` |
| | variable | `SUPABASE_PUBLISHABLE_KEY` | publishable key (public in the bundle anyway) |
| | variable | `E2E_NATIVE_EMAIL` | `success@simulator.amazonses.com` (AWS SES mailbox simulator, D2; not a person) |
| | secret | `SUPABASE_DB_URL` | session-pooler URI incl. password (IPv4; runners have no IPv6 to `db.<ref>` [Likely]) |
| | secret | `SUPABASE_SECRET_KEY` | a dedicated `sb_secret_…` key named `ci-regression`, revocable alone |
| | secret | `SUPABASE_ACCESS_TOKEN` | personal access token (D3) |
| | secret | `EXPO_TOKEN` | Expo robot token with access to this project only |
| | secret | `SENTRY_AUTH_TOKEN` | Sentry org token (source maps / releases) |
| | secret | `SENTRY_API_READ_TOKEN` | Sentry token with `event:read` only (canary check) |
| Environments `staging`, `prod` (01c / release; `prod`: required reviewer Raja) | variable | `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | smoke only; `prod` holds **no secrets** |
| Repository | variable | `SENTRY_DSN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL`, `REGRESSION_ASSIGNEE` | DSN is public by design; `SENTRY_URL` = `https://de.sentry.io` (EU region, D7 [Likely host]; used by source-map upload and the canary's event query); assignee = Raja's GitHub login |
| Repository | setting | branch protection `main` requires `ci-gate` | carried from 01a |
This supersedes the intent's provisional names: `SUPABASE_DEV_DB_PASSWORD` → `SUPABASE_DB_URL` (dev env); `SUPABASE_DEV_SECRET_KEY` → `SUPABASE_SECRET_KEY` (dev env); `DEV_SUPABASE_URL`/`DEV_SUPABASE_PUBLISHABLE_KEY` → `SUPABASE_URL`/`SUPABASE_PUBLISHABLE_KEY` (dev env); `REGRESSION_WEBHOOK_URL` is not created (decision 1). Same names per environment let one job definition serve every target.

### EAS environment `development` (Expo dashboard)
`EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, `EXPO_PUBLIC_SENTRY_DSN`, `EXPO_PUBLIC_APP_ENV=dev` (plain text); `SENTRY_AUTH_TOKEN` (visibility "secret"); `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL` (plain). Used by `eas build --profile dev` and by `eas update --environment development` [Likely flag in eas-cli 28].

### Supabase dev dashboard (Raja, by hand; never `config push`)
API exposed schemas = `metrics` only; Auth: email provider on, phone off, sign-ups open (01a Q2), OTP length 6, expiry 600 s, custom SMTP = Raja's existing AWS SES account (D2): host = the SES SMTP endpoint `email-smtp.<region>.amazonaws.com` of the region where his sending domain is verified, port 587 (STARTTLS), user/password = SES SMTP credentials (region-specific, derived for an IAM user limited to `ses:SendRawEmail`; never the account's access keys), sender address on the verified domain; credentials are entered in the Supabase dev dashboard only, never in GitHub, EAS or the repo, `email_sent` rate limit = 30/h (≤ 100, D6), magic-link subject and template copied from `supabase/templates/otp.html`, site URL `aiba://`. The nightly auth check (AC-15) is the drift alarm.

### App env (build-time, `EXPO_PUBLIC_*`)
Existing `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`; new `EXPO_PUBLIC_SENTRY_DSN`, `EXPO_PUBLIC_APP_ENV` (`local` default | `dev` | `staging` | `production`).

### Test/script env
`E2E_TARGET` (`local` default | `dev` | `staging` | `prod`), `E2E_NATIVE_EMAIL`, `SUPABASE_URL`, `SUPABASE_REF`, `SUPABASE_SECRET_KEY` (dev only), `SUPABASE_DB_URL` (dev only), `SUPABASE_ACCESS_TOKEN` (dev only), `SENTRY_API_READ_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT`, `SENTRY_URL`, `HOSTED_EMAIL_RATE_MAX` (default 100).

### Scripts (builder) — each exits non-zero on failure
| Script | Purpose |
|---|---|
| `scripts/hosted/preflight.mjs` | AC-9 rules; writes outputs |
| `scripts/hosted/purge-test-data.mjs` | AC-33/34 |
| `scripts/hosted/check-drift.sh` | `migration list` comparison + `db diff` (AC-14); prints object names, never the DB URL |
| `scripts/eas-fingerprint-gate.mjs` | AC-6 |
| `scripts/regression-summary.mjs` | AC-30 |
| `scripts/ci-timing.mjs` | AC-2 (uses `gh run list`/`gh api` with `GITHUB_TOKEN`) |
Root `package.json` scripts added: `test:hosted` = `jest -c jest.hosted.config.js --ci` (testMatch `tests/hosted/**/*.hosted.ts`, JUnit `reports/junit/hosted.xml`); `test:smoke` = `playwright test --project=smoke`; `purge:dev` = `node scripts/hosted/purge-test-data.mjs --target dev`; `regression:summary` = `node scripts/regression-summary.mjs`. The six CLAUDE.md verification commands are unchanged and need no hosted access.

## Repo & tooling layout
### Versions (pinned; do not change without a spec amendment)
Supabase CLI **3.7.0** (devDependency + `supabase/setup-cli@v1`, as 01a) [Certain]. `eas-cli` **28.5.0** (npm latest on 2026-12-20 [Certain]) via `expo/expo-github-action@v8` `eas-version: 28.5.0` [Likely major tag]. `expo-updates` `~58.0.24`, `@sentry/react-native` `~8.28.1` (SDK 58 bundled versions [Certain]; npm latest 8.40.1 is not SDK-58-validated, do not use). Node 24 (`.nvmrc`). Actions already in `ci.yml`: `actions/checkout@v4`, `actions/setup-node@v4`, `actions/upload-artifact@v4`, `dorny/paths-filter@v3` [Certain]; new: `actions/download-artifact@v4`, `actions/setup-java@v4` (Temurin 17), `gradle/actions/setup-gradle@v4`, `reactivecircus/android-emulator-runner@v2` [Likely current majors; builder confirms each tag exists before use]. Maestro CLI: the latest stable release on the day the builder adds it, pinned by version + sha256 in the workflow and recorded in plan.md [Uncertain: not checkable from this session]. Emulator API level 34, `google_apis`, `x86_64` [Likely].

### `deploy-dev.yml`
`on: push: branches: [main]` + `workflow_dispatch` (no inputs). `concurrency: { group: hosted-dev, cancel-in-progress: false }`. `permissions: contents: read`.
1. `changes` (copy of `ci.yml`'s two-filter job).
2. `preflight` (`environment: dev`): `preflight.mjs --target dev --mode deploy`.
3. `migrate` (`environment: dev`, timeout 15): `supabase migration list --remote="$SUPABASE_DB_URL"`; `supabase db push --remote="$SUPABASE_DB_URL" --skip-vault --yes` (`--dry-run` instead while `vars.DEPLOY_DEV_DRY_RUN == 'true'`).
4. `drift` (`environment: dev`, timeout 15): `scripts/hosted/check-drift.sh` (same as AC-14).
5. `app` (`environment: dev`, timeout 20, needs drift): setup-node, `npm ci`, `expo/expo-github-action@v8` (`eas-version: 28.5.0`, `token: ${{ secrets.EXPO_TOKEN }}`); in `apps/mobile`: `eas update --channel dev --environment development --message "${GITHUB_SHA::7}" --non-interactive`; `npx sentry-expo-upload-sourcemaps dist` [Likely command] with `SENTRY_AUTH_TOKEN/ORG/PROJECT`; `node ../../scripts/eas-fingerprint-gate.mjs` → if `build=true`: `eas build --profile dev --platform android --non-interactive --no-wait`.

### `regression.yml`
Triggers and inputs per AC-8. Workflow `permissions: contents: read`; `concurrency: { group: hosted-${{ inputs.target || 'dev' }}, cancel-in-progress: false }`; env `EXPO_NO_TELEMETRY=1`, `E2E_TARGET=<target>`.
1. `preflight` (`environment: <target>`, timeout 5): AC-9.
2. `canary` (if `inputs.canary`): `exit 1` with message "deliberate canary failure".
3. `static` (full): as `ci.yml` static (evidence on the nightly SHA).
4. `prepare` (full, dev, timeout 15): purge (AC-35), hosted fixture (AC-18).
5. `hosted-checks` (full, dev, needs prepare, timeout 20): `check-drift.sh`, then `npm run test:hosted` (auth config, exposure via Management API, perf); uploads `hosted-reports` (`reports/junit/hosted.xml`, `reports/hosted/*.json`).
6. `db` (full, dev, needs hosted-checks so drift is known first, timeout 15): `PGOPTIONS='-c app.test_target=hosted' supabase test db --remote="$SUPABASE_DB_URL"` [Likely: CLI installs pgTAP itself], then the `ci.yml` pgTAP→JUnit loop against `$SUPABASE_DB_URL` (same `shell: bash`, `ON_ERROR_STOP`, `drop extension if exists pgtap` with `if: always()`).
7. `e2e` (full, dev, needs prepare, timeout 20, one job, `--workers=1`): `npx playwright install --with-deps chromium`; `npm run test:e2e -- --grep-invert @local-only` with `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` from the env vars, `EXPO_PUBLIC_APP_ENV=dev`, `EXPO_PUBLIC_SENTRY_DSN=${{ vars.SENTRY_DSN }}`, `SUPABASE_SECRET_KEY`, `SENTRY_API_READ_TOKEN`; final step purge (`if: always()`).
8. `maestro` (full, dev, needs prepare, timeout 45): setup-java 17, setup-gradle, `npm ci`, prebuild + `assembleRelease` with the dev `EXPO_PUBLIC_*` and `SENTRY_DISABLE_AUTO_UPLOAD=true`; emulator runner script: install APK → `maestro test .maestro/01-request-code.yaml` → `node tests/hosted/helpers/mint-otp.mjs` (prints `::add-mask::<code>` then writes the code to a step-local file read by the next command, never echoed) → `maestro test -e OTP="$OTP" -e CANARY=<nonce> .maestro/02-verify-today-signout.yaml --format junit --output reports/junit/maestro.xml`.
9. `smoke` (both modes, needs preflight, timeout 15, `environment: <target>`, **no secrets**): build web with the target's URL/key and `EXPO_PUBLIC_APP_ENV` = target name mapped (`dev`/`staging`/`production`) but **without** a DSN (smoke never emits Sentry events), `npm run test:smoke`.
10. `summary` (`if: always()`, `permissions: actions: read`): download all artifacts, `node scripts/ci-timing.mjs --json > ci-median.json || true` (informational), `regression-summary.mjs … --ci-median ci-median.json`.
11. `notify` (`if: always()` on schedule/dispatch, `permissions: issues: write`): `gh` with `GITHUB_TOKEN`. Any job failed or cancelled → find the open issue with label `regression-failure` and title `Regression failing: <target>`; comment with run URL + summary link, else create it assigned to `vars.REGRESSION_ASSIGNEE` (assignment sends Raja GitHub's notification e-mail). All green → if such an issue is open, comment "Recovered: <run URL>" and close it. Creates the label if missing.

### Hosted OTP for tests — decision
**Chosen: admin `generate_link` on dev only, with the UI's send intercepted.** Playwright fulfils `POST /auth/v1/otp` in the browser (no email leaves), then mints the code with the dev secret key and types it in; `verifyOtp` runs against real hosted auth. The native flow cannot intercept, so it makes **one real send per night** to the AWS SES mailbox simulator `success@simulator.amazonses.com` (D2; accepted by SES and reported as delivered, not counted against bounce metrics [Likely]; doubles as the SMTP canary), then mints the code the same way.
Why: (a) Mailpit does not exist on hosted, and reading a real inbox needs a mailbox, a second vendor and its API key; (b) sends to `.test` addresses would bounce at the SMTP provider every night, which can get the sending domain suspended and blocks internal testers; (c) Supabase's test-OTP setting covers phone numbers only [Likely]; (d) an Auth "send email" hook would put test code in the production path. Cost: the e2e send path is proven only by the single native send and AC-39, and `generate_link` resets the user's send window [Likely, 01a helper note]. The secret key lives only in the `dev` environment; helpers refuse any non-dev host; codes are never logged (masked in Maestro).

### Production gate changes (agent sessions only)
The hook runs only inside Claude Code sessions (PreToolUse). GitHub Actions never loads it, so CI deploys need **no** hook exemption and none is added: no "CI mode", no env-var bypass (an agent could set it). The CI side is guarded by Environments (main-only secrets) and `preflight.mjs`. Changes:
- **2b** `supabase config push` → always blocked ("hosted auth/API config is dashboard-managed; config.jsonc holds local-only values (C6 rate limit)").
- **2c** `--remote=<postgres URL>`: read the ref from the user `postgres.<ref>` or host `db.<ref>.supabase.co`; allowed only if in `dev`; any other URL that is not loopback → blocked (today every non-local URL is blocked; this is the one widening, needed so an agent can re-run `check-drift.sh` steps against dev).
- **3** EAS becomes an allowlist: read subcommands (`whoami`, `login`, `logout`, `help`, `diagnostics`, `config`, `project:info`, `build:list`, `build:view`, `build:run`, `update:list`, `update:view`, `channel:list`, `channel:view`, `branch:list`, `branch:view`, `env:list` with `--environment development` only, `fingerprint:compare`), plus writes `build --profile dev` and `update --channel dev`/`--branch dev`. Everything else → blocked. Version flags (`--version`, `-v`) → allowed.
- **7 (new) `gh`**: `workflow run` allowlist and `target` rule; `gh api` non-GET to dispatch/secrets/variables/environments paths; `secret|variable set|delete|remove`. Method detection: `-X/--method`; `gh api` with `-f/-F/--field/--raw-field/--input` and no method defaults to POST (gh behaviour [Likely]) → treated as a write.
- `refs.json` unchanged (AC-38). Staging/prod refs are never added; their environments hold them.

## UX flows & screens
**Stub for the designer.** Architect's view: no screen, copy or flow changes in 01b. Items to confirm:
1. Sentry sends no personal data, so no consent prompt is proposed; a line in the privacy notice before the pilot (R1 gate) — designer/Raja confirm.
2. OTA updates (`expo-updates` defaults: check on launch, apply on next launch) are silent; no "update available" UI in R1.
3. The dev-only Sentry canary (`?sentry_canary=`) has no UI and is compiled out of non-dev builds.
4. Carried copy questions from the intent (unknown auth error → E2; cross-tab sign-out → E8) stay open, not 01b scope.

## Test strategy
| AC | Level | File / proof | Phase | Prod smoke-safe |
|---|---|---|---|---|
| 1, 2 | proof + unit (`median`) | plan.md; `tests/scripts/ci-timing.test.ts` + `fixtures/ci/*.json` | 1/2 | n/a |
| 3, 4, 6 | proof + unit | runs on main; `tests/scripts/eas-fingerprint-gate.test.ts` | 1/2 | n/a |
| 5, 8, 10 | static (YAML parse) | `tests/governance/workflows.test.ts` | 1 | n/a |
| 7 | static | `tests/governance/eas-config.test.ts` | 1 | n/a |
| 9 | unit + proof | `tests/scripts/preflight.test.ts`; prod dispatches | 1/2 | yes (refuses) |
| 11–13 | proof | dispatch/nightly URLs, issue link | 2 | n/a |
| 14 | proof (green + red) | `check-drift.sh` runs | 2 | no |
| 15 | unit + hosted | `tests/hosted/lib/auth-config.test.ts` (in `npm run test`), `tests/hosted/config.hosted.ts` | 1/2 | no (needs PAT) |
| 16 | hosted + e2e API | `tests/hosted/config.hosted.ts`, `e2e/api/exposure.spec.ts` | 2 | exposure: yes |
| 17 | hosted SQL | `tests/hosted/perf.hosted.ts`, `tests/hosted/perf/today_header_p95.sql`, `fixtures/perf/scale.sql` | 2 | no |
| 18 | hosted | `tests/hosted/fixture.hosted.ts`, `fixtures/hosted/tenancy.sql` | 2 | no |
| 19 | pgTAP on dev | `supabase/tests/*` | 2 | no |
| 20 | e2e hosted | `e2e/helpers/*`, all `e2e/*.spec.ts` | 1 (local guard tests) / 2 | no |
| 21, 22 | e2e smoke + self-test | `e2e/smoke/*.spec.ts`, `e2e/smoke/write-guard.selftest.spec.ts` | 1/2 | **yes** |
| 23, 24, 28 | Maestro + static | `.maestro/*.yaml`, `tests/governance/workflows.test.ts` | 1/2 | no |
| 25–27 | unit + e2e hosted | `apps/mobile/src/lib/{sentry,scrub,sentryCanary}.test.ts`, `e2e/hosted/sentry-canary.spec.ts` | 1/2 | no |
| 29 | script test | `tests/scripts/check-bundle-secrets.test.ts` | 1 | n/a |
| 30, 31 | unit + proof | `tests/scripts/regression-summary.test.ts` + `fixtures/junit/**` | 1/2 | n/a |
| 32 | static | `tests/governance/releases.test.ts` | 1 | n/a |
| 33–35 | unit + proof | `tests/scripts/purge-test-data.test.ts` (mocked fetch) | 1/2 | refuses prod |
| 36–38 | hook + static | `tests/hooks/production-gate.test.ts` + `fixtures/hooks/*.json`, `tests/governance/no-foreign-refs.test.ts` | 1 | n/a |
| 39 | manual | plan.md | 2 | n/a |
Tester: keep `tests/hosted/lib/*.test.ts` (pure functions) inside the normal `tests` Jest project; only `*.hosted.ts` needs the network.

## Proposed architecture changes
01b needs the **architecture lock** (new workflows, deploy path, Sentry, gate semantics, Environments). Proposed rows for architecture.md's decision log (to add when 01b holds the lock on main; not edited now):
| Date | Decision | Reason | Feature |
|---|---|---|---|
| 2026-12-20 | Hosted credentials live in GitHub Environments `dev`/`staging`/`prod` (deployment branch `main` only) under the same names (`SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_DB_URL`, `SUPABASE_SECRET_KEY`, …); `prod` holds no secrets (smoke only, anon) | One job definition per target; PR/feature runs cannot read hosted secrets; prod cannot be written from CI | 01b |
| 2026-12-20 | Dev deploy = `deploy-dev.yml` on code merge to main: `db push --remote=<pooler URL> --skip-vault`, drift check, then `eas update --channel dev`; fingerprint runtime version; EAS dev build only on fingerprint change. Migrations deploy before the app and must be backward compatible (expand/contract) | No manual steps; old builds keep working | 01b |
| 2026-12-20 | Hosted auth/API config is managed in the dashboard and asserted nightly; `supabase config push` is never used (hook-blocked, CI-banned) | `config.jsonc` holds local-only values (C6 rate limit, loopback site URL) | 01b |
| 2026-12-20 | Policy 2(a) reads "deploy applies, nightly verifies": the nightly never applies migrations; it fails on history mismatch or non-empty `db diff` | A nightly that applies would hide a broken deploy | 01b |
| 2026-12-20 | Hosted test sign-in = admin `generate_link` on dev only with the UI send intercepted; one real native send per night to the AWS SES mailbox simulator (`success@simulator.amazonses.com`) | No hosted Mailpit; `.test` sends would bounce and risk the sending domain | 01b |
| 2026-12-20 | Perf dataset "Nexa ×20": per-business volume ×20 from 03 on; for tenancy tables 1,000 businesses / 5,000 users / 1 user with 20 memberships (pilot ceiling 50 × 20); metric RPC gate = server-side p95 of 200 calls < 50 ms, in a rolled-back transaction | Network RTT from US runners to Mumbai would swamp a client-side timing; nothing persists | 01b |
| 2026-12-20 | Sentry (`@sentry/react-native`, SDK-58 version) on web and native: no PII (`sendDefaultPii` off, user removed, scrubber), no replay, no tracing; EU data region; DSN public, tokens secret | Raja decision 4 and D7; DPDP | 01b |
| 2026-12-20 | Regression failure notice = GitHub issue `Regression failing: <target>` (label `regression-failure`) assigned to Raja; closed on recovery | Raja decision 1; no webhook secret | 01b |
| 2026-12-20 | Production gate: EAS allowlist (`build --profile dev`, `update --channel dev`, reads); `gh` class 7 (no non-dev dispatch, no secret/variable writes); `config push` always blocked; refs.json stays dev-only | Default EAS profile is `production`; agents must not touch hosted settings or prod runs | 01b |
| 2026-12-20 | Workflow features merge in two phases: Phase 1 ACs gate the PR; Phase 2 (scheduled/dispatch/deploy proofs) run on main and gate "shipped" | `schedule`/`workflow_dispatch` and main-only Environments need the workflow on main | 01b |
Also for architecture.md: Environments table gains the GitHub Environment and EAS environment names per row; Stack/CI line names Sentry and `deploy-dev.yml`/`regression.yml`. Roadmap (orchestrator, on main): add row "01c staging-env" (decision 2), which may take Maestro (decision 3).

## Risks & areas of concern
- **First push to dev** [Uncertain]: dev may already hold objects made by hand; `db push` could fail or the drift check could go red on day one. Mitigation: dry-run first (Backward compatibility).
- **Management API field names** (auth config, PostgREST config) [Likely, not run]: the first hosted run may need spec amendments to AC-15/16.
- **PAT scope** (D3, resolved): a personal access token can act on every project of the account [Likely]. Raja confirms when creating it whether the dev account holds other projects; if it does, drop the Management API checks (fall back to `GET /auth/v1/settings` + anon probes) rather than store the token.
- **Fixture on hosted** [Uncertain]: admin create with fixed `id`, or direct `auth.users` inserts whose columns may differ between hosted GoTrue and the CLI-pinned local one.
- **pgTAP on hosted** [Likely]: `supabase test db --remote` handles the extension; fixture-only assertions must skip on hosted without weakening the local run (AC-19); this is a tester judgement per assertion.
- **Maestro** is the most likely slip (emulator boot, Gradle ~15–20 min [Uncertain], 45-min cap). Decision 3 moves AC-23/24/28 to 01c if 01b passes 2 weeks.
- **Sentry**: config plugin/metro integration on SDK 58 + Expo Router 58 [Likely]; event API query shape for the canary [Uncertain]; Sentry EU region chosen (D7); `SENTRY_URL` host `de.sentry.io` [Likely] to be confirmed when the org is created.
- **Latency**: runners are in the US, dev in Mumbai (~250 ms RTT [Likely]); e2e timeouts may need hosted-only increases (tester), never weaker assertions.
- **Scheduled workflow auto-disable** after 60 days of no repo activity [Likely]: a quiet period silently stops nightlies; the release template asks for the last nightly date.
- **Internal testers on dev** sign in with real emails (PII in dev auth); kept by D8. Purge procedure covers only test identities, never tester accounts.
- **SES sandbox** [Uncertain]: a sandboxed SES account delivers only to verified identities (mailbox simulator addresses still work). Until production access is granted, every internal tester (D8) and Raja's own address (AC-39) must be verified identities in SES, and the account's daily quota (200/day in sandbox [Likely]) caps dev sign-ins. Raja checks the account status before AC-39.
- **Hook stays a guard rail**: scripts can still bypass string matching; Environments and main-only secrets are the real control.

## Decisions needed (Raja) — resolved 2026-12-20 (all recommended answers)
- **D1 Two-phase merge** — **resolved: two-phase merge.** Merge 01b when Phase 1 ACs are green; Phase 2 proofs run on main, fixes come in follow-up PRs from the same branch; 01b is "shipped" only after Phase 2.
- **D2 Native test address** — **resolved: AWS SES mailbox simulator `success@simulator.amazonses.com`** stored as `E2E_NATIVE_EMAIL`. SMTP provider = Raja's existing AWS SES account (verified sending domain), via the SES SMTP endpoint with SES SMTP credentials entered in the Supabase dev dashboard only. [Uncertain] If SES is in the sandbox, only verified recipients receive mail (simulator addresses still work): affects internal testers (D8) and AC-39 (Raja's address must be verified).
- **D3 Supabase PAT** — **resolved: store it in the `dev` environment only if the dev account has no other project** (Raja confirms when creating it); otherwise skip the Management API checks and fall back to `GET /auth/v1/settings` + anon probes.
- **D4 Android package id** — **resolved: `ai.business.advisor`.**
- **D5 Perf dataset** — **resolved: 1,000 businesses / 5,000 users** (+ 1 user with 20 memberships), as in the decision-log row above.
- **D6 Hosted email rate limit** — **resolved: 30/h on dev; nightly alarm if > 100** (`HOSTED_EMAIL_RATE_MAX`).
- **D7 Sentry region** — **resolved: EU** (`SENTRY_URL` = `https://de.sentry.io` [Likely]); Raja creates the org and project.
- **D8 Who signs in on dev** — **resolved: open sign-ups kept** for internal testers (01a Q2; real emails in dev auth).

## Spec decisions
| Date | # | Decision | Decided by |
|---|---|---|---|
| 2026-12-20 | D1 | Two-phase merge: Phase 1 ACs gate the PR; Phase 2 proofs on main gate "shipped" | Raja (recommended) |
| 2026-12-20 | D2 | Native test address = AWS SES mailbox simulator `success@simulator.amazonses.com`; SMTP = Raja's existing AWS SES (SES SMTP endpoint + SES SMTP credentials, entered only in the Supabase dev dashboard); replaces the draft's Resend example. [Uncertain] sandbox: verified recipients only (simulator exempt) | Raja |
| 2026-12-20 | D3 | Store the Supabase PAT (dev environment) only if the dev account has no other project; Raja confirms on creation; else fall back as in Risks | Raja (recommended) |
| 2026-12-20 | D4 | Android package id `ai.business.advisor` | Raja |
| 2026-12-20 | D5 | Perf dataset 1,000 businesses / 5,000 users (+ 1 user × 20 memberships) | Raja (recommended) |
| 2026-12-20 | D6 | Hosted `email_sent` rate 30/h; nightly alarm if > 100 | Raja (recommended) |
| 2026-12-20 | D7 | Sentry EU data region | Raja |
| 2026-12-20 | D8 | Open sign-ups on dev kept for internal testers | Raja (recommended) |
| 2026-12-20 | — | Maestro/native ACs moved to 01c: AC-23, AC-24, AC-28, FR-5, and the `maestro` job/artifact parts of AC-10/AC-11 (job 8 of `regression.yml` is not built in 01b). Marked in place, not deleted. Native Back after sign-out stays on the manual checklist. Architect rewords AC-10/AC-11 before plan step 7 | Raja (plan approval) |

## Open questions
[Uncertain] items not blocking the plan: exact Management API field names (AC-15/16); `SENTRY_DISABLE_AUTO_UPLOAD` and `sentry-expo-upload-sourcemaps` names in `@sentry/react-native` 8.28; `eas update --environment` and `expo-updates fingerprint:generate` syntax in eas-cli 28.5.0 / expo-updates 58; Maestro version; whether `generate_link` is rate-limited after a real send (fallback: wait 61 s between flows 01 and 02).

## Out of scope
Per intent: staging/prod provisioning and deploys, EAS `staging`/`production` channels and profiles (→ 01c / release), iOS builds, store submission, phone OTP, replica freshness (02), perf of RPCs beyond `today_header` (04), push notifications, new screens or copy.
