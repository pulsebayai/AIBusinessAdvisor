import { expect, test } from '@playwright/test';

// Smoke (prod-safe, read-only): the app build opens and renders Sign-in for a signed-out
// visitor. No sign-in, no data written, no admin key needed.
test('app opens on Sign-in', async ({ page }) => {
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(e.name));
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
  await expect(page.getByRole('textbox', { name: 'Email', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Send code', exact: true })).toBeVisible();
  expect(errors, 'no uncaught page errors').toEqual([]);
});
