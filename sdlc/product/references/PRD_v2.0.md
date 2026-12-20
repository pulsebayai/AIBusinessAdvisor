# AI Business Advisor: Product Requirements Document v2.0

**An advisor, not another dashboard.** Owner-first business intelligence for Indian trading SMEs.

| Field | Value |
|---|---|
| Status | Draft for product, design and engineering review |
| Version | 2.0, revision 19 Dec 2026 (Raja's decisions on C1 and C6 recorded; §10A multi-source architecture added, with 3-layer Supabase design; 20 Dec 2026: §6.3 seven expansion features added to scope) (supersedes v1.0 of 2 Nov 2026 where stated; everything not changed here carries over from v1.0) |
| Date | 19 Dec 2026 |
| Segment | Indian trading SMEs. Launch sub-sectors: electronics, liquor and edible oil, each as distribution and retail |
| Primary user | Business owner |
| Secondary users | Accountant (invited); sales staff (P1, new) |
| Source system | TallyPrime, read-only |
| Platform | Mobile-first, Android and iOS |
| Companion files | `ai_business_advisor_prototype_v2_actions.html` (clickable prototype), `benchmarks/sector_benchmarks_v1.md` (sourced sector ranges) |

---

## 0. Read this first: what changed, and the decisions still open

### 0.1 Why v2

Pilot feedback from SME owners on the v1 concept was blunt: "We already see this in our accounting dashboard, and it is boring." v1's home screen (four headline metrics, a trend chart, advisories below) shows owners what their accounting system already shows them.

v2 changes the core promise from **"understand your business"** to **"know the 1–2 things to do today, what each is worth in rupees, and why."**

### 0.2 The main tension, stated plainly

**[Certain] v2's most useful features are the ones v1.0 deliberately deferred for data-quality reasons:** collections and overdue amounts, a forward cash view, stock ageing, and margin explanations by product. v1.0 deferred them because a wrong rupee figure destroys owner trust.

v2 does not drop that caution. It replaces "deferred" with **"data-gated"**: each feature has a data check (section 8.6). It is switched on per business only when that check passes, and the app says plainly when it is off and why. A business with poor bill-wise data still gets the v1 behaviour for collections.

### 0.3 Conflicts with v1.0 (not silently dropped)

| # | v1.0 said | v2.0 does | Resolution proposed | Decision owner |
|---|---|---|---|---|
| C1 | Never show a composite business health score unless transparent, tested and validated with pilot owners (v1 §7.2) | Shows a health score (0–100) at the top of Home | **Decided (Raja, 19 Dec 2026):** the health score is mandatory and on for every pilot business; the pilot is where it is validated. Safeguards: the method is fully shown in-app (4 vitals × 25 points); every vital has a drill-down that justifies its rating with own history and the sector benchmark range, source and confidence (FR-124); owners rate each vital "feels right / too harsh / too soft" (FR-125) to calibrate thresholds | Decided |
| C2 | Cash-flow forecast is a non-goal; Cash screen must not show "cash available", "runway" or a projected balance (v1 §3.2, §7.6) | 13-week cash forecast with what-if sliders and a "cash dips in week N" warning | Data-gated: needs a confirmed opening bank/cash balance and bill-wise due dates (gate G2). If the gate fails, the Cash tab falls back to v1's "Recorded money movement" view | Product + accounting reviewer |
| C3 | Bill-wise overdue and collection ageing are out of scope (v1 §5.2) | Collections cards with overdue rupees by customer | Data-gated (gate G1: ≥90% of sales bills carry due date and allocations). The 15 Dec sample-org audit showed bill-wise figures computing correctly, but also found that "average days to pay" ignored open bills. That must be fixed first | Engineering + accounting reviewer |
| C4 | Advanced inventory ageing is a non-goal (v1 §3.2) | Aged and dead stock cards; stock days vital | Data-gated (gate G3). Shown at "medium confidence" when movements are partial | Product |
| C5 | Product margin analysis is a non-goal (v1 §3.2) | "Why?" splits a margin change into price, mix and volume | Data-gated (gate G4: item cost available for ≥80% of sales). Otherwise "Why?" shows only party-level contribution, as in v1 | Product + accounting reviewer |
| C6 | Home shows 4 headline metrics (sales, purchases, receipts, payments) plus the top 3 advisories (v1 §7.2) | Home shows health score, today's actions and the day strip. The four metrics move to a Classic dashboard opened from the ☰ menu | Accepted. The classic view remains one tap away | **Decided (Raja, 19 Dec 2026): accepted** |
| C7 | WhatsApp is a post-MVP, controlled follow-on (v1 §1.2, R-11) | WhatsApp is an optional fallback (re-engagement after 3 days, alerts over ₹5L), off by default, with no figures or names in the message | Compatible. It stays P1 behind consent, provider and template approval | Product + legal |
| C8 | Advisories carry evidence; rupee estimates are not specified | Every action shows an estimated ₹ impact | Allowed only as a labelled estimate with a defined formula (§8.4). Principle unchanged: separate fact, estimate and recommendation | Product |
| C9 | No sector benchmarks | Sector benchmark range inside cards | New. Ranges only, with source, year and confidence. Liquor benchmarks are tied to a state. Where no reliable source exists, the card says so (§8.5) | Product |
| C10 | Ask AI must decline "How much is overdue?" and "Can I afford a purchase?" (v1 §9.3) | Ask AI answers cash and collections questions | Only when gates G1 and G2 pass; otherwise v1 behaviour (explain the missing data) | Product |
| C11 | Task due date is optional (v1 §7.7) | Every advisor-generated action has a due day this week, with dated follow-ups | Due day is required for advisor actions and optional for user-created tasks | Product |
| C12 | "No actions that commit the business" (v1 §3.2) | Buttons such as "Send WhatsApp reminders" to customers | The app drafts the message; the owner reviews and sends it from their own WhatsApp. Nothing is sent to a third party automatically in MVP | Product + legal |
| C13 | Impact claims not covered | Impact tab: "₹X recovered" | Count only outcomes observed later in Tally that are linked to an action the owner took in the app (§8.7). No credit for things that would have happened anyway | Product |
| C14 | Six advisory rules (v1 §8.2) | Six more rules, with sector-specific ones | v1 rules are kept; new rules ADV-07 to ADV-13 (§8.2) are each data-gated | Product + accounting reviewer |

### 0.4 What carries over from v1 unchanged

Read-only Tally connector, consent, pairing, sync observability, idempotent ingestion, canonical data model, source traceability, ledger mapping review, comparison rules, AI guardrails (deterministic rules decide; the LLM only explains; no arbitrary SQL), tenant isolation, audit log, NFRs, and the v1 advisory lifecycle. Sections 10–13 of v1.0 remain the engineering baseline, with the additions in §10 below.

### 0.5 Features from the v1 prototype carried into the v2 prototype

| v1 prototype feature | Where it lives in v2 |
|---|---|
| Business Pulse (sales, purchases, receipts, payments, trend) | ☰ → Classic dashboard |
| Insights feed with Needs attention / Watch / Positive and filters | ☰ → All insights (today's actions at the top, watch items, good news) |
| Advisory evidence | "Why?" on every card, plus "See the Tally entries behind this" |
| Ask AI with suggested questions | Ask AI tab. Answers use v1's format: finding, evidence, why it may matter, action, limits, confidence |
| Action Centre (assignee, due date, status) | Assign on every card (Me, Accountant, Sales staff), ☰ → All tasks |
| Dismiss with reason (v1 FR-015) | "Not useful?" on every card: Already handled, Figure looks wrong, Not relevant |
| Tally sync status and settings | "Tally synced 8:42 AM" in the header, ☰ → Data connection & team, with per-feature data checks |
| Accountant invitation | ☰ → Data connection & team |
| Customer and supplier profiles | Not yet in the v2 prototype; retained as P1 (§5) |
| Period selector on Home | Not in v2 Home; the Classic dashboard keeps a period selector (P1) |

---

## 1. Executive summary

AI Business Advisor connects to TallyPrime through a local, read-only connector and turns accounting data into a short daily list of actions. Each action has a rupee impact, a plain explanation of what drove it, a comparison, and the entries behind it.

### 1.1 MVP promise

> Each morning the owner sees whether the business is healthy, the 1–2 things to do today and what each is worth, and can act on them from the notification itself.

### 1.2 MVP in one view

| Area | v2 commitment |
|---|---|
| Home | Business health (score + 4 vitals), today's actions, day strip for the week |
| Actions | Up to 3 advisor actions a week ranked by ₹ impact, each due on a specific day, with dated follow-ups |
| Explanation | "Why?" driver breakdown by customer, product, or price vs volume, plus source entries |
| Comparison | Own history first (same month last year, normal level), sector range second |
| Cash | 13-week forecast with what-ifs (gated); otherwise recorded money movement |
| Notifications | In-app/push, max 1–2 a day, buttons work from the notification; WhatsApp optional fallback (P1) |
| Impact | Scorecard of rupees recovered and costs avoided, with strict attribution |
| Classic view | Accounting-style dashboard from the ☰ menu |
| AI | Grounded explanations and bounded Ask AI |
| Team | Owner, accountant; sales staff (P1) |

---

## 2. Problem and jobs to be done

### 2.1 Problem

Owners already have a dashboard in Tally or their accounting app. It shows numbers but does not say which change matters, what it is worth, or what to do today. v1 risked rebuilding that dashboard on a phone.

### 2.2 Jobs to be done (v2)

| When… | Help me… | Product outcome |
|---|---|---|
| I start the day | know the 1–2 things worth my time today | Today list ranked by ₹, with due days |
| I see a number move | understand the cause | "Why?" by customer, product, price vs volume |
| I worry about money | see trouble weeks ahead | 13-week cash forecast and what-ifs |
| I look at a figure | know if it is good or bad | Own history plus a sourced sector range |
| I delegate | track who does what by when | Assignment, due day, follow-ups |
| I wonder if this app is worth paying for | see what it earned me | Impact scorecard |
| I want the old view | see the standard numbers | Classic dashboard |

---

## 3. Goals, non-goals, principles

### 3.1 Goals

- A daily, short, ranked action list with a rupee impact for each item.
- An explanation of the cause for every material movement.
- A comparison for every key number.
- A forward cash view where the data supports it.
- Measurable proof of value (impact scorecard).
- Everything in v1.0 §3.1 that is not replaced.

### 3.2 Non-goals (v2)

Unchanged from v1.0, except where moved to data-gated scope in §0.3 (cash forecast, bill-wise collections, stock ageing, product margin mix). Still out of scope: Tally writeback, payments, GST filing, tax or legal advice, credit or fraud prediction, bank integration, and autonomous sending to customers.

### 3.3 Principles (v2 additions in bold)

| Principle | Requirement |
|---|---|
| **Action first** | Home opens on what to do today, not on charts. Charts appear when the owner taps "Why?" |
| **Rupees, not percentages** | Every action leads with an estimated ₹ impact, labelled as an estimate |
| **Short beats complete** | At most 3 advisor actions a week on Home. Everything else goes to All insights |
| **Every number has a comparison** | Own history first, sector range second, "no reliable benchmark" stated when true |
| **Silence is a feature** | No notification on a day with nothing worth money. Cap 1–2 a day |
| **Data-gated, not guessed** | A feature turns on only when its data check passes; otherwise the app says why it is off |
| Evidence before explanation | Unchanged from v1 |
| Read-only source | Unchanged from v1 |
| Transparent uncertainty | Unchanged; confidence and data completeness are shown separately on each card |

---

## 4. Users and permissions

| Capability | Owner | Accountant | Sales staff (P1, new) |
|---|---|---|---|
| View health, actions, insights | Yes | If granted | No |
| View evidence and entries | Yes | If granted | No |
| Ask AI | Yes | If granted | No |
| Assign actions | Yes | Within granted scope | No |
| Update assigned tasks | Yes | Yes | Only own tasks |
| Invite or remove users | Yes | No | No |
| Notification and WhatsApp settings | Yes | Own only | Own only |
| Manage Tally connection | Yes | Assist | No |

All permission checks remain server-side (v1 rule).

---

## 5. Scope and release boundaries

### 5.1 Scope with priority and data gate

| Capability | Priority | Data gate (§8.6) |
|---|---|---|
| v1 platform: onboarding, consent, connector, sync, canonical data, mapping | P0 | – |
| Action feed with ₹ impact, due day, follow-ups | P0 | per rule |
| "Why?" driver breakdown, party level | P0 | – |
| "Why?" price / mix / volume | P0 if gate passes | G4 |
| Source entries behind each card | P0 | – |
| Business health score + vitals, with drill-down | P0, mandatory and on for all pilot businesses | G1–G3 per vital |
| Collections cards and vital | P0 if gate passes | G1 |
| Stock cards and vital | P0 if gate passes | G3 |
| 13-week cash forecast + what-ifs | P1 (pilot) | G2 |
| Sector benchmark ranges | P0 for electronics; P1 for liquor (needs state) and edible oil | – |
| In-app/push notifications, cap, action buttons, snooze | P0 | – |
| Impact scorecard | P0 | – |
| Classic dashboard (v1 Business Pulse) | P0 | – |
| All insights, All tasks | P0 | – |
| Assign, dismiss with reason | P0 | – |
| Ask AI (bounded) | P0 | cash/collections questions need G1/G2 |
| Accountant invitation | P1 | – |
| WhatsApp fallback | P1 | consent + provider |
| Sales staff role | P1 | – |
| Customer and supplier profiles | P1 | – |
| Daily WhatsApp/notification digest in Hindi and other languages | P2 | – |
| Peer benchmarks from own customer base | P2 (needs ~20 businesses per segment and state) | – |
| X1 Payment reminders with UPI link (owner sends) · X2 GST input-credit check (file upload) · X3 Compliance calendar · X4 Credit-limit risk (§6.3) | Pilot | X2 needs GSTR-2B file; X4 needs G1 |
| X1 automated WhatsApp API reminders · X2 via GSP · X5 scheme tracking · X7 CA workspace (§6.3) | P1 | partners per §6.3 |
| X6 Working-capital offers (§6.3) | P2 | G2 + regulated partner |
| Multi-source foundations: canonical model, adapter interface, source/freshness, per-source consent, certified definitions (§10A) | P0 (architecture only; Tally is the only source in the pilot) | – |
| Additional sources: bank, other accounting systems, GST, POS (§10A.5) | P2 | per source |

### 5.2 Navigation

| Place | Purpose |
|---|---|
| **Today** (tab) | Health score and vitals, today's actions, day strip, action cards |
| **Cash** (tab) | 13-week forecast with what-ifs (G2), else recorded money movement |
| **Ask AI** (tab) | Bounded questions with evidence |
| **Impact** (tab) | Value delivered, actions taken, log |
| **Alerts** (tab) | Today's notifications, notification settings, WhatsApp fallback |
| **☰ menu** | Classic dashboard · All insights · All tasks · Data connection & team · Notification settings |
| Header | Business name, sector, "Tally synced <time> · data checks passed" (tap for details) |

---

## 6. Functional requirements

v1.0 FR-001 to FR-026 remain in force, except where amended below. New requirements are numbered FR-1xx.

### 6.1 Amended v1 requirements

| ID | Amendment |
|---|---|
| FR-011 Business Pulse | Moves from Home to the Classic dashboard. Same metrics and comparisons |
| FR-013 Advisory feed | Becomes "All insights". Home shows only the top actions |
| FR-018 Action creation | Advisor actions are created automatically with a due day; owner can reassign or dismiss |
| FR-021 Cash activity | Remains the fallback when gate G2 fails |
| FR-022 Push notification | Replaced by FR-140 to FR-145 |
| FR-023 Weekly review | Optional. The daily notification is the main channel |

### 6.2 New requirements

| ID | Requirement | Pri. | Acceptance criteria |
|---|---|---|---|
| FR-101 | Home shows up to 3 advisor actions for the week, ranked by ₹ impact × confidence | P0 | Never more than 3 on Home; the rest appear in All insights |
| FR-102 | Each action shows: title, ₹ impact with type (cash to free / profit a month / payment coming), cause in one or two sentences, confidence, data completeness, sync time, comparison, primary action, "Why?" | P0 | All fields present; profit impacts carry an "estimate" label |
| FR-103 | Each action has a due day within the current week and optional dated follow-ups | P0 | Due day is never a configured holiday; follow-ups are shown in the card and in All tasks |
| FR-104 | An action not completed by its due day moves to the top of the next day, marked overdue | P0 | Overdue items rank above new items |
| FR-105 | A day strip shows Mon–Sat with counts; tapping a day shows that day's actions and follow-ups | P0 | Holidays are shown and empty |
| FR-106 | "Why?" shows the driver breakdown (party, item group, or price / mix / volume when G4 passes) and a note on limits | P0 | Breakdown values sum to the headline change within rounding |
| FR-107 | "See the Tally entries behind this" lists the vouchers supporting the card | P0 | Every row links to a source voucher reference |
| FR-108 | Owner can assign an action to Me, Accountant or Sales staff | P0 | Assignee is notified; card shows "Assigned to X · due <day>" |
| FR-109 | Owner can dismiss an action with a reason (Already handled, Figure looks wrong, Not relevant) and undo | P0 | "Figure looks wrong" opens a data-check ticket and goes to the accountant |
| FR-120 | Business health shows a score 0–100 and four vitals (cash, margin, collections, stock) | P0, on for all pilot businesses | Method shown in-app; score equals the sum of vital points |
| FR-121 | Each vital shows status (Healthy / Watch / Act now) with icon and text, the value, the reason, and a link to the action that fixes it | P0 | Status never relies on colour alone |
| FR-122 | When an action linked to a vital is marked done, the vital shows the expected status, labelled "expected" | P0 | The real status updates only after the next sync confirms it |
| FR-124 | Tapping a vital opens a drill-down: the value; own history; the rule that set the rating and its points; the sector benchmark range for the business's sector (and state for liquor) with source, year and confidence; and a button to the action that fixes it | P0 | Every rating can be traced to a rule and data. Where no reliable industry source exists, the drill-down says so (e.g. liquor retail stock days). Cash vital explains it is measured against the owner's own safety level, not an industry figure |
| FR-125 | Each drill-down asks "Does this rating feel right?" (Yes / Too harsh / Too soft) | P0 | Responses are stored per vital, rule version and business, and reviewed weekly during the pilot |
| FR-123 | A vital whose data gate fails shows "Not enough data" and scores as excluded, with the total rescaled | P0 | The score is never computed from failed-gate data |
| FR-130 | Each card shows a comparison: own history first, then a sector range where one exists | P0 | A range always shows source, year and confidence; no single-point sector figure |
| FR-131 | Liquor benchmarks need the business's state | P0 | No liquor range shown without a state |
| FR-132 | Where no reliable benchmark exists, the card says so and compares with own history | P0 | Text "No reliable public benchmark" shown |
| FR-135 | Cash tab shows a 13-week closing-balance forecast, a safety level the owner sets, the lowest week and the cause | P1 | Shown only when G2 passes; otherwise FR-021 view |
| FR-136 | What-if sliders: collect X% of overdue in 2 weeks; cut purchases Y% | P1 | Chart, warning, health cash vital and notifications update live; assumptions shown |
| FR-137 | Cash forecast has a table view | P1 | Accessibility |
| FR-140 | In-app/push notifications for today's actions, a cash warning, and tomorrow heads-ups, in that order | P0 | Maximum per day set by the owner (1 or 2); default 2 |
| FR-141 | Notification buttons: primary action (opens the card), Call (collections only), Done, Snooze | P0 | Done logs to Impact without opening the app |
| FR-142 | Snooze moves the notification to 4 PM the same day (configurable), never drops it | P0 | |
| FR-143 | Quiet hours (default 9 PM – 8 AM) | P0 | No notifications in quiet hours |
| FR-144 | No notification on a day with nothing above the value threshold | P0 | Measured: zero-notification days logged |
| FR-145 | Items held back by the cap are listed in the app with a note | P0 | |
| FR-150 | WhatsApp fallback, off by default: (a) re-engage after 3 days without opening, (b) alerts over a ₹ threshold | P1 | Message carries no party names or amounts, only a nudge and a link |
| FR-160 | Impact scorecard: total value, cash recovered, costs avoided, actions taken, app cost, log | P0 | Attribution rules in §8.7 |
| FR-170 | Classic dashboard: sales MTD, gross profit, cash & bank, receivables, payables, purchases MTD, 6-month sales, receivables ageing (G1), payables due | P0 | One tap back to Today |
| FR-171 | All insights: Needs attention (today's actions), Watch, Good news, with filters | P0 | Positive signals are always visible here |
| FR-172 | All tasks: actions and follow-ups by day with owner and status | P0 | |
| FR-180 | Data connection & team: connector status, company, last sync, per-feature data checks, team invites | P0 | Each gated feature shows On / Partial / Off and why |
| FR-190 | Sector profile at onboarding: sector, distribution or retail, state | P0 | Drives benchmarks and sector rules |

### 6.3 Expansion features (added to scope 20 Dec 2026)

Raja added seven features to scope. All seven are in scope; they are phased because several depend on outside partners or regulation. The recommendation was to put X1–X3 into the pilot and the rest later; this section follows that phasing, with X4 also brought into the pilot because it needs only Tally data.

| ID | Feature | Phase | Why this phase |
|---|---|---|---|
| X1 | Payment reminders to customers on WhatsApp with a UPI pay link | **Pilot** (owner sends); P1 (automated via WhatsApp Business API) | Highest-value action for collections; the manual version needs no partner |
| X2 | GST input-credit check: Tally purchases vs GSTR-2B, flag suppliers who haven't filed | **Pilot** with GSTR-2B file upload; P1 via a GSP | Live access needs a GST Suvidha Provider and per-GSTIN consent |
| X3 | Compliance calendar: GST, TDS, advance tax dates with penalty exposure | **Pilot** | Tally data plus a maintained calendar |
| X4 | Customer credit-limit risk: slowing payers, sales over limit | **Pilot** | Tally data only (gate G1) |
| X5 | Brand scheme and rebate claim tracking (electronics and edible oil distributors) | Pilot **discovery**; build in P1 | Value not yet validated with owners |
| X6 | Working-capital offers (TReDS, NBFC invoice discounting) triggered by cash-forecast gaps | P2 | Needs a regulated lending partner and RBI digital-lending compliance |
| X7 | Accountant / CA workspace covering many clients | P1 (single-client accountant access stays P1); multi-client P1–P2 | Also a distribution channel; needs per-client consent design |

#### X1. Payment reminders with UPI pay link

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-201 | From a collections card, the app drafts a reminder per customer: amount, oldest bill, a UPI pay link or QR for the **business's own** UPI ID, and a polite template in English or Hindi | Pilot | Draft shows bill references that match Tally |
| FR-202 | Pilot: the owner sends it from their own WhatsApp (click-to-chat). The app logs "sent" and watches Tally for the receipt | Pilot | No message leaves without the owner's tap |
| FR-203 | P1: optional automated reminders through the business's own WhatsApp Business API number, using approved utility templates, only to customers who have opted in | P1 | Template approved by Meta; opt-in recorded per customer; daily cap per customer |
| FR-204 | A receipt in Tally against the reminded bills within 14 days is credited to the action in Impact (§8.7) | Pilot | |

Regulatory and cost flags:
- **Money never passes through the product.** The UPI link points to the business's own UPI ID, so the product is not a payment aggregator. [Likely] If a payment gateway link is used instead, the business's own gateway account is used.
- [Uncertain] Some WhatsApp clients do not make `upi://` links tappable. Include a QR image and the UPI ID as text as fallbacks; test on common Android phones in the pilot.
- **WhatsApp Business API costs (P1):** per-message pricing since July 2025. India utility rate about ₹0.115 per message, marketing about ₹0.86, according to a provider's 2026 summary (MyOperator); in-window utility and service messages became chargeable from 1 Oct 2026. Check against Meta's rate card before pricing. Reminders must be utility templates, never marketing.
- **DPDP:** customers' phone numbers are personal data. The business is the data fiduciary for its customers; the product acts as its processor. Record customer opt-in for API messages and honour opt-outs.

#### X2. GST input-credit check

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-211 | Match Tally purchase vouchers with GSTR-2B by supplier GSTIN, invoice number, date and tax amount | Pilot (file) | Match rate and unmatched list shown |
| FR-212 | Flag input credit at risk: invoices in Tally missing from GSTR-2B, grouped by supplier, with ₹ at risk | Pilot (file) | Action card: "₹X input credit at risk from 3 suppliers"; action: remind supplier |
| FR-213 | Pilot route: owner or CA uploads the GSTR-2B file downloaded from the GST portal | Pilot | Works without a GSP |
| FR-214 | P1 route: automatic monthly pull through a GST Suvidha Provider partner | P1 | Consent per GSTIN; token revocation handled |

Sector note: **alcoholic liquor for human consumption is outside GST** (state excise and VAT apply instead) [Certain], so X2 applies to electronics and edible-oil businesses, and to liquor businesses only for any GST-taxable purchases.

Regulatory flags:
- **GSP and consent:** third-party software needs a GSP–ASP pair that the taxpayer authorises on gst.gov.in (My Profile → Manage API Access), then an OTP per GSTIN. Taxpayers can see access logs and revoke tokens (Tally Solutions, Oct 2026). Plan for token expiry and revocation.
- This is **information, not tax advice** (v1 non-goal stands). Wording: "may not be claimable until the supplier files"; the CA decides.

#### X3. Compliance calendar

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-221 | Calendar of the business's due dates: GSTR-1, GSTR-3B (monthly or quarterly per registration), TDS deposit and quarterly returns, advance tax instalments; liquor: state excise licence renewal | Pilot | Dates come from a maintained, versioned calendar reviewed by a CA |
| FR-222 | For each item: estimated amount from Tally (output GST minus input credit, TDS deducted, advance-tax estimate) and the cost of paying late (interest and late fee) | Pilot | Penalty formula and source shown; marked "estimate" |
| FR-223 | Large items feed the cash forecast (ADV-11) and appear as dated actions | Pilot | |

Flags: due dates change by government notification and by registration type, so the calendar needs an owner and a CA review each month. Typical anchors [Likely, verify each year]: TDS deposit by the 7th of the next month; GSTR-1 by the 11th and GSTR-3B by the 20th for monthly filers; advance tax on 15 Jun, 15 Sep, 15 Dec and 15 Mar.

#### X4. Customer credit-limit risk

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-231 | Use the credit limit and credit period set on the party ledger in Tally where present; otherwise suggest a limit from payment history | Pilot | Source of the limit shown |
| FR-232 | Flag customers over limit, and slowing payers (days to pay up more than 30% over 3 months, counting open bills, per the 15 Dec audit fix) | Pilot | |
| FR-233 | Action: "Hold new orders / ask for part payment" with the bills behind it; links to X1 reminders | Pilot | |

#### X5. Brand scheme and rebate claim tracking

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-241 | Pilot discovery: interview at least 10 electronics and edible-oil distributors on how schemes are tracked and how much goes unclaimed | Pilot | Go / no-go decision recorded |
| FR-242 | Owner enters or uploads scheme terms (target, slab, rate, period); app tracks progress from Tally sales and purchases, and expected vs received credit notes | P1 | Unclaimed or overdue credit notes become action cards |
| FR-243 | Price-protection claims after price drops (links to ADV-13) | P1 | |

Flag: [Uncertain] scheme terms usually arrive as PDFs, WhatsApp messages or portal screens, so data entry effort may outweigh value. The discovery step decides.

#### X6. Working-capital offers

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-251 | When the cash forecast shows a gap (ADV-10) and the business has eligible receivables, show financing options from partner lenders as one option among actions (collect faster, delay purchases) | P2 | Shown only when gate G2 passes |
| FR-252 | TReDS route for invoices to large buyers registered on TReDS | P2 | |
| FR-253 | Every offer shows lender name, amount, tenor, APR and Key Facts Statement link; all matching offers shown impartially | P2 | Meets RBI Digital Lending Directions |

Regulatory flags:
- **RBI (Digital Lending) Directions, 2025** (generally effective 8 May 2025; multi-lender rules from 1 Nov 2025): acting as a Lending Service Provider means fees are paid by the lender, never charged to the borrower; with several lenders, all matching offers must be shown impartially with APR and KFS link and no dark patterns; the lender reports the app on RBI's CIMS portal. Legal review and lender agreements are required first.
- **TReDS:** without-recourse discounting of invoices that the **buyer** accepts on the platform (Invoicemart, 2026). [Likely] Many SME traders sell to small buyers who are not on TReDS, so this fits only part of the base.
- Data shared with a lender needs the owner's separate, explicit consent (DPDP).
- Product principle: advice comes first. A loan offer must never be ranked above "collect what you are owed".

#### X7. Accountant / CA workspace

| ID | Requirement | Pri. | Acceptance |
|---|---|---|---|
| FR-261 | A CA can be invited by many owners and sees a portfolio list: each client's health score, open "Figure looks wrong" items, compliance due dates and failed data checks | P1 | Access only to clients who granted it; revocable by the owner at any time |
| FR-262 | Bulk work: confirm ledger mappings, certify metric definitions, upload GSTR-2B for clients | P1 | Audit log per action |
| FR-263 | CA can invite a client to the app (distribution channel), with referral tracking | P2 | |

Flags: each owner's consent covers only their own business; CA staff accounts need roles; tenant isolation tests must cover CA users who span tenants.

#### Expansion dependencies summary

| Feature | Dependency | Regulation / cost |
|---|---|---|
| X1 | WhatsApp Business API provider (P1) | Meta template approval; per-message fees; DPDP opt-in |
| X2 | GST Suvidha Provider partner (P1) | GSTN ASP consent and OTP per GSTIN; not tax advice |
| X3 | Maintained compliance calendar; CA reviewer | Not tax advice |
| X4 | Gate G1 | – |
| X5 | Scheme data entry or upload | – |
| X6 | Regulated lender / TReDS partner; gate G2 | RBI Digital Lending Directions 2025; DPDP consent |
| X7 | Multi-tenant roles | DPDP; tenant isolation |

---

## 7. Screen requirements

### 7.1 Today (Home)

Order from top: header with sync status → Business health → Today banner ("1 action for today, ₹40.2L of cash to free · 2 more due by Thu") → day strip → action cards grouped by day.

### 7.2 Action card

Rank by ₹ and type · due chip · title · ₹ impact (+ "estimate" for profit) · cause · confidence, data completeness, sync chips · comparison box (you, range, source, confidence) · "Then" follow-ups · primary action and "Why?" · Assign · Not useful? · Why panel with breakdown, limits and Tally entries.

### 7.3 Business health

Ring gauge with score and band label (≥75 Healthy, 50–74 Fair, <50 Needs attention); change vs last month; one "Going well" line; four vital tiles; "How is this score calculated?" panel with the points table. Tapping a vital opens its drill-down (FR-124) with history, the rating rule, the industry range with source and confidence, the fix button, and the feedback question (FR-125).

### 7.4 Cash

Warning box (red if any week is below the safety level) · bar chart with dashed safety line · table view · sliders with assumptions.

### 7.5 Alerts

Lock-screen preview · settings: daily limit, quiet hours, snooze target · WhatsApp fallback toggles with a message preview.

### 7.6 Classic dashboard, All insights, All tasks, Data & team

As in FR-170 to FR-180. The prototype shows each.

---

## 8. Advisory rules, scoring and estimates

### 8.1 Common advisory contract

v1.0 §8.1 plus these new fields: `impact_value`, `impact_type` (cash / profit_month / payment_due), `impact_formula_version`, `due_day`, `follow_ups[]`, `vital_link` (cash / margin / collections / stock / none), `benchmark_ref` (nullable), `data_gate` and `gate_status`.

### 8.2 Advisory catalogue v2

v1 rules ADV-01 to ADV-06 and INFO-01/02 remain. New rules:

| Code | Advisory | Trigger (default, configurable) | Impact formula | Gate | Vital |
|---|---|---|---|---|---|
| ADV-07 | Overdue collections | Overdue > ₹ threshold or debtor days up >20% vs same month last year | Sum of overdue amount (cash) | G1 | Collections |
| ADV-08 | Aged / dead stock | Stock value older than N days (by sector: 90 electronics, 60 liquor retail, 30 edible oil) above threshold | Aged stock value (cash) | G3 | Stock |
| ADV-09 | Gross margin decline | Gross margin (after stock adjustment) down > X pp vs prior comparable period | (Baseline GM% − current GM%) × monthly sales (profit/month) | G4 for price/mix split, else party-level only | Margin |
| ADV-10 | Cash dip ahead | Forecast balance below safety level in any of 13 weeks | Shortfall amount | G2 | Cash |
| ADV-11 | Large scheduled outflow | Known large payment (GST, licence renewal, salary, supplier bill) due within 13 weeks that pushes cash below safety level | Payment amount (payment coming) | G2 | Cash |
| ADV-12 | Money stuck with third parties | Pending payouts from finance partners, brand scheme or price-protection claims past N days | Amount pending (cash) | G1 | Collections |
| ADV-13 | Commodity price exposure (edible oil) | Stock bought more than N weeks ahead and market price moved against it by > X% | Stock value × price move (profit) | G3 + price feed (P1) | Margin |

**Ranking:** sort by `impact_value × confidence_weight` (High 1.0, Medium 0.6). Cash and profit impacts are ranked together, but Home shows the totals separately. Rupees freed once and rupees a month are not added together.

**Fix from the 15 Dec audit:** "average days to pay" must include open bills; overdue and due-this-week amounts must be shown separately; duplicate-entry checks must count groups, not vouchers; gross margin must use stock-adjusted cost.

### 8.3 Health score method (mandatory in pilot; see C1)

- Four vitals, 25 points each. Healthy = 25, Watch = 15, Act now = 5.
- **Cash:** Act now if any forecast week is below the safety level; Watch if the lowest week is below 1.5× the safety level; else Healthy. Without G2: uses recorded receipts vs payments over 30 days, and is labelled as such.
- **Margin:** compared with own same period last year first. Watch if down >0.5 pp; Act now if down >1.5 pp or below the sector range.
- **Collections:** debtor days vs own last year and sector range. Watch if up >15%; Act now if up >30% or above the range.
- **Stock:** stock days vs own normal level. Watch if up >20%; Act now if up >40% or aged stock above threshold.
- Vitals with a failed gate are excluded and the total is rescaled to 100, with a visible note.
- Thresholds above are starting values. They are calibrated during the pilot from owner feedback (FR-125), accountant review and data on which ratings preceded real problems.
- **Industry justification:** the rating rule uses own history first; the sector range from `benchmarks/sector_benchmarks_v1.md` is the cross-check and is always shown in the drill-down with source, year and confidence. A vital is never rated "Act now" on an "Uncertain" sector range alone.

### 8.4 Rupee impact estimates

- Cash items: the amount that could actually be freed (overdue amount, aged stock value). Never a hoped-for recovery rate.
- Profit items: monthly profit difference vs baseline, labelled "estimate".
- Every impact stores its formula version and inputs, and "Why?" shows them.

### 8.5 Benchmark rules

Source document: `benchmarks/sector_benchmarks_v1.md`.

- Show a range with source, year and confidence. Never a single point.
- Show only ranges rated "Likely" or better on Home cards. "Uncertain" ranges appear with an explicit "low confidence" label.
- Liquor: state required. Karnataka has no private wholesale (KSBCL only), and Karnataka retail price control ended in April 2026.
- Where no reliable source exists, say so and compare with own history.
- Long term: replace public ranges with anonymised peer bands once ~20 businesses per segment and state are on the platform, and add MCA-filing-based ranges as they are built.

### 8.6 Data gates

| Gate | Check | Turns on |
|---|---|---|
| G1 Bill-wise | ≥90% of sales bills in the last 6 months have due date and allocations; open-bill totals reconcile with Tally outstanding report | Collections cards, collections vital, receivables ageing, ADV-12 |
| G2 Cash position | Opening bank and cash balance confirmed by owner or accountant; G1 passes; supplier bills have due dates | Cash forecast, what-ifs, cash vital (full), ADV-10/11 |
| G3 Inventory | Stock items and movements present; ≤5% of value in items with no movement; closing stock reconciles with Tally | Stock cards, stock vital |
| G4 Item cost | Item cost available for ≥80% of sales value | Price / mix / volume split |

A gate that fails shows the feature as Off with the reason in Data connection & team, and the relevant card or vital says "Not enough data".

### 8.7 Impact attribution

Count a rupee in the Impact tab only if: (1) an advisor action was marked done or assigned in the app, and (2) a matching outcome appears in Tally within the action's window (for example, a receipt from that customer against those bills within 14 days). Show "expected" for pending outcomes, and never add expected values to the headline total.

---

## 9. AI behaviour and guardrails

v1.0 §9 applies in full. Changes:

- Ask AI question set adds "What should I do today?", "Why did <card> happen?", "Will I have enough cash next month?" (G2) and "How do I compare with similar businesses?"
- The answer format stays as in v1: finding, evidence, why it may matter, recommended action, limits, confidence.
- The LLM never computes impact, health score or benchmark position. These come from deterministic services.

---

## 10. Data model additions

The v1 canonical model is kept. Additions:

| Entity | Purpose |
|---|---|
| SECTOR_PROFILE | Sector, business type (distribution / retail), state |
| ACTION_SCHEDULE | Due day, follow-ups, overdue roll-over |
| HEALTH_SNAPSHOT | Vital statuses, points, gate status, method version |
| BENCHMARK_RANGE | Metric, segment, state, low, high, source, year, confidence |
| CASH_FORECAST | Weekly projected balances, inputs, assumptions version |
| NOTIFICATION | Channel, cap slot, buttons, delivery, open, action, snooze |
| IMPACT_LEDGER | Action, expected value, observed outcome, matching evidence |
| DATA_GATE_STATUS | Gate, metric values, pass/fail, evaluated at |
| REMINDER | Customer, bills, channel, template, sent by, opt-in, outcome |
| GST_2B_LINE / ITC_MATCH | GSTR-2B rows and match status vs Tally purchases |
| COMPLIANCE_ITEM | Type, period, due date, estimated amount, penalty formula, calendar version |
| CREDIT_LIMIT | Party, limit, source (Tally / suggested), credit period |
| SCHEME / SCHEME_CLAIM | Brand scheme terms, progress, expected and received credit notes |
| FINANCE_OFFER | Partner, product, amount, APR, KFS link, consent |
| CA_PORTFOLIO_ACCESS | CA user, client business, scope, granted / revoked |
| ADVISORY_FEEDBACK | Extended with dismissal reasons |

Bill references and allocations, opening balances, and inventory movements move from "optional" to "extract where available", because gates G1–G3 depend on them.

---

## 10A. Multi-source data architecture

**Pilot scope: Tally only.** This section sets design rules so that adding sources later does not mean rebuilding. It adds no pilot features.

### 10A.1 Why now

Raja's long-term goal (19 Dec 2026) is advice and health monitoring built on every system the business uses. When more systems are connected, the hard part is not the connectors. It is making "a customer", "a sale", "an item" and "cash" mean the same thing in every source. That is cheap to design for now and expensive to retrofit.

### 10A.2 Canonical model with adapters

- One canonical model (the v1 §10 entities: PARTY, ITEM, VOUCHER, BILL, CASH_ACCOUNT, and so on) is the only thing metrics, rules, health and Ask AI read from.
- Each source system has an **adapter** that maps its records into the canonical model. **Tally is adapter #1.** No metric or rule may read Tally-specific fields directly.
- **Cross-source identity:** a PARTY_LINK / ITEM_LINK table records that "Brindavan Infra" in Tally, a GSTIN on the GST portal and a payee in a bank statement are the same party, with match method (GSTIN, PAN, name + amount), confidence and who confirmed it.
- **Source precedence** is defined per field (for example, bank is authoritative for cash balance; accounting for invoices; GST portal as a check on sales and purchases) and versioned.

### 10A.2a Three-layer design on Supabase (pilot)

Raja confirmed on 19 Dec 2026 that the current Tally sync database is Supabase. The common data model is built as a **separate layer with its own owner and contract**, not inside the Tally sync tables.

| Layer | Supabase location (pilot) | Contents | Written by | Read by |
|---|---|---|---|---|
| 1. Source landing | Existing Tally sync tables, moved to or labelled as schema `src_tally` | Raw, Tally-shaped data exactly as synced, with sync batch IDs | Tally connector / ingestion | **Only** the mapping service |
| 2. Common data model | New schema `cdm` | Parties, items, vouchers, bills, cash accounts, stock, cross-source links; every row carries source and freshness (§10A.3) | Mapping service only | Metrics layer, rules, health score, Ask AI tools |
| 3. Metrics and semantic layer | New schema `metrics` | Certified metric definitions (Ossie YAML loaded as versioned rows), metric snapshots, health snapshots, benchmark ranges, data gate status | Metrics jobs only | Mobile app (through API/RPC), AI tools |

**Rule: nothing in the app reads the Tally database directly.** The mobile app and Ask AI read only from `metrics` (and selected `cdm` views). Each future source gets its own landing schema (`src_busy`, `src_bank`, `src_gst`) and its own mapping job into `cdm`.

**Separate schema, not a separate Supabase project, for the pilot. [Likely] the better choice, because:**
- Mapping and reconciliation are SQL joins between landing and `cdm`. In one project they run in one transaction. Across projects they need a network pipeline (postgres_fdw or an external job), which adds a failure point and lag.
- One project means one set of backups, monitoring and access policies, and lower cost during the pilot.
- The separation is still enforced: each layer has its own Postgres role (`ingest_writer`, `cdm_mapper`, `metrics_job`, `app_reader`) with grants limited to its own schema; `src_tally` is **removed from the Supabase Data API's exposed schemas**, so the app's API key cannot reach it; row-level security on `cdm` and `metrics` by `business_id`.
- A separate project becomes the better choice if: the landing database has a different security or residency need, ingestion load starts to slow app queries, or a different team must own it. The schema contract makes that move straightforward.

**Mapping service.** A separate, versioned service (a background worker; Supabase Edge Functions or pg_cron can trigger it) that owns all source-to-`cdm` mappings, the ledger-mapping review queue and cross-source identity matching. It is the only code that knows Tally field names.

**Freshness schedule.**
- Event-driven: run the mapping job when a Tally sync batch completes; fall back to every 15 minutes if no event arrives.
- Metrics and advisories recompute after each successful mapping run.
- Target: a Tally change appears in the app within 20 minutes of the sync finishing. The app shows "Tally synced 8:42 AM · updated 8:51 AM".

**Automatic reconciliation after every mapping run.**

| Check | Compare | Tolerance (starting) |
|---|---|---|
| Sales and purchases by month | `cdm` totals vs Tally landing totals for the same vouchers | Exact after rounding |
| Debtor and creditor balances | `cdm` party balances vs Tally ledger closing balances | Exact after rounding |
| Cash and bank balances | `cdm` vs Tally ledger balances | Exact |
| Stock value | `cdm` closing stock vs Tally stock summary | ≤0.5% |
| Record counts | Vouchers by type and date in landing vs `cdm`, excluding cancelled | Exact |

If a check fails, the affected metrics are marked stale, the related data gates (§8.6) fail, the cards and vitals that use them show "Being checked", and support is alerted. The app never shows a figure that failed reconciliation.

**Current-state caution. [Likely]** The 15 Dec sample-org audit shows the existing portal functions (`portal_*`) compute insights straight from raw Tally vouchers. That breaks the new rule. They must be re-pointed to `cdm` and `metrics` during M1–M2, and a reconciliation run must compare old and new outputs before the old functions are retired. The Supabase project was not inspected for this PRD; the schema and role names above are proposals.

**Path to a warehouse at scale.**
- When there are 2 or more live sources, heavy history (multi-year, many businesses), or analytics jobs that slow the app: move layers 1 and 2 to a lakehouse or warehouse (for example Iceberg tables on object storage, as v1 §10.4 already anticipated, or a managed warehouse), and keep Postgres as the **serving store** for layer 3 (snapshots the app reads with low latency).
- The `cdm` table contracts, Ossie metric definitions and reconciliation checks stay the same, so the app and Ask AI do not change.
- Auto-Ontology (§10A.6) can be pointed at the warehouse at that stage.

### 10A.3 Source and freshness for every number

- Every canonical record keeps `source_system`, `source_record_id`, `ingested_at` and `source_updated_at` (already a v1 rule; now required for every adapter).
- Every metric snapshot stores the list of sources and the oldest `source_updated_at` it used.
- The app shows this on cards and drill-downs: "From Tally, synced 8:42 AM". Once more sources exist: "From Tally (8:42 AM) and HDFC bank (7:10 AM)".
- A metric whose inputs disagree across sources beyond a tolerance is flagged as a data issue, not shown as a fact.

### 10A.4 Consent per source

- A separate consent record per source: purpose, data categories, retention, revocation, version (extends v1 FR-003 and DATA_CONSENT). Revoking one source stops its ingestion and the features that depend on it, and the app says which features turned off.
- Designed for the Digital Personal Data Protection Act and Rules (phased commencement from Nov 2025; legal review required, as in v1).
- **Bank data via the Account Aggregator (AA) framework:** consent is given through an RBI-licensed Account Aggregator. **[Certain] Under the AA framework, a Financial Information User (FIU) must be "an entity registered with and regulated by any financial sector regulator"** (Department of Financial Services). As an unregulated software company, the product probably cannot receive AA data directly. Options to assess before committing:
  1. Partner with a regulated FIU (for example a bank or NBFC lending partner) and receive data under that arrangement.
  2. Become regulated, which is a large step.
  3. Interim: owner-uploaded bank statements, or bank entries already reconciled in Tally.

### 10A.5 Source roadmap

| Order | Source | What it unlocks for the owner | Route | Notes |
|---|---|---|---|---|
| 1 (pilot) | TallyPrime | Everything in this PRD | Local read-only connector | In scope |
| 2 | Bank accounts | Real cash balance and actual receipt dates, so the cash forecast is live and gate G2 is easier to pass | Account Aggregator via a regulated FIU partner; statement upload as interim | Regulatory route to confirm (§10A.4) |
| 3 | Other accounting systems (Busy, Zoho Books) | Serves non-Tally traders | Adapters | Same canonical model |
| 4 | GST portal, e-invoice, e-way bill | Verified sales and purchases; supplier GST compliance | Licensed GST Suvidha Provider | Legal review |
| 5 | POS / billing software | Daily item-level sales for retail shops | Vendor API or file export | Vendor by vendor |
| 6 | Distributor and brand portals | Schemes, credit notes, targets | Often manual or file upload | [Uncertain] availability |

**Rule:** add a source only when it unlocks a specific owner action that is not possible today. Every connector carries a permanent maintenance and support cost.

### 10A.6 Semantic layer: certified definitions

- **Certified metric definitions.** Every metric (debtor days, gross margin after stock adjustment, stock days, cash safety level and so on) is defined once, with formula, inputs, exclusions and version, and approved by an accountant before any rule, health vital or Ask AI answer may use it. Uncertified metrics cannot be shown to owners.
- **Portable format.** Store definitions as YAML in the **Apache Ossie** format (an Apache incubating project). That way the definitions can later be imported into NVIDIA Auto-Ontology, which imports and exports Ossie YAML and is Apache 2.0 licensed, without rework.
- **Ask AI evaluation set.** About 100 real owner questions with accountant-checked answers, per sector, scored before every release. A release that drops accuracy is blocked. This complements the v1 AI guardrails.
- **Auto-Ontology itself is not adopted for the pilot.** With one source, a fixed schema and a bounded question set it adds little. Revisit when (a) a second source is live, or (b) hand-mapping each business's ledger names becomes a bottleneck. Its draft-then-certify workflow fits that mapping problem. Its maturity and support model are not stated in its README; check both before adopting.

### 10A.7 Pilot deliverables from this section (no new features)

1. Canonical model and adapter interface, with Tally as adapter #1, in schemas `src_tally` → `cdm` → `metrics` with separate roles (§10A.2a).
1a. App and Ask AI read only from `metrics`/`cdm`; existing `portal_*` functions re-pointed and old outputs reconciled before retirement.
1b. Event-driven mapping with a 15-minute fallback, and automatic reconciliation after every run.
2. Source and freshness fields on every record and metric snapshot.
3. Per-source consent records.
4. Certified metric definitions in Ossie YAML for every metric used in the pilot.
5. Ask AI evaluation set (first 100 questions) and a release gate.

---

## 11–13. Integration, architecture, non-functional requirements

v1.0 §11–13 apply unchanged. Additional NFRs:

- **NFR-17 Notification budget:** the server enforces the daily cap and quiet hours, not only the client.
- **NFR-18 Forecast reproducibility:** each forecast stores its inputs and version so a warning can be explained later.
- **NFR-19 Gate transparency:** every gated feature can show why it is on or off.

---

## 14. Success metrics

v1.0 KPIs remain. New ones:

| KPI | Definition | Why |
|---|---|---|
| Daily action completion | Actions done by due day / actions due | Core habit |
| Notification action rate | Notifications with a button tapped / delivered | Is the push useful |
| Mute / disable rate | Owners who mute or disable notifications in 30 days | Early warning of noise |
| "Figure looks wrong" rate | Dismissals for wrong figures / actions shown | Trust KPI; target close to zero |
| Value delivered per business | Attributed ₹ in Impact per month vs subscription price | Willingness to pay |
| Classic dashboard share | Sessions opening Classic / all sessions | Tells us if action-first lands |
| 90-day retention | As v1 | Product-market fit |

---

## 15. Acceptance and release criteria

v1.0 §15 applies. Additional gates:

1. **Rupee accuracy:** for each pilot business, every ₹ figure on cards over 2 weeks reconciles to Tally or to a documented formula. Any "Figure looks wrong" is investigated within 48 hours.
2. **Data gates:** each gate is tested on at least 5 real Tally companies, including one that fails each gate.
3. **Notifications:** cap, quiet hours and snooze tested server-side; zero duplicates.
4. **Cash forecast:** back-tested on 3 months of history for 5 businesses; the warning week's direction is right in most cases before the feature goes on.
5. **Health score (validated during the pilot, on from day one):** by pilot exit, at least 70% of vital ratings marked "feels right" by owners; owners can explain their score back; an accountant has reviewed thresholds; every rating traceable to rule version and data.

---

## 16. Risks

v1.0 risks R-01 to R-12 remain. New risks:

| ID | Risk | Severity | Mitigation |
|---|---|---|---|
| R-13 | A wrong ₹ figure on Home destroys trust faster than in v1, because v2 leads with rupees | Critical | Data gates, "estimate" labels, Tally entries behind every card, "Figure looks wrong" loop |
| R-14 | The health score reads as a judgement and upsets owners; because it is mandatory in the pilot, owners cannot hide it | High | Transparent method, drill-down with own history and sourced industry range, "Going well" line, link to the fix, "feels right?" feedback, weekly threshold review |
| R-15 | Notification fatigue leads to the app being muted | High | Cap, silence on empty days, mute-rate KPI |
| R-16 | Benchmarks from large listed firms mislead small traders | High | Ranges, source and year, confidence, own history first |
| R-17 | Liquor rules change by state and year (e.g. Karnataka from April 2026) | Medium | State-tied ranges with review dates |
| R-18 | Impact claims overstate value | Medium | Strict attribution (§8.7) |
| R-20 | The AA framework does not allow an unregulated company to receive bank data directly | High | Regulated FIU partner or statement upload; confirm with legal before promising live bank data |
| R-23 | Reminders sent to customers damage the owner's relationships | High | Owner sends in pilot; polite templates; per-customer cap; never to customers marked "do not remind" |
| R-24 | GST credit check read as tax advice | Medium | Wording, CA review, non-goal stands |
| R-25 | Loan offers erode trust ("they just want to sell me credit") | High | P2 only; shown after collection actions; impartial offers; no borrower fees |
| R-26 | Compliance dates wrong or out of date | High | Versioned calendar, monthly CA review, source shown per date |
| R-22 | Mapping layer lags or drifts from Tally | Medium | Event-driven runs, 15-minute fallback, reconciliation after every run, stale figures hidden |
| R-21 | Each new connector adds permanent maintenance cost | Medium | Add a source only when it unlocks a specific owner action; one canonical model |
| R-19 | Many SMEs fail gates G1–G3, leaving a thin v1-like experience | High | Measure gate pass rates in M0; accountant-assisted cleanup; show what turns on after cleanup |

---

## 17. Delivery plan (revised)

| Milestone | Scope | Exit |
|---|---|---|
| M0 Data validation | v1 M0 plus gate measurement (G1–G4) on 10+ real Tally companies in the 3 sectors | Gate pass rates known; audit fixes from 15 Dec done |
| M1 Platform | As v1 M1, plus sector profile | Repeatable sync |
| M2 Advisor core | Rules ADV-01 to ADV-09, ₹ impact, ranking, due days, cards, "Why?", entries, health score with drill-down, Classic dashboard, All insights, All tasks | Rupee accuracy gate |
| M3 Engagement | Notifications with cap and buttons, Impact scorecard, assignment, dismiss, Ask AI, X1 reminders (owner sends), X3 compliance calendar, X4 credit-limit risk | Notification gates |
| M4 Pilot | X2 GST check by file upload, X5 discovery interviews, health score (on for all pilot businesses, with drill-down and feedback), cash forecast (G2 businesses), benchmarks, accountant access | Pilot exit + health and forecast gates |
| M5 Follow-on | X1 WhatsApp API reminders, X2 via GSP, X5 scheme tracking, X7 CA workspace, WhatsApp fallback, sales staff role, profiles, languages, peer benchmarks | – |
| M7 Financing | X6 working-capital offers after lender agreements and legal review | RBI digital-lending compliance signed off |
| M6 Second source | Bank data (route per §10A.4), then other accounting systems; reassess Auto-Ontology | Second adapter live on the same canonical model with no metric changes |

---

## 18. Open decisions

| Decision | Proposal | Owner |
|---|---|---|
| Accept C6: Business Pulse moves off Home | **Decided 19 Dec 2026: accepted** | Raja |
| Health score in pilot | **Decided 19 Dec 2026: mandatory for all pilot users, with industry drill-down** | Raja |
| Health score thresholds | Calibrate in pilot from FR-125 feedback (§8.3) | Product + accountant |
| Gate thresholds (90% bills, 80% item cost) | Confirm after M0 measurement | Engineering + accountant |
| Default notification cap | 2 | Product |
| Snooze target | 4 PM same day | Product |
| Which states for liquor at launch | Karnataka retail first; add states with private wholesale (e.g. Maharashtra) for distribution | Raja |
| MCA-filing benchmark build | Build an SME knowledge base from MCA filings for the 6 segments | Raja |
| Pricing vs impact | Show app cost on the Impact tab | Raja |
| GSP partner for X2 | Shortlist 2–3 GSPs; price per GSTIN per month | Raja |
| WhatsApp Business API provider for X1 | Choose provider; confirm Meta rates | Raja |
| Lending partner for X6 | Bank/NBFC with digital-lending compliance; TReDS platform | Raja + legal |
| X5 go / no-go | After 10 distributor interviews | Raja |
| Bank data route | Assess a regulated FIU partner vs statement upload (§10A.4) | Raja + legal |
| Auto-Ontology adoption | Not in pilot; revisit at second source | Engineering |
| Common data model location | **Decided 19 Dec 2026:** separate layer from the Tally sync DB. Pilot: separate schemas in the existing Supabase project with separate roles; separate project or warehouse later (§10A.2a) | Raja + engineering |

---

## Appendix A. Glossary additions

| Term | Meaning |
|---|---|
| Action | An advisory with an owner, due day and ₹ impact |
| Vital | One of four health dimensions: cash, margin, collections, stock |
| Data gate | A data-quality check that switches a feature on or off for a business |
| Safety level | Minimum cash balance the owner wants to keep |
| Impact | Attributed rupees recovered or saved through actions taken in the app |
