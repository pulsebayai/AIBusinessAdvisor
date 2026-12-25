# Plan: 03c opening-bills
Spec: ./spec.md (approved 2026-12-25, D1–D4, A1) · Intent: ./intent.md (approved 2026-12-25) · Status: approved (Raja, 2026-12-25: "please approve all your default recommendations", "don't wait for me") (planner, 2026-12-25) · Branch `feat/03c-opening-bills`, one PR (P1) · Needs: schema and architecture locks (held by 05)

## Gates
- **G-a (locks).** 05's database migration merged and both locks moved to 03c on roadmap.md (main, orchestrator, Raja's OK). Before G-a: steps 0–3 (docs, fixtures, tests). After G-a only: any file under `supabase/migrations/` or `supabase/rollbacks/` (steps 4–7). Migration timestamps = build date, above every 05 file on main; rebase behind a newer main migration renames both files and downs.
- **G-b (`sync_check.sql`, Raja on the Tally sync project).** Settles: the opening bill type marker (`bill_fields`), whether the on-account part is listed, sign agreement (`of_those_bills_add_up`), and `profit_and_loss_closing_is`. The result goes into Decisions as counts and field names only.
  - *Waits for G-b:* step 7 (C1 form for `Profit & Loss A/c`, test `p10`), and any amendment the result forces (another marker key, opposite sign): architect amends the spec, tester adds cases, then the builder.
  - *Proceeds without it:* steps 0–6 and 8. Every spec rule is fail-closed for every outcome (unknown marker → new_ref; unlisted on-account or wrong sign → B2 fails; P&L closing with profit → C1 fails `other`): hidden, never wrong.
  - *Fallback* (G-b missing when steps 0–6 are green): ship strict C1 (`C1.v1` everywhere), record "G-b pending" under Decisions, mark AC-15(j) not applicable, open the PR. The result later becomes a follow-up migration (mapping version `03c.2`, needs the schema lock), never a hidden edit.
- **Merge:** Raja's standing approval: merge on full green CI on the last commit. Nothing touches production, the Tally sync DB, or any hosted DB before merge.

## Files that change
**T** = test path (tester only).
- Migrations: `supabase/migrations/<ts>_replica_opening_bills.sql` (M-03c-1), `<ts+1>_cdm_opening_bills.sql` (M-03c-2); `supabase/rollbacks/<same>.down.sql` ×2.
- **T** `fixtures/source/fixture-f.sql` (variants `o1`–`o9`, `r1`–`r4`, `p1`–`p9`, `p1a`–`p1c`, twin `pt`; `p10` only per step 7), `fixtures/metrics/company-m.variants.sql` and `supabase/tests/fixtures/metrics/company-m.variants.psql` (variant `opening_bills`), `supabase/tests/06_cdm_opening_test.sql` (new), `05_replica_perf_test.sql` (AC-13 case), spec §Test strategy edits 1–5 (`05_replica_pull_test`, `06_cdm_shape_test`, `06_cdm_stock_test`, `06_cdm_purge_test`, `06_cdm_job_test`, `07_cdm_concurrency_test`, `06_cdm_fixture_f_test`, `tests/hosted/perf/today_checks_p95.sql`, `tests/hosted/lib/cdm-report{,.test}.ts`), `tests/hosted/cdm/cdm_checks.sql` + `tests/hosted/cdm.hosted.ts` (AC-10 hosted).
- Docs: `sdlc/features/03c-opening-bills/{intent,spec,plan}.md`.
- Not changed: app, `database.types.ts`, any `calc_*`, `tally-reader.sql`.

## Migrations
M-03c-1 and M-03c-2 exactly as spec §Migration plan; the builder adds nothing. Downs as spec (M-03c-2 down first). M-03c-1 is safe alone under 03b. If `bill_allocation_kind_check` has another name: `Blocked - needs architect`.

## Steps
Loop per step: tester commits tests, logs the red (assertion, reason); builder makes it green (max 3 attempts, then `Blocked - needs <role>`); verifier runs the proof. **Iterating:** `supabase db reset --local && node scripts/db/source-stub.mjs` once per migration change, then only the affected files (`supabase test db supabase/tests/<file>.sql`; `npx jest <path>`). **Full proof** (all six: `npm run lint`, `typecheck`, `test`, `test:db`, `test:e2e`, `build`) once, at step 8. Flagged = green on first run; the tester proves it can fail with a planted, uncommitted defect.

- [x] 0. **Docs on the branch** (orchestrator; no gate) — copy intent, spec, plan into `sdlc/features/03c-opening-bills/` with source-app detail removed. `sync_check.sql` stays in project files. Grep the copies for version strings. Commit `plan:`.
- [x] 1. **Fixtures** (tester; no gate) — variants above, hand values in the file header (open amounts at 2 dates, due dates, B2 sums); Company M `opening_bills` with answers at 2026-04-30 and 2026-05-31. Guards, flagged, on 03b code: every variant pulls `trusted` with literal counts; base F and stub A unchanged; `tests/fixtures/pii-scan.test.ts` green. Proof: `06_cdm_fixture_f_test`, `05_replica_pull_test`, pii-scan.
- [x] 2. **Replica tests** (tester; no gate) — AC-1, AC-2, AC-13 (≤ 30 s; caller's `plan_cache_mode` after trusted, untrusted, failed), AC-14 replica part (8 functions, owners, `proconfig`, EXECUTE), edit 1. Red: `data_keys('opening_bill')` null.
- [x] 3. **Mapping tests** (tester; no gate) — `06_cdm_opening_test.sql`: AC-3–8, 10–12, 14 (cdm part), 15(a)–(i); AC-9 in `07_metrics_values_test` via the variant; edits 2–5; hosted AC-10. Red: no `opening` kind, version `03b.1`, `Profit & Loss A/c` with `group_missing`. Orchestrator reviews tests 1–3 before any build.
- [ ] 4. **M-03c-1** (builder; after G-a) — `data_keys`, `source_sql`, `pull_company` (R8) + down. Verifier first greps merged 05 for `voucher_id` assumptions on `cdm.bill_allocation` (finding → `Blocked - needs architect`). Proof: all `05_replica_*`, `06_cdm_fixture_f_test`; down and up by hand.
- [ ] 5. **M-03c-2 part 1: shape, purge, classification** (builder; after 4) — the constraint statements, `purge_link`, R10 `c` CTE in `map_link`; version stays `03b.1`. Green: AC-11, AC-14 cdm shape, AC-15(a)–(i). Proof: `06_cdm_opening_test` (those blocks), `06_cdm_shape_test`, `06_cdm_purge_test`, `06_cdm_fixture_f_test`.
- [ ] 6. **M-03c-2 part 2: opening bills, B2–B4 v2, version** (builder; after 5) — R2–R7, `formula_version` per check, `app.cdm_mapping_version()` → `'03c.1'`, down. Until the bump lands in this same step, B2 v1 keeps parties with openings failing (no half state merges). Green: AC-3–10, 12. Proof: `06_cdm_opening_test`, `06_cdm_{fixture_f,stock,job,purge,perf}_test`, `07_cdm_concurrency_test`, `07_metrics_values_test`, `npx jest tests/hosted/lib`; down and up by hand.
- [ ] 7. **P&L C1 form** (after G-b; architect → tester → builder) — `opening + its own entries`: nothing to build, record. `+ profit`: architect writes the final C1 text into the spec (amendment), tester adds `p10` (AC-15(j)), builder adds `C1.v2` in M-03c-2. `something else` / `no closing balance saved`: strict stays, `Blocked - needs architect` for a follow-up. Missing at step 8: Fallback (Gates).
- [ ] 8. **Full proof, review, PR** — verifier: all six on the last commit, `db lint` 0, `gen:types` diff empty, migrations equal the spec text (diff), Proof table filled; reviewer (read-only, REVIEW.md). Open the PR with the AC → test → result table; merge on green (standing approval).
- [ ] 9. **Close-out** — deploy-dev green, drift empty; within 2 min Nexa remapped (cause `version`, `03c.1`), all 7 areas usable, version run `rows_inserted = rows_updated = rows_deleted = 0` (read-only dev connector, counts only); one green nightly with `cdm.hosted.ts` judging `03c.1`. Then a docs PR on main (Raja's OK): roadmap row 03c shipped, architecture.md (spec §Proposed architecture changes 1–5, decision-log row, close 03's `pull_company` follow-up), locks released or moved. Intent metric 5 (a real company) is outside done.

## AC → test
| AC | Test | Step |
|---|---|---|
| 1, 2, 14 (replica) | `05_replica_pull_test`, `06_cdm_opening_test` | 2, 4 |
| 13 | `05_replica_perf_pull_cache_test` | 2, 4 |
| 3–8, 12 | `06_cdm_opening_test` | 3, 6 |
| 9 | `07_metrics_values_test` (Company M `opening_bills`) | 3, 6 |
| 10 | `06_cdm_opening_test`; hosted `cdm.hosted.ts` | 3, 6, 9 |
| 11, 14 (cdm) | `06_cdm_opening_test`, `06_cdm_shape_test`, `06_cdm_purge_test` | 3, 5 |
| 15(a)–(i) | `06_cdm_opening_test` | 3, 5 |
| 15(j) | `06_cdm_opening_test` `p10` (only for the profit form) | 7 |

## Risks
1. Marker, on-account layout or sign differ from the spec (G-b): parties stay hidden; amendment then a follow-up. 2. `map_link` size: two build steps, each red first. 3. AC-13's 30 s is [Uncertain]: a miss → `Blocked - needs architect`, never a looser test. 4. 05 code assuming `voucher_id` set (step 4 grep). 5. Mapping ×20 ≤ 60 s with the extra temp table (`06_cdm_perf_test`).
**Rollback:** revert PR with the downs (M-03c-2 first); links read `not_yet_mapped` ≈ 1–2 min; the next pull drops the landed key. Kill switch: `cron.unschedule('aiba-cdm-map')`.

## Proof of done
Six commands + `ci-gate` green on the last code commit; every AC row passes; step 9 done.

## Decisions
- **P1 One PR** (planner): the two migrations are small, M-03c-2's version bump needs M-03c-1's key only to show results, and one review covers one behaviour. Two PRs add a CI and deploy cycle for no safety gain.
- **P2 Profit & Loss C1:** pending G-b (fill in: result, chosen form).
- **P3 G-b result:** pending (fill in: marker, on-account listed, signs, P&L closing; counts and field names only).

## Deviations from plan
(none yet)

## Session log
#### planner · plan draft · 2026-12-25
- Read: CLAUDE.md and imports, intent, spec (A1), `sync_check.sql` outputs, 03 plan, 05 plan, origin/main paths.
- Produced: this plan.md (project files; no commit, no code, no DB access).
- State: draft; nothing built. 05's migration not yet merged (G-a open); G-b not run.
- Assumptions: [Likely] AC-9 belongs in `07_metrics_values_test` (spec names only the variant file); [Likely] hosted AC-10 extends the existing `cdm_checks.sql`; the twin variant for AC-15(i) is named `pt`.
- Open: roadmap row 03c (proposal for the orchestrator, main, Raja's OK): "03c opening-bills · opening bills, B2 v2, on account before bill details, Profit & Loss A/c, pull plan cache · Trust · depends 03a, 03b · cdm.bill_allocation, map_link, src_tally pull · yes · R1 · planned".
- Next: Raja approves the plan; orchestrator runs step 0; tester steps 1–3.
#### tester · steps 1–3 fixtures and red tests · 2026-12-25
- Read: CLAUDE.md and imports, intent, spec (A1), this plan; fixture F, Company M, 05/06/07 test files, 03b/04a migrations.
- Produced: 5c8038f (spec edits 1–5), eb2b89f (Company M `opening_bills`, AC-9), a8ed450 + df5ac48 (Fixture F 03c variants, hand oracle in header), d8012eb (`05_replica_perf_pull_cache_test.sql`, AC-13/R8), 625b02a (`06_cdm_opening_test.sql`, 77 tests), 370947d (hosted AC-10 `version_run`); spec Test strategy note.
- State on 03b code: green: fixture_f 327/327, shape, stock, purge, job, concurrency, jest cdm-report 29 + pii-scan 15, lint, typecheck. Red, expected: pull_test 4, 11 (data_keys); values_test 42, 64–66 and gates_test 28 (23502 null voucher_id of opening rows); opening_test 40/77 (version 03b.1, kind/constraint, list not landed, B2–B4 .v1, `Profit & Loss A/c` group_missing); pull_cache 4–7 (45 s guard hit, FK generic plans; uncapped Y took 73 s).
- Flagged green before code: AC-14 replica/cdm snapshots, AC-11 tenancy/AIB22/no-grant, AC-15(d)–(i) and the p1a/pt calc twin, v1, h′, r2, r3, r5; R8 checks 7/10/13 (planted-defect proof failed them).
- Assumptions: B3 issue code `bill_ref_readable` for missing NAME / bad BILLTYPE; info detail holds the count 1 and total −800 under unnamed keys; AC-10 locally approximated by setting `published_version` back to `03b.1` (hosted nightly proves the real upgrade); stock_test is red between steps 5 and 6 (version keyed on the new constraint).
- Open: AC-15(j)/p10 waits on G-b. Trailer model name in starting commits read Opus 5.6; mine use 5.5 per session attribution.
- Next: orchestrator reviews tests 1–3; builder step 4 after G-a.
