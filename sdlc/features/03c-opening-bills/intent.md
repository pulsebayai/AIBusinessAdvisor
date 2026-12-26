# Intent: Opening bills (03c): show bill figures for businesses that carried balances forward
Author: Claude for Raja · Status: approved (Raja, 2026-12-25, decision card: "Approve, Claude does both") · Date: 2026-12-25
Roadmap item: 03c-opening-bills (new row, proposed) · Release: R1 · Moves product metric: Trust. R1's exit needs one real electronics business.

## This fix alone does not get a real business live
The source feed must also carry every ledger's closing balance, each party's credit period, and each stock item's opening stock and costing method. That is handled outside this repo. Without them the checks hide figures; they never show wrong ones. The closing balance check stays: it is our only independent proof that figures equal Tally's.

## Problem
Opening bills are unpaid invoices from before the books start. Our copy leaves them out, so check B2 hides **all** bill figures (overdue, due soon, days to pay) as soon as one bill-tracked party has an opening balance. The health score's cash and collections need those figures. [Certain] Most trading companies carry balances forward. [Likely; `sync_check.sql` counts them] The feed already carries opening bills. [Likely]

## Proposed outcome
1. **Copy** four details of each opening bill: number, date, credit period and amount. Nothing else is added.
2. **Map** each to a normal bill with its real date and due date, so it ages correctly and later receipts settle it.
3. **Replace check B2:** opening bills plus Tally's own on-account part must equal the opening balance exactly; if the bill details were never captured, bills stay hidden with a clear reason. The on-account part must come from Tally, never as "whatever is left over": that would make the check always pass and quietly move overdue money into "no due date". [Certain]
4. **Bill tracking switched on later:** older entries have no bill details, so check B4 hides every bill figure. [Certain] Treat such an entry as on account **only if it is dated before that party's first entry with bill details**. Partial details still fail. [Certain] Without the date limit, a later receipt whose details the sync lost would leave its paid bill looking unpaid while check B1 still passes, because the two errors cancel out. [Certain] That is a wrong overdue rupee.
5. **Speed fix:** in a local test, copying a company 20 times Nexa's size after smaller ones took 110 to 146 seconds, against dev's 120-second limit. The setting that fixed this in the mapping goes into the copy. [Certain]

## Users & systems affected
Owners with balances carried forward. Touches the copy's field list, the mapping and its checks, and the bill tables. No screen or metric formula changes. [Likely; step 4's calculations were read, not yet run]

## Success metrics
1. A test company with full, partial and no opening bills shows open and overdue amounts equal to hand-worked answers at two dates.
2. Every party's open bills plus on-account amount equals its Tally balance exactly.
3. A later entry with its bill details missing still hides bill figures.
4. Nexa's figures are unchanged, all seven areas usable.
5. On the first real company with opening balances, bill figures appear and match Tally's Bills Receivable and Payable reports.

## Constraints
- Needs both locks, now held by 05. **05's database change merges first.**
- Nexa has no opening balances, so only metric 5 is real proof.
- Public repo: made-up test data only.

## Out of scope
Parties without bill tracking (they already work). Guessed dates for on-account amounts. Any match looser than exact.

## Risks
- **Openings of the wrong year:** they can overlap older entries. The closing balance check catches this.
- **Tally's opening bill layout**, including whether it lists the on-account part, is known from public samples only. `sync_check.sql` settles it.
- **Closing balances read after the entries** can briefly disagree, hiding figures until the next sync.
- Many on-account amounts (no due date) may still leave collections or cash unrated.

## Size
About 2 days, tests first.

## Before the build
Raja runs `sync_check.sql` (project files) on the Tally sync project. It only reads and shows counts and field names, no names or amounts.

## Open questions
If Tally does not list the on-account part of an opening balance, should the left-over count as on account (shown as "no due date"), or should that party's bills stay hidden? I recommend hiding: a wrong rupee is worse than no rupee.
