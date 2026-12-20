import { expect, test as base, type Page } from '@playwright/test';

import { seenIds, waitForOtp } from './mailpit';
import { FIXTURE } from './users';

/**
 * `test` with a leak guard (AC-27): every console message and page error is captured, and
 * after the test none may contain an email the test used, an OTP it read, a JWT (`eyJ…`)
 * or a secret key. Register extra values with `secrets.add(…)`; `requestCode` does so.
 */
export const test = base.extend<{ secrets: Set<string>; consoleLines: string[] }>({
  // eslint-disable-next-line no-empty-pattern -- Playwright fixtures must destructure their first argument
  secrets: async ({}, provide) => {
    await provide(new Set<string>(Object.values(FIXTURE)));
  },
  consoleLines: [
    async ({ page, secrets }, provide) => {
      const lines: string[] = [];
      page.on('console', (m) => lines.push(m.text()));
      page.on('pageerror', (e) => lines.push(`${e.name}: ${e.message}`));
      await provide(lines);
      const leaks = findLeaks(lines, secrets);
      // The message counts leaks; it never repeats the leaked value.
      expect(leaks, `console output leaks ${leaks.length} email/code/token value(s)`).toEqual([]);
    },
    { auto: true },
  ],
});

export { expect };

const TOKEN_SHAPES = [/eyJ[A-Za-z0-9_-]{10,}/, /sb_secret_[A-Za-z0-9_-]{8,}/];

export function findLeaks(lines: string[], secrets: Set<string>): number[] {
  const out: number[] = [];
  lines.forEach((line, i) => {
    if ([...secrets].some((s) => s && line.includes(s)) || TOKEN_SHAPES.some((re) => re.test(line))) {
      out.push(i);
    }
  });
  return out;
}

/** Sign-in screen → "Send code" for `email` → OTP screen. Returns the emailed code (never logged). */
export async function requestCode(page: Page, email: string, secrets?: Set<string>): Promise<string> {
  secrets?.add(email);
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
  const seen = await seenIds(email);
  await page.getByLabel('Email', { exact: true }).fill(email);
  await page.getByRole('button', { name: 'Send code', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeVisible();
  const code = await waitForOtp(email, seen);
  secrets?.add(code);
  return code;
}

/** Full UI sign-in: Sign-in → OTP from Mailpit → typed into "6-digit code" (auto-submits). */
export async function signInViaUi(page: Page, email: string, secrets?: Set<string>): Promise<void> {
  const code = await requestCode(page, email, secrets);
  await page.getByLabel('6-digit code', { exact: true }).fill(code);
}
