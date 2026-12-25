# Roadmap: AI Business Advisor
Updated: 2026-12-25 · Architecture lock: none · Schema lock: none

| # | Feature slug | One-line intent | Product metric | Depends on | Touches (entities / screens / shared code) | Arch change? | Batch | Release | Status |
|---|---|---|---|---|---|---|---|---|---|
| 01a | walking-skeleton | Expo monorepo, email-OTP sign-in, business + membership with RLS, Today shell with "as of"; PR CI (full suite, ephemeral DB, docs-only skip); agents, hook, REVIEW.md | — | — | auth, business, membership, app shell, CI, .claude | yes | — | R1 | shipped (PR #1, 2026-12-20) |
| 01b | regression-kit | regression.yml (nightly dev + dispatch, prod smoke), smoke suite, evidence summary + release template, purge procedure, Sentry, first dev deploy (Supabase + EAS), proof-of-kit runs | — | 01a | CI, monitoring, deploy | yes | — | R1 | shipped (PRs #10–#18, 2026-12-24) |
| 01c | staging-env | Staging Supabase project + `staging` GitHub environment, EAS staging channel, regression against staging, prod smoke wiring; before the R1 release gate | — | 01b | CI, deploy, environments | yes | — | R1 | planned |
| 02 | tally-replica | Replicate Tally sync tables into `src_tally` (scheduled 5-min pull), freshness and source-vs-replica count checks; per-source consent | Trust | 01b | src_tally, consent, jobs | yes | — | R1 | shipped (PRs #19–#21, #23, 2026-12-24) |
| 03a | cdm-mapping | Map `src_tally` → `cdm` (ledgers, parties, vouchers, bills, cash and bank) with source/freshness fields; exact reconciliation after every run; figures older than 48 h hidden; Today line says whether figures match Tally | Trust | 02 | cdm.*, mapping job, Today | yes | — | R1 | in-progress (merged, PRs #28–#29; open: first live feed, TalkBack check) |
| 03b | cdm-stock | Items, stock movements, valuation and the stock check (quantity exact, value within 0.5%) | Trust | 03a | cdm.item, cdm.stock_movement, mapping job | yes | — | R1 | in-progress (merged, PR #30; open: one green nightly, phone check) |
| 03c | opening-bills | Tally's opening bills copied and mapped as ordinary bills, the built-in Profit & Loss ledger classified, faster pull after small companies | Trust | 03a, 03b | src_tally, cdm.bill, cdm.bill_allocation, mapping job | yes | — | R1 | in-progress (merged and live on dev, PR #58; green dev regression run 51781566909; open: the layout of opening bills and of the Profit & Loss closing balance in a real Tally company) |
| 04a | metrics-and-gates | Certified metric definitions (Ossie YAML), 35 metrics recalculated within about a minute of new data, data gates G1–G4, the 15 Dec audit fixes; no screen | Trust | 03a, 03b | metrics.*, metrics job | yes | — | R1 | shipped (PRs #26, #33, #34, 2026-12-25; figures show only for the sample company until an accountant certifies the definitions) |
| 04b | data-connection | Data connection screen: per-area checks, gate results and how to fix them in Tally; consent screen | Trust | 04a | Data & team screen, consent | yes | — | R1 | in-progress (merged and live on dev, PRs #38, #52, #59; green dev regression run 51781566909; open: contact address in the build settings, TalkBack check, lawyer's review of the wording) |
| 05a | health-score | Rating rules for cash, margin, collections and stock; score, daily record, electronics sector ranges; no screen | Health credibility | 04a | metrics.health_*, benchmark_range, health job | yes | — | R1 | shipped (PRs #36, #43, 2026-12-25; green dev regression run 51760622286; only the sample company is rated until an accountant certifies the rules) |
| 05b | health-score | Today section, drill-down with own history and sector range, "feels right?" feedback, business type question | Health credibility | 05a | Today, drill-down screen, feedback | no | — | R1 | in-progress (merged and live on dev, PRs #54, #61; green dev regression run 51781566909; open: TalkBack check on an Android phone) |
| 06a | action-rules | Card rules ADV-01, 07, 08, 09 and supplier bills, weekly plan, due days, "Why?", Tally entries, done and dismiss; no screen | Habit, Trust | 05a | metrics.action*, job | yes | — | R1 | in-progress (merged and live on dev, PR #50; green dev regression run 51781566909; only the sample company sees cards until an accountant certifies the rules) |
| 06b | action-screens | Today cards, day strip, "Why?", entries, done and dismiss with a reason, fix link on each vital | Habit, Trust | 06a, 05b | Today | no | — | R1 | in-progress (merged and live on dev, PRs #62, #65; green dev regression run 51781566909; open: TalkBack check, Sentry alert for "Figure looks wrong") |
| 06c | insights-and-tasks | All insights (watch items, good news) and All tasks | Habit | 06a, 04b | All insights, All tasks | yes | — | R1 | in-progress (merged and live on dev, PRs #66, #68; green dev regression run 51791744791; open: TalkBack check; only the sample company sees insights until an accountant certifies the rules) |
| 07 | classic-dashboard | Classic dashboard (FR-170); All tasks moved to 06c | Trust | 04a | Classic | no | — | R1 | in-progress (merged and live on dev, PRs #39, #47, #53; one green dev regression, run 51760622286; open: phone check with TalkBack) |
| 08 | web-app | The app in the browser as a second channel: content policy, sign-in limits, sign out everywhere; dev only until Raja approves it for real businesses | Habit | 01b | app shell, session, web build, deploy | yes | — | R1 | in-progress (W1, W2, W3, W5 merged, PR #44; W4 and W6 in draft PR #49, waiting for the production app settings after 1 January) |

Later: R2 engagement (notifications with cap/buttons/snooze, Impact scorecard, assign, Ask AI with eval set, accountant invite) · R3 X1 reminders, X2 GSTR-2B upload, X3 compliance calendar, X4 credit-limit risk, cash forecast (G2) · then P1/P2 per PRD §17.

## Releases
Every release passes the Release & regression policy (architecture.md). Records and evidence live in sdlc/releases/.
- R1 — Advisor core (electronics): 01a, 01b, 01c, 02–08 · Status: in-progress (01a, 01b, 02, 04a, 05a shipped) · Exit: shipped-figure gate on the Nexa sample org and ≥ 1 real electronics business
- R2 — Engagement · Status: planned
- R3 — Pilot expansion (X1–X4, cash forecast) · Status: planned

## Batches
(filled in by the Parallel planning checkpoint; candidates after 04a: 05b ∥ 07, then 06a, 06b, 06c; 04b fits beside either)
