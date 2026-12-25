/**
 * The classic dashboard's logic (07): rows of `metrics.classic_dashboard` → what the screen shows. The database decides
 * whether a figure may be shown; anything unexpected here is hidden with words, never shown as 0.
 */
import { formatRupees } from './formatRupees';

export const DASHBOARD_CODES = [
  'net_sales_mtd',
  'net_purchases_mtd',
  'gross_profit_mtd',
  'gross_margin_pct_mtd',
  'money_in_mtd',
  'money_out_mtd',
  'cash_bank_balance',
  'receivables',
  'payables',
  'receivables_ageing',
  'payables_overdue',
  'payables_due_7d',
  'payables_no_due_date',
] as const;
export type DashboardCode = (typeof DASHBOARD_CODES)[number];

export const AGEING_GROUPS = [
  'not_due',
  'd1_30',
  'd31_60',
  'd61_90',
  'd90_plus',
  'no_due_date',
] as const;
export type AgeingGroup = (typeof AGEING_GROUPS)[number];

/** One row of `metrics.classic_dashboard()`. Columns the type generator cannot know to be nullable are marked here. */
export type DashboardRow = {
  part: string;
  item: string;
  status: string;
  reason: string | null;
  value: number | null;
  comparison_value: number | null;
  comparison_basis: string | null;
  as_of_date: string | null;
  source_as_of: string | null;
};

export type ComparisonBasis = 'last_year' | 'prev_3m';
export type Comparison = { value: number; basis: ComparisonBasis };
export type Figure =
  | { status: 'ok'; value: number; comparison: Comparison | null }
  | { status: 'hidden'; text: string };

export type Dashboard = {
  /** The Tally date of the figures, YYYY-MM-DD; null when none is shown. */
  asOfDate: string | null;
  figures: Record<DashboardCode, Figure>;
  /** Oldest first. `soFar` marks the month of the Tally date. */
  months: { month: string; label: string; value: number; soFar: boolean }[];
  ageing: { group: AgeingGroup; value: number }[];
  /** Set when every figure is hidden for the same reason. */
  hiddenReason: string | null;
};

const UNKNOWN = 'Not available right now';
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const OFF_REASONS = new Map([
  ['G1_no_credit_sales', 'No credit sales in the last 6 months'],
  ['G1_untracked_customers', 'Too many customers are not tracked bill by bill'],
  ['G1_too_few_due_dates', 'Too few customer bills have a due date'],
  ['G3_no_stock_items', 'No stock items in Tally'],
  ['G4_no_stock_items', 'No stock items in Tally'],
  ['G4_no_recent_sales', 'No sales in the last 90 days'],
  ['G4_cost_coverage_low', 'Too few items have a known cost'],
  ['supplier_due_dates', 'Too many supplier bills have no due date'],
  ['untracked_suppliers', 'Supplier bills are not complete enough to split'],
  ['supplier_bills_unknown', 'Supplier bills are not complete enough to split'],
]);

/** Why a figure is hidden, in the owner's words. */
export function reasonText(status: string, reason: string | null): string {
  switch (status) {
    case 'not_certified':
      return "Waiting for our accountant's sign-off";
    case 'being_checked':
      return reason === 'too_old' ? 'Waiting for Tally to sync again' : 'Being checked against Tally';
    case 'no_data':
      return reason === 'no_consent'
        ? "We don't have permission to read your Tally data"
        : 'No Tally data yet';
    case 'pending':
      return 'Updating. Usually ready in a minute';
    case 'no_value':
      return 'Not enough data yet';
    case 'off':
      return (
        OFF_REASONS.get(reason ?? '') ??
        (/^G[134]_/.test(reason ?? '') ? 'A data check did not pass' : UNKNOWN)
      );
    default:
      return UNKNOWN;
  }
}

const isNumber = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);

function toFigure(rows: DashboardRow[]): Figure {
  if (rows.length !== 1) return { status: 'hidden', text: UNKNOWN };
  const [row] = rows;
  if (row.status !== 'ok') return { status: 'hidden', text: reasonText(row.status, row.reason) };
  if (!isNumber(row.value)) return { status: 'hidden', text: UNKNOWN };
  const basis = row.comparison_basis;
  const comparison =
    isNumber(row.comparison_value) && (basis === 'last_year' || basis === 'prev_3m')
      ? { value: row.comparison_value, basis: basis as ComparisonBasis }
      : null;
  return { status: 'ok', value: row.value, comparison };
}

/** Six groups and their total are each rounded to paise, so they may differ by a few paise. */
const ROUNDING = 0.05;

const monthNumber = (month: string) => Number(month.slice(0, 4)) * 12 + Number(month.slice(5));

/** The last six months up to the Tally date's, oldest first. A month given twice is dropped. */
function toMonths(rows: DashboardRow[], lastMonth: string): Dashboard['months'] {
  const given = rows.filter((r) => r.part === 'month');
  return given
    .flatMap(({ item, value }) => {
      const label = MONTHS[Number(/^\d{4}-(\d{2})$/.exec(item)?.[1]) - 1];
      const age = monthNumber(lastMonth) - monthNumber(item);
      const isOnly = given.filter((r) => r.item === item).length === 1;
      if (!label || !isNumber(value) || !isOnly || age < 0 || age > 5) return [];
      return [{ month: item, label, value, soFar: age === 0 }];
    })
    .sort((a, b) => a.month.localeCompare(b.month));
}

/** Null without rows: the caller is not an owner or accountant of the business. */
export function toDashboard(rows: DashboardRow[]): Dashboard | null {
  if (rows.length === 0) return null;
  const figureRows = rows.filter((r) => r.part === 'figure');
  const figures = Object.fromEntries(
    DASHBOARD_CODES.map((code) => [code, toFigure(figureRows.filter((r) => r.item === code))]),
  ) as Record<DashboardCode, Figure>;
  const asOfDate =
    figureRows.find((r) => r.status === 'ok' && r.as_of_date !== null)?.as_of_date ?? null;

  const lastMonth = figures.net_sales_mtd.status === 'ok' ? asOfDate?.slice(0, 7) : undefined;
  const months = lastMonth === undefined ? [] : toMonths(rows, lastMonth);

  // All six groups or none: a table with a group missing would not add up to its total.
  const groups = AGEING_GROUPS.flatMap((group) => {
    const found = rows.filter((r) => r.part === 'ageing' && r.item === group);
    return found.length === 1 && isNumber(found[0].value) ? [{ group, value: found[0].value }] : [];
  });
  const total = figures.receivables_ageing;
  const addsUp =
    total.status === 'ok' &&
    groups.length === AGEING_GROUPS.length &&
    Math.abs(groups.reduce((sum, g) => sum + g.value, 0) - total.value) < ROUNDING;
  const ageing = addsUp ? groups : [];

  const texts = new Set(DASHBOARD_CODES.map((c) => (figures[c].status === 'hidden' ? figures[c].text : null)));
  const [only] = texts;
  return { asOfDate, figures, months, ageing, hiddenReason: texts.size === 1 ? only : null };
}

const BASIS: Record<ComparisonBasis, { on: string; amount: string }> = {
  last_year: { on: 'same date last year', amount: 'Same date last year' },
  prev_3m: { on: '3-month average', amount: '3-month average' },
};

/** The change in words. A percentage only where it means something; otherwise the earlier amount. */
export function comparisonText(
  value: number,
  comparison: Comparison | null,
  unit: 'inr' | 'percent',
): string {
  if (!comparison) return 'No comparison yet';
  const { on, amount } = BASIS[comparison.basis];
  const change = value - comparison.value;
  let size: string;
  if (unit === 'percent') {
    size = Math.abs(change).toFixed(1);
    if (size === '0.0') return `No change vs ${on}`;
    size += ' points';
  } else {
    const percent = comparison.value > 0 ? Math.round((Math.abs(change) / comparison.value) * 100) : Infinity;
    if (percent > 999) return `${amount}: ${formatRupees(comparison.value).short}`;
    if (percent === 0) return `No change vs ${on}`;
    size = `${percent}%`;
  }
  return `${change > 0 ? 'Up' : 'Down'} ${size} vs ${on}`;
}

const MONTH_NAMES = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

/** A calendar date (YYYY-MM-DD) in words; it has no time zone, so it is never parsed as an instant. */
export function formatFigureDate(date: string): { day: string; month: string } | null {
  const [, year, month, day] = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date) ?? [];
  const index = Number(month) - 1;
  if (!MONTH_NAMES[index]) return null;
  return { day: `${Number(day)} ${MONTHS[index]} ${year}`, month: MONTH_NAMES[index] };
}
