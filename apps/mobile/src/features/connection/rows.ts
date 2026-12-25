import { copy } from '../../copy';

/** One row of `metrics.business_metrics`, as far as this screen needs it. */
export type ConnectionMetric = { code: string; status: string; reason: string | null; value: number | null };
/** One row of `metrics.data_checks`. */
export type ConnectionGate = { gate: string; state: string; reason: string; measures: Record<string, unknown> };
/** The answer of `metrics.today_checks`; null when it did not load. */
export type ConnectionChecks = { status: string; reason: string | null; areas: string[]; asOf: string | null };

export type ConnectionInput = {
  metrics: ConnectionMetric[];
  gates: ConnectionGate[];
  checks: ConnectionChecks | null;
};

export type RowKey = keyof typeof copy.connection.rows;
export type RowState = keyof typeof copy.connection.states;
export type ConnectionRow = {
  key: RowKey;
  title: string;
  state: RowState;
  icon: string;
  word: string;
  line: string;
};

type RowDefinition = { key: RowKey; metrics: string[]; areas: string[]; gates: string[] };

/** `areas` and `gates` = what the row's metrics need (r1-metrics.yaml; a test compares them). */
const ROWS: RowDefinition[] = [
  {
    key: 'sales_purchases',
    metrics: ['net_sales_mtd', 'net_sales_90d', 'net_purchases_mtd', 'net_purchases_90d', 'top3_customer_share_pct', 'top_supplier_share_pct'],
    areas: ['sales', 'purchases'],
    gates: [],
  },
  {
    key: 'cash_bank',
    metrics: ['money_in_mtd', 'money_in_30d', 'money_out_mtd', 'money_out_30d', 'cash_bank_balance'],
    areas: ['cash_bank'],
    gates: [],
  },
  {
    key: 'money_owed',
    metrics: ['receivables', 'customer_advances', 'payables', 'supplier_advances', 'debtor_days'],
    areas: ['sales', 'party_balances'],
    gates: [],
  },
  {
    key: 'overdue',
    metrics: ['overdue_receivables', 'receivables_ageing', 'payables_overdue', 'payables_due_7d', 'payables_no_due_date', 'payables_unmatched', 'days_to_pay'],
    areas: ['bills'],
    gates: ['G1'],
  },
  {
    key: 'stock',
    metrics: ['stock_value', 'stock_days', 'stock_over_90d', 'stock_unsold_90d'],
    areas: ['purchases', 'other', 'stock'],
    gates: ['G3', 'G4'],
  },
  {
    key: 'profit',
    metrics: ['cogs_90d', 'cogs_mtd', 'gross_profit_90d', 'gross_profit_mtd', 'gross_margin_pct_90d', 'gross_margin_pct_mtd'],
    areas: ['sales', 'purchases', 'other', 'stock'],
    gates: ['G3', 'G4'],
  },
  { key: 'expenses', metrics: ['expenses_mtd'], areas: ['other'], gates: [] },
];

export const ROW_OF_METRIC: Record<string, RowDefinition> = Object.fromEntries(
  ROWS.flatMap((row) => row.metrics.map((code) => [code, row])),
);

const DUPLICATES = 'possible_duplicates';
const STATUSES = ['ok', 'no_value', 'not_certified', 'being_checked', 'no_data', 'pending', 'off'];
const gatePasses = (g: ConnectionGate) => g.state === 'pass' || g.state === 'partial';

type Judged = { state: RowState; offReasons: string[] };

/**
 * `not_certified` hides what else is wrong with a figure, so the checks and gates are judged here:
 * the row says "waiting for sign-off" only when the data itself passes (AC-11).
 */
function judgeUncertified(row: RowDefinition, { checks, gates }: ConnectionInput): Judged {
  if (!checks) return { state: 'checking', offReasons: [] };
  if (checks.status === 'none') return { state: 'none', offReasons: [] };
  if (checks.status !== 'passed' && checks.status !== 'partial') {
    const noData = ['not_yet_pulled', 'not_yet_mapped', 'no_tally_sync'].includes(checks.reason ?? '');
    return { state: noData ? 'none' : 'checking', offReasons: [] };
  }
  if (row.areas.some((a) => checks.areas.includes(a))) return { state: 'checking', offReasons: [] };
  const needed = row.gates.map((name) => gates.find((g) => g.gate === name));
  if (needed.some((g) => !g)) return { state: 'updating', offReasons: [] };
  const failed = (needed as ConnectionGate[]).filter((g) => !gatePasses(g));
  if (failed.length > 0) return { state: 'off', offReasons: failed.map((g) => `${g.gate}_${g.reason}`) };
  return { state: 'waiting', offReasons: [] };
}

/** First match wins (spec "Row state"). A missing metric or an unknown status is never "on". */
function judge(row: RowDefinition, input: ConnectionInput): Judged {
  const found = row.metrics.map((code) => {
    const m = input.metrics.find((x) => x.code === code);
    return m && STATUSES.includes(m.status) ? m : { status: 'being_checked', reason: null };
  });
  const every = (...s: string[]) => found.every((m) => s.includes(m.status));
  const some = (...s: string[]) => found.some((m) => s.includes(m.status));
  const offReasons = found.flatMap((m) => (m.status === 'off' && m.reason ? [m.reason] : []));
  if (every('ok', 'no_value')) return { state: 'on', offReasons };
  if (every('not_certified')) return judgeUncertified(row, input);
  if (every('no_data')) return { state: 'none', offReasons };
  if (some('pending')) return { state: 'updating', offReasons };
  if (some('ok', 'no_value')) return { state: 'partly', offReasons };
  if (some('being_checked')) return { state: 'checking', offReasons };
  return { state: 'off', offReasons };
}

/** "Your figures": seven rows in a fixed order, and the note about possible duplicates. */
export function connectionRows(input: ConnectionInput): { rows: ConnectionRow[]; duplicates: string | null } {
  const rows = ROWS.map((row): ConnectionRow => {
    const { state, offReasons } = judge(row, input);
    const text = copy.connection.states[state];
    const notApplicable = offReasons.map((r) => copy.connection.notApplicable[r]).find(Boolean);
    return {
      key: row.key,
      title: copy.connection.rows[row.key],
      state,
      icon: text.icon,
      word: text.word,
      line: state === 'off' && notApplicable ? notApplicable : text.line,
    };
  });
  const d = input.metrics.find((m) => m.code === DUPLICATES);
  const n = d?.status === 'ok' ? Number(d.value) : 0;
  return { rows, duplicates: n > 0 ? copy.connection.duplicates(n) : null };
}
