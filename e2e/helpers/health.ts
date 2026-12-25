import type { Page } from '@playwright/test';

import { NEXA_ID, routeToday } from './today-checks';

/**
 * 05b: `health_vitals` and `health_score` fulfilled by page.route, beside both Today calls (helpers/today-checks.ts),
 * as helpers/dashboard.ts does for the classic dashboard. Rows are the shape of 05a's functions
 * (supabase/migrations/20261225000600_health_rules.sql) for the made-up sample company. Points by hand:
 * cash Act now 5 + margin Healthy 25 + collections Watch 15 + stock Healthy 25 = 70 → "70 of 100", Fair, up 5 since 30 Nov.
 */
export const VITALS_RPC = '**/rest/v1/rpc/health_vitals';
export const SCORE_RPC = '**/rest/v1/rpc/health_score';
export const NOW = new Date('2026-12-24T13:00:00Z');
export const AS_OF = '2026-12-24T12:00:00Z';

type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const base = { status: 'rated', reason: null, method_version: 1, certification: 'provisional', as_of_date: '2026-12-24', source_as_of: AS_OF };

export const RATED: Record<string, Row> = {
  cash: {
    ...base, vital: 'cash', rating: 'act_now', points: 5, test: 'short_of_bills', comparison_basis: 'none',
    // due = 47,09,245 + 12,90,396 − 6,30,000 = 53,69,641 > cash → Act now
    figures: {
      cash_bank_balance: f(4773349.71), payables_overdue: f(4709245), payables_due_7d: f(1290396), payables_unmatched: f(630000),
      supplier_checks: { pct_untracked_suppliers: 0, pct_without_due_date: 0 },
    },
  },
  margin: {
    ...base, vital: 'margin', rating: 'healthy', points: 25, test: 'none', comparison_basis: 'last_year',
    figures: { gross_margin_pct_90d: f(9.2, 9.0, 'last_year') },
  },
  collections: {
    ...base, vital: 'collections', rating: 'watch', points: 15, test: 'overdue_share', comparison_basis: 'prev_3m',
    figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(3000000), receivables_ageing: f(10000000) },
  },
  stock: {
    ...base, vital: 'stock', rating: 'healthy', points: 25, test: 'none', comparison_basis: 'prev_3m',
    figures: { stock_days: f(72, 80, 'prev_3m'), stock_unsold_90d: f(500000), stock_value: f(10000000) },
  },
};

export const notRated = (vital: string, status: string, reason: string | null): Row => ({
  ...RATED[vital], status, reason, rating: null, points: null, test: null, comparison_basis: null, figures: {},
  as_of_date: null, source_as_of: null,
});

/** The four rows in the server's order; `change` replaces a vital's row. */
export const vitalRows = (change: Record<string, Row> = {}): Row[] =>
  ['cash', 'margin', 'collections', 'stock'].map((v) => change[v] ?? RATED[v]);

export const scoreRow = (over: Row = {}): Row => ({
  score: 70, band: 'fair', rated: 4, needed: 3, method_version: 1, previous_score: 65, previous_date: '2026-11-30', ...over,
});

export type HealthRoutes = {
  vitals: Row[] | 'server-error';
  score: Row[] | 'server-error';
  /** JSON bodies of the health POSTs, in order. */
  bodies: unknown[];
};

/** Fixes the clock, answers both Today calls (fresh, passed) and both health calls; change `ctl` between polls. */
export async function routeHealth(page: Page, vitals: HealthRoutes['vitals'], score: HealthRoutes['score'] = [scoreRow()]) {
  await page.clock.install({ time: NOW });
  await routeToday(page, { status: 'fresh', asOf: AS_OF }, { status: 'passed' });
  const ctl: HealthRoutes = { vitals, score, bodies: [] };
  const headers = { 'access-control-allow-origin': '*' };
  for (const [rpc, key] of [[VITALS_RPC, 'vitals'], [SCORE_RPC, 'score']] as const) {
    await page.route(rpc, (route) => {
      if (route.request().method() !== 'POST') return route.fallback();
      ctl.bodies.push(route.request().postDataJSON());
      const rows = ctl[key];
      return rows === 'server-error'
        ? route.fulfill({ status: 500, headers, json: { code: 'XX000', message: 'e2e: server error', details: null, hint: null } })
        : route.fulfill({ status: 200, headers, json: rows });
    });
  }
  return ctl;
}

export { NEXA_ID };
