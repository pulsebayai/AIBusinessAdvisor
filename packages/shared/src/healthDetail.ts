/**
 * The vital page's logic (05b PR-C): the answer of `metrics.health_detail` → what the page shows. Pure, no texts. The
 * vital is read exactly as Today reads it (`toVital`); every limit comes from the answer's `limits`, never a constant.
 * A vital that is not rated gives its reason only, whatever else the server sent (AC-10).
 */
import { MAIN, clean, figureOf, isNumber, isObject, toVital, type Vital, type VitalKey } from './health';

export type BusinessType = 'distributor' | 'retailer' | 'distributor_retailer';
export type FeedbackAnswer = 'right' | 'too_harsh' | 'too_soft';
export type LimitTest =
  | 'no_cash'
  | 'no_margin'
  | 'short_of_bills'
  | 'close_to_bills'
  | 'margin_down'
  | 'overdue_share'
  | 'debtor_days_up'
  | 'unsold_share'
  | 'stock_days_up';

/** One "What would change it" line: the rating it gives, its test, the limit and where the business stands. */
export type Limit = {
  rating: 'act_now' | 'watch';
  test: LimitTest;
  limit: number;
  you: number;
  /** close_to_bills only: the answer's `cash_watch_ratio`, which its sentence names. */
  ratio?: number;
};

export type SectorRange = {
  low: number;
  high: number;
  unit: 'percent' | 'days';
  confidence: 'certain' | 'likely' | 'uncertain';
  source: string;
  sourcePeriod: string;
  basisNote: string;
};

export type VitalDetail = {
  vital: Vital;
  maxPoints: number;
  provisional: boolean;
  /** The Tally date of the figures, YYYY-MM-DD; null when not rated. */
  asOf: string | null;
  /** Act now first, per test. */
  limits: Limit[];
  /** Sorted by date; the last entry is today's when its date is `asOf`. */
  history: { date: string; value: number }[];
  range: SectorRange | null;
  answer: FeedbackAnswer | null;
  businessType: BusinessType;
  mayChangeType: boolean;
  /** The full rule as the accountant reviews it; '' when not rated. */
  rule: string;
};

export const BUSINESS_TYPES: readonly BusinessType[] = ['distributor', 'retailer', 'distributor_retailer'];
export const FEEDBACK_ANSWERS: readonly FeedbackAnswer[] = ['right', 'too_harsh', 'too_soft'];
const CONFIDENCE: readonly string[] = ['certain', 'likely', 'uncertain'];

const oneOf = <T extends string>(list: readonly T[], v: unknown): v is T => typeof v === 'string' && list.includes(v as T);

/** The limit names each vital needs from `limits`, Act now first. */
const NEEDS: Record<VitalKey, string[]> = {
  cash: ['cash_watch_ratio'],
  margin: ['margin_act_points', 'margin_watch_points'],
  collections: ['overdue_act_pct', 'overdue_watch_pct', 'debtor_days_act_pct', 'debtor_days_watch_pct'],
  stock: ['unsold_act_pct', 'unsold_watch_pct', 'stock_days_act_pct', 'stock_days_watch_pct'],
};

/** Act now and Watch lines of one test. */
const pair = (test: LimitTest, act: number, watch: number, you: number): Limit[] => [
  { rating: 'act_now', test, limit: act, you },
  { rating: 'watch', test, limit: watch, you },
];

/** The limit lines of a rated vital; null when a limit the vital needs is missing. */
function limitsOf(key: VitalKey, json: Record<string, unknown>, figures: Record<string, unknown>): Limit[] | null {
  const given = json.limits;
  if (!isObject(given)) return null;
  const l: Record<string, number> = {};
  for (const name of NEEDS[key]) {
    const v = given[name];
    if (!isNumber(v)) return null;
    l[name] = v;
  }
  const num = (code: string) => figureOf(figures, code)?.value ?? null;
  const main = figureOf(figures, MAIN[key].code);
  const value = main?.value ?? null;
  if (value === null) return null;
  const cmp = main?.cmp ?? null;
  const share = (part: string, whole: string) => {
    const [a, b] = [num(part), num(whole)];
    // A total of 0 is 0%, as `metrics.rate_vitals` rates it (part × 0); a negative total is left out.
    if (a === null || b === null || b < 0) return null;
    return b === 0 ? 0 : (a / b) * 100;
  };
  const rise = cmp === null || cmp <= 0 ? null : (value / cmp - 1) * 100;

  switch (key) {
    case 'cash': {
      const zero: Limit = { rating: 'act_now', test: 'no_cash', limit: 0, you: value };
      const [overdue, due7, unmatched] = [num('payables_overdue'), num('payables_due_7d'), num('payables_unmatched')];
      if (overdue === null || due7 === null || unmatched === null) return [zero];
      const lines: Limit[] = [
        { rating: 'act_now', test: 'short_of_bills', limit: clean(overdue + due7 - unmatched), you: value },
        {
          rating: 'watch',
          test: 'close_to_bills',
          limit: clean(l.cash_watch_ratio * (overdue + due7)),
          you: value,
          ratio: l.cash_watch_ratio,
        },
      ];
      return [zero, ...lines.filter((x) => x.limit > 0)];
    }
    case 'margin': {
      const zero: Limit = { rating: 'act_now', test: 'no_margin', limit: 0, you: value };
      const basis = json.comparison_basis;
      if (cmp === null || (basis !== 'last_year' && basis !== 'prev_3m')) return [zero];
      return [zero, ...pair('margin_down', l.margin_act_points, l.margin_watch_points, clean(cmp - value))];
    }
    case 'collections': {
      const overdue = share('overdue_receivables', 'receivables_ageing');
      return [
        ...(overdue === null ? [] : pair('overdue_share', l.overdue_act_pct, l.overdue_watch_pct, overdue)),
        ...(rise === null ? [] : pair('debtor_days_up', l.debtor_days_act_pct, l.debtor_days_watch_pct, rise)),
      ];
    }
    default: {
      const unsold = share('stock_unsold_90d', 'stock_value');
      return [
        ...(unsold === null ? [] : pair('unsold_share', l.unsold_act_pct, l.unsold_watch_pct, unsold)),
        ...(rise === null ? [] : pair('stock_days_up', l.stock_days_act_pct, l.stock_days_watch_pct, rise)),
      ];
    }
  }
}

/** Good entries only (a date and a finite number), sorted by date; null when not a list. */
function historyOf(v: unknown): VitalDetail['history'] | null {
  if (!Array.isArray(v)) return null;
  return v
    .filter((e): e is { date: string; value: number } => isObject(e) && typeof e.date === 'string' && isNumber(e.value))
    .map(({ date, value }) => ({ date, value }))
    .sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));
}

/** Null stays null; anything else must be a whole range, or the answer is malformed (undefined). */
function rangeOf(v: unknown): SectorRange | null | undefined {
  if (v === null || v === undefined) return null;
  if (!isObject(v)) return undefined;
  const { low, high, unit, confidence, source, source_period: sourcePeriod, basis_note: basisNote } = v;
  if (!isNumber(low) || !isNumber(high) || (unit !== 'percent' && unit !== 'days')) return undefined;
  if (!oneOf(CONFIDENCE, confidence) || typeof source !== 'string') return undefined;
  if (typeof sourcePeriod !== 'string' || typeof basisNote !== 'string') return undefined;
  return { low, high, unit, confidence: confidence as SectorRange['confidence'], source, sourcePeriod, basisNote };
}

/**
 * Null for: not an object (no access), another vital, `method_version` not 1, malformed. A vital that is not rated
 * gives no limits, history, range, answer, date or rule, whatever the server sent.
 */
export function toVitalDetail(json: unknown, key: VitalKey): VitalDetail | null {
  if (!isObject(json) || json.vital !== key) return null;
  const parsed = toVital(key, json);
  if (!parsed) return null;
  const { max_points: maxPoints, business_type: businessType, may_change_type: mayChangeType } = json;
  if (!isNumber(maxPoints) || !oneOf(BUSINESS_TYPES, businessType) || typeof mayChangeType !== 'boolean') return null;
  const base = {
    vital: parsed.vital,
    maxPoints,
    provisional: parsed.certification !== 'certified',
    businessType,
    mayChangeType,
  };
  if (parsed.vital.rating === null) {
    return { ...base, asOf: null, limits: [], history: [], range: null, answer: null, rule: '' };
  }

  const limits = limitsOf(key, json, json.figures as Record<string, unknown>);
  const history = historyOf(json.history);
  const range = rangeOf(json.range);
  const answer = json.answer ?? null;
  if (!limits || !history || range === undefined) return null;
  if (answer !== null && !oneOf(FEEDBACK_ANSWERS, answer)) return null;
  return {
    ...base,
    asOf: parsed.asOf,
    limits,
    history,
    range,
    answer,
    rule: typeof json.rule === 'string' ? json.rule : '',
  };
}
