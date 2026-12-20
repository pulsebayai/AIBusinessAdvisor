# Product: AI Business Advisor
Owner: Raja · Mode: new · Status: approved · Updated: 2026-12-20
Source: PRD v2.0 (rev. 20 Dec 2026), kept in the project files, not in this public repo · UX reference: prototype v2 (actions)

## Vision
An advisor, not another dashboard: each morning an Indian trading SME owner sees whether the business is healthy, the 1–2 things to do today, what each is worth in rupees and why, and can act on them from the notification.

## Target users
- Primary: owners of Indian trading SMEs on TallyPrime. Launch sub-sectors: electronics, liquor, edible oil (distribution and retail). R1 serves electronics only.
- Secondary: the owner's accountant (invited, P1); sales staff (P1).

## Core problem
Owners already see numbers in Tally or their accounting dashboard. It does not say which change matters, what it is worth, or what to do today. Today they rely on gut feel and the accountant's month-end view, so overdue money, dead stock and margin slips are found weeks late. Pilot owners called the v1 "dashboard on a phone" concept boring.

## Product metrics (targets are proposals; calibrate in pilot)
1. **Trust:** "Figure looks wrong" dismissals / actions shown < 1% (PRD §14). Baseline: none yet.
2. **Habit:** daily action completion (done by due day / due) ≥ 40% by week 6 of the pilot. [Uncertain target]
3. **Health score credibility:** ≥ 70% of vital ratings marked "feels right" by pilot exit (PRD §15.5).

## Principles (settle trade-offs in this order)
1. **A wrong rupee is worse than no rupee.** Data-gated, reconciled to Tally, or not shown.
2. **Action first, rupees not percentages.** Home opens on what to do today; every action leads with a labelled ₹ estimate.
3. **Short beats complete; silence is a feature.** Max 3 advisor actions a week on Home; max 1–2 notifications a day; none on empty days.
4. **Deterministic rules decide; the LLM only explains.** No LLM-computed figures, no arbitrary SQL.
5. **Every number has a comparison and an "as of".** Own history first, sourced sector range second; freshness on every figure.

## Non-goals
Tally writeback, payments or holding money, GST filing, tax or legal advice, credit or fraud prediction, live bank integration, autonomous sending to customers, loan offers before P2. Not in R1: notifications, Impact, Ask AI, X1–X7, cash forecast, liquor and edible-oil benchmarks.
