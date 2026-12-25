# Intent: CDM mapping (03): turn the Tally copy into business records, checked against Tally's own balances
Author: Claude (sdlc-planner) for Raja · Status: approved (Raja, 2026-12-24, decision card: "Approve, hide figures after 48 hours") · Date: 2026-12-24
Roadmap item: 03-cdm-mapping · Release: R1 · Moves product metric: Trust (principle 1). No figure (04–07) can be shown until records are checked.

## Problem
Advisor core holds a trusted copy of Nexa's Tally data in `src_tally` (02, live on dev since 23 Dec), but `cdm` is empty: nothing turns the copy into customers, bills, cash or stock, or checks them against Tally's balances. [Certain] A copy can equal the source and still be wrong, for example after a failed import (02 spec A3). Nexa on the dev replica, 24 Dec [Certain for Nexa only]:
- 838 vouchers (2 cancelled), 61 ledgers, 40 stock items; all vouchers balance.
- All 61 ledger closing balances equal opening + movement, but the feed recomputed them on 23 Dec with our check's formula: this proves the mapping, not real accuracy.
- Open bills equal the ledger balance for every bill-wise party. "Walk-in Customers" has no bills (₹1,61,117 owed); one supplier has ₹1,32,385 unnamed on account.
- Stock: 10 of 40 closing quantities match movements today, all 40 on 14 Dec; the feed stopped updating items after 15 Dec [Likely cause]. Filed value ₹99.95 lakh is quantity × opening rate although items say average cost; weighted average gives about ₹1.03 crore (3.5% apart; tolerance 0.5%).
- Tally quirks: quantities are always positive (direction only from the amount's sign, so zero-value movements are ambiguous); debits are negative; numbers arrive as text ("16 Nos").
- Nexa lacks many real-world cases (metric 7). Real companies (02's source check) have lines naming missing ledgers, about 9% of bill allocations unnamed, a credit period on about 6%. [Certain]

## Proposed outcome
After each trusted pull that changed something, a mapping run rebuilds the business's `cdm` records (parties, ledgers, items, vouchers, bills, cash and bank, stock movements), each with `source_system`, `source_record_id`, `ingested_at`, `source_updated_at`. It reconciles to Tally and publishes, all at once, one answer per business and area: **usable** or **"Being checked"**, offending records listed for support. Only visible change: Today's freshness line can say data checks passed or some figures are being checked (Designer words it).

## Recommendations (positions for Raja)
1. **Pass or fail per business and area:** sales, purchases, customer and supplier balances, bills, cash and bank, stock, and **other accounts** (expenses, income, capital; margin needs them). Any mismatch hides its whole area only. Strict on purpose: at the 23 Dec source check, 97–100% of closing balances matched in the real companies whose data was complete, so one bad ledger can still hide an area for a real business. Each mismatch is stored with its rupee difference, so any later tolerance is Raja's decision on evidence.
2. **Stronger than the PRD's month totals:** every ledger's closing balance must equal opening + mapped movements, exactly. Comparing `cdm` with the copy alone only tests our mapping. Stock: quantity exact per item, total value within 0.5%.
3. **When:** right after a trusted 5-minute pull, if the copy or the mapping version changed or the last mapping run failed. No separate schedule.
4. **Account types from Tally's reserved groups**, walking up custom groups. An unclassifiable ledger or voucher type, a line naming a missing ledger, or a zero-value stock movement is counted and fails its area, never guessed.
5. **Due date** = bill date + the bill's credit period, else the party's credit period, else unknown (never invented). The origin is recorded; unnamed on-account amounts get no due date.
6. **Age limit:** figures are hidden once the last Tally sync is over **48 hours** old (Raja, 2026-12-24. 24 h would hide Nexa's daily 9 PM feed after any late run), checked at read time, not only at mapping.
7. **Consent withdrawn:** the business's `cdm` rows are deleted in the same run that deletes its copy (02 left this to 03).
8. **No `party_link`/`item_link` until a second source.** Departs from architecture.md's L2 list; architect to confirm.

## What 04 needs from these records
Voucher lines classed by account type, including returns, tax and transfers between own accounts. Bills with original and open amount, due date and its origin, and dated settlements, so open bills can be worked out for any past date. On-account amounts kept apart from bills. Stock movements with signed quantity and value, plus Tally's own opening and closing figures. Check results per business, area and run. Exact names are fixed in the spec.

## Success metrics (measurable; each becomes an AC)
1. **Lag:** mapping finishes within 2 minutes of its trusted pull (p95, dev), so sync to checked records takes about 12 of the 20 minutes. [Uncertain number]
2. **Atomic publish:** a reader sees the previous or the new result in full, never a mix (concurrent-session test).
3. **Idempotent:** re-running on an unchanged copy changes no row.
4. **Isolation:** a run never touches another business's rows; `cdm` is readable only by members (RLS), never by `anon`, not exposed via the Data API.
5. **Provenance:** every `cdm` row has the four source fields (enforced).
6. **Planted errors caught:** per area, a planted mismatch (closing balance, bill, missing ledger, unclassifiable group, zero-value movement, stock quantity) fails that area with the record listed; other areas stay usable.
7. **Independent answers:** a small synthetic fixture company covering what Nexa lacks (delivery notes, orders, stock journals, contra, custom voucher types, party opening balances, optional vouchers, multi-unit items, orphan lines). The tester works out its balances, bills, due dates and stock values by hand and stores plain numbers, so tests never reuse the code's formulas.
8. **Nexa on dev:** every area usable except stock ("Being checked", 30 items listed) until decision C.
9. **Age and consent:** "Being checked" just past 48 hours (clock test); withdrawn consent leaves no `cdm` row.

## Open questions on real data (do not block Nexa)
(a) Are real closing balances refreshed when only vouchers change? Largely answered: 97–100% match for real companies apart from one whose syncs never succeeded (23 Dec source check). [Likely] Re-measure before the first real business; it does not block the spec. (b) One read-only check on the source, needed before a real business but not for Nexa: which key holds party opening bill details, and is it captured? It is not in 02's copied keys, so a business with opening dues cannot pass "bills" until added [Likely].

## Constraints
- Repo is public: no project refs, company ids or credentials; Nexa's synthetic figures only. [Certain]
- **Locks:** 02 holds the schema and architecture locks until its close-out; 03 needs both (cdm tables, `cdm_mapper` role, area status, link deferral). Drafting starts now; no migration before then. While 03 holds the schema lock, 04 cannot add migrations. [Certain]
- **Real accuracy stays unproven** until a real electronics business passes the shipped-figure gate; Nexa's balances are synthetic and partly circular. [Certain]

## Out of scope
Figures, metric definitions, gates G1–G4, the Data connection screen (04); changes to the Tally sync DB or portal functions; real companies; cross-source links; a mapping-review screen.

## Size
About 3 weeks, over the limit. [Uncertain] Split: **03a** = groups, ledgers, parties, vouchers, bills, cash and bank, reconciliation and area answers, age limit, consent delete, Today line (~2 weeks). **03b** = items, stock movements, valuation, stock area (~1 week).

## Decisions (Raja, 2026-12-24)
A: accepted, 48 hours. B: accepted, stock is built second as its own part. C: yes ("yes do feed fix as well", project chat); the sample-data thread does it. As asked:
A. Accept recommendations 1–8, especially 1, 2 and 6 (48 or 24 hours).
B. Split into 03a and 03b now? Recommended. Downside: the schema lock is held longer, delaying 04.
C. **Nexa feed fix (not in this repo):** the feed also updates stock items' closing quantity and value (at their stated average cost), Nexa rows only, on the live Tally sync DB. Until then stock stays "Being checked" and R1's exit gate cannot pass for Nexa stock. Downside: a live-database change.

## Roadmap proposal (for the orchestrator; main only)
If B is accepted: rows 03a (depends 02) and 03b (depends 03a); 04 depends on both.
