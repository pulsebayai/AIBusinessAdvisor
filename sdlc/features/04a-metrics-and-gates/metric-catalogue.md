# Metric catalogue (draft for certification)
Status: draft v0.1, none certified · 2026-12-24 · Goes with [intent.md](intent.md)

These are the figures that the health score, action cards and dashboard need in R1. An accountant should be able to approve or correct each line. Input names are assumptions until step 03 settles them.

## Rules for every metric
- Cancelled, optional and deleted vouchers are excluded.
- Sales, purchases and margin exclude GST. Receivables, payables, debtor days and days to pay include GST, because bills do.
- "As of" is the date of the last Tally sync, in IST. Overdue days are counted to that date, not to today.
- A bill is overdue from the day after its due date.
- Comparison: same period last year, else the average of the previous 3 full months, else "not enough history".
- A part-month is compared with the same number of days, never with a full month.

## Definitions
| # | Metric | Definition | Gate | Used by |
|---|---|---|---|---|
| 1 | Net sales | Sales ledgers less sales returns | Sales reconcile | 05, 06, 07 |
| 2 | Net purchases | Purchase ledgers less purchase returns | Purchases reconcile | 06, 07 |
| 3 | Money received | Bank and cash inflows, excluding transfers between own accounts | Bank and cash reconcile | 05, 07 |
| 4 | Money paid | Bank and cash outflows, excluding the same transfers | Bank and cash reconcile | 05, 07 |
| 5 | Cash and bank balance | Closing balance of cash and bank ledgers. Never called "available cash" | Bank and cash reconcile | 07 |
| 6 | Receivables | Customer balances owed to the business. Customer advances shown separately | Balances reconcile | 05, 07 |
| 7 | Payables | Supplier balances owed. Payments not matched to a bill shown separately | Balances reconcile | 07 |
| 8 | Overdue receivables | Open customer bills past due, by customer | G1 | 05, 06 |
| 9 | Receivables ageing | Open bills by days past due: not due, 1–30, 31–60, 61–90, over 90 | G1 | 07 |
| 10 | Payables overdue | Open supplier bills past due | Supplier bills have due dates | 06, 07 |
| 11 | Payables due in 7 days | Open supplier bills due today to day 6, never added to #10 | Same as #10 | 06, 07 |
| 12 | Debtor days | Receivables ÷ sales including GST, last 90 days × 90 | Balances reconcile | 05, 06 |
| 13 | Average days to pay | ₹-weighted average of (a) amounts settled in the last 90 days, at actual days taken, and (b) overdue open bills, at their age today | G1 | 06 |
| 14 | Stock value | Closing quantity × average cost, updated after each purchase | G3 | 05, 07 |
| 15 | Cost of goods sold | Opening stock + net purchases + direct expenses (such as inward freight) − closing stock | G3 | #16, #17 |
| 16 | Gross profit and margin | Net sales − #15; margin = gross profit ÷ net sales. Calculated for the last 90 days (used for ratings) and for the month to date | G3 | 05, 06, 07 |
| 17 | Stock days | Stock value ÷ cost of goods sold, last 90 days × 90 | G3 | 05 |
| 18a | Stock older than 90 days | Stock assumed to be held from the latest purchases first; value bought more than 90 days ago (electronics). Many of these items may still be selling | G3 | 05, 06 |
| 18b | Stock not sold in 90 days | Value of items in stock with no sale in the last 90 days | G3 | 05, 06 |
| 19 | Customer concentration | Top 3 customers' share of net sales, last 90 days | Sales reconcile | 06 |
| 20 | Supplier concentration | Largest supplier's share of net purchases, last 90 days | Purchases reconcile | 06 |
| 21 | Expenses by ledger | Indirect expense ledgers by month | Balances reconcile | 06 |
| 22 | Possible duplicate entries | **Groups** of vouchers with the same party, type, date and amount | None | Data connection |

## First check on Nexa (books from 1 Apr 2026, to 23 Dec 2026)
Calculated once from raw entries on 24 Dec. These are not yet independently checked.

| Metric | Value |
|---|---|
| Net sales | ₹3.71Cr |
| Net purchases | ₹2.83Cr |
| Cash and bank | ₹49.8L |
| Receivables | ₹117.8L, of which ₹1.6L is not linked to bills |
| Overdue receivables | ₹43.1L |
| Payables | ₹87.6L, after ₹1.3L not matched to a bill |
| Payables overdue / due in 7 days | ₹47.1L / ₹5.8L |
| Debtor days | 62 |
| Average days to pay | 55 (41 if only paid bills count) |
| Stock value | ₹103.4L calculated; Tally's stored figure is ₹103.5L after the feed fix on 24 Dec (0.07% apart) |
| Stock older than 90 days | ₹26.4L across 18 items |
| Stock not sold in 90 days | ₹3.3L, 1 item |
| Gross margin | 9.3% |
| Largest supplier's share | 72% |

Stock is valued entry by entry. Before the feed fix, the same method gave ₹100.1L for 14 Dec against Tally's ₹100.0L, a 0.1% difference (limit 0.5%).

## Questions for the accountant
1. **#15:** should inward freight and other direct expenses count in cost of goods sold? Assumed yes.
2. **#16:** are supplier discounts received part of gross margin or other income? Assumed other income. Brand schemes make this material for electronics.
3. **#12:** should debtor days include cash sales? Assumed yes, to match published sector figures. Excluding them raises the result.
4. **#13:** is it right to leave out open bills that are not yet due? Assumed yes, because new bills would make slow payers look fast.
5. **#18:** Tally does not record which purchase remaining stock came from, and opening stock has no purchase date. Assumed at least as old as the start of the books.
6. **#14:** should average cost be updated after each purchase, or be one average for the whole period? On Nexa they differ by 0.07%, but the gap grows when purchase prices move.
7. **#19 and #20:** is 90 days the right period? The old portal used 30 days for customers and 90 for suppliers.
