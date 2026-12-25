import type { Page } from '@playwright/test';

import { AS_OF, routeHealth, scoreRow, vitalRows } from './health';
import { HEADER_RPC, NEXA_ID } from './today-checks';
import { BUSINESS } from './users';

/**
 * 06b PR-C: `actions`, `action_why` and `tap_action` fulfilled by page.route, beside Today's two calls and the health
 * section's two (helpers/health.ts), so the specs run the same locally and on hosted dev and write nothing. Rows are
 * the shape of 06a's functions (supabase/migrations/20261226000301_action_rules.sql) for made-up cards of the
 * synthetic sample company; names end in "(test)". 06a's functions have their own pgTAP tests.
 * Clock: 18:30 IST Thu 24 Dec 2026 (helpers/health.ts NOW); this week is Mon 21 to Sat 26 Dec.
 */
export const ACTIONS_RPC = '**/rest/v1/rpc/actions';
export const WHY_RPC = '**/rest/v1/rpc/action_why';
export const TAP_RPC = '**/rest/v1/rpc/tap_action';
const CORS = { 'access-control-allow-origin': '*' };

export type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });

const row = (rule: string, over: Row = {}): Row => ({
  id: '00000000-0000-4000-8000-0000000000a0', rule, vital: null, state: 'open',
  figure_status: 'ok', hidden_reason: null, rating: 'act_now', amount: 0, amount_soon: null, kind: 'to_pay', confidence: 'high',
  due_on: '2026-12-24', overdue: false, first_on: '2026-12-24', cycle: 1, acted_at: null, acted_amount: null, dismiss_reason: null,
  returns_on: null, closed_on: null, close_reason: null, rank: 1, figures: {}, method_version: 1, as_of_date: '2026-12-24',
  source_as_of: AS_OF, ...over,
});

export const SUPPLIER = row('supplier_bills', {
  id: '00000000-0000-4000-8000-0000000000a1', vital: 'cash', amount: 4709245, amount_soon: 790396, rank: 1,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), payables_unmatched: f(630000), cash_bank_balance: f(4773349.71), net_sales_90d: f(14000000), rating_method: 1 },
});
export const COLLECT = row('overdue_collections', {
  id: '00000000-0000-4000-8000-0000000000a2', vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch',
  due_on: '2026-12-26', rank: 2,
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), debtor_days: f(65, 60, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
export const MARGIN = row('margin_fall', {
  id: '00000000-0000-4000-8000-0000000000a3', vital: 'margin', amount: 70000, kind: 'profit_month', confidence: 'medium',
  rating: 'watch', due_on: '2026-12-22', overdue: true, first_on: '2026-12-14', rank: 3,
  figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), net_sales_90d: f(14000000, 15000000, 'last_year'), rating_method: 1 },
});

export const hidden = (base: Row, reason: string): Row => ({
  ...base, figure_status: 'hidden', hidden_reason: reason, rating: null, amount: null, amount_soon: null, figures: null,
  as_of_date: null, source_as_of: null,
});
export const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', acted_at: '2026-12-24T12:30:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
export const dismissed = (base: Row, reason: string, returnsOn: string | null): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: returnsOn });
export const closed = (base: Row, how: string): Row => ({
  ...hidden(base, 'x'), hidden_reason: null, figure_status: 'none', state: 'closed', closed_on: '2026-12-23', close_reason: how, rank: 9,
});

/** `action_why` rows per card id (limit 2 plus the rest); made-up names only. */
export const WHY: Record<string, Row[]> = {
  [SUPPLIER.id as string]: [
    { subject_kind: 'party', subject_id: '00000000-0000-4000-8000-0000000000b1', name: 'Sharma Traders (test)', amount: 1820000, details: {} },
    { subject_kind: 'party', subject_id: '00000000-0000-4000-8000-0000000000b2', name: 'Gupta Distributors (test)', amount: 1710000, details: {} },
    { subject_kind: 'other', subject_id: null, name: null, amount: 1179245, details: { count: 9 } },
  ],
  [COLLECT.id as string]: [
    { subject_kind: 'party', subject_id: '00000000-0000-4000-8000-0000000000b3', name: 'Mehta Retail (test)', amount: 2050000, details: {} },
    { subject_kind: 'other', subject_id: null, name: null, amount: 2320000, details: { count: 6 } },
  ],
};

/** One answer of `tap_action`: the new state, or a Postgres error code. */
export type Tap = { state: string } | { code: string };

export type ActionRoutes = {
  /** The next `actions` answer. */
  rows: Row[] | 'server-error';
  /** Answers for the next taps, in order; when empty, `{ code: 'XX000' }`. `then` replaces `rows` when that tap is answered. */
  taps: (Tap & { then?: Row[] })[];
  /** JSON bodies sent, in order. */
  actionBodies: unknown[];
  whyBodies: unknown[];
  tapBodies: unknown[];
};

/**
 * Fixes the clock, answers Today (fresh, passed, role `role`), the health section (helpers/health.ts) and the three
 * action calls; change `ctl` between steps.
 */
export async function routeActions(page: Page, rows: ActionRoutes['rows'], role = 'owner'): Promise<ActionRoutes> {
  await routeHealth(page, vitalRows(), [scoreRow()]);
  if (role !== 'owner') {
    await page.route(HEADER_RPC, (route) =>
      route.request().method() !== 'POST'
        ? route.fallback()
        : route.fulfill({
            status: 200,
            headers: CORS,
            json: [{ business_id: NEXA_ID, business_name: BUSINESS.nexa, sector: 'electronics', role, as_of: AS_OF, freshness_status: 'fresh' }],
          }),
    );
  }
  const ctl: ActionRoutes = { rows, taps: [], actionBodies: [], whyBodies: [], tapBodies: [] };
  await page.route(ACTIONS_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.actionBodies.push(route.request().postDataJSON());
    return ctl.rows === 'server-error'
      ? route.fulfill({ status: 500, headers: CORS, json: { code: 'XX000', message: 'e2e: server error', details: null, hint: null } })
      : route.fulfill({ status: 200, headers: CORS, json: ctl.rows });
  });
  await page.route(WHY_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const body = route.request().postDataJSON() as { p_action_id: string };
    ctl.whyBodies.push(body);
    return route.fulfill({ status: 200, headers: CORS, json: WHY[body.p_action_id] ?? [] });
  });
  await page.route(TAP_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.tapBodies.push(route.request().postDataJSON());
    const next: Tap & { then?: Row[] } = ctl.taps.shift() ?? { code: 'XX000' };
    if (next.then) ctl.rows = next.then;
    if ('code' in next) {
      const status = next.code === '42501' ? 403 : next.code === '55P03' ? 409 : 400;
      return route.fulfill({ status, headers: CORS, json: { code: next.code, message: 'e2e: tap refused', details: null, hint: null } });
    }
    return route.fulfill({ status: 200, headers: CORS, json: next.state });
  });
  return ctl;
}

export { NEXA_ID };
