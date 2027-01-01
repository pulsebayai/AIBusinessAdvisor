# Spec: Company setup by a platform admin (09)
Intent: ./intent.md · Status: approved (Raja, 2026-12-28, decision card: "Approve as recommended") · Date: 2026-12-27 · Needs the schema lock and the architecture lock

## Findings that shaped it
- **F1 The ownership check can be enforced by the server.** The sync app stores a run with trigger `manual` when someone presses "sync now", `schedule` for its own runs and `initial` for a first sync. The row is written when the run starts, so the admin sees it within seconds. [Certain, from the sync app's code: `src/main/scheduler.ts`, `src/main/engine.ts`]
- **F2 A first sync does not count.** Installing the app causes one, whoever does it. An owner who has just installed it presses "sync now" once more.
- **F3 The list-based Tally access works.** `design/company-access.sql` was run on a local Postgres 16 with the real reader scripts: same rows visible before and after, about the same speed on 24,000 vouchers, dev's login unchanged, and every refusal below seen. [Certain locally; not run on Supabase]

## How it works
1. **Find.** The admin searches by name (3 letters or more). A company synced twice is marked.
2. **Check.** The admin starts a check and asks the owner, by phone, to press "sync now". The check passes only on a manual run started after it, within 15 minutes.
3. **Invite.** The admin enters email, business name, sector, type and state. The app shows an 8-digit code once, to read out. The invitation lasts 14 days.
4. **Notice.** The server emails Raja. Until that email is accepted for sending, the invitation cannot be used.
5. **Claim.** The owner signs in with that email and enters the code. Business, owner role and link are created together.
6. **Consent.** The page shows Tally's own company name. The owner confirms it and agrees, with a fresh code as today.
7. **Open.** Within a minute the server opens Tally access to that company. The next copy run takes it. Withdrawal closes it again.

## Acceptance criteria
**Tally side**
- **AC-1** The script takes over the production reader's current companies without typed ids. The reader sees exactly the same rows before and after.
- **AC-2** The new login can run only `find`, `verify`, `open` and `close`. It reads no table. The reader cannot change the list.
- **AC-3** `verify` is true only for a `manual` run started at or after the check began. Older, scheduled, initial and other companies' runs do not count. A check older than 15 minutes is refused. At most 10 different companies can be checked in 24 hours.
- **AC-4** `open` refuses a company that was never verified, is on dev's list (unless production already had it, as the sample company), or is the sixth in 24 hours. A company closed by a withdrawal can reopen without a new check; an unlinked one cannot.
- **AC-5** Every take-over, check (once an hour per company), verification, opening, closing and unlinking is logged with its time.
- **AC-6** After the change, `tally-reader-prod.sql` refuses to run while the list exists.

**Admin role**
- **AC-7** Every admin function refuses anyone who is not an admin, an admin without an authenticator code in the session, and a removed admin. Inviting, cancelling and removing an owner need an authenticator code entered in the last 10 minutes.
- **AC-8** An admin gets no rows from any figure, health, action, insight or data-problem function of a business they do not belong to.
- **AC-9** An admin cannot be added, changed or removed through the app. The script that adds one refuses a person without a verified authenticator.
- **AC-10** Every invitation, notice, claim, failed code, cancellation and removal is logged with who and when. No API role can change or delete the log.

**Invitation**
- **AC-11** An invitation needs a passed check by the same admin in the last 30 minutes, for that company, used once.
- **AC-12** It is refused for an admin's own email, any admin's email, an email that already belongs to any business in the app, the sample included, and a company that is linked or has an open invitation.
- **AC-13** It can be claimed only by a user whose confirmed email matches, with the right code, before it expires, after the notice was sent. Five wrong codes end it. Every refusal gives the same message.
- **AC-14** Two simultaneous claims create one business. A failed claim creates nothing.
- **AC-15** The code is stored only as a hash and appears in no log. An unclaimed invitation's email is deleted 30 days after it ends.

**Notice**
- **AC-16** The notice says which admin invited which company, with no code, figures or owner email. If sending fails, it is retried each minute and the page says "waiting for the notice".

**Consent and access**
- **AC-17** The consent page shows Tally's company name beside the business name. The owner must confirm "This is my company" first. "Not my company" records nothing and tells the admins.
- **AC-18** Access opens only while consent is open, and closes within two minutes of withdrawal or unlinking. Withdrawing and agreeing again still works (04b AC-6).
- **AC-19** Removing the last owner withdraws the consent, so our copy is deleted as today. Another owner can then be invited to the same business, with a new check.
- **AC-20** Nexa keeps working in production through the change, with no new consent.

**Screens**
- **AC-21** The admin page appears only for admins. Others who open its address see the "not available" page.
- **AC-22** Every state below renders. Keyboard, TalkBack, 200% text and 44 × 44 targets work; axe finds no violation.

## Data model (advisor core)
| Table (`app`, no API access) | Holds |
|---|---|
| `platform_admin` | user, added and removed times. Written only by Raja's script |
| `company_check` | admin, company, started, passed, used |
| `company_invite` | email, company id, Tally name, business details, code hash, wrong tries, created by, expires, notified, claimed, cancelled; optional existing business (AC-19) |
| `access_log` | append-only: time, person, action, company, business, invitation |

- **Role `access_admin`** (no login): owns the functions below. It has `replica_dblink` for the new Tally login and no right on `src_tally`, `cdm` or any figure table.
- **Secrets in Vault:** `aiba_access_dsn` (the new Tally login) and `aiba_notice` (email sending key, sender, Raja's address). `src_tally.source_dsn` reads only names starting `tally_`, so the copy job cannot read either.
- **Job `aiba-access` every minute:** sends waiting notices; opens a linked company with open consent; closes one without; deletes old emails. It works from state, like the other jobs, so a missed tick loses nothing.

## Interfaces (Data API, schema `metrics`, signed-in users)
| Function | Who | Returns |
|---|---|---|
| `admin_state()` | anyone | is admin, authenticator set up, code fresh |
| `admin_find(text)` | admin | id, Tally name, books start, last sync, twin, linked |
| `admin_start_check(company)` / `admin_check(check)` | admin | check id / waiting, passed, expired |
| `admin_invite(check, email, name, sector, type, state)` | admin, fresh code | invitation and one-time code |
| `admin_access()` | admin | invitations, businesses with owner emails, consent state, last 100 log rows |
| `admin_cancel(invite)`, `admin_remove_owner(business, user)` | admin, fresh code | new state |
| `my_invitation()` | anyone | whether one waits for my email (no company name) |
| `claim_invitation(code)` | anyone | business id |
| `consent_company(business)` | owner | Tally company name |
| `reject_company(business)` | owner | recorded |

Errors carry a fixed word and name no one. Codes `AIB81` to `AIB89`.

## Screens
- **Platform access** (`/platform`, menu entry for admins): set up the authenticator; enter its code; search; check with a live "Waiting for sync now" state and the words to say on the phone; details; the one-time code; the list of businesses and invitations; the log.
- **Enter your access code:** replaces "No business linked yet" when an invitation waits for the signed-in email. States: waiting for notice, wrong code, ended, no connection.
- **Consent page:** a first card, "Your Tally company: …", with "This is my company" and "Not my company".

## Security
| Threat | Answer | What remains |
|---|---|---|
| Admin's email account is stolen | Authenticator code for everything | Both stolen together |
| An admin gives a friend access | Manual sync on the real computer; notice to Raja before use; log | Someone helped by a person at that computer |
| Production database is taken over | `open` needs a real manual sync seen by the Tally side; 10 companies checked and 5 opened a day, all logged there | Whoever controls it can read company names, reopen companies verified or withdrawn earlier, and open one whose owner happens to press "sync now" while it is being checked |
| Email typed wrongly | Code read out on the phone; five tries | None known |
| Accountant with the Tally computer poses as the owner | Call a number already trusted | Not provable by software |

## Decisions for Raja (approving accepts the recommendation)
1. **The notice email is sent by the database,** through the existing Amazon SES account, with a key that can only send. It needs one more network extension, `http`, in a private schema like `dblink`. The alternative, an Edge Function, would need a Supabase deploy token in GitHub that reaches your other products too.
2. **The invitation waits for the notice.** If email sending is broken, no one can be added until it is fixed. That is deliberate.
3. **No way round the manual sync.** If the owner cannot press "sync now", the company cannot be added.
4. **Try it in production first with a test Tally company of your own.** Dev only has Nexa, which has no sync app, so the live Tally step cannot be tried there. Local tests cover it with made-up data.

## Raja's one-time steps after release
Run the Tally script and set the new login's password; store two Vault secrets; create the send-only SES key; turn on authenticator apps in production's sign-in settings; both admins set up their authenticator in the app; run the admin script for both.

## Test strategy
AC-1 to 6: pgTAP on the Tally stub, with sync runs added to its data. AC-7 to 20: pgTAP, including two-session tests for AC-14. The email call is replaced by a local stub address; one real email on production's first use. AC-17, 21, 22: Jest and Playwright, with a real authenticator code generated in the test. All join the regression suite. Smoke-safe: signed-out calls to each admin function are refused.

## Proposed architecture changes
New role, tables, job and extension as above; "platform admin" added to the permissions model; the production Tally reader's list becomes a table; local and dev sign-in settings turn authenticator apps on.

## Risks
- **`http` and SES signing from SQL is untried here.** Plan step 1 proves it before anything depends on it. If it fails, the Edge Function is the fallback and comes back to Raja.
- **Between consent and the first copy,** a pull may run before access opens. Today then says "being checked" for up to 5 minutes.
- **Losing the authenticator phone** locks an admin out. Raja resets it in the Supabase dashboard.
