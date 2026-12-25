import { dashboardRows, routeDashboard } from './helpers/dashboard';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE } from './helpers/users';

// 07 step 6: the classic dashboard on the web build (AC-11, 12). All three calls are fulfilled by page.route, so
// it runs the same locally and on hosted dev; the database function has its own pgTAP tests.

const today = (page: import('@playwright/test').Page) => page.getByRole('heading', { name: BUSINESS.nexa, exact: true });
const title = (page: import('@playwright/test').Page) => page.getByRole('heading', { name: 'Classic dashboard', exact: true });

test.describe('classic dashboard', () => {
  test.use({ storageState: STATE.owner });

  test('AC-11: one tap from the menu, and back to Today', async ({ page }) => {
    await routeDashboard(page, dashboardRows());
    await page.goto('/');
    await expect(today(page)).toBeVisible();
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    await page.getByRole('button', { name: 'Classic dashboard', exact: true }).click();
    await expect(page).toHaveURL(/\/dashboard$/);
    await expect(title(page)).toBeVisible();
    await expect(page.getByText('Figures to 24 Dec 2026, from your Tally books.')).toBeVisible();
    await expect(page.getByLabel(/^Sales: ₹42,38,008\. Up 13% vs 3-month average/)).toBeVisible();
    await page.getByRole('button', { name: 'Back to Today', exact: true }).click();
    await expect(page).toHaveURL(/\/$/);
    await expect(today(page)).toBeVisible();
  });

  test('AC-11: opened by its address, the title has focus and back still goes to Today', async ({ page }) => {
    await routeDashboard(page, dashboardRows());
    await page.goto('/dashboard');
    await expect(title(page)).toBeFocused();
    await page.getByRole('button', { name: 'Back to Today', exact: true }).click();
    await expect(today(page)).toBeVisible();
  });

  test('AC-12: an error can be tried again, and a hidden figure says why', async ({ page }) => {
    const ctl = await routeDashboard(page, 'server-error');
    await page.goto('/dashboard');
    await expect(page.getByText("We couldn't load your figures. Try again.")).toBeVisible();
    ctl.rows = dashboardRows({ gross_profit_mtd: ['off', 'G4_cost_coverage_low'], gross_margin_pct_mtd: ['off', 'G4_cost_coverage_low'] });
    await page.getByRole('button', { name: 'Try again', exact: true }).click();
    await expect(page.getByLabel('Gross profit: Too few items have a known cost')).toBeVisible();
    await expect(page.getByLabel('Total open bills: ₹1,18,06,536')).toBeVisible();
  });

  test('AC-5: bars grow from one zero, in proportion, and the current month is not projected', async ({ page }) => {
    await routeDashboard(page, dashboardRows());
    await page.goto('/dashboard');
    const width = async (m: string) => (await page.getByTestId(`bar-${m}`).boundingBox())!.width;
    const [oct, dec] = [await width('2026-10'), await width('2026-12')];
    expect(dec / oct).toBeCloseTo(4238008.32 / 4963665.8, 2);
    await expect(page.getByLabel('Dec so far: ₹42,38,008')).toBeVisible();
  });
});

test('signed out: the address asks for sign-in', async ({ page }) => {
  await page.goto('/dashboard');
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
});
