import { expect, test } from './write-guard';

// E8 (spec Copy): shown only after an unrequested sign-out; never on a clean signed-out launch.
const E8 = 'You were signed out for your security. Sign in again.';

// Smoke (prod-safe, read-only; 01b AC-21 c, under the AC-22 write guard): the app build opens and renders Sign-in for a signed-out
// visitor. No sign-in, no data written, no admin key needed.
test('app opens on Sign-in', async ({ page }) => {
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(e.name));
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
  await expect(page.getByRole('textbox', { name: 'Email', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Send code', exact: true })).toBeVisible();
  await expect(page.getByText(E8, { exact: true })).toHaveCount(0);
  expect(errors, 'no uncaught page errors').toEqual([]);
});
