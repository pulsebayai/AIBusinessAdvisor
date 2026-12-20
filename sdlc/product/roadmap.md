# Roadmap: AI Business Advisor
Updated: 2026-12-20 · Architecture lock: none · Schema lock: none

| # | Feature slug | One-line intent | Product metric | Depends on | Touches (entities / screens / shared code) | Arch change? | Batch | Release | Status |
|---|---|---|---|---|---|---|---|---|---|
| 01 | walking-skeleton | Expo app with sign-in, business + membership, Today shell with "as of"; advisor-core dev project; CI + regression workflow + evidence; agents, hooks; deployed to dev | — | — | auth, business, membership, app shell, CI | yes | — | R1 | in-progress |
| 02 | tally-replica | Replicate Tally sync tables into `src_tally` (event + 15-min fallback), freshness and source-vs-replica count checks; per-source consent | Trust | 01 | src_tally, consent, jobs | yes | — | R1 | planned |
| 03 | cdm-mapping | Map `src_tally` → `cdm` with source/freshness fields; reconciliation after every run; stale figures hidden | Trust | 02 | cdm.*, mapping job | yes | — | R1 | planned |
| 04 | metrics-and-gates | Certified metric definitions (Ossie YAML), metric snapshots, data gates G1–G4, the 15 Dec audit fixes; Data connection screen | Trust | 03 | metrics.*, Data & team screen | yes | — | R1 | planned |
| 05 | health-score | Score + 4 vitals, drill-down with own history and electronics benchmark ranges, "feels right?" feedback; sector profile onboarding | Health credibility | 04 | health_snapshot, benchmark_range, sector_profile, Today | no | — | R1 | planned |
| 06 | action-cards | Rules ADV-01–09 (electronics), ₹ impact + ranking, due days, day strip, "Why?", Tally entries, All insights | Habit, Trust | 04 | advisory, action_schedule, Today, All insights | no | — | R1 | planned |
| 07 | classic-dashboard | Classic dashboard (FR-170) and All tasks | Trust | 04 | Classic, All tasks | no | — | R1 | planned |

Later: R2 engagement (notifications with cap/buttons/snooze, Impact scorecard, assign + dismiss, Ask AI with eval set, accountant invite) · R3 X1 reminders, X2 GSTR-2B upload, X3 compliance calendar, X4 credit-limit risk, cash forecast (G2) · then P1/P2 per PRD §17.

## Releases
Every release passes the Release & regression policy (architecture.md). Records and evidence live in sdlc/releases/.
- R1 — Advisor core (electronics): 01–07 · Status: planned · Exit: shipped-figure gate on the Nexa sample org and ≥ 1 real electronics business
- R2 — Engagement · Status: planned
- R3 — Pilot expansion (X1–X4, cash forecast) · Status: planned

## Batches
(filled in by the Parallel planning checkpoint; candidates after 04: 05 ∥ 07, then 06)
