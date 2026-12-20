# AI Business Advisor — working rules for Claude
@sdlc/product/product.md
@sdlc/product/architecture.md
@sdlc/product/roadmap.md

## Active feature
Determined by branch: a branch containing <NN-slug> → sdlc/features/<NN-slug>/. At session start read its plan.md (checkboxes + latest session log). On main: product-level work only.

## Verification commands (must all pass before a step is done; added in 01-walking-skeleton)
- npm run lint → 0 errors
- npm run typecheck → 0 errors
- npm run test → all pass (Jest)
- npm run test:db → all pass (pgTAP on an ephemeral local Supabase)
- npm run test:e2e → all pass (Playwright on the Expo web build)
- npm run build → exits 0

## Role orchestration
All roles run on Opus 5.5 (`.claude/agents/`). Planner: intent, plan. Architect: spec technical sections, architecture.md, locks. Designer: UX flows and states. Tester: tests first, fixtures. Builder: code and migrations for approved steps only. Verifier and reviewer: read-only. Builder never edits test paths (`**/*.test.ts(x)`, `tests/**`, `e2e/**`, `.maestro/**`, `supabase/tests/**`, `fixtures/**`); tester never edits source. Max 3 builder fix attempts per step, then log `Blocked - needs <role>`. Handoff = plan.md session log.

## Rules
- Follow the AI-native SDLC session start/end routines.
- Never edit, weaken or delete a test to make it pass; fix the code.
- Never work directly on main except roadmap/product docs (with user OK).
- On a feature branch, do not edit roadmap.md, and edit architecture.md only if this feature holds the architecture lock.
- Only the feature holding the schema lock may add database migrations.
- The app never reads `src_*` schemas; only `metrics` and approved `cdm` views.
- Never connect to the Tally sync DB or advisor-core-prod with write access from a dev session.
- Every PR runs the full suite. Every release follows the Release & regression policy (staging gate, manual checklist, evidence in sdlc/releases/). Never run data-writing tests against prod.
