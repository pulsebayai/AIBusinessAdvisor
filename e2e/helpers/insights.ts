import type { Page } from '@playwright/test';

import { AS_OF } from './health';
import { routeActions, type ActionRoutes, type Row } from './actions';

/**
 * 06c PR-G: `insights` fulfilled by page.route, beside the action cards (helpers/actions.ts), Today's two calls and
 * the health section's two (helpers/health.ts), so the specs run the same locally and on hosted dev and write nothing.
 * Rows are the shape of 06c's `metrics.insights` (supabase/migrations/20261226000601_insight_rules.sql) for made-up
 * items of the synthetic sample company; `figures.shown` holds the rounded numbers the text prints (worked by hand,
 * spec-insights.md cases S5, B2, E4, U1, M2). The rules have their own pgTAP tests (12_insights_test.sql).
 * Clock: 18:30 IST Thu 24 Dec 2026 (helpers/health.ts NOW).
 */
export const INSIGHTS_RPC = '**/rest/v1/rpc/insights';
const CORS = { 'access-control-allow-origin': '*' };

const f = (value: number, cmp: number | null = null, basis = cmp === null ? 'none' : 'prev_3m') => ({ value, cmp, basis, version: 1 });
const RANK: Record<string, number> = {
  supplier_share: 1, customer_share: 2, buying_ahead: 3, expenses_up: 4, unsold_stock: 5,
  sales_up: 6, margin_up: 7, collections_faster: 8, stock_faster: 9,
};

/** One `metrics.insights` row; `shows` with the given figures. */
export const insight = (code: string, figures: Row | null, over: Row = {}): Row => ({
  rank: RANK[code] ?? 10, code, kind: (RANK[code] ?? 10) <= 5 ? 'watch' : 'good', state: 'shows', hidden_reason: null, figures,
  method_version: 1, provisional: true, as_of_date: '2026-12-24', source_as_of: AS_OF, ...over,
});
/** An item that cannot be judged now (`unknown`, no figures). */
export const hiddenInsight = (code: string, reason: string, over: Row = {}): Row =>
  insight(code, null, { state: 'unknown', hidden_reason: reason, ...over });

export const SUPPLIER_SHARE = insight('supplier_share', {
  top_supplier_share_pct: f(72.9512, 58.04), shown: { share_pct: 73.0, cmp_pct: 58.0, change_points: 14.9 },
});
export const BUYING_AHEAD = insight('buying_ahead', {
  net_purchases_90d: f(1161000, 1000000), net_sales_90d: f(1060000, 1000000), stock_days: f(62.5, 50),
  shown: { purchases_change_pct: 16.1, sales_change_pct: 6.0, stock_days_change_pct: 25.0 }, health_method: 1,
});
export const EXPENSES_UP = insight('expenses_up', { expenses_mtd: f(125000, 100000, 'last_year'), shown: { change_pct: 25.0 } });
export const UNSOLD_STOCK = insight('unsold_stock', { stock_unsold_90d: f(330000), shown: {}, health_method: 1 });
export const SALES_UP = insight('sales_up', { net_sales_90d: f(1120000, 1000000, 'last_year'), shown: { change_pct: 12.0 } });
export const MARGIN_UP = insight('margin_up', {
  gross_margin_pct_90d: f(20.8, 20), shown: { margin_pct: 20.8, change_points: 0.8 }, health_method: 1,
});

/** The sentences of the items above (texts settled in plan-06c, "PR-G texts settled"; exact rupees). */
export const SENTENCE = {
  supplier: '73% of your purchases over 90 days came from one supplier, up from 58%.',
  buying:
    'Purchases over 90 days are up 16.1% on your average over the last 3 months, sales 6%. Your stock now lasts 25% longer. Check whether you are buying ahead of sales.',
  expenses: 'Running costs this month so far are ₹1,25,000, 25% more than the same time last year.',
  unsold: '₹3,30,000 of stock, at cost, has had no sale in 90 days.',
  sales: 'Sales over 90 days are up 12% on the same time last year.',
  margin: 'Gross margin is 20.8%, up 0.8 points on your average over the last 3 months.',
};

export type InsightRoutes = { rows: Row[] | 'server-error'; bodies: unknown[]; actions: ActionRoutes };

/**
 * Fixes the clock, answers Today (role `role`), the health section, the action calls (`cards`) and `insights`
 * (`rows`); change `ctl.rows` or `ctl.actions.rows` between steps.
 */
export async function routeInsights(
  page: Page,
  rows: InsightRoutes['rows'],
  cards: ActionRoutes['rows'] = [],
  role = 'owner',
): Promise<InsightRoutes> {
  const actions = await routeActions(page, cards, role);
  const ctl: InsightRoutes = { rows, bodies: [], actions };
  await page.route(INSIGHTS_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.bodies.push(route.request().postDataJSON());
    return ctl.rows === 'server-error'
      ? route.fulfill({ status: 500, headers: CORS, json: { code: 'XX000', message: 'e2e: server error', details: null, hint: null } })
      : route.fulfill({ status: 200, headers: CORS, json: ctl.rows });
  });
  return ctl;
}
