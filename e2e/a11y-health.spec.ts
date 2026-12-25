import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { notRated, notRatedDetail, routeHealth, routeVital, scoreRow, vitalRows } from './helpers/health';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 05b step 3, AC-17 (PR-A part): axe, 320 px and 200 % text on Today with the health section; ratings in words with a
// glyph, never colour alone; each tile read as one item; from PR-C each tile is a button that opens its vital page.
// PR-C (step 5): the vital page: axe, 320 px, 200 % text, focus on the title, keyboard.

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

  test('AC-17: each tile is one item with the rating in words and a hidden glyph; tiles are buttons', async ({ page }) => {
    await open(page, vitalRows());
    for (const [name, rating] of [['Cash', 'Act now'], ['Margin', 'Healthy'], ['Collections', 'Watch'], ['Stock', 'Healthy']]) {
      const tile = page.getByLabel(new RegExp(`^${name}\\b`));
      await expect(tile).toHaveCount(1);
      await expect(tile).toHaveAttribute('aria-label', new RegExp(rating));
      await expect(tile).toContainText(rating);
      expect(await tile.locator('[aria-hidden="true"]').count()).toBeGreaterThanOrEqual(1);
      expect(await tile.evaluate((el) => el.getAttribute('role') === 'button' || el.tagName === 'BUTTON')).toBe(true);
    }
    const section = page.getByTestId('today-body');
    await expect(section.getByRole('button')).toHaveCount(6); // 4 tiles, the points table's button, the Tally connection
    await expect(section.getByRole('button', { name: 'Check your Tally connection', exact: true })).toBeVisible();
    await expect(section.getByRole('button', { name: 'How this is worked out', exact: true })).toBeVisible();
  });

  test('AC-17 (review fix I): on the web a tile\'s name is its visible words, in order (voice control)', async ({ page }) => {
    await open(page, vitalRows());
    const cash =
      'Cash Act now ₹47.7L From your books Your books show ₹47.7L. Supplier bills overdue or due in 7 days come to ₹53.7L after unmatched payments.';
    await expect(page.getByRole('button', { name: /^Cash\b/ })).toHaveAttribute('aria-label', cash);
    await expect(page.getByRole('button', { name: /^Margin\b/ })).toHaveAttribute('aria-label', 'Margin Healthy 9.2% Steady on the same time last year.');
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

test.describe('vital page a11y (PR-C)', () => {
  test.use({ storageState: STATE.owner });

  const pages = [
    ['collections, rated, with a range', 'collections', 'Collections', {}],
    ['cash, rated, no range', 'cash', 'Cash', {}],
    ['margin, not rated', 'margin', 'Margin', { detail: { margin: notRatedDetail('margin', 'not_enough_data', 'G4_cost_coverage_low') } }],
  ] as const;
  for (const [name, vital, heading, over] of pages) {
    test(`AC-17: ${name}: axe finds nothing; no sideways scroll at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await routeVital(page, over);
      await page.goto(`/health/${vital}`);
      await expect(page.getByRole('heading', { name: heading, exact: true })).toBeVisible();
      await expect(page.getByText(/^(Loading this rating)$/)).toHaveCount(0);
      expect(await violations(page)).toEqual([]);
      expect(await cutOff(page)).toEqual([]);
      expect(await noSidewaysScroll(page)).toBe(true);
      await doubleText(page);
      expect(await cutOff(page)).toEqual([]);
      expect(await noSidewaysScroll(page)).toBe(true);
    });
  }

  test('AC-17: opened by its address, focus is on the title', async ({ page }) => {
    await routeVital(page);
    await page.goto('/health/collections');
    await expect(page.getByRole('heading', { name: 'Collections', exact: true })).toBeFocused();
  });

  test('AC-17: a tile opens its page from the keyboard, and focus goes to the title', async ({ page }) => {
    await routeVital(page);
    await openToday(page);
    await expect(page.getByText('Business health', { exact: true })).toBeVisible();
    const tile = page.getByRole('button', { name: /^Collections\b/ });
    await tile.focus();
    await page.keyboard.press('Enter');
    await expect(page).toHaveURL(/\/health\/collections$/);
    await expect(page.getByRole('heading', { name: 'Collections', exact: true })).toBeFocused();
  });

  test('AC-17: the three answers are one radio group; Back, answers and Change are at least 44 px tall', async ({ page }) => {
    await routeVital(page);
    await page.goto('/health/collections');
    const group = page.getByRole('radiogroup');
    await expect(group).toHaveCount(1);
    await expect(group.getByRole('radio')).toHaveCount(3);
    const targets = [
      page.getByRole('button', { name: 'Back to Today', exact: true }),
      ...['Yes', 'Too harsh', 'Too soft'].map((name) => page.getByRole('radio', { name, exact: true })),
      page.getByRole('button', { name: 'Change', exact: true }),
    ];
    for (const t of targets) expect((await t.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  });

  test('AC-17: an answer can be chosen from the keyboard', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/collections');
    const yes = page.getByRole('radio', { name: 'Yes', exact: true });
    await yes.focus();
    await expect(yes).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(yes).toBeChecked();
    expect(ctl.saveBodies).toHaveLength(1);
  });

  test('AC-17 (review fix H): the answers are one tab stop; arrow keys move focus without choosing or sending', async ({ page }) => {
    const { ctl } = await routeVital(page);
    await page.goto('/health/collections');
    const group = page.getByRole('radiogroup');
    const radios = ['Yes', 'Too harsh', 'Too soft'].map((name) => page.getByRole('radio', { name, exact: true }));
    await expect(radios[0]).toBeVisible();
    // The group's name is not a second copy of the question's text (label it by the heading, or not at all).
    expect(await group.getAttribute('aria-label')).toBeNull();
    const tabStops = () => group.evaluate((g) => Array.from(g.querySelectorAll<HTMLElement>('[role="radio"]')).filter((el) => el.tabIndex >= 0).length);
    expect(await tabStops()).toBe(1);

    await radios[0].focus();
    await page.keyboard.press('ArrowDown');
    await expect(radios[1]).toBeFocused();
    await page.keyboard.press('ArrowRight');
    await expect(radios[2]).toBeFocused();
    await page.keyboard.press('ArrowUp');
    await expect(radios[1]).toBeFocused();
    await page.keyboard.press('ArrowLeft');
    await expect(radios[0]).toBeFocused();
    await page.keyboard.press('ArrowDown');
    await expect(radios[1]).toBeFocused();
    expect(await tabStops()).toBe(1);
    for (const r of radios) await expect(r).not.toBeChecked();
    expect(ctl.saveBodies).toEqual([]);

    // Tab leaves the group from the focused answer; Shift+Tab comes back to one answer.
    await page.keyboard.press('Tab');
    expect(await page.evaluate(() => document.activeElement?.getAttribute('role') ?? null)).not.toBe('radio');
    await page.keyboard.press('Shift+Tab');
    expect(await page.evaluate(() => document.activeElement?.getAttribute('role') ?? null)).toBe('radio');
    expect(ctl.saveBodies).toEqual([]);
  });

  test('AC-17 (review fix G): "Change" says whether it is open; the current type is pressed', async ({ page }) => {
    await routeVital(page);
    await page.goto('/health/collections');
    const change = page.getByRole('button', { name: 'Change', exact: true });
    await expect(change).toHaveAttribute('aria-expanded', 'false');
    await change.click();
    await expect(change).toHaveAttribute('aria-expanded', 'true');
    await expect(page.getByRole('button', { name: 'Distributor', exact: true })).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByRole('button', { name: 'Retailer', exact: true })).toHaveAttribute('aria-pressed', 'false');
    await expect(page.getByRole('button', { name: 'Both', exact: true })).toHaveAttribute('aria-pressed', 'false');
  });
});
