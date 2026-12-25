import { readFileSync } from 'node:fs';

import type { Page } from '@playwright/test';

import {
  COLLECT,
  MARGIN,
  SUPPLIER,
  WHY,
  done,
  entriesKey,
  entryRow,
  entryRows,
  hidden,
  localActionBusiness,
  localActionEvents,
  routeActions,
  type Row,
} from './helpers/actions';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE, editSession, mintSession, uniqueEmail, type StorageState } from './helpers/users';

// 06b PR-D step 4 (tests first): the "Why?" page of a card on the web build (AC-11, 12, 13, 17, 18). The stubbed tests
// answer every call with page.route (helpers/actions.ts), so they write nothing and run the same locally and on hosted
// dev. Texts and choices are those of apps/mobile/src/features/actions/ActionScreen.test.tsx (P1 to P11): rows are
// buttons named by the party or item, holding the exact amount and the whole-percent share; the rest row is
// "{n} other suppliers"; entries are items whose label holds date, voucher, bill, due date and amount.
// The last test (@local-only, never on hosted) taps for real on the CI-local database, on its own test business.

const SUPPLIER_TITLE = 'Decide which supplier bills to pay first';
const MARGIN_TITLE = 'Find out why your margin fell';
const SHARMA = /^Sharma Traders \(test\)/;
const B1 = WHY[SUPPLIER.id as string][0].subject_id;
const title = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });
const button = (page: Page, name: string | RegExp) =>
  page.getByRole('button', typeof name === 'string' ? { name, exact: true } : { name });
const entries = (page: Page) => page.getByLabel(/Purchase P-\d{3}/);
const pageWhy = (bodies: unknown[]) => bodies.filter((b) => (b as { p_limit?: number }).p_limit === 20);
const focusedText = (page: Page) => page.evaluate(() => document.activeElement?.textContent ?? '');

test.describe('the "Why?" page, with fixed answers', () => {
  test.use({ storageState: STATE.owner });

  test('AC-12: from Today "Why?" opens the rows with their shares; back goes to Today', async ({ page, secrets }) => {
    for (const s of ['Sharma Traders', '1820000', '18,20,000', '4709245', SUPPLIER.id as string, B1 as string]) secrets.add(s); // AC-18
    const ctl = await routeActions(page, [SUPPLIER, COLLECT]);
    await openToday(page);
    await button(page, /^Why\?/).first().click();
    await expect(page).toHaveURL(/\/action\/supplier-bills$/);
    await expect(title(page, SUPPLIER_TITLE)).toBeVisible();
    await expect(title(page, 'What makes up this amount')).toBeVisible();
    const sharma = button(page, SHARMA);
    await expect(sharma).toHaveAttribute('aria-label', /₹18,20,000/);
    await expect(sharma).toHaveAttribute('aria-label', /\b39%/);
    await expect(sharma).toHaveAttribute('aria-expanded', 'false');
    await expect(page.getByText('9 other suppliers', { exact: true })).toBeVisible();
    await expect(page.getByLabel(/^9 other suppliers/)).toHaveAttribute('aria-label', /\b25%/);
    await expect(button(page, /^9 other suppliers/)).toHaveCount(0);
    expect(pageWhy(ctl.whyBodies)).toEqual([{ p_action_id: SUPPLIER.id, p_limit: 20 }]);

    await button(page, 'Back to Today').click();
    await expect(page).toHaveURL(/\/$/);
    await expect(title(page, BUSINESS.nexa)).toBeVisible();
  });

  test('AC-17: opened by its address, the title has focus; the address holds the card type only', async ({ page }) => {
    await routeActions(page, [SUPPLIER]);
    await page.goto('/action/supplier-bills');
    await expect(title(page, SUPPLIER_TITLE)).toBeFocused();
    await expect(page).toHaveURL(/\/action\/supplier-bills$/);
  });

  test('AC-13: a row opens its entries, 50 at a time, with "Opening balance" and "No number in Tally"', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER]);
    ctl.entries[entriesKey(SUPPLIER.id, B1)] = [
      entryRow(0, { entry_date: '2026-03-31', voucher_type: null, voucher_number: null, bill_name: 'OB-17' }),
      entryRow(0, { voucher_type: 'Sales', voucher_number: null, bill_name: 'S-9' }),
      ...entryRows(58),
    ];
    await page.goto('/action/supplier-bills');
    await button(page, SHARMA).click();
    await expect(button(page, SHARMA)).toHaveAttribute('aria-expanded', 'true');
    await expect(entries(page)).toHaveCount(48);
    await expect(page.getByLabel(/Opening balance/)).toHaveAttribute('aria-label', /31 Mar 2026/);
    await expect(page.getByLabel(/No number in Tally/)).toHaveAttribute('aria-label', /Sales/);
    await expect(page.getByText(/Opening balance/).first()).toBeVisible();
    await expect(page.getByLabel(/Purchase P-001/)).toHaveAttribute('aria-label', /24 Oct 2026.*Bill B-001.*Due 23 Nov 2026.*₹10,001/);
    await button(page, /^Show more/).click();
    await expect(entries(page)).toHaveCount(58);
    await expect(button(page, /^Show more/)).toHaveCount(0);
    expect(ctl.entryBodies).toEqual([
      { p_action_id: SUPPLIER.id, p_subject_id: B1, p_limit: 50, p_offset: 0 },
      { p_action_id: SUPPLIER.id, p_subject_id: B1, p_limit: 50, p_offset: 50 },
    ]);
    await expect(page).toHaveURL(/\/action\/supplier-bills$/); // AC-18: opening a row changes no address
  });

  test('AC-13: a failed entries request can be tried again', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER]);
    ctl.entries[entriesKey(SUPPLIER.id, B1)] = entryRows(3);
    ctl.entriesFail = true;
    await page.goto('/action/supplier-bills');
    await button(page, SHARMA).click();
    await expect(page.getByText("We couldn't load these entries.", { exact: true })).toBeVisible();
    ctl.entriesFail = false;
    await button(page, 'Try again').click();
    await expect(entries(page)).toHaveCount(3);
  });

  test('AC-12: rows that still do not add up after one more try read "These figures are being updated"', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER]);
    ctl.why[SUPPLIER.id as string] = WHY[SUPPLIER.id as string].slice(0, 2); // the rest row is missing
    await page.goto('/action/supplier-bills');
    await expect(page.getByText('These figures are being updated', { exact: true })).toBeVisible();
    await expect(button(page, SHARMA)).toHaveCount(0);
    expect(ctl.actionBodies).toHaveLength(2);
    expect(pageWhy(ctl.whyBodies)).toHaveLength(2);
  });

  test('AC-12: an estimate card reads per month; an improved item reads "+"', async ({ page }) => {
    await routeActions(page, [MARGIN]);
    await page.goto('/action/margin-fall');
    await expect(title(page, MARGIN_TITLE)).toBeVisible();
    await expect(page.getByText('₹40,000 less profit a month', { exact: true })).toBeVisible();
    await expect(page.getByText('+₹3,000 a month', { exact: true })).toBeVisible();
    await expect(page.getByText('Some items improved, which lowers the total.', { exact: true })).toBeVisible();
  });

  test('"How this is worked out" opens the rule', async ({ page }) => {
    await routeActions(page, [SUPPLIER]);
    await page.goto('/action/supplier-bills');
    const how = button(page, 'How this is worked out');
    await expect(how).toHaveAttribute('aria-expanded', 'false');
    await how.click();
    await expect(how).toHaveAttribute('aria-expanded', 'true');
    await expect(page.getByText(/^Appears when the cash rating is Watch or Act now\./)).toBeVisible();
  });

  test('AC-7: Done on the page saves, then shows the result with Undo and moves focus to it', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER]);
    await page.goto('/action/supplier-bills');
    ctl.taps.push({ state: 'done', then: [done(SUPPLIER)] });
    await button(page, /^Done/).click();
    await expect(page.getByText('Marked done. We will check Tally until Tue 5 Jan.', { exact: true })).toBeVisible();
    await expect(button(page, /^Undo/)).toBeVisible();
    expect(await focusedText(page)).toContain('Marked done. We will check Tally until Tue 5 Jan.');
    expect(ctl.tapBodies).toHaveLength(1);
    expect(ctl.tapBodies[0]).toMatchObject({ p_action_id: SUPPLIER.id, p_tap: 'done' });
    await expect(page).toHaveURL(/\/action\/supplier-bills$/);
  });

  test('AC-4: a hidden card gives its reason only', async ({ page }) => {
    const ctl = await routeActions(page, [hidden(SUPPLIER, 'too_old')]);
    await page.goto('/action/supplier-bills');
    await expect(page.getByText('Waiting for Tally to sync again', { exact: true })).toBeVisible();
    await expect(title(page, 'What makes up this amount')).toHaveCount(0);
    await expect(button(page, /^Done/)).toHaveCount(0);
    expect(pageWhy(ctl.whyBodies)).toEqual([]);
  });

  test('AC-11: the accountant reads the rows, nothing to tap', async ({ page }) => {
    await routeActions(page, [SUPPLIER], 'accountant');
    await page.goto('/action/supplier-bills');
    await expect(button(page, SHARMA)).toBeVisible();
    await expect(button(page, /^(Done|Dismiss|Undo)/)).toHaveCount(0);
  });

  const away: [string, string, Row[]][] = [
    ['an unknown address', '/action/nothing-here', [SUPPLIER]],
    ['a type with no open card', '/action/supplier-bills', [COLLECT]],
  ];
  for (const [name, path, rows] of away) {
    test(`${name} goes back to Today`, async ({ page }) => {
      await routeActions(page, rows);
      await page.goto(path);
      await expect(title(page, BUSINESS.nexa)).toBeVisible();
      await expect(page).toHaveURL(/\/$/);
    });
  }
});

test('signed out: the page asks for sign-in', async ({ page }) => {
  await page.goto('/action/supplier-bills');
  await expect(title(page, 'Sign in')).toBeVisible();
});

// ---------------------------------------------------------------- real taps, local database only

const IST_MS = (5 * 60 + 30) * 60 * 1000;
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
/** The IST day `plus` days from now, as the cards write it: "Tue 5 Jan". */
const istDay = (plus: number) => {
  const d = new Date(Date.now() + IST_MS + plus * 86_400_000);
  return `${DAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}`;
};

test('an owner marks a card done, undoes it and dismisses it, against the real database', { tag: '@local-only' }, async ({ browser, baseURL, secrets }) => {
  const email = uniqueEmail('actions');
  secrets.add(email);
  const { actionId, businessName } = await localActionBusiness(email);
  secrets.add(actionId);
  const session = await mintSession(email);
  const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as Exclude<StorageState, undefined>, () => session);
  const context = await browser.newContext({ storageState: state, baseURL });
  const page = await context.newPage();

  await page.goto('/');
  await expect(title(page, businessName)).toBeVisible();
  await page.goto('/action/supplier-bills');
  await expect(title(page, SUPPLIER_TITLE)).toBeVisible();
  await expect(page.getByText('₹8.0L', { exact: true }).first()).toBeVisible();
  // 06a's "Why?" with no listed supplier: one rest row that is the whole amount, so it adds up.
  await expect(page.getByText('Everything else', { exact: true })).toBeVisible();

  await button(page, /^Done/).click();
  await expect(page.getByText(`Marked done. We will check Tally until ${istDay(14)}.`, { exact: true })).toBeVisible();
  await button(page, /^Undo/).click();
  await expect(button(page, /^Done/)).toBeVisible();
  await button(page, /^Dismiss/).click();
  await button(page, 'Not relevant').click();
  await expect(page.getByText(`Hidden until ${istDay(30)}.`, { exact: true })).toBeVisible();
  // Saved, not only shown: Today, loaded afresh, has the same answer.
  await page.goto('/');
  await expect(page.getByText(`Hidden until ${istDay(30)}.`, { exact: true })).toBeVisible();

  expect(localActionEvents(actionId)).toBe('shown,done,undone,dismissed');
  await context.close();
});
