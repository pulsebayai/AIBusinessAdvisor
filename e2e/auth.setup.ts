import { test as setup } from '@playwright/test';

import { expect, signInViaUi } from './helpers/test';
import { BUSINESS, FIXTURE, STATE } from './helpers/users';

/**
 * Setup project: signs in each read-only fixture user once through the real UI
 * (email → Mailpit OTP → code) and saves its storageState for the web specs. One code
 * per user per run keeps clear of the 60 s per-email OTP limit. `other@nexa.test` is left
 * for auth.spec (AC-9 deep link), and sign-out tests mint their own sessions.
 */
const landing = {
  owner: { role: 'heading', name: BUSINESS.nexa },
  multi: { role: 'heading', name: BUSINESS.nexa }, // C1: name-first business
  nomember: { role: 'heading', name: 'No business linked yet' },
} as const;

for (const who of ['owner', 'multi', 'nomember'] as const) {
  setup(`sign in fixture user: ${who}`, async ({ page }) => {
    await page.goto('/sign-in');
    await signInViaUi(page, FIXTURE[who]);
    await expect(page.getByRole(landing[who].role, { name: landing[who].name, exact: true })).toBeVisible();
    await page.context().storageState({ path: STATE[who] });
  });
}
