# Plan: 01b regression kit
Status: not yet written (planner writes steps after the spec is approved) · Branch: feat/01b-regression-kit

## Steps
(planner)

## Decisions
- 2026-12-20 Raja approved the intent with the planner's recommendations (see intent.md "Decisions" 1–4).

## Session log

#### architect · spec draft (technical sections + 39 ACs) · 2026-12-20
- Read: CLAUDE.md (+ product.md, architecture.md, roadmap.md), 01b intent.md, 01a spec.md and plan.md (A1–A9, step 12 canaries), `.github/workflows/ci.yml`, `.claude/hooks/production-gate.mjs` + `refs.json`, `e2e/**` helpers/smoke/api, `supabase/tests/00_fixture_test.sql`, `04_perf_test.sql`, `sdlc/releases/_template.md`, package.json files, `expo/bundledNativeModules.json`; Supabase CLI 3.7.0 `--help` for `db push`, `db diff`, `migration list`, `test db`, `config push`, `link`; npm registry for eas-cli / @sentry/react-native / expo-updates.
- Produced: intent.md status → approved + "Decisions" 1–4; spec.md (draft): 39 ACs split Phase 1 (PR-provable) / Phase 2 (proofs on main), FRs, NFRs, data model (none; no schema lock), existing code affected, backward compatibility, API/interfaces (exact GitHub Environment/secret/variable names, EAS env, dashboard settings), workflows `deploy-dev.yml` + `regression.yml`, hosted OTP decision, production-gate changes (2b, 2c, EAS allowlist, class 7 `gh`), UX stub, test strategy, proposed architecture.md rows, risks, decisions D1–D8. Commit: `spec: 01b draft` (SHA in git log).
- State: spec draft; no code. architecture.md and roadmap.md untouched (no lock on main).
- Assumptions: [Likely] `workflow_dispatch`/`schedule` need the workflow on main → two-phase merge (D1). [Likely] Management API field names for auth/PostgREST config. [Uncertain] hosted fixture via admin create with fixed `id`; Maestro version; Sentry event-query API shape; `generate_link` after a real send.
- Open issues / flag for architecture.md (when 01b holds the lock): the 10 decision-log rows under spec "Proposed architecture changes"; Environments table gains GitHub/EAS environment names; policy 2(a) wording "deploy applies, nightly verifies". Roadmap (orchestrator, on main): grant 01b the architecture lock; add "01c staging-env".
- Next: Raja decides D1–D8; designer confirms the UX stub (no consent prompt, silent OTA); tester reviews ACs and test files; planner writes steps (suggested order: hook + governance tests → evidence/purge/preflight scripts → Sentry → EAS config → workflows → Phase 2 proofs, Maestro last).
