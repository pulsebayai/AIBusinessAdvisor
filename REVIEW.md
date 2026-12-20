# Review instructions — AI Business Advisor

Used by the `sdlc-reviewer` agent and any human or AI PR reviewer. Read CLAUDE.md, the feature's spec.md and plan.md, and `sdlc/product/architecture.md` first.

Make three passes. Rank each finding **Important** (must fix before merge) or **Nit** (optional), with `file:line`, a suggested fix and the role that should fix it (builder: code; tester: tests; architect: schema/security design; designer: UX). Skip anything CI already enforces (lint, types, failing tests).

## 1. Bugs
- Logic errors, off-by-one, wrong null/empty handling, unhandled promise rejections, race conditions in auth/session state.
- Every screen state from the spec exists: loading, empty, error (with retry), no-permission, offline. Nothing cached or stale is shown as current.
- Timers, retries and network timeouts match the spec (e.g. 10 s request timeout, 60 s resend).
- Regressions in behaviour covered by earlier features.

## 2. Security & privacy
- **Data access:** the app reads only `metrics` RPCs/views (and `cdm` views a spec approves), never `src_*` or `app` directly. Every new table has RLS enabled and policies keyed by `business_id` via `app.is_member`; no INSERT/UPDATE/DELETE policy for `authenticated` unless the spec says so.
- **Functions:** `security invoker` unless the spec says definer; `set search_path = ''`; EXECUTE revoked from `PUBLIC`/`anon`; grants match the spec exactly.
- **Exposure:** Data API exposed schemas stay `["metrics"]` (plus approved `cdm`); `anon` gets nothing.
- **Secrets (public repo):** no keys, tokens, passwords, non-dev Supabase project refs, `.env` files or service-role/`sb_secret_` keys anywhere in the diff or bundle. Only the publishable key reaches the app.
- **PII:** no emails, phone numbers, OTPs or tokens in logs, errors, analytics or test output. Fixtures use the synthetic Nexa org and `.test` emails only; no real GSTIN/PAN/Tally data.
- **Production gate:** no change weakens `.claude/hooks/production-gate.*` or `.claude/settings.json` deny rules without an architect decision.

## 3. Compliance
- Matches spec.md ACs and plan.md steps; no out-of-scope changes; files outside plan.md "Files that change" are explained under "Deviations from plan".
- architecture.md rules: deterministic rules decide, the LLM only explains; every ₹ figure stores formula version + inputs and is labelled "estimate" when it is one; every figure has a comparison and an "as of"; a figure that failed reconciliation or is past its freshness limit shows "Being checked".
- Migrations only from the feature holding the schema lock, forward-only, each with `supabase/rollbacks/<name>.down.sql`; `database.types.ts` regenerated.
- Accessibility: names/roles, focus order, live regions, ≥ 44×44 targets, status never by colour alone (WCAG 2.2 AA).
- **Tests:** none weakened, skipped or deleted; `build:` commits touch no test paths (`**/*.test.ts`, `**/*.test.tsx`, `tests/**`, `e2e/**`, `.maestro/**`, `supabase/tests/**`, `fixtures/**`); `test:` commits touch no source. Each commit's role prefix matches the files it touched.
- PR description carries the AC → test → result table and links intent, spec and plan.
