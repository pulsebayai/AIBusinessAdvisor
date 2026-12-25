# Spec: Data connection and consent screens (04b)
Intent: ./intent.md (approved by Raja, 2026-12-25, decision card: "Approve as recommended") · Consent wording: ./consent-text.md · Status: approved (Raja, 2026-12-25, decision card: "Approve as written") · Date: 2026-12-25

## Changes from the approved intent
- **C1 A "Data details" link instead of a tappable sync line.** The link sits under the "Tally synced" line. A line of text that is secretly a button is easy to miss, and three existing tests rightly say that the line is not a button. The result is the same, and no old test changes.
- **C2 A real business cannot give consent until the wording is reviewed.** The database refuses, as it does for uncertified figures. Only a sample business can use an unreviewed text.
- **C3 For customers without bill-by-bill tracking, the screen says "Ask us before you change this".** By our own rules, a customer's older entries carry no bill details, so switching tracking on could fail the bill check and hide **all** bill figures for the business. [Likely; needs one trial in Tally] Setting a credit period has no such risk and is explained in full.

## Amendments found while planning (A1, approved with the plan)
- **A1-1 One line of one existing test must change.** `e2e/a11y.spec.ts:374` lists the only names allowed in the open menu: "Sign out" and "Close menu". Any new menu entry breaks it, so AC-15's "unedited" was wrong. The line gets the new names; the check itself stays.
- **A1-2 Today does not ask for the consent state.** An existing test allows Today one request before the first sync. So Today shows a button "Check your Tally connection" when nothing has synced yet, or when consent or the link is missing. The Data connection screen then says exactly what is needed. One more tap, no extra waiting on Today.
- **A1-3 Simpler database part.** No `cdm.area_causes` function and no stored text hash: the read functions already may read the check results, and a trigger refuses any change to a published text. `data_connection` also returns `can_give`.
- **A1-4 A failed check is not always the owner's data.** Step 3 found that the newest sync app stops sending closing balances, which fails our checks with nothing wrong in Tally. The text now says "could not confirm" instead of "do not match".
- **A1-5 No contact, no consent.** If the contact setting is empty, the app shows no consent button. This replaces the failing production build, because there is no production build yet.

## Amendment A2: a fresh emailed code before consent (Raja approved the rule, 2026-12-25)
Why: someone holding an unlocked phone or a signed-in browser must not be able to agree in the owner's name.
- **A2-1 The server decides.** `metrics.give_consent` refuses with `AIB56` (`fresh_code_needed`) unless the sign-in token shows an emailed code entered in the last 10 minutes. It reads the newest `otp` time in the token's `amr` claim; a background refresh keeps that time. No claim, an unreadable one or a time more than a minute in the future counts as not fresh. The check comes after the checks that a code cannot fix (`AIB51` to `AIB54`), and an owner whose consent is already given gets "given" without a code.
- **A2-2 A sign-in in the last 10 minutes counts.** An owner who has just signed in with a code is not asked twice.
- **A2-3 The app asks only when the server says so.** After "I agree, start copying", the page sends a code to the signed-in address and shows the code field with "Confirm and agree". A correct code gives the consent at once. "Go back" leaves everything as it was.
- **A2-4 Withdrawing needs no code.** Withdrawing must stay as easy as agreeing.
- **A2-5 One small migration** (replaces `give_consent`, same name and arguments), so it needs the schema lock. No new table. An app without the new step shows "could not save", never a false "agreed".
- **A2 criteria.** AC-A2-1: with an old code nothing is recorded. AC-A2-2: with a fresh code the consent is recorded for the same user. AC-A2-3: a wrong or expired code records nothing and says so. AC-A2-4: withdrawing works with an old code. AC-A2-5: the code step works by keyboard and screen reader at both widths.
- **Limit.** Someone who can also read the owner's email can still agree.

## Acceptance criteria
- **AC-1 Consent first.** Given a linked business without consent, no source query runs and nothing is copied. After the owner agrees, the next pull copies it.
- **AC-2 Only the owner.** Accountant, sales staff, another business's owner, a signed-out user and the service role get an error or no rows from give and withdraw, and nothing changes.
- **AC-3 What was agreed.** Each consent stores the wording version, person and server time. The exact text of every version is kept and cannot be changed. The server refuses a version that is not the current one.
- **AC-4 Reviewed text only (C2).** With an unreviewed text, a non-sample business gets `text_not_reviewed`, and nothing is stored.
- **AC-5 Withdraw.** The moment it is withdrawn, every figure and check answers "no consent". After the next pull, no landing copy, mapped record, figure or gate result of that business is left; the consent record remains. Another business is untouched.
- **AC-6 Twice is safe.** Two taps, or two phones, give one open consent. Withdrawing twice changes nothing. Agreeing again after a withdrawal works, also before the deletion has finished.
- **AC-7 Same answer as everywhere.** Each row's state comes from `business_metrics`. For every status that function can return, a test compares the row with it.
- **AC-8 No dead ends.** Every area reason, gate reason and problem code has a text and one next step. A test reads the codes from the database functions and fails if one is missing. An unknown code shows "We are looking into it".
- **AC-9 Right list.** On Company M with planted faults, the customer list equals the hand-worked answer: only customers that cause the failure, at most 10, most affected first, with the total count. When the bill check passes, the list is empty.
- **AC-10 Private.** Another business's member never sees a name from the list. Names never reach logs or Sentry. Sales staff see no list.
- **AC-11 Waiting for certification.** When data passes but no definition is certified, the screen says that the figures wait for our accountant's sign-off. It never shows them as on.
- **AC-12 Every state** in §Screens renders with its text, including no connection, slow network and no access.
- **AC-13 Accessible.** Icon and words for each status; headings, focus order, 44 × 44 targets, 200% text, keyboard and TalkBack; axe finds no violation.
- **AC-14 Fast.** Each new read answers within 50 ms p95 on the server at 24,000 vouchers.
- **AC-15 Unchanged.** Today's wording, sign-in and the sample company's consent stay as they are. All earlier tests pass unedited.

## Data model (one migration; needs the schema lock)
- **`app.consent_text`**: `version` (key), `source_system`, `body` (JSON: headings and paragraphs), `is_current` (one per source), `reviewed_by_ref` and `reviewed_on` (both null until reviewed, no names), `published_at`. Rows are added only by migration. A trigger refuses a change to `body` or a delete.
- **`app.source_consent`**: no new column. Version and person already exist.
- **Role `consent_writer`** (no login): insert on `app.source_consent`, update of `revoked_at` and `revoked_by` only, read on the business, link, consent and text tables. It owns the two write functions. No other role gains a write right.

## Interfaces (Data API, schema `metrics`; signed-in users only)
| Function | Returns | Who |
|---|---|---|
| `data_connection(business)` | `linked`, `consent_state` (`not_given`, `given`, `withdrawn_deleting`, `withdrawn_deleted`), `agreed_at`, `withdrawn_at`, `deleted_at`, `can_manage`, `can_give`, `last_tally_sync` | any member |
| `consent_text()` | current version, body, `reviewed` | any signed-in user |
| `give_consent(business, version)` | new `consent_state` | owner |
| `withdraw_consent(business)` | new `consent_state` | owner |
| `data_problems(business)` | rows of `problem`, `subject_name`, `affected`, `total` | owner, accountant |

Errors: `not_allowed`, `not_linked`, `old_version`, `text_not_reviewed`. They name no business. Existing and unchanged: `data_status`, `data_checks`, `business_metrics`.

**`data_problems`** gives nothing without consent, or while the whole business is hidden (too old, untrusted, not yet copied). Otherwise:
| Problem | When | Names |
|---|---|---|
| `no_credit_period` | `bills` usable and under 90% of credit-sale bills have a due date | Customers with undated bills in the last 180 days, most bills first |
| `no_bill_tracking` | untracked customers owe over 10% of receivables | Those customers, highest balance first; the balance itself is not returned |
| `opening_bills` | the opening-bill check (B2) failed | none |
| `stock_method` | the unit, costing or voucher-kind check (S2, S4, S5) failed | none |

The first two use the same inputs and date as gate G1, so the list cannot disagree with it. Both can appear together. The last two read step 3's published check results. If step 3's opening bills fix ships first, `opening_bills` covers only what is left.

## Screens
### Data connection (`/data-connection`), from the menu and "Data details"
1. **Back**, title "Data connection". Line: "We only read from Tally. We never change anything in it."
2. **Tally card:** business name · "Last Tally sync: today 8:42 AM" · "You agreed on 25 December 2026" · "Withdraw consent" (owner only).
3. **What to do next:** one card per problem, all at once, "You can fix this" first. Hidden when there is none; then "Nothing needs fixing".
4. **Your figures:** seven rows, each with an icon, a word and one line.

| Row | Figures | Check |
|---|---|---|
| Sales and purchases | sales, purchases, largest customers and supplier | Match with Tally |
| Cash and bank | balance, money in and out | Match with Tally |
| Money owed | receivables, payables, debtor days | Match with Tally |
| Overdue money | overdue, ageing, days to pay, supplier bills due | Bill check (G1) |
| Stock | value, old and unsold stock, stock days | Stock check (G3, G4) |
| Profit | cost of goods, gross profit, margin | Stock and item cost checks (G3, G4) |
| Expenses | expenses by ledger | Match with Tally |

Every one of the 35 metrics belongs to exactly one row, except `possible_duplicates`, which is a note: "2 groups of entries look like duplicates". A test fails if a new metric has no row.

**Row state,** first match: all `ok` or `no_value` → ✓ **On** · all `not_certified` → ○ **Waiting for sign-off** · all `no_data` → ○ **No data yet** · any `pending` → ◷ **Updating** · some on, others not → ◐ **Partly on** · any `being_checked` → ◷ **Being checked** · otherwise → ○ **Off**.

### Texts for each problem
| Problem | Title and text | Next step |
|---|---|---|
| `no_credit_period` | **{n} customers have no credit period.** Without one we cannot tell when their bills are due, so overdue figures are off. | In Tally, open the customer's ledger, set **Default Credit Period** (for example 30 Days) and save. "Their older bills without a due date will get one too, so overdue money can rise." List of names. |
| `no_bill_tracking` | **{n} customers are not tracked bill by bill.** They owe a large part of your money, so overdue figures would be incomplete. | "Ask us before you change this in Tally." List of names. |
| `opening_bills` | **Some customers or suppliers had unpaid bills when your books began.** We cannot read those bills yet. | We are working on it. Nothing for you to do. |
| `stock_method` | **Some items use units or a costing method we do not support yet.** | We are looking into it. |
| G3 `negative_stock` | **{n} items show less than zero stock.** Usually a purchase was entered late or not at all. | Check these items in Tally for missing purchase entries. |
| G4 `cost_coverage_low` | **Only {p}% of your sales are for items with a known cost.** | Enter the purchase, or the opening value, for items that have none. |
| `check_failed` (others) | **We could not confirm our {area} figures against Tally yet.** | We are looking into it. We show them only once they match. |
| `too_old` | **Tally last synced on {date}.** We hide figures older than 48 hours. | Open Tally on the computer with the connector and check the internet. |
| `replica_untrusted`, `replica_disconnected` | **We could not copy your data safely.** Your last figures are hidden. | We are looking into it. |
| `not_yet_pulled`, `not_yet_mapped`, `no_tally_sync` | **Your data is on its way.** | Nothing to do. |

`p` is capped at 100. After any fix: "We check again after your next Tally sync." Not-applicable gates give one plain line ("No credit sales in the last 6 months, so there is nothing overdue to show"). G2 is never shown.

### Consent (`/consent`)
Full text from the server, then "I agree, start copying" and "Not now". No tick box. Until the text has loaded, the button is disabled. After agreeing: Data connection, with "Thank you. The first copy usually takes a few minutes."
- **Owner, linked, no consent:** Today shows the button "Check your Tally connection" (A1-2). Data connection then shows one card, "Let us read your Tally data", with "Read and decide".
- **Not the owner:** "Ask the owner of {business} to allow access." No button.
- **Unreviewed text, real business:** "We are still preparing this step. We will contact you."
- **Old version:** the text reloads with "The text was updated. Please read it again."

### Withdraw
A sheet: "Withdraw consent for {business}? All figures disappear now, and we delete our copy within a day. The connector's own copy is separate: write to {contact}." Buttons: "Keep my data" (first focus), "Withdraw and delete". After it: "Deleting our copy", then "Our copy was deleted on {date}" and "Give consent again".

### Other states
Loading: page header and "Loading". Error: "We couldn't load this. Try again." Nothing old is shown as current. No link: "Tally is not connected yet. We will set this up with you." No access: as on Today. The page refreshes like Today: every 5 minutes and on return to the app.

## Non-functional
- Names from `data_problems` are kept in memory only and cleared on sign-out. They are never in a URL, a log or an error report.
- `{contact}` is a public app setting. If it is empty, the consent button is not shown (A1-5).
- Withdrawal needs no network call to the source, so it works while the source is down.

## Test strategy
| AC | Test |
|---|---|
| 1, 5, 6 | pgTAP `09_consent_test`: end to end with the test source through the pull, mapping and metrics jobs |
| 2, 3, 4, 10 | pgTAP `09_connection_access_test`: every role and function; two sessions agree at once |
| 7, 8, 11, 12 | Jest on the screen logic, with codes read from the migrations; screen tests for every state |
| 9 | pgTAP `09_data_problems_test` on Company M with variants |
| 13 | Playwright with axe at two widths; TalkBack by hand |
| 14 | pgTAP speed test on the large company of 04a |
| 15 | the existing suite, unedited |

End to end in the browser: agree, see the state, withdraw, see it deleted. It uses its own test business and never the sample company.

## Shared parts (small first pull request, agreed with step 7)
No migration, so it does not wait for the schema lock.
- **Page header:** a title and an optional freshness line. Its back control always goes to Today, also when the page was opened by its address and there is no history. Android back does the same.
- **Menu:** a list that takes further entries, so steps 6 and 7 each add one without editing the others. "Classic dashboard" comes first, as in the PRD. An entry appears only when its page exists.
- **Focus:** the page title gets focus on open, as Today's title does.

## Existing code affected
`TodayScreen` (link or button), `AppMenu` items, two new routes, `packages/shared` types and texts. A new admin script `setup-business.sql` creates a business, its owner and its link without consent. `link-tally-company.sql` stays for the sample only and refuses on production.

## Proposed architecture changes (when 04b holds the lock)
The app may write, but only through named definer functions that check the owner; role `consent_writer`; consent wording is versioned in the database and needs a legal review before a real business can agree.

## Risks
- **Overdue money jumps after a fix,** and differs from Tally's own report, which leaves old bills undated. [Likely] The text says so beforehand.
- **The trial in C3 shows tracking is unsafe to switch on.** Then the text stays, and step 3 needs a rule for older entries.
- **Failing checks we cannot explain** all read "We are looking into it". Someone on our side must then look. R1 has no alert for this; the nightly check covers the sample company only.
- **Clash on Today** with steps 5b and 6. The change there is one link or button. Order is agreed in the plan.

## Decisions for Raja (approving this spec accepts them)
- **D1** C1 to C3 above.
- **D2** We promise to stop the connector and delete its copy **within 7 days** of a request. Someone must do this by hand.
- **D3** The two promises in the consent text, "we do not sell or share" and "only our staff to run and repair", are company promises, not only software ones.

## Out of scope
As in the intent.
