import type { Locator, Page } from '@playwright/test';

import { expect } from './test';
import { BUSINESS } from './users';

/**
 * 03 step 15: shared helpers for `today-checks.spec.ts` and `a11y-checks.spec.ts`.
 * `routeToday` fulfils both Today RPCs by `page.route` (no DB state needed beyond the signed-in
 * fixture owner), and the two health RPCs with no rows (05b, `routeNoHealth`); change `ctl.header` / `ctl.checks` between polls to change the next answers.
 * The line helpers read the freshness line as 02's specs do (aria-label "Data status: …",
 * visible words without the aria-hidden icon, NBSP kept).
 */

export const HEADER_RPC = '**/rest/v1/rpc/today_header';
export const CHECKS_RPC = '**/rest/v1/rpc/today_checks';
/** 05b: the health section's two calls (helpers/health.ts answers them with rated rows). */
export const HEALTH_RPCS = ['**/rest/v1/rpc/health_vitals', '**/rest/v1/rpc/health_score'] as const;
/** 06b: the action cards; answered with no rows beside the health calls (no card on a stubbed Today). */
export const ACTIONS_RPC = '**/rest/v1/rpc/actions';
export const NEXA_ID = 'b0000000-0000-4000-8000-000000000001'; // fixtures/nexa/seed.sql
export const OTHER_BUSINESS_ID = 'b0000000-0000-4000-8000-0000000000ff'; // synthetic, never seeded
export const NBSP = '\u00a0';
export const POLL_MS = 300_000;
export const HALF = '\u25D0'; // ◐ (partial)
export const CLOCK = '◷';
export const TICK = '✓';
export const RING = '○';

export type Header = { status: string; asOf: string | null };
export type HeaderMode = Header | 'offline' | 'server-error';

export type Checks = {
  status: string;
  reason?: string | null;
  areas?: string[] | null;
  /** Defaults to the header's as_of. */
  asOf?: string | null;
  businessId?: string;
};
/** `missing` = PostgREST 404 PGRST202 (an old server without the function). */
export type ChecksMode = Checks | 'abort' | 'server-error' | 'missing';

export type TodayRoutes = {
  header: HeaderMode;
  checks: ChecksMode;
  headerPosts: number;
  checksPosts: number;
  /** JSON bodies of the today_checks POSTs, in order. */
  checksBodies: unknown[];
  /** While set, today_checks answers wait for it (to hold the first load). */
  checksGate: Promise<void> | null;
};

const CORS = { 'access-control-allow-origin': '*' };

/**
 * 05b: answers `health_vitals` and `health_score` (and, from 06b, `actions`) with no rows (nothing rated, no card:
 * Today as before), so a spec that stubs
 * a fresh or stale header never reaches real, rated data on hosted dev. Playwright tries the most recently registered
 * route first, so `routeHealth` (helpers/health.ts), which registers its own after this, wins.
 */
export async function routeNoHealth(page: Page) {
  for (const rpc of [...HEALTH_RPCS, ACTIONS_RPC]) {
    await page.route(rpc, (route) =>
      route.request().method() !== 'POST' ? route.fallback() : route.fulfill({ status: 200, headers: CORS, json: [] }),
    );
  }
}

export async function routeToday(page: Page, header: HeaderMode, checks: ChecksMode): Promise<TodayRoutes> {
  const ctl: TodayRoutes = { header, checks, headerPosts: 0, checksPosts: 0, checksBodies: [], checksGate: null };
  await routeNoHealth(page);
  await page.route(HEADER_RPC, async (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.headerPosts += 1;
    const m = ctl.header;
    if (m === 'offline') return route.abort('internetdisconnected');
    if (m === 'server-error') {
      return route.fulfill({ status: 500, headers: CORS, json: { message: 'e2e: server error' } });
    }
    return route.fulfill({
      status: 200,
      headers: CORS,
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
  await page.route(CHECKS_RPC, async (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.checksPosts += 1;
    ctl.checksBodies.push(route.request().postDataJSON());
    if (ctl.checksGate) await ctl.checksGate;
    const m = ctl.checks;
    if (m === 'abort') return route.abort('internetdisconnected');
    if (m === 'server-error') {
      return route.fulfill({
        status: 500,
        headers: CORS,
        json: { code: 'XX000', message: 'e2e: server error', details: null, hint: null },
      });
    }
    if (m === 'missing') {
      return route.fulfill({
        status: 404,
        headers: CORS,
        json: {
          code: 'PGRST202',
          message: 'Could not find the function metrics.today_checks(p_business_id) in the schema cache',
          details: 'Searched for the function metrics.today_checks with parameter p_business_id',
          hint: null,
        },
      });
    }
    const headerAsOf = typeof ctl.header === 'object' ? ctl.header.asOf : null;
    return route.fulfill({
      status: 200,
      headers: CORS,
      json: [
        {
          business_id: m.businessId ?? NEXA_ID,
          checks_status: m.status,
          reason: m.reason === undefined ? (m.status === 'passed' ? null : 'not_built') : m.reason,
          areas_checking: m.areas === undefined ? (m.status === 'partial' ? ['stock'] : []) : m.areas,
          as_of: m.asOf === undefined ? headerAsOf : m.asOf,
        },
      ],
    });
  });
  return ctl;
}

/** The freshness line (its accessible name starts with "Data status: "). */
export const line = (page: Page): Locator => page.getByLabel(/^Data status: /);

export async function openToday(page: Page) {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
}

/** The visible words of the line (icon excluded), whitespace kept as rendered (NBSP stays). */
export async function visibleWords(page: Page): Promise<string> {
  return line(page).evaluate((el) =>
    Array.from(el.querySelectorAll('*'))
      .filter((n) => n.getAttribute('aria-hidden') !== 'true' && !n.closest('[aria-hidden="true"]'))
      .filter((n) => Array.from(n.childNodes).some((c) => c.nodeType === Node.TEXT_NODE))
      .map((n) => n.textContent ?? '')
      .join(''),
  );
}

export async function iconGlyph(page: Page): Promise<string> {
  return line(page).evaluate((el) => el.querySelector('[aria-hidden="true"]')?.textContent?.trim() ?? '');
}

/** Expects the line's accessible name, visible words (exact, NBSP before AM/PM) and icon. */
export async function expectLine(page: Page, words: string, spoken: string, icon: string) {
  await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${spoken}`);
  expect(await visibleWords(page)).toBe(words);
  expect(await iconGlyph(page)).toBe(icon);
}

/**
 * Starts recording every new non-empty text of any live region (`aria-live`) as
 * "<politeness>|<text>". Call after the first render; read with `announced`.
 */
export async function recordAnnouncements(page: Page) {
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
}

export const announced = (page: Page) =>
  page.evaluate(() => (window as unknown as { __announced: string[] }).__announced.slice());

/** Live-region texts that currently carry "Data status" words. */
export const liveDataStatus = (page: Page) =>
  page.evaluate(() =>
    Array.from(document.querySelectorAll('[aria-live]'))
      .map((el) => el.textContent ?? '')
      .filter((t) => /Data status/.test(t)),
  );
