# Spec: CDM mapping (03)
Intent: ./intent.md (approved 2026-12-24) · Status: approved (Raja, 2026-12-24, decision card: "Approve the spec"; accepts D1–D3) · Authors: sdlc-architect, sdlc-designer, sdlc-tester; merged by the orchestrator, 2026-12-24
Needs the schema lock and the architecture lock (both held by 02 until its close-out); no migration before then. Exact SQL is in `./design/` and is part of this spec: `m8`–`m11` (03a), `m12` (03b). All five files apply in order on top of the 7 existing migrations on a scratch Postgres 16 with stand-ins for auth, vault and cron. Checked there: the parsers and classification, status precedence and the 48-hour boundary, member-only reads, the purge as `replica_writer` (including the cascade to a 04-style table), and `cdm.item_valuation`, which reproduces the average, quantity and value in Tally's own worked example. [Certain] Not tested: pg_cron itself, the pooler, Postgres 17. `cdm.map_link` and `cdm.run_mapping` are specified step by step, not as SQL.

## Merge decisions (orchestrator)
1. **Today's check result is a second RPC**, `metrics.today_checks` (architect), carrying the area list the designer asked for. The designer's "new columns on `today_header`" would break 01a/02 tests that pin its signature. Either way installed apps are unaffected.
2. **Reason names are the architect's**; the designer's `sync_too_old` and `all_checking` map to reason `too_old` and status `being_checked`.
3. **Owner words:** "Customer and supplier", not "Party balance". Past 48 hours the line says "Waiting for Tally to sync again", because nothing is being checked (departs from the intent's wording; figures stay hidden as approved).
4. **Mapping runs as its own job every minute** and does work only after a trusted pull changed something. This departs from intent recommendation 3 ("no separate schedule"): running inside the pull could undo a trusted copy.
5. **The tester's review changed the design** in ten places. The one real bug: revoking consent and granting it again before the next pull would have failed every business's pull; `cdm.purge_link` now allows that purge.
6. **Stock valuation lives in one function** that 04 also uses, following Tally's documented average (requested by step 04).
7. **04's needs** (its draft spec, Input contract) are met by the Contract for 04 at the end. Area keys here win over 04's assumed names.

Every AC, table and check is marked **03a** or **03b**. 03a ships alone: until 03b ships, the stock area is published as `not_built` and reads "being checked".

## Settled questions (index)
| # | Question | Answer (section) |
|---|---|---|
| 1 | Own transaction | Separate pg_cron job `aiba-cdm-map` every minute; work is decided from state, not by trigger (Mapping job §Scheduling) |
| 2 | Hard deletes and purges | Fingerprint: (row count, max batch_id) per landing table (§Change detection) |
| 3 | Atomic, write-free re-run | One transaction per run, a subtransaction per link; upsert only where different (§Publish) |
| 4 | Stable ids | `md5(link_id‖kind‖source_record_id)::uuid` (§Stable ids) |
| 5 | Source fields | Rules per table, incl. derived rows (§Source fields) |
| 6 | Classification | Nearest reserved group; voucher base type by walking `parent` (§Classification) |
| 7 | Area of an unknown ledger | All 6 ledger areas ("wide") (§Checks) |
| 8 | Bills | §Bills, checks B1–B6 |
| 9 | 48 h and replica trust at read time | `app.area_status()`, one place, precedence 1–11 (§Area status) |
| 10 | Today "some figures being checked" | New RPC `metrics.today_checks`; `today_header` and `freshness_status` unchanged (§Interfaces) |
| 11 | Consent revoke, unlink | `cdm.purge_link()` called by 02's `purge`/`maintain` (M11) |
| 12 | Roles and grants | §Data model M8/M10; read API owned by `replica_writer` |
| 13 | Stock | §Stock (03b), checks S1–S8 |
| 14 | Rounding and parser | Exact = numeric equality, no rounding; strict parser (§Numbers) |

## Acceptance criteria (non-UX)
"Fixture F" = the hand-computed synthetic company (AC-7). Tests run `cdm.run_mapping('test', …)` after `src_tally.run_pull('test','tally_source_dsn_ci')` unless stated.
- **AC-1 (03a, metric 1, lag)** Given a trusted pull that changed company data and finished at P, when the next `cdm.run_mapping()` runs, then that link is mapped in that call (cause `changed`), and `mapping_link_run.lag_seconds` = finished_at − P, rounded up to whole seconds (P read through `cdm.src_pull_finished_at`). Local: the first `run_mapping` after the pull maps it, and the mapping itself takes ≤ 10 s on Fixture F and on stub company A. Hosted nightly (dev): p95 of `lag_seconds` over 7 days ≤ 120 s if ≥ 1 sample exists, otherwise skipped with the reason. [Uncertain number, from the intent]
- **AC-2 (03a, metric 2, atomic publish)** Given session S2 (dblink, `tally_advisor_dsn_ci`) is running a mapping that changes cdm rows and area results and is held before commit (its transaction left open), when session S1 reads `cdm.*` counts and sums, `app.area_result` and `app.mapping_state.published_run_id`, then S1 sees the previous state in full. After S2 commits, S1 sees the new state in full, and the run id, the area results and the row counts all agree.
- **AC-3 (03a, metric 3, idempotent)** Given a published mapping, when `run_mapping('test', true)` (forced) runs again on an unchanged copy, then the cdm record tables and `app.area_result` get 0 inserts, updates or deletes (`xmin` unchanged). Only `cdm.mapping_run`, `mapping_link_run`, `area_check`, `check_issue` and `app.mapping_state` change. An unforced call with nothing to do returns `idle` and writes no row at all.
- **AC-4 (03a, metric 4, isolation)** Mapping business A leaves every row of business B unchanged (`xmin`). `anon` and `authenticated` hold no privilege on schema `cdm` or any object in it (01a's `01_schemas_test` stays as it is). `authenticated` reads `app.mapping_state`/`app.area_result` only for its own businesses. `cdm_mapper` has no USAGE on `src_tally`, `replica_dblink`, `metrics` or `auth`, and no access to `app.membership`. `replica_writer` holds no privilege on any cdm table and can execute only `cdm.purge_link` and the read API it owns. The Data API exposes only `metrics` (nightly check unchanged).
- **AC-5 (03a/03b, metric 5, provenance)** Every cdm base table has `source_system`, `source_record_id`, `ingested_at`, `source_updated_at`, `business_id` and `link_id`, all NOT NULL (catalog test). On Fixture F, values follow §Source fields exactly (e.g. a voucher line's `source_updated_at` = its voucher's `synced_at`; a bill's = the newest `synced_at` among its allocations' vouchers).
- **AC-6 (metric 6, planted errors)** Starting from a clean Fixture F mapping (all ledger areas usable), each planted change is pulled and mapped, then exactly the named areas fail, the record is listed in `cdm.check_issue` with its rupee `difference` where one exists, and every other area stays usable:
  (a, 03a) a ledger's CLOSINGBALANCE off by ₹0.01 → that ledger's area (one case each: sales, purchases, a non-bill-wise customer → `party_balances`; a bill-wise customer → `party_balances` and `bills`, because B1 uses the same balance; bank → `cash_bank`, expense → `other`); (b, 03a) a bill AMOUNT changed on a bill-wise customer → `bills` only; (c, 03a) a line naming a missing ledger → all 6 ledger areas, not stock; (d, 03a) a ledger under an unclassifiable group (cycle; missing parent; unknown reserved name) → all 6 ledger areas; (e, 03a) an unknown voucher type → the areas of its ledgers, plus `bills` if it has a bill-wise party line, plus `stock` (03b) if it has inventory lines; (f, 03b) a zero-value inventory line → `stock` only; (g, 03b) an item's closing quantity off by 1 → `stock` only; (h, 03a) an unreadable OPENINGBALANCE (`"1,000.00"`) → that ledger's area, never read as 0.
- **AC-7 (03a/03b, metric 7, independent answers)** Fixture F (tester, synthetic, a stub source company so the real pull is used) holds: groups 3 levels deep, including a renamed predefined group; a custom voucher type 2 levels deep; contra; a journal; a credit note and a debit note; party opening balances (a non-bill-wise one with opening ≠ 0, and a bill-wise one with opening 0); New Ref, Agst Ref (part and full), Advance, On Account (named and unnamed); a settlement dated before its bill; the same bill name on two parties; a duplicate New Ref; a non-bill-wise party; an optional, a cancelled and a deleted voucher; a sales order; a memorandum; a delivery note and a receipt note; a stock journal (03b); a multi-unit item (03b, compound unit, must fail); a FIFO item (03b, must fail); an orphan line. The base company passes every area. Whatever must fail an area (orphan line, compound unit, FIFO item, physical stock, a bill-wise opening ≠ 0, an Agst-only bill) is a separate one-change variant. The tester works out by hand, and stores as literal numbers, every ledger closing, open bill amounts and due dates (with origin), on-account totals, line classes, stock quantities and values (03b) and each area's answer. Tests never call the code's formulas to get the expected values.
- **AC-8 (03a/03b, metric 8, Nexa on dev, hosted nightly read-only)** On the "Nexa live sample" business: 03a: `sales`, `purchases`, `party_balances`, `bills`, `cash_bank`, `other` usable; `stock` `being_checked` with reason `not_built`. 03b: `stock` usable as well (the feed was corrected on 2026-12-24: 40 of 40 quantities and values). Names no company id.
- **AC-9 (03a, metric 9, age)** With `mapped_as_of` = t: `app.area_status(b, t + 48 h)` gives every passing area `usable`, and `app.area_status(b, t + 48 h + 1 s)` gives every area `being_checked`, `too_old`. `metrics.today_header` is unaffected (02 AC-7 unchanged).
- **AC-10 (03a, metric 9, consent and unlink)** Given consent revoked, `area_status` gives `no_data`/`no_consent` at once, before any job runs. At the next `run_pull` (or `maintain` without a DSN), in the same transaction that deletes the landing copy, the link's cdm rows, `app.mapping_state`, `app.area_result`, `cdm.area_check` and `cdm.check_issue` rows are all removed (`mapping_link_run` keeps counts only). Given a link unlinked, `area_status` gives `no_link` at once, and `maintain()` removes the same rows. `cdm.purge_link` on an active link of a business with open consent and no purge pending raises `AIB22` and deletes nothing. Given consent revoked and granted again before the next pull, that pull still purges, no other business's pull is affected, and the link is pulled and mapped afresh.
- **AC-11 (03a, overlap, retry, failure)** (a) The run lock is held by another session, so `run_mapping` returns `skipped` and records a `skipped` run. (b) The link lock is held (simulating a purge), so the link is `busy`, the run is `partial`, and the link is mapped at the next run. (c) `replica_state.last_run_id` changes between start and end (test hook: a second session commits a pull mid-mapping), so the link ends `retry`, nothing is published, and the next run maps it. (d) A mapping error (test trigger on `cdm.voucher` raising `P0001`) gives that link `failed` with SQLSTATE `P0001` and the previously published state intact; other links map; the failed link is not retried until 5 min after its attempt, and then it is.
- **AC-12 (03a, change detection)** (a) A voucher hard-deleted at the source: after the pull, mapping runs (cause `changed`) and the voucher, its lines and its allocations are gone from cdm. (b) An unchanged pull: no mapping run, and no `mapping_link_run` row. (c) Only the Tally sync time moves (a new successful sync, no master or voucher change): no mapping, and `mapped_as_of` = the new `trusted_as_of`. (d) `app.cdm_mapping_version()` changes: every eligible link is remapped (cause `version`). Until then `area_status` gives `not_yet_mapped`.
- **AC-13 (03a, stable ids)** Ids equal `md5(link_id::text || '|' || kind || '|' || source_record_id)::uuid`. They are unchanged by re-runs, by edits to the record, and by a purge followed by a full re-pull and re-map under the same link.
- **AC-14 (03a, classification)** Per §Classification on Fixture F: a renamed predefined group classifies by its reserved name; a custom group nested under Sundry Debtors classifies as `customer`; a cycle gives `group_cycle`, a missing parent `group_missing`, an unknown reserved name `reserved_unknown`, a top-level custom group `no_reserved_ancestor`, and two non-deleted groups with one name `duplicate_group`. Voucher types: predefined, custom 2 levels deep, self-parent non-base (`no_base`), missing parent, and a conflicting `BASEVOUCHERTYPE`. Optional, cancelled, order, memorandum, reversing-journal and physical-stock vouchers have no `voucher_line` rows. Delivery and receipt notes have no `voucher_line` rows (and stock movements in 03b).
- **AC-15 (03a, bills)** On Fixture F each case in §Bills gives the stored hand-computed `original_amount`, `open_amount`, `bill_date`, `due_date` and `due_date_origin`. Settlements are dated, so the open amount at a past date D (Σ allocations with date ≤ D) equals the hand value at 2 dates. A bill-wise party with opening ≠ 0 fails `bills` (B2). A non-bill-wise party does not fail `bills`, and it gets an `info` issue `no_bill_detail` carrying its closing balance.
- **AC-16 (03a/03b, numbers)** Parser cases exactly as §Numbers (table), including that `"1,234.00"`, `"12.12345"`, `"+5"`, `""` and `{"x":1}` give null, and that a null where a value is present fails the area with issue `unreadable_*`.
- **AC-17 (03a, status)** Each of the 11 reasons in §Area status can be produced, alone and in every pair that can occur together, and the precedence holds (e.g. untrusted + too old → `replica_untrusted`). `metrics.today_checks` returns `passed`/`partial`/`being_checked`/`none` as defined, `areas_checking` lists the areas that are not usable in the fixed order (empty unless `partial`), and `reason` = the highest-precedence reason among the areas that are not usable. Both RPCs return 0 rows for a business the caller is not a member of. `anon` cannot execute them.
- **AC-18 (03a/03b, shape)** Every new function has the owner, `security definer`/`invoker`, `search_path=""` and EXECUTE list in §Data model. No PUBLIC EXECUTE. src_tally keeps exactly its 8 functions and 1 policy per table (02's tests unchanged). The cron jobs `aiba-cdm-map` (`* * * * *`) and `aiba-cdm-maintain` (`37 20 * * *`) exist as user `postgres`. `db lint` exits 0. Drift on dev is empty after deploy.
- **AC-19 (03a/03b, performance, local)** Fixture F and stub A: first mapping ≤ 10 s, forced unchanged ≤ 10 s. Nexa-size data ×20 (02's `fixtures/perf/source-scale.sql`): first mapping ≤ 60 s, forced unchanged ≤ 60 s. An idle tick ≤ 50 ms. `metrics.today_checks` and `metrics.data_status` server-side p95 < 50 ms (01b gate; also in the hosted perf suite). [Uncertain numbers]
- **AC-20 (03b, stock)** On Fixture F: a quantity is exact per item (S6); value within 0.5% of total (S7); direction comes from the sign of the amount (§Stock); a purchase return changes quantity and the average, a sales return changes quantity only (§Stock); `cdm.item_valuation` at 2 past dates equals the hand values. Delivery note, receipt note and stock journal lines become movements. A compound-unit item, a FIFO item, a physical-stock voucher, a zero-value line, an inventory line on a Receipt voucher, and an unknown item each fail `stock` with the item listed.
- **AC-21 (03a, pruning)** `cdm.maintain()` deletes mapping runs started > 30 days ago, with their link runs, checks and issues.

## Functional requirements
- **FR-1 Map (03a; 03b adds stock).** For each eligible link, rebuild the business's cdm records from the trusted landing copy: ledgers (with party and cash/bank views), vouchers, voucher lines, bills, bill allocations; 03b adds items and stock movements. Every record carries business, link and the 4 source fields.
- **FR-2 Classify (03a).** Account class from the nearest reserved group. Voucher base type from the voucher-type chain. Never guess: an unclassifiable item is stored with a null class and fails its areas.
- **FR-3 Check and publish (03a).** Run the §Checks. Publish one pass/fail per link and area (7 areas), together with the records, in one transaction. Keep the failing records with their differences for support.
- **FR-4 Read-time status (03a).** `app.area_status()` is the only place that turns replica trust, consent, link, mapping state, the 48-hour limit and check results into a status per area. 04's gates and the Today header must use it.
- **FR-5 Purge (03a).** Consent revoke and unlink delete the link's cdm and check rows in the same transaction that deletes its landing copy.
- **FR-6 Stock (03b).** Signed movements, the average-cost valuation of supported items, and the stock checks. Before 03b, stock is `not_built`.

## Non-functional requirements
- **Security:** RLS on every new table. The app gets no cdm access in 03 (schema USAGE stays absent). `cdm_mapper` reads the landing copy only through 6 company-scoped read functions owned by `replica_writer`. `replica_writer` gets only USAGE on `cdm` plus EXECUTE on `cdm.purge_link`, which refuses live links. Errors are stored as SQLSTATE only; cron return values are status words. No new extension.
- **Privacy (DPDP):** cdm holds party and ledger names (needed for 04–06). `check_issue` holds names and rupee differences for support for 30 days, deleted on revoke or unlink (D2). Nothing is logged. Hosted tests count and never print names.
- **Reliability:** state-based scheduling (nothing to miss). Each link runs in a subtransaction, so one link's failure is isolated. The last published answer stays until a newer one is published. A pull is never delayed or undone by mapping (separate job, no shared lock), except that a consent purge waits for an in-flight mapping of the same link (seconds).
- **Performance:** AC-19. One cron tick per minute; an idle tick is one indexed query.
- **Determinism:** the mapping and the checks are SQL with a version (`app.cdm_mapping_version()`). Derived ₹ figures (`bill.original_amount`, `open_amount`, `due_date`; 03b stock valuation in `check_issue.detail`) are governed by the mapping version recorded on every `mapping_link_run`, and their inputs are the linked allocation and movement rows.

## Data model changes
Forward-only and expand-only. Each file has `supabase/rollbacks/<name>.down.sql` (03a downs: M11, M10, M9, M8; the M12 down goes first). Timestamps = build date, in order. The builder copies the `design/` files verbatim (part 2 of M10 is written from §Mapping job) and adds no object, grant or policy beyond them.
- **M8 `…_cdm_control.sql` (03a):** role `cdm_mapper` (nologin, noinherit, granted to `postgres`); USAGE on `cdm`, `app`; SELECT + `cdm_mapper_read` policies on `app.source_link`, `app.source_consent`, `app.replica_state`; tables `app.mapping_state` and `app.area_result` (members SELECT via `app.is_member`; `cdm_mapper` all); `app.cdm_mapping_version()` = `'03a.1'`. Exact DDL: `design/m8-cdm-control.sql`.
- **M9 `…_cdm_tables.sql` (03a):** `cdm.ledger`, `cdm.voucher`, `cdm.voucher_line`, `cdm.bill`, `cdm.bill_allocation`; views `cdm.party`, `cdm.cash_account` (security_invoker); history `cdm.mapping_run`, `cdm.mapping_link_run`, `cdm.area_check`, `cdm.check_issue`; indexes; RLS with one `cdm_mapper_all` policy each; explicit `revoke all … from public, anon, authenticated, service_role`. Exact DDL: `design/m9-cdm-tables.sql`.
- **M10 `…_cdm_functions.sql` (03a):** exact SQL in `design/m10-cdm-functions.sql` (part 1) plus `cdm.map_link` and `cdm.run_mapping` (part 2, from §Mapping job):

| Function | Kind | Owner | EXECUTE to |
|---|---|---|---|
| `cdm.tally_text(jsonb)`, `parse_amount(text)`, `parse_qty(text)`, `parse_days(text)`, `parse_tally_date(text)`, `reserved_class(text)`, `class_area(text)`, `voucher_base_effect(text)` | immutable, invoker | postgres | cdm_mapper |
| `cdm.src_masters(uuid)`, `src_vouchers(uuid)`, `src_ledger_lines(uuid)`, `src_inventory_lines(uuid)`, `src_pull_finished_at(bigint,uuid)`, `src_fingerprint(uuid)` | stable, definer | replica_writer | cdm_mapper |
| `cdm.classify_groups(uuid)`, `classify_voucher_types(uuid)` | stable, definer | cdm_mapper | cdm_mapper |
| `cdm.map_link(p_run_id bigint, p_link_id uuid, p_cause text) returns text` | definer | cdm_mapper | cdm_mapper |
| `cdm.run_mapping(p_trigger text default 'cron', p_force boolean default false) returns text` | definer | cdm_mapper | postgres |
| `cdm.purge_link(uuid) returns int` | definer | cdm_mapper | replica_writer, postgres |
| `cdm.maintain() returns void` | definer | cdm_mapper | postgres |
| `app.consent_open(uuid) returns boolean` | stable, definer | postgres | authenticated, cdm_mapper |
| `app.area_status(uuid, timestamptz default now())` | stable, invoker | postgres | authenticated |
| `metrics.data_status(uuid default null)`, `metrics.today_checks(uuid default null)` | stable, invoker | postgres | authenticated |

All of them `set search_path = ''`. Order as 02 A2 item 8: create → revoke from public/API roles → ALTER OWNER (with a temporary `grant create on schema cdm to cdm_mapper, replica_writer`, revoked right after) → grant. Plus `grant usage on schema cdm to replica_writer`. Cron: `aiba-cdm-map` `* * * * *` `select cdm.run_mapping()`; `aiba-cdm-maintain` `37 20 * * *` `select cdm.maintain()`.
- **M11 `…_replica_purge_cdm.sql` (03a):** `create or replace` of `src_tally.purge` (calls `cdm.purge_link(link)` first, for every link of the revoking business) and `src_tally.maintain` (calls `cdm.purge_link` for every unlinked link before deleting their companies). Owner and grants are kept [Certain, scratch]. Exact text: `design/m11-replica-purge-cdm.sql`. Down: 02 M6's text.
- **M12 `…_cdm_stock.sql` (03b):** `cdm.item`, `cdm.stock_movement`; `create or replace` of `app.cdm_mapping_version()` (`'03b.1'`), of `cdm.purge_link` (adds the item delete) and of `cdm.map_link` (stock part). Exact DDL: `design/m12-cdm-stock.sql`.
- **No `party_link`/`item_link`** until a second source (intent rec 8; see Proposed architecture changes).

## Mapping job
### Scheduling: why a second cron job (question 1)
| | Second cron job, every minute, state-based (**chosen**) | Procedure with COMMIT after the pull | Same cron command or same function as the pull |
|---|---|---|---|
| Own transaction | yes | yes, in principle | no: a multi-statement cron command is one implicit transaction [Certain for the simple-query protocol, PG 16 scratch; Likely for pg_cron] |
| Fits our rules | yes | **no**: a `security definer` procedure, or one with a `SET search_path` clause, cannot COMMIT (`invalid transaction termination`) [Certain, PG 16 scratch] | yes |
| Delay or undo the pull | never | the pull's lock is held during mapping | a mapping error or timeout rolls back the pull |
| Missed trigger | impossible: each tick re-reads state | a crash between the steps loses the trigger | — |
| Lag | ≤ 60 s wait + run time (≈ 1–2 min p95 [Likely]) | run time only | run time only |
Rejected: the procedure, because it breaks the definer/`search_path` rule; the combined command, because it can undo a trusted pull. This departs from intent rec 3 ("no separate schedule"): the job polls, but it maps only after a trusted pull changed something.

### run_mapping(p_trigger, p_force)
1. `pg_try_advisory_xact_lock(hashtextextended('aiba.cdm.run_mapping',0))`. If it fails: insert a `skipped` `cdm.mapping_run`, return `skipped`.
2. Eligible links: `app.source_link` active (`unlinked_at is null`, `source_system='tally'`), the business has open consent, `app.replica_state.last_trusted_at is not null`. In link id order, each is due with the first matching cause: `forced` (`p_force`) → `new_link` (no `mapping_state` row, or `published_run_id` null) → `version` (`published_version` ≠ `app.cdm_mapping_version()`) → `retry` (`last_status='retry'`, or `'failed'` with `last_attempt_at < clock_timestamp() − 5 min`) → `changed` (`replica_state.last_run_id` ≠ `seen_replica_run_id` and `cdm.src_fingerprint(company)` ≠ `src_fingerprint`). A link that failed less than 5 min ago is skipped, whatever the cause (unless forced). **Refresh without mapping:** `last_run_id` ≠ `seen_replica_run_id` but the fingerprint is equal, so set `seen_replica_run_id = mapped_replica_run_id = last_run_id`, `mapped_as_of = replica_state.trusted_as_of` (no history row).
3. Nothing due: return `idle`, having written nothing except refreshes. Otherwise insert a `running` run and call `map_link(run, link, cause)` for each due link. Run status: `ok` = every due link `mapped`; `failed` = none mapped and at least one `failed`; `partial` otherwise (including only `busy` or `retry`). Return it. An outer handler records `failed` + SQLSTATE and never re-raises. Use `clock_timestamp()` for every recorded time.

### map_link(p_run_id, p_link_id, p_cause) → `mapped | failed | retry | busy`
All inside one BEGIN…EXCEPTION block (a subtransaction), using temp tables `pg_temp.aiba_cdm_*` through `EXECUTE format(…)` with the temp schema as an argument (02's pattern, so `db lint` passes). They are dropped at the start of each call.
1. `pg_try_advisory_xact_lock(hashtextextended('aiba.cdm.link:'||p_link_id,0))`. If it fails, return `busy` (no row written; the next tick retries).
2. Read R0 = `replica_state` (`last_run_id`, `trusted_as_of`) and the link's `business_id` and `source_company_id`.
3. Load the copy through `cdm.src_*` into temp tables (non-deleted masters; all vouchers; lines). Then `classify_groups`, `classify_voucher_types`.
4. Build the desired rows (§Classification, §Bills, §Source fields, §Stable ids; 03b §Stock) into temp tables, one per cdm table.
5. **Publish (question 3):** delete the rows missing from the desired set (children first: bill_allocation, voucher_line, voucher, bill, ledger; 03b: stock_movement before voucher, item after). Then `insert … on conflict (id) do update set … where (<every non-key column>) is distinct from (excluded.…)` for parents first (ledger, voucher, voucher_line, bill, bill_allocation; 03b item, stock_movement). Count inserts and updates with `returning (xmax = 0)`.
6. Run §Checks on the rows just written (same transaction) into temp issue and check tables.
7. **Guard:** re-read `replica_state.last_run_id` for the link. If it differs from R0 or the row is gone, `raise … errcode 'AIB21'`. Every pull that writes this company also updates that row in the same transaction, and every statement in read committed sees a pull fully or not at all. So equal values mean all reads came from one landing state [Certain].
8. Insert `cdm.area_check` (one row per area × check code evaluated) and `cdm.check_issue` (at most 200 per run, link, area and check code, largest |difference| first, then by subject name; `failed_count` counts all). Upsert the 7 `app.area_result` rows `where (passed, reason, issue_count) is distinct from …`, setting `run_id = p_run_id` and `published_at` only on change. 03a publishes `stock` as `passed=false, reason='not_built', issue_count=0`. Upsert `app.mapping_state`: `last_run_id`, `last_attempt_at`, `last_status='mapped'`, `last_error_sqlstate=null`, `src_fingerprint` (computed at step 3), `published_run_id`, `published_version`, `published_at`, `seen_replica_run_id = mapped_replica_run_id = R0.last_run_id`, `mapped_as_of = R0.trusted_as_of`.
9. Insert `cdm.mapping_link_run` (`mapped`, counters, `areas_passed`, `duration_ms`, and `lag_seconds` only for cause `changed`).
Handler: `AIB21` gives `retry`, others give `failed` + SQLSTATE. Both roll back steps 3–9. Outside the block, upsert `mapping_state` (`last_status`, `last_error_sqlstate`, `last_attempt_at`, `last_run_id`; the published fields and `seen_replica_run_id` stay) and insert a `mapping_link_run` row (`retry`/`failed`, counters null).

### Change detection (question 2)
`cdm.src_fingerprint(company)` = (count, max `batch_id`) for each of master, voucher, ledger_line and inventory_line. The company row is left out: mapping uses nothing from it, and every sync touches it. Every replica write sets `batch_id` to its run id, and run ids only grow. So an insert or update raises the max, and a delete with no write lowers the count; an untrusted run rolls back and changes nothing [Certain from 02 M6]. Hard deletes, soft deletes and purges are all caught. It is computed only after a new pull (`last_run_id` ≠ `seen_replica_run_id`), so about every 5 min per link.

### Stable ids (question 4)
`id = md5(link_id::text || '|' || kind || '|' || source_record_id)::uuid`, where kind ∈ `ledger, voucher, voucher_line, bill, bill_allocation, item, stock_movement`. The id is computed in the desired set, so no lookup is needed, and it survives re-runs, edits and a purge with re-pull under the same link. A new link (re-link) gets new ids, which is correct because it is another source company. Rejected: `gen_random_uuid()` with a natural-key lookup (ids change after a delete and re-add, and it costs an extra join).
| Table | source_record_id |
|---|---|
| ledger / item | master guid |
| voucher | voucher guid |
| voucher_line | `<voucher guid>:L<line_no>` |
| bill_allocation | `<voucher guid>:L<line_no>:A<ordinal in bill_allocations, 1-based>` |
| bill | `<party ledger guid>:B:<bill name>` |
| stock_movement | `<voucher guid>:I<line_no>` |

### Source fields (question 5)
`source_system = 'tally'`. `ingested_at` = the landing row's `ingested_at` (lines and allocations: their voucher's). `source_updated_at` = `coalesce(synced_at, ingested_at)` of the source row (lines and allocations: their voucher's). **Derived rows:** a bill takes the maximum of each over the vouchers of its allocations. These values change only when a contributing source row changes, so re-runs stay write-free.

### Classification (question 6)
- **Groups** (`classify_groups`, exact SQL in design): parent = the typed `parent`, else `data.PARENT`; `Primary` or empty = top. Walk up to the first group with a non-empty `@RESERVEDNAME` (the group itself counts), up to 64 steps. Reserved name → class: `cdm.reserved_class` (the 28 predefined groups; renamed groups keep their reserved name). Issues: `duplicate_group`, `group_cycle`, `reserved_unknown`, `no_reserved_ancestor`, `group_missing`.
- **Ledgers:** non-deleted ledger masters. Group = the typed `parent`, else `data.PARENT`. Group not found gives `group_missing`. Two non-deleted ledgers with one name give `duplicate_name`, and both are unclassified. Line ledger names resolve by exact match to a ledger whose name is unique. A deleted, absent or duplicated name leaves `ledger_id` null.
- **Voucher types** (`classify_voucher_types`): walk name → parent until a name in `cdm.voucher_base_effect`'s list (24 predefined types). Self-parent non-base gives `no_base`; missing parent `type_parent_missing`; also `type_cycle`, `duplicate_type`. A voucher whose type has no master uses its type name if that is a base type. A non-empty `data.BASEVOUCHERTYPE` that is a base type is used when the walk gives nothing; if both are known and differ, the voucher is unclassified (`base_conflict`).
- **Effect:** `posts_ledgers` = base posts ∧ ¬cancelled ∧ ¬optional ∧ base known. Only those vouchers get `voucher_line` rows. Orders, Memorandum, Reversing Journal, Physical Stock, Attendance and job-work orders never post. Delivery Note, Receipt Note, Rejections In/Out, Stock Journal and Material In/Out never post but move stock (03b). Deleted vouchers are not mapped. Cancelled and optional ones are mapped as `cdm.voucher` rows without lines.
- **line_class:** sales ledger → `sales_return` in a Credit Note, else `sales`; purchase ledger → `purchase_return` in a Debit Note, else `purchase`; direct/indirect expense and income, tax → same name; customer or supplier → `party`; bank, bank_od, cash → `bank_cash`; any other known class → `other`; unknown → null. **is_own_transfer** = the line is `bank_cash` and (the base is Contra, or every posting line of the voucher is `bank_cash`).

### Bills (question 8; 03a)
Allocations are read only from posting lines of **bill-wise parties** (class customer or supplier, `ISBILLWISEON` = `Yes`, case-insensitive). Each element of `bill_allocations` (02 wraps an object in an array) has: `kind` from BILLTYPE (`New Ref`, `Agst Ref`, `Advance`, `On Account`, exact after trim); `bill_name` = trimmed NAME (empty means null); `amount` = parse(AMOUNT), signed like its line; date = the voucher's date. A bill = (party ledger, bill name) over all non-On-Account allocations. That includes the same name on two parties (2 bills), and a bill that has only Agst Refs (origin `none`, which fails B5). `origin` = `new_ref` if any New Ref, else `advance` if any Advance, else `none`. `original_amount` = Σ New Ref + Advance; `open_amount` = Σ all of the bill's allocations. Open at a past date D = Σ allocations dated ≤ D, so a settlement dated before its bill appears as a negative open amount until the bill date. `bill_date` = BILLDATE of the earliest New Ref (Advance if no New Ref); absent gives the voucher date [Likely Tally's default]; unreadable gives null (warn). Due date: origin `new_ref` with a readable bill date, then the New Ref's BILLCREDITPERIOD in days (`bill`), else the party's BILLCREDITPERIOD (`party_default`), else none. An unreadable credit period at either level gives none plus a warn, with no fallback to the next level. Duplicate New Refs (same party and name): summed. If their bill dates or credit periods differ, due date none plus warn `duplicate_new_ref`. Advance bills and `none` bills have no due date. On Account allocations, named or not, are stored with `bill_id` null and never get a due date. Allocations on other ledgers are ignored (warn `allocation_on_non_party`).

### Numbers (question 14)
**Exact means numeric equality, with no rounding:** expected − actual = 0. The inputs are `numeric(20,4)` columns and strictly parsed text, and Tally amounts are in paise, so this is paise equality [Likely]. A sub-paisa input can only cause a failure, never hide one. Rejected: rounding each side to 2 dp (it could hide a 0.4 paise drift per line). Parsers (exact SQL in design; [Certain, scratch]):
| Input | Function | Result |
|---|---|---|
| `"-3500000.00"`, `{"#text":"1.5"}`, JSON `12.5`, `" 7 "`, `"12.123400"` | `parse_amount(tally_text(v))` | -3500000, 1.5, 12.5, 7, 12.1234 |
| `"1,234.00"`, `"12.12345"`, `"+5"`, `"abc"`, `""`, `{"x":1}`, 17 integer digits | same | null |
| `"16 Nos"`, `"-3 Nos"`, `"2 Box 5 Nos"`, `"16"` | `parse_qty` | (16,Nos), (-3,Nos), (2,"Box 5 Nos"), (16,null) |
| `"30 Days"`, `"1 day"`, `"30"` / `"15-Jan-2027"` | `parse_days` | 30, 1, 30 / null |
| `"20261223"` / `"20261340"`, `"2026-12-23"` | `parse_tally_date` | 2026-12-23 / null |
A key that is **absent** (missing, JSON null or `""`) counts as 0 for OPENINGBALANCE and CLOSINGBALANCE (ledger and item) and OPENINGVALUE when the opening quantity is 0 [Likely Tally omits zero values]. A key that is **present and unreadable** gives null in cdm and an `unreadable_balance`/`unreadable_amount` fail issue for the subject's area. It is never read as 0.

### Stock (question 13; 03b)
- **Movements:** inventory lines of vouchers with a stock-moving base, not cancelled, optional or deleted. Direction comes only from the amount's sign: amount < 0 is into stock, > 0 is out of stock. `quantity = sign × |quantity|`, `value = −amount` (stock sign). A line with amount 0 or null, on a stock-moving voucher, is not stored and fails `stock` for that item (S3; the intent says never guess). Lines on orders, memorandum and reversing journals are ignored. Lines on Physical Stock fail S5. Lines on Receipt, Payment, Contra or Payroll fail S5 (`unexpected_inventory`). `movement_kind` comes from the base (Purchase → purchase, Sales → sales, Credit Note → sales_return, Debit Note → purchase_return, notes, rejections, stock_journal, material_in/out, journal).
- **Units:** an item's `base_unit` must be a simple unit (no whitespace or digit), else `unit_unsupported` (compound units are not supported in R1). Master quantities ("16 Nos") must carry exactly the base unit. A line's `unit` must equal the base unit, or be null (read as the base unit [Likely the feed always fills it]). Anything else fails S2.
- **Item facts:** `opening_qty` from OPENINGBALANCE, `opening_value = −OPENINGVALUE`, `tally_closing_qty` from CLOSINGBALANCE, `tally_closing_value = −CLOSINGVALUE` (Tally's filed value, the comparison figure). `costing_supported` = COSTINGMETHOD trimmed = `Avg. Cost`. Any other value, or absent, fails S4 for an item with movements or a non-zero opening. It is never valued as average.
- **Valuation, one place: `cdm.item_valuation(p_link_id uuid, p_at date)`** (exact SQL in `design/m12`), used by S7 and by 04 for any month-end, so the check and the figures cannot disagree. Over movements dated ≤ `p_at`: unit cost = (opening value + purchases and receipt notes − purchase returns and rejections out) ÷ (the same in quantity); qty = opening + all movements; value = round(qty × unit cost, 2). This is Tally's documented average: running inward value ÷ running inward quantity, with returned purchases taken out of both ([Tally help](https://help.tallysolutions.com/docs/te9rel66/Reports/Display_Inventory_Reports/costing_method_avg_cost.htm), Tally.ERP 9) [Certain for that page; Likely for TallyPrime]. The page does not cover sales returns or stock journals: here they change quantity only [Uncertain]. S7 against Tally's own value is the guard, and a change of method is a change to this one function plus a version bump. On Nexa (dev, 2026-12-24) this rule gives ₹1,03,45,114.55 against ₹1,03,45,850.33 on file (0.007%); the feed ignores purchase returns, and its values come from a formula, so Nexa cannot prove the method. A zero or negative denominator with qty ≠ 0 fails (`no_cost_basis`). An item with unsupported costing returns a null cost, never an average.

### Area status (question 9; 03a)
`app.area_status(business, at)`: one row per area, `status ∈ usable | being_checked | no_data`, first match wins:
| Rank | Reason | Status | Condition |
|---|---|---|---|
| 1 | no_link | no_data | no active Tally link |
| 2 | no_consent | no_data | no open consent (read at once, before any purge) |
| 3 | replica_disconnected | being_checked | `replica_state.last_status = disconnected` |
| 4 | replica_untrusted | being_checked | `last_status = untrusted` |
| 5 | not_yet_pulled | no_data | never trusted (`last_trusted_at` null; includes `failed` before any success) |
| 6 | not_yet_mapped | no_data | nothing published for this link and version |
| 7 | no_tally_sync | no_data | the mapped snapshot has no Tally sync time (02 A3) |
| 8 | too_old | being_checked | `at − mapped_as_of > 48 h` |
| 9 | not_built | being_checked | stock before 03b |
| 10 | check_failed | being_checked | the area's published check failed |
| 11 | ok | usable | — |
`failed` after an earlier success, and a late pull (02's `stale`), are **not** reasons: the published data is still the last trusted snapshot, and its age is bounded by rank 8 (D1). `as_of` = `mapped_as_of`, the Tally sync time of the published snapshot, so mapping lag never shows a newer time than the data. It also returns `mapping_run_id` = `published_run_id`, which changes on every publish, so 04 can discard a calculation when a publish happened while it ran. Security invoker: RLS limits it to visible businesses. Consent comes through `app.consent_open` (definer), because `authenticated` must not read `app.source_consent` (02 AC-4).

## Reconciliation checks
W = the 6 ledger areas (sales, purchases, party_balances, bills, cash_bank, other). "Area of ledger" = `class_area(account_class)`. An unresolved or unclassified ledger counts as W. All rupee checks are exact (§Numbers) unless stated. difference = expected − actual. `formula_version` = `<code>.v1`.
| Code | Part | Area | Subject | Formula (pass iff) |
|---|---|---|---|---|
| C1 ledger_closing | 03a | area of ledger | each classified ledger | `tally_closing_balance = opening_balance + Σ voucher_line.amount (ledger)`; a null opening or closing fails (`unreadable_balance`) |
| C2 ledger_known | 03a | W | each posting line with `ledger_id` null | never passes (`ledger_missing` / `ledger_ambiguous`), actual = amount |
| C3 ledger_classified | 03a | W | each ledger with class null | never passes (issue = class_issue) |
| C4 voucher_type_known | 03a | areas of its resolved ledgers (W if any unresolved), + bills if a bill-wise party line, + stock (03b) if inventory lines | each non-deleted, non-cancelled, non-optional voucher with base null | never passes |
| C5 voucher_balanced | 03a | areas of its lines (W if any unresolved), + bills if party line | each posting voucher | Σ line amounts = 0 |
| C6 line_sign | 03a | area of ledger | each posting line, is_debit not null, amount ≠ 0 | `(amount < 0) = is_debit` |
| C7 line_amount_present | 03a | area of ledger | each source line of a posting voucher with amount null | never passes (not stored) |
| C8 voucher_date_present | 03a | as C5, + stock (03b) if it moves stock | each posting or stock-moving voucher | date not null |
| C9 copy_parity | 03a | all 7 | each (voucher_type, month) of non-deleted source vouchers; and the count of source lines of vouchers with `cdm.voucher.posts_ledgers` | cdm count and Σ amount equal the copy's; cdm line count + C7 count = source line count |
| B1 bills_vs_balance | 03a | bills | each bill-wise party | `tally_closing_balance = Σ bill.open_amount + Σ on_account amounts` (party) |
| B2 opening_bills_missing | 03a | bills | each bill-wise party | `opening_balance` is readable and = 0 (opening bill details are not in the copy, intent (b)) |
| B3 bill_ref_readable | 03a | bills | each allocation of a bill-wise party | element is an object, BILLTYPE known, NAME present unless On Account, AMOUNT readable |
| B4 allocation_sum | 03a | bills | each posting line on a bill-wise party | Σ allocation amounts = line amount (no allocations = 0) |
| B5 agst_ref_matched | 03a | bills | each bill | origin ≠ none (difference = open_amount) |
| B6 no_bill_detail | 03a | bills | each non-bill-wise party | always passes; `info` issue with actual = closing balance |
| S1 item_known | 03b | stock | each inventory line naming no unique non-deleted item | never passes |
| S2 unit_readable | 03b | stock | each item and its lines | §Stock units |
| S3 movement_value | 03b | stock | each stock-moving inventory line | amount not null and ≠ 0 |
| S4 costing_supported | 03b | stock | each item with movements or opening ≠ 0 | costing = `Avg. Cost` |
| S5 voucher_kind | 03b | stock | inventory lines on Physical Stock, Receipt, Payment, Contra, Payroll | never passes |
| S6 stock_qty | 03b | stock | each item | `tally_closing_qty = opening_qty + Σ quantity` (exact) |
| S7 stock_value | 03b | stock | the business total | computed value = `cdm.item_valuation(link, 'infinity')`; `|Σ tally_closing_value − Σ computed value| ≤ round(0.005 × |Σ tally_closing_value|, 2)`; if Tally's total is 0, the computed total must be 0 |
An area passes iff no `fail` issue lands in it. `warn` (credit period or bill date unreadable, duplicate New Ref, allocation on a non-party) and `info` (B6) never fail. Each check writes one `area_check` row per area it touches (`checked_count`, `failed_count`, `abs_difference`).

## Clarifications (A1, after approval)
Architect, 2026-12-24: the plan's open items O1–O4, checked against 02's landing migrations (M5 tables; M6 `src_tally.data_keys` and `source_sql`), `scripts/source/tally-reader.sql` and `design/m8`–`m12`. They fill gaps only. No AC, check formula or area answer changes. One Fixture F expected value was wrong and is corrected (A1-7).
- **A1-1 `cdm.ledger.gstin_state` (O1).** Source: the ledger master's landed key `data.PARTYGSTIN_STATE`. 02 lands a GSTIN only as its first 2 characters, so the full GSTIN never reaches advisor core. Rule: `v := btrim(cdm.tally_text(data -> 'PARTYGSTIN_STATE'))`, then `gstin_state = v` if `v ~ '^[0-9]{2}$'`, else null (absent, empty or malformed). It applies to every ledger, not only parties. It is informational: no check reads it, a null raises no issue and fails no area, and publish compares it like any other non-key column. Fixture F has no GSTIN key, so every F ledger gets null; stub A's party ledgers give `27`, `29` and `33`.
- **A1-2 `cdm.bill.credit_days` (O2).** This is the period the due date was computed from: the New Ref's parsed BILLCREDITPERIOD when `due_date_origin = 'bill'`, the party's `default_credit_days` when `'party_default'`, and null when `'none'`. The `'none'` case covers Advance and `none` bills, an unreadable bill date, an unreadable period, conflicting duplicate New Refs, and no period at either level. So `credit_days is null` ⇔ `due_date is null`, and otherwise `due_date = bill_date + credit_days`. Duplicate New Refs with equal bill dates and periods use that common period. No new issue or check.
- **A1-3 `cdm.area_check` rows (O3).** A `mapped` link writes one row for every (area, check code) pair a check can reach, even when the pair has 0 subjects. Such a row has `checked_count = 0`, `failed_count = 0`, `passed = true` and `abs_difference` null. The pairs are: C1, C2, C3, C5, C6, C7 → the 6 ledger areas; C4, C8 → the 6 ledger areas (03b adds stock); C9 → all 7; B1–B6 → bills; and in 03b, S1–S7 → stock. That makes 61 rows per link per mapping in 03a and 70 in 03b. The columns:
  - `check_code` = the short code (`C1` … `S7`); `formula_version` = `check_code || '.v1'`.
  - `checked_count` = the check's subjects whose area set (§Reconciliation checks) contains the area.
  - `failed_count` = those subjects with at least one `fail` issue of that check. `warn` and `info` issues never count. All failing subjects count, not only the ≤ 200 stored in `check_issue`.
  - `passed` = `failed_count = 0`.
  - `abs_difference` = Σ |difference| over the failing subjects' issues that have a non-null difference, counted before the cap; null if there is none.

  `retry`, `failed` and `busy` links write no `area_check` row (§Mapping job: step 8 rolls back).
- **A1-4 Voucher party and C9 (O4).**
  - (a) `cdm.voucher.party_ledger_name` = the copy's `voucher.party_ledger` as landed. `party_ledger_id` resolves it with the line rule of §Classification: an exact, case-sensitive, untrimmed match to the one non-deleted ledger with that name. An absent, empty, deleted, duplicated or unknown name gives null. The column is informational: no check reads it, and a null raises no issue. `cdm.voucher.amount` and `voucher_type` are the copy's values, unchanged.
  - (b) C9, group part. Group the copy's non-deleted vouchers (`cdm.src_vouchers`, `not is_deleted`) and the link's `cdm.voucher` rows by (`voucher_type`, `date_trunc('month', date)::date`); either value may be null. Full-join the two sides on `is not distinct from`. Per group, expected = the copy's `count(*)` and `coalesce(sum(amount), 0)`; actual = the same over cdm. The group fails if either value differs. Its issue: `issue_code 'copy_parity'`, `subject_kind 'voucher_type'`, `subject_name` = voucher_type; `expected`, `actual` and `difference` are the two sums (difference = copy − cdm); `detail` = `{"month", "expected_count", "actual_count"}`.
  - (c) C9, line part. One subject per link (`subject_kind 'company'`, `subject_record_id` null). It fails unless the copy's ledger lines of vouchers whose `cdm.voucher.posts_ledgers` is true = the link's `cdm.voucher_line` rows + the C7 subjects. Its issue has `issue_code 'copy_parity'`, `expected`, `actual` and `difference` null, and the counts in `detail` (`source_lines`, `cdm_lines`, `c7_lines`).
  - (d) C9's `checked_count` = the number of groups + 1, in each of the 7 areas.
- **A1-5 `cdm.check_issue` fields.**
  - `issue_code` = the code this spec names for the case (`unreadable_balance`, `unreadable_amount`, `ledger_missing`, `ledger_ambiguous`, the ledger's `class_issue`, the voucher type's issue or `base_conflict`, `no_bill_detail`, `duplicate_new_ref`, `allocation_on_non_party`, `unexpected_inventory`, `unit_unsupported`, `no_cost_basis`). A voucher type with no master that is not a base type gives `type_missing`. Every other case uses the check's name from §Reconciliation checks (`ledger_closing`, `voucher_balanced`, …, `stock_value`).
  - `expected` = the formula's left side (Tally's or the copy's figure), `actual` = the right side from cdm, `difference = expected − actual`. Fixed cases: C2 expected 0, actual = amount; C5 expected 0, actual = Σ lines; B2 expected 0, actual = opening; B5 expected = open_amount, actual 0. An unreadable side leaves that side and the difference null. The count-only checks (C3, C4, C6, C7, C8, B3, S1–S5) and S6 leave all three null; S6 keeps its quantities in `detail`.
  - Warn issues belong to a check: an unreadable BILLDATE or bill BILLCREDITPERIOD, and `allocation_on_non_party`, to B3; `duplicate_new_ref` to B5; an unreadable party BILLCREDITPERIOD to B1.
- **A1-6 Today line (O5, O6).** The header waits for `today_checks` and both are shown in one update, so opening Today never flips from F1 to F5. If the checks call fails or times out (the existing 10 s limit), F1 or F2 shows (UX-AC-6). When 2 areas are named and either owner name contains "and" ("Customer and supplier", "Cash and bank", "Expense and income"), `{Areas}` is "Some", because "Customer and supplier and bill figures" is hard to read. One such area alone keeps its name.
- **A1-7 Variant v8 (oracle correction).** The S7 tolerance follows the filed total, and v8 changes that total. The earlier v8 values (−17,457.93 / −17,457.94) both pass, so they did not test the boundary. Corrected in §Test strategy 2: 20,157.14 + 101.29 = 20,258.43 and 0.5% of it is 101.29, so a difference of 101.29 passes and 101.30 fails. The check itself is unchanged.
- **A1-8 Which time the line shows.** `{when}` in rows 3 (F7), 7 (F5) and 8 (F1+) is `today_checks.as_of`, the Tally sync time of the snapshot the figures come from. If it is null, use `today_header.as_of`. Rows 4, 5, 6 and 9 use `today_header.as_of`. Reason: when mapping falls behind, the header's time can be newer than the figures, and "Tally synced today · Figures match Tally" would then be untrue. In normal running both times are equal, so no acceptance criterion changes. Row 2 still looks only at the header's `as_of`. A `partial` answer with an empty area list reads "Some figures being checked".
- **A1-9 Mapping job details the prose left open.**
  - A ledger whose group exists but is itself unclassified takes the group's `class_issue`.
  - An unreadable balance gives exactly one C1 issue (`unreadable_balance`), with the readable side kept, and no second `ledger_closing` issue.
  - A `retry` link stores `AIB21` in `mapping_link_run.error_sqlstate` and in `mapping_state.last_error_sqlstate`.
  - A `skipped` run has `finished_at` set.
  - A link that failed less than 5 minutes ago is left alone completely: no mapping and no refresh (unless forced).
- **A1-10 A link that vanishes mid-run.** If `app.source_link` has no active row for the link when `map_link` reads it, `map_link` returns `busy` and writes nothing. Raising there would roll back every other link mapped in the same run.
- **A1-11 Check details.**
  - C5 and C8 add `bills` when a voucher has a line on any customer or supplier, bill-wise or not. This is the wider reading: it can hide a figure too many, never show a wrong one. C4 stays "bill-wise party line" as written.
  - In 03a, a stock-only voucher (delivery note, receipt note, stock journal) touches no ledger area, so C5 and C8 do not count it.
  - B2 with an unreadable opening balance gives `unreadable_balance`; with a readable non-zero one, `opening_bills_missing`.
  - Variant v9 also fails B1 (the unreadable allocation is missing from the sum). All its failures are in `bills`, so its failing set is unchanged.
  - A1-4(b) "full-join on `is not distinct from`" describes the matching rule; Postgres needs another form (for example union and group) with the same result.
- **A1-12 Limits on one run (PR-1 review).** Hosted Postgres cancels any statement after 120 s, cron jobs included [Certain, dev, 2026-12-24], and `when others` does not catch that error (57014). One run over many large links would be cancelled, roll back every link, record nothing and repeat each minute. So:
  - (a) `run_mapping` starts no new link once 30 s have passed since the run began (`clock_timestamp()`). The rest stay due, because causes come from state, and the next tick takes them. Such a run ends `partial`, unless nothing was mapped and at least one link failed (`failed`). A forced run has no limit. The limit is read as `coalesce(nullif(current_setting('aiba.cdm_run_budget_ms', true), '')::int, 30000)`, so a test can lower it; nothing sets it in production.
  - (b) Due links are taken in order of `mapping_state.last_attempt_at` (nulls first), then link id, so a slow or failing link cannot hold back the others.
  - (c) `map_link` also catches `query_canceled`: the link is `failed` with SQLSTATE `57014`, its last published state stays, and the 5-minute wait applies. `run_mapping` then starts no further link in that run.
  - (d) If the link has no `app.replica_state` row when `map_link` reads R0 (a purge has just committed), it returns `busy` and writes nothing, as in A1-10.
  - (e) A version bump may therefore take several ticks to reach every link; until then a link answers `not_yet_mapped`.
- **A1-13 History (PR-1 review).** `check_issue`'s cap of 200 keeps `fail` rows first, then `warn`, then `info`; inside each, the order of §Mapping job step 8. `cdm.maintain` never deletes a run that is some link's `published_run_id`, so the checks behind the current answer stay readable however old they are.
- **A1-14 Two notes.** `lag_seconds` is taken when the link finishes, not when the run commits, so it can read up to about 30 s low. The guard on `replica_state.last_run_id` relies on one active link per source company (02's unique index `source_link_company_active`) and on 02 updating that row in the same transaction as the landing rows; a change to either must revisit it.
- **A1-16 Stock check details (03b).**
  - S1 and S5 count failing lines only (like C2), so a clean company has `checked_count` 0. S3 counts every stock-moving inventory line; S2, S4 and S6 count items; S7 has one subject, the business.
  - S2 fails an item once if its unit, its master quantities or any of its lines is wrong; each wrong line or fact gives an issue naming the item.
  - C8's stock subjects are the vouchers with `cdm.voucher.moves_stock`. C4's are the unclassified vouchers with inventory lines.
  - S5 on Physical Stock uses `voucher_kind`; on Receipt, Payment, Contra and Payroll `unexpected_inventory`.
  - A movement whose item is unknown is stored with `item_id` null and fails S1; it belongs to no item's quantity or value.
  - Every S-issue names the item in `subject_name`; for a line, `subject_kind` is `stock_movement` and `detail` holds the voucher number.
- **A1-17 Stock checks after the PR-3 review (03b).**
  - (a) An item whose `opening_value` is null (present and unreadable, or absent while the opening quantity is not 0) fails S7 with `unreadable_balance`, also when the item ends at quantity 0. The issue is the business one; `actual` and `difference` are null.
  - (b) **Approved by Raja 2026-12-25:** S7 compares Σ over items of |filed closing value − computed value| (each item, null counts as failing) with the same tolerance, `round(0.005 × |Σ tally_closing_value|, 2)`, instead of the difference of the two totals, so errors in two items cannot cancel out. `expected` and `actual` stay the two totals; `difference` stays their difference; `detail.sum_abs_difference` holds the compared sum. If Tally's total is 0, the sum must be 0. On Nexa (dev, 2026-12-24) the sum is ₹735.79 against ₹50,912.05 allowed.
  - (c) `item_valuation` returns a null cost when the inward value is negative as well (`no_cost_basis`): a negative unit cost is never right.
  - (d) S3 also fails a stock-moving line whose amount has more than 4 decimals; it is not stored rounded.
  - (e) `detail.items_without_value` lists at most 50 names, plus `items_without_value_count`.
  - (f) For 04: S7 reconciles the latest date only, and allows one item to be off by up to the tolerance. Past month-end values and single-item values come from the same function but are not themselves compared with Tally.
  - (g) Risk: a delivery or receipt note followed by its tracked invoice moves stock twice in the copy, so S6 fails and stock stays hidden for businesses that work this way. To settle before a real company is onboarded.
- **A1-18 Consent read once per business (after PR-1's first dev regression).** The first hosted run of AC-19 on dev failed: a p95 of 60.3 ms against 50 ms (run 51716763900). Cause: `app.area_status` calls `app.consent_open` once per area (7 per business, 140 per call for the 20-business perf user). Reproduced locally with the same script: `today_checks`, 20 businesses, p95 53.7–56.4 ms; 30.5–31.2 ms with the change below (one business: about 4 ms before, 2.7 ms after).
  - Migration `20261224000600_area_status_consent_once.sql` (+ rollback that restores M8–M10's body verbatim): `create or replace function app.area_status(uuid, timestamptz)`, same signature, language, volatility, invoker rights and `search_path`; body unchanged except a CTE `c as materialized (select coalesce(app.consent_open(p_business_id), false) as open)`, `cross join c`, and reason 2 reads `not c.open`. No grant changes (`create or replace` keeps them).
  - No answer changes: same areas, statuses, reasons, ranks and times. The threshold stays 50 ms. `app.cdm_mapping_version()` is not bumped for this (it changes no mapping or check).
  - Test: `06_cdm_status_test` asserts that one `app.area_status` call calls `app.consent_open` exactly once (counting stand-in inside the rolled-back test transaction); the existing reason-table cases prove the answers are unchanged; AC-19 hosted proves the time after the deploy.
- **A1-15 Today line hardening (PR-2 review).** An `areas_checking` that is not a list reads "Some"; repeated keys count once. A checks `as_of` that is present but not a valid time makes the whole checks answer count as missing (row 9 or 6), because the figures' time is then unknown; only a null falls back to the header's time (A1-8). On web, the hidden live-region text is cleared 2 s after an announcement, so it never keeps an old claim.

## API / interfaces
- **Exposed (Data API, `metrics`):** `metrics.today_checks(p_business_id uuid default null)` → `(business_id, checks_status, reason, areas_checking, as_of)`, one row per member business, same order as `today_header`. `checks_status`: `passed` (all 7 usable) · `partial` (≥ 1 usable and ≥ 1 not) · `being_checked` (none usable, ≥ 1 being checked) · `none` (all `no_data`). `reason` = the highest-ranked reason among the areas that are not usable (null when `passed`). `areas_checking text[]` = the areas not usable, in the order sales, purchases, party_balances, bills, cash_bank, other, stock; empty unless `partial`. `as_of` = `mapped_as_of`. Also `metrics.data_status(p_business_id uuid default null)` → `(business_id, area, status, reason, as_of)`, one row per area (for 04's Data connection screen; the 03 app may ignore it).
- **For the designer (question 10):** `metrics.today_header` keeps its exact signature and its 4 `freshness_status` values. 01a/02 tests pin the signature, and installed apps map any unknown value to "Tally data being checked" for the whole header (labels.ts), so a new value would mislead them. "Some figures are being checked" is a **second RPC**, `today_checks`, that old apps never call. With stock `not_built` in 03a, Nexa returns `partial` until 03b ships. The new app calls `today_header` first, then `today_checks` only when `freshness_status` is `fresh` or `stale`. Copy, precedence and error behaviour: §UX flows & screens.
- **Internal (04 and later):** `app.area_status(business, at)` is the only status source for gates. The cdm tables and views are listed in the Contract for 04. `packages/shared`: the generated `database.types.ts` gains the two functions (CI regenerates and diffs them); a `TodayChecks` type and mapper are the designer's and builder's.
- **Jobs:** `cdm.run_mapping()` returns `idle|ok|partial|failed|skipped`; `cdm.purge_link(link)` is for 02's job only.

## UX flows & screens
Scope: no new screen or figure. Only Row 3 of `AppHeader` (the Today freshness line) changes. The first load, loading text, E6, E7, No business, body (S7 / S7b), focus (A4), the 5-min silent refetch and F4 all stay as 02 left them.

### Should "some figures are being checked" show while Today has no figures?
Yes, and the line names the area. (1) S7b already promises "We show a figure only after it matches Tally". The line is where that promise shows as done or not done. (2) On Nexa, stock will be the normal state for weeks. When 05/06 then show health and actions without stock, the owner has already seen why. (3) Hiding it now and showing it later would feel like something broke. Against: it is a lasting amber line. To limit the noise: one short suffix after a true sync time, no announcement when only the area list changes, no nudge, nothing to do. A generic "some figures" makes the owner ask "which ones?" with nowhere to look before 04, so the line names up to 2 areas.

**Departure from the intent and architecture wording:** past 48 h the line does not say "Being checked", because nothing is being checked: we are waiting for Tally. It says so plainly, and figures stay hidden. "Data checks passed" (ui-reference) becomes "Figures match Tally", which matches S7b's words.

### One line per state (precedence: the first matching row wins)
| # | Server says | Visible text | FreshnessLine `state` · icon · token |
|---|---|---|---|
| 1 | `not_synced` | S6 "Not yet synced with Tally" (unchanged) | `never` · ○ · `muted` |
| 2 | `being_checked`, an unknown status, or `fresh`/`stale` with no `as_of` | F3 "Tally data being checked" (unchanged, no time) | `checking` · ◷ · `amber` |
| 3 | checks `reason` = `too_old` | F7 "Tally synced {when} · Waiting for Tally to sync again" | `stale` · ◷ · `amber` |
| 4 | client: couldn't refresh (02 rule, any line with a time) | F4 "Tally synced {when} · Couldn't refresh" (unchanged) | `stale` · ◷ · `amber` |
| 5 | checks `being_checked`, or `none` with reason `not_yet_mapped` | F6 "Tally synced {when} · Figures being checked" | `checking` · ◷ · `amber` |
| 6 | `stale` | F2 (unchanged; any pass/partial suffix is dropped, one suffix only) | `stale` · ◷ · `amber` |
| 7 | checks `partial` | F5 "Tally synced {when} · {Areas} figures being checked" | **`partial` (new)** · ◐ · `amber` |
| 8 | checks `passed` | F1+ "Tally synced {when} · Figures match Tally" | `synced` · ✓ · `greenInk` |
| 9 | `fresh`; checks failed to load, missing, `none` for another reason, or unknown | F1 "Tally synced {when}" (unchanged, makes no claim about checks) | `synced` · ✓ · `greenInk` |

**{Areas}:** 1 area gives "Stock"; 2 give "Bill and stock" (fixed area order below; "Some" if either name contains "and", A1-6); 3 or more, or any unknown area key, give "Some". Owner names, in this order: sales → "Sales", purchases → "Purchase", customer and supplier balances → "Customer and supplier", bills → "Bill", cash and bank → "Cash and bank", other accounts → "Expense and income", stock → "Stock". The plural "figures" follows. Not "Stock being checked", which reads like a physical stock-take.

**Spoken name** = "Data status: " + text, with " · " read as ". " and `{whenSpoken}`. Example: "Data status: Tally synced today, 8:42 AM. Stock figures being checked."

**Why F6 shows a time and F3 does not:** in F6 the copy matches the source, so Tally's sync time is a fact. In F3 the copy itself is in doubt.

### Data the line needs
`metrics.today_header` (unchanged) and `metrics.today_checks` (§API / interfaces): `checks_status`, `reason`, `areas_checking`. The server applies the 48-hour rule with the same function the figure gates use, so the line never disagrees with what 04–07 hide. The checks are ignored unless `freshness_status` is `fresh` or `stale`. If `today_checks` fails or is missing, the line shows F1 or F2 with no claim about checks, and never blanks the header.

### Behaviour
- **Loading, E6, E7:** no line (unchanged). **Offline:** F4 as in 02. If the last line had no time (rows 1 and 2), it stays unchanged. The client does not compute the 48 h rule itself.
- **Live region:** a polite announcement once per `state` change, as in 02 (for example `synced` to `partial`). A change in the area list or the time alone is not announced.
- **Body:** S7b for every status except `not_synced` (unchanged).
- **Roles:** accountant and sales_staff see the same line. It is not interactive until 04.

### Component change (shared; parallel overlap)
`ui/FreshnessLine`: add state **`partial`** (◐ U+25D0, `amber`). Existing states and props stay. No 04–07 branch touches it yet, so it lands in 03a. Feature code: `labels.freshnessLine` (precedence above), `copy.ts` (F1+, F5–F7, area names), new `TodayChecks` type.

### Proposed ui-reference.md edit
Freshness line states: `synced` ("Tally synced today, 8:42 AM", or with "· Figures match Tally" once checks pass; green-ink ✓), `partial` (amber ◐, "· Stock figures being checked"), `checking` (amber ◷, "Being checked" wording), `stale` (amber ◷, "Update delayed on our side" / "Waiting for Tally to sync again" / "Couldn't refresh"), `never` (muted ○).

### UX acceptance criteria
- UX-AC-1 Given `fresh`, `as_of` today 8:42 AM IST, checks `passed`, When Today loads, Then the line shows ✓ "Tally synced today, 8:42 AM · Figures match Tally".
- UX-AC-2 Given `fresh`, checks `partial`, areas [stock], Then ◐ "Tally synced today, 8:42 AM · Stock figures being checked". Given [bills, stock], Then "… · Bill and stock figures being checked". Given 3 areas or an unknown key, Then "… · Some figures being checked".
- UX-AC-3 Given `fresh`, checks `being_checked`, Then ◷ "Tally synced today, 8:42 AM · Figures being checked".
- UX-AC-4 Given `fresh`, `as_of` 2026-12-20T15:30Z, now 2026-12-22T16:00Z, checks reason `too_old`, Then ◷ "Tally synced Sun 20 Dec, 9:00 PM · Waiting for Tally to sync again", and no text says "being checked" or tells the owner to do anything.
- UX-AC-5 (precedence) Given each pair of rows in the state table, Then the higher row's line shows. In particular: status `being_checked` + checks `passed` gives F3. `stale` + `partial` gives F2. `stale` + `being_checked` checks gives F6. `too_old` + couldn't refresh gives F7.
- UX-AC-6 Given `fresh` and `today_checks` missing (old server), failing, or returning an unknown value, Then F1 shows and the app does not crash.
- UX-AC-7 (old build) Given the 02 build and the 03 server with Nexa in `partial`, Then the 02 build shows F1 "Tally synced {when}" (verified once on the dev channel and recorded in the PR).
- UX-AC-8 (a11y, name) Given TalkBack/VoiceOver, When focus reaches the line in F5, Then it reads "Data status: Tally synced today, 8:42 AM. Stock figures being checked." The icon is not read, and the role is not button.
- UX-AC-9 (a11y, live region) Given a screen reader, When a refetch changes `passed` to `partial`, Then the new line is announced politely once. When only the areas or the time change, Then nothing is announced.
- UX-AC-10 (a11y, not colour alone; contrast) Given every row, Then each has a distinct icon plus words, the ◐ and ◷ states differ by icon, all tokens are ≥ 4.5:1 on `surface`, and axe shows 0 serious/critical violations on Today in rows 3, 5, 7 and 8.
- UX-AC-11 (keyboard) Given the web export, When I Tab through Today, Then the line is never a Tab stop and the order is unchanged.
- UX-AC-12 (320 dp, 200 %) Given 320 dp width and 200 % font, When F7 or F5 with 2 areas shows, Then the text wraps under the top-aligned icon with no truncation or horizontal scroll, "9:00 PM" stays on one line, and the header scrolls with the content.
- UX-AC-13 (reduced motion) Given any state change, Then the line swaps with no animation.

## Test strategy
Tester, 2026-12-24. Levels and conventions as 02: pgTAP on the local ephemeral DB with the source stub (reset first and last; tenancy rows in the rolled-back transaction; helpers return `ERROR <sqlstate>`); Jest + RNTL (mocked client, fake timers); Playwright (`page.route` fulfils both RPCs, `page.clock`); hosted Jest (nightly, dev, read-only, counts only); manual. Red = the named assertion fails, never a syntax, config or tool error. In hosted mode the 06 files run structure and privilege checks only.

### 1. Acceptance criteria → tests
New unless marked existing; pgTAP files are in `supabase/tests/`.

| AC | Test file(s) | Level | Part |
|---|---|---|---|
| AC-1 | `06_cdm_job_test.sql` (cause `changed`; `lag_seconds` = finished_at − P within 1 s; ≤ 10 s on F and stub A); `tests/hosted/cdm.hosted.ts` (p95 over 7 days ≤ 120 s, or skipped with the reason) | pgTAP; hosted, Phase 2 | 03a |
| AC-2 | `07_cdm_concurrency_test.sql` | pgTAP (dblink) | 03a |
| AC-3 | `06_cdm_job_test` (`xmin` and `pg_stat_xact_user_tables` deltas = 0 on record tables and `area_result`; an idle call adds no row with trigger `test`) | pgTAP | 03a |
| AC-4 | `06_cdm_shape_test.sql` (exact privilege lists, runs on hosted too); `06_cdm_purge_test.sql` (B's `xmin`, member-only reads); existing, unchanged: `01_schemas_test`, `e2e/api/exposure.spec.ts` | pgTAP; e2e/smoke (existing) | 03a |
| AC-5 | `06_cdm_shape_test` (catalog: the 6 columns NOT NULL on every cdm base table; 03b re-checks item, stock_movement); `06_cdm_fixture_f_test.sql` (values) | pgTAP | 03a/03b |
| AC-6 | `06_cdm_fixture_f_test` (a–e, h); `06_cdm_stock_test.sql` (f, g); one variant per case | pgTAP | 03a/03b |
| AC-7 | `fixtures/source/fixture-f.sql`; `06_cdm_fixture_f_test`, `06_cdm_stock_test` | pgTAP | 03a/03b |
| AC-8 | `tests/hosted/cdm.hosted.ts` + `tests/hosted/cdm/cdm_checks.sql`; judging logic `tests/hosted/lib/cdm-report.ts`, unit-tested in `cdm-report.test.ts` | hosted read-only, Phase 2 (03b part once 03b ships) | 03a/03b |
| AC-9 | `06_cdm_status_test.sql` (seeded state; at = t + 48 h and t + 48 h + 1 s) | pgTAP | 03a |
| AC-10 | `06_cdm_purge_test` | pgTAP | 03a |
| AC-11 | `06_cdm_job_test` (a, b, d; c in one session); `07_cdm_concurrency_test` (c across sessions) | pgTAP | 03a |
| AC-12 | `06_cdm_job_test` | pgTAP | 03a |
| AC-13 | `06_cdm_job_test` (the md5 expression per kind on F rows; after a forced re-run, an edit, and a purge + re-pull) | pgTAP | 03a |
| AC-14 | `06_cdm_fixture_f_test` (`classify_groups`/`classify_voucher_types` rows; `voucher_line` count per voucher) | pgTAP | 03a |
| AC-15 | `06_cdm_fixture_f_test` | pgTAP | 03a |
| AC-16 | `06_cdm_parsers_test.sql` (the §Numbers table; runs on hosted); `unreadable_*` via variants h and v9 | pgTAP | 03a/03b |
| AC-17 | `06_cdm_status_test` | pgTAP | 03a |
| AC-18 | `06_cdm_shape_test` (per-function shape helper as in `05_replica_control_test`; the 2 `aiba-cdm-*` jobs by name, exactly 2 with that prefix, and no `aiba-*` job outside the known sets; runs on hosted); db lint in `test:db` (existing); nightly drift (existing) | pgTAP; hosted, Phase 2 | 03a/03b |
| AC-19 | `06_cdm_perf_test.sql` (F, stub A, stub Y ×20 from `fixtures/perf/source-scale.sql`, idle tick, RPC p95 over 200 calls); `tests/hosted/perf/today_checks_p95.sql` + `tests/hosted/cdm-perf.hosted.ts` | pgTAP; hosted, Phase 2 | 03a/03b |
| AC-20 | `06_cdm_stock_test` | pgTAP | 03b |
| AC-21 | `06_cdm_job_test` (31-day-old runs deleted with their link runs, checks and issues; 29-day-old kept) | pgTAP | 03a |
| A1-12, A1-13 | `06_cdm_job_test` (cap keeps fail before warn; run order by `last_attempt_at` nulls first, then link id; budget via `aiba.cdm_run_budget_ms` with a sleeping test trigger, forced and unset runs map all, default 30000 checked in the definition; a real `statement_timeout` cancel → `failed` 57014, nothing published, no further link, 5-minute wait; `maintain` keeps a published old run); `06_cdm_purge_test` (A1-12(d): right after a purge `map_link` → `busy`, nothing written) | pgTAP | 03a |
| A1-15 | Jest `labelsChecks.test.ts` (non-list `areas_checking` → "Some", also through `toTodayChecks`; repeated keys count once; a present but unparseable checks `as_of` → row 9 (fresh) / 6 (stale) / 4 (couldn't refresh), null still falls back); `apps/mobile/src/ui/FreshnessLineLive.test.tsx` (web: `Platform.OS` replaced, fake timers; the live node empty on first render, holds the line at 1999 ms and is empty at 2000 ms, a second state change gets its own full 2 s, a text-only change does not refill it, an unmount before the clear raises nothing) | unit | 03a |
| UX-AC-1–3 | Jest `apps/mobile/src/features/today/labelsChecks.test.ts`, `TodayChecks.test.tsx`; `packages/shared/src/todayChecks.test.ts` (mapper); e2e `e2e/today-checks.spec.ts` | unit; e2e | 03a |
| UX-AC-4 | same files; fixed now, `TZ` = UTC and Asia/Kolkata; `page.clock` | unit; e2e | 03a |
| UX-AC-5 | `labelsChecks.test.ts` (every pair of the 9 rows, table-driven) | unit | 03a |
| UX-AC-6 | `TodayChecks.test.tsx` (rejection, `{ error }`, PGRST202, unknown values); `today-checks.spec.ts` (`page.route` 404, 500, abort) | unit; e2e | 03a |
| UX-AC-7 | 02 build on the dev channel against the 03 server, recorded in the PR | manual, Phase 2 | 03a |
| UX-AC-8 | `apps/mobile/src/ui/FreshnessLinePartial.test.tsx` (name, no button role, icon hidden); TalkBack/VoiceOver | unit; manual | 03a |
| UX-AC-9 | `TodayChecks.test.tsx` (fake timers; one polite announcement per state change, none for areas or time only); screen reader | unit; manual | 03a |
| UX-AC-10 | `FreshnessLinePartial.test.tsx`; `apps/mobile/src/ui/tokens.test.ts` (existing); `e2e/a11y-checks.spec.ts` (axe on rows 3, 5, 7, 8) | unit; e2e | 03a |
| UX-AC-11–13 | `e2e/a11y-checks.spec.ts` (Tab order; 320 dp + 200 %; reduced motion) | e2e | 03a |

**Prod smoke.** Nothing new is required: the existing exposure smoke covers AC-4's "only `metrics` exposed". An anon-denial probe for `today_checks`/`data_status` (AC-17) is prod-safe but would need the write guard to allow a second POST, so it is left out (§4). Every other new test writes (rolled back) or needs the dev DB URL.

**Phase 2 (provable only after merge, on dev):** AC-1 hosted lag, AC-8, AC-18 (03's 2 jobs active on dev, empty drift), AC-19 hosted p95, UX-AC-7. The structure parts of `06_cdm_shape_test` and `06_cdm_parsers_test` also run nightly in hosted mode.

### 2. Fixture F
Stub company F (`5c000000-0000-4000-8000-000000000006`, "Fixture F Traders (stub)", allow-listed; the `stub_company.code` check gains `F`) lives in the new tester file `fixtures/source/fixture-f.sql`, included by `stub-data.sql` with `\ir` (as `source-scale.sql` is). It defines `stub_admin.load_f(p_variant text default 'base')`, which loads base F and then applies exactly one named variant. `reset()` truncates F's rows and never loads them, so 05's exact reader list (A, C, X, Y) stays true. Dates, `synced_at` and amounts are literals; only the one successful `sync_runs` row is relative (reset − 1 h), so `today_checks` can show `passed`. No GSTIN keys, contacts, phone-shaped numbers or emails; names end "(F)". Values use all three forms (string, `{"#text"}`, JSON number); Bharat's CLOSINGBALANCE is absent (= 0).

**Groups.** "Customers (F)" is the renamed predefined Sundry Debtors (parent Current Assets). "Retail Customers (F)" sits under it and "Walk-in Retail (F)" under that, so the chain is 4 deep. These groups have no ledger, so they fail nothing: Loop A ↔ Loop B (`group_cycle`), "Orphan Group (F)" whose parent is missing (`group_missing`), "Odd Reserved (F)" with reserved name "Imaginary Accounts" (`reserved_unknown`), "Top Custom (F)" (`no_reserved_ancestor`), and two groups named "Twin Group (F)" (`duplicate_group`). **Voucher types:** "Counter Sale (F)" → "Retail Sale (F)" → Sales; "Loop Type (F)" is its own parent (`no_base`); "Lost Type (F)" has a missing parent (`type_parent_missing`); no voucher uses the last two.

**Vouchers.** Tally sign: credit +, debit −. Inventory amount: < 0 = into stock.

| # | Date (Dec 2026) | Type | Ledger lines | Bill allocations | Inventory (03b) |
|---|---|---|---|---|---|
| V1 | 01 | Sales | Asha −10,000; Sales +10,000 | New Ref F-101 −10,000, BILLDATE 1 Dec, 15 Days | Widget 2, +10,000 |
| V2 | 03 | Sales | Asha −10,000; Sales +10,000 | New Ref F-102 −10,000, BILLDATE 3 Dec | Widget 2, +10,000 |
| V3 | 05 | Receipt | Bank −12,000; Asha +12,000 | Agst F-101 +10,000 (full); Agst F-102 +2,000 (part) | — |
| V4 | 06 | Receipt | Cash −3,000; Bharat +3,000 | Agst F-101 +3,000 (before its bill) | — |
| V5 | 08 | Counter Sale (F) | Bharat −5,000; Sales +5,000 | New Ref F-101 −5,000, BILLDATE 8 Dec (same name as Asha's) | Widget 1, +5,000 |
| V6 | 09 | Receipt | Bank −2,000; Bharat +2,000 | Advance ADV-1 +2,000, no BILLDATE | — |
| V7 | 10 | Receipt | Cash −1,500; Asha +1,500 | On Account, no NAME, +1,000; On Account "OA-1" +500 | — |
| V8 | 11 | Sales | Asha −1,000; Sales +1,000 | New Ref F-103 −1,000, BILLDATE 11 Dec, 10 Days | — |
| V9 | 12 | Sales | Asha −500; Sales +500 | New Ref F-103 −500, BILLDATE 12 Dec, 10 Days (duplicate) | — |
| V10 | 14 | Credit Note | Sales −5,000; Asha +5,000 | Agst F-102 +5,000 | Widget 1, −5,000 |
| V11 | 15 | Debit Note | Chand −2,000; Purchase +2,000 | Agst P-501 −2,000 | Widget 1, +2,000 |
| V12 | 02 | Purchase | Purchase −20,000; Chand +20,000 | New Ref P-501 +20,000, no BILLDATE | Widget 10, −20,000 |
| V13 | 20 | Payment | Chand −5,000; Bank +5,000 | Agst P-501 −5,000 | — |
| V14 | 16 | Contra | Bank −4,000; Cash +4,000 | — | — |
| V15 | 31 | Journal | Rent −3,000; Capital +3,000 | — | — |
| V16 | 22 | Sales | Dev −2,500; Sales +2,500 | (not bill-wise) | — |
| V17–V22 | 23 | optional Sales; cancelled Sales; deleted Sales; Sales Order; Memorandum; Reversing Journal | each has 2 lines (±700, ±900, ±1,100, ±1,300, ±400, ±600) that must not count | — | — |
| V23 | 18 | Delivery Note | Bharat −1,200; Sales +1,200 (not counted) | — | Gadget 1, +1,200 |
| V24 | 17 | Receipt Note | Purchase −2,100; Chand +2,100 (not counted) | — | Gadget 3, −2,100 |
| V25 | 19 | Stock Journal | — | — | Widget 1, +2,000; Gadget 2, −2,000 |

Counts: 24 `cdm.voucher` rows (V19 is deleted), 16 of them posting, with 32 `voucher_line` rows. Line classes: 14 party, 6 sales, 1 sales_return, 1 purchase, 1 purchase_return, 7 bank_cash (V14's 2 are own transfers), 1 indirect_expense, 1 other.

| Ledger (group → class) | Opening | Lines | Closing (filed) |
|---|---|---|---|
| Sales (F) → sales | 0 | V1, V2, V5, V8, V9, V16, V10 | 24,000 |
| Purchase (F) → purchase | 0 | V12, V11 | −18,000 |
| Bank (F) → bank | −1,00,000 | V3, V6, V13, V14 | −1,13,000 |
| Cash (F) → cash | −10,000 | V4, V7, V14 | −10,500 |
| Rent (F) → indirect_expense | absent | V15 | −3,000 |
| Capital (F) → capital | 1,15,000 | V15 | 1,18,000 |
| Asha Traders (F), Walk-in Retail (F) → customer, bill-wise, 30 Days | 0 | V1–V3, V7–V10 | −3,000 |
| Bharat Stores (F), Customers (F) → customer, bill-wise, no period | 0 | V4–V6 | 0 (absent) |
| Chand Supplies (F), Sundry Creditors → supplier, bill-wise, 45 Days | 0 | V11–V13 | 13,000 |
| Dev Kirana (F), Customers (F) → customer, not bill-wise | −5,000 | V16 | −7,500 |

| Bill | Origin | Bill date | Due date (origin) | Original | Open | Open at 7 Dec | Open at 14 Dec |
|---|---|---|---|---|---|---|---|
| Asha F-101 | new_ref | 2026-12-01 | 2026-12-16 (bill) | −10,000 | 0 | 0 | 0 |
| Asha F-102 | new_ref | 2026-12-03 | 2027-01-02 (party_default) | −10,000 | −3,000 | −8,000 | −3,000 |
| Asha F-103 | new_ref | 2026-12-11 | none, warn `duplicate_new_ref` | −1,500 | −1,500 | 0 | −1,500 |
| Bharat F-101 | new_ref | 2026-12-08 | none (none) | −5,000 | −2,000 | +3,000 | −2,000 |
| Bharat ADV-1 | advance | 2026-12-09 | none | +2,000 | +2,000 | 0 | +2,000 |
| Chand P-501 | new_ref | 2026-12-02 (voucher date) | 2027-01-16 (party_default) | +20,000 | +13,000 | +20,000 | +20,000 |

On account: Asha +1,500 (2 rows, `bill_id` null, no due date). B1 by hand: Asha −4,500 + 1,500 = −3,000; Bharat −2,000 + 2,000 = 0; Chand 13,000. Dev gets info `no_bill_detail` with actual −7,500. **Area answers, base:** 03a: the 6 ledger areas `usable`, stock `not_built`, `today_checks` = `partial` [stock]; 03b: all 7 `usable`, `passed`.

| Item (Avg. Cost, Nos) | Opening | Movements | Closing qty | Value at 10 Dec | Value at 17 Dec | Closing value (filed) |
|---|---|---|---|---|---|---|
| Widget (F) | 5, ₹9,000 | −2, −2, −1, +1 (return, qty only), −1 (purchase return), +10, −1 (journal) | 9 | 10 × 29,000/15 = 19,333.33 | 10 × 27,000/14 = 19,285.71 | 9 × 27,000/14 = 17,357.14 |
| Gadget (F) | 0 | −1 (delivery note), +3 (receipt note), +2 (journal) | 4 | 0 | 3 × 700 = 2,100.00 | 4 × 700 = 2,800.00 |

S7 tolerance on base F = round(0.005 × 20,157.14, 2) = 100.79; it is taken on the filed total, so a planted value moves it (A1-7). In total there are 10 `stock_movement` rows.

**Variants** keep each failure apart: `reset()` → `load_f(variant)` → pull → map, then assert the exact failing set, issue rows and differences. The base is clean in every area, so any failure comes from the variant.

| Variant (one change to base) | Failing areas (from the check definitions) |
|---|---|
| a1–a5: CLOSINGBALANCE + 0.01 on Sales, Purchase, Dev, Bank, Rent | sales; purchases; party_balances; cash_bank; other |
| a3′: Asha CLOSINGBALANCE + 0.01 (bill-wise) | party_balances **and bills** (B1) |
| b: V1's New Ref AMOUNT −9,000 | bills (B4, B1) |
| c: V15's Capital line names "Missing Ledger (F)" | the 6 ledger areas (C2, C1 for Capital); stock usable (03b) |
| d1–d3: Rent moved under Loop A, Orphan Group, Odd Reserved | the 6 ledger areas (C3) |
| e1: V14's type "Mystery Type (F)" (no master, no BASEVOUCHERTYPE) | cash_bank (C4; C1 for Bank and Cash) |
| e2: the same on V5; e3: V5 BASEVOUCHERTYPE "Purchase" (`base_conflict`) | sales, party_balances, **bills**, and in 03b **stock** |
| h: Rent OPENINGBALANCE `"1,000.00"`; h′: the same on Asha | other (`unreadable_balance`); h′ → party_balances and bills (C1, B2) |
| v1: Bharat opening and closing −1,000 | bills (B2, B1) |
| v2: V4 Agst Ref "F-999" | bills (B5) |
| v9: V7 On Account AMOUNT `"1,000.00"` | bills (B3, B4) |
| f: V24 amount 0; g: Widget CLOSINGBALANCE "10 Nos" (03b) | stock |
| v3 Gadget BASEUNITS "Box of 10 Nos"; v4 Widget FIFO; v5 + Physical Stock voucher; v6 inventory line on V3; v7 V23 item "Ghost Item (F)" (03b) | stock (S2; S4; S5; S5; S1); in 03a, v5 fails nothing |
| v8: Widget CLOSINGVALUE −17,458.43 / −17,458.44 | none / stock (S7 boundary: tolerance 101.29 on the planted total; differences 101.29 / 101.30) |
| orphan: AC-7's orphan line = variant c | — |

**Independence.** The tables above are the oracle. Tests hold them as literal numbers, dates and strings. Expected values never come from `cdm.*` functions (`parse_*`, `class_area`, `item_valuation`, …) or from SQL over cdm or the copy. Only AC-13's id uses the spec's md5 expression, because that expression is the contract. `fixture-f.sql` repeats the tables in its header. If code and table disagree, the table is re-checked by hand first and changed only with Raja's OK, never to match the code.

### 3. Concurrency, retry, guard; what cannot be tested locally
- **AC-2:** a dblink session S2 (`tally_advisor_dsn_ci`) holds the mapping "before commit" deterministically: `begin; select src_tally.run_pull(…); select cdm.run_mapping('test')`, which returns with the transaction still open. S1 reads counts, sums, `area_result` and `published_run_id` (the old state, unchanged), S2 commits, and S1 reads again (the new state, consistent). There is no polling and no sleep. S2 needs committed tenancy rows, so this one file commits fixed-id rows through S2, deletes them first and last (checked), and sorts last (`07_`).
- **AC-11:** (a) and (b) follow 02's AC-10. A self-session holds the run lock, or the link lock `aiba.cdm.link:<id>`; that needs no data, so the rows can stay rolled back. (b) then maps on the next call. (c) in one session: a test trigger on `cdm.ledger` bumps `replica_state.last_run_id` and the guard raises AIB21. Across sessions, in `07_`: the trigger commits the bump through a third session. (d) a test trigger on `cdm.voucher` raises P0001. The 5-minute rule is tested by setting `last_attempt_at` back to 4:59 and to 5:01. A purge waiting on the link lock gives 55P03 under `lock_timeout` 300 ms.
- **Local pg_cron:** `aiba-cdm-map` really fires every minute in the test DB. Unlike `run_pull`, it has no DSN gate. So every 06/07 file takes the run lock at session level (`pg_advisory_lock`, re-entrant for its own `run_mapping` calls) before mapping, releases it at the end, and filters history by trigger `test`. In `07_` the open S2 transaction holds the lock instead.
- **Not testable locally:** the cron cadence and the transaction semantics of pg_cron itself (the job rows are asserted, and the command text is executed by hand); Postgres 17; the pooler; real Tally data. These are covered by the nightly lag p95 (AC-1), AC-8, drift and hosted perf on dev.

### 4. Existing tests that must change (proposals for Raja; none weakened)
1. `supabase/tests/05_replica_control_test.sql:335` "exactly 3 aiba-* cron jobs" becomes "the 3 replica jobs by name" (D3). `06_cdm_shape_test` asserts 03's own 2 by name, exactly 2 `aiba-cdm-*` jobs, and that every other `aiba-*` job is one of the 3 replica jobs or starts with `aiba-metrics-` (04 pins those by name in its own test). A stray job still fails, and 04 needs no edit here.
2. `apps/mobile/src/features/today/TodayRefresh.test.tsx:127`: `calls()` counts every `rpc` call (assertions at lines 184–545), and line 189 expects the last call to be `today_header`. Once a `fresh` poll also fetches `today_checks`, these break. Proposal: count `today_header` calls only, and add a new test that each poll also fetches the checks.
3. No change needed, by design: the app calls `today_checks` only after a `fresh` or `stale` header. These stay green for that reason (their fixtures are `not_synced`): `apps/mobile/src/features/today/TodayScreen.test.tsx:213–224` ("calls only rpc('today_header')") and `e2e/today.spec.ts:31–35` (AC-3, "data only from rpc(today_header)").
4. Not proposed: widening `e2e/smoke/write-guard.ts:17` for a second prod probe. pgTAP already proves `anon` cannot call `today_checks`.

Checked, not affected: `01_schemas_test:20–21`; `02_rls_isolation_test:146, 153` (now also cover the 2 new app tables; pass); `05_replica_control_test:295, 316` (8 functions; M11 keeps `purge`'s owner and grants); `05_replica_isolation_test:371` (holds because F loads lazily) and `:564` (subset check); `03_today_header_test`, `05_replica_header_test`; `tests/hosted/perf.hosted.ts:47` (pins 2 result rows, so the RPC p95 goes in new files, with scale rows added inside the new SQL's rolled-back transaction); `tests/hosted/replica/replica_checks.sql:34` (jobs by name); db lint and drift schema lists (include `cdm`); `tests/fixtures/pii-scan.test.ts`; `TodayFreshness.test.tsx` and the 02 freshness e2e specs (a mocked or unrouted `today_checks` yields unknown or no-link data, so F1 stays, given UX-AC-6's tolerant mapper). `database.types.ts` is the builder's.

### 5. CI time [Uncertain until measured]
`test:db` takes 22 s locally today. Added: shape and parser files about 3 s; F base plus about 30 variants at roughly 0.5 s each, about 20 s; job, status and purge files about 15 s; concurrency about 5 s; perf (Y ×20 pull plus first and forced mapping) about 30–60 s. That is about 1.5–2 min, doubled by the JUnit re-run, so the db job grows by **+3–4 min**. Jest adds about 10 s; e2e adds about 40 s across shards. The jobs run in parallel, so wall time stays under 10 min as long as the db job does. If the 10-run median goes over 10 min, `06_cdm_perf_test` moves to its own parallel job (architect specifies, builder builds); it is never dropped.

## Existing code affected
- `src_tally.purge`, `src_tally.maintain`: bodies replaced by M11 (2 added lines; signatures, owners and grants unchanged).
- `supabase/tests/05_replica_control_test.sql` asserts "exactly 3 `aiba-*` cron jobs". 03 adds 2 jobs, so that assertion must change to the 3 replica jobs by name, and a 03 test pins its own 2 and rejects unknown `aiba-*` jobs (§Test strategy 4). That is a change to an existing test (D3). `TodayRefresh.test.tsx` also changes (D3, §Test strategy 4). No other 02 or 01a test is affected: src_tally gets no new function, policy or grant (the read API lives in `cdm`), `authenticated` still cannot read `app.source_consent` or schema `cdm`, and `today_header` is untouched.
- `packages/shared/src/database.types.ts` (regenerated), `apps/mobile` Today (designer's section).
- `scripts/db/source-stub.mjs` and `fixtures/source/stub-data.sql`: the tester adds Fixture F as a stub company (the `stub_company.code` check is extended). The script already allow-lists every `allow_listed` company.
- New: `tests/hosted/cdm.hosted.ts` (AC-1 hosted, AC-8), and the perf SQL for AC-19 (tester).

## Backward compatibility
Expand-only. Old app builds call only `today_header`, which is unchanged in signature, body and values, so they see nothing new. M11 replaces bodies with compatible ones. Deploy order (01b): migrations, then the app. The new app tolerates a missing `today_checks` (it treats an error as no wording), so app-before-migration also degrades safely. Rollback: run the down files in reverse. M10's down unschedules the jobs first. M9's down drops the cdm data (re-creatable from the copy). M8's down drops the role. Re-applying re-maps from the landing copy within 1–2 min.

## Proposed architecture changes (02 holds the lock: flag for architecture.md)
1. **Core entities L2:** `cdm` = ledger (party and cash_account as views), voucher, voucher_line, bill, bill_allocation; 03b item, stock_movement. Every row has `business_id`, `link_id` and the 4 source fields; ids = md5(link, kind, source record). **No `party_link`/`item_link` until a second source** (intent rec 8).
2. **`app` adds** `mapping_state` and `area_result`. `app.area_status()` is the single read-time status per business and area (replica trust, consent, link, mapping, 48 h, checks); 04's gates and the Today header use it.
3. **Roles:** `cdm_mapper` (03; nologin; reads the landing copy only through `cdm.src_*` functions owned by `replica_writer`; writes cdm and the 2 app tables). `replica_writer` additionally has USAGE on `cdm` and EXECUTE on `cdm.purge_link` only. `metrics_job` (04): USAGE on `cdm`; SELECT plus a `metrics_job_read using (true)` policy on the cdm record tables and views, and on `app.business`, `source_link`, `replica_state`, `mapping_state`, `area_result`; EXECUTE on `app.area_status`, `app.consent_open`, `app.cdm_mapping_version`.
4. **Cross-cutting rule (amend):** "past its freshness limit" = Tally sync time of the published snapshot older than **48 hours** (Raja, 2026-12-24), evaluated at read time. "Being checked" is per business and area. A late pull alone hides nothing.
5. **External integrations / jobs:** pg_cron `aiba-cdm-map` every minute (state-based: maps only after a changing trusted pull, a version change or a retry) and `aiba-cdm-maintain` daily. This supersedes PRD §10A.2a's event + 15-min fallback.
6. **Data API:** `metrics` adds `today_checks` and `data_status`. No `cdm` view is exposed in 03.
7. **Nightly (c):** mapping lag p95 ≤ 120 s over 7 days; Nexa's area answers (AC-8).
8. **Decision-log rows:** separate job, because a definer or `SET search_path` procedure cannot COMMIT [Certain]; fingerprint change detection; fail-wide for unknown ledgers; exact = numeric equality; stock value within 0.5%; mapping publish atomic per link.

## Risks
- **Fail-wide hides whole businesses.** Real companies have lines naming missing ledgers (intent), so one such line makes all 6 ledger areas "being checked". This is intended (principle 1). Evidence is kept per record, so Raja can decide a tolerance later.
- **Opening bill details are not copied** (intent (b)), so every real business with a bill-wise party that has an opening balance fails `bills` until 02's allow-list and the source script add the key. Nexa is not affected: none of its 21 bill-wise parties has an opening balance [Certain, dev, 2026-12-24].
- **Tally's closing balance date.** Post-dated vouchers or a closing taken at period end could make C1 fail on real data. That is safe, but it may hide areas.
- **Bill names match exactly** (no case folding), so a case difference fails `bills`.
- **03b:** a delivery note followed by its invoice may move stock twice (tracking numbers are not in the copy). S6 catches it, so stock fails. Tally's treatment of sales returns and stock journals in the average is undocumented [Uncertain] and may push S7 past 0.5% on real data. Zero-value lines (free samples) fail stock by rule, so real businesses may often fail.
- **Absent balance = 0** [Likely]. A ledger whose keys were dropped by the feed passes only if its movements also net to 0.
- **Scale:** a run longer than 60 s makes the next ticks `skipped`, so lag exceeds 2 min. AC-19 bounds this at ×20. Revisit before 50 businesses.
- **pg_cron history:** one row a minute (about 10k kept by 02's 7-day prune). Acceptable.
- **Unknown voucher base types** (e.g. a newer Tally type) leave vouchers unclassified, which fails their areas. That is safe; the list can be extended with a version bump.

## Decisions for Raja (approving this spec accepts them)
- **D1** A late pull on our side (02's "Update delayed") does not hide figures by itself. Only the 48-hour age of the Tally data, an untrusted or disconnected copy, revoked consent, or a failed check hide them. Alternative: also hide when the pull is > 20 min late. That would blank figures during short outages although the data is still correct as of its time.
- **D2** `cdm.check_issue` keeps ledger and party names and rupee differences for 30 days, for support, and deletes them on revoke or unlink. Alternative: keep counts only, which leaves support unable to say which record failed.
- **D3** Approve changing two existing tests, neither weakened. (a) `TodayRefresh.test.tsx` counts every server call; it will count `today_header` calls only, and a new test covers the checks call. (b) One 02 test assertion: "exactly 3 `aiba-*` cron jobs" becomes "the 3 replica jobs by name", while a new 03 test pins its own 2 jobs by name and rejects any unknown `aiba-*` job. Nothing is weakened overall. Alternative: give 03's jobs a name outside `aiba-*`, which would dodge the test rather than state the new truth.

## Out of scope
Metric definitions, snapshots, gates G1–G4, the Data connection screen and owner consent RPCs (04). Any change to the Tally sync DB, the source script or 02's allow-list (opening bill details is a later feature). Cross-source links. A mapping-review screen. Alerting support on failures (support reads `check_issue`; an alert channel is R2). Costing methods other than average, compound units, batch or godown valuation. Exposing cdm views to the app.

## Contract for 04
| table.column | type | meaning | may still change |
|---|---|---|---|
| `cdm.voucher_line.line_class` | text | sales, sales_return, purchase, purchase_return, direct_expense, indirect_expense, direct_income, indirect_income, tax, party, bank_cash, other; null = unknown | new values only with a version bump |
| `cdm.voucher_line.amount` / `.date` / `.ledger_id` / `.voucher_id` | numeric(20,4) / date / uuid / uuid | Tally sign (credit +, debit −); voucher date; only posting vouchers have lines | no |
| `cdm.voucher_line.is_own_transfer` | boolean | bank/cash line moving between own accounts | rule may widen (e.g. inter-branch) |
| `cdm.ledger.account_class` / `.reserved_group` | text | 21 classes from the reserved group | no |
| `cdm.ledger.opening_balance` / `.tally_closing_balance` | numeric(20,4) | Tally sign; Tally's own figures | no |
| `cdm.party` (view): `party_kind`, `is_bill_wise`, `default_credit_days` | text / boolean / int | customer or supplier; bill-wise flag; parsed default credit period (null = none or unreadable) | no |
| `cdm.cash_account` (view): `kind` | text | bank, bank_od, cash | no |
| `cdm.bill.party_ledger_id`, `bill_date`, `due_date`, `due_date_origin`, `original_amount`, `open_amount`, `origin` | uuid, date, date, text, numeric(20,4)×2, text | §Bills; origin bill / party_default / none; Tally sign (customer bill negative) | no |
| `cdm.bill_allocation.bill_id`, `kind`, `date`, `amount` | uuid, text, date, numeric(20,4) | dated settlements; open at D = Σ amount where date ≤ D; on_account rows have bill_id null | no |
| `cdm.item.opening_qty`, `opening_value`, `costing_method`, `costing_supported`, `tally_closing_qty`, `tally_closing_value` (03b) | numeric, numeric(20,4), text, boolean, numeric, numeric(20,4) | stock sign (value positive = asset) | 03b build may add columns |
| `cdm.stock_movement.quantity`, `value`, `movement_kind`, `item_id`, `date` (03b) | numeric, numeric(20,4), text, uuid, date | + in, − out | 03b build may add kinds. A sales return's `value` is at selling price, not cost |
| `cdm.area_check.*`, `cdm.check_issue.*` | — | check results per run, link, area and code, with differences | issue codes may grow |
| `cdm.item_valuation(link, date)` (03b) | function → item_id, qty, unit_cost, value | the only average-cost valuation; any past date | the method, behind the same signature |
| Purge signal | foreign key | 04's per-link tables reference `app.mapping_state(link_id) on delete cascade`: `cdm.purge_link` deletes that row on revoke or unlink, so 04's rows go in the same transaction. Nothing else deletes it | no |
| `app.area_result.passed` / `app.area_status()` | boolean / function | the published answer; **gates must read `app.area_status()`**, never `area_result` alone | no |
| `app.mapping_state.published_run_id`, `published_at`, `mapped_as_of` | bigint, timestamptz ×2 | the signal that a mapping run succeeded, and the Tally time of the data | no |
| every cdm row: `source_system`, `source_record_id`, `ingested_at`, `source_updated_at`, `business_id`, `link_id` | — | provenance (§Source fields) | no |
