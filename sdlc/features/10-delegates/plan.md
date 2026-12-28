# Plan: Owners and delegates add people (10)
Spec: ./spec.md · Status: draft. Built on dev on the recommendations, under Raja's message of 2026-12-28; not signed off by Raja · Branch: `claude/project-thread-q1uvla`

## Files that change
**T** = tester-owned; the builder never edits these.
- **Database:** `supabase/migrations/20261228001001_delegate_role.sql`, `20261228001002_people.sql`, `supabase/rollbacks/20261228001002_people.down.sql`, `packages/shared/src/database.types.ts` (generated), `packages/shared/src/today.ts`. **T** `supabase/tests/14_people_test.sql`, `14_people_race_test.sql`, one line in `13_access_admin_test.sql`.
- **App:** `app/(app)/people.tsx`, `src/features/people/{api.ts,AddPerson.tsx,PeopleScreen.tsx}`, `src/lib/roles.ts`, `copy.ts`, `navigation/menuItems.ts`, `TodayScreen`, `ActionScreen`, `TasksScreen`, `InsightsScreen`, `useConnection.ts`, `InvitationScreen`. **T** tests beside them, `e2e/people.spec.ts`, `e2e/helpers/people.ts`.
- `sdlc/product/architecture.md` (with the lock).

## Migrations
The two above. The new role is alone in the first, because a new enum value cannot be used in the transaction that adds it.

## Steps
- [x] 1. Tests for roles, invitations, notice, removal, consent, last owner (AC-1 to 11, 13).
- [x] 2. Migrations and rollback until step 1 passes; rolled back and applied again: same schema.
- [x] 3. People page and what a delegate sees (AC-12, 14).
- [x] 4a. Review and its fixes.
- [x] 4b. Raja's yes to the change of an existing test (decision card, 2026-12-28). Merge to dev; the roadmap row and both locks (now with 09) follow in a docs pull request, as for 02.
- [ ] 5. Raja's sign-off on the four decisions; then the consent wording for the lawyer.
- [ ] 6. Full regression on dev; TalkBack check on a phone.

## Risks
- **A read function added later for the accountant alone would also admit delegates.** A test lists every function that names owner and accountant and fails on a new one.
- **Rollback removes every delegate's access.** They must be invited again.

## Proof of done
| AC | Test |
|---|---|
| 1, 2, 3 | `14_people_test`, `roles.test.ts`, `people.spec.ts` |
| 4, 5 | `14_people_test`, `PeopleScreen.test.tsx` |
| 6, 7, 8, 9, 10, 11 | `14_people_test`, `14_people_race_test`, `people.spec.ts` |
| 12 | `14_people_test`, `PeopleScreen.test.tsx` |
| 13 | `14_people_test` |
| 14 | `people.spec.ts` |

## Deviations from plan
- The migration was written before its tests, not after. The tests were not seen failing first.
- One pull request instead of two: the pull request before it was still in its checks, so both parts were ready together.
- Built before the roadmap row and the locks were moved to 10, because `roadmap.md` is not changed on a feature branch. No other open feature had these files; certification (PR #76) has an earlier migration number.
- One existing test must change: `13_access_admin_test` lists exactly which of `access_admin`'s functions a signed-in person can run, and gains the four new ones. Raja allowed it on 2026-12-28 ("Yes, add the four names").

## Session log
#### architect, tester, builder (main session) · steps 1 to 3 · 2026-12-28
- Checked after the review fixes: the whole database suite, 3,061 of 3,062, the one named above failing. The browser test walks the real path: the owner adds a delegate, who adds another, who joins only after the owner's email; the delegate has no consent button, is removed, and sees nothing.
- [Uncertain] Amazon SES must accept any recipient before a real owner can be emailed. Until the owner's email is accepted, a delegate's invitation cannot be used.
- Next: step 4b.
#### reviewer (separate agent), then architect, tester, builder · step 4a · 2026-12-28
- No way found to consent as a delegate, or to use a delegate's invitation before the owner's email was accepted.
- Fixed: unlimited tries told which emails have the app; a new owner would have seen the emails invited by the last one; invitations came back when the owner withdrew and agreed again within a minute; an invitation could slip in beside a withdrawal; people who left were still named; the rollback showed delegates in the admins' log; the test that lists the accountant's functions matched only one spelling.
- Left as is: a card tap that started before a removal can still be stored up to 3 s after it, as for owners today. Five notices that keep failing hold up later ones, as in 09; matters only if Amazon refuses recipients.
