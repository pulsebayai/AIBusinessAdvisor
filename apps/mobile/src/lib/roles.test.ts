/** 10 (AC-1, 2, 12): what the screens offer each role. */
import { maySeeFigures, maySeePeople, mayAct } from './roles';

it.each([
  ['owner', true, true, true],
  ['delegate', true, true, true],
  ['accountant', true, false, false],
  ['sales_staff', false, false, false],
  [undefined, false, false, false],
  [null, false, false, false],
])('%s', (role, figures, act, people) => {
  expect([maySeeFigures(role), mayAct(role), maySeePeople(role)]).toEqual([figures, act, people]);
});
