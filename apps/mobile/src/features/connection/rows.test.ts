/**
 * 04b step 7, "Your figures" (AC-7, AC-11). connectionRows({ metrics, gates, checks }) → { rows, duplicates }.
 * Row states come from business_metrics; when a figure waits for certification its data problems are hidden behind
 * `not_certified`, so today_checks and the gates decide between "waiting", "checking" and "off".
 */
import { connectionRows, type ConnectionInput } from './rows';

type Metric = ConnectionInput['metrics'][number];
type Gate = ConnectionInput['gates'][number];

const CODES: Record<string, string[]> = {
  sales_purchases: ['net_sales_mtd', 'net_sales_90d', 'net_purchases_mtd', 'net_purchases_90d', 'top3_customer_share_pct', 'top_supplier_share_pct'],
  cash_bank: ['money_in_mtd', 'money_in_30d', 'money_out_mtd', 'money_out_30d', 'cash_bank_balance'],
  money_owed: ['receivables', 'customer_advances', 'payables', 'supplier_advances', 'debtor_days'],
  overdue: ['overdue_receivables', 'receivables_ageing', 'payables_overdue', 'payables_due_7d', 'payables_no_due_date', 'payables_unmatched', 'days_to_pay'],
  stock: ['stock_value', 'stock_days', 'stock_over_90d', 'stock_unsold_90d'],
  profit: ['cogs_90d', 'cogs_mtd', 'gross_profit_90d', 'gross_profit_mtd', 'gross_margin_pct_90d', 'gross_margin_pct_mtd'],
  expenses: ['expenses_mtd'],
};
const ALL = Object.values(CODES).flat();
const PASS: Gate[] = ['G1', 'G2', 'G3', 'G4'].map((gate) => ({ gate, state: 'pass', reason: 'ok', measures: {} }));
const metrics = (change: Record<string, Partial<Metric>> = {}, status = 'ok'): Metric[] =>
  [...ALL, 'possible_duplicates'].map((code) => ({ code, status, reason: null, value: 0, ...change[code] }));
const input = (over: Partial<ConnectionInput> = {}): ConnectionInput => ({
  metrics: metrics(),
  gates: PASS,
  checks: { status: 'passed', reason: null, areas: [], asOf: null },
  ...over,
});
const states = (i: ConnectionInput) => Object.fromEntries(connectionRows(i).rows.map((r) => [r.key, r.state]));
const row = (i: ConnectionInput, key: string) => connectionRows(i).rows.find((r) => r.key === key)!;
const all = (status: string, codes: string[], reason: string | null = null) =>
  Object.fromEntries(codes.map((c) => [c, { status, reason, value: null }]));

describe('connectionRows', () => {
  it('seven rows in a fixed order, all on', () => {
    expect(connectionRows(input()).rows.map((r) => [r.key, r.title, r.state, r.icon, r.word])).toEqual([
      ['sales_purchases', 'Sales and purchases', 'on', '✓', 'On'],
      ['cash_bank', 'Cash and bank', 'on', '✓', 'On'],
      ['money_owed', 'Money owed', 'on', '✓', 'On'],
      ['overdue', 'Overdue money', 'on', '✓', 'On'],
      ['stock', 'Stock', 'on', '✓', 'On'],
      ['profit', 'Profit', 'on', '✓', 'On'],
      ['expenses', 'Expenses', 'on', '✓', 'On'],
    ]);
  });

  it.each([
    ['no_value counts as on', all('no_value', CODES.stock), 'on'],
    ['all no_data', all('no_data', CODES.stock, 'not_yet_pulled'), 'none'],
    ['any pending wins over partly', all('pending', ['stock_value']), 'updating'],
    ['some on, some off', all('off', ['stock_days'], 'G4_cost_coverage_low'), 'partly'],
    ['being checked', all('being_checked', CODES.stock, 'check_failed'), 'checking'],
    ['being checked with some off', { ...all('off', CODES.stock, 'G3_negative_stock'), ...all('being_checked', ['stock_value'], 'check_failed') }, 'checking'],
    ['all off', all('off', CODES.stock, 'G3_negative_stock'), 'off'],
    ['an unknown status is never on', all('surprise', CODES.stock), 'checking'],
  ])('%s', (_name, change, want) => {
    const got = states(input({ metrics: metrics(change) }));
    expect(got.stock).toBe(want);
    expect(got.cash_bank).toBe('on');
  });

  it('a row without its metrics is being checked, never on', () => {
    expect(states(input({ metrics: [] })).expenses).toBe('checking');
    expect(states(input({ metrics: metrics().filter((m) => m.code !== 'cash_bank_balance') })).cash_bank).toBe('partly');
  });

  it('a check that does not apply says why, in one plain line', () => {
    const noStock = input({
      metrics: metrics({ ...all('off', CODES.stock, 'G3_no_stock_items'), ...all('off', CODES.overdue, 'G1_no_credit_sales'), ...all('off', CODES.profit, 'G4_no_recent_sales') }),
    });
    expect(row(noStock, 'stock').line).toBe('Tally has no stock items for this business.');
    expect(row(noStock, 'overdue').line).toBe('No bill-by-bill credit sales in the last 6 months, so there is nothing overdue to show.');
    expect(row(noStock, 'profit').line).toBe('No sales in the last 90 days.');
  });

  describe('waiting for certification (AC-11)', () => {
    const waiting = metrics({}, 'not_certified');
    it('data passes: every row waits for the sign-off, none is on', () => {
      const i = input({ metrics: waiting });
      expect(new Set(Object.values(states(i)))).toEqual(new Set(['waiting']));
      expect(row(i, 'stock').word).toBe('Waiting for sign-off');
      expect(row(i, 'stock').line).toBe('Your data passes. Our accountant still has to sign off these figures.');
    });
    it('an area being checked or a failed gate shows through', () => {
      const i = input({
        metrics: waiting,
        checks: { status: 'partial', reason: 'check_failed', areas: ['stock'], asOf: null },
        gates: PASS.map((g) => (g.gate === 'G1' ? { ...g, state: 'fail', reason: 'too_few_due_dates' } : g)),
      });
      expect(states(i)).toEqual({
        sales_purchases: 'waiting', cash_bank: 'waiting', money_owed: 'waiting', overdue: 'off',
        stock: 'checking', profit: 'checking', expenses: 'waiting',
      });
    });
    it.each([['too_old', 'checking'], ['replica_untrusted', 'checking'], ['not_yet_pulled', 'none'], ['no_tally_sync', 'none']])(
      'whole business hidden by %s → %s', (reason, want) => {
        const i = input({ metrics: waiting, gates: [], checks: { status: 'being_checked', reason, areas: [], asOf: null } });
        expect(new Set(Object.values(states(i)))).toEqual(new Set([want]));
      });
    it('no checks answer: never claims that the data passes', () => {
      expect(new Set(Object.values(states(input({ metrics: waiting, checks: null }))))).toEqual(new Set(['checking']));
    });
  });

  it('duplicates are a note, only when the figure is on and above 0', () => {
    expect(connectionRows(input()).duplicates).toBeNull();
    expect(connectionRows(input({ metrics: metrics({ possible_duplicates: { value: 1 } }) })).duplicates).toBe('1 group of entries looks like duplicates.');
    expect(connectionRows(input({ metrics: metrics({ possible_duplicates: { value: 2 } }) })).duplicates).toBe('2 groups of entries look like duplicates.');
    expect(connectionRows(input({ metrics: metrics({ possible_duplicates: { value: 2, status: 'pending' } }) })).duplicates).toBeNull();
  });
});
