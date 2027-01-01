# Spec: Owners and delegates add people (10)
Intent: ./intent.md · Status: draft. Being built on dev since 2026-12-28 on the recommendations below, under Raja's message of that day ("proceed with development with your default recommendation"). **Raja has not signed off this plan.**

## Who may do what
| | Owner | Delegate |
|---|---|---|
| See figures, health, cards, insights, data problems | yes | yes |
| Mark cards done or dismissed, answer "feels right?", set the business type | yes | yes |
| Add a delegate | yes | yes, and the owner is emailed |
| Cancel an open invitation | any | only their own |
| Remove a delegate | yes | no; may leave themselves |
| Give or withdraw consent | yes | **no**, sees its state only |
| Remove or replace the owner | no (platform admin) | no |

## How it works
1. **Add.** The owner or delegate opens People, enters an emailed code from the last 10 minutes, and types the new person's email.
2. **Code.** The app shows an 8-digit code once, to read out. The same rules as for an owner: 14 days, five tries, bound to that email.
3. **Notice.** When a delegate invites, the owner is emailed first. The code works only once that email is accepted for sending.
4. **Join.** The person signs in with that email and enters the code on the same screen as an invited owner.
5. **Remove.** The owner removes a person after one question. It takes effect at the next request.

## Acceptance criteria
- **AC-1** A delegate reads everything an owner reads, for their business only.
- **AC-2** A delegate can tap cards, answer feedback and set the business type; the event stores who did it.
- **AC-3** A delegate cannot give or withdraw consent, or answer "Is this your company?". The database refuses, not only the screen.
- **AC-4** Owner and delegate can invite a delegate. Without an emailed code from the last 10 minutes it is refused.
- **AC-5** Refused: an email that belongs to any business, an admin's email, an email with an open invitation, a business without open consent, more than 10 delegates and open invitations together, and more than 20 tries a day per business, refused ones included.
- **AC-6** An invitation made by a delegate cannot be used before the notice to the owner was sent. It names the inviter and the new person, and holds no code or figure. With two owners, both get it.
- **AC-7** If the inviter is removed or leaves, their open invitations end.
- **AC-8** Only the owner can remove a delegate. A delegate can leave. Nobody can remove an owner here.
- **AC-9** After a removal every read and action of that person is refused at once.
- **AC-10** When consent is withdrawn, delegates see no figures, as the owner does, and open invitations end. They stay on the list, so agreeing again does not mean inviting everyone again.
- **AC-11** When a platform admin removes the last owner, all delegates and open invitations of that business end too. The invitations are deleted, so a new owner starts with an empty list and sees no email of before.
- **AC-12** The People page shows email, role, who added them and when. Other roles and other businesses see nothing of it.
- **AC-13** Emails of people removed, and of ended invitations, are deleted after 30 days. The access log keeps ids only. The person's sign-in account is not deleted by this; that is done by hand on request, as for owners.
- **AC-14** Every state renders; keyboard, TalkBack, 200% text, 44 × 44 targets, axe.

## Data model (schema lock)
- `app.member_role` gains `delegate`, in a migration of its own (`20261228001001`). Everything else is in `20261228001002_people.sql`.
- **Reading:** `app.is_member` lets a delegate pass wherever an accountant may. That is every function the owner and the accountant read by, so none of those 12 functions changes. No function admits the accountant alone.
- **Acting:** `tap_action`, `set_business_type` and the flag that offers it in `health_detail` name owner and delegate. Everything else that names only the owner stays closed, consent included.
- New table `app.person_invite` (not `company_invite`: that one needs a Tally company and a check). `membership` gains `added_by`.
- **Who may add people is one function, `app.may_add_people(role)`.** For "only the owner", take `delegate` out of it: the page and the server follow, and open invitations made by delegates end.
- New: `metrics.people`, `invite_person`, `cancel_person_invite`, `remove_person` (with one's own id: leave). Owned by `access_admin`, as in 09.
- Changed 09 functions: `claim_invitation`, `my_invitation`, `admin_invite` (refuses an email a delegate invitation is open for), `admin_remove_owner`, `admin_access` (gives the number of delegates, never who), the notice sender and the job.

## Screens
- **People** (menu, owner and delegate): list, add, code shown once, cancel, remove, leave.
- After the access code a delegate goes to Today, an owner to consent.
- **Data connection** for a delegate: consent state and problems to fix, with "Ask the owner" instead of the consent buttons.

## Security
| Threat | Answer | What remains |
|---|---|---|
| A delegate spreads access | Owner emailed before use; at most 10; owner removes at once | An owner who does not read email |
| A delegate tests which emails have the app | 20 tries a day per business, each logged with who tried; the answer does not say why an email is refused | Up to 20 yes or no answers a day |
| Someone at an unlocked phone adds themselves | Emailed code from the last 10 minutes | Phone and mailbox both open |
| A delegate who left the company | Owner removes them; the list shows everyone | We cannot know who left |

## Decisions for Raja (approving accepts the recommendation)
1. **May a delegate add another delegate?** Yes, as you said, with the notice before use. Safer alternative: only the owner adds delegates.
2. **When the owner withdraws consent,** people stay on the list and see nothing. Alternative: everyone is removed and must be invited again.
3. **When the last owner is removed,** delegates lose access too. Otherwise a new owner would inherit people they never chose.
4. **At most 10 people** per business.

## Before real owners use it
The notice goes to customers from our sending address, so our Amazon SES account must be allowed to send to any address (not checked). The consent wording must cover delegates and be reviewed by the lawyer.

## Test strategy
pgTAP for every row of the table above and for each function that gains the role, with a second business as a control; two-session test for removal during a claim. Jest and Playwright for the screens: owner adds a delegate, who acts and is then removed.

## Delivery
One pull request on dev. The migrations are numbered after the certification and consent ones already open.
