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

// ------------------------------------------------------------------------------------------------ 05b PR-C: vital page

/**
 * 05b PR-C: `health_detail`, `save_health_feedback` and `set_business_type` fulfilled by page.route, beside Today's
 * calls (routeHealth). Answers are the shape of design/m3-health_screens.sql's health_detail (20 keys, with
 * `certification`), built from RATED above, method 1's limits (packages/metrics/r1-health.yaml) and the 05a sector
 * ranges. The answer follows `ctl.businessType` and `ctl.answer`, which the two writes change when they succeed.
 */
export const DETAIL_RPC = '**/rest/v1/rpc/health_detail';
export const SAVE_RPC = '**/rest/v1/rpc/save_health_feedback';
export const TYPE_RPC = '**/rest/v1/rpc/set_business_type';

export const LIMITS = {
  cash_watch_ratio: 1.5, no_due_date_max_pct: 10, untracked_suppliers_max_pct: 10, margin_watch_points: 0.5,
  margin_act_points: 1.5, debtor_days_watch_pct: 15, debtor_days_act_pct: 30, overdue_watch_pct: 25, overdue_act_pct: 50,
  stock_days_watch_pct: 20, stock_days_act_pct: 40, unsold_watch_pct: 10, unsold_act_pct: 25,
};

const RANGES: Record<string, Record<string, Row>> = {
  distributor: {
    margin: { low: 3, high: 6, unit: 'percent', confidence: 'likely', source: 'Rashi Peripherals (Alphaspread); Flash Distribution (CRISIL)', source_period: 'FY2019, FY2024 to FY2026', basis_note: 'From much larger companies. Supplier schemes may be counted differently.' },
    collections: { low: 38, high: 53, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'Published as 45 to 63 days on sales without GST; converted to include 18% GST. IT distributors; mobile phone distributors collect faster.' },
    stock: { low: 22, high: 62, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'From much larger IT distributors. Mobile phone distributors hold less stock.' },
  },
  retailer: {
    margin: { low: 14, high: 17, unit: 'percent', confidence: 'likely', source: 'Electronics Mart India (Alphaspread); Aditya Vision (Quartr)', source_period: 'FY2025', basis_note: 'From large store chains. A single shop probably earns less.' },
    collections: { low: 0, high: 9, unit: 'days', confidence: 'likely', source: 'Electronics Mart India, Aditya Vision (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'Published as 0 to 11 days on sales without GST; converted to include 18% GST. From large store chains.' },
    stock: { low: 65, high: 135, unit: 'days', confidence: 'likely', source: 'Electronics Mart India, Aditya Vision (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'Wide spread between two store chains. Festival stocking raises it for 2 to 3 months.' },
  },
};

/** Month-end values of each vital's main figure, then today's (the figure in RATED). */
const HISTORY: Record<string, { date: string; value: number }[]> = {
  cash: [{ date: '2026-10-31', value: 4100000 }, { date: '2026-11-30', value: 4400000 }, { date: '2026-12-24', value: 4773349.71 }],
  margin: [{ date: '2026-10-31', value: 8.8 }, { date: '2026-11-30', value: 9.0 }, { date: '2026-12-24', value: 9.2 }],
  collections: [{ date: '2026-10-31', value: 52 }, { date: '2026-11-30', value: 58 }, { date: '2026-12-24', value: 65 }],
  stock: [{ date: '2026-10-31', value: 77 }, { date: '2026-11-30', value: 74 }, { date: '2026-12-24', value: 72 }],
};

export const RULE: Record<string, string> = {
  collections:
    'Act now when more than 50% of the money on open customer bills is overdue, or debtor days are up by more than 30%.',
};

export type VitalRoutes = {
  businessType: 'distributor' | 'retailer' | 'distributor_retailer';
  answer: 'right' | 'too_harsh' | 'too_soft' | null;
  mayChangeType: boolean;
  /** Replaces the built answer for a vital (a row, null = no access, or a server error). */
  detail: Record<string, Row | null | 'server-error'>;
  save: 'ok' | 'aib71' | 'server-error';
  type: 'ok' | 'server-error';
  detailBodies: unknown[];
  saveBodies: unknown[];
  typeBodies: unknown[];
};

/** health_detail's answer for `vital` (rated as in RATED), with the business type and stored answer given. */
export function vitalDetail(vital: string, businessType = 'distributor', answer: string | null = null, over: Row = {}): Row {
  return {
    ...RATED[vital],
    rule: RULE[vital] ?? `The ${vital} rule as the accountant reviews it.`,
    limits: LIMITS,
    max_points: 25,
    history: HISTORY[vital],
    range: vital === 'cash' ? null : (RANGES[businessType]?.[vital] ?? null),
    answer,
    business_type: businessType,
    may_change_type: true,
    ...over,
  };
}

/** A vital that is not rated, as health_detail gives it (reason only; no history, range or answer). */
export const notRatedDetail = (vital: string, status: string, reason: string | null): Row => ({
  ...vitalDetail(vital), ...notRated(vital, status, reason), history: [], range: null, answer: null,
});

/** Today (fresh, passed, rated health) plus the vital page's three calls; change `ctl` between steps. */
export async function routeVital(page: Page, over: Partial<VitalRoutes> = {}) {
  const today = await routeHealth(page, vitalRows());
  const ctl: VitalRoutes = {
    businessType: 'distributor', answer: null, mayChangeType: true, detail: {}, save: 'ok', type: 'ok',
    detailBodies: [], saveBodies: [], typeBodies: [], ...over,
  };
  const headers = { 'access-control-allow-origin': '*' };
  const serverError = { code: 'XX000', message: 'e2e: server error', details: null, hint: null };
  await page.route(DETAIL_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const body = route.request().postDataJSON() as { p_vital: string };
    ctl.detailBodies.push(body);
    const given = body.p_vital in ctl.detail
      ? ctl.detail[body.p_vital]
      : vitalDetail(body.p_vital, ctl.businessType, ctl.answer, { may_change_type: ctl.mayChangeType });
    if (given === 'server-error') return route.fulfill({ status: 500, headers, json: serverError });
    return route.fulfill({ status: 200, headers, json: given });
  });
  await page.route(SAVE_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const body = route.request().postDataJSON() as { p_answer: VitalRoutes['answer'] };
    ctl.saveBodies.push(body);
    if (ctl.save === 'aib71')
      return route.fulfill({ status: 400, headers, json: { code: 'AIB71', message: 'rating changed', details: null, hint: null } });
    if (ctl.save === 'server-error') return route.fulfill({ status: 500, headers, json: serverError });
    ctl.answer = body.p_answer;
    return route.fulfill({ status: 204, headers });
  });
  await page.route(TYPE_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const body = route.request().postDataJSON() as { p_type: VitalRoutes['businessType'] };
    ctl.typeBodies.push(body);
    if (ctl.type === 'server-error') return route.fulfill({ status: 500, headers, json: serverError });
    ctl.businessType = body.p_type;
    return route.fulfill({ status: 204, headers });
  });
  return { today, ctl };
}
