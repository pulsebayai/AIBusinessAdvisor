import { readFileSync } from 'node:fs';

import { AxeBuilder } from '@axe-core/playwright';
import type { Browser, Page } from '@playwright/test';

import { localBusiness } from './helpers/connection';
import { agreed, notifyPerson } from './helpers/people';
import { routePlatform } from './helpers/platform';
import { expect, test } from './helpers/test';
import { NEXA_ID } from './helpers/today-checks';
import { BUSINESS, FIXTURE, STATE, createUser, editSession, mintSession, uniqueEmail, type StorageState } from './helpers/users';

// 10 (AC-1 to 4, 6, 8, 9, 12, 14): the People page, and a delegate's way in and out.

const button = (page: Page, name: string | RegExp) => page.getByRole('button', { name, exact: true });
const title = (page: Page, name: string | RegExp) => page.getByRole('heading', { name, exact: true });
async function seriousAxe(page: Page): Promise<string[]> {
  const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  return violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`);
}
const sideways = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);

async function signedIn(browser: Browser, baseURL: string | undefined, email: string): Promise<Page> {
  const session = await mintSession(email);
  const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as Exclude<StorageState, undefined>, () => session);
  return (await browser.newContext({ storageState: state, baseURL })).newPage();
}
const invite = async (page: Page, email: string) => {
  await page.goto('/people');
  await page.getByLabel("The person's email").fill(email);
  await button(page, 'Create the access code').click();
  await expect(title(page, 'Read this code to the person')).toBeFocused();
  return (await page.getByText(/^\d{4} \d{4}$/).innerText()).replace(' ', '');
};
const enter = async (page: Page, code: string) => {
  await page.getByLabel('8-digit access code').fill(code);
  await button(page, 'Open my business').click();
};

test('@local-only the owner adds a delegate, who adds another, cannot consent, and is removed', async ({ browser, baseURL, secrets }) => {
  test.setTimeout(90_000);
  const [ownerEmail, cfoEmail, thirdEmail] = [uniqueEmail('people-owner'), uniqueEmail('people-cfo'), uniqueEmail('people-third')];
  secrets.add(ownerEmail).add(cfoEmail).add(thirdEmail);
  const name = `People ${ownerEmail.split('@')[0].slice(-8)}`;
  await localBusiness(ownerEmail, name);
  agreed(ownerEmail);

  const owner = await signedIn(browser, baseURL, ownerEmail);
  await owner.goto('/');
  await button(owner, 'Menu').click();
  await owner.getByRole('button', { name: /^People/ }).click();
  await expect(title(owner, `Who has access to ${name}`)).toBeVisible();
  const code = await invite(owner, cfoEmail);
  secrets.add(code);

  await createUser(cfoEmail);
  const cfo = await signedIn(browser, baseURL, cfoEmail);
  await cfo.goto('/');
  await enter(cfo, code);
  await expect(title(cfo, name)).toBeVisible();
  await cfo.goto('/data-connection');
  await expect(cfo.getByText(/^Agreed|^The owner agreed/).first()).toBeVisible();
  await expect(button(cfo, 'Withdraw consent')).toHaveCount(0);

  // The delegate's own invitation waits until the owner was emailed.
  const second = await invite(cfo, thirdEmail);
  secrets.add(second);
  await createUser(thirdEmail);
  const third = await signedIn(browser, baseURL, thirdEmail);
  await third.goto('/');
  await expect(title(third, 'Your invitation is almost ready')).toBeVisible();
  notifyPerson(thirdEmail);
  await button(third, 'Check again').click();
  await enter(third, second);
  await expect(title(third, name)).toBeVisible();

  await cfo.goto('/people');
  await expect(cfo.getByText(thirdEmail)).toBeVisible();
  await expect(cfo.getByRole('button', { name: /^Remove/ })).toHaveCount(0);
  await owner.goto('/people');
  await button(owner, `Remove ${cfoEmail}`).click();
  await button(owner, 'Yes, remove').click();
  await expect(owner.getByText('The person is removed.')).toBeVisible();
  await cfo.goto('/');
  await expect(cfo.getByText(/^You don't have access to this business any more\./)).toBeVisible();

  await third.goto('/people');
  await button(third, 'Leave this business').click();
  await button(third, 'Yes, leave').click();
  await expect(title(third, 'No business linked yet')).toBeVisible();
  for (const page of [owner, cfo, third]) await page.context().close();
});

test.describe('with fixed answers', () => {
  test.use({ storageState: STATE.owner });
  for (const width of [320, 1280]) {
    test(`AC-14: the page at ${width} px: axe, no sideways scrolling, target size, 200% text, keyboard`, async ({ page }) => {
      const at = '2026-12-27T05:00:00Z';
      await page.setViewportSize({ width, height: 800 });
      await routePlatform(page, {
        today_header: [{ business_id: NEXA_ID, business_name: BUSINESS.nexa, sector: 'electronics', role: 'owner', as_of: null, freshness_status: 'not_synced' }],
        invite_person: { invite_id: 'i2', code: '12345678' },
        people: {
          can_add: true, can_remove: true,
          people: [
            { user_id: 'u1', email: FIXTURE.owner, role: 'owner', is_me: true, added_by: null, added_at: at },
            { user_id: 'u2', email: 'cfo.with.a.long.address@nexa.test', role: 'delegate', is_me: false, added_by: FIXTURE.owner, added_at: at },
          ],
          invitations: ['ready', 'waiting_notice', 'expired', 'stopped'].map((state, i) => ({
            id: `i${i}`, email: `new${i}@nexa.test`, invited_by: FIXTURE.owner, created_at: at, expires_at: '2027-01-10T05:00:00Z', state, can_cancel: i < 2,
          })),
        },
      });
      const good = async () => {
        expect(await seriousAxe(page)).toEqual([]);
        expect(await sideways(page)).toBeLessThanOrEqual(1);
        const small = await page.getByRole('button').evaluateAll((all) => all.map((b) => b.getBoundingClientRect()).filter((r) => r.width > 0 && (r.width < 44 || r.height < 44)).length);
        expect(small, 'buttons under 44 × 44').toBe(0);
      };
      await page.goto('/people');
      await expect(title(page, 'Invitations')).toBeVisible();
      await button(page, 'Remove cfo.with.a.long.address@nexa.test').focus();
      await page.keyboard.press('Enter');
      await expect(button(page, 'Yes, remove')).toBeVisible();
      await good();
      await page.getByLabel("The person's email").fill('new@nexa.test');
      await page.keyboard.press('Enter');
      await expect(title(page, 'Read this code to the person')).toBeFocused();
      await good();
      await page.evaluate(() => {
        for (const el of Array.from(document.querySelectorAll<HTMLElement>('#root *')).filter((e) => Array.from(e.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent?.trim()))) {
          const { fontSize, lineHeight } = getComputedStyle(el);
          el.dataset.size = `${parseFloat(fontSize) * 2}px ${lineHeight.endsWith('px') ? `${parseFloat(lineHeight) * 2}px` : lineHeight}`;
        }
        for (const el of Array.from(document.querySelectorAll<HTMLElement>('[data-size]'))) [el.style.fontSize, el.style.lineHeight] = (el.dataset.size ?? '').split(' ');
      });
      expect(await sideways(page), 'sideways scrolling with 200% text').toBeLessThanOrEqual(1);
    });
  }
});
