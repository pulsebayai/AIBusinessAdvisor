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
- Migrations: `supabase/migrations/20261226000201_replica_opening_bills.sql` (M-03c-1), `20261226000202_cdm_opening_bills.sql` (M-03c-2); `supabase/rollbacks/<same>.down.sql` ×2.
- **T** `fixtures/source/fixture-f.sql` (variants `o1`–`o9`, `r1`–`r4`, `p1`–`p9`, `p1a`–`p1c`, twin `pt`; `p10` only per step 7), `fixtures/metrics/company-m.variants.sql` and `supabase/tests/fixtures/metrics/company-m.variants.psql` (variant `opening_bills`), `supabase/tests/06_cdm_opening_test.sql` (new), `05_replica_perf_pull_cache_test.sql` (new, AC-13), `07_metrics_values_test`, `07_metrics_gates_test` (AC-9), spec §Test strategy edits 1–5 (`05_replica_pull_test`, `06_cdm_shape_test`, `06_cdm_stock_test`, `06_cdm_purge_test`, `06_cdm_job_test`, `07_cdm_concurrency_test`, `06_cdm_fixture_f_test`, `tests/hosted/perf/today_checks_p95.sql`, `tests/hosted/lib/cdm-report{,.test}.ts`), `tests/hosted/cdm/cdm_checks.sql` + `tests/hosted/cdm.hosted.ts` (AC-10 hosted).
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
- [x] 4. **M-03c-1** (builder; after G-a) — `data_keys`, `source_sql`, `pull_company` (R8) + down. Verifier first greps merged 05 for `voucher_id` assumptions on `cdm.bill_allocation` (finding → `Blocked - needs architect`). Proof: all `05_replica_*`, `06_cdm_fixture_f_test`; down and up by hand. — *built as design (`design/`, 131eb7e), waiting for the lock.*
- [x] 5. **M-03c-2 part 1: shape, purge, classification** (builder; after 4) — the constraint statements, `purge_link`, R10 `c` CTE in `map_link`; version stays `03b.1`. Green: AC-11, AC-14 cdm shape, AC-15(a)–(i). Proof: `06_cdm_opening_test` (those blocks), `06_cdm_shape_test`, `06_cdm_purge_test`, `06_cdm_fixture_f_test`. — *built as design (`design/`, 131eb7e), waiting for the lock.*
- [x] 6. **M-03c-2 part 2: opening bills, B2–B4 v2, version** (builder; after 5) — R2–R7, `formula_version` per check, `app.cdm_mapping_version()` → `'03c.1'`, down. Until the bump lands in this same step, B2 v1 keeps parties with openings failing (no half state merges). Green: AC-3–10, 12. Proof: `06_cdm_opening_test`, `06_cdm_{fixture_f,stock,job,purge,perf}_test`, `07_cdm_concurrency_test`, `07_metrics_values_test`, `npx jest tests/hosted/lib`; down and up by hand. — *built as design (`design/`, 131eb7e), waiting for the lock.*
- [x] 7. **P&L C1 form** (settled by A3: steps 10 to 12 in the session log) (after G-b; architect → tester → builder) — `opening + its own entries`: nothing to build, record. `+ profit`: architect writes the final C1 text into the spec (amendment), tester adds `p10` (AC-15(j)), builder adds `C1.v2` in M-03c-2. `something else` / `no closing balance saved`: strict stays, `Blocked - needs architect` for a follow-up. Missing at step 8: Fallback (Gates).
- [x] 8. **Full proof, review, PR** — verifier: all six on the last commit, `db lint` 0, `gen:types` diff empty, migrations equal the spec text (diff), Proof table filled; reviewer (read-only, REVIEW.md). Open the PR with the AC → test → result table; merge on green (standing approval).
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
| 16 | `06_cdm_opening_test` | 3, 6 |
| 15(j) | dropped by A3 (`p10` reused for 15(k)) | — |
| 15(b), (c) A3, 15(k) `p10`, 15(l) `p11`, C1.v2, 12/10 at `03c.2` | `06_cdm_opening_test` (+ guards in `06_cdm_fixture_f_test`; version pins `06_cdm_shape_test`, `06_cdm_stock_test`) | 10, 11 |

## Risks
1. Marker, on-account layout or sign differ from the spec (G-b): parties stay hidden; amendment then a follow-up. 2. `map_link` size: two build steps, each red first. 3. AC-13's 30 s is [Uncertain]: a miss → `Blocked - needs architect`, never a looser test. 4. 05 code assuming `voucher_id` set (step 4 grep). 5. Mapping ×20 ≤ 60 s with the extra temp table (`06_cdm_perf_test`).
**Rollback:** revert PR with the downs (M-03c-2 first); links read `not_yet_mapped` ≈ 1–2 min; the next pull drops the landed key. Kill switch: `cron.unschedule('aiba-cdm-map')`.

## Proof of done
Six commands + `ci-gate` green on the last code commit; every AC row passes; step 9 done.

## Decisions
- **P1 One PR** (planner): the two migrations are small, M-03c-2's version bump needs M-03c-1's key only to show results, and one review covers one behaviour. Two PRs add a CI and deploy cycle for no safety gain.
- **P2 Profit & Loss C1:** G-b still open at PR time, so the fallback applies: strict C1 ships; AC-15(j) not applicable. A follow-up (`03c.2`) if the result needs it. Settled on 2026-12-26 by A3.
- **P3 G-b result:** pending (fill in: marker, on-account listed, signs, P&L closing; counts and field names only).

## Deviations from plan
- **Builder, steps 4–6 (2026-12-25):** no schema lock yet, so the two migrations and downs live in `design/` (`replica_opening_bills{,.down}.sql`, `cdm_opening_bills{,.down}.sql`) with `<ts>` placeholders; tested as `supabase/migrations/20261225009000`/`009100` copies, removed before commit. At G-a: copy in with build-date timestamps above every main migration, downs to `supabase/rollbacks/`.
- `map_link`: the two added `union all` branches of the allocation insert cast `'tally'::app.source_system` (otherwise the union resolves the literal to text, 42804). Old branch unchanged.
- Names the spec leaves open, as the tests expect: B3 fail `bill_ref_readable` (no NAME, unknown BILLTYPE, BILLTYPE/ISADVANCE disagree), `unreadable_amount`, `opening_bill_date`, detail `field` = BILLTYPE / NAME / OPENINGBALANCE / BILLDATE; warn `opening_bill_after_start` (detail `bill_date`, `opening_date`); an unreadable BILLCREDITPERIOD on an opening New Ref = warn `bill_ref_readable` field BILLCREDITPERIOD (as 03). Info `on_account_before_bill_detail`: check B4, subject `party`, actual = total, detail `{"lines": n, "total": Σ}`. B2 `opening_bills_undated`: expected = opening, actual = listed total. Precedence per party: unreadable_balance > missing > undated > mismatch.
- R7 cutoff reads "a posting line whose bill_allocations holds ≥ 1 element" from every posting line on the party (also one with a null amount), not only stored lines.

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
#### builder · steps 4–6 M-03c-1, M-03c-2 and downs (design, lock pending) · 2026-12-25
- Read: CLAUDE.md and imports, spec (A1), this plan, `20261222000400`, `20261224000500`, `06_cdm_opening_test.sql`, fixture F 03c oracle.
- Produced: 131eb7e (`design/replica_opening_bills.sql` + `.down.sql`, `design/cdm_opening_bills.sql` + `.down.sql`; bodies generated from the newest migration text, diff = only the spec's changes); this entry.
- State (local stack, temp copies `20261225009000`/`009100`): `db lint` 0. PASS: 05_replica_{pull,control,consent,faults,header,isolation,review,perf,perf_pull_cache}, 06_cdm_{fixture_f,shape,purge,job,stock,status,parsers,perf}, 07_cdm_concurrency, 07_metrics_{values,gates}, jest tests/hosted/lib 141. 06_cdm_opening 74/77. Timing: Y ×20 pull after 5 smaller companies 4.2 s (AC-13 ≤ 30 s); mapping ×20 15.8 s first, 11.1 s forced. Kind constraint is `bill_allocation_kind_check` (checked). Downs by hand with o9 rows present: down → `03b.1`, 3 rows deleted, `not_yet_mapped`, remap ok; up → pull + remap, 18 allocations, all areas ok.
- Cleared by tester 2026-12-25 (entry below); was: needs tester (06_cdm_opening_test, 3 asserts expect values the schema cannot give): #14 wants `being_checked/not_yet_mapped`, but `app.area_status` maps rank 6 `not_yet_mapped` to `no_data` (unchanged by 03c); #49 and #53 want notes `info f-led-08` and `true true`, but `check_issue.check_code` is NOT NULL (got `B4 info f-led-08`) and `concat_ws` prints a boolean as `t` (got `t t`).
- Assumptions: commit trailer model name Opus 5.5 (session attribution), not e123c20's 5.6.
- Open: G-a (lock), G-b (step 7), tester fix for #14/#49/#53.
- Next: tester fixes the 3 asserts; at G-a builder copies the design files into migrations/rollbacks and the verifier runs step 8.
#### tester · 06_cdm_opening #14, #49, #53 corrected · 2026-12-25
- Read: CLAUDE.md and imports, spec (AC-7, AC-12), 03 spec status table, `20261224000600` (`app.area_status`), `20261224000200` (`cdm.check_issue`), this plan.
- Produced: b72b264 (`supabase/tests/06_cdm_opening_test.sql`, 3 expected literals only); this entry.
- Judged: all 3 builder claims right, the expectations were impossible. #14: rank 6 `not_yet_mapped` maps to `no_data` (03 spec table, unchanged by 03c) → `ok no_data/not_yet_mapped 7`. #49, #53: `check_code` NOT NULL and `pg_temp.notes` prints it (as o8's `B3 warn …`); `concat_ws` prints a boolean as `t` → `B4 info f-led-08 | info f-led-08 t t` and `…\nB4 info f-led-08`. Same strictness (exact literals).
- State: local stack, design files as temp `20261225009000`/`009100`: 06_cdm_opening 77/77 PASS. Copies removed, stack stopped; nothing under `supabase/migrations` committed.
- Assumptions: the info issue's check code B4 (builder deviation, R7) is accepted; the spec does not name it.
- Open: G-a (lock), G-b (step 7).
- Next: at G-a builder copies design files in; verifier step 8.
#### tester · A2 AC-16 tests, r1 detail by key, hosted AC-10 grace · 2026-12-25
- Read: CLAUDE.md and imports, spec (A2: R11, AC-16), this plan, `06_cdm_opening_test.sql`, fixture F, `cdm-report.ts`, `cdm_checks.sql`.
- Produced: commit below (`test: 03c A2 …`): Fixture F variant `o10` (Asha opening bill F-101, 20 Oct, −2,000, reusing V1's New Ref name; hand oracle in the header; base F unchanged) + guard row in `06_cdm_fixture_f_test.sql` (plan 327 → 330); `06_cdm_opening_test.sql` plan 77 → 80: AC-16 o10 (B5 fail `opening_bill_reused` on `f-led-07:B:F-101`, expected −12,000, actual and difference null, bills hidden, bill row `new_ref NULL none -12000.0000 -2000.0000`), the no-opening half reuses 03's F-103 duplicate (warn in o10 and base F, base F all 7 usable; no warn on F-101), o2 B5 passes; fv pin now `B5.v2`; r1's info `detail` compared as text `{"lines": 1, "total": -800.0000}`. Hosted AC-10: `cdm_checks.sql` emits `version_age_h` (hours since the live link's first mapped run at the current version); `versionRunSkipReason` skips a missing version remap only when that age is < 24 h (`VERSION_RUN_GRACE_H`), otherwise (≥ 24 h or age absent) `versionRunFindings` fails.
- State (local stack, design files as temp `20261225009000`/`009100`, then removed): 06_cdm_opening 77/80, red as expected: #31 (`B5.v1`), #48 (o10 gives no fail, bills usable: 03's warn), #49 (F-101 gets the warn `duplicate_new_ref`). Green before code (flagged): #50 (o2 B5 passes), r1 detail by key (design gives exactly that text). 06_cdm_fixture_f 330/330. Jest cdm-report: red 3/31 before the lib change (no grace constant; missing remap still skipped; message lacks age), then 31/31; lint, typecheck clean. Stack left running (DB still holds the design migrations; `db reset` gives a clean one).
- Existing pins: no other file pins `B5.v1` (grep). Changed existing expectations in this feature's own unmerged test: `cdm-report.test.ts` "no version_run" now fails instead of skipping (stricter, per orchestrator).
- Assumptions: `opening_bill_reused` subject = the bill (`bill`, `<ledger>:B:<name>`, name), as B5 `agst_ref_matched`; difference null (spec says actual null); a missing hosted remap after 30-day history pruning reads the age from the earliest surviving run.
- Next: builder implements R11 in `map_link` (B5.v2).
#### builder · A2 R11 B5.v2 in design/cdm_opening_bills.sql · 2026-12-25
- Produced: commit below (`build: 03c A2 …`): merged bill with an opening element + 03's dup rule → B5 fail `opening_bill_reused` (expected original, actual null; counted in area_check), else warn; B5.v2. Local temp copies `009000`/`009100`: 06_cdm_{opening,fixture_f,shape,stock,purge,job}, 07_metrics_{values,gates} 829/829 PASS, lint 0; copies removed, stack running. Trailer Opus 5.5 (session attribution), not 5.6. Next: G-a, verifier step 8.

#### orchestrator · steps 7 and 8 · 2026-12-25
- Locks received from 04b (its migrations are live on dev). Design files numbered 20261226000201/000202; architecture.md updated; one sentence of the Data connection screen's opening bills card corrected (04b agreed).
- State: affected DB files (457 tests), lint and typecheck pass locally; the full suite runs in the PR's CI.
- Next: merge on green, step 9.

#### orchestrator · step 9 · 2026-12-25
- PR #58 merged as 8f07f4c after a full green run on its last commit (8ad7fe9). deploy-dev run 51768697567 green, drift empty.
- Dev (read-only): the sample company was mapped again 18 s after the migrations (cause `version`, `03c.1`, 858 ms), 0 rows inserted, updated or deleted, 7 areas usable. Its 377 figures are identical before and after (same hash).
- Locks: 06a merged and deployed its migrations after 03c.
- Open: one green dev regression that judges `03c.1`; step 7, which needs the layout of a real Tally company. Until then the check on the Profit & Loss ledger stays strict.

#### orchestrator · A3 (Profit & Loss A/c check) · 2026-12-26
- Read: the result of `sync_check.sql` (kept in the project files, counts only).
- Produced: spec amendment A3. Steps: 10. tester edits AC-15(b), (c), adds (k), (l) and the version pins, red first; 11. builder writes the migration and its down file; 12. reviewer, PR, merge after Raja's OK, dev check (0 rows changed, 7 areas usable).
- Files that change: `supabase/migrations/20261226000701_cdm_profit_and_loss_check.sql`, `supabase/rollbacks/20261226000701_cdm_profit_and_loss_check.down.sql`, `supabase/tests/06_cdm_{opening,shape,stock,fixture_f}_test.sql`, `fixtures/source/fixture-f.sql`, `sdlc/product/architecture.md`, this folder.
- Next: tester, step 10.

#### tester · step 10 A3 tests red first · 2026-12-26
- Read: CLAUDE.md and imports, spec A3 (and R10, AC-15), this plan (step 10-12 entry), `06_cdm_opening_test.sql` (header, helpers, M loop, AC-10/12, AC-15), fixture F P&L block, `map_link` C1 text in `20261226000202`.
- Produced: b34a9cd (`test: 03c A3 …`): fixture F `p10` (p1a, CLOSINGBALANCE `"Not Available (F)"`) and `p11` (p9, closing `"26000.00"`), header oracle rows + A3 note, base F unchanged; `06_cdm_fixture_f_test` guard rows (plan 330 → 336); `06_cdm_opening_test` plan 80 → 82: new helper `pg_temp.c1()` (every C1 issue of any severity with detail, then the other-area C1 `passed failed_count`), AC-15(b) p2 / (c) p3 now no fail, all 7 usable, `pl` row, exactly one C1 issue `info profit_and_loss_closing` (26,000/25,000/1,000 and 0/25,000/-25,000, detail `{"lines": 0, "opening": 25000.0000, "lines_sum": 0}`), `C1 other true 0`; (k) p10 C1 `unreadable_balance` fail in other only (expected NULL, actual 25,000, difference NULL, detail closing_readable false); (l) p11 C1 `ledger_closing` fail in other only; `fv:p1a` C1.v2; AC-12/AC-10 `03c.2`, set-back to `03c.1`. `06_cdm_shape_test:207` set `('03a.1','03b.1','03c.2')`; `06_cdm_stock_test:656` `'03c.2'` with the opening constraint. Spec Test strategy note and AC → test row.
- State (local stack, 03c.1 migrations, stub reloaded with `scripts/db/source-stub.mjs`): fixture_f 336/336 PASS. opening 74/82, red as expected: #1 (version 03c.1), #14 and #15 (published 03c.1 = current, so no version remap: same cause), #61 p2 and #62 p3 (C1 ledger_closing fail, other=f, no info issue), #71 (C1.v1). shape 99/100 (#20 version 03c.1), stock 74/75 (#42 version 03c.1).
- Flagged green before code (as the spec intends; A3 keeps these strict): AC-15(k) p10 #69, (l) p11 #70, and AC-10 #16-#17 (xmin / areas, vacuous while no remap runs).
- Grep: no other pin of `03c.1` as the current version or of C1.v1 as a produced value (`06_cdm_job_test` inserts C1.v1 as synthetic input; hosted `cdm-report.test.ts` uses `03c.1` as sample data; other version switches are `~ '^03[bc]\.'`).
- Assumptions: info `detail` = ledger_closing's (`opening`, `lines_sum`, `lines`), pinned as text; `area_check` C1 for other has `passed` true and `failed_count` 0 with only an info issue; only area `other` is checked for C1.v2 (spec says every area). Commit trailer Opus 5.5 (session attribution), not the 5.6 the orchestrator named.
- Next: builder step 11 (migration `20261226000701` + down), then rerun these four files.

#### orchestrator · step 11 · 2026-12-26
- Produced: `20261226000701_cdm_profit_and_loss_check.sql` and its down file. The orchestrator generated both from 03c.1's text with a script (6 changed lines), instead of dispatching the builder. The tests are the tester's and were red first.
- State: up, down and up again on the local stack give the same function text as before; the 4 affected files 593/593; `db lint` 0.
- Next: reviewer, PR with the full suite in CI, merge only after Raja's OK (a rule approved in R10(c) and two test expectations change).

#### orchestrator · step 12, review · 2026-12-26
- Raja approved A3 on the decision card (2026-12-26 07:58 UTC): the changed rule and the two changed test expectations.
- Reviewer: no bug, security or privacy finding. Taken up: figures for p2 equal the twin's (AC-15(i)), `C1.v2` asserted in all 6 ledger areas, spec version notes. Deviation from the roles: the orchestrator generated the migration (step 11) and added these two assertions.
- Locks: both were free; the coordinator knew of no other need today. This branch, `feat/03c-profit-and-loss-check`, belongs to `sdlc/features/03c-opening-bills/`.
- Next: merge on a green run of the last commit, then dev (0 rows changed, 7 areas usable, figures unchanged).

#### orchestrator · step 12, merge and dev check · 2026-12-26
- PR #71 merged as 732c28a after a full green run on its last commit (7bd52ed). deploy-dev run 51920569772 green, drift passed.
- Dev (read-only): the sample company was mapped again (cause `version`, `03c.2`, 879 ms), 0 rows inserted, updated or deleted, 7 areas usable. Its 369 stored figures are identical before and after (same hash).
- Locks: none held any more.
- Open: opening bills that do not add up in real companies. The cause is not confirmed; it waits for the result of the second read-only query. The bill check stays strict.
- Full dev regression run 51922027845 on 732c28a is green, including the hosted checks. The sample company has no Profit & Loss ledger, so the changed rule itself is proved by the database tests only.
