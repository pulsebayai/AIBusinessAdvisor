/**
 * 05b step 5 (PR-C, tests first) — the vital page's logic (AC-9 to AC-12): the answer of `metrics.health_detail`
 * (design/m3-health_screens.sql, with `certification`) → what the page shows. Pure, no texts.
 *
 * Contract (plan-05b "Interfaces (PR-C)", literal):
 *   toVitalDetail(json: unknown, key: VitalKey) → VitalDetail | null. Null for: not an object (no access), another
 *   vital, `method_version` not 1, malformed.
 *   VitalDetail = { vital: Vital; maxPoints; provisional; asOf: string | null; limits: Limit[]; history: { date, value }[];
 *     range: { low, high, unit, confidence, source, sourcePeriod, basisNote } | null; answer; businessType;
 *     mayChangeType; rule }.
 *   Not rated: limits, history empty, range, answer, asOf null, rule '' whatever the server sent (AC-10).
 *   Limit = { rating: 'act_now'|'watch'; test; limit; you }, Act now first, numbers from the answer's `limits`:
 *     Cash: no_cash first (limit 0, always there for a rated cash), then short_of_bills (overdue + due in 7 days −
 *     unmatched), close_to_bills (cash_watch_ratio × (overdue + due in 7 days)); you = cash; those two are left out at
 *     or below 0. Margin: no_margin first (limit 0, you = the margin %, also without a comparison), then margin_down
 *     twice (act, watch points); you = fall in points (negative = risen); no margin_down without a comparison.
 *     Collections: overdue_share twice, then debtor_days_up twice; Stock: unsold_share, stock_days_up; you = percent.
 *     The "up" ones only with a comparison above 0. A share whose total is 0 is 0%, as metrics.rate_vitals rates it
 *     (supabase/migrations/20261225000600_health_rules.sql: `case when total = 0 then part * 0`).
 *   (B and F of the agreed PR-C review fixes, 2026-12-25.)
 *   history: malformed or null values left out, sorted by date.
 * Limits of method 1 are packages/metrics/r1-health.yaml's; every expected number is worked out by hand beside it.
 * Choices where the plan is silent (tester, 2026-12-25):
 * - "Act now first" is read per test: each test gives its Act now line, then its Watch line (collections: overdue
 *   act, overdue watch, debtor days act, debtor days watch), as the plan's "overdue_share twice, then debtor_days_up";
 * - `asOf` is the answer's `as_of_date`; `provisional` = certification is not 'certified';
 * - a range that is present but malformed, or an unknown business type, makes the answer malformed (null).
 */
import { toHealth, type HealthScoreRow, type HealthVitalRow } from './health';
import { toVitalDetail } from './healthDetail';

type J = Record<string, unknown>;

const D = '2026-12-24';
const SRC = '2026-12-24T12:00:00+00:00';
const PTS: Record<string, number> = { healthy: 25, watch: 15, act_now: 5 };

/** r1-health.yaml method 1 `limits`, as `m.definition -> 'limits'` gives them. */
const LIMITS = {
  cash_watch_ratio: 1.5,
  no_due_date_max_pct: 10,
  untracked_suppliers_max_pct: 10,
  margin_watch_points: 0.5,
  margin_act_points: 1.5,
  debtor_days_watch_pct: 15,
  debtor_days_act_pct: 30,
  overdue_watch_pct: 25,
  overdue_act_pct: 50,
  stock_days_watch_pct: 20,
  stock_days_act_pct: 40,
  unsold_watch_pct: 10,
  unsold_act_pct: 25,
};

const f = (value: number | null, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const CASH = (cash: number, overdue: number, due7: number, unmatched: number) => ({
  cash_bank_balance: f(cash),
  payables_overdue: f(overdue),
  payables_due_7d: f(due7),
  payables_unmatched: f(unmatched),
  supplier_checks: { pct_untracked_suppliers: 0, pct_without_due_date: 0 },
});
const MARGIN = (gm: number, cmp: number | null, basis: string) => ({ gross_margin_pct_90d: f(gm, cmp, basis) });
const COLL = (dd: number, cmp: number | null, basis: string, overdue: number, ageing: number) => ({
  debtor_days: f(dd, cmp, basis),
  overdue_receivables: f(overdue),
  receivables_ageing: f(ageing),
});
const STOCK = (sd: number, cmp: number | null, basis: string, unsold: number, value: number) => ({
  stock_days: f(sd, cmp, basis),
  stock_unsold_90d: f(unsold),
  stock_value: f(value),
});

const RANGES: Record<string, J> = {
  margin: { low: 3, high: 6, unit: 'percent', confidence: 'likely', source: 'Rashi Peripherals (Alphaspread); Flash Distribution (CRISIL)', source_period: 'FY2019, FY2024 to FY2026', basis_note: 'From much larger companies. Supplier schemes may be counted differently.' },
  collections: { low: 38, high: 53, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'Published as 45 to 63 days on sales without GST; converted to include 18% GST. IT distributors; mobile phone distributors collect faster.' },
  stock: { low: 22, high: 62, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'From much larger IT distributors. Mobile phone distributors hold less stock.' },
};

const HISTORY = [
  { date: '2026-10-31', value: 40 },
  { date: '2026-11-30', value: 42 },
  { date: D, value: 45 },
];

/** A rated answer of health_detail (the 20 keys of design/m3-health_screens.sql). */
function detail(vital: string, rating: string, test: string, figures: J, basis: string, over: J = {}): J {
  return {
    vital,
    status: 'rated',
    reason: null,
    rating,
    points: PTS[rating],
    test,
    comparison_basis: basis,
    figures,
    as_of_date: D,
    source_as_of: SRC,
    method_version: 1,
    certification: 'provisional',
    rule: `The ${vital} rule as the accountant reviews it.`,
    limits: LIMITS,
    max_points: 25,
    history: HISTORY,
    range: vital === 'cash' ? null : RANGES[vital],
    answer: null,
    business_type: 'distributor',
    may_change_type: true,
    ...over,
  };
}

/** Cash Watch: 30,00,000 ≥ 15,00,000 + 10,00,000 − 5,00,000 = 20,00,000 (not Act now), < 1.5 × 25,00,000 = 37,50,000. */
const CASH_WATCH = () => detail('cash', 'watch', 'close_to_bills', CASH(3000000, 1500000, 1000000, 500000), 'none');
/** Margin Watch: 9.2 vs 10.0 last year, fell 0.8 points (> 0.5, ≤ 1.5). */
const MARGIN_WATCH = () => detail('margin', 'watch', 'margin_down', MARGIN(9.2, 10.0, 'last_year'), 'last_year');
/** Collections Watch: 30,00,000 / 1,00,00,000 = 30% overdue (> 25, ≤ 50); 65 vs 60 days = +8.33% (≤ 15). */
const COLL_WATCH = () => detail('collections', 'watch', 'overdue_share', COLL(65, 60, 'prev_3m', 3000000, 10000000), 'prev_3m');
/** Stock Healthy: 5,00,000 / 1,00,00,000 = 5% unsold (≤ 10); 72 vs 80 days = −10% (≤ 20). */
const STOCK_OK = () => detail('stock', 'healthy', 'none', STOCK(72, 80, 'prev_3m', 500000, 10000000), 'prev_3m');

const one = (json: unknown, key: 'cash' | 'margin' | 'collections' | 'stock') => toVitalDetail(json, key);

/** Same numbers, to 6 places (shares and rises are divisions). */
function expectLimits(got: { rating: string; test: string; limit: number; you: number }[] | undefined, want: [string, string, number, number][]) {
  expect(got).toBeDefined();
  expect(got!.map((l) => [l.rating, l.test])).toEqual(want.map(([r, t]) => [r, t]));
  got!.forEach((l, i) => {
    expect(l.limit).toBeCloseTo(want[i][2], 6);
    expect(l.you).toBeCloseTo(want[i][3], 6);
  });
}

/** The same row read by the Today section (toHealth), with three other vitals left out. */
function todayVital(json: J) {
  const others = ['cash', 'margin', 'collections', 'stock']
    .filter((v) => v !== json.vital)
    .map((v) => ({ ...json, vital: v, status: 'not_certified', rating: null, points: null, test: null, comparison_basis: null, figures: {}, as_of_date: null, source_as_of: null }));
  const score: HealthScoreRow = { score: null, band: null, rated: 1, needed: 3, method_version: 1, previous_score: null, previous_date: null };
  const h = toHealth([json, ...others] as unknown as HealthVitalRow[], [score]);
  return h?.vitals.find((v) => v.key === json.vital);
}

// ------------------------------------------------------------------------------------------- rated, per vital

describe('toVitalDetail: a rated vital (AC-9)', () => {
  it('cash Watch: the vital as Today reads it, points, date, provisional, limits from the answer, history, no range', () => {
    const json = CASH_WATCH();
    const d = one(json, 'cash');
    expect(d).not.toBeNull();
    expect(d!.vital).toEqual(todayVital(json));
    expect(d!.vital).toEqual({
      key: 'cash', rating: 'watch', points: 15, figure: { kind: 'rupees', value: 3000000 }, why: { code: 'close_to_bills', due: 2500000 },
    });
    expect(d!.maxPoints).toBe(25);
    expect(d!.provisional).toBe(true);
    expect(d!.asOf).toBe(D);
    // Act now: 15,00,000 + 10,00,000 − 5,00,000 = 20,00,000 · Watch: 1.5 × (15,00,000 + 10,00,000) = 37,50,000 · you = cash
    expectLimits(d!.limits, [
      ['act_now', 'no_cash', 0, 3000000],
      ['act_now', 'short_of_bills', 2000000, 3000000],
      ['watch', 'close_to_bills', 3750000, 3000000],
    ]);
    expect(d!.history).toEqual(HISTORY);
    expect(d!.range).toBeNull();
    expect(d!.answer).toBeNull();
    expect(d!.businessType).toBe('distributor');
    expect(d!.mayChangeType).toBe(true);
    expect(d!.rule).toBe('The cash rule as the accountant reviews it.');
  });

  it('margin Watch: zero first (you = 9.2%), then limits 1.5 and 0.5 points, you = the fall, 0.8', () => {
    const json = MARGIN_WATCH();
    const d = one(json, 'margin');
    expect(d!.vital).toEqual(todayVital(json));
    expect(d!.vital.figure).toEqual({ kind: 'percent', value: 9.2 });
    expect(d!.vital.why.code).toBe('margin_down');
    expectLimits(d!.limits, [['act_now', 'no_margin', 0, 9.2], ['act_now', 'margin_down', 1.5, 0.8], ['watch', 'margin_down', 0.5, 0.8]]);
    expect(d!.range).toEqual({
      low: 3, high: 6, unit: 'percent', confidence: 'likely', source: RANGES.margin.source,
      sourcePeriod: 'FY2019, FY2024 to FY2026', basisNote: RANGES.margin.basis_note,
    });
  });

  it('collections Watch: overdue 50 / 25 then debtor days 30 / 15; you = 30% and +8.33%', () => {
    const json = COLL_WATCH();
    const d = one(json, 'collections');
    expect(d!.vital).toEqual(todayVital(json));
    expect(d!.vital.figure).toEqual({ kind: 'days', value: 65 });
    // 30,00,000 × 100 / 1,00,00,000 = 30 · (65 / 60 − 1) × 100 = 8.3333…
    expectLimits(d!.limits, [
      ['act_now', 'overdue_share', 50, 30],
      ['watch', 'overdue_share', 25, 30],
      ['act_now', 'debtor_days_up', 30, 25 / 3],
      ['watch', 'debtor_days_up', 15, 25 / 3],
    ]);
    expect(d!.range).toEqual({
      low: 38, high: 53, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)',
      sourcePeriod: 'FY2024 to FY2026', basisNote: RANGES.collections.basis_note,
    });
  });

  it('stock Healthy: unsold 25 / 10 then stock days 40 / 20; you = 5% and −10% (a fall is negative)', () => {
    const json = STOCK_OK();
    const d = one(json, 'stock');
    expect(d!.vital).toEqual(todayVital(json));
    expect(d!.vital.rating).toBe('healthy');
    expect(d!.vital.points).toBe(25);
    // 5,00,000 × 100 / 1,00,00,000 = 5 · (72 / 80 − 1) × 100 = −10
    expectLimits(d!.limits, [
      ['act_now', 'unsold_share', 25, 5],
      ['watch', 'unsold_share', 10, 5],
      ['act_now', 'stock_days_up', 40, -10],
      ['watch', 'stock_days_up', 20, -10],
    ]);
    expect(d!.range).toMatchObject({ low: 22, high: 62, unit: 'days' });
  });

  it('a certified method is not provisional', () => {
    expect(one(STOCK_OK(), 'stock')!.provisional).toBe(true);
    expect(one({ ...STOCK_OK(), certification: 'certified' }, 'stock')!.provisional).toBe(false);
  });

  it.each([['right'], ['too_harsh'], ['too_soft']])('gives the stored answer %s', (answer) => {
    expect(one({ ...COLL_WATCH(), answer }, 'collections')!.answer).toBe(answer);
  });

  it.each([
    ['retailer', false],
    ['distributor_retailer', true],
  ])('gives the business type %s and whether the reader may change it (%s)', (type, may) => {
    const d = one({ ...COLL_WATCH(), business_type: type, may_change_type: may, range: null }, 'collections');
    expect(d!.businessType).toBe(type);
    expect(d!.mayChangeType).toBe(may);
    expect(d!.range).toBeNull();
  });
});

// ------------------------------------------------------------------------------------------- limits from the answer

describe('toVitalDetail: limits are read from the answer, never from constants', () => {
  it('other numbers in `limits` move every line', () => {
    const limits = { ...LIMITS, cash_watch_ratio: 2, margin_act_points: 2.5, margin_watch_points: 1, overdue_act_pct: 60, overdue_watch_pct: 35, debtor_days_act_pct: 40, debtor_days_watch_pct: 20, unsold_act_pct: 30, unsold_watch_pct: 15, stock_days_act_pct: 50, stock_days_watch_pct: 25 };
    // 2 × 25,00,000 = 50,00,000
    expectLimits(one({ ...CASH_WATCH(), limits }, 'cash')!.limits, [['act_now', 'no_cash', 0, 3000000], ['act_now', 'short_of_bills', 2000000, 3000000], ['watch', 'close_to_bills', 5000000, 3000000]]);
    expectLimits(one({ ...MARGIN_WATCH(), limits }, 'margin')!.limits, [['act_now', 'no_margin', 0, 9.2], ['act_now', 'margin_down', 2.5, 0.8], ['watch', 'margin_down', 1, 0.8]]);
    expect(one({ ...COLL_WATCH(), limits }, 'collections')!.limits.map((l) => l.limit)).toEqual([60, 35, 40, 20]);
    expect(one({ ...STOCK_OK(), limits }, 'stock')!.limits.map((l) => l.limit)).toEqual([30, 15, 50, 25]);
  });

  it.each([
    ['limits missing', (j: J) => { delete j.limits; }],
    ['limits not an object', (j: J) => { j.limits = [1.5]; }],
    ['a limit the vital needs is not a number', (j: J) => { j.limits = { ...LIMITS, cash_watch_ratio: '1.5' }; }],
    ['a limit the vital needs is missing', (j: J) => { const { cash_watch_ratio: _drop, ...rest } = LIMITS; j.limits = rest; }],
  ])('%s → malformed (null)', (_name, change) => {
    const json = CASH_WATCH();
    change(json);
    expect(one(json, 'cash')).toBeNull();
  });
});

// ------------------------------------------------------------------------------------------- boundaries

describe('toVitalDetail: boundaries', () => {
  it('cash: a bills limit at or below 0 is left out; the zero line always stays, first', () => {
    // nothing due: 0 and 1.5 × 0 = 0 → only the zero line
    expectLimits(one(detail('cash', 'healthy', 'none', CASH(3000000, 0, 0, 0), 'none'), 'cash')!.limits, [['act_now', 'no_cash', 0, 3000000]]);
    // 2,00,000 + 0 − 5,00,000 = −3,00,000 (left out) · 1.5 × 2,00,000 = 3,00,000
    expectLimits(one(detail('cash', 'healthy', 'none', CASH(3000000, 200000, 0, 500000), 'none'), 'cash')!.limits, [['act_now', 'no_cash', 0, 3000000], ['watch', 'close_to_bills', 300000, 3000000]]);
    // 5,00,000 + 0 − 5,00,000 = exactly 0 (left out) · 1.5 × 5,00,000 = 7,50,000
    expectLimits(one(detail('cash', 'healthy', 'none', CASH(3000000, 500000, 0, 500000), 'none'), 'cash')!.limits, [['act_now', 'no_cash', 0, 3000000], ['watch', 'close_to_bills', 750000, 3000000]]);
  });

  it('cash at Act now: you = the cash, below the Act now limit', () => {
    // 10,00,000 < 15,00,000 + 10,00,000 − 5,00,000 = 20,00,000
    const d = one(detail('cash', 'act_now', 'short_of_bills', CASH(1000000, 1500000, 1000000, 500000), 'none'), 'cash');
    expect(d!.vital.why).toEqual({ code: 'short_of_bills', cash: 1000000, due: 2000000 });
    expectLimits(d!.limits, [['act_now', 'no_cash', 0, 1000000], ['act_now', 'short_of_bills', 2000000, 1000000], ['watch', 'close_to_bills', 3750000, 1000000]]);
  });

  it('cash at zero or below (no_cash): the zero line carries the cash, also when negative', () => {
    // −50,000 ≤ 0 → Act now, no_cash
    const d = one(detail('cash', 'act_now', 'no_cash', CASH(-50000, 1500000, 1000000, 500000), 'none'), 'cash');
    expect(d!.vital.why).toEqual({ code: 'no_cash' });
    expectLimits(d!.limits, [['act_now', 'no_cash', 0, -50000], ['act_now', 'short_of_bills', 2000000, -50000], ['watch', 'close_to_bills', 3750000, -50000]]);
  });

  it('margin: risen gives a negative fall; no comparison gives the zero line only', () => {
    // 9.2 vs 9.0: fell −0.2
    expectLimits(one(detail('margin', 'healthy', 'none', MARGIN(9.2, 9.0, 'last_year'), 'last_year'), 'margin')!.limits, [['act_now', 'no_margin', 0, 9.2], ['act_now', 'margin_down', 1.5, -0.2], ['watch', 'margin_down', 0.5, -0.2]]);
    // exactly on the Watch limit: 10.0 − 9.5 = 0.5
    expectLimits(one(detail('margin', 'healthy', 'none', MARGIN(9.5, 10.0, 'prev_3m'), 'prev_3m'), 'margin')!.limits, [['act_now', 'no_margin', 0, 9.5], ['act_now', 'margin_down', 1.5, 0.5], ['watch', 'margin_down', 0.5, 0.5]]);
    // −1% ≤ 0 → Act now without a comparison: the zero line, you = the margin
    expectLimits(one(detail('margin', 'act_now', 'no_margin', MARGIN(-1, null, 'none'), 'none'), 'margin')!.limits, [['act_now', 'no_margin', 0, -1]]);
  });

  it('comparison missing: the "up" lines are left out, the share lines stay', () => {
    const coll = one(detail('collections', 'watch', 'overdue_share', COLL(65, null, 'none', 3000000, 10000000), 'none'), 'collections');
    expect(coll!.vital.why).toEqual({ code: 'overdue_share', basis: 'none', percent: 30 });
    expectLimits(coll!.limits, [['act_now', 'overdue_share', 50, 30], ['watch', 'overdue_share', 25, 30]]);
    const stock = one(detail('stock', 'healthy', 'none', STOCK(72, null, 'none', 500000, 10000000), 'none'), 'stock');
    expect(stock!.vital.why).toEqual({ code: 'stock_ok', basis: 'none', pace: 'unknown' });
    expectLimits(stock!.limits, [['act_now', 'unsold_share', 25, 5], ['watch', 'unsold_share', 10, 5]]);
  });

  it('a comparison of 0 is not above 0: no "up" lines', () => {
    const d = one(detail('collections', 'watch', 'overdue_share', COLL(65, 0, 'prev_3m', 3000000, 10000000), 'prev_3m'), 'collections');
    expect(d!.limits.map((l) => l.test)).toEqual(['overdue_share', 'overdue_share']);
  });

  it('a total of 0: the share is 0%, as metrics.rate_vitals rates it; the "up" lines stay', () => {
    // no open customer bills: 0 of 0 → 0% · 45 vs 50 days = −10%
    const coll = one(detail('collections', 'healthy', 'none', COLL(45, 50, 'last_year', 0, 0), 'last_year'), 'collections');
    expectLimits(coll!.limits, [['act_now', 'overdue_share', 50, 0], ['watch', 'overdue_share', 25, 0], ['act_now', 'debtor_days_up', 30, -10], ['watch', 'debtor_days_up', 15, -10]]);
    // no stock value → 0% · 60 vs 50 days = +20%, exactly on the Watch limit (Healthy)
    const stock = one(detail('stock', 'healthy', 'none', STOCK(60, 50, 'prev_3m', 0, 0), 'prev_3m'), 'stock');
    expectLimits(stock!.limits, [['act_now', 'unsold_share', 25, 0], ['watch', 'unsold_share', 10, 0], ['act_now', 'stock_days_up', 40, 20], ['watch', 'stock_days_up', 20, 20]]);
  });

  it('a total of 0 with a part above 0 is still 0% (the server multiplies the part by 0)', () => {
    // 30,00,000 overdue of an ageing total of 0 → overdue_pct = 30,00,000 × 0 = 0 (Healthy)
    const coll = one(detail('collections', 'healthy', 'none', COLL(45, 50, 'last_year', 3000000, 0), 'last_year'), 'collections');
    expectLimits(coll!.limits, [['act_now', 'overdue_share', 50, 0], ['watch', 'overdue_share', 25, 0], ['act_now', 'debtor_days_up', 30, -10], ['watch', 'debtor_days_up', 15, -10]]);
    const stock = one(detail('stock', 'healthy', 'none', STOCK(60, 50, 'prev_3m', 500000, 0), 'prev_3m'), 'stock');
    expectLimits(stock!.limits, [['act_now', 'unsold_share', 25, 0], ['watch', 'unsold_share', 10, 0], ['act_now', 'stock_days_up', 40, 20], ['watch', 'stock_days_up', 20, 20]]);
  });

  it('a share exactly on its limit gives you = the limit', () => {
    // 25,00,000 × 100 / 1,00,00,000 = 25, on the Watch limit (Healthy: the milder rating)
    const d = one(detail('collections', 'healthy', 'none', COLL(60, 60, 'prev_3m', 2500000, 10000000), 'prev_3m'), 'collections');
    expectLimits(d!.limits, [['act_now', 'overdue_share', 50, 25], ['watch', 'overdue_share', 25, 25], ['act_now', 'debtor_days_up', 30, 0], ['watch', 'debtor_days_up', 15, 0]]);
  });
});

// ------------------------------------------------------------------------------------------- null answers

describe('toVitalDetail: null', () => {
  it.each([
    ['null (no access)', null],
    ['undefined', undefined],
    ['a list', [COLL_WATCH()]],
    ['a string', 'collections'],
    ['a number', 0],
  ])('%s → null', (_name, json) => {
    expect(one(json, 'collections')).toBeNull();
  });

  it('another vital → null', () => {
    expect(one(COLL_WATCH(), 'stock')).toBeNull();
    expect(one(STOCK_OK(), 'collections')).toBeNull();
  });

  it.each([[2], [0], ['1'], [null]])('method_version %p → null', (v) => {
    expect(one({ ...COLL_WATCH(), method_version: v }, 'collections')).toBeNull();
  });

  it('a method_version other than 1 hides an unrated vital too', () => {
    expect(one({ ...COLL_WATCH(), status: 'being_checked', rating: null, points: null, method_version: 2 }, 'collections')).toBeNull();
  });

  it.each<[string, J]>([
    ['status missing', { status: undefined }],
    ['rating unknown', { rating: 'good' }],
    ['points not a number', { points: '15' }],
    ['figures not an object', { figures: null }],
    ['main figure missing', { figures: { overdue_receivables: f(3000000), receivables_ageing: f(10000000) } }],
    ['main figure value null', { figures: COLL(null as unknown as number, 60, 'prev_3m', 3000000, 10000000) }],
    ['as_of_date missing', { as_of_date: null }],
    ['rated Watch for an overdue share whose total is 0 (the server rates that 0%)', { figures: COLL(65, 60, 'prev_3m', 3000000, 0) }],
    ['max_points not a number', { max_points: null }],
    ['business_type unknown', { business_type: 'wholesaler' }],
    ['may_change_type not a boolean', { may_change_type: 'true' }],
    ['range present but malformed', { range: { ...RANGES.collections, low: '38' } }],
    ['range unit unknown', { range: { ...RANGES.collections, unit: 'weeks' } }],
  ])('malformed (%s) → null', (_name, over) => {
    expect(one({ ...COLL_WATCH(), ...over }, 'collections')).toBeNull();
  });
});

// ------------------------------------------------------------------------------------------- not rated (AC-10)

describe('toVitalDetail: a vital that is not rated gives its reason only (AC-10)', () => {
  const sent = (status: string, reason: string | null): J => ({
    ...COLL_WATCH(),
    status,
    reason,
    rating: null,
    points: null,
    test: null,
    comparison_basis: null,
    figures: {},
    as_of_date: null,
    // The server should send none of these for an unrated vital; the page must drop them even if it does.
    history: HISTORY,
    range: RANGES.collections,
    answer: 'right',
    rule: 'The collections rule as the accountant reviews it.',
    limits: LIMITS,
  });

  it.each([
    ['not_enough_data', 'G1_bills_not_usable', 'customer_bills'],
    ['being_checked', null, 'being_checked'],
    ['being_checked', 'too_old', 'waiting_for_tally'],
    ['pending', null, 'updating'],
    ['not_applicable', 'cash_only', 'cash_only'],
    ['not_certified', null, 'not_enough'],
    ['no_data', 'no_consent', 'not_enough'],
  ])('%s / %s → why %s; no figure, limits, history, range, answer, date or rule', (status, reason, code) => {
    const d = one(sent(status, reason), 'collections');
    expect(d).not.toBeNull();
    expect(d!.vital).toEqual({ key: 'collections', rating: null, points: null, figure: null, why: { code } });
    expect(d!.limits).toEqual([]);
    expect(d!.history).toEqual([]);
    expect(d!.range).toBeNull();
    expect(d!.answer).toBeNull();
    expect(d!.asOf).toBeNull();
    expect(d!.rule).toBe('');
  });

  it('a rated-looking as_of_date sent with an unrated vital is dropped too', () => {
    const d = one({ ...sent('being_checked', null), as_of_date: D }, 'collections');
    expect(d!.asOf).toBeNull();
    expect(d!.history).toEqual([]);
  });

  it('the business type still comes through, so the page can be left without a range', () => {
    const d = one(sent('pending', null), 'collections');
    expect(d!.businessType).toBe('distributor');
  });
});

// ------------------------------------------------------------------------------------------- history (AC-11)

describe('toVitalDetail: history (AC-11)', () => {
  it('is sorted by date whatever order the server sent', () => {
    const history = [HISTORY[2], HISTORY[0], HISTORY[1]];
    expect(one({ ...COLL_WATCH(), history }, 'collections')!.history).toEqual(HISTORY);
  });

  it('leaves out null and malformed entries, never as 0', () => {
    const history = [
      { date: '2026-11-30', value: 42 },
      { date: '2026-09-30', value: null },
      { date: '2026-08-31', value: '38' },
      { date: 20261031, value: 40 },
      { value: 41 },
      { date: '2026-07-31' },
      'x',
      null,
      [D, 45],
      { date: D, value: 45 },
      { date: '2026-06-30', value: Number.NaN },
    ];
    expect(one({ ...COLL_WATCH(), history }, 'collections')!.history).toEqual([
      { date: '2026-11-30', value: 42 },
      { date: D, value: 45 },
    ]);
  });

  it('keeps 0 and negative values (a real figure)', () => {
    const history = [{ date: '2026-10-31', value: -1.5 }, { date: '2026-11-30', value: 0 }, { date: D, value: 9.2 }];
    expect(one({ ...MARGIN_WATCH(), history }, 'margin')!.history).toEqual(history);
  });

  it('an empty history is empty; the last entry is today\'s when its date is the as-of date', () => {
    expect(one({ ...COLL_WATCH(), history: [] }, 'collections')!.history).toEqual([]);
    const h = one(COLL_WATCH(), 'collections')!.history;
    expect(h.at(-1)).toEqual({ date: D, value: 45 });
  });

  it('a single value comes through (the page decides there is no chart)', () => {
    expect(one({ ...COLL_WATCH(), history: [{ date: D, value: 45 }] }, 'collections')!.history).toEqual([{ date: D, value: 45 }]);
  });
});
