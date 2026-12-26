import type { Page } from '@playwright/test';

import { COLLECT, SUPPLIER, done, type Row } from './helpers/actions';
import {
  BUYING_AHEAD, EXPENSES_UP, MARGIN_UP, SALES_UP, SENTENCE, SUPPLIER_SHARE, UNSOLD_STOCK, hiddenInsight, routeInsights,
} from './helpers/insights';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE } from './helpers/users';

// 06c PR-G step 5 (tests first): All insights on the web build (AC-5, 6, 7, 11, 12, 13). Every call is fulfilled by
// page.route (helpers/insights.ts, helpers/actions.ts), so nothing is written and it runs the same locally and on
// hosted dev. Texts and choices are those of apps/mobile/src/features/insights/InsightsScreen.test.tsx (S1 to S10).
// Clock: 18:30 IST Thu 24 Dec 2026 (helpers/health.ts).

const PAGE = 'All insights';
const STOCK_TITLE = "Decide what to do with stock that isn't selling";
const HELD: Row = {
  ...SUPPLIER, id: '00000000-0000-4000-8000-0000000000a4', rule: 'unsold_stock', vital: 'stock', amount: 330000, amount_soon: null,
  kind: 'in_stock', rating: 'watch', state: 'held', due_on: null, overdue: false, rank: 8,
};
const CARDS: Row[] = [SUPPLIER, COLLECT, HELD, done({ ...COLLECT, id: '00000000-0000-4000-8000-0000000000a5', rule: 'sales_fall', vital: null })];
const ITEMS: Row[] = [SUPPLIER_SHARE, BUYING_AHEAD, EXPENSES_UP, UNSOLD_STOCK, SALES_UP, MARGIN_UP];

const title = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });
const button = (page: Page, name: string | RegExp) =>
  page.getByRole('button', typeof name === 'string' ? { name, exact: true } : { name });
const text = (page: Page, s: string) => page.getByText(s, { exact: true });

test.describe('All insights, with fixed answers', () => {
  test.use({ storageState: STATE.owner });

  test('AC-13: one tap from the menu, and back to Today', async ({ page }) => {
    await routeInsights(page, ITEMS, CARDS);
    await openToday(page);
    await button(page, 'Menu').click();
    await button(page, PAGE).click();
    await expect(page).toHaveURL(/\/insights$/);
    await expect(title(page, PAGE)).toBeVisible();
    await button(page, 'Back to Today').click();
    await expect(page).toHaveURL(/\/$/);
    await expect(title(page, BUSINESS.nexa)).toBeVisible();
  });

  test('sections in order, each item one sentence; the page asks once per call', async ({ page, secrets }) => {
    for (const s of ['4709245', '330000', SUPPLIER.id as string]) secrets.add(s); // AC-12: never in the console
    const ctl = await routeInsights(page, ITEMS, CARDS);
    await page.goto('/insights');
    await expect(title(page, PAGE)).toBeFocused();
    expect(await page.getByRole('heading').allInnerTexts()).toEqual([PAGE, 'On your list', 'Watch', 'Good news']);
    for (const s of Object.values(SENTENCE)) await expect(text(page, s)).toBeVisible();
    await expect(page.getByText('Figures to 24 Dec 2026', { exact: true })).toHaveCount(2);
    await expect(text(page, "Rules awaiting an accountant's review")).toBeVisible();
    expect(ctl.bodies).toHaveLength(1);
    expect(ctl.actions.whyBodies).toEqual([]);
    await expect(page).toHaveURL(/\/insights$/);
  });

  test('On your list: open and held cards open their "Why?" page; answered ones are not listed', async ({ page }) => {
    await routeInsights(page, ITEMS, CARDS);
    await page.goto('/insights');
    await expect(button(page, 'Decide which supplier bills to pay first.')).toBeVisible();
    await expect(button(page, 'Find out who is buying less.')).toHaveCount(0);
    await button(page, `${STOCK_TITLE}. Waiting for a place.`).click();
    await expect(page).toHaveURL(/\/action\/unsold-stock$/);
    await expect(title(page, STOCK_TITLE)).toBeVisible();
  });

  test('an item with a vital opens its health page; the others are plain text', async ({ page }) => {
    await routeInsights(page, ITEMS, CARDS);
    await page.goto('/insights');
    for (const s of [SENTENCE.supplier, SENTENCE.buying, SENTENCE.expenses, SENTENCE.sales]) await expect(button(page, s)).toHaveCount(0);
    await expect(button(page, SENTENCE.margin)).toBeVisible();
    await button(page, SENTENCE.unsold).click();
    await expect(page).toHaveURL(/\/health\/stock$/);
  });

  test('AC-6: hidden items: the list says it may be incomplete, and shows no figure for them', async ({ page }) => {
    await routeInsights(page, [hiddenInsight('unsold_stock', 'too_old'), hiddenInsight('margin_up', 'rating_not_certified')], []);
    await page.goto('/insights');
    await expect(text(page, 'Some figures are being checked, so this list may be incomplete.')).toBeVisible();
    await expect(text(page, 'Some insights appear once an accountant has reviewed the rules.')).toBeVisible();
    await expect(text(page, 'Nothing to watch from the figures we could check.')).toBeVisible();
    await expect(text(page, 'No good news to report from the figures we could check.')).toBeVisible();
    await expect(page.getByText(/₹/)).toHaveCount(0);
  });

  test('AC-6: rules not certified for this business: one line, no sections', async ({ page }) => {
    const codes = ['supplier_share', 'customer_share', 'buying_ahead', 'expenses_up', 'unsold_stock', 'sales_up', 'margin_up', 'collections_faster', 'stock_faster'];
    await routeInsights(page, codes.map((c) => hiddenInsight(c, 'not_certified', { provisional: false })), []);
    await page.goto('/insights');
    await expect(text(page, 'Insights appear once an accountant has reviewed the rules.')).toBeVisible();
    expect(await page.getByRole('heading').allInnerTexts()).toEqual([PAGE]);
  });

  test('states: the insights fail alone and can be tried again; the cards stay', async ({ page }) => {
    const ctl = await routeInsights(page, 'server-error', CARDS);
    await page.goto('/insights');
    await expect(text(page, "We couldn't load your insights. Try again.")).toBeVisible();
    await expect(button(page, 'Decide which supplier bills to pay first.')).toBeVisible();
    ctl.rows = [SUPPLIER_SHARE];
    await button(page, 'Try again').click();
    await expect(text(page, SENTENCE.supplier)).toBeVisible();
  });

  test('states: both fail: the page error', async ({ page }) => {
    await routeInsights(page, 'server-error', 'server-error');
    await page.goto('/insights');
    await expect(text(page, "We couldn't load your figures. Try again.")).toBeVisible();
  });

  test('sales staff: no request, the empty lines', async ({ page }) => {
    const ctl = await routeInsights(page, ITEMS, CARDS, 'sales_staff');
    await page.goto('/insights');
    await expect(text(page, 'Nothing to watch from the figures we could check.')).toBeVisible();
    expect(ctl.bodies).toEqual([]);
    expect(ctl.actions.actionBodies).toEqual([]);
  });
});

test('signed out: the address asks for sign-in', async ({ page }) => {
  await page.goto('/insights');
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
});
