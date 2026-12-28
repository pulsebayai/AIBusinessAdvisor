# Spec: Owners and delegates add people (10)
Intent: ./intent.md · Status: draft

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
- **AC-5** Refused: an email that belongs to any business, an admin's email, an email with an open invitation, a business without open consent, and more than 10 delegates and open invitations together.
- **AC-6** An invitation made by a delegate cannot be used before the notice to the owner was sent. It names the inviter and the new person, and holds no code or figure. With two owners, both get it.
- **AC-7** If the inviter is removed or leaves, their open invitations end.
- **AC-8** Only the owner can remove a delegate. A delegate can leave. Nobody can remove an owner here.
- **AC-9** After a removal every read and action of that person is refused at once.
- **AC-10** When consent is withdrawn, delegates see no figures, as the owner does, and open invitations end. They stay on the list, so agreeing again does not mean inviting everyone again.
- **AC-11** When a platform admin removes the last owner, all delegates and open invitations of that business end too. A new owner starts with an empty list.
- **AC-12** The People page shows email, role, who added them and when. Other roles and other businesses see nothing of it.
- **AC-13** Emails of people removed, and of ended invitations, are deleted after 30 days. The access log keeps ids only.
- **AC-14** Every state renders; keyboard, TalkBack, 200% text, 44 × 44 targets, axe.

## Data model (schema lock)
- `app.member_role` gains `delegate`, in a migration of its own.
- `company_invite.role` accepts `delegate`; for these, business is required and the company check is not used. `membership` gains `added_by`.
- 14 functions that check owner and accountant also accept `delegate`; `tap_action` and `set_business_type` accept owner and delegate. Consent functions stay as they are.
- New: `metrics.people`, `invite_person`, `cancel_person_invite`, `remove_person`, `leave_business`. Owned by `access_admin`, as in 09. Changed: `claim_invitation`, `admin_remove_owner`, the notice sender (to the owner's address, read at sending).

## Screens
- **People** (menu, owner and delegate): list, add, code shown once, cancel, remove, leave.
- **Data connection** for a delegate: consent state and problems to fix, with "Ask the owner" instead of the consent buttons.

## Security
| Threat | Answer | What remains |
|---|---|---|
| A delegate spreads access | Owner emailed before use; at most 10; owner removes at once | An owner who does not read email |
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
Two pull requests on dev: database, then screens. Migrations after the certification and consent ones already open.
