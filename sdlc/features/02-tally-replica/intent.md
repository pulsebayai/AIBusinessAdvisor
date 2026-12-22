# Intent: Tally replica (02): copy Tally sync data into `src_tally`, checked and consented
Author: Claude (sdlc-planner) for Raja · Status: approved (Raja, 2026-12-22, decision card: "Approve, Nexa sample company only") · Date: 2026-12-22
Roadmap item: 02-tally-replica · Release: R1 · Moves product metric: Trust (principle 1). Nothing can be reconciled to Tally (03) or shown (04–07) until advisor core holds a faithful, fresh copy of the source.

## Problem
Advisor core has no Tally data. `src_tally` exists but is empty, and Today says "Not yet synced with Tally" because `metrics.today_header` returns `as_of` null. [Certain] The source is the Tally sync DB, a separate Supabase project shared with a live portal and real companies. [Certain] No staging copy is known. [Likely] Evidence below comes from a read-only schema report dated 2026-12-15, which includes the source of the DB's sync functions. The connector itself was not inspected.
- Vouchers are upserted on (company_id, guid). Their ledger and inventory lines are deleted and reinserted with new ids on every sync, so a voucher and its lines must be copied together. [Certain] Deletes are soft (`is_deleted`); whether that bumps `synced_at` is unknown, so a watermark alone may miss deletions. [Uncertain] Removing a connector can hard-delete its companies and all their rows. [Certain]
- Existing RLS uses `auth.uid()`, so a plain read-only role sees nothing without its own SELECT policies. [Certain]
- A Tally company is not a business: some are registered twice under two logins, some split by financial year. [Certain]
- `data` jsonb holds hundreds of keys per record, possibly bank, tax and payroll details. [Certain]
- 972 of 15.5k ledger lines name a ledger missing from the masters. [Certain] 03 must handle it; 02 measures and reports it.
- Nexa was loaded by direct inserts and gets a daily feed at 21:00 IST. It has no connector, no `sync_runs` row and an empty `last_synced_at`. [Certain] So Nexa alone cannot prove "landed within X minutes of a sync".

## Proposed outcome
A scheduled job in advisor core reads allow-listed, consented Tally companies from the source through a read-only role and lands them in `src_tally`, with sync batch ids. After each run it checks the copy against the source and records whether the replica is trusted. Today's header shows the real "Tally synced <time>", or a stale state. No figures are shown.

## Users & systems affected
Owners see only the header change. Raja runs a one-time, reviewed change on the Tally sync DB (role + policies). Advisor-core-dev gets new tables, a job and a stored source credential. 01b's `deploy-dev.yml`, nightly `regression.yml`, `db-guard`/`pg-url` classifier and `src_*` exposure check are reused. [Certain] The connector and the portal are not changed.

## Recommendations (for Raja's decision below)
1. **Transport: a pull every 5 minutes from advisor core**, not event/webhook plus a 15-min fallback (roadmap wording). There is no trigger or webhook on the live operational DB, and one path replaces two. Up to 5 min of the 20-min budget is used. [Likely]
2. **Access: a read-only source role** whose SELECT policies are limited to allow-listed company ids. Raja runs the reviewed script, which ships with a rollback script. Rejected: superuser connection string or service key, because both can write and both see every company.
3. **Dev source: Nexa only**, enforced by the role's policies in the source DB, not only by our code. Real companies wait for prod (architecture: real data only in prod). The connector test company is not used (decision 3), so lag is proven on dev only against a simulated sync.
4. **Data minimisation:** copy the typed columns plus an allow-list of `data` keys, chosen with 03's mapping needs. Exclude contact, bank, PAN and payroll keys. Adding a key later needs a re-copy, which is cheap at this size. [Likely]
5. **Consent:** 02 stores the per-source consent record (PRD §10A.4) and enforces it. Without active consent, nothing is copied. A revoke stops copying at the next run and deletes the landing copy within 7 days. The owner-facing consent screen ships with 04's Data connection screen and is required before any real business. Its wording needs legal review. Nexa gets a seeded consent record.

## Success metrics (measurable; each becomes an AC)
1. **Lag:** p95 from source sync finish (`sync_runs.finished_at`, or the newest `synced_at` where no run exists) to landed in `src_tally` is ≤ 10 min. This leaves about 10 min of the 20-min target for 03/04. Before prod it is asserted against a simulated sync (decision 3).
2. **Completeness:** after every run, row counts and amount totals per company, table and voucher type match the source exactly, read from one consistent source snapshot. Any mismatch marks the replica not trusted.
3. **Changes:** source edits, cancellations, soft deletes and line rewrites appear in the replica within one run (tests per case). A company that disappears from the source is marked disconnected and its figures untrusted; it is never silently emptied or left looking current.
4. **Isolation:** a non-allow-listed or non-consented company never lands (test). `anon` and `authenticated` cannot read `src_tally` (pgTAP + nightly exposure check).
5. **Idempotent:** re-running a batch changes nothing.
6. **Source load:** a pull of an unchanged company uses ≤ 500 ms of source DB time and ≤ 5 queries. [Uncertain number; calibrate on the first runs]
7. **Header:** Today shows the real Tally sync time. It shows stale if the last good pull is older than 20 min or the replica is not trusted (Designer words it; the threshold is a proposal).
8. **Data quality:** the orphan-ledger-line count per company is recorded each run.

## Must be answered before the spec (read-only check on the source, ~1 hour)
(a) Does the connector capture each ledger's Tally closing balance, and is it refreshed when only vouchers change? (b) Does a soft delete bump `synced_at`? (c) What is the real sync frequency and failure rate per company, from `sync_runs`? **If closing balances are missing or stale, 03's "cdm vs Tally closing balance" reconciliation is blocked on a connector change outside this repo.** Finding that out now costs an hour and could save 03 weeks. [Likely worth it]

## Constraints
- Repo is public: no source project ref, company names, ids or credentials in the repo. The source credential lives only in a secret store. [Certain]
- No write access to the Tally sync DB from any dev session or CI. Raja's one-time role script is the only change there. [Certain]
- Needs the **schema lock** (free) and the **architecture lock** (held by 01b until its close-out PR). Drafting can proceed; architecture.md edits (transport, source role, consent table) wait for the lock. [Certain]

## Out of scope
cdm mapping and reconciliation to Tally balances (03); figures, data gates, the consent screen (04); connector changes; staging/prod provisioning (01c); retiring `portal_*` functions; other sources.

## Assumptions (defaults, not questions)
R1 links one Tally company per business, but the link table allows more. The link is by source company id, never by name, because of the duplicates. The only visible app change is the header.

## Size
About 2 weeks, at the limit. [Uncertain] The riskiest parts are the source role (untestable before Raja runs it, no staging copy) and the consistent-snapshot compare. Split if it overruns: **02a** = source role, consent record, masters + vouchers pull for Nexa, count/amount checks, isolation tests. **02b** = header freshness, lag proof on a simulated sync, the nightly lag check, revoke-and-delete.

## Decisions (Raja, 2026-12-22)
All five recommendations accepted. Decision 3: **Nexa only**; the connector test company is not used, so before prod the lag target is proven against a simulated sync. The questions as asked:
1. **5-min pull instead of event + 15-min fallback?** Recommended. Downside: up to 5 min of extra delay, idle polling, and a roadmap/PRD wording change.
2. **Read-only role with allow-listed SELECT policies, created by you on the live Tally sync DB?** Recommended. Downside: a change on a production DB with no staging copy (mitigated by a reviewed script that only adds, plus rollback).
3. **Dev reads Nexa only; is the connector test company synthetic and may it be added?** Recommended yes if it is synthetic. Downside without it: before prod, the ≤ 10-min lag is proven only against a simulated sync.
4. **Allow-listed `data` keys instead of the whole blob?** Recommended. Downside: a key 03 needs later means a re-copy and a spec change.
5. **Consent record + enforcement in 02, screen in 04, legal review before any real business?** Recommended. Downside: no real business can be connected until 04 ships and legal review is done.

## Roadmap proposal (for the orchestrator; roadmap.md is edited on main only)
- 02 row wording: "scheduled 5-min pull" replaces "event + 15-min fallback", if decision 1 is accepted.
- 02 takes the schema lock now and the architecture lock after 01b closes.
- Note on 03: depends on the closing-balance answer above.
