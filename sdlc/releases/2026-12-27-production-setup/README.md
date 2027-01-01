# Production setup with the sample company (not R1)
Date: 2026-12-27 · Database commit: `732c28a7eec8219ad39f87153124034221aa7ba6` · Features: the database part of R1; no app released · Approved by: Raja, 2026-12-27 (both GitHub approvals)

The first production database, holding only Nexa's made-up data. R1 itself still needs its own record and the full release gate.

## Gate
- [x] (a) Full regression green on the release commit, against dev: [run 51922027845](https://github.com/pulsebayai/AIBusinessAdvisor/actions/runs/51922027845)
- [ ] (b) Regression against staging: **waived once** by Raja (2026-12-25), for the sample company only. No real business may be added until staging exists and its full run has passed.
- [ ] (c) Manual checklist on staging: not done, same waiver
- [x] (d) Raja's approval: [release run 52052215765](https://github.com/pulsebayai/AIBusinessAdvisor/actions/runs/52052215765), `prod-db`, given for the list and again for applying it
- Shipped-figure gate: not applicable, no real business

## Database
32 migrations listed for a new, empty project, then applied: `20261220000100_schemas.sql` to `20261226000701_cdm_profit_and_loss_check.sql`. The run ended with "Every migration file is in the production history".

## Figures compared with dev
Same read-only query on both, on 2026-12-27. Production's row was run by Raja; no agent queried production.
| | Dev | Production |
|---|---|---|
| Tally time (UTC) | 2026-12-25 15:30:20 | 2026-12-25 15:30:20 |
| Figures shown | 35 of 35 | 35 of 35 |
| Fingerprint of all figures, comparisons and statuses | `c4257b827d470318ec971818a87f9004` | `c4257b827d470318ec971818a87f9004` |

Not compared: health ratings, action cards and insights.

## Prod smoke (read-only)
| Suite | Run | Passed | Failed | Skipped |
|---|---|---|---|---|
| Playwright smoke | [52104589728](https://github.com/pulsebayai/AIBusinessAdvisor/actions/runs/52104589728) | 13 | 0 | 0 |

Summary: `evidence/2026-12-27-prod-smoke/summary.md`, copied from the run's log.

## Known issues / open
- The smoke run started without asking for an approval, so the `prod` environment most likely has no required reviewer. It holds no secrets. Raja to add the reviewer and the `main` branch limit. `prod-db` is not affected: its approvals are on record and the release refuses to run without a reviewer.
- Sign-in by email code is not proven in production.
- No app points at production yet (planned from 1 January 2027).
