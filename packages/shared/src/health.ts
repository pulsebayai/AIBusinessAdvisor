/**
 * The health section's logic (05b): rows of `metrics.health_vitals` and `metrics.health_score` (05a) → what Today
 * shows. Pure, no texts: each vital's `why` is a code plus the numbers its sentence needs. The server decides every
 * rating; anything unexpected here hides the section (null) or reads "not enough data", never a code or a 0.
 */

export const VITALS = ['cash', 'margin', 'collections', 'stock'] as const;
export type VitalKey = (typeof VITALS)[number];

export type VitalRating = 'healthy' | 'watch' | 'act_now';
export type HealthBand = 'healthy' | 'fair' | 'needs_attention';
export type HealthBasis = 'last_year' | 'prev_3m' | 'none';
export type HealthPace = 'same' | 'faster' | 'unknown';

export type NotRatedCode =
  | 'being_checked'
  | 'waiting_for_tally'
  | 'updating'
  | 'cash_only'
  | 'no_comparison'
  | 'supplier_due_dates'
  | 'untracked_suppliers'
  | 'customer_bills'
  | 'item_costs'
  | 'not_enough';

export type Why =
  | { code: 'no_cash' }
  | { code: 'short_of_bills'; cash: number; due: number }
  | { code: 'close_to_bills'; due: number }
  | { code: 'cash_ok' }
  | { code: 'no_margin'; basis: HealthBasis }
  | { code: 'margin_down'; basis: HealthBasis; points: number }
  | { code: 'margin_steady'; basis: HealthBasis }
  | { code: 'margin_up'; basis: HealthBasis; points: number }
  | { code: 'overdue_share'; basis: HealthBasis; percent: number }
  | { code: 'debtor_days_up'; basis: HealthBasis; percent: number }
  | { code: 'collections_ok'; basis: HealthBasis; pace: HealthPace }
  | { code: 'unsold_share'; basis: HealthBasis; percent: number }
  | { code: 'stock_days_up'; basis: HealthBasis; percent: number }
  | { code: 'stock_ok'; basis: HealthBasis; pace: HealthPace }
  | { code: NotRatedCode };

export type Vital = {
  key: VitalKey;
  rating: VitalRating | null;
  points: number | null;
  figure: { kind: 'rupees' | 'percent' | 'days'; value: number } | null;
  why: Why;
};

export type Health = {
  /** The four vitals in `VITALS` order. */
  vitals: Vital[];
  score: { value: number; band: HealthBand; previous: { value: number; date: string } | null } | null;
  rated: number;
  needed: number;
  provisional: boolean;
  /** The vitals at Act now that keep a score of 75 or more at Fair. */
  heldBy: VitalKey[];
  /** The points do not give the score (the data changed between the two answers); `score` is then null. */
  mismatch: boolean;
  /** The Tally date of the rated vitals, YYYY-MM-DD. */
  asOf: string;
};

/** One row of `metrics.health_vitals()`. */
export type HealthVitalRow = {
  vital: string;
  status: string;
  reason: string | null;
  rating: string | null;
  points: number | null;
  test: string | null;
  comparison_basis: string | null;
  figures: unknown;
  method_version: number;
  certification: string | null;
  as_of_date: string | null;
  source_as_of: string | null;
};

/** One row of `metrics.health_score()`. */
export type HealthScoreRow = {
  score: number | null;
  band: string | null;
  rated: number;
  needed: number;
  method_version: number;
  previous_score: number | null;
  previous_date: string | null;
};

/**
 * Rating method version 1 (packages/metrics/r1-health.yaml), the numbers the texts and checks here rely on. A row of
 * any other version hides the section; a new version needs these numbers (and the texts) reviewed again.
 */
export const HEALTH_METHOD = {
  version: 1,
  points: { healthy: 25, watch: 15, act_now: 5 },
  bands: { healthy: 75, fair: 50 },
  /** A margin change within this many points reads "steady". */
  marginWatchPoints: 0.5,
  /** A fall in debtor days larger than this percent reads "faster". */
  debtorDaysWatchPct: 15,
  /** A fall in stock days larger than this percent reads "faster". */
  stockDaysWatchPct: 20,
} as const;

const RATINGS: readonly string[] = ['healthy', 'watch', 'act_now'];

/** The band that follows from a score: Healthy needs no vital at Act now (else held at Fair). */
function bandOf(score: number, actNow: boolean): HealthBand {
  if (score >= HEALTH_METHOD.bands.healthy && !actNow) return 'healthy';
  if (score >= HEALTH_METHOD.bands.fair) return 'fair';
  return 'needs_attention';
}

/** Each vital's main figure (its metric code) and how it is shown. */
export const MAIN: Record<VitalKey, { code: string; kind: 'rupees' | 'percent' | 'days' }> = {
  cash: { code: 'cash_bank_balance', kind: 'rupees' },
  margin: { code: 'gross_margin_pct_90d', kind: 'percent' },
  collections: { code: 'debtor_days', kind: 'days' },
  stock: { code: 'stock_days', kind: 'days' },
};

const REASONS = new Map<string, NotRatedCode>([
  ['no_comparison', 'no_comparison'],
  ['supplier_due_dates', 'supplier_due_dates'],
  ['untracked_suppliers', 'untracked_suppliers'],
]);

export const isNumber = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
export const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
/** Drops floating-point noise from a difference, so 10.5 − 10 is exactly 0.5. */
export const clean = (x: number) => Math.round(x * 1e9) / 1e9;

/** Why a vital is not rated, from its status and reason. */
function notRatedWhy(status: string, reason: string | null): NotRatedCode {
  if (reason === 'too_old') return 'waiting_for_tally';
  switch (status) {
    case 'pending':
      return 'updating';
    case 'being_checked':
      return 'being_checked';
    case 'not_applicable':
      return 'cash_only';
    case 'not_enough_data':
      if (reason === null) return 'not_enough';
      if (/^G1_/.test(reason)) return 'customer_bills';
      if (/^G[34]_/.test(reason)) return 'item_costs';
      return REASONS.get(reason) ?? 'not_enough';
    default:
      return 'not_enough';
  }
}

export type Fig = { value: number | null; cmp: number | null };

export function figureOf(figures: Record<string, unknown>, code: string): Fig | null {
  const f = figures[code];
  if (!isObject(f)) return null;
  return { value: isNumber(f.value) ? f.value : null, cmp: isNumber(f.cmp) ? f.cmp : null };
}

/** A fall in days by more than `limit` percent: v × 100 < c × (100 − limit), so an exact limit stays "same". */
function paceOf(value: number, cmp: number | null, basis: HealthBasis, limit: number): HealthPace {
  if (basis === 'none' || cmp === null || cmp <= 0) return 'unknown';
  return value * 100 < cmp * (100 - limit) ? 'faster' : 'same';
}

/** The rated vital's `why`; null when the numbers its test needs are missing (a malformed row). */
function ratedWhy(key: VitalKey, test: string | null, figures: Record<string, unknown>, main: Fig, basis: HealthBasis): Why | null {
  const value = main.value as number;
  const num = (code: string) => figureOf(figures, code)?.value ?? null;
  const share = (part: string, whole: string) => {
    const a = num(part);
    const b = num(whole);
    return a === null || b === null || b <= 0 ? null : (a / b) * 100;
  };
  const rise = () => (main.cmp === null || main.cmp <= 0 ? null : (value / main.cmp - 1) * 100);

  switch (`${key}:${test}`) {
    case 'cash:no_cash':
      return { code: 'no_cash' };
    case 'cash:short_of_bills': {
      const [overdue, due7, unmatched] = [num('payables_overdue'), num('payables_due_7d'), num('payables_unmatched')];
      if (overdue === null || due7 === null || unmatched === null) return null;
      return { code: 'short_of_bills', cash: value, due: clean(overdue + due7 - unmatched) };
    }
    case 'cash:close_to_bills': {
      const [overdue, due7] = [num('payables_overdue'), num('payables_due_7d')];
      if (overdue === null || due7 === null) return null;
      return { code: 'close_to_bills', due: clean(overdue + due7) };
    }
    case 'cash:none':
      return { code: 'cash_ok' };
    case 'margin:no_margin':
      return { code: 'no_margin', basis };
    case 'margin:margin_down':
      return main.cmp === null ? null : { code: 'margin_down', basis, points: clean(main.cmp - value) };
    case 'margin:none': {
      if (basis === 'none' || main.cmp === null) return { code: 'margin_steady', basis: 'none' };
      const change = clean(value - main.cmp);
      if (Math.abs(change) <= HEALTH_METHOD.marginWatchPoints) return { code: 'margin_steady', basis };
      return change > 0 ? { code: 'margin_up', basis, points: change } : { code: 'margin_down', basis, points: -change };
    }
    case 'collections:overdue_share': {
      const percent = share('overdue_receivables', 'receivables_ageing');
      return percent === null ? null : { code: 'overdue_share', basis, percent };
    }
    case 'collections:debtor_days_up': {
      const percent = rise();
      return percent === null ? null : { code: 'debtor_days_up', basis, percent };
    }
    case 'collections:none':
      return { code: 'collections_ok', basis, pace: paceOf(value, main.cmp, basis, HEALTH_METHOD.debtorDaysWatchPct) };
    case 'stock:unsold_share': {
      const percent = share('stock_unsold_90d', 'stock_value');
      return percent === null ? null : { code: 'unsold_share', basis, percent };
    }
    case 'stock:stock_days_up': {
      const percent = rise();
      return percent === null ? null : { code: 'stock_days_up', basis, percent };
    }
    case 'stock:none':
      return { code: 'stock_ok', basis, pace: paceOf(value, main.cmp, basis, HEALTH_METHOD.stockDaysWatchPct) };
    default:
      return { code: 'not_enough' };
  }
}

export type Parsed = { vital: Vital; certification: unknown; asOf: string | null };

/** One vital row (of `health_vitals`, or `health_detail`'s same keys); null when malformed or not method 1. */
export function toVital(key: VitalKey, row: Record<string, unknown>): Parsed | null {
  const status = row.status;
  if (typeof status !== 'string' || row.method_version !== HEALTH_METHOD.version) return null;
  if (status !== 'rated') {
    const reason = typeof row.reason === 'string' ? row.reason : null;
    return {
      vital: { key, rating: null, points: null, figure: null, why: { code: notRatedWhy(status, reason) } },
      certification: row.certification,
      asOf: null,
    };
  }
  const { rating, points, figures, test } = row;
  if (typeof rating !== 'string' || !RATINGS.includes(rating) || !isNumber(points) || !isObject(figures)) return null;
  if (typeof row.as_of_date !== 'string') return null;
  const main = figureOf(figures, MAIN[key].code);
  if (!main || main.value === null) return null;
  const basis: HealthBasis =
    row.comparison_basis === 'last_year' || row.comparison_basis === 'prev_3m' ? row.comparison_basis : 'none';
  const why = ratedWhy(key, typeof test === 'string' ? test : null, figures, main, basis);
  if (!why) return null;
  return {
    vital: { key, rating: rating as VitalRating, points, figure: { kind: MAIN[key].kind, value: main.value }, why },
    certification: row.certification,
    asOf: row.as_of_date,
  };
}

/**
 * Null when no vital is rated (nothing to show; also not a member, sales staff), or an answer is not a list, a vital
 * row is missing, given twice or malformed, or there is not exactly one score row.
 */
export function toHealth(vitalRows: HealthVitalRow[] | null, scoreRows: HealthScoreRow[] | null): Health | null {
  if (!Array.isArray(vitalRows) || !Array.isArray(scoreRows) || scoreRows.length !== 1) return null;
  if (vitalRows.length !== VITALS.length) return null;
  const s: unknown = scoreRows[0];
  if (!isObject(s) || !isNumber(s.rated) || !isNumber(s.needed)) return null;
  if (s.method_version !== HEALTH_METHOD.version) return null;

  const parsed: Parsed[] = [];
  for (const key of VITALS) {
    const rows = vitalRows.filter((r) => isObject(r) && r.vital === key);
    if (rows.length !== 1) return null;
    const one = toVital(key, rows[0] as unknown as Record<string, unknown>);
    if (!one) return null;
    parsed.push(one);
  }

  const rated = parsed.filter((p) => p.vital.rating !== null);
  if (rated.length === 0) return null;
  const vitals = parsed.map((p) => p.vital);
  const asOf = rated.map((p) => p.asOf as string).reduce((a, b) => (b > a ? b : a));
  const provisional = rated.some((p) => p.certification !== 'certified');
  const needed = s.needed;

  let score: Health['score'] = null;
  let mismatch = false;
  if (rated.length >= needed) {
    const sum = rated.reduce((total, p) => total + (p.vital.points as number), 0);
    const expected = Math.round((sum * 100) / (rated.length * HEALTH_METHOD.points.healthy));
    const band = s.band;
    const actNow = rated.some((p) => p.vital.rating === 'act_now');
    if (s.score === expected && s.rated === rated.length && band === bandOf(expected, actNow)) {
      const previous =
        isNumber(s.previous_score) && typeof s.previous_date === 'string'
          ? { value: s.previous_score, date: s.previous_date }
          : null;
      score = { value: expected, band: band as HealthBand, previous };
    } else {
      mismatch = true;
    }
  }

  const heldBy =
    score && score.value >= HEALTH_METHOD.bands.healthy ? vitals.filter((v) => v.rating === 'act_now').map((v) => v.key) : [];

  return { vitals, score, rated: rated.length, needed, provisional, heldBy, mismatch, asOf };
}
