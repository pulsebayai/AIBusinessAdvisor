# Spec: Tally replica (02)
Intent: ./intent.md (approved 2026-12-22) · Status: approved (Raja, 2026-12-22, decision card "Approve the spec", D1–D4 accepted) · Date: 2026-12-22 · Authors: architect (technical), designer (UX), tester (Test strategy); merged by the orchestrator
Needs: schema lock (free), architecture lock (held by 01b until its close-out PR). Exact SQL that is too long for this page is in `./design/` and is part of this spec. The architect ran the DDL, source script, dblink pull, hash parity and header states on a scratch PG 16; Supabase's own parts (pg_cron, Vault, the pooler) are unproven until the spike.

## Merge decisions (orchestrator, conflicts between the role drafts)
- **M-1 Status names** stay as 01a fixed them: `not_synced | fresh | stale | being_checked`.
- **M-2 No `source_stale` state** (architect's D3 dropped). When Tally itself has not synced for days, the status is `fresh` and the line shows the plain date. Reasons: the designer's rule that nothing nags or blames the owner, and an extra value would read as "being checked" (UX-AC-7). A "Tally hasn't synced for N days" hint belongs to 04.
- **M-3 The live Nexa copy on dev gets its own business**, "Nexa live sample" (not a fixture business), created by the admin script with Raja's dev login as owner. The 01a/01b fixture businesses keep no link on dev, so the nightly seed and the hosted e2e that expect "Not yet synced with Tally" are not disturbed. The stub script creates only the source DB and the local Vault secrets; each pgTAP file creates its own businesses, links and consents inside its rolled-back transaction, never in `fixtures/nexa/seed.sql`.
- **M-4 Session settings for hashing:** both sides set `TimeZone = 'UTC'`, `DateStyle = 'ISO, YMD'`, `IntervalStyle = 'postgres'` and `extra_float_digits = 1` before hashing (functions via `set` clauses, the remote by `set local` after `begin`), because the hash is taken over a row's text form.
- **M-5 The source script has no psql commands**, because Raja runs it in the Supabase SQL editor. Ids go in one placeholder.
- **M-6 Hosted lag check:** p95 is asserted only when the last 7 days hold ≥ 1 sample. With none (the Mac feed was off) the test is reported as skipped with that reason, not failed.

- **M-7 Corrections from the plan review (2026-12-22, wording only, no change to what Raja approved):** (1) apply order is M4, M5, M7, M6. (2) A REVOKE on a dblink function that `postgres` does not own **raises** `42501`, it does not only warn, so M4 would fail; the spike (G4) proves which case holds on dev before M4 is written. (3) Q3 aggregates the lines once per table and joins, instead of a subquery per voucher. (4) The dev-side spike is run by the orchestrator (`design/spike-dev.sql`), not by Raja. Where the text below differs, M-7 wins.

## Acceptance criteria (non-UX; gate ACs; "stub" = local source DB, see Job design §Test source)
- **AC-1 (M1 lag)** Given a linked, consented company whose source sync finishes at T, when the pull lands it, then `replica_company_run.lag_seconds` = landed − T, set only on the first trusted run that sees the new T. T = latest `sync_runs.finished_at` with status `success`, else `tally_companies.last_synced_at`, else the newest `synced_at` over masters and vouchers (stub cases for all three). On the stub (simulated sync, intent decision 3) `lag_seconds` equals landed − T exactly; ≤ 600 s then follows from the 5-min schedule. Hosted nightly: over 7 days, if ≥ 1 sample exists (Nexa's 21:00 IST feed), p95 ≤ 600 s; otherwise skipped with the reason (M-6).
- **AC-2 (M2 completeness)** After every pull, `recon` holds source and replica figures per company: masters by `master_type` (count, deleted), vouchers by `voucher_type` (count, Σamount, cancelled, optional, deleted), ledger and inventory lines by `voucher_type` (count, Σamount, Σquantity), all from one source snapshot. Status is `trusted` only if recon matches and every per-row hash matches. Given a mismatch (test-only trigger that alters a landed line), then status = `untrusted`, the run's writes roll back (the replica keeps the last trusted snapshot), and the header shows `being_checked`.
- **AC-3 (M3 changes)** One run reflects each of: amount edit, cancel, soft delete with `synced_at` unchanged, line rewrite with new line ids (same content = 0 writes; changed content = replaced), voucher hard delete (row and lines removed), master edit or delete, new voucher. Given the company row disappears from the source, then status = `disconnected`, `src_tally.company.source_missing_since` is set, the landed rows stay, and the header shows `being_checked`.
- **AC-4 (M4 isolation)** Stub company B is not on the reader allow-list, and C is allow-listed but has no consent. B is invisible to `aiba_tally_reader` (0 rows in all 6 tables), and with a link and consent it ends `disconnected` with 0 rows landed. C ends `no_consent` with `source_queries` = 0, and 0 rows land. `anon`/`authenticated`/`service_role` hold no privilege on any `src_tally` table or function. `authenticated` cannot read `app.source_consent` and reads `app.source_link`/`app.replica_state` only for its own businesses. Nightly exposure check unchanged.
- **AC-5 (M5 idempotent)** A second run with no source change makes 0 inserts, updates or deletes on the 6 `src_tally` data tables (`xmin` and `batch_id` unchanged; only run history and `replica_state` move) and is `trusted`.
- **AC-6 (M6 source load)** For an unchanged company: 3 data queries + begin + commit (`source_queries` ≤ 5), and `source_ms` (wall time, incl. network, an upper bound of source DB time) ≤ 500 ms on the stub at Nexa size. Hosted nightly: p95 over unchanged runs in 24 h ≤ 500 ms. [Uncertain number]
- **AC-7 (M7 header)** `today_header` keeps its exact signature and returns `as_of` = min `trusted_as_of` over active links (null if none) and `freshness_status`, in this order of precedence: `not_synced` (no active link, no state, never trusted and not in the next state, or no known Tally sync time) → `being_checked` (latest attempt `untrusted` or `disconnected`) → `stale` (last trusted pull > 20 min ago) → `fresh`, whatever the age of `as_of` (M-2). The 01a fixture (no link) still returns `NULL|not_synced` (03_today_header_test unchanged).
- **AC-8 (M8 data quality)** Every pull records `orphan_ledger_lines` = landed ledger lines of non-deleted vouchers whose `ledger_name` matches no non-deleted ledger master. The stub's known count is reproduced.
- **AC-9 consent** Given consent revoked, when the next `run_pull` or `maintain` runs, then no source query is issued for that business, all its `src_tally` rows are gone, `replica_state` is removed, `purged_at` is set (≤ 1 day, well inside 7), and the header is `not_synced`. History rows keep counts only. With no DSN configured, `maintain()` still purges.
- **AC-10 overlap** Given another session holds the run lock (test: a second session opened via dblink), `run_pull` returns `skipped` and records a `skipped` run.
- **AC-11 partial failure** Given company X fails (duplicate `line_no` in the stub, so the PK is violated) and Y is fine, then X is `failed` with its previous data intact, Y is `trusted`, and the run is `partial`.
- **AC-12 secrets** With a wrong-password DSN, `run_pull` does not raise, `error_sqlstate` = `08001` (or `28P01`), and no text column of `src_tally.*`/`app.replica_state` contains `password`, `host=` or `postgres://`. Hosted nightly: `cron.job_run_details.return_message` for our jobs matches none of these.
- **AC-13 inert by default** With no Vault secret `tally_source_dsn`, `run_pull()` returns `not_configured` and writes nothing (CI and fresh local DBs).
- **AC-14 shape** Every new function is `security definer`, `search_path=''`, and owned as specified, with EXECUTE only as granted below. `db lint` exits 0. After deploy, `check-drift.sh` on dev is empty.
- **AC-15 minimisation** The replica has no `narration`, `user_id`, `connection_id`, `last_error`, `cost_allocations` or `batch_allocations`. `data` keys ⊆ `src_tally.data_keys(kind)`. GSTIN is stored only as the 2-character `PARTYGSTIN_STATE`, and bill-allocation keys ⊆ the list. At the source the reader is denied `narration` and `user_id` (column grants).
- **AC-16 source script** Applied to the stub, `scripts/source/tally-reader.sql` gives a role that cannot write (`25006`; after `set transaction read write`, `42501`), sees only the allow-list, and can be re-run (the list is replaced). The `.down.sql` script leaves `pg_policies`/grants on the source tables exactly as before.
- **AC-17 perf** Stub at Nexa ×20: unchanged pull ≤ 5 s, first full load ≤ 60 s (local). The `today_header` gate (< 50 ms) still passes.
- **AC-18 hosted nightly** (`tests/hosted/replica.hosted.ts`, read-only, dev) checks: the 3 cron jobs exist and are active; the Nexa link is `trusted` with `last_trusted_at` < 20 min old; ≥ 90 % of the scheduled runs over min(24 h, time since the first run) are `ok`/`partial`; skipped with the reason while no live Nexa link exists; AC-1, AC-6 and AC-12 hosted parts. It names no company id.
- **AC-19 pruning** `maintain()` deletes runs > 30 days old and `src_tally.company` rows with no active link. The `aiba-cron-history-prune` job deletes `cron.job_run_details` > 7 days old.

## Functional requirements
- **FR-1 Pull.** pg_cron calls `src_tally.run_pull()` every 5 min. For each active, consented link it copies the company from the source in one REPEATABLE READ READ ONLY remote transaction, verifies the copy and records the run. FR-2 Isolation is enforced twice: the source role's policies (allow-list) and the job's link+consent join. FR-3 Consent: each business+source has its own consent record; revoke → no pull, purge at the next run. FR-4 Header freshness per AC-7. FR-5 Link: business ↔ source company by id (never by name). R1 allows one active link per business (partial unique index; dropping it allows more). A source company has at most one active link.

## Non-functional requirements
- **Security:** new tables have RLS on. API roles get nothing in `src_tally`. `service_role` gets no `src_tally` table grants: 01a's schema USAGE stays and is harmless, and `cdm_mapper` (03) will be the reader. The source DSN exists only in Vault (`tally_source_dsn`) and is read only through `src_tally.source_dsn()`. It is never logged or returned, and errors are stored as SQLSTATE only, never `sqlerrm` (libpq messages name the host and user). [Certain: caught PL/pgSQL errors are not logged.] Source access is read-only 3 ways: column-level SELECT grants, `default_transaction_read_only`, and an explicit read-only remote transaction.
- **Privacy (DPDP):** data minimisation per AC-15. No real ids/names in the repo, fixtures or logs. Hosted tests count rows and never print them.
- **Reliability:** idempotent. A company's failure is isolated (subtransaction). The replica always equals the last *trusted* snapshot. One run at a time (advisory lock). Freshness ≤ 20 min, else `stale`.
- **Performance:** AC-6, AC-17. The whole run is one local transaction (≈1 s at Nexa size [Likely]); readers are never blocked (MVCC).

## Data model changes
Forward-only. Each file has `supabase/rollbacks/<name>.down.sql` (apply in reverse order). Timestamps = build date, in this order. Every `create function` is followed by an explicit `revoke execute … from public, anon, authenticated, service_role` + grant (01a A1). Bodies follow Job design exactly; the builder adds no object, grant or policy beyond this section.

**M4 `…_replica_control.sql`** (tested on PG 16 as a non-superuser)
```sql
do $$ begin if not exists (select from pg_roles where rolname = 'replica_writer') then
  create role replica_writer nologin noinherit; end if; end $$;   -- cluster-wide: survives db reset
grant replica_writer to postgres;                                  -- lets postgres set owner (PG16+ SET option)
create extension if not exists dblink with schema extensions;
create extension if not exists pg_cron with schema pg_catalog;
do $$ declare f regprocedure; begin                                -- dblink must never be callable by API roles
  for f in select d.objid::regprocedure from pg_depend d where d.classid = 'pg_proc'::regclass and d.deptype = 'e'
             and d.refobjid = (select oid from pg_extension where extname = 'dblink') loop
    execute format('revoke execute on function %s from public, anon, authenticated, service_role', f); end loop; end $$;
grant usage on schema extensions, app, src_tally to replica_writer;
grant execute on function extensions.dblink_connect(text,text), extensions.dblink_exec(text,text), extensions.dblink(text,text),
  extensions.dblink_disconnect(text), extensions.dblink_get_connections() to replica_writer;
create type app.source_system as enum ('tally');
create type app.replica_status as enum ('trusted','untrusted','failed','disconnected');
create table app.source_link (id uuid primary key default gen_random_uuid(),
  business_id uuid not null references app.business(id) on delete cascade, source_system app.source_system not null,
  source_company_id uuid not null, sector app.sector not null,  -- sector of the books in this company (a later 2nd link may differ)
  linked_at timestamptz not null default now(), unlinked_at timestamptz, check (unlinked_at is null or unlinked_at >= linked_at));
create unique index source_link_company_active on app.source_link (source_system, source_company_id) where unlinked_at is null;
create unique index source_link_business_active_r1 on app.source_link (business_id, source_system) where unlinked_at is null;
create table app.source_consent (id uuid primary key default gen_random_uuid(),
  business_id uuid not null references app.business(id) on delete restrict,   -- consent evidence outlives casual deletes
  source_system app.source_system not null,
  consent_text_version text not null check (char_length(btrim(consent_text_version)) between 1 and 40),
  granted_at timestamptz not null default now(), granted_by uuid references auth.users(id) on delete set null,
  revoked_at timestamptz, revoked_by uuid references auth.users(id) on delete set null, purged_at timestamptz,
  check (revoked_at is null or revoked_at >= granted_at), check (purged_at is null or revoked_at is not null));
create unique index source_consent_one_open on app.source_consent (business_id, source_system) where revoked_at is null;
create table app.replica_state (link_id uuid primary key references app.source_link(id) on delete cascade,
  business_id uuid not null references app.business(id) on delete cascade, last_run_id bigint not null,
  last_attempt_at timestamptz not null, last_status app.replica_status not null, source_last_sync_at timestamptz,
  last_trusted_at timestamptz, trusted_as_of timestamptz);
create index replica_state_business_id_idx on app.replica_state (business_id);
alter table app.source_link enable row level security; alter table app.source_consent enable row level security;
alter table app.replica_state enable row level security;
grant all on app.source_link, app.source_consent, app.replica_state to service_role;
grant select on app.source_link, app.replica_state to authenticated;
grant select on app.source_link, app.source_consent to replica_writer;
grant update (purged_at) on app.source_consent to replica_writer;
grant select, insert, update, delete on app.replica_state to replica_writer;
create policy source_link_select_member on app.source_link for select to authenticated using (app.is_member(business_id));
create policy replica_state_select_member on app.replica_state for select to authenticated using (app.is_member(business_id));
create policy replica_writer_read on app.source_link for select to replica_writer using (true);
create policy replica_writer_read on app.source_consent for select to replica_writer using (true);
create policy replica_writer_purge on app.source_consent for update to replica_writer using (revoked_at is not null) with check (revoked_at is not null);
create policy replica_writer_all on app.replica_state for all to replica_writer using (true) with check (true);
```
Down: drop the policies and the 3 tables, then the 2 types; `revoke usage on schema extensions, app, src_tally from replica_writer; drop extension if exists dblink; drop extension if exists pg_cron; revoke replica_writer from postgres; drop role if exists replica_writer;`

**M5 `…_src_tally_tables.sql`.** Exact DDL: `design/m5-src_tally_tables.sql`. Summary: `replica_run` (identity id, trigger ∈ cron|manual|test, started_at, finished_at, status ∈ running|ok|partial|failed|skipped, error_sqlstate `^[0-9A-Z]{5}$`); `replica_company_run` (PK run_id+link_id, FK run → cascade, link_id/business_id/source_company_id without FK so history outlives links, status ∈ trusted|untrusted|failed|disconnected|no_consent|purged, error_sqlstate, source_snapshot_at, source_last_sync_at, source_sync_running, masters_upserted/deleted, vouchers_upserted/deleted, recon jsonb, recon_ok, hashes_ok, orphan_ledger_lines, source_queries, source_ms, lag_seconds, finished_at; index (source_company_id, finished_at desc)). Data tables, every row with `batch_id bigint not null` (= replica_run.id that last wrote it) + `ingested_at`:
`company` (PK source_company_id; name, tally_guid, books_from, last_master_alter_id, last_voucher_alter_id, last_synced_at, last_status, needs_full_resync, source_created_at, source_updated_at, source_missing_since).
`master` (PK source_company_id+guid, FK company cascade; source_id, master_type not null, name, parent, alter_id, is_deleted not null, data jsonb not null, synced_at).
`voucher` (PK source_company_id+guid, FK company cascade; source_id, voucher_type, voucher_number, date, party_ledger, amount numeric(20,4), alter_id, is_cancelled/is_optional/is_deleted not null, data jsonb not null, synced_at).
`voucher_ledger_line` (PK source_company_id+voucher_guid+line_no, FK → voucher cascade; ledger_name, amount numeric(20,4), is_debit, bill_allocations jsonb).
`voucher_inventory_line` (same key; stock_item, quantity numeric, unit, rate numeric, amount numeric, godown).
`sync_run` (PK source_id; source_company_id FK cascade; trigger, status, started_at, finished_at; index (source_company_id, finished_at desc)).
Lines are keyed by voucher **guid**, not the source line id, which changes on every sync. For each table: `enable row level security`, `create policy replica_writer_all … for all to replica_writer using (true) with check (true)`, `grant select, insert, update, delete … to replica_writer` (identity insert needs no sequence grant; tested). Down: `drop table` all 8 (children first).

**M6 `…_replica_job.sql`**: functions (signatures fixed), all `security definer set search_path = ''`:
| Function | Owner | EXECUTE to |
|---|---|---|
| `src_tally.source_dsn(p_name text) returns text` stable, `select decrypted_secret from vault.decrypted_secrets where name = p_name and p_name like 'tally\_%'` (so the job role can read no other secret) | postgres | replica_writer |
| `src_tally.data_keys(p_kind text) returns text[]` immutable (lists below) | replica_writer | replica_writer |
| `src_tally.source_sql(p_kind text, p_company uuid, p_guids text[] default null) returns text` immutable; kinds `company`, `master_hashes`, `voucher_hashes`, `masters`, `vouchers`, `ledger_lines`, `inventory_lines` | replica_writer | replica_writer |
| `src_tally.local_hashes(p_company uuid) returns table(kind text, guid text, h text)` stable | replica_writer | replica_writer |
| `src_tally.pull_company(p_run_id bigint, p_link_id uuid, p_dsn text) returns text` | replica_writer | replica_writer |
| `src_tally.purge(p_run_id bigint) returns int` | replica_writer | replica_writer, postgres |
| `src_tally.run_pull(p_trigger text default 'cron', p_secret_name text default 'tally_source_dsn') returns text` | replica_writer | postgres |
| `src_tally.maintain() returns void` | replica_writer | postgres |
Ownership: `grant create on schema src_tally to replica_writer; alter function … owner to replica_writer; revoke create on schema src_tally from replica_writer;` (owning needs CREATE only at ALTER time; tested). Errors raised while DECLARE initialises a block are not caught by that block's handler (seen in the prototype), so initialise inside the body.
Cron (in the migration; inert until the secret exists, AC-13): `select cron.schedule('aiba-tally-replica-pull','*/5 * * * *',$$select src_tally.run_pull()$$); select cron.schedule('aiba-tally-replica-maintain','17 20 * * *',$$select src_tally.maintain()$$); select cron.schedule('aiba-cron-history-prune','27 20 * * *',$$delete from cron.job_run_details where end_time < now() - interval '7 days'$$);`
Down: `select cron.unschedule(j) from unnest(array['aiba-tally-replica-pull','aiba-tally-replica-maintain','aiba-cron-history-prune']) j where exists (select from cron.job where jobname = j);` then drop the 8 functions.

**M7 `…_today_header_freshness.sql`**: `create or replace function metrics.today_header` with the same signature, so grants are kept (tested). The body left-joins a lateral aggregate over `app.source_link l join app.replica_state s on s.link_id = l.id where l.business_id = b.id and l.unlinked_at is null`, giving `as_of = min(s.trusted_as_of)` and the AC-7 status: `count(s.link_id)=0` or (all `last_trusted_at` null and none untrusted/disconnected) → `not_synced`; `bool_or(last_status in ('untrusted','disconnected'))` → `being_checked`; `min(last_trusted_at) < now() - interval '20 minutes'` → `stale`; else `fresh`. Exact body: `design/m7-today_header_freshness.sql`. Down: the 01a M3 body.

**Data key allow-list** (`data_keys`; values are copied raw, strings or `{"#text":…}`, and 03 normalises them): ledger `PARENT, OPENINGBALANCE, CLOSINGBALANCE, ISBILLWISEON, BILLCREDITPERIOD, PARTYGSTIN→PARTYGSTIN_STATE` (first 2 characters only); group `PARENT, ISDEEMEDPOSITIVE, AFFECTSSTOCK, @RESERVEDNAME`; stock_item `PARENT, BASEUNITS, OPENINGBALANCE, OPENINGRATE, OPENINGVALUE, CLOSINGBALANCE, CLOSINGVALUE, HSNDETAILS.LIST, GSTDETAILS.LIST, COSTINGMETHOD, VALUATIONMETHOD`; voucher_type `PARENT, NUMBERINGSTYLE`; other masters `PARENT`; voucher `BASEVOUCHERTYPE`; bill allocation `NAME, AMOUNT, BILLDATE, BILLTYPE, BILLCREDITPERIOD` (names taken from the Nexa generator, which copied the synced shape [Likely]; the spike confirms them). Filtering runs **in the source query**, so excluded keys never cross the wire. A non-array `bill_allocations` object is wrapped in an array.

## Source-side script (run by Raja on the Tally sync DB; files `scripts/source/tally-reader.sql` + `.down.sql`, exact text in `design/`)
Raja replaces the id placeholder, runs it in the Supabase SQL editor, then sets the password in a separate unsaved query (never in a file, chat or repo; it may appear in that project's own Postgres logs [Likely], which only its admins can read). The script runs in one transaction with `set local lock_timeout = '5s'` (CREATE POLICY briefly locks the table; run it at a quiet hour). It creates role `aiba_tally_reader` (login, noinherit, nobypassrls, connection limit 3) if missing, with `default_transaction_read_only=on`, `statement_timeout=30s` and `idle_in_transaction_session_timeout=60s`. It grants USAGE on `public` and column SELECT on these columns: companies (id, name, tally_guid, books_from, last_*_alter_id, last_synced_at, last_status, created_at, updated_at, needs_full_resync); masters (id, company_id, master_type, guid, name, parent, alter_id, is_deleted, data, synced_at); vouchers (the typed columns except user_id and narration, plus data); ledger entries (id, voucher_id, line_no, ledger_name, amount, is_debit, bill_allocations); inventory entries (id, voucher_id, line_no, stock_item, quantity, unit, rate, amount, godown); sync_runs (id, company_id, trigger, status, started_at, finished_at). It (re)creates `aiba_reader_allow` SELECT policies `to aiba_tally_reader`: `id = any(<ids>)` on companies, `company_id = any(<ids>)` on masters, vouchers and sync_runs, and `exists (voucher v where v.id = voucher_id and v.company_id = any(<ids>))` on the line tables (their `company_id` may be null on old rows [Uncertain]). It only adds: existing policies, grants and data are untouched, and `authenticator` is not granted the role, so the Data API cannot switch to it. Down: terminate the role's sessions, drop the 6 policies, revoke, drop role. Re-run = new allow-list. **Raja also checks** (read-only, in the runbook) that no `security definer` function in `public` is EXECUTE-able by PUBLIC and writes. If one is, a stolen reader credential could call it (read-only mode guards, but a session can turn it off).

## Job design
**Transport options** (all are pulls from advisor core; the source is never changed beyond the role):
| | postgres_fdw | **dblink + Vault DSN (chosen)** | Edge Function |
|---|---|---|---|
| Snapshot | REPEATABLE READ per local txn [Certain] | explicit `begin … repeatable read read only` [Certain, tested] | own client transaction |
| Credentials | server host + user-mapping password in the catalog; the server DDL needs the host (repo or out-of-band object) | DSN in Vault only; nothing persistent outside it | Edge secret, plus a secret key for pg_cron→pg_net, shown decrypted in `net.http_request_queue` |
| Minimisation | jsonb key filter likely not pushed down → whole `data` crosses the wire [Likely] | arbitrary SQL runs at the source; the filter happens there | the same as dblink |
| Drift / deploy | foreign objects out of band; risk of drift and leaks | none (extension + functions in migrations) | new functions-deploy pipeline in deploy-dev |
| Limits | none | none | 2 s CPU, 150 s wall; two DB hops; apply over RPC |
**Choice: dblink.** It is the only option with no persistent credential object, source-side filtering, and everything inside migrations and pgTAP. Non-superuser dblink requires password authentication [Certain], which the role has anyway. Errors are caught and only the SQLSTATE is kept.
**Change detection: full hash compare every run** (not a watermark). Q1 company (typed columns, `now()` snapshot time, derived `source_last_sync_at`, `bool_or(status='running')`, `sync_runs` of the last 30 days as a jsonb array). Q2 master `(guid, master_type, is_deleted, md5(projection))`. Q3 voucher `(guid, voucher_type, amount, flags, ledger n/Σ, inventory n/Σamount/Σqty, md5(voucher projection ‖ '|L' ‖ ordered ledger-line rows ‖ '|I' ‖ ordered inventory rows))`. The projections apply the key filter at the source. `local_hashes` computes the same expression from the replica, and parity is tested. The diff compares source hashes with **recomputed local hashes**, so a damaged local row heals by itself. Changed rows are fetched by guid list (Q4–Q7) in the same remote transaction, and missing guids are deleted locally. Why not a watermark: it would miss soft deletes if `synced_at` is not bumped (unknown) and hard-deleted vouchers, and it needs clock trust. At ≤ 1.2k vouchers / 5k lines a full hash pass costs tens of ms [Likely]. The recon (AC-2) comes from the per-row figures of Q2/Q3 (same snapshot), so it needs no extra query.
**pull_company(run, link, dsn)**, all inside one BEGIN…EXCEPTION block: connect as `aiba_src` → remote begin → Q1 (no row ⇒ rollback remote, set `source_missing_since`, state `disconnected`, return) → Q2, Q3 into temp tables → Q4–Q7 for the diff → remote commit, disconnect, record `source_ms`/`source_queries` → apply (upsert company, clear `source_missing_since`; upsert/delete `sync_run`, masters; per changed voucher: delete lines, upsert voucher, insert lines; delete vouchers missing at the source; written rows get `batch_id = run`) → verify (hash sets equal, recon equal, orphan count) → if not trusted, save recon in variables and `raise` a private SQLSTATE so the block rolls back the writes → upsert `replica_state` (on trusted: `last_trusted_at = clock_timestamp()`, `trusted_as_of = source_last_sync_at`, `lag_seconds` if the source time advanced) → insert `replica_company_run`. Handler: disconnect if `aiba_src` is open, record `failed`/`untrusted` + SQLSTATE, and keep `last_trusted_at`.
**run_pull**: (1) DSN via `source_dsn(p_secret_name)`; null ⇒ return `not_configured` with no writes. (2) `pg_try_advisory_xact_lock(hashtextextended('aiba.src_tally.run_pull',0))` fails ⇒ insert a `skipped` run and return. (3) Insert a `running` run, call `purge(run)`, loop over active links in id order: no open consent ⇒ `no_consent` row, else `pull_company`. (4) Run status: `ok`/`partial`/`failed`. It never re-raises; an outer handler records `failed` + SQLSTATE. One local transaction per run; use `clock_timestamp()` for every recorded time.
**purge(run)**: for consent rows with `revoked_at` set and `purged_at` null, delete `src_tally.company` for that business's links (cascade), delete their `replica_state`, write `purged` rows, set `purged_at`. **maintain()**: `purge`; delete `src_tally.company` rows with no active link; delete `replica_run` > 30 days (cascade).
**Hard-deleted company**: `disconnected`. Data is kept and never silently emptied; it is purged only by unlink or revoke. **Source sync running**: recorded (`source_sync_running`); trust is unaffected, since we mirror the snapshot, and 03 decides.
**Test source (CI/local):** `scripts/db/source-stub.mjs` (builder) runs after `db reset` in `test:db` and the ci.yml db job. It refuses any URL that `classifyPgUrl` does not call `local`. It (re)creates database `tally_source_stub` in the local cluster from `fixtures/source/tally-sync-schema.sql` (tester: source DDL, auth.uid stub, RLS policies as in production; synthetic only) and applies **the real** `scripts/source/tally-reader.sql`, replacing the placeholder with the fixture company ids, and a fixed local test password. It stores Vault secrets `tally_source_dsn_ci` (reader) and `tally_source_admin_dsn_ci` (stub admin, for tests to mutate the source via `dblink_exec`), plus `tally_advisor_dsn_ci` (a second session on the local advisor DB, for AC-10). The DSN host is the container's own address (`inet_server_addr()`): loopback is `trust` in the Supabase image, and dblink needs password authentication [Likely; spike step 0]. pgTAP calls `run_pull('test','tally_source_dsn_ci')`. Each file resets the stub at the start (remote writes commit independently). On hosted dev (`app.test_target='hosted'`) the behaviour tests skip, and structure and privilege tests run. pg_cron is inert in CI (AC-13).
**Spike (first build step, before M5/M6):** (0) Locally: stub + dblink as a non-superuser over the container IP. (1) Raja runs `tally-reader.sql` on the source with the Nexa id and sets the password. (2) Raja stores the Vault secret on dev (dashboard; never in chat, repo or CI). Try the session pooler first (`aiba_tally_reader.<ref>`, IPv4) [Likely], then the direct host (IPv6). (3) Raja runs, in a dashboard transaction that ends in `rollback`: create dblink, connect, read-only repeatable-read begin, counts, line_no uniqueness per voucher, bill-allocation key names, Q2/Q3 timing. Also answer intent questions (a)–(c). He reports yes/no + numbers only. **Fallback** if dev cannot reach the source: an Edge Function `tally-pull` (pg_cron + pg_net, every 5 min) runs Q1–Q7 with the same `source_sql` text and calls `src_tally.apply_company(p_run_id, p_link_id, p_payload jsonb)`. The apply/verify code is then factored out of `pull_company` and unchanged. It costs the pg_net secret exposure and a functions deploy step; it needs a spec amendment.

## API / interfaces
`metrics.today_header(uuid)`: same signature and grants (no `database.types.ts` drift); `as_of` and `freshness_status` are now real (AC-7). `packages/shared` `FreshnessStatus` is unchanged (M-1). Old builds: `freshnessLine()` returns `undefined` for anything but `not_synced`, so they show no freshness line, never a wrong claim [Certain, labels.ts]. No new RPCs. Consent and link are written by `service_role`/admin SQL in 02 (`scripts/admin/link-tally-company.sql`, placeholders for owner email, source company id and consent text version; creates the "Nexa live sample" business (M-3), membership, link and consent; run by Raja in the dev SQL editor); 04 adds the owner RPCs.

## UX flows & screens
Scope: no new screen, no figures, no consent screen. Only the Today header freshness line (Row 3 of `AppHeader`) changes. The body copy changes once data has arrived. Flow, focus target (A4), loading, E6, E7 and No business stay as in 01a.

**Status names.** 01a fixed the domain `not_synced | fresh | stale | being_checked` (01a spec M3, `FreshnessStatus` in `packages/shared/src/today.ts`, pgTAP and Jest). Keep it. No rename, so no type or test churn.

**What `as_of` means (note for the architect).** `as_of` is when Tally last synced the data we hold: `sync_runs.finished_at`, or the newest `synced_at` where no run exists (Nexa). It is not the time of our pull. The owner thinks in Tally time ("Tally synced …").

### Freshness line: one line per state
| `freshness_status` | `as_of` | Visible text | Icon · colour token | Screen-reader name |
|---|---|---|---|---|
| `not_synced` | null | S6 "Not yet synced with Tally" (unchanged) | ○ · `muted` | "Data status: Not yet synced with Tally" |
| `fresh` | set | F1 "Tally synced {when}" | ✓ · `greenInk` | "Data status: Tally synced {whenSpoken}" |
| `stale` | set | F2 "Tally synced {when} · Update delayed on our side" | ◷ · `amber` | "Data status: Tally synced {whenSpoken}. Update delayed on our side." |
| `being_checked` | any (never shown) | F3 "Tally data being checked" | ◷ · `amber` | "Data status: Tally data being checked" |
| any status, last successful load ≥ 10 min ago, checked at each failed refetch (client) | last known | F4 "Tally synced {when} · Couldn't refresh" (if the last known status was `fresh` or `stale`; otherwise show the last line unchanged) | ◷ · `amber` | "Data status: Tally synced {whenSpoken}. Couldn't refresh." |
| unknown value; `fresh`/`stale` with null `as_of` | — | F3 | ◷ · `amber` | as F3 |

- **An old date is not stale.** Tally may sync once a day (Nexa at 9 PM), or the Tally PC may be off for a weekend. Then the status is `fresh` with an old `as_of`, and F1 shows the plain date ("Tally synced Sun 20 Dec, 9:00 PM"). The date says it all. There is no "Is your PC on?" nudge and no warning colour, because nothing here blames the owner. `stale` is only for when our copy is late, and F2 says "on our side". A "Tally hasn't synced for N days" hint belongs in 04's Data connection screen.
- **`being_checked` never shows a time.** That copy failed its match with the source, or the company disappeared from it, so no claim is made (architecture: "Being checked", never as fact).
- **No "· data checks passed"** in 02. ui-reference's `synced` example adds it, but reconciliation to Tally arrives in 03. Proposed ui-reference edit: example F1 without that suffix until 03 ships.

### `{when}` format (one pure function, proposed shared)
- Always Asia/Kolkata (UTC+05:30, fixed offset, no DST), whatever the device time zone. 12-hour clock with uppercase AM/PM and a no-break space before it ("8:42 AM", "12:05 AM", "12:00 PM"). Don't rely on `Intl` `en-IN` output, which gives "am" and differs between Hermes and web.
- Day label from IST calendar dates, comparing `as_of` with the device's now: same day → "today, 8:42 AM"; previous day → "yesterday, 9:00 PM"; any other date in the same IST year → "Sun 20 Dec, 9:00 PM"; another year → "20 Dec 2025, 9:00 PM". An `as_of` in the future (device clock behind) shows the absolute date, never "tomorrow".
- `{whenSpoken}` uses full words: "today, 8:42 AM", "Sunday 20 December, 9:00 PM". The "·" becomes ". " in spoken text.

### Body (empty state)
S7's body "Once your Tally data is connected and checked, …" stays true for `not_synced`. Next to "Tally synced today" it reads like "not connected" when the data is connected, so it contradicts the header. For `fresh`, `stale` and `being_checked`, keep the S7 title and use **S7b**: "Your Tally data is coming in. We show a figure only after it matches Tally. Then you'll see your business health and the 1–2 things to do today." S7b has no ₹, no figures, and no new digits beyond S7's "1–2".

### Refresh behaviour
- First load: unchanged (01a: brand-only header, then "Loading your business", E6 with Try again, E7).
- While Today is open and the app is in the foreground, refetch `today_header` silently every 5 min (the pull cadence). On return to the foreground, refetch if the last load is > 1 min old. A silent refetch shows no spinner and no skeleton, and never moves focus.
- A silent refetch that fails (offline, timeout, 5xx) keeps the header as it is. Once the last successful load is ≥ 10 min old (two missed polls), apply F4. It never drops to E6, because a flaky network must not blank a working screen. The next success clears F4. A refetch that returns 0 rows or a missing business goes to E7, as in 01a.
- The day label is recomputed on every render and refetch, so "today" turns into "yesterday" within 5 min of IST midnight.
- No animation when the line changes (no fade, no colour transition), so reduced motion needs nothing extra.

### Width, text size, roles
At 360 dp and 200 % font the line wraps under its icon (icon top-aligned, as now). It is never truncated or ellipsised. "9:00 PM" never splits (no-break space). F2/F4 may take 3 lines at 200 %, and the header still scrolls with the content. Accountant and sales_staff see the same line. Loading, E6 and E7 show no freshness line (01a). The line is not interactive in 02 (it becomes tappable in 04): it is not a Tab stop and has no button role.

### Component changes (shared; affect parallel work)
1. `ui/FreshnessLine`: add state `checking` (◷, `amber`), add an optional `spokenText` prop (accessible name = "Data status: " + `spokenText ?? text`), and add a polite live region that announces **only when `state` changes**, never on a time-only change. `stale` keeps ◷ amber, and the words carry the difference. Existing callers are unaffected.
2. New pure `formatAsOf(asOf, now)` → `{ text, spoken }`, proposed in `packages/shared` (04–07 reuse it for every "as of"). Today's `labels.freshnessLine(status, asOf, now, lastLoadOk)` maps state to props. This is feature code, not shared.
3. `useTodayHeader`: silent refetch plus last-success time. `copy.ts`: F1–F4 and S7b.
4. Old builds on the dev channel: 01a's `freshnessLine` returns no line for anything but `not_synced`, so they show no claim. That is safe and needs no change.

### UX acceptance criteria
- UX-AC-1 Given `not_synced`, `as_of` null, When Today loads, Then the line shows ○ and "Not yet synced with Tally" and the body shows S7.
- UX-AC-2 Given `fresh`, `as_of` 2026-12-22T03:12:00Z and device now on the same IST day, When Today loads, Then the line shows ✓ "Tally synced today, 8:42 AM" and the body shows S7b.
- UX-AC-3 Given `fresh`, `as_of` 15:30Z on the previous IST day, Then the text is "Tally synced yesterday, 9:00 PM". Given 2026-12-20T15:30Z with now 2026-12-22, Then "Tally synced Sun 20 Dec, 9:00 PM". Given a date in 2025, Then "20 Dec 2025, 9:00 PM". Given `as_of` 1 h ahead of the device clock on the next IST day, Then the absolute date.
- UX-AC-4 Given the device time zone is UTC or America/New_York, When `as_of` = 2026-12-21T18:35Z, Then the text shows "today, 12:05 AM" (IST date 22 Dec, with now on 22 Dec IST).
- UX-AC-5 Given `stale` with `as_of` set, Then the line shows ◷ and "Tally synced {when} · Update delayed on our side", and no text names or instructs the owner.
- UX-AC-6 Given `being_checked` with any `as_of`, Then the line shows ◷ "Tally data being checked" and contains no digit.
- UX-AC-7 Given an unknown `freshness_status` (e.g. "paused"), or `fresh`/`stale` with null `as_of`, Then the line shows F3 and the app does not crash.
- UX-AC-8 Given Today is open on `fresh`, When the network drops and 10 min pass, Then the line shows "Tally synced {when} · Couldn't refresh" with ◷, the body and header stay, and E6 does not appear. When the network returns and a refetch succeeds, Then F1 is back.
- UX-AC-9 Given Today is open, When 5 min pass, Then `today_header` is called again with no visible loading text and no focus change. When the app returns to the foreground after > 1 min, Then it is called once.
- UX-AC-10 Given `fresh` shown at 23:58 IST "today", When the 00:03 IST refetch runs, Then it reads "yesterday".
- UX-AC-11 (a11y, name) Given TalkBack/VoiceOver, When focus reaches the line, Then it reads "Data status: Tally synced today, 8:42 AM", or for a weekday date "Data status: Tally synced Sunday 20 December, 9:00 PM". The icon is not read, and the role is not button.
- UX-AC-12 (a11y, live region) Given a screen reader on Today, When the status changes from `fresh` to `stale` or `being_checked` on a refetch, Then the new line is announced politely once. When only the time changes, Then nothing is announced.
- UX-AC-13 (a11y, keyboard) Given the web export, When I Tab through Today, Then the order is unchanged from 01a (☰ → body controls) and the freshness line is never a Tab stop.
- UX-AC-14 (a11y, not colour alone) Given every state F1–F4 and S6, Then each has an icon and words. `greenInk`, `amber` and `muted` on `surface` each measure ≥ 4.5:1, and axe shows 0 serious/critical violations on Today in `fresh`, `stale` and `being_checked`.
- UX-AC-15 (360 dp, 200 %) Given 360 dp width and font scale 200 %, When F2 or F4 shows, Then the text wraps fully with no truncation or horizontal scroll, "9:00 PM" stays on one line, and the header scrolls with the content.
- UX-AC-16 (reduced motion) Given OS reduce-motion on or off, When the state changes, Then the line swaps with no animation.

## Existing code affected
New: 4 migrations + 4 rollbacks; `scripts/source/tally-reader{,.down}.sql`; `scripts/db/source-stub.mjs`; `scripts/admin/link-tally-company.sql`. Changed: `package.json` `test:db` (stub step between reset and lint); `ci.yml` db job (inherits via `test:db`); `packages/shared` (new `formatAsOf`), `FreshnessLine`, `labels.ts`, `useTodayHeader`, `TodayScreen`, `copy.ts` (UX section). Tester: `fixtures/source/*`, `supabase/tests/05_replica_*.sql`, `tests/hosted/replica.hosted.ts`, a Nexa ×20 stub scaler in `fixtures/perf/`. No change: deploy-dev.yml (db push applies cron too), regression.yml (test:hosted picks up the new file), the gate, `refs.json` (the source ref stays unknown, so it fails closed).

## Backward compatibility
Additive only: new tables, functions and jobs. `today_header` keeps its signature, and the 01a fixture still yields `not_synced`. Deploy is inert until Raja stores the secret. Rollback = the down files; the source down script removes the role.

## Proposed architecture changes (flag for architecture.md; 01b holds the lock)
1. External integrations: "Replication: pg_cron every 5 min runs `src_tally.run_pull()`, pulling via dblink with a DSN held in Vault; no webhook or 15-min fallback" (replaces the current line). 2. Auth: `replica_writer` (nologin, owns the src_tally job functions); source-side `aiba_tally_reader` (column grants + allow-list policies, script under `scripts/source/`). 3. Core entities: `app.source_link`, `app.source_consent`, `app.replica_state` (tenancy-adjacent, unexposed); `src_tally` holds a minimised mirror + run history. 4. Rule: the replica only ever holds a trusted snapshot; trust and freshness live in `app.replica_state`. 5. Test-path note: local source stub DB for pgTAP.

## Risks
- Dev may not reach the source (IPv6, or a pooler custom role) [Uncertain]. Mitigation: spike first, Edge fallback.
- dblink functions may be owned by `supabase_admin` on hosted, so the M4 revoke/grant only warns and `replica_writer` cannot call them [Uncertain]. The spike checks it; fallback: functions owned by postgres.
- Source policy creation locks live tables briefly; a bad allow-list hides Nexa (shows as `disconnected`, safe).
- `line_no` not unique per voucher → PK failure, company `failed` (safe); the spike checks it.
- Data-key names unverified on real connector data; a missing key = re-copy (cheap).
- `CLOSINGBALANCE` may be absent or stale in the source (intent question (a), check still open). 02 copies whatever is there; 03 decides.
- Nexa's daily feed is the only real lag sample on dev; connector behaviour (batched commits mid-sync) is unseen until prod.
- The stolen-credential scenario on the source (see Source-side script).

## Test strategy
Tester, 2026-12-22. Levels: pgTAP (local ephemeral DB + source stub), Jest + RNTL (mocked client, fake timers), Playwright on the web export (`page.route` fulfils `today_header` per state, `page.clock` for polls and IST midnight), hosted Jest (nightly, dev, read-only), manual. Red = the named assertion fails for the stated reason; a syntax, config or missing-tool error is not a red.

| AC | Level · file (new unless noted) | Fails first (expected red) |
|---|---|---|
| AC-1 | pgTAP `supabase/tests/05_replica_pull_test.sql`; hosted `tests/hosted/replica.hosted.ts` | `has_function('src_tally','run_pull')`; then `lag_seconds` for each T source (sync_runs / last_synced_at / newest synced_at), T = clock − 120 s ⇒ lag in [120, 180]; null on a 2nd run with the same T |
| AC-2 | pgTAP `05_replica_pull_test` | `recon` per company × master_type / voucher_type equals source figures read via the admin DSN; a test trigger damaging a landed line ⇒ `untrusted`, rows = previous trusted snapshot, header `being_checked` |
| AC-3 | pgTAP `05_replica_pull_test` | one stub mutation + one run per case (8 cases, incl. same-content line rewrite = 0 writes); company deleted at the stub ⇒ `disconnected`, `source_missing_since` set, rows kept, header `being_checked` |
| AC-4 | pgTAP `05_replica_isolation_test.sql`; e2e `e2e/api/exposure.spec.ts` + nightly exposure (existing, unchanged) | reader sees 0 rows of B in 6 tables; B linked ⇒ `disconnected`, 0 rows; C ⇒ `no_consent`, `source_queries` 0; exact empty privs for anon/authenticated/service_role on every `src_tally` object; RLS on link/state (own vs other business); `source_consent` 42501 |
| AC-5 | pgTAP `05_replica_pull_test` | 2nd run: `xmin` + `batch_id` of every data row unchanged, `pg_stat_xact_user_tables` ins/upd/del deltas 0 on the 6 data tables, `trusted` |
| AC-6 | pgTAP `05_replica_perf_test.sql`; hosted `replica.hosted.ts` | `source_queries` = 5, `source_ms` ≤ 500 (median of 5 unchanged runs, Nexa size); hosted p95 24 h ≤ 500 |
| AC-7 | pgTAP `05_replica_header_test.sql`; `03_today_header_test.sql` (existing, unchanged) | one case per precedence step via `replica_state` rows (incl. 2 links, min `as_of`, 20-min edge); 01a fixture `NULL\|not_synced` stays green |
| AC-8 | pgTAP `05_replica_pull_test` | `orphan_ledger_lines` = the stub's known 3 (a deleted voucher's line and a deleted master's name handled) |
| AC-9 | pgTAP `05_replica_consent_test.sql` | revoke ⇒ next `run_pull`: `purged` row, 0 rows, state gone, `purged_at`, header `not_synced`; same via `maintain()` with no DSN |
| AC-10 | pgTAP `05_replica_control_test.sql` | a dblink self-session holds the advisory lock ⇒ `skipped` returned and recorded |
| AC-11 | pgTAP `05_replica_pull_test` | X trusted, then duplicate `line_no` ⇒ X `failed`, old data intact; Y `trusted`; run `partial` |
| AC-12 | pgTAP `05_replica_control_test`; hosted `replica.hosted.ts` | bad-password secret (created in the test transaction) ⇒ no raise, SQLSTATE 08001/28P01, regex scan of every text/jsonb column; hosted `return_message` scan |
| AC-13 | pgTAP `05_replica_control_test` | `run_pull()` ⇒ `not_configured`, 0 rows in `replica_run` and data tables |
| AC-14 | pgTAP `05_replica_control_test`; `test:db` db lint; nightly `check-drift.sh` (existing) | per function: definer, `search_path=""`, owner, exact EXECUTE list (8); 3 cron jobs with exact command text |
| AC-15 | pgTAP `05_replica_pull_test` + `05_replica_isolation_test` | `hasnt_column` × 6; `data` keys ⊆ `data_keys`; only `PARTYGSTIN_STATE` (2 chars); reader `select narration` ⇒ 42501 |
| AC-16 | pgTAP `05_replica_isolation_test` | reader insert ⇒ 25006, after `set transaction read write` ⇒ 42501; re-run replaces the list; down ⇒ `pg_policies` + grants equal the pre-script snapshot |
| AC-17 | pgTAP `05_replica_perf_test` + `fixtures/perf/source-scale.sql` | ×20 stub: first load ≤ 60 s, unchanged ≤ 5 s; `today_header` < 50 ms with a link + state present |
| AC-18 | hosted `replica.hosted.ts` | cron jobs active, Nexa link `trusted` < 20 min, run ratio; counts only, no ids printed |
| AC-19 | pgTAP `05_replica_consent_test` | runs 31 d old deleted (29 d kept), unlinked company rows deleted; prune command run on synthetic `job_run_details` rows |
| UX-1, 5, 6, 7 | Jest `apps/mobile/src/features/today/labels.test.ts`, `TodayFreshness.test.tsx`; e2e `e2e/today-freshness.spec.ts` | F1–F3 missing (01a `freshnessLine` returns no line); S7b missing; F3 has no digit; "paused" and fresh+null ⇒ F3, no crash |
| UX-2, 3, 4, 10 | Jest `packages/shared/src/formatAsOf.test.ts` (fixed `now`; `process.env.TZ` = UTC, America/New_York, Asia/Kolkata); e2e `today-freshness.spec.ts` (`page.clock`) | `formatAsOf` not exported; then each exact string incl. no-break space, future ⇒ absolute date, "today" → "yesterday" after IST midnight |
| UX-8, 9 | Jest `apps/mobile/src/features/today/TodayRefresh.test.tsx` (fake timers, AppState mock); e2e `today-freshness.spec.ts` (`page.route` abort) | no refetch at 5 min; F4 at the failed poll ≥ 10 min, no E6, F1 back after success; one call on foreground > 1 min, none ≤ 1 min |
| UX-11, 12 | Jest `apps/mobile/src/ui/FreshnessLine.test.tsx`; manual TalkBack (Android phone), VoiceOver (01c) | name "Data status: …" from `spokenText`, no button role, not focusable, icon hidden; polite live region announces on state change, not on time-only change |
| UX-13, 14, 15, 16 | e2e `e2e/a11y-freshness.spec.ts`; Jest `apps/mobile/src/ui/tokens.test.ts` | Tab order unchanged, line never focused; contrast ≥ 4.5:1; axe 0 serious in fresh/stale/being_checked; 360 px + 200 %: F2/F4 wrap, "9:00 PM" one line box; reduce and no-preference: 0 running animations across a state change |

**Source stub.** Tester files: `fixtures/source/tally-sync-schema.sql` (source tables, `auth.uid()` stub, owner RLS as in production, no data) and `fixtures/source/stub-data.sql`: synthetic companies A (Nexa-shaped computer/IT retail: groups, ledgers, stock items, Sales/Purchase/Receipt/Payment/Journal vouchers with GST and inventory lines, bill allocations, 3 orphan lines, one cancelled, optional and soft-deleted voucher, `sync_runs` rows), B, C, X, Y; format-invalid placeholder GSTINs and `.test` contacts inside excluded keys, so leakage is visible. It defines `stub_admin.reset()` (truncate + reload, idempotent). The builder's `source-stub.mjs` loads both, applies the real reader script for A, C, X, Y (B left out) and stores the Vault secrets. Every 05 file calls `stub_admin.reset()` through `tally_source_admin_dsn_ci` first and last; remote writes commit outside the test transaction, and ci.yml re-runs each file for JUnit, so no file relies on another's leftovers. Businesses, links and consents are inserted inside each file's rolled-back transaction, never by the stub script, so files 00–04 see the 01a fixture unchanged. dblink and `source_dsn` are called under `set local role replica_writer` (M4 removes PUBLIC EXECUTE on dblink); `run_pull`/`maintain` run as postgres. On hosted (`app.test_target='hosted'`): structure and privilege checks only; never `run_pull`, `source_dsn` or the stub.

**Where tests run.** PR CI: the new Jest files, pgTAP 05_* in the db job (via `test:db`), the new Playwright specs in the e2e shards. Nightly on dev: the full suite (05 behaviour skips), `replica.hosted.ts` (AC-1/6/12/18 hosted parts), existing exposure and drift checks. Manual (release checklist): screen-reader name and announcement (UX-11/12) on a real device; the header on an Android phone against "Nexa live sample"; AC-16 on the live source = Raja's spike steps 1–3, reported as yes/no + numbers.

**Prod smoke.** No new smoke test. Existing smoke (anon RPC denied, `src_*` not exposed, app opens) covers 02. `replica.hosted.ts` needs the DB URL, which prod never holds: dev only. The freshness e2e specs need a sign-in, so they are not smoke.

**Existing tests (none weakened; none edited by this strategy).**
- Must stay green unchanged: `03_today_header_test`, `04_perf_test`, `TodayScreen.test.tsx`, `today.test.ts`, `e2e/today.spec.ts`, `e2e/a11y.spec.ts` (no fixture state ⇒ `not_synced`; polling adds only `today_header` calls; a failed first load or Try again still goes to E6/E7). A red there is a builder bug.
- `02_rls_isolation_test` ("every `app` table has RLS", "no write policy for API roles") now also covers the 3 new tables; it passes as specified.
- `04_perf_test` and `tests/hosted/perf/today_header_p95.sql` never reach the new lateral join (no state rows). Proposal: an additive block in `fixtures/perf/scale.sql` (link + state per scaled business). It changes an existing fixture's data, so it needs Raja's OK.
- `tests/governance/workflows.test.ts` AC-5 scans `scripts/**`: new scripts must not contain "db reset" without `--local` on the same line, "supabase link" or "config push". `no-foreign-refs` allows only synthetic refs in the stub files.

**PR CI time [Uncertain until measured].** db job: stub build ~10 s, behaviour files ~40–60 s, ×20 perf ~60–90 s, all doubled by the JUnit re-run ⇒ +3–5 min. Jest +~10 s; e2e +~40 s across shards. The jobs run in parallel, so wall time holds while db stays off the critical path. If the 10-run median passes 10 min, move AC-17 into its own parallel job (builder change); never drop it.

## Decisions for Raja (approving this spec accepts them)
- **D1 What we don't copy.** Voucher narration (free text, may hold personal details), cost and batch allocations, and the full GSTIN (only its 2-digit state code; a proprietor's GSTIN contains their PAN). Downside: "see the Tally entries" can't show narration, and matching parties by GSTIN waits for the GST feature in R3, which then needs a re-copy and its own consent wording.
- **D2 Consent withdrawn = copy deleted at the next run** (minutes, a day at worst; the intent allows up to 7 days). Downside: a mistaken withdrawal means a full re-copy.
- **D3 "Update delayed on our side"** appears when our last good copy is over 20 minutes old. An old Tally sync alone shows only its date.
- **D4 One addition to an existing test fixture** (`fixtures/perf/scale.sql`): give the scaled test businesses a link and sync state, so the existing speed test also covers the new header lookup. No existing check is changed or loosened.

## Out of scope
As in intent.md. Also: the "Tally hasn't synced for N days" hint and tapping the freshness line (04); deleting derived `cdm` rows on revoke (03).
