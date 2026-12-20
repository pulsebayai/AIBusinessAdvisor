# Intent: Regression kit (01b): nightly regression, prod smoke, Sentry and the first dev deploy
Author: Claude (sdlc-planner) for Raja · Status: approved (Raja, 2026-12-20, with the planner's recommendations) · Date: 2026-12-20
Roadmap item: 01b-regression-kit (split from 01; follows 01a, shipped in PR #1) · Release: R1 · Moves product metric: enabler, none directly. Trust depends on 02–07 shipping through the Release & regression policy. 01a built step 1 of that policy (PR CI). 01b builds steps 2–4 (nightly, release gate tooling, evidence) and the first hosted environment they run against.

## Problem
01a proves everything on ephemeral local databases only. Nothing is deployed, so the policy's nightly run, hosted-only checks, prod smoke and release evidence cannot run yet. [Certain] Errors on devices are invisible because there is no error tracking. [Certain] Feature 02 (tally-replica) needs a hosted dev project with migrations applied automatically. Its freshness check (< 20 min) also needs a nightly job to live in. [Certain] Several 01a checks were left as manual items or moved here (AC-29 timing, native a11y, native Back after sign-out). [Certain]

## Proposed outcome
A merge to `main` deploys migrations to advisor-core-dev ("Dev-aibusinessadvisor", ref `yyzwkuhxkuodzpatpkfc`, ap-south-1) and publishes an EAS update on channel `dev` with no manual steps. Every night, `regression.yml` runs the full suite against dev, including Maestro on an Android emulator and the hosted-only checks, and uploads evidence. A failed run reaches Raja. A read-only smoke suite exists and can be dispatched against any environment. Sentry shows device and web errors without PII. A release record template, an evidence summary script and a fixture purge procedure are ready, so R1's release gate can be run as written.

Deliverables (named here; the spec decides how):
- **regression.yml:** nightly on dev, plus `workflow_dispatch` with target `dev|staging|prod` and mode `full|smoke`. `prod` accepts `smoke` only; the workflow refuses `full` there. Concurrency group per target. JUnit/JSON/HTML artifacts. Failure notice.
- **Hosted-only checks (nightly, dev):** (a) dev has every migration: apply, then diff the live schema against the files; (b) query speed: Nexa scaled ×20, p95 threshold on every metric RPC (today: `today_header` only; 04 adds more); (c) Data API exposed schemas exclude `src_*`, auth settings as expected, anon RLS denial. Replica freshness (< 20 min) ships with 02 and plugs into this job.
- **Smoke suite (read-only, prod-safe):** API health, auth redirect, RLS denial for anon, `src_*` not exposed, app build opens (extends `e2e/smoke/app-opens.spec.ts`). It never writes data.
- **Maestro nightly (Android emulator):** sign-in → Today → sign-out, and native Back after sign-out does not return to Today (automates a 01a manual item).
- **Evidence:** `scripts/regression-summary` turns run artifacts into a Markdown summary for `sdlc/releases/<Rn>/evidence/`; `sdlc/releases/README.md` explains the record and where evidence lives (artifacts last 90 days, so evidence is copied into the repo).
- **Hygiene:** a purge procedure for `.test` users and synthetic rows on dev (and later staging), plus a guard so it cannot run against prod.
- **Sentry:** `@sentry/react-native` in the app (native + web), DSN from build env, PII scrubbing (no email, OTP, tokens), source maps uploaded from EAS/CI.
- **First dev deploy:** `supabase db push` to dev from CI on merge to `main`. Hosted dev auth on custom SMTP (01a decision 1). EAS project, dev build (Android internal APK) and `eas update --channel dev`. The C6 raised rate limit (local/CI only) must not reach hosted dev.
- **Carried from 01a:** the AC-29 measurement; the manual checklist kept in `sdlc/releases/_template.md` for what is still manual.

## Carried-in evidence (not re-scoped)
- **AC-28 docs-only path: PROVEN** by PR #8 (roadmap update, 2026-12-20): `docs-only` job green, suites skipped, `ci-gate` green. The verifier records the run URL and wall time in plan.md Proof of done. No new work.

## Users & systems affected
Raja (failure notices, release sign-off, account setup). Owners on the dev build (internal testers only). Supabase dev project (write: migrations, synthetic data, test users). GitHub Actions, Expo/EAS, Sentry, SMTP provider. **Not touched:** the Tally sync DB, other projects in the connected Supabase account, any prod data. [Certain]

## Success metrics (measurable; each becomes an AC)
1. **AC-29 (from 01a):** the median wall time of the last 10 code-PR `ci.yml` runs is ≤ 10 min (`gh run list` query, recorded). 01a ran about 3.5–4 min. [Likely met]
2. Merge to `main` → dev migrations applied and the EAS dev update live in ≤ 20 min, with no manual steps. The next nightly schema diff is empty.
3. A manual `regression.yml` dispatch (dev, full) passes and uploads evidence. The nightly is then green on 5 consecutive nights.
4. A deliberately failing dispatch (canary) notifies Raja in ≤ 15 min after the run ends.
5. The smoke suite passes against dev in `smoke` mode, and a check proves it makes no write calls (no POST/PATCH/DELETE other than auth sign-in reads and RPC reads). `prod` + `full` is refused. `prod` + `smoke` fails closed with a clear message while prod secrets don't exist.
6. Maestro flow green on the Android emulator in the nightly, including native Back after sign-out.
7. A test error from the dev build reaches Sentry in ≤ 5 min. A scripted check shows the event has no email, OTP or JWT.
8. `scripts/regression-summary` on a real run's artifacts produces a summary that lists every suite with pass/fail/skip counts and the run URL.
9. The purge procedure on dev removes all `.test` users created by tests (count before/after recorded) and refuses a non-dev/staging target.
10. The production gate still blocks every 01a AC-30 case (the suite stays green, and no new refs are added to `refs.json`).

## Constraints
- Architecture.md policy, environments and test paths apply. The repo is public, so keys and DSNs live only in GitHub Actions secrets or variables and EAS env, never in the repo. Push protection stays on. [Certain]
- Only the dev ref is allowed by the production gate. Staging and prod Supabase projects don't exist yet. [Certain] Recommendation (01a reviewer note): keep the gate fail-closed and don't add staging/prod refs to `refs.json` (they would become public). Architect amends the spec text.
- Data-writing tests run against dev only; never prod. [Certain]
- Holds the **architecture lock** (new workflows, Sentry, deploy path). Schema lock not needed if no migration is required [Likely]; the architect confirms. If the purge or perf seeding needs a DB function, the schema lock is needed too.
- Size: about 2 weeks; at the limit. [Uncertain] Maestro on an emulator is the most likely to slip. Fallback: move Maestro and the native checks to a 01c, and keep the rest.

## Out of scope
- Provisioning the staging/prod Supabase projects, staging/prod deploys and EAS `staging`/`production` channels. Reason: R1 has no figure to release until 04–07, staging needs its own account setup, and 01b can't prove them without the projects. The dispatch targets exist and fail closed. Recommend a small "staging-env" item before the R1 gate (roadmap proposal below).
- Store submission, iOS device builds (no Apple Developer account), phone OTP, replica freshness check (02), metric RPC perf beyond `today_header` (04), push notifications.
- New app features or copy changes. The open designer questions below stay questions.

## Cost and schedule risks
- **Nightly Maestro on an Android emulator:** standard GitHub-hosted runners are free for public repos [Likely], but an emulator job takes about 20–40 min per night [Uncertain] and is the slowest and flakiest part. If the repo goes private after the pilot (decision 2026-12-20), nightly minutes count against the 2,000 free min/month: about 30 × (emulator + suite) ≈ 1,000–1,500 min [Uncertain]. Mitigation: build the APK on the runner (Gradle), not on EAS; run Maestro locally on the emulator, not Maestro Cloud (paid); cap the job at 45 min.
- **EAS free tier:** limited builds per month [Uncertain]. Only the dev build uses EAS; updates (OTA) on each merge, not builds.
- **Hosted e2e sign-in:** the 01a e2e reads OTPs from local Mailpit, which hosted dev doesn't have. The nightly needs another way to get a code (e.g. the admin API on dev with the service key from a secret). This is an architect question with its own risk. [Likely solvable]
- **Custom SMTP** needs a verified sending domain (DNS). That can take days. [Uncertain]

## Raja must set up (before the step that needs it)
| # | What | Becomes (GitHub Actions unless noted) |
|---|---|---|
| 1 | Supabase personal access token (dev deploy) | secret `SUPABASE_ACCESS_TOKEN` |
| 2 | Dev DB password | secret `SUPABASE_DEV_DB_PASSWORD` |
| 3 | Dev service/secret key (hosted e2e, purge) | secret `SUPABASE_DEV_SECRET_KEY` |
| 4 | Dev URL + publishable key (build env; public in the bundle anyway) | variables `DEV_SUPABASE_URL`, `DEV_SUPABASE_PUBLISHABLE_KEY` + EAS env (dev) |
| 5 | Expo account, EAS project, access token | secret `EXPO_TOKEN` (project id goes in `app.json`, public) |
| 6 | Sentry org + project (React Native), DSN, auth token for source maps | variable `SENTRY_DSN` (+ EAS env), secret `SENTRY_AUTH_TOKEN`, variables `SENTRY_ORG`, `SENTRY_PROJECT` |
| 7 | AWS SES (Raja's existing account, D2): verified sending domain + SES SMTP credentials (region endpoint `email-smtp.<region>.amazonaws.com`, port 587, IAM user limited to `ses:SendRawEmail`); production access or verified recipients if still in the sandbox | entered in the Supabase dev dashboard only (Auth → SMTP), never in GitHub, EAS or the repo |
| 8 | Failure-notification channel (see Q1) | none if GitHub issue/email; else secret `REGRESSION_WEBHOOK_URL` |
| 9 | Branch protection on `main` requiring `ci-gate` (carried from 01a) | repo setting |
| — | Final names and scopes: spec.md "API / interfaces → GitHub configuration" supersedes rows 1–6 and 8 (GitHub Environment `dev`; no webhook secret, decision 1). plan.md Phase 2 says which step needs which item | — |
| — | Later (not 01b): staging/prod projects and their `STAGING_*` / `PROD_*` secrets; Apple Developer before the R1 gate | — |

## Decisions (Raja, 2026-12-20: approved with the planner's recommendations)
1. **Failure notice:** a failed `regression.yml` run opens (or comments on) a GitHub issue assigned to Raja. Uses the workflow's `GITHUB_TOKEN` only; no webhook secret (`REGRESSION_WEBHOOK_URL` is not created).
2. **Staging/prod provisioning stays out of 01b.** It becomes a future roadmap row "01c staging-env" (staging Supabase + EAS staging channel + staging regression proof), before the R1 release gate. The `staging`/`prod` dispatch targets exist in 01b and fail closed.
3. **Split rule:** if 01b runs past 2 weeks, Maestro and the native checks move to 01c; the rest of 01b ships.
4. **Sentry on web and native** (one Sentry project, both platforms).

## Questions for Raja (answered above under Decisions)
1. Failure notice: (a) the workflow opens or updates a GitHub issue assigned to you (no secret; recommended), (b) GitHub's default email for scheduled-run failures only, or (c) a Slack/Discord/email webhook?
2. Agree that staging/prod provisioning stays out of 01b, with a separate "staging-env" roadmap item before the R1 gate?
3. If 01b runs over 2 weeks, may Maestro + native checks split off into a 01c?
4. Accept Sentry on web as well as native (same project, two platforms)?

## Open designer copy questions (carried from 01a; not 01b scope)
- An unknown auth error currently shows E2 (network copy). Should it get its own message?
- Web cross-tab sign-out currently shows E8 ("session expired") in the other tab. Is that the right copy?

## Still manual after 01b (stays in `sdlc/releases/_template.md`)
Focus-ring style (2 px blue), TalkBack/VoiceOver announcements, native OTP autofill, ≤ 2 s warm start; iOS anything (no device builds). Native Back after sign-out leaves this list if success metric 6 is met.

## Roadmap proposal (for the orchestrator; roadmap.md is edited on main only)
- 01b takes the architecture lock (schema lock only if the architect needs a migration).
- Add a row "01c staging-env" (staging Supabase + EAS staging channel + staging regression proof), depending on 01b, needed before the R1 release gate; it may also take Maestro if Q3 = yes.

## Assumptions
[Uncertain] Public-repo standard runners stay free and KVM-capable for the emulator. [Uncertain] EAS free-tier quota is enough for a handful of dev builds. [Likely] No migration is needed in 01b. [Likely] The dev ref is not a secret (it's already in `refs.json`); the dev keys are.
