# Draft consent wording, version `tally-v1` (04b)
Status: **draft for a lawyer. Not reviewed. Must not be shown to a real business.** · 2026-12-25
The app shows the text below the line. `{business}` and `{contact}` are filled in by the app. Facts were checked against the code; the notes at the end say what is still open.

---
## Let AI Business Advisor read your Tally data

**What we copy**
From {business} in TallyPrime: vouchers (date, number, type, party, amounts), bills and credit periods, ledgers and groups with balances, and stock items with quantities and values. This includes your customers' and suppliers' names as written in Tally.

**What we do not copy**
Narration, phone numbers, addresses, bank account numbers and full GST numbers. We keep only the 2-digit state code of a GST number. If you typed such details into a ledger or item name, they come with the name.

**Why**
To check that our figures match Tally, and to show you figures, a health score and advice about your business. We do not sell your data, use it for advertising or share it with lenders.

**We only read**
We never change anything in Tally, and we never contact your customers.

**Where it is kept, and who can see it**
In a database in Mumbai, India. You see it, and so does anyone you add to your business. Our own staff can open it, only to run and repair the service. For the same work we use Claude, an AI tool made by Anthropic. It can also open your data, and what it reads is sent to Anthropic and may be handled outside India.

**How long**
Until you withdraw. You can withdraw at any time in ☰ → Data connection. All figures disappear from the app at once. We then delete our copy, usually within 10 minutes and always within a day. Backups are deleted as they expire.

**One more copy**
The connector on your computer sends Tally data to a separate database first. Withdrawing here does not stop the connector or delete that copy. Write to {contact} and we will do both within 7 days.

**What we keep afterwards**
A record that you agreed and withdrew, with the times, and a log of each copy run, without names or amounts.

**Questions or complaints:** {contact}

Button: **I agree, start copying** · Second button: **Not now**
---

## Notes for the lawyer
1. Is agreement by the owner enough, or is a processing contract needed too? The data is mostly about the business's customers and suppliers.
2. We delete on withdrawal. Does any rule require us to keep data or logs for a year?
3. Must the notice be available in other Indian languages from the start?
4. Is "7 days" for the connector's copy acceptable?
5. Does the person who agrees need to confirm that they may act for the business?
6. We use Claude (Anthropic) to run and repair the service, and it can reach the production database, including the names of customers and suppliers. Is Anthropic then our data processor? Which contract terms do we need with them, is handling outside India allowed, and is the sentence in the notice enough, or does it need its own consent?

## Facts still to confirm before use
- The contact address comes from the app build, not from the stored text. Before the reviewed version is published, write the final address into the wording itself, so that what an owner agreed to never depends on a build.
- How many days backups are kept. It depends on the production database plan, and the final text must state it.
- `{contact}`: chosen by Raja on 2026-12-25; a setting, not stored in this public repository. The reviewed wording holds the final address itself. Changing it later means a new version of the wording by a migration. Earlier agreements stay on record with their version, so the old address must keep working or forward. Question for the lawyer: must existing owners be told of a new address, or agree again?
- "Our own staff" and "do not share": Raja must confirm that these are true of the company, not only of the software.
- Claude's access (Raja's decision, 2026-12-25: production stays in an organisation that Claude is connected to). Confirm before use: which Anthropic plan and terms apply, how long Anthropic keeps what Claude reads, whether it may be used for training, and where it is handled. "May be handled outside India" is a cautious assumption, not a checked fact.
- The connector's own list of what it sends is not in this repository. We checked only what we copy from its database. What it collects may be wider, so this text may need to say more.
