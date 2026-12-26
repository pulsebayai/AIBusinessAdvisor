import type { Page } from '@playwright/test';

import { COLLECT, MARGIN, NEXA_ID, SUPPLIER, closed, dismissed, done, hidden, routeActions } from './helpers/actions';
import { openToday } from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 06b PR-C step 3 (tests first): the action cards on Today, on the web build (AC-1, 7, 8, 9, 10, 18). Every call is
// fulfilled by page.route (helpers/actions.ts), so nothing is written and it runs the same locally and on hosted dev;
// 06a's functions have their own pgTAP tests. Texts are spec-06b "Today" literals; the choices on dates, due lines and
// button names are those of apps/mobile/src/features/actions/ActionsSection.test.tsx (C4, C5, C10, C14).
// Choice E1 (tester, 2026-12-25): after a saved tap, focus moves to the card's result line (AC-17 "focus moves to the
// result"), so the focused element's text holds that line.

const SUPPLIER_TITLE = 'Decide which supplier bills to pay first';
const COLLECT_TITLE = 'Collect overdue customer bills';
const MARGIN_TITLE = 'Find out why your margin fell';
const MARKED_DONE = 'Marked done. We will check Tally until Tue 5 Jan.';
const COULDNT_SAVE = "We couldn't save that. Try again.";
const body = (page: Page) => page.getByTestId('today-body');
const button = (page: Page, name: RegExp, n = 0) => body(page).getByRole('button', { name }).nth(n);
const focusedText = (page: Page) => page.evaluate(() => document.activeElement?.textContent ?? '');

test.describe('action cards on Today', () => {
  test.use({ storageState: STATE.owner });

  test('AC-1: the cards first, in order, with amounts, names, due days and the week row', async ({ page, secrets }) => {
    for (const s of ['4709245', '47,09,245', 'Sharma Traders', SUPPLIER.id as string]) secrets.add(s); // AC-18: never in the console
    const ctl = await routeActions(page, [SUPPLIER, COLLECT, MARGIN]);
    await openToday(page);
    await expect(page.getByRole('heading', { name: 'To do this week', exact: true })).toBeVisible();
    const titles = await body(page).getByText(/^(Decide which supplier bills|Collect overdue|Find out why your margin)/).allTextContents();
    expect(titles).toEqual([SUPPLIER_TITLE, COLLECT_TITLE, MARGIN_TITLE]);
    const all = (await body(page).textContent()) ?? '';
    expect(all.indexOf('To do this week')).toBeLessThan(all.indexOf('Business health')); // D1

    await expect(page.getByText('₹47.1L', { exact: true })).toBeVisible();
    await expect(page.getByText('overdue to suppliers', { exact: true })).toBeVisible();
    await expect(page.getByText('₹7.9L more is due in 7 days', { exact: true })).toBeVisible();
    await expect(page.getByText('Your books show ₹47.7L in cash and bank.', { exact: true })).toBeVisible();
    await expect(page.getByText('Largest: Sharma Traders (test) ₹18.2L, Gupta Distributors (test) ₹17.1L', { exact: true })).toBeVisible();
    await expect(page.getByText('That is 37% of open customer bills.', { exact: true })).toBeVisible();
    await expect(page.getByText('about ₹70,000 less profit a month', { exact: true })).toBeVisible();
    await expect(page.getByText('Estimate', { exact: true })).toBeVisible();
    await expect(page.getByText('Overdue, was due Tue 22 Dec', { exact: true })).toBeVisible();
    await expect(page.getByText('On your list since Mon 14 Dec', { exact: true })).toBeVisible();
    await expect(page.getByText('Figures to 24 Dec 2026', { exact: true }).first()).toBeVisible();
    await expect(page.getByLabel('Thu 24 Dec, today, 1 due', { exact: true })).toBeVisible();
    await expect(page.getByLabel('Sat 26 Dec, 1 due', { exact: true })).toBeVisible();

    expect(ctl.actionBodies).toEqual([{ p_business_id: NEXA_ID }]);
    expect(ctl.whyBodies).toEqual([
      { p_action_id: SUPPLIER.id, p_limit: 2 },
      { p_action_id: COLLECT.id, p_limit: 2 },
      { p_action_id: MARGIN.id, p_limit: 2 },
    ]);
    await expect(page).toHaveURL(/\/$/); // AC-18: nothing in the address
  });

  test('AC-1: "Why?" opens the page for the card type only', async ({ page }) => {
    await routeActions(page, [SUPPLIER, COLLECT]);
    await openToday(page);
    await button(page, /^Why\?/, 1).click();
    await expect(page).toHaveURL(/\/action\/overdue-collections$/); // AC-18: the type, no id, name or amount
  });

  test('AC-7: Done saves, then the card shrinks to its line with Undo, and focus moves to it', async ({ page, secrets }) => {
    secrets.add(SUPPLIER.id as string);
    const ctl = await routeActions(page, [SUPPLIER, COLLECT]);
    await openToday(page);
    ctl.taps.push({ state: 'done', then: [done(SUPPLIER), COLLECT] });
    await button(page, /^Done/).click();
    await expect(page.getByText(MARKED_DONE, { exact: true })).toBeVisible();
    await expect(page.getByText('₹47.1L', { exact: true })).toHaveCount(0);
    await expect(button(page, /^Undo/)).toBeVisible();
    expect(await focusedText(page)).toContain(MARKED_DONE);
    expect(ctl.tapBodies).toHaveLength(1);
    expect(ctl.tapBodies[0]).toMatchObject({ p_action_id: SUPPLIER.id, p_tap: 'done' });
    expect((ctl.tapBodies[0] as Record<string, unknown>).p_reason ?? null).toBeNull();
    await expect(page.getByRole('button', { name: /^Cash\b/ })).toHaveAccessibleName(/Act now/); // no rating changes
    await expect(page).toHaveURL(/\/$/);
  });

  test('AC-8: Dismiss offers three reasons and Cancel, none chosen; each reason has its own text', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER, COLLECT]);
    await openToday(page);
    await button(page, /^Dismiss/, 1).click();
    for (const name of ['Already handled', 'Not relevant', 'Figure looks wrong']) {
      const r = page.getByRole('button', { name, exact: true });
      await expect(r).toBeVisible();
      await expect(r).not.toHaveAttribute('aria-checked', 'true');
      await expect(r).not.toHaveAttribute('aria-selected', 'true');
      await expect(r).not.toHaveAttribute('aria-pressed', 'true');
    }
    await page.getByRole('button', { name: 'Cancel', exact: true }).click();
    await expect(page.getByRole('button', { name: 'Not relevant', exact: true })).toHaveCount(0);
    expect(ctl.tapBodies).toEqual([]);

    ctl.taps.push({ state: 'dismissed', then: [SUPPLIER, dismissed(COLLECT, 'not_relevant', '2027-01-21')] });
    await button(page, /^Dismiss/, 1).click();
    await page.getByRole('button', { name: 'Not relevant', exact: true }).click();
    await expect(page.getByText('Hidden until Thu 21 Jan.', { exact: true })).toBeVisible();
    expect(ctl.tapBodies).toEqual([{ p_action_id: COLLECT.id, p_tap: 'dismiss', p_reason: 'not_relevant' }]);
  });

  test('AC-8: "Figure looks wrong" thanks the owner and says the card stays away', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER]);
    await openToday(page);
    ctl.taps.push({ state: 'dismissed', then: [dismissed(SUPPLIER, 'figure_looks_wrong', null)] });
    await button(page, /^Dismiss/).click();
    await page.getByRole('button', { name: 'Figure looks wrong', exact: true }).click();
    await expect(page.getByText('Thank you. We will check this figure. The card stays away until then.', { exact: true })).toBeVisible();
    expect(ctl.tapBodies).toEqual([{ p_action_id: SUPPLIER.id, p_tap: 'dismiss', p_reason: 'figure_looks_wrong' }]);
  });

  test('AC-9: Undo brings the card back; too late says so', async ({ page }) => {
    const ctl = await routeActions(page, [done(SUPPLIER), COLLECT]);
    await openToday(page);
    ctl.taps.push({ state: 'open', then: [SUPPLIER, COLLECT] });
    await button(page, /^Undo/).click();
    await expect(page.getByText('₹47.1L', { exact: true })).toBeVisible();
    await expect(page.getByText(MARKED_DONE, { exact: true })).toHaveCount(0);

    ctl.rows = [done(SUPPLIER), COLLECT];
    ctl.taps.push({ state: 'done' }); // the Done that the row above reflects
    await button(page, /^Done/).click();
    await expect(page.getByText(MARKED_DONE, { exact: true })).toBeVisible();
    ctl.taps.push({ code: 'AIB61' });
    await button(page, /^Undo/).click();
    await expect(page.getByText('It is too late to undo. The card returns by itself if the problem remains.', { exact: true })).toBeVisible();
    await expect(page.getByText(COULDNT_SAVE, { exact: true })).toHaveCount(0);
  });

  test('AC-10: busy three times → "couldn\'t save", the card unchanged and Done still there', async ({ page }) => {
    const ctl = await routeActions(page, [SUPPLIER]);
    await openToday(page);
    ctl.taps.push({ code: '55P03' }, { code: '55P03' }, { code: '55P03' });
    await button(page, /^Done/).click();
    await page.clock.runFor(2_500);
    await expect(page.getByText(COULDNT_SAVE, { exact: true })).toBeVisible();
    expect(ctl.tapBodies).toHaveLength(3);
    await expect(page.getByText('₹47.1L', { exact: true })).toBeVisible();
    await expect(button(page, /^Done/)).toBeVisible();
  });

  test('AC-4, 14: a hidden card says why with no amount; a closed one is one line', async ({ page }) => {
    await routeActions(page, [hidden(SUPPLIER, 'too_old'), closed(COLLECT, 'confirmed')]);
    await openToday(page);
    await expect(page.getByText(SUPPLIER_TITLE, { exact: true })).toBeVisible();
    await expect(page.getByText('Waiting for Tally to sync again', { exact: true })).toBeVisible();
    await expect(page.getByText('Confirmed by Tally', { exact: true })).toBeVisible();
    // Only the cards: the Cash tile below them rightly shows its own rupee figure.
    const all = (await body(page).textContent()) ?? '';
    const cards = all.slice(all.indexOf('To do this week'), all.indexOf('Business health'));
    expect(cards).toContain(SUPPLIER_TITLE);
    expect(cards).toContain('Confirmed by Tally');
    expect(cards).not.toContain('₹');
    await expect(body(page).getByRole('button', { name: /^(Why\?|Done)/ })).toHaveCount(0);
  });

  test('AC-2: a failing actions call leaves Today with the health section and no error', async ({ page }) => {
    await routeActions(page, 'server-error');
    await openToday(page);
    await expect(page.getByText('70 of 100', { exact: true })).toBeVisible();
    await expect(page.getByText('To do this week', { exact: true })).toHaveCount(0);
    await expect(page.getByText('No action this week from the figures we could check.', { exact: true })).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Try again', exact: true })).toHaveCount(0);
  });

  test('AC-3: no card → one line below the health section', async ({ page }) => {
    await routeActions(page, []);
    await openToday(page);
    await expect(page.getByText('No action this week from the figures we could check.', { exact: true })).toBeVisible();
  });

  test('AC-11: the accountant sees the cards and "Why?", nothing to tap', async ({ page }) => {
    await routeActions(page, [SUPPLIER, done(COLLECT)], 'accountant');
    await openToday(page);
    await expect(page.getByText(SUPPLIER_TITLE, { exact: true })).toBeVisible();
    await expect(button(page, /^Why\?/)).toBeVisible();
    await expect(body(page).getByRole('button', { name: /^(Done|Dismiss|Undo)/ })).toHaveCount(0);
  });
});
