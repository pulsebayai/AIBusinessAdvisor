# Architecture: AI Business Advisor
Status: approved · Updated: 2026-12-20

## Stack
- **Mobile app:** Expo (React Native) + TypeScript, Expo Router. Reason: Android + iOS, native push with action buttons (FR-141), which iOS web push does not offer.
- **Backend:** Supabase "advisor core" (Postgres 17, Auth, RLS, Edge Functions in TypeScript, pg_cron). Region ap-south-1 (Mumbai).
- **Rules, metrics, scoring:** deterministic, in SQL functions/jobs in `metrics` or TS Edge Functions (decided per feature spec). LLM (Ask AI, R2) only explains.
- **Tests:** Jest (jest-expo) + React Native Testing Library; pgTAP via Supabase CLI (DB/RLS); Playwright against the Expo web build for PR e2e; Maestro on Android emulator in nightly regression. ESLint + `tsc`.
- **CI/CD:** GitHub Actions; EAS Build/Update (channels dev, staging, production); Supabase CLI migrations.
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
| Env | Supabase | Data | App |
|---|---|---|---|
| dev | advisor-core-dev | synthetic Nexa sample org only | EAS channel dev |
| staging | advisor-core-staging | synthetic only | EAS channel staging (internal testers) |
| prod | advisor-core-prod | real pilot businesses | store builds / EAS channel production |
Real Tally data lives only in prod (and in the Tally sync DB). Merge to main → dev. Staging and prod only via Stage 5b.

## Release & regression policy (every release)
Regression = the whole suite (unit, DB/security, e2e). Tests accumulate; never edited to pass.
1. **Every PR:** full suite in CI; merge only when green; PR carries the AC → test → result table. Target ≤ 10 min: lint/typecheck/unit/build, pgTAP, and e2e shards as parallel jobs; each DB/e2e job gets its own ephemeral database (`supabase start`) built only from migration files. No shared DB, no secrets, no lanes in PR CI.
2. **Nightly** against dev: full suite incl. Maestro on Android emulator; failure notifies Raja. Plus checks PR CI cannot prove: (a) dev has every migration (apply, then diff live schema vs files); (b) query speed on realistic volume (Nexa scaled ×20, p95 thresholds per metric RPC); (c) hosted-only behaviour (Data API exposed schemas exclude `src_*`, auth settings, replica freshness < 20 min from Tally sync).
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
