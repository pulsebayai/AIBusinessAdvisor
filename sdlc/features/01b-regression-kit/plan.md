# Plan: 01b regression kit
Status: not yet written (planner writes steps after the spec is approved) · Branch: feat/01b-regression-kit

## Steps
(planner)

## Decisions
- 2026-12-20 Raja approved the intent with the planner's recommendations (see intent.md "Decisions" 1–4).
- 2026-12-20 Raja approved the spec with all recommended answers; D1–D8 resolved (spec.md "Spec decisions"). D2: SMTP = Raja's existing AWS SES, native test address `success@simulator.amazonses.com`.

## Session log

#### architect · spec draft (technical sections + 39 ACs) · 2026-12-20
- Read: CLAUDE.md (+ product.md, architecture.md, roadmap.md), 01b intent.md, 01a spec.md and plan.md (A1–A9, step 12 canaries), `.github/workflows/ci.yml`, `.claude/hooks/production-gate.mjs` + `refs.json`, `e2e/**` helpers/smoke/api, `supabase/tests/00_fixture_test.sql`, `04_perf_test.sql`, `sdlc/releases/_template.md`, package.json files, `expo/bundledNativeModules.json`; Supabase CLI 3.7.0 `--help` for `db push`, `db diff`, `migration list`, `test db`, `config push`, `link`; npm registry for eas-cli / @sentry/react-native / expo-updates.
- Produced: intent.md status → approved + "Decisions" 1–4; spec.md (draft): 39 ACs split Phase 1 (PR-provable) / Phase 2 (proofs on main), FRs, NFRs, data model (none; no schema lock), existing code affected, backward compatibility, API/interfaces (exact GitHub Environment/secret/variable names, EAS env, dashboard settings), workflows `deploy-dev.yml` + `regression.yml`, hosted OTP decision, production-gate changes (2b, 2c, EAS allowlist, class 7 `gh`), UX stub, test strategy, proposed architecture.md rows, risks, decisions D1–D8. Commit: `spec: 01b draft` (SHA in git log).
- State: spec draft; no code. architecture.md and roadmap.md untouched (no lock on main).
- Assumptions: [Likely] `workflow_dispatch`/`schedule` need the workflow on main → two-phase merge (D1). [Likely] Management API field names for auth/PostgREST config. [Uncertain] hosted fixture via admin create with fixed `id`; Maestro version; Sentry event-query API shape; `generate_link` after a real send.
- Open issues / flag for architecture.md (when 01b holds the lock): the 10 decision-log rows under spec "Proposed architecture changes"; Environments table gains GitHub/EAS environment names; policy 2(a) wording "deploy applies, nightly verifies". Roadmap (orchestrator, on main): grant 01b the architecture lock; add "01c staging-env".
- Next: Raja decides D1–D8; designer confirms the UX stub (no consent prompt, silent OTA); tester reviews ACs and test files; planner writes steps (suggested order: hook + governance tests → evidence/purge/preflight scripts → Sentry → EAS config → workflows → Phase 2 proofs, Maestro last).

#### architect · spec approved, D1–D8 resolved · 2026-12-20
- Read: CLAUDE.md (+ product.md, architecture.md, roadmap.md), 01b spec.md and plan.md; Raja's approval (all recommended answers) and SMTP note (existing AWS SES) as relayed by the orchestrator.
- Produced: spec.md status → approved; D1–D8 marked resolved in place; new "Spec decisions" table; Resend example replaced by AWS SES (dashboard SMTP settings, `E2E_NATIVE_EMAIL` = `success@simulator.amazonses.com`, AC-15 expects an SES SMTP host, hosted-OTP section and decision-log row); AC-7 package id `ai.business.advisor`; AC-39 sandbox note; Sentry EU (`SENTRY_URL` repo variable added to GitHub/EAS/test env); risks updated (PAT, Sentry, D8, new SES-sandbox risk). Commit: `spec: 01b approved, D1–D8 resolved` (SHA in git log).
- State: spec approved; no code; architecture.md and roadmap.md untouched.
- Assumptions: [Likely] SES simulator sends count as delivered and not against bounce/quota metrics; [Likely] Sentry EU API host `de.sentry.io`; [Uncertain] whether Raja's SES account is in the sandbox (if so, verify Raja's and every internal tester's address).
- Open issues: intent.md row 7 still says "SMTP provider (e.g. Resend)"; spec supersedes (planner may align). Flag for architecture.md (when 01b holds the lock): the 10 proposed decision-log rows (Hosted test sign-in row now names the SES simulator; Sentry row names EU region). Roadmap (orchestrator, on main): grant 01b the architecture lock; add "01c staging-env".
- Next: planner writes plan steps; Raja sets up SES SMTP in the dev dashboard, Sentry EU org/project, and confirms D3 when creating the PAT.

#### orchestrator · D4 change · 2026-12-20
Raja changed D4: Android package id is `ai.business.advisor` (replaces `ai.pulsebay.advisor`).
