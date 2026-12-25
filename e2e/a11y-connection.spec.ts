import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import { NO_CONSENT, routeConnection, withProblem, type Answers } from './helpers/connection';
import { expect, test } from './helpers/test';
import { STATE } from './helpers/users';

// 04b step 10 (AC-13): the two screens at phone and desktop width: axe, no sideways scrolling, keyboard.

test.use({ storageState: STATE.owner });

async function seriousAxe(page: Page): Promise<string[]> {
  const { violations } = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  return violations
    .filter((v) => v.impact === 'serious' || v.impact === 'critical')
    .map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`);
}

const connection = (over: Record<string, unknown>): Answers => {
  const a = withProblem();
  return { ...a, connection: { ...a.connection, ...over } };
};

const SCREENS: { name: string; path: string; answers: () => Answers; ready: string }[] = [
  { name: 'a problem to fix', path: '/data-connection', answers: withProblem, ready: 'Your figures' },
  { name: 'no consent yet', path: '/data-connection', answers: () => connection(NO_CONSENT), ready: 'Let us read your Tally data' },
  {
    name: 'withdrawn',
    path: '/data-connection',
    answers: () => connection({ consent_state: 'withdrawn_deleting', can_give: true }),
    ready: 'Deleting our copy',
  },
  { name: 'the consent wording', path: '/consent', answers: () => connection(NO_CONSENT), ready: 'E2E consent wording' },
];

for (const width of [320, 1280]) {
  for (const s of SCREENS) {
    test(`AC-13: ${s.name} at ${width} px has no serious axe finding and does not scroll sideways`, async ({ page }) => {
      await page.setViewportSize({ width, height: 800 });
      await routeConnection(page, s.answers());
      await page.goto(s.path);
      await expect(page.getByRole('heading', { name: s.ready, exact: true })).toBeVisible();
      expect(await seriousAxe(page)).toEqual([]);
      expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBeLessThanOrEqual(1);
    });
  }

  test(`AC-13: the withdraw question at ${width} px: focus starts on "Keep my data", stays inside, Escape keeps`, async ({ page }) => {
    await page.setViewportSize({ width, height: 800 });
    const { posts } = await routeConnection(page, withProblem());
    await page.goto('/data-connection');
    const open = page.getByRole('button', { name: 'Withdraw consent', exact: true });
    await open.focus();
    await page.keyboard.press('Enter');
    const keep = page.getByRole('button', { name: 'Keep my data', exact: true });
    const confirm = page.getByRole('button', { name: 'Withdraw and delete', exact: true });
    await expect(keep).toBeFocused();
    expect(await seriousAxe(page)).toEqual([]);
    await page.keyboard.press('Tab');
    await expect(confirm).toBeFocused();
    await page.keyboard.press('Tab');
    await expect(open).not.toBeFocused();
    await page.keyboard.press('Escape');
    await expect(keep).toHaveCount(0);
    await expect(open).toBeFocused();
    expect(posts.filter((p) => p.name === 'withdraw_consent')).toEqual([]);
  });
}
