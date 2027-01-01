# Intent: Owners and delegates add people (10)
Author: Claude (planner role) for Raja · Status: draft (being built on dev on recommendations; not signed off by Raja) · Date: 2026-12-28
Roadmap item: 10-delegates (new) · Release: R1 · Moves product metric: Habit
Decided by Raja on 2026-12-28: the owner and a delegate such as the CFO both add people, see everything and act; only the owner consents; the owner is told of every person a delegate adds and can remove them; only the owner removes a delegate; a delegate never removes or replaces the owner.

## Problem
One login per company. An owner who wants the CFO to act on the cards must share their own email code, and with it the right to consent. Nobody can then tell who did what. [Certain]

## Proposed outcome
The owner adds a delegate from the app in two minutes, without us. Each person has their own login, each action carries their name, and access ends the moment it is taken away.

## Users and systems affected
- **Owners:** a new page, People. An email whenever a delegate adds someone.
- **Delegates** (new role): everything an owner sees and does, except consent and removing people.
- **Platform admins:** see how many people a business has, not who. Removing the last owner removes the delegates too.
- **Consent wording:** must say that people the owner adds see the data, and what we keep about them.

## Success metrics
1. A delegate is added without a platform admin.
2. The owner's notice is sent before anyone added by a delegate can enter.
3. After removal, the next request is refused.

## Behaviour that must not change
Sign-in, the owner's invitation (09), giving and withdrawing consent (04b), and what accountants and sales staff can see.

## Out of scope
Adding accountants and sales staff; one person in several businesses; different rights per delegate; delegates replacing an owner.

**The main limit:** the app shows one business per person. An outside accountant or CFO who serves several clients cannot be added to a second one until that changes. That would be its own feature.
