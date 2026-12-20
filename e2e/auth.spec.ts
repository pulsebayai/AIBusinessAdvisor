import { expect, requestCode, signInViaUi, test } from './helpers/test';
import { BUSINESS, createUser, FIXTURE, uniqueEmail } from './helpers/users';

// Real local auth + Mailpit. Integration proofs of steps 7–8 on the web build (plan step 10).
// AC-27 is enforced on every test here by the leak guard in helpers/test.ts.

const C5 = 'Code is wrong or expired. Request a new one.';
const E8 = 'You were signed out for your security. Sign in again.';
const s2 = (email: string) =>
  `We sent a 6-digit code to ${email}. It can take a minute to arrive. Check your spam folder too.`;

test.describe('Sign-in with email OTP', () => {
  // @local-only (01b AC-20): proves a real email with a code was sent (Mailpit); hosted runs
  // intercept the send, so this case runs on the local stack only.
  test('AC-1: known and unknown emails get the same OTP screen; one request with create_user', { tag: '@local-only' }, async ({
    page,
    secrets,
  }) => {
    const known = uniqueEmail('known');
    await createUser(known);
    const unknown = uniqueEmail('unknown');
    const screens: string[] = [];
    const otpCalls: string[] = [];
    page.on('request', (r) => {
      if (r.url().includes('/auth/v1/otp')) otpCalls.push(r.postData() ?? '');
    });

    for (const email of [known, unknown]) {
      const before = otpCalls.length;
      await page.goto('/sign-in');
      await requestCode(page, email, secrets); // also proves an email with a code was sent
      await expect(page.getByText(s2(email), { exact: true })).toBeVisible();
      const calls = otpCalls.slice(before);
      expect(calls, 'signInWithOtp is called once per "Send code"').toHaveLength(1);
      expect(JSON.parse(calls[0]) as Record<string, unknown>).toMatchObject({ create_user: true });
      const text = await page.locator('#root').innerText();
      // Same screen apart from the address and the running countdown.
      screens.push(text.split(email).join('<email>').replace(/\d+:\d\d/g, '<m:ss>'));
    }
    expect(screens[1], 'copy must not reveal whether the account exists').toBe(screens[0]);
  });

  test('AC-4: a wrong code shows the C5 message, clears and refocuses the field, stays on OTP', async ({
    page,
    secrets,
  }) => {
    const email = uniqueEmail('wrong');
    await page.goto('/sign-in');
    const code = await requestCode(page, email, secrets);
    const wrong = code === '000000' ? '111111' : '000000';
    const field = page.getByLabel('6-digit code', { exact: true });

    await field.fill(wrong); // auto-submits at 6 digits
    await expect(page.getByText(C5, { exact: true })).toBeVisible();
    await expect(field).toHaveValue('');
    await expect(field).toBeFocused();
    await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeVisible();

    // The real code still works afterwards (no membership → No business).
    await field.fill(code);
    await expect(page.getByRole('heading', { name: 'No business linked yet', exact: true })).toBeVisible();
  });

  test('AC-9: signed out, "/" shows Sign-in; after sign-in the user lands on Today', async ({ page, secrets }) => {
    await page.goto('/');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    await expect(page).toHaveURL(/\/sign-in$/);
    await expect(page.getByRole('button', { name: 'Menu' })).toHaveCount(0);
    // Clean signed-out launch (no stored session): no E8 "signed out for your security".
    await expect(page.getByText(E8, { exact: true })).toHaveCount(0);

    await signInViaUi(page, FIXTURE.other, secrets);
    await expect(page.getByRole('heading', { name: BUSINESS.other, exact: true })).toBeVisible();
    await expect(page).toHaveURL(/\/$/);
  });
});
