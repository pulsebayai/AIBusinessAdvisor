# Intent: Walking skeleton (01a) — sign-in to Today shell, with PR CI and governance
Author: Claude (sdlc-planner) for Raja · Status: approved (Raja, 2026-12-20) · Date: 2026-12-20
Roadmap item: 01a-walking-skeleton (split from 01; 01b-regression-kit follows) · Release: R1 · Moves product metric: enabler, none directly. Trust ("a wrong rupee is worse than no rupee") depends on 02–07 shipping through a gate that proves tenancy isolation (RLS) and catches regressions. That gate has to exist before the first figure does.

## Problem
There is no code, no CI and no deployed environment yet. Features 02–07 need a monorepo, an auth + tenancy model (`business` ← `membership`), a PR gate, and a release/regression path. Without them, each feature would build its own plumbing, and the release policy in architecture.md could not be enforced. [Certain]

## Proposed outcome
**01a scope (after split):** App + DB, `ci.yml` with docs-only skip, and governance (agents, settings, hook, REVIEW.md). Everything else below under CI (`regression.yml`, summary script, smoke suite), Hygiene (purge procedure, releases README) and Ops (Sentry, dev deploy) moves to **01b**. Success metrics 3 and 4 belong to 01b. 01a runs and proves everything locally and in PR CI; it does not need Expo, store or Sentry accounts.

An owner signs in on the Expo app (dev channel) and sees the Today shell with their business name and an "as of" placeholder ("Not yet synced"). The data comes from one approved RPC/view, never from `src_*`. Every PR runs the full suite on an ephemeral DB. A manual regression run against dev passes and stores evidence. The repo also holds the tooling for the following SDLC roles: agents, production-gate hook, REVIEW.md and release-record template.
Deliverables (roadmap row 01, per the SDLC skill):
- **App + DB:** monorepo `apps/mobile`, `supabase/`, `packages/`. Scripts lint/typecheck/test/test:db/test:e2e/build, each exiting non-zero on failure. Sign-in. `business` + `membership` with RLS. Today shell.
- **CI:** `ci.yml` runs parallel jobs on ephemeral `supabase start`, uploads JUnit artifacts and has a docs-only skip job. `regression.yml` runs nightly against dev and on `workflow_dispatch` against dev|staging|prod (prod = smoke only), with a concurrency group, evidence artifact and failure notice. Also `scripts/regression-summary` and a read-only smoke suite.
- **Hygiene + governance:** synthetic Nexa fixture business, `.test` emails and a purge procedure. `sdlc/releases/README.md` with a record template, plus REVIEW.md. A PreToolUse hook blocking `supabase db push`/migrations against staging/prod refs, `eas update --channel production`, `eas submit` and `git push` to main. `.claude/settings.json` (opus → `claude-opus-5-5`) and the 7 `.claude/agents` files.
- **Ops:** error tracking wired in (or a roadmap item). First deploy to dev: the Supabase project "AIBusinessAdvisor" acts as advisor-core-dev, plus an EAS dev build/update.

## Users & systems affected
Owner (sign-in, Today shell). Raja (approvals, failure notices, account setup). Supabase "AIBusinessAdvisor" (dev; ap-south-1 assumed [Uncertain], to confirm). GitHub Actions, Expo/EAS, error-tracking service. The Tally sync DB is **not touched** [Certain].

## Success metrics
1. PR CI wall time ≤ 10 min (median of the last 10 code-PR runs).
2. A docs-only PR finishes in ≤ 2 min with the suites skipped. A code PR runs all 6 commands.
3. A manual `regression.yml` run against dev passes and uploads an evidence artifact. The nightly run is then green on 5 consecutive nights.
4. Merge to main → migrations on dev + EAS dev update live in ≤ 20 min, with no manual steps.
5. pgTAP proves: a member of business A reads 0 rows of business B, anon reads 0 rows, and `src_*` is absent from exposed schemas.
6. The hook blocks 5 of 5 forbidden commands in a scripted check and allows the dev equivalents.

## Constraints
- Stack, environments, test paths and release policy follow architecture.md. Postgres 17, region ap-south-1.
- Fixtures use only the synthetic Nexa org and `.test` emails. No real GSTIN/PAN, phone numbers or Tally data [Certain].
- staging and prod Supabase projects do not exist yet [Likely]. `regression.yml` can only be *proven* against dev. Staging/prod targets are built and dry-run until the projects exist.
- iOS device builds need an Apple Developer account. Without one, the skeleton proves Android + web only [Certain].
- Holds the **architecture and schema locks** for its duration (first migrations, first architecture choices).
- **Size: does not fit 2 weeks as one feature** [Likely]. The external setup alone is a schedule risk: EAS, store accounts, SMTP/SMS, error tracking, GitHub secrets. See Q5.

## Out of scope
Tally replica and consent (02), `cdm`/`metrics` content (03–04), real freshness values, accountant/sales roles beyond the schema enum, invites, push notifications, Hindi, store submission, staging/prod provisioning.

## Decisions (Raja, 2026-12-20 — accepted all recommendations)
1. Sign-in: email OTP via Supabase Auth; custom SMTP (e.g. Resend) configured in 01b on hosted dev; local/CI use Supabase's Inbucket/Mailpit. Phone OTP before pilot (new roadmap item).
2. Accounts: assume none exist yet. Raja to create Expo/EAS + Google Play by end of 01a; Apple Developer before the R1 release gate.
3. Error tracking: Sentry (01b).
4. GitHub: repo is **public** [Certain, checked 2026-12-20], so branch protection is available, but Actions artifact retention is max 90 days → evidence is copied into `sdlc/releases/<Rn>/evidence/` to meet 1-year retention. Visibility itself is an open item for Raja.
5. Split: yes, 01a then 01b. Branch `feat/01a-walking-skeleton`.
