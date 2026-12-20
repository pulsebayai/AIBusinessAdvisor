import type { Page, Request } from '@playwright/test';

import { expect, test } from './helpers/test';
import { BUSINESS, FIXTURE, STATE } from './helpers/users';

// Today shell on the web build with real local data (fixture sessions from auth.setup.ts).
// Integration proofs of step 9; network faults via page.route only.

const RPC = '**/rest/v1/rpc/today_header';
const S6 = 'Not yet synced with Tally';
const S7_TITLE = 'Your advice will appear here';
const S7_BODY =
  "Once your Tally data is connected and checked, you'll see your business health and the 1–2 things to do today.";
const E6 = "We couldn't load your business. Try again.";
const E7 = "You don't have access to this business any more. Sign out and sign in with another email.";

const businessHeading = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });

test.describe('owner', () => {
  test.use({ storageState: STATE.owner });

  test('AC-3: Today shows name, sector chip and S6, with data only from rpc(today_header)', async ({ page }) => {
    const restCalls: Request[] = [];
    page.on('request', (r) => {
      if (r.url().includes('/rest/v1/')) restCalls.push(r);
    });
    await page.goto('/');
    await expect(businessHeading(page, BUSINESS.nexa)).toBeVisible();
    await expect(page.getByText('Electronics', { exact: true })).toBeVisible();
    await expect(page.getByText(S6, { exact: true })).toBeVisible();

    expect(restCalls.length, 'Today loads its header from the Data API').toBeGreaterThan(0);
    for (const r of restCalls) {
      expect(new URL(r.url()).pathname).toBe('/rest/v1/rpc/today_header');
      expect(r.method()).toBe('POST');
    }
  });

  test('AC-12: never-synced Today shows icon + S6 and S7, with no figures or ₹ in the body', async ({ page }) => {
    await page.goto('/');
    const freshness = page.getByLabel(`Data status: ${S6}`, { exact: true });
    await expect(freshness).toBeVisible();
    const freshnessText = (await freshness.innerText()).replace(S6, '').trim();
    expect(freshnessText, 'freshness line carries an icon glyph beside the words').not.toBe('');

    const body = page.getByTestId('today-body');
    await expect(body.getByText(S7_TITLE, { exact: true })).toBeVisible();
    await expect(body.getByText(S7_BODY, { exact: true })).toBeVisible();
    const rest = (await body.innerText()).replace(S7_TITLE, '').replace(S7_BODY, '');
    expect(rest).not.toMatch(/\d/);
    expect(rest).not.toContain('₹');
  });

  test('AC-13: a failing today_header shows the brand and E6 without stale data; Try again recovers', async ({
    page,
  }) => {
    await page.goto('/');
    await expect(businessHeading(page, BUSINESS.nexa)).toBeVisible(); // a good load first

    await page.route(RPC, (route) => route.fulfill({ status: 500, json: { message: 'e2e: server error' } }));
    await page.reload();
    await expect(page.getByText(E6, { exact: true })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'AI Business Advisor', exact: true })).toBeVisible();
    await expect(page.getByText(BUSINESS.nexa, { exact: true })).toHaveCount(0);
    await expect(page.getByText('Electronics', { exact: true })).toHaveCount(0);

    await page.unroute(RPC);
    await page.getByRole('button', { name: 'Try again', exact: true }).click();
    await expect(businessHeading(page, BUSINESS.nexa)).toBeVisible();
    await expect(page.getByText(E6, { exact: true })).toHaveCount(0);
  });

  test('AC-13: an unreachable today_header (network error) shows E6', async ({ page }) => {
    await page.route(RPC, (route) => route.abort('internetdisconnected'));
    await page.goto('/');
    await expect(page.getByText(E6, { exact: true })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Try again', exact: true })).toBeVisible();
  });

  test('AC-14: membership gone after a good load (0 rows) shows E7 with Sign out', async ({ page }) => {
    await page.goto('/');
    await expect(businessHeading(page, BUSINESS.nexa)).toBeVisible();

    await page.route(RPC, (route) => route.fulfill({ status: 200, json: [] }));
    await page.reload();
    await expect(page.getByText(E7, { exact: true })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
    await expect(page.getByText('No business linked yet', { exact: true })).toHaveCount(0);
    await expect(page.getByText(BUSINESS.nexa, { exact: true })).toHaveCount(0);
  });
});

test.describe('multi (2 memberships)', () => {
  test.use({ storageState: STATE.multi });

  test('AC-11: Today opens on the name-first business, with no picker', async ({ page }) => {
    await page.goto('/');
    await expect(businessHeading(page, BUSINESS.nexa)).toBeVisible();
    await expect(page.getByText(BUSINESS.other, { exact: true })).toHaveCount(0);
    for (const role of ['combobox', 'listbox', 'radiogroup', 'tablist'] as const) {
      await expect(page.getByRole(role)).toHaveCount(0);
    }
  });
});

test.describe('nomember (0 memberships)', () => {
  test.use({ storageState: STATE.nomember });

  test('AC-10: S8 with the email and Sign out; "/" does not reach Today', async ({ page }) => {
    await page.goto('/');
    await expect(page.getByRole('heading', { name: 'No business linked yet', exact: true })).toBeVisible();
    await expect(
      page.getByText(
        `${FIXTURE.nomember} isn't linked to a business. Ask the person who set up AI Business Advisor to add you, or sign in with a different email.`,
        { exact: true },
      ),
    ).toBeVisible();
    await expect(page.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
    // Not Today: no menu, no freshness line, no S7.
    await expect(page.getByRole('button', { name: 'Menu' })).toHaveCount(0);
    await expect(page.getByText(S6, { exact: true })).toHaveCount(0);
    await expect(page.getByText(S7_TITLE, { exact: true })).toHaveCount(0);
  });
});
