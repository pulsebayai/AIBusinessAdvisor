# Architecture: AI Business Advisor
Status: approved · Updated: 2026-12-21 (01b A13, architecture lock)

## Stack
- **Mobile app:** Expo (React Native) + TypeScript, Expo Router. Reason: Android + iOS, native push with action buttons (FR-141), which iOS web push does not offer.
- **Backend:** Supabase "advisor core" (Postgres 17, Auth, RLS, Edge Functions in TypeScript, pg_cron). Region ap-south-1 (Mumbai).
- **Rules, metrics, scoring:** deterministic, in SQL functions/jobs in `metrics` or TS Edge Functions (decided per feature spec). LLM (Ask AI, R2) only explains.
- **Tests:** Jest (jest-expo) + React Native Testing Library; pgTAP via Supabase CLI (DB/RLS); Playwright against the Expo web build for PR e2e; Maestro on Android emulator in nightly regression. ESLint + `tsc`.
- **CI/CD:** GitHub Actions: `ci.yml` (every PR), `deploy-dev.yml` (code merge to main → dev: migrations, drift check, `eas update --channel dev`), `regression.yml` (nightly dev full + dispatch; smoke for any target); EAS Build/Update (channels dev, staging, production; fingerprint runtime version); Supabase CLI migrations (`db push`, never `config push`).
- **Monitoring:** Sentry (`@sentry/react-native`, US region, `https://sentry.io`) on web and native; no PII (scrubber, no user, no replay, no tracing).
- **Monorepo:** `apps/mobile`, `supabase/` (migrations, functions, tests), `packages/` (shared types, metric definitions).

## Core entities (3 layers, PRD §10A, amended by decision 2026-12-20)
- **L1 `src_tally` (landing replica):** copy of Tally sync tables (`tally_companies`, `tally_masters`, `tally_vouchers`, line tables) with sync batch ids. Read only by the mapping job.
- **L2 `cdm`:** business, party, item, ledger, voucher, voucher_line, bill, bill_allocation, cash_account, stock_movement, party_link/item_link; every row has `source_system`, `source_record_id`, `ingested_at`, `source_updated_at`.
- **L3 `metrics`:** metric_definition (certified, Ossie YAML, versioned), metric_snapshot, data_gate_status, health_snapshot, benchmark_range, advisory/action, action_schedule, advisory_feedback, sector_profile.
- Tenancy: `business` ← `membership` (user, role) → everything keyed by `business_id`.

## Auth & permissions model
Supabase Auth: email OTP (custom SMTP) for the skeleton; phone OTP before pilot (needs SMS provider + India DLT). Roles per business: owner, accountant (P1), sales_staff (P1). All checks server-side via RLS on `cdm`/`metrics` by `business_id` + role. Postgres roles: `replica_writer` (src_tally, 02), `cdm_mapper` (03), `metrics_job` (04); `app_reader` = Supabase's built-in `authenticated` role. Tenancy tables live in the unexposed `app` schema; `app.is_member(business_id, roles)` is the RLS helper. The Data API exposes only `metrics` (plus `cdm` views a spec approves).

## Cross-cutting rules
- The app reads only `metrics` and selected `cdm` views; never `src_*`.
- A figure that failed reconciliation or is past its freshness limit is hidden ("Being checked"), never shown as fact.
- Every ₹ figure stores formula version + inputs; estimates labelled "estimate".
- Status never by colour alone; WCAG 2.2 AA; English first (Hindi P2).
- No PII or secrets in logs; DPDP: per-source consent records.

## External integrations
- **Tally sync DB** (existing, operational-only, Supabase project in a separate org; ref kept out of this public repo (GitHub Actions secret `TALLY_SYNC_PROJECT_REF`)): source for the replica. Fed by the existing local Tally connector (not in this repo).
- Replication into advisor core: scheduled pull (pg_cron/Edge Function) or webhook on sync-batch completion; 15-min fallback.
- LLM provider for Ask AI: R2 decision. Push: Expo Push / FCM / APNs (R2).

## Environments & deploy
| Env | Supabase | Data | App | GitHub Environment | EAS environment |
|---|---|---|---|---|---|
| dev | advisor-core-dev | synthetic Nexa sample org only | EAS channel dev (profile `dev`, Android package `ai.business.advisor`) | `dev` (vars + secrets; deploy and full regression) | `development` |
| staging | advisor-core-staging | synthetic only | EAS channel staging (internal testers) | `staging` (01c) | `preview` (01c) |
| prod | advisor-core-prod | real pilot businesses | store builds / EAS channel production | `prod` (vars only, no secrets, ever; smoke only; required reviewer Raja) | `production` (release) |
Real Tally data lives only in prod (and in the Tally sync DB). Merge to main → dev (`deploy-dev.yml`, migrations before the app, expand/contract). Staging and prod only via Stage 5b. GitHub Environments allow deployment branch `main` only; hosted credentials use the same names in each (`SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, …; values never in the repo).

## Release & regression policy (every release)
Regression = the whole suite (unit, DB/security, e2e). Tests accumulate; never edited to pass.
1. **Every PR:** full suite in CI; merge only when green; PR carries the AC → test → result table. Target ≤ 10 min: lint/typecheck/unit/build, pgTAP, and e2e shards as parallel jobs; each DB/e2e job gets its own ephemeral database (`supabase start`) built only from migration files. No shared DB, no secrets, no lanes in PR CI.
2. **Nightly** against dev (`regression.yml`): full suite (Maestro on Android emulator from 01c); failure opens/comments the GitHub issue `Regression failing: <target>` assigned to Raja, closed on recovery. Plus checks PR CI cannot prove: (a) dev has every migration ("deploy applies, nightly verifies": the nightly never applies; it fails on migration-history mismatch or a non-empty `db diff`); (b) query speed on realistic volume (Nexa scaled ×20, p95 thresholds per metric RPC); (c) hosted-only behaviour (Data API exposed schemas exclude `src_*`, auth settings, replica freshness < 20 min from Tally sync).
   Docs-only skip: changes only under `sdlc/**` or `*.md` run a "what changed" job and skip suites; `.claude/**`, `CLAUDE.md` and `REVIEW.md` always count as code (they steer the agents and are tested). CI never retries into green: Playwright `failOnFlakyTests` in CI. A code PR's last commit before merge must have a full green run. Release evidence cites the last code commit's green run.
3. **Every release** gate before prod: (a) main green · (b) regression passes against staging · (c) manual checklist signed off on staging (real device, Android + iOS) · (d) Raja's approval. Prod after deploy: **smoke only** (API health, auth redirect, RLS denial for anon, `src_*` not exposed, app build opens). No data-writing tests against prod.
4. **Evidence:** every CI/regression run uploads JUnit/JSON/HTML artifacts (≥ 1 year retention where the plan allows; otherwise copied into the repo). Each release commits `sdlc/releases/<Rn>.md` and `sdlc/releases/<Rn>/evidence/`.
**Shipped-figure gate (PRD §15.1):** before a release enables a ₹ figure for a business, it reconciles to Tally on that business.
Release sign-off: Raja · Evidence retention: 1 year · Regulated data never in fixtures: real GSTINs/PANs, customer phone numbers and emails, any real Tally company data (fixtures use the synthetic Nexa org and `.test` emails).

## Test paths (tester ↔ builder boundary)
`**/*.test.ts`, `**/*.test.tsx`, `tests/**`, `e2e/**`, `.maestro/**`, `supabase/tests/**`, `fixtures/**`

## Decision log
| Date | Decision | Reason | Feature |
|---|---|---|---|
| 2026-12-19 | Health score mandatory in pilot, with drill-down (C1); Classic dashboard moves off Home (C6) | Raja's PRD decisions | — |
| 2026-12-20 | New "advisor core" Supabase project holds L2 `cdm` + L3 `metrics` together; raw sources replicated in as landing schemas; Tally sync DB stays operational-only. Supersedes PRD §10A.2a "schemas in the existing project" | Multi-source future; keep app load off the operational DB. Cost: replication hop adds lag and a failure point → replica freshness + reconciliation checks | — |
| 2026-12-20 | Expo (React Native) mobile app | Native push action buttons, Android + iOS | — |
| 2026-12-20 | 3 environments dev/staging/prod; real data only in prod | Release policy | — |
| 2026-12-20 | All 7 SDLC roles on Opus 5.5 (`claude-opus-5-5`) | Skill default; builder is the first to move to a smaller model if cost bites | — |
| 2026-12-20 | Releases: R1 advisor core (electronics), R2 engagement, R3 X1–X4 + cash forecast | Pilot scope too big for one release | — |
| 2026-12-20 | Split 01 into 01a (skeleton + PR CI + governance) and 01b (regression kit + dev deploy); email OTP sign-in first; Sentry for error tracking; feature branches `feat/<NN-slug>` | Raja accepted planner recommendations; 01 was ~3 weeks and 01b depends on account setup | 01a |
| 2026-12-20 | Repo stays **public** until after the pilot | Private repos on GitHub Free have limited Actions minutes. Consequences: no secrets, keys, real Tally/GSTIN/PAN data or the PRD in the repo; keys only in GitHub Actions secrets; secret scanning + push protection on; Actions artifact retention max 90 days, so release evidence is copied into `sdlc/releases/` | — |
| 2026-12-20 | `app` schema (unexposed) for business/membership; only `metrics` exposed; `app_reader` = `authenticated`; npm workspaces, Node 24, Expo SDK 58; production-gate hook also covers Supabase MCP writes to non-dev projects | 01a spec approved by Raja. The connected Supabase account also holds unrelated live projects | 01a |
| 2026-12-20 | Spec amendments A1–A3: (1) every migration's functions lose PUBLIC EXECUTE via `alter default privileges for role postgres revoke execute on functions from public` plus explicit per-function revoke/grant; (2) production gate runs on every MCP tool (`mcp__.*`) and treats any Supabase-named server's non-read tools as writes (dev `project_id` only); (3) local Supabase config is `supabase/config.jsonc` (CLI 3.7.0 default) | Per-schema default revokes are no-ops in Postgres; a second Supabase connector (`mcp__Supabase_<id>__*`) slipped past the gate (F1, Raja approved); CLI 3.7.0 `init` writes JSONC | 01a |
| 2026-12-20 | Amendment A7 (PR #1 review): (1) production gate recognises any MCP server name containing "supabase" incl. `_` before it (`mcp__claude_ai_Supabase__*`) and strips Supabase CLI global flags/honours `--workdir`, `SUPABASE_WORKDIR` and `cd` before judging a write; (2) bundle check also fails on a service-role JWT (decoded `role`), passes the anon JWT, and never prints a matched secret; (3) `.claude/**`, `CLAUDE.md`, `REVIEW.md` are never docs-only; (4) CI fails on flaky Playwright tests; (5) pgTAP JUnit step uses pipefail + `ON_ERROR_STOP` | Reviewer found fail-open gaps in the gate and bundle check, a secret echoed into CI logs, and governance files skipping the suite | 01a |
| 2026-12-20 | Hosted credentials live in GitHub Environments `dev`/`staging`/`prod` (deployment branch `main` only) under the same names (`SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_DB_URL`, `SUPABASE_SECRET_KEY`, …); `prod` holds no secrets (smoke only, anon) | One job definition per target; PR/feature runs cannot read hosted secrets; prod cannot be written from CI | 01b |
| 2026-12-20 | Dev deploy = `deploy-dev.yml` on code merge to main: `db push --remote=<pooler URL> --skip-vault`, drift check, then `eas update --channel dev`; fingerprint runtime version; EAS dev build only on fingerprint change. Migrations deploy before the app and must be backward compatible (expand/contract) | No manual steps; old builds keep working | 01b |
| 2026-12-20 | Hosted auth/API config is managed in the dashboard and asserted nightly; `supabase config push` is never used (hook-blocked, CI-banned) | `config.jsonc` holds local-only values (C6 rate limit, loopback site URL) | 01b |
| 2026-12-20 | Policy 2(a) reads "deploy applies, nightly verifies": the nightly never applies migrations; it fails on history mismatch or non-empty `db diff` | A nightly that applies would hide a broken deploy | 01b |
| 2026-12-20 | Hosted test sign-in = admin `generate_link` on dev only with the UI send intercepted; one real native send per night to the AWS SES mailbox simulator (`success@simulator.amazonses.com`, from 01c with Maestro); SMTP = Raja's AWS SES, credentials only in the Supabase dashboard | No hosted Mailpit; `.test` sends would bounce and risk the sending domain | 01b |
| 2026-12-20 | Perf dataset "Nexa ×20": per-business volume ×20 from 03 on; for tenancy tables 1,000 businesses / 5,000 users / 1 user with 20 memberships (pilot ceiling 50 × 20); metric RPC gate = server-side p95 of 200 calls < 50 ms, in a rolled-back transaction | Network RTT from US runners to Mumbai would swamp a client-side timing; nothing persists | 01b |
| 2026-12-20 | Sentry (`@sentry/react-native`, SDK-58 version) on web and native: no PII (`sendDefaultPii` off, user removed, scrubber incl. event text, frame vars and query strings), no replay, no tracing; EU data region; DSN public, tokens secret | Raja decision 4 and D7; DPDP | 01b |
| 2026-12-20 | Regression failure notice = GitHub issue `Regression failing: <target>` (label `regression-failure`) assigned to Raja; closed on recovery | Raja decision 1; no webhook secret | 01b |
| 2026-12-20 | Production gate: EAS allowlist (`build --profile dev`, `update --channel dev`, reads); `gh` class 7 (no non-dev dispatch, no secret/variable writes); `config push` always blocked; refs.json stays dev-only | Default EAS profile is `production`; agents must not touch hosted settings or prod runs | 01b |
| 2026-12-20 | Workflow features merge in two phases: Phase 1 ACs gate the PR; Phase 2 (scheduled/dispatch/deploy proofs) run on main and gate "shipped" | `schedule`/`workflow_dispatch` and main-only Environments need the workflow on main | 01b |
| 2026-12-20 | Maestro (native e2e on Android emulator) and the staging environment move to 01c "staging-env" | Keeps 01b to dev; native build on the runner is a separate risk | 01b |
| 2026-12-20 | Android package / app id `ai.business.advisor`, independent of any company domain; the EAS project id is public and lives in `app.json` | Raja D4: a separate product domain is planned after the pilot; a store package id cannot change after publishing | 01b |
| 2026-12-20 | 01b A5: the bundle secret check scans Hermes bytecode per string-table entry (from `hermesc -b -dump-bytecode` of the pinned compiler), plus the raw-byte scan for the other markers; an unreadable dump fails the build closed | Hermes packs strings back to back, so a raw scan gave false positives and missed UTF-16 strings | 01b |
| 2026-12-20 | 01b A7: every `regression.yml` run stores its smoke results: the `smoke` job uploads `smoke-reports` (Playwright JUnit), `summary` always runs `regression-summary.mjs` (no hand-written fallback); only `summary.md` is committed as release evidence (no host names) | Release evidence for prod smoke must come from the test reports, not from job status strings | 01b |
| 2026-12-20 | 01b A8: one Postgres-URL classifier (`.claude/hooks/pg-url.mjs`) for the gate and CI scripts; ambiguous URLs (two `@`, target in query, multi-host) fail closed; `--remote` takes a value only with `=`. Every CI job using the dev DB URL first proves the URL's ref equals `SUPABASE_REF` and is a dev ref (`db-guard.mjs`, preflight) and masks the password; hosted DB suites run serially (hosted-checks → db → e2e) | The account holds unrelated live projects; libpq and Go split userinfo differently; perf and pgTAP must not share the dev DB with e2e | 01b |
| 2026-12-20 | 01b A9: a workflow job-level `if:` never reads `vars`, `secrets` or `env`; mode switches (e.g. deploy dry-run) flow as a job output from a step. First dev deploy needs no reset or `migration repair`: `db diff` (CLI 3.7.0) prints migrations→target SQL, so DROPs on an empty dev mean "not applied yet" | Environment variables are not visible to job-level `if:`, so `drift` ran on the dry-run deploy; dev had none of the four schemas | 01b |
| 2026-12-21 | 01b A10: hosted pgTAP settings (`app.test_target`, `search_path`) are set inside the psql session (`-c "set …"` before `-f`), never via `PGOPTIONS`; the `db` job fails closed if the flag is not visible in a session, and logs filtered TAP (results and names only; diagnostics withheld, non-`.test` emails redacted) | The Supabase session pooler does not forward the `options` startup parameter [Likely], so hosted skips did not fire; Actions logs are public | 01b |
| 2026-12-21 | 01b A11: Sentry data region = **US** (`SENTRY_URL` = `https://sentry.io`); supersedes the EU region in the 2026-12-20 Sentry row (rest of that row stands) | Raja decision ("Keep US region"): the org already exists in US and a Sentry org's region cannot change; events carry no PII (scrubber), so no personal data is stored in Sentry | 01b |
| 2026-12-21 | 01b A12: regression `preflight` in mode `full` requires `SENTRY_DSN` (repository variable, passed as `vars.SENTRY_DSN`, the same expression the `e2e` build gets as `EXPO_PUBLIC_SENTRY_DSN`); empty → fail closed naming the variable, never the value; `smoke`/`deploy` ignore it | Run 50742009888 waited 10 min for a canary that could not be sent (DSN stored as a secret, so the build had none) | 01b |
| 2026-12-21 | 01b A13 (Raja approved): the AC-27 canary lists Sentry events with `query=<nonce>` (message substring) + `statsPeriod=1h`, keeping the client-side `canary` tag filter, `environment=dev` and every scrub assertion | `query=canary:<nonce>` is not tag search on the project events endpoint [Likely] and never matched; run 50745874158's event reached Sentry while the test timed out | 01b |
