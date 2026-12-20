import { readFileSync } from 'node:fs';

import type { Browser, Page } from '@playwright/test';

import { expect, test } from './helpers/test';
import { BUSINESS, editSession, FIXTURE, hasAuthEntry, mintSession, STATE, type StorageState } from './helpers/users';

// Session restore, sign-out and expiry on the web build (integration proofs of step 8).
// Sign-out tests use their own minted session, so they never revoke the shared setup ones.

const S9 = "You've signed out.";
const E8 = 'You were signed out for your security. Sign in again.';

const readState = (file: string) => JSON.parse(readFileSync(file, 'utf8')) as StorageState;

/** A new page whose storage holds a fresh, independent owner session. */
async function ownPage(browser: Browser): Promise<Page> {
  const session = await mintSession(FIXTURE.owner);
  const state = editSession(readState(STATE.owner), () => session);
  const context = await browser.newContext({ storageState: state });
  return context.newPage();
}

async function authEntries(page: Page) {
  return page.evaluate(() => Object.keys(window.localStorage).map((name) => ({ name })));
}

test.describe('stored session', () => {
  test.use({ storageState: STATE.owner });

  test('AC-9: a reload keeps the session and opens Today without sign-in', async ({ page }) => {
    await page.goto('/');
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await page.reload();
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toHaveCount(0);
  });
});

test.describe('sign-out', () => {
  async function signOutFromMenu(page: Page) {
    // Two loads of Today with different URLs, so the entry before the sign-out is an in-app
    // Today entry (one goto, or the same URL twice, leaves only about:blank behind it).
    await page.goto('/?e2e=history');
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await page.goto('/');
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  }

  test('AC-15: ☰ → Sign out clears the session, shows S9, and Back does not return to Today', async ({
    browser,
  }) => {
    const page = await ownPage(browser);
    const lines: string[] = [];
    page.on('console', (m) => lines.push(m.text()));
    await signOutFromMenu(page);

    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    await expect(page.getByText(S9, { exact: true })).toBeVisible();
    expect(hasAuthEntry(await authEntries(page)), 'stored session is cleared').toBe(false);

    await page.goBack();
    expect(page.url(), 'Back lands on an in-app entry').not.toBe('about:blank');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toHaveCount(0);
    expect(lines.filter((l) => /eyJ[A-Za-z0-9_-]{10,}|owner@nexa\.test/.test(l)), 'AC-27').toEqual([]);
    await page.context().close();
  });

  test('AC-15: sign-out completes when the logout request fails', async ({ browser }) => {
    const page = await ownPage(browser);
    await page.route('**/auth/v1/logout**', (route) => route.abort('internetdisconnected'));
    await signOutFromMenu(page);

    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    await expect(page.getByText(S9, { exact: true })).toBeVisible();
    expect(hasAuthEntry(await authEntries(page)), 'stored session is cleared').toBe(false);
    await page.context().close();
  });
});

test.describe('expired session', () => {
  // An expired access token with a refresh token auth does not know: supabase-js must refresh
  // on launch, auth answers refresh_token_not_found, and the app lands on Sign-in with E8.
  test.use({
    // eslint-disable-next-line no-empty-pattern -- Playwright fixtures must destructure their first argument
    storageState: async ({}, provide) => {
      await provide(
        editSession(readState(STATE.owner), (s) => ({
          ...s,
          expires_at: Math.floor(Date.now() / 1000) - 3600,
          refresh_token: 'e2einvalidrefreshtoken',
        })),
      );
    },
  });

  test('AC-16: an invalid refresh token lands on Sign-in with E8', async ({ page }) => {
    await page.goto('/');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    await expect(page.getByText(E8, { exact: true })).toBeVisible();
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toHaveCount(0);
  });
});
