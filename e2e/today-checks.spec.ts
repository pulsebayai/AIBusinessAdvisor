import type { Page } from '@playwright/test';

import {
  CLOCK,
  HALF,
  NBSP,
  NEXA_ID,
  OTHER_BUSINESS_ID,
  POLL_MS,
  RING,
  TICK,
  announced,
  expectLine,
  line,
  liveDataStatus,
  openToday,
  recordAnnouncements,
  routeToday,
  type ChecksMode,
} from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE } from './helpers/users';

// 03 step 15 (tests first): the Today line with `today_checks` on the web build.
// Both RPCs are fulfilled by page.route (helpers/today-checks.ts); page.clock fixes "now" and
// drives the 5-min polls. Every fake time is in the past, so the stored session never looks
// expired. UX-AC-1–4, 5 (samples), 6 (404 PGRST202, 500, abort, odd values), P5/A1-6 (one
// update on the first load) and the web live node part of UX-AC-9.

const NOW = '2026-12-22T04:00:00Z'; // 09:30 IST, 22 Dec
const AS_OF = '2026-12-22T03:12:00Z'; // 08:42 IST
const WHEN = `Tally synced today, 8:42${NBSP}AM`;
const WHEN_SPOKEN = 'Tally synced today, 8:42 AM';

const S6 = 'Not yet synced with Tally';
const F3 = 'Tally data being checked';
const E6 = "We couldn't load your business. Try again.";
const S7_TITLE = 'Your advice will appear here';
const S7B_BODY =
  "Your Tally data is coming in. We show a figure only after it matches Tally. Then you'll see your business health and the 1–2 things to do today.";

const at = (iso: string) => ({ time: new Date(iso) });
const fresh = { status: 'fresh', asOf: AS_OF };
const stale = { status: 'stale', asOf: AS_OF };

/** Collects page errors from here on (a crash must not hide behind a fallback line). */
function pageErrors(page: Page): string[] {
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(e.message));
  return errors;
}

async function expectNoErrorScreen(page: Page) {
  await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
  await expect(page.getByText('Electronics', { exact: true })).toBeVisible();
  await expect(page.getByTestId('today-body').getByText(S7B_BODY, { exact: true })).toBeVisible();
  await expect(page.getByText(E6, { exact: true })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Try again', exact: true })).toHaveCount(0);
}

test.describe('owner', () => {
  test.use({ storageState: STATE.owner });

  // ---------------------------------------------------------------- UX-AC-1–3

  test('UX-AC-1: fresh + passed → ✓ "Tally synced today, 8:42 AM · Figures match Tally"; one checks call for Nexa', async ({
    page,
  }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, fresh, { status: 'passed' });
    await openToday(page);
    await expectLine(page, `${WHEN} · Figures match Tally`, `${WHEN_SPOKEN}. Figures match Tally.`, TICK);
    expect(ctl.headerPosts).toBe(1);
    expect(ctl.checksPosts).toBe(1);
    expect(ctl.checksBodies).toEqual([{ p_business_id: NEXA_ID }]);
    await expect(page.getByTestId('today-body').getByText(S7_TITLE, { exact: true })).toBeVisible();
  });

  const partials: { name: string; areas: string[] | null; words: string }[] = [
    { name: '[stock]', areas: ['stock'], words: 'Stock' },
    { name: '[bills, stock]', areas: ['bills', 'stock'], words: 'Bill and stock' },
    { name: '3 areas', areas: ['sales', 'bills', 'stock'], words: 'Some' },
    { name: 'an unknown area key', areas: ['stock', 'warehouse'], words: 'Some' },
    { name: 'two areas, one name with "and" (A1-6)', areas: ['cash_bank', 'stock'], words: 'Some' },
  ];
  for (const p of partials) {
    test(`UX-AC-2: fresh + partial ${p.name} → ◐ "… · ${p.words} figures being checked"`, async ({ page }) => {
      await page.clock.install(at(NOW));
      await routeToday(page, fresh, { status: 'partial', areas: p.areas });
      await openToday(page);
      await expectLine(
        page,
        `${WHEN} · ${p.words} figures being checked`,
        `${WHEN_SPOKEN}. ${p.words} figures being checked.`,
        HALF,
      );
    });
  }

  test('UX-AC-3: fresh + being_checked → ◷ "… · Figures being checked"', async ({ page }) => {
    await page.clock.install(at(NOW));
    await routeToday(page, fresh, { status: 'being_checked', reason: 'checks_failed', areas: [] });
    await openToday(page);
    await expectLine(page, `${WHEN} · Figures being checked`, `${WHEN_SPOKEN}. Figures being checked.`, CLOCK);
  });

  // ---------------------------------------------------------------- UX-AC-4

  for (const timezoneId of ['UTC', 'Asia/Kolkata']) {
    test.describe(`device zone ${timezoneId}`, () => {
      test.use({ timezoneId });

      test('UX-AC-4: too_old → ◷ "Tally synced Sun 20 Dec, 9:00 PM · Waiting for Tally to sync again", no "being checked", no ask', async ({
        page,
      }) => {
        await page.clock.install(at('2026-12-22T16:00:00Z'));
        const asOf = '2026-12-20T15:30:00Z';
        await routeToday(page, { status: 'fresh', asOf }, { status: 'being_checked', reason: 'too_old', areas: [], asOf });
        await openToday(page);
        await expectLine(
          page,
          `Tally synced Sun 20 Dec, 9:00${NBSP}PM · Waiting for Tally to sync again`,
          'Tally synced Sunday 20 December, 9:00 PM. Waiting for Tally to sync again.',
          CLOCK,
        );
        const said = (await line(page).innerText()) + (await line(page).getAttribute('aria-label'));
        expect(said).not.toMatch(/being checked/i);
        expect(said).not.toMatch(/\byou\b|\byour\b|please|turn on|open tally|check your/i);
      });
    });
  }

  // ---------------------------------------------------------------- UX-AC-5 samples

  test('UX-AC-5: being_checked header + passed checks → F3, and today_checks is never called', async ({ page }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, { status: 'being_checked', asOf: AS_OF }, { status: 'passed' });
    await openToday(page);
    await expectLine(page, F3, F3, CLOCK);
    expect(ctl.checksPosts).toBe(0);
  });

  test('UX-AC-5: not_synced → S6, and today_checks is never called', async ({ page }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, { status: 'not_synced', asOf: null }, { status: 'passed' });
    await openToday(page);
    await expectLine(page, S6, S6, RING);
    expect(ctl.checksPosts).toBe(0);
  });

  test('UX-AC-5: stale + partial → F2 (one suffix only)', async ({ page }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, stale, { status: 'partial' });
    await openToday(page);
    await expectLine(
      page,
      `${WHEN} · Update delayed on our side`,
      `${WHEN_SPOKEN}. Update delayed on our side.`,
      CLOCK,
    );
    expect(ctl.checksPosts).toBe(1);
  });

  test('UX-AC-5: stale + being_checked checks → F6', async ({ page }) => {
    await page.clock.install(at(NOW));
    await routeToday(page, stale, { status: 'being_checked', areas: [] });
    await openToday(page);
    await expectLine(page, `${WHEN} · Figures being checked`, `${WHEN_SPOKEN}. Figures being checked.`, CLOCK);
  });

  // ---------------------------------------------------------------- UX-AC-6

  const failures: { name: string; checks: ChecksMode }[] = [
    { name: '404 PGRST202 (old server without the function)', checks: 'missing' },
    { name: '500', checks: 'server-error' },
    { name: 'aborted request', checks: 'abort' },
    { name: 'unknown checks_status', checks: { status: 'paused', reason: null, areas: [] } },
    { name: 'a row of another business only', checks: { status: 'passed', businessId: OTHER_BUSINESS_ID } },
  ];
  for (const f of failures) {
    test(`UX-AC-6: fresh + checks ${f.name} → F1 "Tally synced today, 8:42 AM", no crash, no E6`, async ({ page }) => {
      const errors = pageErrors(page);
      await page.clock.install(at(NOW));
      const ctl = await routeToday(page, fresh, f.checks);
      await openToday(page);
      await expectLine(page, WHEN, WHEN_SPOKEN, TICK);
      expect(ctl.checksPosts).toBe(1);
      await expectNoErrorScreen(page);
      expect(errors).toEqual([]);
    });
  }

  test('UX-AC-6: stale + checks 500 → F2, no E6', async ({ page }) => {
    await page.clock.install(at(NOW));
    await routeToday(page, stale, 'server-error');
    await openToday(page);
    await expectLine(
      page,
      `${WHEN} · Update delayed on our side`,
      `${WHEN_SPOKEN}. Update delayed on our side.`,
      CLOCK,
    );
    await expectNoErrorScreen(page);
  });

  // ---------------------------------------------------------------- P5 / A1-6

  test('P5: the first load waits for today_checks, then shows F5 at once (never F1 first), nothing announced', async ({
    page,
  }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, fresh, { status: 'partial', areas: ['stock'] });
    let release!: () => void;
    ctl.checksGate = new Promise<void>((r) => {
      release = r;
    });
    // Record every line name the page ever shows, from the first render on.
    await page.addInitScript(() => {
      const w = window as unknown as { __names: string[] };
      w.__names = [];
      new MutationObserver(() => {
        for (const el of Array.from(document.querySelectorAll('[aria-label^="Data status: "]'))) {
          const n = el.getAttribute('aria-label') ?? '';
          if (w.__names[w.__names.length - 1] !== n) w.__names.push(n);
        }
      }).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['aria-label'] });
    });
    await page.goto('/');
    await expect.poll(() => ctl.checksPosts).toBe(1);
    await expect(line(page)).toHaveCount(0);
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toHaveCount(0);

    release();
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await expectLine(
      page,
      `${WHEN} · Stock figures being checked`,
      `${WHEN_SPOKEN}. Stock figures being checked.`,
      HALF,
    );
    const names = await page.evaluate(() => (window as unknown as { __names: string[] }).__names);
    expect(names).toEqual([`Data status: ${WHEN_SPOKEN}. Stock figures being checked.`]);
    expect(await liveDataStatus(page), 'nothing announced on the first render').toEqual([]);
  });

  // ---------------------------------------------------------------- polls and UX-AC-9 (web)

  test('each 5-min poll fetches the checks again; passed → partial updates the line', async ({ page }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, fresh, { status: 'passed' });
    await openToday(page);
    await expectLine(page, `${WHEN} · Figures match Tally`, `${WHEN_SPOKEN}. Figures match Tally.`, TICK);

    ctl.checks = { status: 'partial', areas: ['stock'] };
    await page.clock.runFor(POLL_MS);
    await expect.poll(() => ctl.headerPosts).toBe(2);
    await expect.poll(() => ctl.checksPosts).toBe(2);
    await expectLine(
      page,
      `${WHEN} · Stock figures being checked`,
      `${WHEN_SPOKEN}. Stock figures being checked.`,
      HALF,
    );
    expect(ctl.checksBodies).toEqual([{ p_business_id: NEXA_ID }, { p_business_id: NEXA_ID }]);

    ctl.header = { status: 'being_checked', asOf: AS_OF }; // no checks call after this header
    await page.clock.runFor(POLL_MS);
    await expect.poll(() => ctl.headerPosts).toBe(3);
    await expectLine(page, F3, F3, CLOCK);
    expect(ctl.checksPosts).toBe(2);
  });

  test('UX-AC-9 web: passed → partial announces once (polite); an area-only or time-only change announces nothing', async ({
    page,
  }) => {
    await page.clock.install(at(NOW));
    const ctl = await routeToday(page, fresh, { status: 'passed' });
    await openToday(page);
    await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${WHEN_SPOKEN}. Figures match Tally.`);
    expect(await line(page).evaluate((el) => el.closest('[aria-live]') === null)).toBe(true);
    await recordAnnouncements(page);
    expect(await liveDataStatus(page), 'nothing announced on first render').toEqual([]);

    const f5 = `Data status: ${WHEN_SPOKEN}. Stock figures being checked.`;
    ctl.checks = { status: 'partial', areas: ['stock'] };
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute('aria-label', f5);
    await expect.poll(() => announced(page)).toEqual([`polite|${f5}`]);

    // Areas only.
    ctl.checks = { status: 'partial', areas: ['bills', 'stock'] };
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute(
      'aria-label',
      `Data status: ${WHEN_SPOKEN}. Bill and stock figures being checked.`,
    );
    expect(await announced(page), 'no announcement when only the areas change').toEqual([`polite|${f5}`]);

    // Time only (served at ≈ 09:45 IST, so as_of is earlier than the fake now).
    const later = '2026-12-22T03:47:00Z'; // 09:17 IST
    ctl.header = { status: 'fresh', asOf: later };
    ctl.checks = { status: 'partial', areas: ['bills', 'stock'], asOf: later };
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute(
      'aria-label',
      'Data status: Tally synced today, 9:17 AM. Bill and stock figures being checked.',
    );
    expect(await announced(page), 'no announcement when only the time changes').toEqual([`polite|${f5}`]);

    // State change: partial → being_checked. One more.
    const f6 = 'Data status: Tally synced today, 9:17 AM. Figures being checked.';
    ctl.checks = { status: 'being_checked', areas: [], asOf: later };
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute('aria-label', f6);
    await expect.poll(() => announced(page)).toEqual([`polite|${f5}`, `polite|${f6}`]);
  });
});
