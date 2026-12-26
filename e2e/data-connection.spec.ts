import { readFileSync } from 'node:fs';

import { ageSignIns, CUSTOMERS, NO_CONSENT, localBusiness, routeConnection, withProblem } from './helpers/connection';
import { seenIds, waitForOtp } from './helpers/mailpit';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE, editSession, mintSession, uniqueEmail, type StorageState } from './helpers/users';

// 04b step 10 (AC-2, 3, 4, 7, 10, 12, 13): the Data connection and consent screens in a browser.
// The first test writes real consent, on its own business and only locally; the rest use fixed answers.

test('@local-only an owner agrees, withdraws and agrees again, against the real database', async ({ browser, baseURL, secrets }) => {
  const email = uniqueEmail('consent');
  secrets.add(email);
  const name = `Consent Test ${email.split('@')[0].slice(-8)}`;
  await localBusiness(email, name);
  const session = await mintSession(email);
  const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as Exclude<StorageState, undefined>, () => session);
  const context = await browser.newContext({ storageState: state, baseURL });
  const page = await context.newPage();
  const button = (label: string) => page.getByRole('button', { name: label, exact: true });
  const title = (t: string) => page.getByRole('heading', { name: t, exact: true });

  await page.goto('/');
  await button('Check your Tally connection').click();
  await expect(title('Let us read your Tally data')).toBeVisible();
  await button('Read and decide').click();
  // The wording is the server's, with the business and the contact filled in.
  await expect(title('Let AI Business Advisor read your Tally data')).toBeVisible();
  await expect(title('What we copy')).toBeVisible();
  await expect(page.getByText('support@nexa.test').first()).toBeVisible();
  await expect(page.getByText(/\{(business|contact)\}/)).toHaveCount(0);
  await button('I agree, start copying').click();

  await expect(page.getByText('Thank you. The first copy usually takes a few minutes.')).toBeVisible();
  await expect(title(name)).toBeVisible();
  await expect(page.getByText(/^You agreed on /)).toBeVisible();
  await expect(title('Your data is on its way')).toBeVisible();

  await button('Withdraw consent').click();
  await expect(title(`Withdraw consent for ${name}?`)).toBeVisible();
  await button('Keep my data').click();
  await expect(title(`Withdraw consent for ${name}?`)).toHaveCount(0);
  await expect(page.getByText(/^You agreed on /)).toBeVisible();

  await button('Withdraw consent').click();
  await button('Withdraw and delete').click();
  await expect(title('Deleting our copy')).toBeVisible();
  await page.reload();
  await expect(title('Deleting our copy')).toBeVisible();

  await button('Give consent again').click();
  await button('I agree, start copying').click();
  await expect(page.getByText(/^You agreed on /)).toBeVisible();
  await context.close();
});

test('@local-only A2: an old sign-in needs a fresh emailed code before agreeing; withdrawing does not', async ({ browser, baseURL, secrets }) => {
  const email = uniqueEmail('fresh');
  secrets.add(email);
  await localBusiness(email, `Fresh Code Test ${email.split('@')[0].slice(-8)}`);
  const session = await mintSession(email);
  ageSignIns(email);
  // An expired access token makes the app refresh at start, and the new token keeps the old sign-in time.
  const old = { ...session, expires_at: Math.floor(Date.now() / 1000) - 10 };
  const state = editSession(JSON.parse(readFileSync(STATE.owner, 'utf8')) as Exclude<StorageState, undefined>, () => old);
  const context = await browser.newContext({ storageState: state, baseURL });
  const page = await context.newPage();
  const button = (label: string) => page.getByRole('button', { name: label, exact: true });
  const title = (t: string) => page.getByRole('heading', { name: t, exact: true });
  const user = () =>
    page.evaluate(() => {
      const key = Object.keys(localStorage).find((k) => /^sb-.+-auth-token$/.test(k)) ?? '';
      return (JSON.parse(localStorage.getItem(key) ?? '{}') as { user?: { id?: string } }).user?.id;
    });

  await page.goto('/consent');
  const seen = await seenIds(email);
  const before = await user();
  expect(before).toBeTruthy();
  await button('I agree, start copying').click();
  await expect(title('Confirm it is you')).toBeVisible();
  const code = await waitForOtp(email, seen);
  secrets.add(code);

  await page.getByLabel('6-digit code').fill(code === '000000' ? '000001' : '000000');
  await button('Confirm and agree').click();
  await expect(page.getByText('Code is wrong or expired. Request a new one.')).toBeVisible();
  await page.getByLabel('6-digit code').fill(code);
  await button('Confirm and agree').click();
  await expect(page.getByText('Thank you. The first copy usually takes a few minutes.')).toBeVisible();
  expect(await user()).toBe(before);

  ageSignIns(email);
  await button('Withdraw consent').click();
  await button('Withdraw and delete').click();
  await expect(title('Deleting our copy')).toBeVisible();
  await context.close();
});

test.describe('with fixed answers', () => {
  test.use({ storageState: STATE.owner });

  test('AC-7, AC-10: the menu opens the page; it names the customers to fix, and names appear nowhere else', async ({
    page,
    consoleLines,
  }) => {
    await routeConnection(page, withProblem());
    await page.goto('/');
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await page.getByRole('button', { name: /menu/i }).click();
    await page.getByRole('button', { name: /^Data connection/ }).click();
    await expect(page.getByRole('heading', { name: '12 customers have no credit period' })).toBeVisible();
    for (const customer of CUSTOMERS) await expect(page.getByText(customer).first()).toBeVisible();
    await expect(page.getByText('and 10 more')).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Some figures are not ready' })).toHaveCount(0);
    await expect(page.getByRole('group', { name: /^Overdue money: Off\./ })).toBeVisible();
    await expect(page.getByRole('group', { name: /: On\. Checked against Tally\.$/ })).toHaveCount(6);
    expect(new URL(page.url()).pathname).toBe('/data-connection');
    expect([page.url(), ...consoleLines].join('\n')).not.toMatch(/Bharat|Chandra/);
    const stored = await page.evaluate(() => JSON.stringify({ ...localStorage, ...sessionStorage }));
    expect(stored).not.toMatch(/Bharat|Chandra/);
  });

  test('AC-12: a failed answer shows the error and nothing old; "Try again" loads the page', async ({ page }) => {
    const answers = withProblem();
    answers.failing = ['data_problems'];
    await routeConnection(page, answers);
    await page.goto('/data-connection');
    await expect(page.getByText("We couldn't load this. Try again.")).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Your figures', exact: true })).toHaveCount(0);
    answers.failing = [];
    await page.getByRole('button', { name: 'Try again', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Your figures', exact: true })).toBeVisible();
  });

  test('AC-3: agreeing sends the version that was read, once', async ({ page }) => {
    const answers = withProblem();
    answers.connection = { ...answers.connection, ...NO_CONSENT };
    const { posts } = await routeConnection(page, answers);
    await page.goto('/consent');
    await expect(page.getByText(`Bills of ${BUSINESS.nexa}. Write to support@nexa.test.`)).toBeVisible();
    await page.getByRole('button', { name: 'I agree, start copying', exact: true }).dblclick();
    await expect(page.getByText('Thank you. The first copy usually takes a few minutes.')).toBeVisible();
    const gives = posts.filter((p) => p.name === 'give_consent').map((p) => p.body);
    expect(gives).toEqual([{ p_business_id: answers.connection.business_id, p_version: 'e2e-v1' }]);
  });

  test('back from either page opened directly goes to Today', async ({ page }) => {
    await routeConnection(page, withProblem());
    await page.goto('/data-connection');
    await expect(page.getByRole('heading', { name: 'Data connection', exact: true })).toBeVisible();
    await page.getByRole('button', { name: /back/i }).click();
    await expect.poll(() => new URL(page.url()).pathname).toBe('/');
  });
});
