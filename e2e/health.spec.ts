import type { Page } from '@playwright/test';

import { NEXA_ID, notRated, notRatedDetail, routeHealth, routeVital, scoreRow, vitalDetail, vitalRows } from './helpers/health';
import { POLL_MS, openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE } from './helpers/users';

// 05b step 3 (tests first): the health section on Today, on the web build (AC-1, 2, 3, 6, 19). All four calls are
// fulfilled by page.route (helpers/health.ts), so it runs the same locally and on hosted dev; 05a's functions have
// their own pgTAP tests. Texts are spec-05b "Today section" literals.

const S7_TITLE = 'Your advice will appear here';
const CASH = 'Your books show ₹47.7L. Supplier bills overdue or due in 7 days come to ₹53.7L after unmatched payments.';
const body = (page: Page) => page.getByTestId('today-body');
const tiles = (page: Page) => page.getByRole('button', { name: /^(Cash|Margin|Collections|Stock)\b/ });

test.describe('health section on Today', () => {
  test.use({ storageState: STATE.owner });

  test('AC-1: the score, the change, four tiles in order and the points table, in place of the empty box', async ({ page, secrets }) => {
    for (const s of ['4773349', '5369641', '47.7L', 'act_now', 'short_of_bills']) secrets.add(s); // AC-19: never in the console
    const ctl = await routeHealth(page, vitalRows());
    await openToday(page);
    await expect(body(page).getByText('Business health', { exact: true })).toBeVisible();
    await expect(page.getByText('70 of 100', { exact: true })).toBeVisible();
    await expect(page.getByText('Fair', { exact: true })).toBeVisible();
    await expect(page.getByText('Up 5 since 30 Nov.', { exact: true })).toBeVisible();
    await expect(page.getByText("Rules awaiting an accountant's review", { exact: true })).toBeVisible();
    await expect(page.getByText(S7_TITLE, { exact: true })).toHaveCount(0);

    expect((await tiles(page).evaluateAll((els) => els.map((e) => e.textContent ?? ''))).map((l) => l.match(/^(Cash|Margin|Collections|Stock)/)?.[0]))
      .toEqual(['Cash', 'Margin', 'Collections', 'Stock']);
    await expect(page.getByRole('button', { name: /^Cash\b/ })).toHaveAccessibleName(/Act now/);
    await expect(page.getByRole('button', { name: /^Cash\b/ })).toContainText(CASH);
    await expect(page.getByRole('button', { name: /^Cash\b/ })).toContainText('₹47.7L');
    await expect(page.getByRole('button', { name: /^Margin\b/ })).toContainText('9.2%');
    await expect(page.getByRole('button', { name: /^Margin\b/ })).toContainText('Steady on the same time last year.');
    await expect(page.getByRole('button', { name: /^Collections\b/ })).toContainText('Watch');
    await expect(page.getByRole('button', { name: /^Collections\b/ })).toContainText('30% of open customer bills are overdue.');
    await expect(page.getByRole('button', { name: /^Stock\b/ })).toContainText('72 days');
    await expect(page.getByRole('button', { name: /^Stock\b/ })).toContainText('Stock is moving about as fast as your last 3 months.');

    const how = page.getByRole('button', { name: 'How this is worked out', exact: true });
    await expect(how).toHaveAttribute('aria-expanded', 'false');
    await how.click();
    await expect(how).toHaveAttribute('aria-expanded', 'true');
    await expect(page.getByText('Vitals that cannot be rated are left out.', { exact: true })).toBeVisible();

    expect(ctl.bodies).toEqual([{ p_business_id: NEXA_ID }, { p_business_id: NEXA_ID }]);
    await expect(page).toHaveURL(/\/$/); // AC-19: nothing in the address
  });

  test('AC-2: a failing health call leaves Today as it is, with no error', async ({ page }) => {
    await routeHealth(page, 'server-error');
    await openToday(page);
    await expect(body(page).getByText(S7_TITLE, { exact: true })).toBeVisible();
    await expect(page.getByText('Business health', { exact: true })).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Try again', exact: true })).toHaveCount(0);
  });

  test('AC-2: nothing rated leaves Today as it is', async ({ page }) => {
    const rows = vitalRows(Object.fromEntries(['cash', 'margin', 'collections', 'stock'].map((v) => [v, notRated(v, 'not_certified', null)])));
    await routeHealth(page, rows, [scoreRow({ score: null, band: null, rated: 0, previous_score: null, previous_date: null })]);
    await openToday(page);
    await expect(body(page).getByText(S7_TITLE, { exact: true })).toBeVisible();
    await expect(page.getByText('Business health', { exact: true })).toHaveCount(0);
  });

  test('AC-4, 7: a vital that cannot be rated says why; no score with fewer than 3', async ({ page }) => {
    const rows = vitalRows({
      margin: notRated('margin', 'not_enough_data', 'no_comparison'),
      stock: notRated('stock', 'being_checked', 'too_old'),
    });
    await routeHealth(page, rows, [scoreRow({ score: null, band: null, rated: 2, previous_score: null, previous_date: null })]);
    await openToday(page);
    await expect(page.getByText('No score yet', { exact: true })).toBeVisible();
    await expect(page.getByRole('button', { name: /^Margin\b/ })).toContainText('Needs more months in your books to compare');
    await expect(page.getByRole('button', { name: /^Stock\b/ })).toContainText('Waiting for Tally to sync again');
    await expect(page.getByText(/of 100/)).toHaveCount(0);
  });

  test('AC-16: the section follows Today\'s 5-minute refresh', async ({ page }) => {
    const ctl = await routeHealth(page, vitalRows());
    await openToday(page);
    await expect(page.getByText('70 of 100', { exact: true })).toBeVisible();
    ctl.vitals = vitalRows({ collections: { ...vitalRows()[2], rating: 'healthy', points: 25, test: 'none' } });
    ctl.score = [scoreRow({ score: 80 })]; // 5 + 25 + 25 + 25 = 80, held at Fair by cash
    await page.clock.runFor(POLL_MS);
    await expect(page.getByText('80 of 100', { exact: true })).toBeVisible();
    await expect(page.getByText('Held at Fair because Cash needs action now.', { exact: true })).toBeVisible();
  });
});

// 05b step 5 (PR-C, tests first): the vital page (AC-9, 10, 13, 14, 19). Its three calls are fulfilled by page.route
// (helpers/health.ts `routeVital`); the database functions have their own pgTAP tests. Texts are spec-05b "Vital page"
// and plan-05b "Interfaces (PR-C)" literals; the page title is taken to be the vital's name.

const RANGE_INFO = 'For information. It does not change your rating.';
const QUESTION = 'Does this rating feel right?';
const THANKS = 'Thanks. You can change your answer.';
const CHANGED = 'This rating has just changed. Please look again.';
const todayTitle = (page: Page) => page.getByRole('heading', { name: BUSINESS.nexa, exact: true });
const title = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });

test.describe('vital page', () => {
  test.use({ storageState: STATE.owner });

  test('AC-9, 19: opened from its tile; rating, points, limits, history, range; the address holds only the name', async ({ page, secrets }) => {
    for (const s of ['3000000', '10000000', 'overdue_share', 'too_harsh']) secrets.add(s); // AC-19: never in the console
    const { ctl } = await routeVital(page);
    await openToday(page);
    await page.getByRole('button', { name: /^Collections\b/ }).click();
    await expect(page).toHaveURL(/\/health\/collections$/);
    expect(new URL(page.url()).search).toBe('');
    expect(new URL(page.url()).hash).toBe('');
    await expect(title(page, 'Collections')).toBeVisible();
    await expect(page.getByText('15 of 25 points', { exact: true })).toBeVisible();
    await expect(page.getByText('30% of open customer bills are overdue.', { exact: true })).toBeVisible();
    await expect(page.getByText(/^Figures to 24 Dec 2026, from your Tally books\.?$/)).toBeVisible();
    await expect(page.getByText('Watch: more than 25% overdue. You: 30%.', { exact: true })).toBeVisible();
    await expect(page.getByText('Distributors: 38 to 53 days', { exact: true })).toBeVisible();
    await expect(page.getByText(RANGE_INFO, { exact: true })).toBeVisible();
    await expect(page.getByText('Compared with distributors.', { exact: true })).toBeVisible();
    await expect(page.getByText(QUESTION, { exact: true })).toBeVisible();
    await expect(page.getByRole('radio')).toHaveCount(3);
    expect(ctl.detailBodies).toEqual([{ p_business_id: NEXA_ID, p_vital: 'collections' }]);
    await page.getByRole('button', { name: 'Back to Today', exact: true }).click();
    await expect(page).toHaveURL(/\/$/);
    await expect(todayTitle(page)).toBeVisible();
  });

  test('AC-9: opened by its address', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/stock');
    await expect(title(page, 'Stock')).toBeVisible();
    await expect(page.getByText('25 of 25 points', { exact: true })).toBeVisible();
    await expect(page.getByText('Distributors: 22 to 62 days', { exact: true })).toBeVisible();
    expect(ctl.detailBodies).toEqual([{ p_business_id: NEXA_ID, p_vital: 'stock' }]);
  });

  test('AC-10: a vital that is not rated, opened by its address, shows its reason only', async ({ page }) => {
    await routeVital(page, { detail: { margin: notRatedDetail('margin', 'not_enough_data', 'G4_cost_coverage_low') } });
    await page.goto('/health/margin');
    await expect(title(page, 'Margin')).toBeVisible();
    await expect(page.getByText('Some stock items have no usable cost in Tally', { exact: true })).toBeVisible();
    await expect(page.getByText(/of 25 points/)).toHaveCount(0);
    await expect(page.getByText(QUESTION, { exact: true })).toHaveCount(0);
    await expect(page.getByRole('radio')).toHaveCount(0);
    await expect(page.getByText(RANGE_INFO, { exact: true })).toHaveCount(0);
    await expect(page.getByText('9.2%', { exact: true })).toHaveCount(0);
  });

  test('AC-19: an unknown name in the address goes to Today without asking', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/profit');
    await expect(todayTitle(page)).toBeVisible();
    await expect(page).toHaveURL(/\/$/);
    expect(ctl.detailBodies).toEqual([]);
  });

  test('AC-13: an answer is saved for the rating shown and can be changed', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/collections');
    await page.getByRole('radio', { name: 'Yes', exact: true }).click();
    await expect(page.getByText(THANKS, { exact: true })).toBeVisible();
    await expect(page.getByRole('radio', { name: 'Yes', exact: true })).toBeChecked();
    await page.getByRole('radio', { name: 'Too soft', exact: true }).click();
    await expect(page.getByRole('radio', { name: 'Too soft', exact: true })).toBeChecked();
    await expect(page.getByRole('radio', { name: 'Yes', exact: true })).not.toBeChecked();
    expect(ctl.saveBodies).toEqual([
      { p_business_id: NEXA_ID, p_vital: 'collections', p_rating: 'watch', p_answer: 'right' },
      { p_business_id: NEXA_ID, p_vital: 'collections', p_rating: 'watch', p_answer: 'too_soft' },
    ]);
  });

  test('AC-13: the rating changed meanwhile (AIB71): the page loads the new rating and says so', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/collections');
    await expect(page.getByText('15 of 25 points', { exact: true })).toBeVisible();
    ctl.save = 'aib71';
    // 60,00,000 of 1,00,00,000 overdue = 60% (> 50) → Act now
    ctl.detail.collections = vitalDetail('collections', 'distributor', null, {
      rating: 'act_now', points: 5,
      figures: { debtor_days: { value: 65, cmp: 60, basis: 'prev_3m', version: 1 }, overdue_receivables: { value: 6000000, cmp: null, basis: 'none', version: 1 }, receivables_ageing: { value: 10000000, cmp: null, basis: 'none', version: 1 } },
    });
    await page.getByRole('radio', { name: 'Too harsh', exact: true }).click();
    await expect(page.getByText(CHANGED, { exact: true })).toBeVisible();
    await expect(page.getByText('5 of 25 points', { exact: true })).toBeVisible();
    await expect(page.getByText(THANKS, { exact: true })).toHaveCount(0);
    expect(ctl.detailBodies).toHaveLength(2);
  });

  test('AC-13: a failed save keeps the choice open', async ({ page }) => {
    const { ctl } = await routeVital(page, { save: 'server-error' });
    await page.goto('/health/collections');
    await page.getByRole('radio', { name: 'Yes', exact: true }).click();
    await expect(page.getByText("We couldn't save that. Try again.", { exact: true })).toBeVisible();
    await expect(page.getByRole('radio', { name: 'Yes', exact: true })).not.toBeChecked();
    ctl.save = 'ok';
    await page.getByRole('radio', { name: 'Yes', exact: true }).click();
    await expect(page.getByRole('radio', { name: 'Yes', exact: true })).toBeChecked();
    expect(ctl.saveBodies).toHaveLength(2);
  });

  test('AC-14: the owner changes the business type and the range changes at once; the rating does not', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/collections');
    await expect(page.getByText('Distributors: 38 to 53 days', { exact: true })).toBeVisible();
    await page.getByRole('button', { name: 'Change', exact: true }).click();
    await page.getByText('Retailer', { exact: true }).click();
    await expect(page.getByText(/\b0 to 9 days\b/)).toBeVisible();
    await expect(page.getByText('Distributors: 38 to 53 days', { exact: true })).toHaveCount(0);
    await expect(page.getByText('15 of 25 points', { exact: true })).toBeVisible();
    expect(ctl.typeBodies).toEqual([{ p_business_id: NEXA_ID, p_type: 'retailer' }]);
  });
});

test('vital page signed out: the address asks for sign-in', async ({ page }) => {
  await page.goto('/health/cash');
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
});
