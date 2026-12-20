# Intent: Walking skeleton — sign-in to Today shell, with CI, regression kit and dev deploy
Author: Claude (sdlc-planner) for Raja · Status: draft · Date: 2026-12-20
Roadmap item: 01-walking-skeleton · Release: R1 · Moves product metric: enabler, none directly. Trust ("a wrong rupee is worse than no rupee") depends on 02–07 shipping through a gate that proves tenancy isolation (RLS) and catches regressions. That gate has to exist before the first figure does.

## Problem
There is no code, no CI and no deployed environment yet. Features 02–07 need a monorepo, an auth + tenancy model (`business` ← `membership`), a PR gate, and a release/regression path. Without them, each feature would build its own plumbing, and the release policy in architecture.md could not be enforced. [Certain]

## Proposed outcome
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

## Open questions
1. **Sign-in method for the skeleton?** (a) Email OTP via Supabase Auth with custom SMTP, e.g. Resend, because the built-in mailer is rate-limited; phone OTP added before pilot. (b) Phone OTP now, which needs Twilio/MSG91 plus India DLT sender/template registration (often 1–3 weeks). (c) Email magic link. **Recommend (a).** Deep links for magic links are fiddly in Expo, and DLT would block the skeleton.
2. **Which accounts exist today?** (a) Expo/EAS + Google Play Console + Apple Developer. (b) Expo/EAS + Google Play only. (c) None yet. **Recommend at least (b) before week 1 ends.** Apple ($99/yr) is needed before the iOS manual checklist in any release gate.
3. **Error tracking?** (a) Sentry: Expo SDK plus Edge Functions, free tier to start. (b) Expo/EAS Insights only. (c) Defer to a roadmap item. **Recommend (a).** It is cheap to add now and painful to retrofit.
4. **GitHub plan for this private repo?** (a) Team/Pro: branch protection and required checks; artifact retention up to 400 days. (b) Free: no branch protection on private repos, and artifact retention max 90 days. **Recommend (a).** With (b), evidence must be copied into `sdlc/releases/<Rn>/evidence/` to meet 1-year retention, and "merge only when green" is not enforceable.
5. **Split 01?** (a) Keep it as one feature (~3 weeks). (b) **01a** = monorepo, sign-in, business/membership + RLS, Today shell, `ci.yml` with docs-only skip, agents/settings/hook/REVIEW.md. **01b** = `regression.yml`, smoke suite, regression-summary, releases README, purge procedure, error tracking, dev deploy (Supabase + EAS), proof-of-kit runs. **Recommend (b).** Each half is about 1–1.5 weeks, and 01a is not blocked by account setup. Needs your OK to edit roadmap.md on main.
