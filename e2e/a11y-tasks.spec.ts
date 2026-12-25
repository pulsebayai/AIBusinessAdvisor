import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { COLLECT, MARGIN, SUPPLIER, closed, dismissed, done, hidden, routeActions, type Row } from './helpers/actions';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 06c PR-E step 2, AC-12 (All tasks): axe, 320 px and 200 % text in each state; group headings are headings; state
// in words (never colour alone); each row is one element with one label; row buttons at least 44 px and usable from
// the keyboard; focus starts on the page title. Stubbed with page.route, no taps. TalkBack is checked by hand (step 6).
// Texts: apps/mobile/src/features/tasks/TasksScreen.test.tsx (K1 to K9).

const PAGE = 'All tasks';
const held = (base: Row, over: Row = {}): Row => ({ ...base, state: 'held', due_on: null, overdue: false, rank: 8, ...over });
const HELD = held({ ...COLLECT, id: '00000000-0000-4000-8000-0000000000a6', due_on: null });

async function open(page: Page, rows: Row[] | 'server-error', role = 'owner') {
  const ctl = await routeActions(page, rows, role);
  await page.goto('/tasks');
  await expect(page.getByRole('heading', { name: PAGE, exact: true })).toBeVisible();
  return ctl;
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

async function fits(page: Page) {
  expect(await violations(page)).toEqual([]);
  expect(await cutOff(page)).toEqual([]);
  expect(await noSidewaysScroll(page)).toBe(true);
  await doubleText(page);
  expect(await cutOff(page)).toEqual([]);
  expect(await noSidewaysScroll(page)).toBe(true);
}

test.describe('All tasks a11y', () => {
  test.use({ storageState: STATE.owner });

  const cases: [string, Row[] | 'server-error', string][] = [
    ['every group', [MARGIN, SUPPLIER, COLLECT, HELD, done({ ...SUPPLIER, id: '00000000-0000-4000-8000-0000000000a7', due_on: '2026-12-18' }), closed(COLLECT, 'confirmed')], 'Earlier'],
    ['hidden and dismissed', [hidden(SUPPLIER, 'G4_cost_coverage_low'), dismissed(MARGIN, 'not_relevant', '2027-01-21')], 'Thursday 24 December'],
    ['no action', [], 'No actions this week from the figures we could check.'],
    ['an error', 'server-error', "We couldn't load your figures. Try again."],
  ];
  for (const [name, rows, ready] of cases) {
    test(`AC-12: ${name}: axe finds nothing, and nothing is cut off at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await open(page, rows);
      await expect(page.getByText(ready, { exact: true }).first()).toBeVisible();
      await fits(page);
    });
  }

  test('AC-12: focus is on the title; group headings are headings; state in words', async ({ page }) => {
    await open(page, [MARGIN, SUPPLIER, HELD]);
    await expect(page.getByRole('heading', { name: PAGE, exact: true })).toBeFocused();
    for (const h of ['Overdue', 'Thursday 24 December', 'Waiting for a place']) {
      await expect(page.getByRole('heading', { name: h, exact: true })).toBeVisible();
    }
    for (const s of ['Overdue since Tue 22 Dec', 'Open, due today']) await expect(page.getByText(s, { exact: true })).toBeVisible();
  });

  test('AC-12: each row is one element with one label; rows are at least 44 px and open from the keyboard', async ({ page }) => {
    await open(page, [MARGIN, SUPPLIER, HELD]);
    const rows = page.getByRole('button', { name: /^(Overdue\.|Thursday 24 December\.|Collect overdue customer bills\.)/ });
    await expect(rows).toHaveCount(3);
    for (const b of await rows.all()) expect((await b.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    const back = page.getByRole('button', { name: 'Back to Today', exact: true });
    expect((await back.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    await expect(page.getByLabel('Thursday 24 December. Decide which supplier bills to pay first. ₹47,09,245. Open, due today.', { exact: true })).toHaveCount(1);

    await page.getByRole('button', { name: /^Thursday 24 December\./ }).focus();
    await page.keyboard.press('Enter');
    await expect(page).toHaveURL(/\/action\/supplier-bills$/);
  });

  test('AC-12: the accountant\'s view passes axe', async ({ page }) => {
    await open(page, [SUPPLIER, HELD, done(COLLECT)], 'accountant');
    await expect(page.getByRole('heading', { name: 'Thursday 24 December', exact: true })).toBeVisible();
    expect(await violations(page)).toEqual([]);
  });
});
