import { formatAsOf } from '@aiba/shared';

import { copy } from '../../copy';
import type { ConnectionChecks, ConnectionGate } from './rows';

/** One row of `metrics.data_problems`. Names stay in memory: never logged, stored or put in an address. */
export type DataProblem = {
  problem: string;
  subjectName: string | null;
  affected: number | null;
  total: number | null;
};

export type ProblemInput = {
  checks: ConnectionChecks | null;
  gates: ConnectionGate[];
  problems: DataProblem[];
  now: Date;
};

/** owner = can fix it in Tally · ask = talk to us first · us = we look into it · wait = nothing to do. */
export type ProblemOwner = 'owner' | 'ask' | 'us' | 'wait';

export type ProblemCardData = {
  key: string;
  who: ProblemOwner;
  title: string;
  body: string;
  step: string;
  /** Up to 10 customer names, most affected first. */
  names: string[];
  /** How many more there are than `names`. */
  more: number;
};

type CardKey =
  | 'no_credit_period'
  | 'negative_stock'
  | 'cost_coverage_low'
  | 'no_bill_tracking'
  | 'opening_bills'
  | 'stock_method'
  | 'areas'
  | 'unknown';

/**
 * Every reason of `app.area_status`. `page` = the page itself shows it (no link, no consent);
 * `areas` = the areas are listed; the others hide the whole business and give one card.
 */
export const AREA_REASONS: Record<string, 'page' | 'copyFailed' | 'onItsWay' | 'tooOld' | 'areas' | 'none'> = {
  no_link: 'page',
  no_consent: 'page',
  replica_disconnected: 'copyFailed',
  replica_untrusted: 'copyFailed',
  not_yet_pulled: 'onItsWay',
  not_yet_mapped: 'onItsWay',
  no_tally_sync: 'onItsWay',
  too_old: 'tooOld',
  not_built: 'areas',
  check_failed: 'areas',
  ok: 'none',
};

/**
 * Every reason of `metrics.calc_gates`. `row` = the row's own line says it; `areas` = covered by the
 * failed areas; `none` = nothing to show (passed, or G2, which no figure in R1 uses).
 */
export const GATE_REASONS: Record<string, CardKey | 'row' | 'none'> = {
  G1_no_credit_sales: 'row',
  G1_bills_not_usable: 'areas',
  G1_untracked_customers: 'no_bill_tracking',
  G1_too_few_due_dates: 'no_credit_period',
  G1_ok: 'none',
  G2_cash_bank_not_usable: 'none',
  G2_bill_check_failed: 'none',
  G2_supplier_due_dates: 'none',
  G2_needs_owner_confirmation: 'none',
  G3_no_stock_items: 'row',
  G3_stock_not_usable: 'areas',
  G3_negative_stock: 'negative_stock',
  G3_ok: 'none',
  G4_no_stock_items: 'row',
  G4_no_recent_sales: 'row',
  G4_cost_coverage_low: 'cost_coverage_low',
  G4_ok: 'none',
};

/** Every problem of `metrics.data_problems`, with the failed area it explains. */
export const PROBLEMS: Record<string, { card: CardKey; explains?: string }> = {
  no_credit_period: { card: 'no_credit_period' },
  no_bill_tracking: { card: 'no_bill_tracking' },
  opening_bills: { card: 'opening_bills', explains: 'bills' },
  stock_method: { card: 'stock_method', explains: 'stock' },
};

const ALL_AREAS = Object.keys(copy.today.areaNames);
const ORDER: CardKey[] = [
  'no_credit_period',
  'negative_stock',
  'cost_coverage_low',
  'no_bill_tracking',
  'opening_bills',
  'stock_method',
  'areas',
  'unknown',
];
const text = copy.connection.problems;

function card(
  key: string,
  who: ProblemOwner,
  words: { title: string; body: string; step: string },
  names: string[] = [],
  total = names.length,
): ProblemCardData {
  return { key, who, ...words, names, more: Math.max(0, total - names.length) };
}

const number = (value: unknown): number | null =>
  typeof value === 'number' && Number.isFinite(value) ? value : null;

/** "Sales, cash and bank, and stock" */
function areaList(areas: string[]): string {
  const names = areas.map((a) => copy.today.areaNames[a].toLowerCase());
  const joined =
    names.length < 3 ? names.join(' and ') : `${names.slice(0, -1).join(', ')}, and ${names[names.length - 1]}`;
  return joined.charAt(0).toUpperCase() + joined.slice(1);
}

/** The one card when the whole business is hidden; null when it is not. */
function wholeBusiness(checks: ConnectionChecks, now: Date): ProblemCardData | null {
  switch (AREA_REASONS[checks.reason ?? 'ok']) {
    case 'copyFailed':
      return card('copy_failed', 'us', text.copyFailed);
    case 'onItsWay':
      return card('on_its_way', 'wait', text.onItsWay);
    case 'tooOld': {
      const known = checks.asOf !== null && !Number.isNaN(Date.parse(checks.asOf));
      const title = known ? text.tooOld.title(formatAsOf(checks.asOf as string, now).text) : text.tooOld.titleUnknown;
      return card('too_old', 'owner', { title, body: text.tooOld.body, step: text.tooOld.step });
    }
    case undefined:
      return card('unknown', 'us', text.unknown);
    default:
      return null;
  }
}

/**
 * "What to do next" (spec "Texts for each problem"): what the owner can fix first, then what to ask
 * us about, then what we look into. A code this app does not know gives "We are looking into it".
 */
export function problemCards({ checks, gates, problems, now }: ProblemInput): ProblemCardData[] {
  if (!checks) return [card('unknown', 'us', text.unknown)];
  const hidden = wholeBusiness(checks, now);
  if (hidden) return [hidden];

  const wanted = new Set<CardKey>();
  const explained = new Set<string>();
  for (const p of problems) {
    const known = PROBLEMS[p.problem];
    wanted.add(known?.card ?? 'unknown');
    if (known?.explains) explained.add(known.explains);
  }
  for (const g of gates) {
    if (g.gate === 'G2') continue; // no figure in R1 uses it, so it is never shown
    const use = GATE_REASONS[`${g.gate}_${g.reason}`] ?? 'unknown';
    if (use !== 'row' && use !== 'none' && use !== 'areas') wanted.add(use);
  }
  // With no area usable, today_checks lists none: then all of them are being checked.
  const failed =
    checks.status === 'passed' ? [] : checks.areas.length > 0 ? checks.areas : ALL_AREAS;
  const areas = ALL_AREAS.filter((a) => failed.includes(a) && !explained.has(a)); // fixed order
  if (areas.length > 0) wanted.add('areas');
  if (failed.some((a) => !(a in copy.today.areaNames))) wanted.add('unknown');

  const listed = (key: string) => {
    const rows = problems.filter((p) => p.problem === key);
    const names = rows.flatMap((p) => (p.subjectName ? [p.subjectName] : []));
    return { names, total: number(rows[0]?.total) };
  };
  const measure = (gate: string, name: string) => number(gates.find((g) => g.gate === gate)?.measures?.[name]);

  const build: Record<CardKey, () => ProblemCardData> = {
    no_credit_period: () => {
      const { names, total } = listed('no_credit_period');
      const t = text.noCreditPeriod;
      return card('no_credit_period', 'owner', { ...t, title: t.title(total) }, names, total ?? 0);
    },
    no_bill_tracking: () => {
      const { names, total } = listed('no_bill_tracking');
      const t = text.noBillTracking;
      return card('no_bill_tracking', 'ask', { ...t, title: t.title(total) }, names, total ?? 0);
    },
    negative_stock: () => {
      const t = text.negativeStock;
      return card('negative_stock', 'owner', { ...t, title: t.title(measure('G3', 'negative_items')) });
    },
    cost_coverage_low: () => {
      const t = text.costCoverage;
      const pct = measure('G4', 'pct_sales_covered');
      const shown = pct === null ? null : Math.floor(Math.min(100, Math.max(0, pct)));
      return card('cost_coverage_low', 'owner', { ...t, title: t.title(shown) });
    },
    opening_bills: () => card('opening_bills', 'us', text.openingBills),
    stock_method: () => card('stock_method', 'us', text.stockMethod),
    areas: () => card('areas', 'us', { ...text.areas, body: text.areas.body(areaList(areas)) }),
    unknown: () => card('unknown', 'us', text.unknown),
  };
  return ORDER.filter((key) => wanted.has(key)).map((key) => build[key]());
}
