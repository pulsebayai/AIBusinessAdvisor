import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';

import { AxeBuilder } from '@axe-core/playwright';
import type { Browser, Page } from '@playwright/test';

import { makeAdmin, markNotified, passedCheck, platformAnswers, routePlatform, totp } from './helpers/platform';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE, createUser, editSession, mintSession, uniqueEmail, type StorageState } from './helpers/users';

// 09 steps 7 and 8 (AC-13, 17, 21, 22): the admin page, the authenticator, the owner's access code and the company question.

const button = (page: Page, name: string | RegExp) => page.getByRole('button', { name, exact: true });
const title = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });

async function seriousAxe(page: Page): Promise<string[]> {
  const { violations } = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
  return violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`);
}
const sideways = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
const doubleText = (page: Page) =>
  page.evaluate(() => {
    const texts = Array.from(document.querySelectorAll<HTMLElement>('#root *'))
      .filter((el) => !el.dataset.doubled && Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent?.trim()))
      .map((el) => [el, getComputedStyle(el).fontSize, getComputedStyle(el).lineHeight] as const);
    for (const [el, font, line] of texts) {
      el.dataset.doubled = '1';
      el.style.fontSize = `${parseFloat(font) * 2}px`;
      if (line.endsWith('px')) el.style.lineHeight = `${parseFloat(line) * 2}px`;
    }
  });

async function signedIn(browser: Browser, baseURL: string | undefined, email: string): Promise<Page> {
  await createUser(email);
  const session = await mintSession(email);
  const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as Exclude<StorageState, undefined>, () => session);
  return (await browser.newContext({ storageState: state, baseURL })).newPage();
}

test('@local-only an admin sets up an authenticator and invites; the owner enters the code, and answers for the company', async ({ browser, baseURL, secrets }) => {
  test.setTimeout(90_000);
  const adminEmail = uniqueEmail('admin');
  const ownerEmail = uniqueEmail('invited');
  secrets.add(adminEmail).add(ownerEmail);
  const tag = ownerEmail.split('@')[0].slice(-8);
  const tallyName = `TALLY COMPANY ${tag} (test)`;
  const admin = await signedIn(browser, baseURL, adminEmail);

  await admin.goto('/platform');
  await expect(title(admin, 'This page is not available')).toBeVisible();
  makeAdmin(adminEmail);
  await admin.goto('/platform');
  await button(admin, 'Set up my authenticator').click();
  await button(admin, 'Start').click();
  await expect(admin.getByRole('img', { name: 'Picture to scan with your authenticator app' })).toBeVisible();
  const key = (await admin.getByText(/^([A-Z2-7]{4} )+[A-Z2-7]{1,4}$/).innerText()).trim();
  secrets.add(key);
  expect(await seriousAxe(admin)).toEqual([]);
  await admin.getByLabel('Authenticator code').fill(totp(key));
  await button(admin, 'Continue').click();
  await expect(admin.getByText('Your authenticator is set up.')).toBeVisible();

  // A sign-in by email alone does not open the page; the authenticator's next code does.
  const again = await (async () => {
    const session = await mintSession(adminEmail);
    const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as Exclude<StorageState, undefined>, () => session);
    return (await browser.newContext({ storageState: state, baseURL })).newPage();
  })();
  await again.goto('/platform');
  await expect(title(again, 'Enter your authenticator code')).toBeVisible();
  await expect(again.getByLabel('Company name in Tally')).toHaveCount(0);
  await again.getByLabel('Authenticator code').fill(totp(key));
  await button(again, 'Continue').click();
  await expect(again.getByLabel('Company name in Tally')).toBeVisible();
  await again.context().close();

  // No Tally list exists here: the search and the live check are answered for it, the invitation is real.
  const company = randomUUID();
  const check = randomUUID();
  passedCheck(adminEmail, check, company, tallyName);
  await routePlatform(admin, {
    admin_find: [{ company_id: company, name: tallyName, books_from: '2024-04-01', last_synced_at: null, twin: false, state: 'free' }],
    admin_start_check: check,
    admin_check: 'passed',
  });
  await admin.goto('/platform');
  await admin.getByLabel('Company name in Tally').fill('tally');
  await button(admin, 'Search').click();
  await button(admin, `Choose: ${tallyName}`).click();
  await admin.getByLabel("Owner's email").fill(ownerEmail);
  await admin.getByLabel('Business name in the app').fill(`Invited ${tag}`);
  await button(admin, 'Retailer').click();
  await admin.getByLabel('State code').fill('KA');
  await button(admin, 'Create the access code').click();
  await expect(title(admin, 'Read this code to the owner')).toBeVisible();
  const code = (await admin.getByText(/^\d{4} \d{4}$/).innerText()).replace(' ', '');
  secrets.add(code);
  await expect(admin.getByText('Waiting for the notice').first()).toBeVisible();

  const owner = await signedIn(browser, baseURL, ownerEmail);
  await owner.goto('/');
  await expect(title(owner, 'Your invitation is almost ready')).toBeVisible();
  markNotified(ownerEmail);
  await button(owner, 'Check again').click();
  await owner.getByLabel('8-digit access code').fill(code === '00000000' ? '00000001' : '00000000');
  await button(owner, 'Open my business').click();
  await expect(owner.getByText(/^That code did not work\./)).toBeVisible();
  expect(await seriousAxe(owner)).toEqual([]);
  await owner.getByLabel('8-digit access code').fill(code);
  await button(owner, 'Open my business').click();

  await expect(title(owner, 'Is this your company?')).toBeVisible();
  await expect(owner.getByText(tallyName)).toBeVisible();
  await expect(owner.getByText(`In this app: Invited ${tag}`)).toBeVisible();
  await button(owner, 'Not my company').click();
  await expect(title(owner, 'Thank you for telling us')).toBeVisible();
  await owner.reload();
  await button(owner, 'It is my company after all').click();
  // The consent wording is not reviewed for real businesses yet, so its page says so (04b).
  await expect(owner.getByText('We are still preparing this step. We will contact you.')).toBeVisible();

  await admin.reload();
  await expect(admin.getByText(/^The owner said this is not their company/).first()).toBeVisible();
  await button(admin, `Remove owner ${ownerEmail} from Invited ${tag}`).click();
  await button(admin, 'Yes, remove').click();
  await expect(admin.getByText('The owner is removed.')).toBeVisible();
  await owner.goto('/');
  await expect(owner.getByText(/^You don't have access to this business any more\./)).toBeVisible();
  await admin.context().close();
  await owner.context().close();
});

test.describe('with fixed answers', () => {
  test.use({ storageState: STATE.owner });

  test('AC-21: an owner has no menu entry, and the address says it is not available', async ({ page }) => {
    await page.goto('/');
    await expect(title(page, BUSINESS.nexa)).toBeVisible();
    const asked = page.waitForResponse((r) => r.url().endsWith('/rpc/admin_state') && r.request().method() === 'POST');
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    expect(await (await asked).json()).toMatchObject({ is_admin: false });
    await expect(page.getByRole('button', { name: /^Data connection/ })).toBeVisible();
    await expect(page.getByRole('button', { name: /^Platform access/ })).toHaveCount(0);
    await page.goto('/platform');
    await expect(title(page, 'This page is not available')).toBeVisible();
    expect(await seriousAxe(page)).toEqual([]);
  });

  for (const width of [320, 1280]) {
    test(`AC-22: every step of the admin page at ${width} px: axe, no sideways scrolling, target size, 200% text, keyboard`, async ({ page }) => {
      const answers = platformAnswers();
      await page.setViewportSize({ width, height: 800 });
      await routePlatform(page, answers);
      const good = async () => {
        expect(await seriousAxe(page)).toEqual([]);
        expect(await sideways(page)).toBeLessThanOrEqual(1);
        const small = await page.getByRole('button').evaluateAll((all) => all.map((b) => b.getBoundingClientRect()).filter((r) => r.width > 0 && (r.width < 44 || r.height < 44)).length);
        expect(small, 'buttons under 44 × 44').toBe(0);
        await doubleText(page);
        expect(await sideways(page), 'sideways scrolling with 200% text').toBeLessThanOrEqual(1);
      };
      await page.goto('/platform');
      await expect(title(page, 'Businesses')).toBeVisible();
      await page.getByLabel('Company name in Tally').fill('asha');
      await page.keyboard.press('Enter');
      await expect(page.getByText('2 companies found')).toBeVisible();
      await good();
      await button(page, 'Choose: Asha Traders (test)').focus();
      await page.keyboard.press('Enter');
      await expect(title(page, 'Call the owner')).toBeFocused();
      await good();
      answers.admin_check = 'passed';
      await expect(title(page, 'Who is the owner?')).toBeFocused({ timeout: 10_000 });
      await button(page, 'Create the access code').click();
      await expect(page.getByText('Choose the type of business.')).toBeVisible();
      await good();
      await page.getByLabel("Owner's email").fill('asha@nexa.test');
      await button(page, 'Retailer').click();
      await page.getByLabel('State code').fill('KA');
      await button(page, 'Create the access code').click();
      await expect(title(page, 'Read this code to the owner')).toBeFocused();
      await good();
      await button(page, 'Remove owner bharat@nexa.test from Bharat Stores (test)').click();
      await expect(button(page, 'Yes, remove')).toBeVisible();
      await good();
    });

    test(`AC-22: the owner's access code and the company question at ${width} px`, async ({ page }) => {
      const answers: Record<string, unknown> = { today_header: [], my_invitation: 'ready' };
      await page.setViewportSize({ width, height: 800 });
      await routePlatform(page, answers);
      // Someone who never had a business: the last one seen is remembered per person.
      await page.addInitScript(() => Object.keys(localStorage).filter((k) => k.startsWith('aiba.lastBusinessId')).forEach((k) => localStorage.removeItem(k)));
      for (const [state, heading] of [['ready', 'Enter your access code'], ['waiting', 'Your invitation is almost ready'], ['ended', 'This invitation has ended']]) {
        answers.my_invitation = state;
        await page.goto('/');
        await expect(title(page, heading)).toBeFocused();
        expect(await seriousAxe(page)).toEqual([]);
        expect(await sideways(page)).toBeLessThanOrEqual(1);
      }
    });
  }
});
