import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { COLLECT, SUPPLIER, type Row } from './helpers/actions';
import {
  BUYING_AHEAD, EXPENSES_UP, MARGIN_UP, SALES_UP, SENTENCE, SUPPLIER_SHARE, UNSOLD_STOCK, hiddenInsight, routeInsights,
} from './helpers/insights';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 06c PR-G step 5, AC-12 (All insights): axe (including label-content-name-mismatch: a button's name contains its
// visible text in the same order), 320 px and 200 % text in each state; section headings are headings; kinds in words
// (never colour alone); each item one element; buttons at least 44 px and usable from the keyboard; focus starts on
// the page title. Stubbed with page.route, nothing written. TalkBack is checked by hand (step 6).
// Texts: apps/mobile/src/features/insights/InsightsScreen.test.tsx (S1 to S10).

const PAGE = 'All insights';
const HELD: Row = {
  ...COLLECT, id: '00000000-0000-4000-8000-0000000000a6', state: 'held', due_on: null, overdue: false, rank: 8,
};
const ITEMS: Row[] = [SUPPLIER_SHARE, BUYING_AHEAD, EXPENSES_UP, UNSOLD_STOCK, SALES_UP, MARGIN_UP];

async function open(page: Page, rows: Row[] | 'server-error', cards: Row[] | 'server-error' = [SUPPLIER, HELD], role = 'owner') {
  const ctl = await routeInsights(page, rows, cards, role);
  await page.goto('/insights');
  await expect(page.getByRole('heading', { name: PAGE, exact: true })).toBeVisible();
  return ctl;
}

/** label-content-name-mismatch alone (experimental, so not run by the tags). */
async function nameMismatch(page: Page): Promise<string[]> {
  const { violations: found } = await new AxeBuilder({ page }).withRules(['label-content-name-mismatch']).analyze();
  return found.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`);
}
/** The tagged rules plus label-content-name-mismatch (experimental, so not in the tags). */
async function allViolations(page: Page): Promise<string[]> {
  const tagged = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  const named = await nameMismatch(page);
  return [...tagged.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`), ...named];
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

async function fits(page: Page) {
  expect(await allViolations(page)).toEqual([]);
  expect(await cutOff(page)).toEqual([]);
  expect(await noSidewaysScroll(page)).toBe(true);
  await doubleText(page);
  expect(await cutOff(page)).toEqual([]);
  expect(await noSidewaysScroll(page)).toBe(true);
}

test.describe('All insights a11y', () => {
  test.use({ storageState: STATE.owner });

  const cases: [string, Row[] | 'server-error', Row[] | 'server-error', string][] = [
    ['every section', ITEMS, [SUPPLIER, HELD], SENTENCE.buying],
    ['hidden items, empty sections', [hiddenInsight('unsold_stock', 'too_old'), hiddenInsight('margin_up', 'rating_not_certified')], [], 'Nothing to watch from the figures we could check.'],
    ['not certified', ['supplier_share', 'sales_up'].map((c) => hiddenInsight(c, 'not_certified')), [SUPPLIER], 'Insights appear once an accountant has reviewed the rules.'],
    ['the insights fail', 'server-error', [SUPPLIER, HELD], "We couldn't load your insights. Try again."],
    ['everything fails', 'server-error', 'server-error', "We couldn't load your figures. Try again."],
  ];
  for (const [name, rows, cards, ready] of cases) {
    test(`AC-12: ${name}: axe finds nothing, and nothing is cut off at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await open(page, rows, cards);
      await expect(page.getByText(ready, { exact: true }).first()).toBeVisible();
      await fits(page);
    });
  }

  test('AC-12: focus is on the title; sections are headings; kinds in words', async ({ page }) => {
    await open(page, ITEMS);
    await expect(page.getByRole('heading', { name: PAGE, exact: true })).toBeFocused();
    for (const h of ['On your list', 'Watch', 'Good news']) await expect(page.getByRole('heading', { name: h, exact: true })).toBeVisible();
  });

  test('AC-12: buttons are named by their visible words, at least 44 px, and open from the keyboard', async ({ page }) => {
    await open(page, ITEMS);
    const named = [
      'Decide which supplier bills to pay first.',
      'Collect overdue customer bills. Waiting for a place.',
      SENTENCE.unsold,
      SENTENCE.margin,
    ];
    for (const n of named) {
      const b = page.getByRole('button', { name: n, exact: true });
      await expect(b).toHaveCount(1);
      expect((await b.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    }
    const back = page.getByRole('button', { name: 'Back to Today', exact: true });
    expect((await back.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    await page.getByRole('button', { name: SENTENCE.margin, exact: true }).focus();
    await page.keyboard.press('Enter');
    await expect(page).toHaveURL(/\/health\/margin$/);
  });

  test("AC-12: the accountant's view passes axe", async ({ page }) => {
    await open(page, ITEMS, [SUPPLIER, HELD], 'accountant');
    await expect(page.getByText(SENTENCE.supplier, { exact: true })).toBeVisible();
    expect(await allViolations(page)).toEqual([]);
  });
});
