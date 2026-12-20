import { expect, test } from './write-guard';

/**
 * 01b AC-21 (d) — signed out, `/` and a deep link land on Sign-in (auth redirect); Today is never
 * shown. Fresh browser context (no session); read-only, under the write guard (AC-22).
 */
for (const path of ['/', '/?from=smoke']) {
  test(`(d) signed out, ${path} lands on Sign-in`, async ({ page }) => {
    const errors: string[] = [];
    page.on('pageerror', (e) => errors.push(e.name));
    await page.goto(path);
    await expect(page).toHaveURL(/\/sign-in(\?.*)?$/);
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Send code', exact: true })).toBeVisible();
    expect(errors, 'no uncaught page errors').toEqual([]);
  });
}
