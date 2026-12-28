# Intent: Company setup by a platform admin (09)
Author: Claude (planner role) for Raja · Status: approved (Raja, 2026-12-28, decision card: "Approve as recommended") · Date: 2026-12-27
Roadmap item: 09-company-setup (new) · Release: R1 · Moves product metric: Trust
Decided by Raja on 2026-12-27: build it once Nexa works in production; Tally access opens automatically; a person at platform level gives owners access; two admins from the start; the sync app has "sync now".

## Problem
Each new company needs two scripts, in two databases, run by Raja. The Tally login script replaces the whole company list on each run, so a forgotten id cuts that company off. The setup script fails until the owner has signed in once. Nobody but Raja can do any of it, because the SQL editor opens every business's data. [Certain]

## Proposed outcome
A platform admin finds the Tally company, confirms by phone that the owner controls the Tally computer, and gives access in the app. The owner signs in, enters a code heard on the phone, confirms the company and consents. Copying then starts by itself.

## Users and systems affected
- **Platform admins** (new): two people. They manage access and see no business figures.
- **Owners:** a new code step at first sign-in, and Tally's own company name on the consent page.
- **Tally sync database:** one script, run once by Raja. The sync app does not change.

## Success metrics
1. No SQL per company after the one-time setup.
2. No company is linked without a manual sync seen by the server during the check.
3. A mistyped email gives its holder nothing.
4. Raja gets an email before any new owner can use an invitation.
5. An admin who is not a member of a business reads no figure, customer or balance of it.

## Behaviour that must not change
Nexa in production and on dev; dev's Tally login; sign-in; giving, withdrawing and giving consent again (04b); every existing test.

## Out of scope
Self-service sign-up; accountant and staff invitations; one owner with several businesses; installing the sync app; the Tally period and opening-bill checks (03c, paused); iPhone; the page in a production browser until the web app is approved for real businesses (08).

## Does not remove these blockers for the first real company
Staging with a full green run, a reviewed consent text, the accountant's certification, and the hand check that the Tally period starts on 1 April and reaches today.
