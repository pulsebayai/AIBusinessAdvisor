import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { COLLECT, MARGIN, SUPPLIER, WHY, closed, dismissed, done, entriesKey, entryRow, entryRows, hidden, routeActions, type Row } from './helpers/actions';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 06b PR-C step 3, AC-17 (Today part): axe, 320 px and 200 % text with open, hidden, answered and closed cards and the
// Dismiss choices; state in words (today and due days in the week row's labels, overdue in words); each open card read
// as one item whose label starts with its title and holds the exact amount; buttons at least 44 px and usable from the
// keyboard; focus moves to the result after a tap (choice E1 in actions.spec.ts). TalkBack is checked by hand (step 5).

const SUPPLIER_TITLE = 'Decide which supplier bills to pay first';

async function open(page: Page, rows: Row[], role = 'owner') {
  const ctl = await routeActions(page, rows, role);
  await openToday(page);
  await expect(page.getByText('Business health', { exact: true })).toBeVisible();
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

test.describe('action cards a11y', () => {
  test.use({ storageState: STATE.owner });

  const cases: [string, Row[]][] = [
    ['open cards', [SUPPLIER, COLLECT, MARGIN]],
    ['hidden, answered and closed', [hidden(SUPPLIER, 'G4_cost_coverage_low'), done(COLLECT), dismissed(MARGIN, 'not_relevant', '2027-01-21')]],
    ['no card', []],
    ['closed only', [closed(COLLECT, 'confirmed')]],
  ];
  for (const [name, rows] of cases) {
    test(`AC-17: ${name}: axe finds nothing, and nothing is cut off at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await open(page, rows);
      await fits(page);
    });
  }

  test('AC-17: the Dismiss choices pass axe and fit at 320 px with 200% text', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await open(page, [SUPPLIER]);
    await page.getByTestId('today-body').getByRole('button', { name: /^Dismiss/ }).click();
    await expect(page.getByRole('button', { name: 'Not relevant', exact: true })).toBeVisible();
    await fits(page);
  });

  test('AC-17: each open card is one item read in full; the week row says today and due days in words', async ({ page }) => {
    await open(page, [SUPPLIER, MARGIN]);
    const card = page.getByLabel(new RegExp(`^${SUPPLIER_TITLE}`));
    await expect(card).toHaveCount(1);
    await expect(card).toHaveAttribute('aria-label', /₹47,09,245/);
    await expect(card).toHaveAttribute('aria-label', /Due Thu 24 Dec/);
    const margin = page.getByLabel(/^Find out why your margin fell/);
    await expect(margin).toHaveAttribute('aria-label', /Overdue, was due Tue 22 Dec/);
    await expect(margin).toHaveAttribute('aria-label', /Estimate/);
    await expect(page.getByLabel('Thu 24 Dec, today, 1 due', { exact: true })).toHaveCount(1);
    await expect(page.getByLabel('Tue 22 Dec, 1 due', { exact: true })).toHaveCount(1);
    await expect(page.getByLabel('Mon 21 Dec', { exact: true })).toHaveCount(1);
    await expect(page.getByRole('heading', { name: 'To do this week', exact: true })).toBeVisible();
  });

  test('AC-17: every card button is at least 44 px tall and works from the keyboard; focus goes to the result', async ({ page }) => {
    const ctl = await open(page, [SUPPLIER, COLLECT]);
    const buttons = page.getByTestId('today-body').getByRole('button', { name: /^(Why\?|Done|Dismiss)/ });
    expect(await buttons.count()).toBe(6);
    for (const b of await buttons.all()) expect((await b.boundingBox())!.height).toBeGreaterThanOrEqual(44);

    ctl.taps.push({ state: 'done', then: [done(SUPPLIER), COLLECT] });
    await page.getByTestId('today-body').getByRole('button', { name: /^Done/ }).first().focus();
    await page.keyboard.press('Enter');
    await expect(page.getByText('Marked done. We will check Tally until Tue 5 Jan.', { exact: true })).toBeVisible();
    expect(await page.evaluate(() => document.activeElement?.textContent ?? '')).toContain('Marked done. We will check Tally until Tue 5 Jan.');

    await page.getByTestId('today-body').getByRole('button', { name: /^Dismiss/ }).first().focus();
    await page.keyboard.press('Enter');
    const cancel = page.getByRole('button', { name: 'Cancel', exact: true });
    await expect(cancel).toBeVisible();
    expect((await cancel.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    await cancel.focus();
    await page.keyboard.press('Enter');
    await expect(cancel).toHaveCount(0);
    expect(ctl.tapBodies).toHaveLength(1);
    // Focus comes back to that card's own Dismiss button.
    await expect(page.getByRole('button', { name: 'Dismiss: Collect overdue customer bills', exact: true })).toBeFocused();
  });

  test('AC-17: the accountant\'s view passes axe', async ({ page }) => {
    await open(page, [SUPPLIER, done(COLLECT)], 'accountant');
    expect(await violations(page)).toEqual([]);
  });
});

// 06b PR-D step 4, AC-17 (the "Why?" page): axe, 320 px and 200 % text in each state of the page; rows are buttons at
// least 44 px tall that open from the keyboard and say whether they are open (aria-expanded). Choices: those of
// apps/mobile/src/features/actions/ActionScreen.test.tsx.
test.describe('the "Why?" page a11y', () => {
  test.use({ storageState: STATE.owner });

  const SHARMA = /^Sharma Traders \(test\)/;
  const B1 = WHY[SUPPLIER.id as string][0].subject_id;

  async function openPage(page: Page, rows: Row[], path = '/action/supplier-bills', role = 'owner') {
    const ctl = await routeActions(page, rows, role);
    ctl.entries[entriesKey(SUPPLIER.id, B1)] = [
      entryRow(0, { entry_date: '2026-03-31', voucher_type: null, voucher_number: null, bill_name: 'OB-17' }),
      entryRow(0, { voucher_type: 'Sales', voucher_number: null, bill_name: 'S-9' }),
      ...entryRows(60),
    ];
    await page.goto(path);
    return ctl;
  }

  test('AC-17: the rows pass axe and fit at 320 px with 200% text', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await openPage(page, [SUPPLIER]);
    await expect(page.getByRole('button', { name: SHARMA })).toBeVisible();
    await fits(page);
  });

  test('AC-17: an open row with its entries and "Show more" passes axe and fits', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await openPage(page, [SUPPLIER]);
    await page.getByRole('button', { name: SHARMA }).click();
    await expect(page.getByRole('button', { name: /^Show more/ })).toBeVisible();
    await page.getByRole('button', { name: 'How this is worked out', exact: true }).click();
    await fits(page);
  });

  const states: [string, Row[], string, string][] = [
    ['hidden', [hidden(SUPPLIER, 'too_old')], '/action/supplier-bills', 'Waiting for Tally to sync again'],
    ['an estimate with an improved item', [MARGIN], '/action/margin-fall', 'Some items improved, which lowers the total.'],
  ];
  for (const [name, rows, path, ready] of states) {
    test(`AC-17: ${name}: axe finds nothing, and nothing is cut off at 320 px or with 200% text`, async ({ page }) => {
      await page.setViewportSize({ width: 320, height: 640 });
      await openPage(page, rows, path);
      await expect(page.getByText(ready, { exact: true })).toBeVisible();
      await fits(page);
    });
  }

  test('AC-17: "being updated" passes axe and fits', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    const ctl = await routeActions(page, [SUPPLIER]);
    ctl.why[SUPPLIER.id as string] = WHY[SUPPLIER.id as string].slice(0, 2);
    await page.goto('/action/supplier-bills');
    await expect(page.getByText('These figures are being updated', { exact: true })).toBeVisible();
    await fits(page);
  });

  test('AC-17: the result after Done passes axe and fits', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    const ctl = await openPage(page, [SUPPLIER]);
    ctl.taps.push({ state: 'done', then: [done(SUPPLIER)] });
    await page.getByRole('button', { name: /^Done/ }).click();
    await expect(page.getByRole('button', { name: /^Undo/ })).toBeVisible();
    await fits(page);
  });

  test('AC-17: rows and buttons are at least 44 px tall, open from the keyboard and say whether they are open', async ({ page }) => {
    await openPage(page, [SUPPLIER]);
    const rows = page.getByRole('button', { name: /^(Sharma Traders|Gupta Distributors) \(test\)/ });
    await expect(rows).toHaveCount(2);
    const all = page.getByRole('button', { name: /^(Sharma Traders|Gupta Distributors|How this is worked out|Done|Dismiss|Back to Today)/ });
    for (const b of await all.all()) expect((await b.boundingBox())!.height).toBeGreaterThanOrEqual(44);
    const sharma = page.getByRole('button', { name: SHARMA });
    await expect(sharma).toHaveAttribute('aria-expanded', 'false');
    await sharma.focus();
    await page.keyboard.press('Enter');
    await expect(sharma).toHaveAttribute('aria-expanded', 'true');
    await expect(page.getByLabel(/Purchase P-001/)).toBeVisible();
    await page.keyboard.press('Enter');
    await expect(sharma).toHaveAttribute('aria-expanded', 'false');
  });

  test('AC-17: the accountant\'s page passes axe', async ({ page }) => {
    await openPage(page, [SUPPLIER], '/action/supplier-bills', 'accountant');
    await expect(page.getByRole('button', { name: SHARMA })).toBeVisible();
    expect(await violations(page)).toEqual([]);
  });
});
