// 06c PR-G (plan-06c "Interfaces / App"): rows of `metrics.insights` → what All insights lists. Pure, no texts: the
// sentences are written in the app (features/insights/insightText.ts). The app computes no figure: `figures.shown`
// is kept as the server sent it.

/** The nine items of the insight rules, in rank order (watch items first). */
export const INSIGHT_CODES = [
  'supplier_share',
  'customer_share',
  'buying_ahead',
  'expenses_up',
  'unsold_stock',
  'sales_up',
  'margin_up',
  'collections_faster',
  'stock_faster',
] as const;
export type InsightCode = (typeof INSIGHT_CODES)[number];
export type InsightKind = 'watch' | 'good';
export type InsightBasis = 'last_year' | 'prev_3m';
export type InsightVital = 'margin' | 'collections' | 'stock';

/** One listed item: the numbers to print as given, the quoted amount, the comparison and the vital page it opens. */
export type Insight = {
  code: InsightCode;
  kind: InsightKind;
  shown: Record<string, unknown>;
  amount: number | null;
  basis: InsightBasis | null;
  vital: InsightVital | null;
};

export type Insights = {
  watch: Insight[];
  good: Insight[];
  /** review: an item waits for an accountant's review; checking: an item's figures are being checked. */
  someHidden: { review: boolean; checking: boolean };
  provisional: boolean;
  /** The rules are not certified for this business: nothing can be listed. */
  notCertified: boolean;
  /** The latest `as_of_date` sent (YYYY-MM-DD), for "Figures to {date}". */
  asOf: string | null;
};

/** One row of `metrics.insights()`. */
export type InsightRow = {
  rank: number;
  code: string;
  kind: string;
  state: string;
  hidden_reason: string | null;
  figures: unknown;
  method_version: number;
  provisional: boolean;
  as_of_date: string | null;
  source_as_of: string | null;
};

type Spec = {
  kind: InsightKind;
  /** The item's main figure: its comparison basis, and for two items the quoted amount. */
  main: string;
  vital: InsightVital | null;
  /** `shown` keys the sentence prints (shares: the level only; the comparison is checked on its own). */
  keys: string[];
  /** The sentence names the comparison, so a basis is needed. */
  needsBasis: boolean;
  /** The main figure's value is quoted as an amount. */
  amount: boolean;
};

const SPEC: Record<InsightCode, Spec> = {
  supplier_share: { kind: 'watch', main: 'top_supplier_share_pct', vital: null, keys: ['share_pct'], needsBasis: false, amount: false },
  customer_share: { kind: 'watch', main: 'top3_customer_share_pct', vital: null, keys: ['share_pct'], needsBasis: false, amount: false },
  buying_ahead: {
    kind: 'watch',
    main: 'net_purchases_90d',
    vital: null,
    keys: ['purchases_change_pct', 'sales_change_pct', 'stock_days_change_pct'],
    needsBasis: true,
    amount: false,
  },
  expenses_up: { kind: 'watch', main: 'expenses_mtd', vital: null, keys: ['change_pct'], needsBasis: true, amount: true },
  unsold_stock: { kind: 'watch', main: 'stock_unsold_90d', vital: 'stock', keys: [], needsBasis: false, amount: true },
  sales_up: { kind: 'good', main: 'net_sales_90d', vital: null, keys: ['change_pct'], needsBasis: true, amount: false },
  margin_up: { kind: 'good', main: 'gross_margin_pct_90d', vital: 'margin', keys: ['margin_pct', 'change_points'], needsBasis: true, amount: false },
  collections_faster: { kind: 'good', main: 'debtor_days', vital: 'collections', keys: ['down_pct'], needsBasis: true, amount: false },
  stock_faster: { kind: 'good', main: 'stock_days', vital: 'stock', keys: ['down_pct'], needsBasis: true, amount: false },
};

/** Hidden reasons that mean "an accountant has not reviewed something yet". */
const REVIEW = new Set(['figure_not_certified', 'rating_not_certified', 'rating_limit_missing', 'card_not_certified', 'not_certified']);

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const isNumber = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const isCode = (v: string): v is InsightCode => (INSIGHT_CODES as readonly string[]).includes(v);
const present = (v: unknown) => v !== undefined && v !== null;
/** A YYYY-MM-DD date with month 01-12, as formatFigureDate can print it. */
const isDate = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-(0[1-9]|1[0-2])-\d{2}$/.test(v);

/** The item to list, or null when its sentence cannot be written from what was sent. */
function toInsight(code: InsightCode, figures: unknown): Insight | null {
  const spec = SPEC[code];
  if (!isObject(figures) || !isObject(figures.shown)) return null;
  const shown = figures.shown;
  if (!spec.keys.every((k) => isNumber(shown[k]))) return null;
  if (code === 'supplier_share' || code === 'customer_share') {
    // A comparison is printed only with both its level and its change.
    if ((present(shown.cmp_pct) || present(shown.change_points)) && !(isNumber(shown.cmp_pct) && isNumber(shown.change_points))) {
      return null;
    }
  }
  const main = isObject(figures[spec.main]) ? (figures[spec.main] as Record<string, unknown>) : null;
  const basis = main && (main.basis === 'last_year' || main.basis === 'prev_3m') ? main.basis : null;
  if (spec.needsBasis && !basis) return null;
  let amount: number | null = null;
  if (spec.amount) {
    if (!main || !isNumber(main.value)) return null;
    amount = main.value;
  }
  return { code, kind: spec.kind, shown, amount, basis, vital: spec.vital };
}

/**
 * What All insights lists from one answer of `metrics.insights`: shown items by their own kind in the answer's order,
 * and whether some are hidden for review or being checked. Unknown codes are dropped. Null when the answer is not a
 * list or a row is malformed.
 */
export function toInsights(rows: InsightRow[] | null): Insights | null {
  if (!Array.isArray(rows)) return null;
  for (const row of rows as unknown[]) {
    if (!isObject(row) || typeof row.code !== 'string' || typeof row.state !== 'string') return null;
  }
  const out: Insights = {
    watch: [],
    good: [],
    someHidden: { review: false, checking: false },
    provisional: false,
    notCertified: false,
    asOf: null,
  };
  let known = 0;
  let notCertified = 0;
  for (const row of rows) {
    if (row.provisional === true) out.provisional = true;
    if (isDate(row.as_of_date) && (!out.asOf || row.as_of_date > out.asOf)) {
      out.asOf = row.as_of_date;
    }
    if (!isCode(row.code)) continue;
    known += 1;
    if (row.state === 'quiet') continue;
    if (row.state === 'shows') {
      // A shown item needs a valid date for "Figures to {date}"; without one it reads as being checked.
      const item = isDate(row.as_of_date) ? toInsight(row.code, row.figures) : null;
      if (item) out[item.kind].push(item);
      else out.someHidden.checking = true;
    } else if (row.state === 'unknown' && typeof row.hidden_reason === 'string' && REVIEW.has(row.hidden_reason)) {
      if (row.hidden_reason === 'not_certified') notCertified += 1;
      out.someHidden.review = true;
    } else {
      // Unknown for any other reason, or a state this app does not know: being checked.
      out.someHidden.checking = true;
    }
  }
  if (known > 0 && notCertified === known) {
    return { ...out, watch: [], good: [], someHidden: { review: false, checking: false }, notCertified: true };
  }
  return out;
}
