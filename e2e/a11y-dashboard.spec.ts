import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { dashboardRows, routeDashboard } from './helpers/dashboard';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 07 step 6, AC-13: axe, 320 px, 200 % text and the keyboard on the classic dashboard (web build).

const why: [string, string] = ['off', 'supplier_due_dates'];
const PARTLY = dashboardRows({
  net_sales_mtd: ['being_checked', 'check_failed'],
  receivables_ageing: ['off', 'G1_too_few_due_dates'],
  payables_overdue: why,
  payables_due_7d: why,
  payables_no_due_date: why,
});

async function open(page: Page, rows: ReturnType<typeof dashboardRows>) {
  await routeDashboard(page, rows);
  await page.goto('/dashboard');
  await expect(page.getByRole('heading', { name: 'Supplier bills due', exact: true })).toBeVisible();
}

async function violations(page: Page): Promise<string[]> {
  const { violations: found } = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  return found.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`);
}

/** Text that is cut off or runs past the screen edge. */
const cutOff = (page: Page) =>
  page.evaluate(() => {
    const vw = document.documentElement.clientWidth;
    return Array.from(document.querySelectorAll<HTMLElement>('#root *'))
      .filter((el) => Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent?.trim()))
      .filter((el) => {
        const r = el.getBoundingClientRect();
        return r.width > 1 && (r.right > vw + 1 || r.left < -1 || el.scrollWidth > el.clientWidth + 1);
      })
      .map((el) => el.textContent);
  });

const doubleText = (page: Page) =>
  page.evaluate(() => {
    const sizes = Array.from(document.querySelectorAll<HTMLElement>('#root *'))
      .filter((el) => Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent?.trim()))
      .map((el) => [el, getComputedStyle(el).fontSize, getComputedStyle(el).lineHeight] as const);
    for (const [el, font, line] of sizes) {
      el.style.fontSize = `${parseFloat(font) * 2}px`;
      if (line.endsWith('px')) el.style.lineHeight = `${parseFloat(line) * 2}px`;
    }
  });

test.describe('classic dashboard a11y', () => {
  test.use({ storageState: STATE.owner });

  for (const [name, rows] of [['all shown', dashboardRows()], ['partly hidden', PARTLY]] as const) {
    test(`AC-13: ${name}: axe finds nothing, and nothing is cut off at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await open(page, rows);
      expect(await violations(page)).toEqual([]);
      expect(await cutOff(page)).toEqual([]);
      await doubleText(page);
      expect(await cutOff(page)).toEqual([]);
    });
  }

  test('AC-13: headings in order; Back is 44 × 44 and the only stop on the page', async ({ page }) => {
    await open(page, dashboardRows());
    expect(await page.getByRole('heading').allInnerTexts()).toEqual([
      'Classic dashboard',
      'December so far',
      'Balances',
      'Monthly sales',
      'Customer bills by age',
      'Supplier bills due',
    ]);
    const back = page.getByRole('button', { name: 'Back to Today', exact: true });
    const box = (await back.boundingBox())!;
    expect(Math.min(box.width, box.height)).toBeGreaterThanOrEqual(44);
    expect(await page.getByRole('button').count()).toBe(1);
    await page.keyboard.press('Shift+Tab');
    await expect(back).toBeFocused();
  });
});
