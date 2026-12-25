# Intent: Data connection and consent screens (04b)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-25, decision card: "Approve as recommended") · Date: 2026-12-25
Roadmap item: 04b-data-connection · Release: R1 · Moves product metric: Trust
Builds on 04a (checks and figures, live on dev), 03 (match with Tally) and 02 (consent record and deletion).

## Main finding
**Withdrawing consent in our app does not remove the owner's data everywhere.** [Certain] It deletes our copy within minutes. The Tally sync database, which the desktop connector fills, keeps its own copy, and that copy exists before the owner ever sees our consent screen. No release step covers this today. The consent text must say it plainly, and before a real business starts someone must be able to stop the connector and delete that copy on request.

## Problem
- When a check fails, the app hides the figure and gives no way forward. Many real businesses will be here: across the source, only about 6% of bill entries have a credit period (02's count), so overdue money would often stay hidden. [Certain for the count; Likely for the consequence]
- No owner can give or withdraw consent. Today an admin script records it. That is fine for our sample and not for a real business.

## Proposed outcome
1. **Data connection screen,** opened from the menu and by tapping the "Tally synced" line. It shows the company, the last Tally sync, each check with a plain result, and which figures are off because of it.
2. **What to do next** for each problem: steps in Tally when the owner can fix it, or "We are looking into it" when they cannot.
3. **Consent screen.** For a business without consent, the owner sees what we copy, why, for how long and how to stop. Nothing is copied until they agree.
4. **Withdraw consent** from the same screen, with a clear warning. Our copy and all figures are then deleted.

## Users and systems affected
Owners see and do everything. An accountant would see the checks but could not give or withdraw consent; there is no accountant login in R1. The app gets a second and third screen, and its first action that writes to the database.

## Recommendations (approving accepts them)
1. **Sort every problem into "You can fix this in Tally" or "We are looking into it".** A mismatch with Tally's totals is usually ours to investigate. Telling an owner to fix it would waste their time and cost trust.
2. **Name the customers to fix.** "62 bills have no due date" is not something an owner can act on. The screen lists up to 10 customers without a credit period or bill-by-bill tracking, most affected bills first. Setting a customer's default credit period in Tally also dates that customer's older bills that have none. [Certain, 03's rule] Overdue money can then jump, and the screen says so beforehand.
3. **The screen never promises a figure.** After a fix it says "We check again after your next Tally sync".
4. **Leave out the opening cash check (G2).** Only the cash forecast uses it, in R3, and the owner cannot confirm anything yet. Showing it as "off" would worry people for no reason.
5. **Consent is recorded by the server, for owners only,** with the wording version, person and time. Agreeing is a button with no pre-ticked box. Withdrawing takes one confirmation and no call to us.
6. **An admin can set up a business without giving consent for it.** A new setup script links the company and stops there. The current script stays for the sample only.
7. **A new wording does not stop an existing business.** It applies to new consents. Asking everyone again is a later decision.
8. **Leave out team invites.** The PRD puts them on this screen, but your approved product scope moves the accountant login to a later release. The menu item is therefore "Data connection", without "& team".
9. **Drop connector details** shown in the prototype (computer name, version, next sync time). We do not receive them.

## Success metrics (each becomes an acceptance criterion)
1. **Consent first:** for a linked business with no consent, nothing is copied from the source (test). After the owner agrees, the first copy starts at the next 5-minute run.
2. **Withdrawal:** within one run, our copy, the mapped records and every figure are gone. The consent record stays as evidence.
3. **Only the owner:** another member, another business's owner and a signed-out user can neither give nor withdraw consent (test for each).
4. **No dead ends:** every reason the checks can return has its own text and one next step. A test fails if a reason has none.
5. **Honest:** a figure hidden elsewhere is never shown as on here. Both read the same answer.
6. **Useful:** in the pilot, the owner of the first real business can say what to fix without our help. One business is an observation, not a measurement.
7. **Accessible:** status by icon and words, never colour alone; usable by keyboard and TalkBack; WCAG 2.2 AA.

## Behaviour that must not change
Sign-in, the Today header wording, and the sample company's consent and figures.

## Dependencies and order
- **Database lock:** one migration (give and withdraw consent, the customer list). It waits until step 5a releases the lock. The screens can be built and tested before that.
- **Architecture lock:** "the app only reads" changes to "and writes only through named, owner-checked functions".
- **Shared screens:** steps 5b, 6 and 7 also change Today and the menu. I recommend that a small first pull request adds the menu entries and page routes for 4b and 7, so that later work does not collide.
- **Opening bills fix:** separate work. Until it is live, this screen explains why bill figures are off for a business with opening balances, and says that we are working on it.
- **Size:** within the 2-week limit. [Likely] About 2 to 3 build steps in 2 pull requests.

## For legal review, before any real business
Drafting can go ahead without it. I will write a plain English draft for the lawyer.
- **Is this consent, or a processing agreement?** The business gives us data about its own customers. The PRD treats the business as responsible and us as its processor. A contract may be needed as well as this screen.
- **Which duties apply, and from when?** The main duties under the data protection rules, including notice and security, start on 13 May 2027. [Likely, from [a law firm's summary](https://www.barandbench.com/law-firms/view-point/meity-notifies-final-digital-personal-data-protection-rules-2025), not the rules themselves] The pilot is earlier, but its data will still be there. I recommend meeting them from the start.
- **Does immediate deletion conflict with a retention duty?** The same summary says that some data and logs must be kept for at least a year. We delete within minutes and keep only counts.
- **Does the notice need Indian languages?** Our plan has Hindi much later.

## Out of scope
Team invites and accountant login; cash forecast and its check; the opening bills fix; connector changes; pairing a new company from the app; deleting the Tally sync database's copy (needs its own decision, see Main finding); notifications when a check starts failing.

## Risks
- **The owner fixes Tally and nothing changes,** because another check also fails. Mitigation: list all problems at once.
- **Customer names appear on one more screen.** They are read for that owner only, never logged and never sent to error tracking.
- **The wording is not legally reviewed when the build ends.** Then the screen stays on dev only, and no real business starts.
- **A withdrawal by mistake** means a full new copy, usually ready within minutes, with the same history from Tally.
