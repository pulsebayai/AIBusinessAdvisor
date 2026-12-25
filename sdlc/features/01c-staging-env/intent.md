# Intent: Staging and production readiness (01c)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-25: "please approve all your default recommendations", answering "shall I build staging and the missing production parts now?") · Date: 2026-12-25
Roadmap item: 01c-staging-env · Release: R1 · Moves product metric: Trust (no wrong or leaked rupee reaches a real owner)

## Problem
R1 cannot be released. The release policy requires a full regression run on staging, and the workflow refuses one. No reviewed way exists to put migrations into production. The Tally reader login is shared by design: adding a real company to it would let dev read real data. The only linking script creates a business called "Nexa live sample".

## Proposed outcome
1. `regression.yml` runs the full suite against staging, and cannot be pointed at production by a wrong setting.
2. One manual workflow deploys migrations to staging; one script, run by Raja, does the same for staging or production with the same steps.
3. Production has its own Tally reader login, and neither reader can be given a company the other one holds.
4. A real business can be linked with its own name, consent version and owner.
5. Staging and production Android builds exist (second PR).

## Success metrics
- A staging full run is green and its summary is stored as release evidence.
- Pointing the `staging` environment at an unmarked project (for example production) stops before any write.
- The production reader reads only its listed companies, and dev's reader is unchanged by installing or removing it.

## Constraints
Public repo: no staging or production ref in it. `prod` holds no secrets. Agents never run anything against staging or production. No schema lock: no migrations. No paid service is created by Claude.

## Out of scope
iPhone: Raja decided on 2026-12-25 to ship Android first and iPhone later. Maestro on an Android emulator (01b moved it here; proposed as 01d, because the manual phone checklist covers R1), store submission, phone OTP, the consent wording, any change to figures.
