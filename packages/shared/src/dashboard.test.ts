/**
 * 07 step 2 — the classic dashboard's logic (AC-3, 5, 9, 10): rows of `metrics.classic_dashboard` → what the screen
 * shows. A value the screen cannot trust is hidden with words, never shown as 0.
 */
import {
  DASHBOARD_CODES,
  comparisonText,
  formatFigureDate,
  reasonText,
  toDashboard,
  type DashboardRow,
} from './dashboard';

const UNKNOWN = 'Not available right now';
const D = '2026-12-24';

const fig = (item: string, over: Partial<DashboardRow> = {}): DashboardRow => ({
  part: 'figure',
  item,
  status: 'ok',
  reason: null,
  value: 100,
  comparison_value: 80,
  comparison_basis: 'prev_3m',
  as_of_date: D,
  source_as_of: '2026-12-24T12:00:00+00:00',
  ...over,
});
const hidden = (item: string, status: string, reason: string | null = null) =>
  fig(item, {
    status,
    reason,
    value: null,
    comparison_value: null,
    comparison_basis: null,
    as_of_date: null,
    source_as_of: null,
  });
const month = (item: string, value: number | null) =>
  fig(item, { part: 'month', value, comparison_value: null, comparison_basis: null });
const age = (item: string, value: number | null) =>
  fig(item, { part: 'ageing', value, comparison_value: null, comparison_basis: null });
const all = () => DASHBOARD_CODES.map((c) => fig(c));
const replace = (code: string, row: DashboardRow) => all().map((r) => (r.item === code ? row : r));

describe('toDashboard', () => {
  it('knows the 13 figures', () => {
    expect([...DASHBOARD_CODES].sort()).toEqual([
      'cash_bank_balance',
      'gross_margin_pct_mtd',
      'gross_profit_mtd',
      'money_in_mtd',
      'money_out_mtd',
      'net_purchases_mtd',
      'net_sales_mtd',
      'payables',
      'payables_due_7d',
      'payables_no_due_date',
      'payables_overdue',
      'receivables',
      'receivables_ageing',
    ]);
  });

  it('gives null without rows (not a member)', () => {
    expect(toDashboard([])).toBeNull();
  });

  it('passes values and comparisons through and takes the date from the figures', () => {
    const d = toDashboard(all())!;
    expect(d.asOfDate).toBe(D);
    expect(d.hiddenReason).toBeNull();
    expect(d.figures.net_sales_mtd).toEqual({
      status: 'ok',
      value: 100,
      comparison: { value: 80, basis: 'prev_3m' },
    });
  });

  it('gives no comparison for basis none', () => {
    const d = toDashboard(
      replace('payables', fig('payables', { comparison_value: null, comparison_basis: 'none' })),
    )!;
    expect(d.figures.payables).toEqual({ status: 'ok', value: 100, comparison: null });
  });

  it('hides one figure with its reason and leaves the others', () => {
    const d = toDashboard(replace('net_sales_mtd', hidden('net_sales_mtd', 'being_checked', 'check_failed')))!;
    expect(d.figures.net_sales_mtd).toEqual({ status: 'hidden', text: 'Being checked against Tally' });
    expect(d.figures.payables.status).toBe('ok');
    expect(d.hiddenReason).toBeNull();
    expect(d.asOfDate).toBe(D);
  });

  it('hides a missing, repeated or value-less figure, never 0', () => {
    const missing = toDashboard(all().filter((r) => r.item !== 'payables'))!;
    expect(missing.figures.payables).toEqual({ status: 'hidden', text: UNKNOWN });
    const twice = toDashboard([...all(), fig('payables', { value: 5 })])!;
    expect(twice.figures.payables).toEqual({ status: 'hidden', text: UNKNOWN });
    const noValue = toDashboard(replace('payables', fig('payables', { value: null })))!;
    expect(noValue.figures.payables).toEqual({ status: 'hidden', text: UNKNOWN });
    const text = toDashboard(replace('payables', fig('payables', { value: 'x' as unknown as number })))!;
    expect(text.figures.payables).toEqual({ status: 'hidden', text: UNKNOWN });
  });

  it('gives one reason when every figure is hidden for the same one (D4)', () => {
    const old = toDashboard(DASHBOARD_CODES.map((c) => hidden(c, 'being_checked', 'too_old')))!;
    expect(old.hiddenReason).toBe('Waiting for Tally to sync again');
    expect(old.asOfDate).toBeNull();
    const mixed = toDashboard(
      DASHBOARD_CODES.map((c, i) => (i ? hidden(c, 'being_checked', 'too_old') : hidden(c, 'pending'))),
    )!;
    expect(mixed.hiddenReason).toBeNull();
  });

  it('orders months oldest first and marks only the as-of month as so far (AC-5)', () => {
    const d = toDashboard([...all(), month('2026-12', 42), month('2026-10', 49), month('2026-11', -3)])!;
    expect(d.months).toEqual([
      { month: '2026-10', label: 'Oct', value: 49, soFar: false },
      { month: '2026-11', label: 'Nov', value: -3, soFar: false },
      { month: '2026-12', label: 'Dec', value: 42, soFar: true },
    ]);
  });

  it('drops a month without a value, and all months while sales are hidden', () => {
    expect(toDashboard([...all(), month('2026-11', null)])!.months).toEqual([]);
    const rows = replace('net_sales_mtd', hidden('net_sales_mtd', 'pending'));
    expect(toDashboard([...rows, month('2026-11', 5)])!.months).toEqual([]);
  });

  it('drops a repeated month, a month after the Tally date and any month before the last six', () => {
    const rows = [month('2026-10', 1), month('2026-10', 2), month('2027-01', 3), month('2026-06', 4), month('2026-07', 5)];
    expect(toDashboard([...all(), ...rows])!.months.map((m) => m.month)).toEqual(['2026-07']);
  });

  it('gives the ageing groups in order, only when all six are there and ageing is shown', () => {
    const six = ['no_due_date', 'd90_plus', 'not_due', 'd1_30', 'd61_90', 'd31_60'];
    const rows = six.map((b, i) => age(b, i));
    const shown = replace('receivables_ageing', fig('receivables_ageing', { value: 15 }));
    expect(toDashboard([...shown, ...rows])!.ageing.map((g) => [g.group, g.value])).toEqual([
      ['not_due', 2],
      ['d1_30', 3],
      ['d31_60', 5],
      ['d61_90', 4],
      ['d90_plus', 1],
      ['no_due_date', 0],
    ]);
    expect(toDashboard([...shown, ...rows.slice(1)])!.ageing).toEqual([]);
    // Groups that do not add up to the total (beyond rounding to paise) are not shown.
    const total = (value: number) => replace('receivables_ageing', fig('receivables_ageing', { value }));
    expect(toDashboard([...total(15.03), ...rows])!.ageing).toHaveLength(6);
    expect(toDashboard([...total(15.1), ...rows])!.ageing).toEqual([]);
    const off = replace('receivables_ageing', hidden('receivables_ageing', 'off', 'G1_too_few_due_dates'));
    expect(toDashboard([...off, ...rows])!.ageing).toEqual([]);
  });
});

describe('comparisonText (AC-9)', () => {
  const last3 = 'the average of the last 3 months at this point';
  it.each([
    [4238008.32, 3738075.97, 'prev_3m', 'inr', `Up 13% on ${last3}`],
    [96, 100, 'last_year', 'inr', 'Down 4% on the same date last year'],
    [100.4, 100, 'last_year', 'inr', 'No change on the same date last year'],
    [99.6, 100, 'prev_3m', 'inr', `No change on ${last3}`],
    [1099, 100, 'prev_3m', 'inr', `Up 999% on ${last3}`],
    [1100, 100, 'prev_3m', 'inr', 'Average of the last 3 months at this point: ₹100'],
    [100, 0, 'prev_3m', 'inr', 'Average of the last 3 months at this point: ₹0'],
    [100, -50, 'last_year', 'inr', 'Same date last year: −₹50'],
    [-100, 100, 'last_year', 'inr', 'Down 200% on the same date last year'],
    [9.0156, 9.4496, 'prev_3m', 'percent', `Down 0.4 points on ${last3}`],
    [9.5, 9.4, 'last_year', 'percent', 'Up 0.1 points on the same date last year'],
    [9.42, 9.4, 'last_year', 'percent', 'No change on the same date last year'],
    [1, -2, 'last_year', 'percent', 'Up 3.0 points on the same date last year'],
  ] as const)('%p against %p (%s, %s)', (value, previous, basis, unit, text) => {
    expect(comparisonText(value, { value: previous, basis }, unit)).toBe(text);
  });

  it('says so when there is none', () => {
    expect(comparisonText(5, null, 'inr')).toBe('No comparison yet');
  });
});

describe('reasonText (AC-10)', () => {
  it.each([
    ['not_certified', null, "Waiting for our accountant's sign-off"],
    ['being_checked', 'too_old', 'Waiting for Tally to sync again'],
    ['being_checked', 'check_failed', 'Being checked against Tally'],
    ['no_data', 'no_consent', "We don't have permission to read your Tally data"],
    ['no_data', 'not_linked', 'No Tally data yet'],
    ['pending', null, 'Updating. Usually ready in a minute'],
    ['no_value', null, 'Not enough data yet'],
    ['off', 'G1_no_credit_sales', 'No credit sales in the last 6 months'],
    ['off', 'G1_untracked_customers', 'Too many customers are not tracked bill by bill'],
    ['off', 'G1_too_few_due_dates', 'Too few customer bills have a due date'],
    ['off', 'supplier_due_dates', 'Too many supplier bills have no due date'],
    ['off', 'untracked_suppliers', 'Supplier bills are not complete enough to split'],
    ['off', 'supplier_bills_unknown', 'Supplier bills are not complete enough to split'],
    ['off', 'G3_no_stock_items', 'No stock items in Tally'],
    ['off', 'G4_no_stock_items', 'No stock items in Tally'],
    ['off', 'G4_no_recent_sales', 'No sales in the last 90 days'],
    ['off', 'G4_cost_coverage_low', 'Too few items have a known cost'],
    ['off', 'G3_negative_stock', 'A data check did not pass'],
    ['off', 'something_new', UNKNOWN],
    ['off', null, UNKNOWN],
    ['new_status', null, UNKNOWN],
    ['constructor', 'toString', UNKNOWN],
  ])('%s · %s', (status, reason, text) => {
    expect(reasonText(status, reason)).toBe(text);
  });
});

describe('formatFigureDate', () => {
  it('gives the day and the month name without a time zone', () => {
    expect(formatFigureDate('2026-12-24')).toEqual({ day: '24 Dec 2026', month: 'December' });
    expect(formatFigureDate('2027-01-01')).toEqual({ day: '1 Jan 2027', month: 'January' });
  });
  it.each(['', '2026-13-01', '24-12-2026'])('gives null for %p', (value) => {
    expect(formatFigureDate(value)).toBeNull();
  });
});
