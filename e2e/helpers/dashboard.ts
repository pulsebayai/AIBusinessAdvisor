import type { Page } from '@playwright/test';

import { routeToday } from './today-checks';

/** 07: `classic_dashboard` fulfilled by page.route, beside both Today calls (helpers/today-checks.ts). */
export const DASHBOARD_RPC = '**/rest/v1/rpc/classic_dashboard';
export const NOW = new Date('2026-12-24T13:00:00Z');
export const AS_OF = '2026-12-24T12:00:00Z';

type Row = Record<string, string | number | null>;

export const FIGURES: Record<string, [number, number]> = {
  net_sales_mtd: [4238008.32, 3738075.97],
  net_purchases_mtd: [3155450.69, 2717405.38],
  gross_profit_mtd: [382083.94, 353545.49],
  gross_margin_pct_mtd: [9.0156, 9.4496],
  money_in_mtd: [3574883.8, 3480933],
  money_out_mtd: [2633739.21, 3736897.52],
  cash_bank_balance: [4773349.71, 5309500.8],
  receivables: [11990427, 8794255.07],
  payables: [8756544.92, 6398790.02],
  receivables_ageing: [11806536, 8702408.07],
  payables_overdue: [4709245, 2626179.33],
  payables_due_7d: [790396, 1131355.33],
  payables_no_due_date: [0, 0],
};
const MONTHS: Record<string, number> = {
  '2026-07': 4159673.68, '2026-08': 4236854.8, '2026-09': 4260101.29,
  '2026-10': 4963665.8, '2026-11': 4341018.55, '2026-12': 4238008.32,
};
const AGES: Record<string, number> = {
  not_due: 7435853.2, d1_30: 1561284, d31_60: 1254895, d61_90: 693913.8, d90_plus: 860590, no_due_date: 0,
};

const row = (part: string, item: string, value: number, comparison: number | null = null): Row => ({
  part, item, status: 'ok', reason: null, value, comparison_value: comparison,
  comparison_basis: comparison === null ? null : 'prev_3m', as_of_date: '2026-12-24', source_as_of: AS_OF,
});

/** The made-up sample company's figures; `hidden` maps a code to its status and reason. */
export function dashboardRows(hidden: Record<string, [string, string | null]> = {}): Row[] {
  const figures = Object.entries(FIGURES).map(([code, [value, before]]) => {
    const h = hidden[code];
    if (!h) return row('figure', code, value, before);
    return { ...row('figure', code, 0), status: h[0], reason: h[1], value: null, as_of_date: null, source_as_of: null };
  });
  const months = hidden.net_sales_mtd ? [] : Object.entries(MONTHS).map(([m, v]) => row('month', m, v));
  const ages = hidden.receivables_ageing ? [] : Object.entries(AGES).map(([g, v]) => row('ageing', g, v));
  return [...figures, ...months, ...ages];
}

export async function routeDashboard(page: Page, rows: Row[] | 'server-error') {
  await page.clock.install({ time: NOW });
  await routeToday(page, { status: 'fresh', asOf: AS_OF }, { status: 'passed' });
  const ctl = { rows };
  await page.route(DASHBOARD_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const headers = { 'access-control-allow-origin': '*' };
    return ctl.rows === 'server-error'
      ? route.fulfill({ status: 500, headers, json: { message: 'e2e: server error' } })
      : route.fulfill({ status: 200, headers, json: ctl.rows });
  });
  return ctl;
}
