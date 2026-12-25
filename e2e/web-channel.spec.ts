import { readFileSync } from 'node:fs';

import type { Browser, Page } from '@playwright/test';

import { expect, test } from './helpers/test';
import { BUSINESS, editSession, FIXTURE, hasAuthEntry, mintSession, STATE, type StorageState } from './helpers/users';

// Web channel: the browser sign-in ends at its limits, "Sign out everywhere" reaches other browsers, and
// the page runs under its content policy. Each test mints its own sessions; `global` sign-out revokes every
// session of its user, so it uses the `other` fixture user, never the shared setup ones.

const E8 = 'You were signed out for your security. Sign in again.';
const S9 = "You've signed out.";
const FAILED = "We couldn't sign you out everywhere. You're still signed in. Check your internet and try again.";
const DAY = 24 * 60 * 60 * 1000;

async function pageFor(browser: Browser, email: string, extra: Record<string, string> = {}): Promise<Page> {
  const session = await mintSession(email);
  const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as StorageState, () => session);
  for (const o of state.origins) {
    // Only the session: the setup user's other entries (last business) belong to that user.
    o.localStorage = o.localStorage.filter((i) => hasAuthEntry([i]));
    o.localStorage.push(...Object.entries(extra).map(([name, value]) => ({ name, value })));
  }
  return (await browser.newContext({ storageState: state })).newPage();
}
const heading = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });
const signedIn = async (page: Page) =>
  hasAuthEntry(await page.evaluate(() => Object.keys(window.localStorage).map((name) => ({ name }))));

test.describe('sign-in limits', () => {
  test('8 days unused: ends with E8 and the stored session is removed', async ({ browser }) => {
    const page = await pageFor(browser, FIXTURE.owner);
    await page.clock.setFixedTime(Date.now() + 8 * DAY);
    await page.goto('/');
    await expect(heading(page, 'Sign in')).toBeVisible();
    await expect(page.getByText(E8, { exact: true })).toBeVisible();
    await expect.poll(() => signedIn(page)).toBe(false);
    await page.context().close();
  });

  // The token has expired by then, so it is refreshed first: this also proves that a refresh does not
  // restart the 30 days.
  test('31 days after sign-in, used yesterday: ends with E8', async ({ browser }) => {
    const now = Date.now() + 31 * DAY;
    const page = await pageFor(browser, FIXTURE.owner, { 'aiba.web.lastUsed': String(now - DAY) });
    await page.clock.setFixedTime(now);
    await page.goto('/');
    await expect(heading(page, 'Sign in')).toBeVisible();
    await expect(page.getByText(E8, { exact: true })).toBeVisible();
    await expect.poll(() => signedIn(page)).toBe(false);
    await page.context().close();
  });
});

test.describe('Sign out everywhere', () => {
  const everywhere = async (page: Page) => {
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    await page.getByRole('button', { name: 'Sign out everywhere', exact: true }).click();
  };

  test('ends this browser now and another browser at its next refresh', async ({ browser }) => {
    const lost = await pageFor(browser, FIXTURE.other);
    const mine = await pageFor(browser, FIXTURE.other);
    for (const p of [lost, mine]) {
      await p.goto('/');
      await expect(heading(p, BUSINESS.other)).toBeVisible();
    }
    await everywhere(mine);
    await expect(heading(mine, 'Sign in')).toBeVisible();
    await expect(mine.getByText(S9, { exact: true })).toBeVisible();

    // Two hours later the other browser's token has expired and its refresh is refused.
    await lost.clock.setFixedTime(Date.now() + 2 * 60 * 60 * 1000);
    await lost.reload();
    await expect(heading(lost, 'Sign in')).toBeVisible();
    await expect(lost.getByText(E8, { exact: true })).toBeVisible();
    for (const p of [lost, mine]) await p.context().close();
  });

  test('offline: says so and stays signed in', async ({ browser }) => {
    const page = await pageFor(browser, FIXTURE.other);
    await page.goto('/');
    await expect(heading(page, BUSINESS.other)).toBeVisible();
    await page.route('**/auth/v1/logout**', (route) => route.abort('internetdisconnected'));
    await everywhere(page);
    await expect(page.getByText(FAILED, { exact: true })).toBeVisible();
    await expect(heading(page, BUSINESS.other)).toBeVisible();
    expect(await signedIn(page)).toBe(true);
    await page.context().close();
  });
});

test.describe('content policy', () => {
  test.use({ storageState: STATE.owner });

  test('the app breaks no rule of its own policy, and foreign code and servers are blocked', async ({ page }) => {
    await page.addInitScript(() => {
      const w = window as unknown as { broken: string[] };
      w.broken = [];
      document.addEventListener('securitypolicyviolation', (e) => w.broken.push(e.effectiveDirective));
    });
    const broken = () => page.evaluate(() => (window as unknown as { broken: string[] }).broken);
    await page.goto('/');
    await expect(heading(page, BUSINESS.nexa)).toBeVisible();
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    await expect(page.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
    expect(await broken()).toEqual([]);

    const ran = await page.evaluate(async () => {
      const s = document.createElement('script');
      s.textContent = 'window.planted = true';
      document.body.append(s);
      const sent = await fetch('https://example.invalid/').then(
        () => true,
        () => false,
      );
      return { planted: 'planted' in window, sent };
    });
    expect(ran).toEqual({ planted: false, sent: false });
    await expect.poll(broken).toEqual(expect.arrayContaining(['script-src-elem', 'connect-src']));
  });
});
