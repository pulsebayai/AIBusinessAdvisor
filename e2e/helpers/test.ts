import { expect, test as base, type Page } from '@playwright/test';

import { seenIds, waitForOtp } from './mailpit';
import { isHostedTarget } from './target';
import { FIXTURE, mintOtp } from './users';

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

/**
 * 01b AC-20 hosted mode (`E2E_TARGET` ≠ local): the browser's `POST /auth/v1/otp` is fulfilled
 * with `200 {}` by `page.route`, so no email leaves; a counter proves no OTP request reached the
 * network. Registered once per page; returns the counter.
 */
type OtpIntercept = { posted: number; fulfilled: number };
const intercepts = new WeakMap<Page, OtpIntercept>();

const isOtpPost = (method: string, url: string) => {
  try {
    return method === 'POST' && new URL(url).pathname.endsWith('/auth/v1/otp');
  } catch {
    return false;
  }
};

export async function interceptOtpSend(page: Page): Promise<OtpIntercept> {
  const existing = intercepts.get(page);
  if (existing) return existing;
  const counter: OtpIntercept = { posted: 0, fulfilled: 0 };
  intercepts.set(page, counter);
  page.on('request', (r) => {
    if (isOtpPost(r.method(), r.url())) counter.posted += 1;
  });
  await page.route('**/auth/v1/otp**', async (route) => {
    if (!isOtpPost(route.request().method(), route.request().url())) return route.fallback();
    counter.fulfilled += 1;
    await route.fulfill({ status: 200, json: {} });
  });
  return counter;
}

/**
 * Sign-in screen → "Send code" for `email` → OTP screen. Returns the code (never logged).
 * Local: the code is read from Mailpit (a real send). Hosted (01b AC-20): the send is
 * intercepted and the code is minted with admin `generate_link`, then verified through the UI
 * against real hosted auth.
 */
export async function requestCode(page: Page, email: string, secrets?: Set<string>): Promise<string> {
  secrets?.add(email);
  await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
  if (isHostedTarget()) {
    const counter = await interceptOtpSend(page);
    const before = counter.posted;
    await page.getByLabel('Email', { exact: true }).fill(email);
    await page.getByRole('button', { name: 'Send code', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeVisible();
    expect(counter.posted - before, 'one OTP request per "Send code"').toBe(1);
    expect(counter.posted - counter.fulfilled, 'OTP requests that reached the network').toBe(0);
    const code = await mintOtp(email);
    secrets?.add(code);
    return code;
  }
  const seen = await seenIds(email);
  await page.getByLabel('Email', { exact: true }).fill(email);
  await page.getByRole('button', { name: 'Send code', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeVisible();
  const code = await waitForOtp(email, seen);
  secrets?.add(code);
  return code;
}

/** Full UI sign-in: Sign-in → OTP (Mailpit locally, generate_link hosted) → typed into "6-digit code" (auto-submits). */
export async function signInViaUi(page: Page, email: string, secrets?: Set<string>): Promise<void> {
  const code = await requestCode(page, email, secrets);
  await page.getByLabel('6-digit code', { exact: true }).fill(code);
}
