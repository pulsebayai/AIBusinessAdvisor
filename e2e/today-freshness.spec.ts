import type { Locator, Page } from '@playwright/test';

import { expect, test } from './helpers/test';
import { routeNoHealth } from './helpers/today-checks';
import { BUSINESS, STATE } from './helpers/users';

// 02 step 5 (tests first): the Today header freshness line on the web build.
// `today_header` is fulfilled by page.route per state (no DB state needed beyond the signed-in
// fixture owner); page.clock drives the 5-min polls, the 10-min "Couldn't refresh" rule and IST
// midnight. Every fake time is in the past, so the stored session never looks expired to the
// client and no auth call is needed while the clock runs. UX-AC-1..10 and 12 (web live node).

const RPC = '**/rest/v1/rpc/today_header';
const NEXA_ID = 'b0000000-0000-4000-8000-000000000001'; // fixtures/nexa/seed.sql
const NBSP = '\u00a0';
const POLL_MS = 300_000;

const S6 = 'Not yet synced with Tally';
const F3 = 'Tally data being checked';
const S7_TITLE = 'Your advice will appear here';
const S7_BODY =
  "Once your Tally data is connected and checked, you'll see your business health and the 1–2 things to do today.";
const S7B_BODY =
  "Your Tally data is coming in. We show a figure only after it matches Tally. Then you'll see your business health and the 1–2 things to do today.";
const E6 = "We couldn't load your business. Try again.";

// ---------------------------------------------------------------- helpers

type Header = { status: string; asOf: string | null };
type Mode = Header | 'offline' | 'server-error';
type HeaderRoute = { mode: Mode; posts: number };

/** Fulfils every today_header POST from `ctl.mode`; change `mode` to change the next answer. */
async function routeHeader(page: Page, initial: Mode): Promise<HeaderRoute> {
  const ctl: HeaderRoute = { mode: initial, posts: 0 };
  // 05b: a fresh or stale header must not reach real, rated health data on hosted dev.
  await routeNoHealth(page);
  await page.route(RPC, async (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.posts += 1;
    const m = ctl.mode;
    if (m === 'offline') return route.abort('internetdisconnected');
    if (m === 'server-error') {
      return route.fulfill({ status: 500, json: { message: 'e2e: server error' } });
    }
    return route.fulfill({
      status: 200,
      headers: { 'access-control-allow-origin': '*' },
      json: [
        {
          business_id: NEXA_ID,
          business_name: BUSINESS.nexa,
          sector: 'electronics',
          role: 'owner',
          as_of: m.asOf,
          freshness_status: m.status,
        },
      ],
    });
  });
  return ctl;
}

/**
 * Records, in the page, the fake-clock time at which each today_header request starts
 * (supabase-js binds `fetch` at client creation, after init scripts). Lets a test tell a poll
 * from a foreground refetch by time, not by arrival order.
 */
async function recordHeaderCalls(page: Page) {
  await page.addInitScript(() => {
    const w = window as unknown as { __headerCalls: number[] };
    w.__headerCalls = [];
    const orig = window.fetch.bind(window);
    window.fetch = (input: RequestInfo | URL, init?: RequestInit) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
      if (url.includes('/rest/v1/rpc/today_header')) w.__headerCalls.push(Date.now());
      return orig(input, init);
    };
  });
}

const headerCalls = (page: Page) =>
  page.evaluate(() => (window as unknown as { __headerCalls: number[] }).__headerCalls.slice());
const fakeNow = (page: Page) => page.evaluate(() => Date.now());

/** The freshness line (its accessible name starts with "Data status: "). */
const line = (page: Page): Locator => page.getByLabel(/^Data status: /);

async function openToday(page: Page) {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
}

/** The visible words of the line (icon excluded), whitespace kept as rendered (NBSP stays). */
async function visibleWords(page: Page): Promise<string> {
  return line(page).evaluate((el) =>
    Array.from(el.querySelectorAll('*'))
      .filter((n) => n.getAttribute('aria-hidden') !== 'true' && !n.closest('[aria-hidden="true"]'))
      .filter((n) => Array.from(n.childNodes).some((c) => c.nodeType === Node.TEXT_NODE))
      .map((n) => n.textContent ?? '')
      .join(''),
  );
}

async function iconGlyph(page: Page): Promise<string> {
  return line(page).evaluate(
    (el) => el.querySelector('[aria-hidden="true"]')?.textContent?.trim() ?? '',
  );
}

/** Expects the line's accessible name, visible words (exact, NBSP before AM/PM) and icon. */
async function expectLine(page: Page, words: string, spoken: string, icon: string) {
  await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${spoken}`);
  expect(await visibleWords(page)).toBe(words);
  expect(await iconGlyph(page)).toBe(icon);
}

const at = (iso: string) => ({ time: new Date(iso) });

// ---------------------------------------------------------------- states

test.describe('owner', () => {
  test.use({ storageState: STATE.owner });

  test('UX-AC-1: not_synced shows ○ "Not yet synced with Tally" and the S7 body', async ({ page }) => {
    await routeHeader(page, { status: 'not_synced', asOf: null });
    await openToday(page);
    await expectLine(page, S6, S6, '○');
    const body = page.getByTestId('today-body');
    await expect(body.getByText(S7_TITLE, { exact: true })).toBeVisible();
    await expect(body.getByText(S7_BODY, { exact: true })).toBeVisible();
    await expect(body.getByText(S7B_BODY, { exact: true })).toHaveCount(0);
  });

  test('UX-AC-2: fresh, same IST day → ✓ "Tally synced today, 8:42 AM" and the S7b body', async ({ page }) => {
    await page.clock.install(at('2026-12-22T04:00:00Z')); // 09:30 IST
    await routeHeader(page, { status: 'fresh', asOf: '2026-12-22T03:12:00Z' });
    await openToday(page);
    await expectLine(page, `Tally synced today, 8:42${NBSP}AM`, 'Tally synced today, 8:42 AM', '✓');
    const body = page.getByTestId('today-body');
    await expect(body.getByText(S7_TITLE, { exact: true })).toBeVisible();
    await expect(body.getByText(S7B_BODY, { exact: true })).toBeVisible();
    await expect(body.getByText(S7_BODY, { exact: true })).toHaveCount(0);
    const rest = (await body.innerText()).replace(S7_TITLE, '').replace(S7B_BODY, '');
    expect(rest, 'S7b body adds no figures').not.toMatch(/\d/);
    expect(rest).not.toContain('₹');
  });

  const dayLabels = [
    {
      name: 'previous IST day → "yesterday"',
      now: '2026-12-22T04:00:00Z',
      asOf: '2026-12-21T15:30:00Z',
      text: `yesterday, 9:00${NBSP}PM`,
      spoken: 'yesterday, 9:00 PM',
    },
    {
      name: 'older date, same IST year → weekday date (UX-AC-11 spoken in full)',
      now: '2026-12-22T04:00:00Z',
      asOf: '2026-12-20T15:30:00Z',
      text: `Sun 20 Dec, 9:00${NBSP}PM`,
      spoken: 'Sunday 20 December, 9:00 PM',
    },
    {
      name: 'another year → date with year',
      now: '2026-12-22T04:00:00Z',
      asOf: '2025-12-20T15:30:00Z',
      text: `20 Dec 2025, 9:00${NBSP}PM`,
      spoken: '20 December 2025, 9:00 PM',
    },
    {
      name: 'as_of 1 h ahead of the device clock on the next IST day → absolute date, never "tomorrow"',
      now: '2026-12-21T18:00:00Z', // 23:30 IST, 21 Dec
      asOf: '2026-12-21T19:00:00Z', // 00:30 IST, 22 Dec
      text: `Tue 22 Dec, 12:30${NBSP}AM`,
      spoken: 'Tuesday 22 December, 12:30 AM',
    },
  ];
  for (const c of dayLabels) {
    test(`UX-AC-3: ${c.name}`, async ({ page }) => {
      await page.clock.install(at(c.now));
      await routeHeader(page, { status: 'fresh', asOf: c.asOf });
      await openToday(page);
      await expectLine(page, `Tally synced ${c.text}`, `Tally synced ${c.spoken}`, '✓');
    });
  }

  test('UX-AC-5: stale → ◷ "Tally synced {when} · Update delayed on our side", nothing asks the owner to act', async ({
    page,
  }) => {
    await page.clock.install(at('2026-12-22T04:00:00Z'));
    await routeHeader(page, { status: 'stale', asOf: '2026-12-22T03:12:00Z' });
    await openToday(page);
    await expectLine(
      page,
      `Tally synced today, 8:42${NBSP}AM · Update delayed on our side`,
      'Tally synced today, 8:42 AM. Update delayed on our side.',
      '◷',
    );
    const header = (await line(page).innerText()) + (await line(page).getAttribute('aria-label'));
    expect(header).not.toMatch(/\byou\b|\byour\b|please|turn on|open tally|check your/i);
    await expect(page.getByTestId('today-body').getByText(S7B_BODY, { exact: true })).toBeVisible();
  });

  test('UX-AC-6: being_checked → ◷ "Tally data being checked" with no digit, even with as_of set', async ({
    page,
  }) => {
    await page.clock.install(at('2026-12-22T04:00:00Z'));
    await routeHeader(page, { status: 'being_checked', asOf: '2026-12-22T03:12:00Z' });
    await openToday(page);
    await expectLine(page, F3, F3, '◷');
    expect(await line(page).innerText()).not.toMatch(/\d/);
    expect(await line(page).getAttribute('aria-label')).not.toMatch(/\d/);
    await expect(page.getByTestId('today-body').getByText(S7B_BODY, { exact: true })).toBeVisible();
  });

  const unknowns: { name: string; header: Header }[] = [
    { name: 'unknown status "paused"', header: { status: 'paused', asOf: '2026-12-22T03:12:00Z' } },
    { name: 'fresh with null as_of', header: { status: 'fresh', asOf: null } },
    { name: 'stale with null as_of', header: { status: 'stale', asOf: null } },
  ];
  for (const u of unknowns) {
    test(`UX-AC-7: ${u.name} → F3, no crash`, async ({ page }) => {
      const errors: string[] = [];
      page.on('pageerror', (e) => errors.push(e.message));
      await page.clock.install(at('2026-12-22T04:00:00Z'));
      await routeHeader(page, u.header);
      await openToday(page);
      await expectLine(page, F3, F3, '◷');
      await expect(page.getByText(E6, { exact: true })).toHaveCount(0);
      expect(errors).toEqual([]);
    });
  }

  for (const timezoneId of ['UTC', 'America/New_York']) {
    test.describe(`device zone ${timezoneId}`, () => {
      test.use({ timezoneId });

      test('UX-AC-4: as_of 18:35Z reads "today, 12:05 AM" (IST date, not the device date)', async ({ page }) => {
        await page.clock.install(at('2026-12-22T04:00:00Z')); // 22 Dec IST; 21 Dec in New York
        await routeHeader(page, { status: 'fresh', asOf: '2026-12-21T18:35:00Z' });
        await openToday(page);
        await expectLine(page, `Tally synced today, 12:05${NBSP}AM`, 'Tally synced today, 12:05 AM', '✓');
      });
    });
  }

  // ---------------------------------------------------------------- refresh

  test('UX-AC-9: every 5 min today_header is called again, silently (no loading text, focus kept)', async ({
    page,
  }) => {
    await page.clock.install(at('2026-12-22T04:00:00Z'));
    await recordHeaderCalls(page);
    const ctl = await routeHeader(page, { status: 'fresh', asOf: '2026-12-22T03:12:00Z' });
    await openToday(page);
    const heading = page.getByRole('heading', { name: BUSINESS.nexa, exact: true });
    await expect(heading).toBeFocused();
    await expect.poll(() => headerCalls(page)).toHaveLength(1);

    // Flag any loading text or busy region that appears during the silent refetch.
    await page.evaluate(() => {
      const w = window as unknown as { __loadingSeen: boolean };
      w.__loadingSeen = false;
      new MutationObserver(() => {
        const t = document.body.innerText;
        if (/Loading/.test(t) || document.querySelector('[aria-busy="true"]')) w.__loadingSeen = true;
      }).observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true });
    });

    const t0 = await fakeNow(page);
    ctl.mode = { status: 'fresh', asOf: '2026-12-22T03:47:00Z' }; // a new answer makes the refetch visible
    await page.clock.runFor(POLL_MS);
    await expect.poll(() => headerCalls(page)).toHaveLength(2);
    const second = (await headerCalls(page))[1];
    expect(second - t0, 'second call ~5 min after the first').toBeGreaterThanOrEqual(POLL_MS - 5_000);
    expect(second - t0).toBeLessThanOrEqual(POLL_MS + 5_000);
    await expect(line(page)).toHaveAttribute('aria-label', 'Data status: Tally synced today, 9:17 AM');
    await expect(heading).toBeFocused();
    expect(await page.evaluate(() => (window as unknown as { __loadingSeen: boolean }).__loadingSeen)).toBe(false);
  });

  test('UX-AC-9: back in the foreground after > 1 min → exactly one call; after ≤ 1 min → none', async ({
    page,
  }) => {
    await page.clock.install(at('2026-12-22T04:00:00Z'));
    await recordHeaderCalls(page);
    await routeHeader(page, { status: 'fresh', asOf: '2026-12-22T03:12:00Z' });
    await openToday(page);
    await expect.poll(() => headerCalls(page)).toHaveLength(1);

    const setVisibility = (state: 'hidden' | 'visible') =>
      page.evaluate((s) => {
        Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => s });
        Object.defineProperty(document, 'hidden', { configurable: true, get: () => s === 'hidden' });
        const at = Date.now(); // fake time of the change, read before any refetch can start
        document.dispatchEvent(new Event('visibilitychange'));
        return at;
      }, state);

    // ≤ 1 min in the background: no foreground refetch. The next call must be the 5-min poll.
    await setVisibility('hidden');
    await page.clock.runFor(30_000);
    const v1 = await setVisibility('visible');
    await page.clock.runFor(POLL_MS);
    await expect.poll(async () => (await headerCalls(page)).filter((t) => t >= v1 + POLL_MS - 1_000)).toHaveLength(1);
    expect(
      (await headerCalls(page)).filter((t) => t >= v1 - 1_000 && t < v1 + POLL_MS - 1_000),
      'no call on return after ≤ 1 min',
    ).toEqual([]);

    // > 1 min in the background: no polls while hidden, exactly one call on return.
    const h2 = await setVisibility('hidden');
    await page.clock.runFor(2 * POLL_MS);
    expect((await headerCalls(page)).filter((t) => t >= h2), 'no polls while hidden').toEqual([]);
    const v2 = await setVisibility('visible');
    await expect.poll(async () => (await headerCalls(page)).filter((t) => t >= v2)).toHaveLength(1);
    // Sync point: the next poll, then count what happened between return and that poll.
    await page.clock.runFor(POLL_MS);
    await expect.poll(async () => (await headerCalls(page)).filter((t) => t >= v2 + POLL_MS - 1_000)).toHaveLength(1);
    expect(
      (await headerCalls(page)).filter((t) => t >= v2 && t < v2 + POLL_MS - 1_000),
      'exactly one call on return after > 1 min',
    ).toHaveLength(1);
  });

  test('UX-AC-8: offline for 10 min → F4 "Couldn\'t refresh" with ◷, header and body stay, no E6; a success brings F1 back', async ({
    page,
  }) => {
    await page.clock.install(at('2026-12-22T04:00:00Z'));
    await recordHeaderCalls(page);
    const ctl = await routeHeader(page, { status: 'fresh', asOf: '2026-12-22T03:12:00Z' });
    await openToday(page);
    await expectLine(page, `Tally synced today, 8:42${NBSP}AM`, 'Tally synced today, 8:42 AM', '✓');

    ctl.mode = 'offline';
    await page.clock.runFor(POLL_MS); // 5 min: one failed poll, last success < 10 min ago
    await expect.poll(() => headerCalls(page)).toHaveLength(2);
    await expect.poll(() => ctl.posts).toBe(2);
    await expectLine(page, `Tally synced today, 8:42${NBSP}AM`, 'Tally synced today, 8:42 AM', '✓');
    await expect(page.getByText(E6, { exact: true })).toHaveCount(0);

    await page.clock.runFor(POLL_MS); // 10 min: second failed poll → F4
    await expect(line(page)).toHaveAttribute(
      'aria-label',
      "Data status: Tally synced today, 8:42 AM. Couldn't refresh.",
    );
    expect(await visibleWords(page)).toBe(`Tally synced today, 8:42${NBSP}AM · Couldn't refresh`);
    expect(await iconGlyph(page)).toBe('◷');
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    await expect(page.getByText('Electronics', { exact: true })).toBeVisible();
    await expect(page.getByTestId('today-body').getByText(S7B_BODY, { exact: true })).toBeVisible();
    await expect(page.getByText(E6, { exact: true })).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Try again', exact: true })).toHaveCount(0);

    ctl.mode = 'server-error'; // a 5xx is a failed refetch too: F4 stays, still no E6
    await page.clock.runFor(POLL_MS);
    await expect.poll(() => ctl.posts).toBe(4);
    await expect(line(page)).toHaveAttribute(
      'aria-label',
      "Data status: Tally synced today, 8:42 AM. Couldn't refresh.",
    );
    await expect(page.getByText(E6, { exact: true })).toHaveCount(0);

    ctl.mode = { status: 'fresh', asOf: '2026-12-22T03:12:00Z' };
    await page.clock.runFor(POLL_MS);
    await expectLine(page, `Tally synced today, 8:42${NBSP}AM`, 'Tally synced today, 8:42 AM', '✓');
  });

  test('UX-AC-10: "today" at 23:58 IST reads "yesterday" after the 00:03 IST refetch', async ({ page }) => {
    await page.clock.install(at('2026-12-21T18:28:00Z')); // 23:58 IST, 21 Dec
    await routeHeader(page, { status: 'fresh', asOf: '2026-12-21T18:20:00Z' }); // 23:50 IST
    await openToday(page);
    await expectLine(page, `Tally synced today, 11:50${NBSP}PM`, 'Tally synced today, 11:50 PM', '✓');

    await page.clock.runFor(POLL_MS); // ≈ 00:03 IST, 22 Dec
    await expect(line(page)).toHaveAttribute('aria-label', 'Data status: Tally synced yesterday, 11:50 PM');
    expect(await visibleWords(page)).toBe(`Tally synced yesterday, 11:50${NBSP}PM`);
  });

  // ---------------------------------------------------------------- web live node (UX-AC-12, O3)

  test('UX-AC-12 web: the polite live node announces once on a state change and never on a time-only change', async ({
    page,
  }) => {
    await page.clock.install(at('2026-12-21T18:28:00Z')); // 23:58 IST
    const ctl = await routeHeader(page, { status: 'fresh', asOf: '2026-12-21T18:20:00Z' });
    await openToday(page);
    await expect(line(page)).toHaveAttribute('aria-label', 'Data status: Tally synced today, 11:50 PM');

    // The visible line is not a live region; exactly one polite node carries data-status words.
    expect(await line(page).evaluate((el) => el.closest('[aria-live]') === null)).toBe(true);
    expect(await line(page).evaluate((el) => el.querySelector('[aria-live]') === null)).toBe(true);

    // Record every new non-empty text of any live region from here on.
    await page.evaluate(() => {
      const w = window as unknown as { __announced: string[] };
      w.__announced = [];
      const last = new Map<Element, string>();
      for (const el of Array.from(document.querySelectorAll('[aria-live]'))) last.set(el, el.textContent ?? '');
      new MutationObserver(() => {
        for (const el of Array.from(document.querySelectorAll('[aria-live]'))) {
          const text = el.textContent ?? '';
          if (last.get(el) !== text) {
            last.set(el, text);
            if (text.trim()) w.__announced.push(`${el.getAttribute('aria-live')}|${text}`);
          }
        }
      }).observe(document.body, { subtree: true, childList: true, characterData: true });
    });
    const announced = () => page.evaluate(() => (window as unknown as { __announced: string[] }).__announced.slice());
    // First render announced nothing.
    expect(
      await page.evaluate(() =>
        Array.from(document.querySelectorAll('[aria-live]')).map((el) => el.textContent ?? '').filter((t) => /Data status/.test(t)),
      ),
      'nothing announced on first render',
    ).toEqual([]);

    // Time-only change 1: IST midnight turns "today" into "yesterday".
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute('aria-label', 'Data status: Tally synced yesterday, 11:50 PM');
    expect(await announced(), 'no announcement on a time-only change (midnight)').toEqual([]);

    // Time-only change 2: a newer as_of, same status.
    // Served at the ≈00:08 IST poll, so as_of must be earlier (a future as_of shows the absolute date).
    ctl.mode = { status: 'fresh', asOf: '2026-12-21T18:35:00Z' }; // 00:05 IST, 22 Dec
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute('aria-label', 'Data status: Tally synced today, 12:05 AM');
    expect(await announced(), 'no announcement on a time-only change (new as_of)').toEqual([]);

    // State change: fresh → stale. Exactly one polite announcement with the new line.
    ctl.mode = { status: 'stale', asOf: '2026-12-21T18:35:00Z' };
    await page.clock.runFor(POLL_MS); // ≈ 00:13 IST
    const staleName = 'Data status: Tally synced today, 12:05 AM. Update delayed on our side.';
    await expect(line(page)).toHaveAttribute('aria-label', staleName);
    await expect.poll(announced).toEqual([`polite|${staleName}`]);

    // Same state, later as_of: still one.
    ctl.mode = { status: 'stale', asOf: '2026-12-21T18:45:00Z' }; // 00:15 IST
    await page.clock.runFor(POLL_MS); // ≈ 00:18 IST
    await expect(line(page)).toHaveAttribute(
      'aria-label',
      'Data status: Tally synced today, 12:15 AM. Update delayed on our side.',
    );
    expect(await announced(), 'no second announcement while the state stays stale').toEqual([`polite|${staleName}`]);

    // State change: stale → being_checked. One more.
    ctl.mode = { status: 'being_checked', asOf: '2026-12-21T18:45:00Z' };
    await page.clock.runFor(POLL_MS);
    await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${F3}`);
    await expect.poll(announced).toEqual([`polite|${staleName}`, `polite|Data status: ${F3}`]);
  });
});
