# Release Rn — <name>
Date: · Commit: <sha> · CI run: <url> · Features: · Approved by: <Raja, date>

Procedure: architecture.md "Release & regression policy" (Stage 5b). Copy this file to `sdlc/releases/<Rn>.md` and the run summaries/result files into `sdlc/releases/<Rn>/evidence/` (Actions artifacts expire after 90 days; evidence is kept 1 year).

## Gate
- [ ] (a) `main` CI green on the release commit (link)
- [ ] (b) Regression (full suite) passes against **staging** (link)
- [ ] (c) Manual checklist below signed off on staging, real device (Android; iOS from the first iPhone release)
- [ ] (d) Raja's approval (in chat; quote date)
- [ ] Shipped-figure gate (PRD §15.1): every ₹ figure enabled for a business reconciles to Tally on that business

## Automated regression
| Suite | Env | Run | Passed | Failed | Skipped |
|---|---|---|---|---|---|
| Jest (unit) | staging | | | | |
| pgTAP (DB/RLS) | staging | | | | |
| Playwright (e2e, web) | staging | | | | |
| Maestro (Android) | not run (01c) | | | | |

Run summary: `sdlc/releases/<Rn>/evidence/<yyyy-mm-dd>-<target>-<mode>/summary.md` (link) · Last nightly on dev (date + run URL): · Excluded @local-only tests (from summary):

## Hosted checks (nightly / dispatch against dev; from summary.md)
| Check | Env | Run | Result |
|---|---|---|---|
| Drift (migration history + `db diff`) | dev | | |
| Auth config (AC-15) | dev | | |
| Exposure (`db_schema` = `metrics`, PostgREST probes) | dev | | |
| Perf `today_header` p95 < 50 ms (both users) | dev | | |
| Purge counts before / after | dev | | |

## Acceptance criteria covered (new in this release)
| Feature | AC | Test | Result |
|---|---|---|---|

## Manual checklist (staging, real device: Android; iOS from the first iPhone release)
R1 is Android only (Raja, 2026-12-25): mark each iOS part "deferred, no iPhone build". It is required again for the first release that ships an iPhone app.
Tester: · Devices / OS versions: · Build / EAS channel:
Still manual after 01b (intent): focus ring, TalkBack/VoiceOver, OTP autofill, warm start, native back after sign-out (until Maestro, proposed 01d), iOS anything.
- [ ] Sign in with email OTP, and sign out
- [ ] Native back after sign-out does not return to Today — Android back button and iOS swipe-back (AC-15 native, C10)
- [ ] Focus ring is visible: 2 px blue on every focusable control (A11Y-1 / AC-33 style, C10)
- [ ] TalkBack (Android) and VoiceOver (iOS) announce screen titles, errors and the freshness line (A11Y-2/3)
- [ ] Switch access (Android) / Full Keyboard Access (iOS): order header → content → primary → secondary; the open menu closes with back/Esc and returns focus to ☰ (A11Y-7)
- [ ] OTP autofill from email works on the device
- [ ] Warm start to Today ≤ 2 s (UX-AC-9 timing)
- [ ] Key screens match the design (ui-reference.md)
- [ ] One real end-to-end path
- [ ] No console/CSP errors (web build)
- [ ] Web app, staging address: installs from Chrome on Android, the icon says "staging", sign-in and sign-out work, and the figures match the Android app
- [ ] Web app: opening `/sign-in` and each screen's address directly works
- [ ] 360 px width and 200 % text: no horizontal scroll, nothing clipped

## Prod smoke (after deploy; read-only, no data-writing tests)
API health · auth redirect · RLS denial for anon · `src_*` not exposed · app build opens
| Suite | Run | Passed | Failed |
|---|---|---|---|

Apps released (`release-app.yml`; both from the commit above)
| App | Target | Run | Version / address | Checked by |
|---|---|---|---|---|
| Android | staging | | | |
| Web app | staging | | | |
| Android | prod (Play internal testing) | | | |
| Web app | prod | | | |

## Known issues / waivers
