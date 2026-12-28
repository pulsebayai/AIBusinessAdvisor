# Consent wording, version `tally-v2` (04b)
Status: **prepared, not published. The lawyer's approval of this exact text is not confirmed yet.** · 2026-12-28
Replaces `tally-v1` (consent-text.md). `{business}` is filled in by the app. `{contact}` is written into the text when the migration is made: `node scripts/admin/consent-text-sql.mjs <this file> --contact <address>`.

---
## Let AI Business Advisor read your Tally data

**What we copy**
From {business} in TallyPrime: vouchers (date, number, type, party, amounts), bills and credit periods, ledgers and groups with balances, and stock items with quantities and values. This includes your customers' and suppliers' names as written in Tally.

**What we do not copy**
This app does not copy narration, phone numbers, addresses, bank account numbers or full GST numbers. We keep only the 2-digit state code of a GST number. If you typed such details into a ledger or item name, they come with the name. The connector's separate copy can hold these details: see "One more copy".

**Why**
To check that our figures match Tally, and to show you figures, a health score and advice about your business. We do not sell your data, use it for advertising or share it with lenders.

**We only read**
We never change anything in Tally, and we never contact your customers.

**Where it is kept, and who can see it**
In a database in Mumbai, India. You see it, and so do people you add to your business, and people added by someone you have given that right. Our own staff can open it, only to run and repair the service. For the same work we use Claude, an AI tool made by Anthropic. It can also open your data, and what it reads is sent to Anthropic and may be handled outside India.

**How long**
Until you withdraw. You can withdraw at any time in ☰ → Data connection. All figures disappear from the app at once. We then delete our copy, usually within 10 minutes and always within a day. Backups are kept for 7 days and then deleted.

**One more copy**
The connector on your computer sends Tally data to a separate database first. That copy holds more than this app does. It has every detail stored in each voucher, including narration, and your customers' and suppliers' full GST numbers. It can include addresses, phone numbers and bank details. The TallySync web portal uses it to show your books and prepare alerts. Withdrawing here does not stop the connector or delete that copy. Write to {contact} and we will do both within 7 days.

**What we keep afterwards**
Your sign-in email and business name, a record that you agreed and withdrew, with the times, a log of who was given access to your business and when, with an email notice to our own team, and a log of each copy run, without customer or supplier names or amounts.

**Questions or complaints:** {contact}

Button: **I agree, start copying** · Second button: **Not now**
---

## Before this is published
1. The lawyer has approved this text, not only the draft of 25 December.
2. Raja has confirmed the open facts: the connector's database and web portal, who can open the data, the Claude account, the backup setting and who handles a deletion request.
3. The lawyer has seen what company setup (09) keeps, and said whether its access logs need an end date.
4. Raja has agreed that the contact address may stand in this public repository.

Publishing and marking as reviewed are two migrations. The first offers the text to the sample business only. The second sets `reviewed_by_ref` and `reviewed_on`, which lets a real business agree.
