import type { Page } from '@playwright/test';

import { COLLECT, MARGIN, SUPPLIER, closed, done, hidden, routeActions, type Row } from './helpers/actions';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE } from './helpers/users';

// 06c PR-E step 2 (tests first): All tasks on the web build (AC-1, 2, 3, 12, 13). Every call is fulfilled by
// page.route (helpers/actions.ts), so nothing is written and it runs the same locally and on hosted dev; no tap is
// sent. Texts and choices are those of apps/mobile/src/features/tasks/TasksScreen.test.tsx (K1 to K9): headings
// "Overdue", "Thursday 24 December", "Waiting for a place", "Earlier"; one spoken label per row; rows of open and held
// cards are buttons that open "Why?" at /action/<type>. Clock: 18:30 IST Thu 24 Dec 2026 (helpers/health.ts).

const PAGE = 'All tasks';
const STOCK_TITLE = "Decide what to do with stock that isn't selling";
const held = (base: Row, over: Row = {}): Row => ({ ...base, state: 'held', due_on: null, overdue: false, rank: 8, ...over });
const STOCK = held({
  ...SUPPLIER, id: '00000000-0000-4000-8000-0000000000a4', rule: 'unsold_stock', vital: 'stock', amount: 330000, amount_soon: null,
  kind: 'in_stock', rating: 'watch',
  figures: { stock_unsold_90d: { value: 330000, cmp: null, basis: 'none', version: 1 }, stock_value: { value: 2750000, cmp: null, basis: 'none', version: 1 }, rating_method: 1 },
});
const WEEK: Row[] = [
  MARGIN, // overdue since Tue 22 Dec
  SUPPLIER, // due today
  COLLECT, // due Sat 26 Dec
  STOCK, // held
  closed({ ...COLLECT, id: '00000000-0000-4000-8000-0000000000a5', due_on: '2026-12-21' }, 'cleared'), // due Mon 21 Dec, closed
];

const title = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });
const button = (page: Page, name: string | RegExp) =>
  page.getByRole('button', typeof name === 'string' ? { name, exact: true } : { name });

test.describe('All tasks, with fixed answers', () => {
  test.use({ storageState: STATE.owner });

  test('AC-13: one tap from the menu, and back to Today', async ({ page }) => {
    await routeActions(page, WEEK);
    await openToday(page);
    await button(page, 'Menu').click();
    await button(page, PAGE).click();
    await expect(page).toHaveURL(/\/tasks$/);
    await expect(title(page, PAGE)).toBeVisible();
    await expect(page.getByText('This week, Monday to Saturday', { exact: true })).toBeVisible();
    await button(page, 'Back to Today').click();
    await expect(page).toHaveURL(/\/$/);
    await expect(title(page, BUSINESS.nexa)).toBeVisible();
  });

  test('AC-1: groups in order, each row read as one label', async ({ page, secrets }) => {
    for (const s of ['4709245', SUPPLIER.id as string, STOCK.id as string]) secrets.add(s); // AC-12: never in the console
    await routeActions(page, WEEK);
    await page.goto('/tasks');
    await expect(title(page, PAGE)).toBeFocused();
    expect(await page.getByRole('heading').allInnerTexts()).toEqual([
      PAGE,
      'Overdue',
      'Monday 21 December',
      'Thursday 24 December',
      'Saturday 26 December',
      'Waiting for a place',
    ]);
    await expect(button(page, 'Thursday 24 December. Decide which supplier bills to pay first. ₹47,09,245. Open, due today.')).toBeVisible();
    await expect(button(page, `${STOCK_TITLE}. ₹3,30,000. Waiting for a place.`)).toBeVisible();
    await expect(button(page, /^Overdue\. Find out why your margin fell\..*Overdue since Tue 22 Dec\.$/)).toBeVisible();
    await expect(page.getByLabel('Monday 21 December. Collect overdue customer bills. No longer needed.', { exact: true })).toBeVisible();
    await expect(button(page, /No longer needed/)).toHaveCount(0);
    await expect(page).toHaveURL(/\/tasks$/);
  });

  test('AC-2: a held row opens its "Why?" page, which says "Waiting for a place" and offers Done and Dismiss', async ({ page }) => {
    const ctl = await routeActions(page, WEEK);
    await page.goto('/tasks');
    await button(page, new RegExp(`^${STOCK_TITLE.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`)).click();
    await expect(page).toHaveURL(/\/action\/unsold-stock$/);
    await expect(title(page, STOCK_TITLE)).toBeVisible();
    await expect(page.getByText('Waiting for a place', { exact: true })).toBeVisible();
    await expect(button(page, /^Done/)).toBeVisible();
    await expect(button(page, /^Dismiss/)).toBeVisible();
    expect(ctl.tapBodies).toEqual([]); // nothing is tapped here
  });

  test('AC-2: an open row opens its "Why?" page', async ({ page }) => {
    await routeActions(page, WEEK);
    await page.goto('/tasks');
    await button(page, /^Thursday 24 December\. Decide which supplier bills/).click();
    await expect(page).toHaveURL(/\/action\/supplier-bills$/);
    await expect(title(page, 'Decide which supplier bills to pay first')).toBeVisible();
  });

  test('AC-2: Today\'s waiting line opens All tasks', async ({ page }) => {
    await routeActions(page, [SUPPLIER, STOCK]);
    await openToday(page);
    await button(page, /^1 more is waiting for a place/).click();
    await expect(page).toHaveURL(/\/tasks$/);
    await expect(title(page, PAGE)).toBeVisible();
  });

  test('AC-3: a hidden figure: the row shows the reason and no amount', async ({ page }) => {
    await routeActions(page, [hidden(COLLECT, 'too_old')]);
    await page.goto('/tasks');
    await expect(button(page, 'Saturday 26 December. Collect overdue customer bills. Waiting for Tally to sync again. Open, due Sat.')).toBeVisible();
    await expect(page.getByText(/₹/)).toHaveCount(0);
  });

  test('states: an error can be tried again; no actions reads one line', async ({ page }) => {
    const ctl = await routeActions(page, 'server-error');
    await page.goto('/tasks');
    await expect(page.getByText("We couldn't load your figures. Try again.", { exact: true })).toBeVisible();
    ctl.rows = [];
    await button(page, 'Try again').click();
    await expect(page.getByText('No actions this week from the figures we could check.', { exact: true })).toBeVisible();
  });

  test('an answered card is listed under its day, not as a button', async ({ page }) => {
    await routeActions(page, [done(SUPPLIER)]);
    await page.goto('/tasks');
    await expect(page.getByLabel(/^Thursday 24 December\. Decide which supplier bills to pay first\..*Done, we check Tally until Tue 5 Jan\.$/)).toBeVisible();
    await expect(button(page, /Decide which supplier bills/)).toHaveCount(0);
  });
});

test('signed out: the address asks for sign-in', async ({ page }) => {
  await page.goto('/tasks');
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
});
