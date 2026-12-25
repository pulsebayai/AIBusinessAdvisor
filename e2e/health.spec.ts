import type { Page } from '@playwright/test';

import { NEXA_ID, notRated, routeHealth, scoreRow, vitalRows } from './helpers/health';
import { POLL_MS, openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 05b step 3 (tests first): the health section on Today, on the web build (AC-1, 2, 3, 6, 19). All four calls are
// fulfilled by page.route (helpers/health.ts), so it runs the same locally and on hosted dev; 05a's functions have
// their own pgTAP tests. Texts are spec-05b "Today section" literals.

const S7_TITLE = 'Your advice will appear here';
const CASH = 'Your books show ₹47.7L. Supplier bills overdue or due in 7 days come to ₹53.7L after unmatched payments.';
const body = (page: Page) => page.getByTestId('today-body');
const tiles = (page: Page) => page.getByLabel(/^(Cash|Margin|Collections|Stock)\b/);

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

    expect((await tiles(page).evaluateAll((els) => els.map((e) => e.getAttribute('aria-label') ?? ''))).map((l) => l.split(/\W/)[0]))
      .toEqual(['Cash', 'Margin', 'Collections', 'Stock']);
    await expect(page.getByLabel(/^Cash\b/)).toHaveAttribute('aria-label', /Act now/);
    await expect(page.getByLabel(/^Cash\b/)).toContainText(CASH);
    await expect(page.getByLabel(/^Cash\b/)).toContainText('₹47.7L');
    await expect(page.getByLabel(/^Margin\b/)).toContainText('9.2%');
    await expect(page.getByLabel(/^Margin\b/)).toContainText('Steady on the same time last year.');
    await expect(page.getByLabel(/^Collections\b/)).toContainText('Watch');
    await expect(page.getByLabel(/^Collections\b/)).toContainText('30% of open customer bills are overdue.');
    await expect(page.getByLabel(/^Stock\b/)).toContainText('72 days');
    await expect(page.getByLabel(/^Stock\b/)).toContainText('Stock is moving about as fast as your last 3 months.');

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
    await expect(page.getByLabel(/^Margin\b/)).toContainText('Needs more months in your books to compare');
    await expect(page.getByLabel(/^Stock\b/)).toContainText('Waiting for Tally to sync again');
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
