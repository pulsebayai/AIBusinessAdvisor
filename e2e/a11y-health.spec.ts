import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { notRated, routeHealth, scoreRow, vitalRows } from './helpers/health';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 05b step 3, AC-17 (PR-A part): axe, 320 px and 200 % text on Today with the health section; ratings in words with a
// glyph, never colour alone; each tile read as one item; tiles are not buttons until the vital page exists (PR-C).

const PARTLY = vitalRows({
  margin: notRated('margin', 'not_enough_data', 'G4_cost_coverage_low'),
  stock: notRated('stock', 'pending', null),
});

async function open(page: Page, rows: ReturnType<typeof vitalRows>, score = [scoreRow()]) {
  await routeHealth(page, rows, score);
  await openToday(page);
  await expect(page.getByText('Business health', { exact: true })).toBeVisible();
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

const noSidewaysScroll = (page: Page) =>
  page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth);

test.describe('health section a11y', () => {
  test.use({ storageState: STATE.owner });

  const cases = [
    ['all rated', vitalRows(), [scoreRow()]],
    ['partly rated, no score', PARTLY, [scoreRow({ score: null, band: null, rated: 2, previous_score: null, previous_date: null })]],
  ] as const;
  for (const [name, rows, score] of cases) {
    test(`AC-17: ${name}: axe finds nothing, and nothing is cut off at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await open(page, [...rows], [...score]);
      expect(await violations(page)).toEqual([]);
      expect(await cutOff(page)).toEqual([]);
      expect(await noSidewaysScroll(page)).toBe(true);
      await doubleText(page);
      expect(await cutOff(page)).toEqual([]);
      expect(await noSidewaysScroll(page)).toBe(true);
    });
  }

  test('AC-17: each tile is one item with the rating in words and a hidden glyph; tiles are not buttons', async ({ page }) => {
    await open(page, vitalRows());
    for (const [name, rating] of [['Cash', 'Act now'], ['Margin', 'Healthy'], ['Collections', 'Watch'], ['Stock', 'Healthy']]) {
      const tile = page.getByLabel(new RegExp(`^${name}\\b`));
      await expect(tile).toHaveCount(1);
      await expect(tile).toHaveAttribute('aria-label', new RegExp(rating));
      await expect(tile).toContainText(rating);
      expect(await tile.locator('[aria-hidden="true"]').count()).toBeGreaterThanOrEqual(1);
      expect(await tile.evaluate((el) => el.getAttribute('role') === 'button' || el.tagName === 'BUTTON')).toBe(false);
    }
    const section = page.getByTestId('today-body');
    await expect(section.getByRole('button')).toHaveCount(2);
    await expect(section.getByRole('button', { name: 'Check your Tally connection', exact: true })).toBeVisible();
    await expect(section.getByRole('button', { name: 'How this is worked out', exact: true })).toBeVisible();
  });

  test('AC-17: "How this is worked out" is 44 px tall and opens from the keyboard', async ({ page }) => {
    await open(page, vitalRows());
    const how = page.getByRole('button', { name: 'How this is worked out', exact: true });
    expect((await how.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    await how.focus();
    await page.keyboard.press('Enter');
    await expect(page.getByText('Vitals that cannot be rated are left out.', { exact: true })).toBeVisible();
  });
});
