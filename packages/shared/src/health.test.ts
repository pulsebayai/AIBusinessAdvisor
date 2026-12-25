/**
 * 05b step 1 — the health section's logic (AC-3 to AC-8): rows of `metrics.health_vitals` and `metrics.health_score`
 * (05a, merged) → what the Today section shows. Pure, no texts: `why` is a code plus the numbers its sentence needs.
 *
 * Contract (plan-05b "Interfaces (PR-A)", literal):
 *   VITALS = ['cash','margin','collections','stock'].
 *   toHealth(vitalRows, scoreRows) → Health | null; null when no vital is rated, or a row is missing or malformed.
 *   Health = { vitals (4, VITALS order), score: { value, band, previous: { value, date } | null } | null, rated, needed,
 *              provisional, heldBy, mismatch, asOf }.
 *   mismatch = the points do not give the score: round(sum × 100 / (rated × 25)); then score is null.
 *   heldBy = the vitals at Act now, only when the score is 75 or more.
 * Every expected number is worked out by hand in the comment beside it. The limits come from
 * packages/metrics/r1-health.yaml (method version 1) and are the ones `metrics.rate_vitals` applies.
 * Choices where the plan is silent (tester, 2026-12-25): `asOf` is the rated vitals' `as_of_date`; status `no_data`
 * reads `not_enough` (only `being_checked` reads "being checked"); `supplier_bills_unknown` reads `not_enough`; an
 * unknown test name on a rated vital keeps the section and reads `not_enough`; 3 rated vitals with no score from the
 * server is a mismatch (the data changed between the two answers).
 */
import { VITALS, toHealth } from './health';

type Fig = { value: number | null; cmp: number | null; basis: string | null; version: number };
type VitalRow = {
  vital: string;
  status: string;
  reason: string | null;
  rating: string | null;
  points: number | null;
  test: string | null;
  comparison_basis: string | null;
  figures: Record<string, unknown>;
  method_version: number;
  certification: string | null;
  as_of_date: string | null;
  source_as_of: string | null;
};
type ScoreRow = {
  score: number | null;
  band: string | null;
  rated: number;
  needed: number;
  method_version: number;
  previous_score: number | null;
  previous_date: string | null;
};

const run = (v: unknown, s: unknown) =>
  toHealth(v as Parameters<typeof toHealth>[0], s as Parameters<typeof toHealth>[1]);

const D = '2026-12-24';
const SRC = '2026-12-24T12:00:00+00:00';
const PTS: Record<string, number> = { healthy: 25, watch: 15, act_now: 5 };

const f = (value: number | null, cmp: number | null = null, basis = 'none'): Fig => ({ value, cmp, basis, version: 1 });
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

const rated = (vital: string, rating: string, test: string, figures: Record<string, unknown>, basis: string): VitalRow => ({
  vital,
  status: 'rated',
  reason: null,
  rating,
  points: PTS[rating],
  test,
  comparison_basis: basis,
  figures,
  method_version: 1,
  certification: 'provisional',
  as_of_date: D,
  source_as_of: SRC,
});
const hidden = (vital: string, status: string, reason: string | null = null): VitalRow => ({
  vital,
  status,
  reason,
  rating: null,
  points: null,
  test: null,
  comparison_basis: null,
  figures: {},
  method_version: 1,
  certification: 'provisional',
  as_of_date: null,
  source_as_of: null,
});

/** All four Healthy, each by hand:
 * cash ₹47,73,349.71 ≥ 1.5 × (10,00,000 + 5,00,000) = 22,50,000 · margin 9.2 vs 9.0 (+0.2, steady) ·
 * collections 10% overdue, 65 vs 60 days (+8.3%) · stock 5% unsold, 72 vs 80 days (−10%). */
const OK = {
  cash: () => rated('cash', 'healthy', 'none', CASH(4773349.71, 1000000, 500000, 0), 'none'),
  margin: () => rated('margin', 'healthy', 'none', MARGIN(9.2, 9.0, 'last_year'), 'last_year'),
  collections: () => rated('collections', 'healthy', 'none', COLL(65, 60, 'prev_3m', 1000000, 10000000), 'prev_3m'),
  stock: () => rated('stock', 'healthy', 'none', STOCK(72, 80, 'prev_3m', 500000, 10000000), 'prev_3m'),
};
const healthy = (): VitalRow[] => [OK.cash(), OK.margin(), OK.collections(), OK.stock()];
const swap = (row: VitalRow, rows = healthy()) => rows.map((r) => (r.vital === row.vital ? row : r));
const score = (over: Partial<ScoreRow> = {}): ScoreRow => ({
  score: 100,
  band: 'healthy',
  rated: 4,
  needed: 3,
  method_version: 1,
  previous_score: null,
  previous_date: null,
  ...over,
});

/** One vital's `why` when the others stay Healthy (score row made consistent by hand in each case). */
function whyOf(row: VitalRow, s: ScoreRow) {
  const h = run(swap(row), [s]);
  expect(h).not.toBeNull();
  return h!.vitals.find((v) => v.key === row.vital)!;
}
/** Score rows for one vital changed and three Healthy: 4 rated → 75 + points; the score equals the sum. */
const withOne = (rating: string) => {
  const sum = 75 + PTS[rating];
  return score({ score: sum, band: rating === 'healthy' ? 'healthy' : 'fair' });
};
/** One vital not rated, three Healthy: 3 × 25 = 75 → 75 × 100 / 75 = 100. */
const threeHealthy = score({ score: 100, band: 'healthy', rated: 3 });

describe('VITALS', () => {
  it('is the four vitals in the fixed order', () => {
    expect(VITALS).toEqual(['cash', 'margin', 'collections', 'stock']);
  });
});

describe('toHealth: what passes through', () => {
  it('gives four rated tiles in order, with figure kinds, points, the score and the date', () => {
    const h = run(healthy(), [score()])!;
    expect(h.vitals.map((v) => v.key)).toEqual(['cash', 'margin', 'collections', 'stock']);
    expect(h.vitals.map((v) => v.rating)).toEqual(['healthy', 'healthy', 'healthy', 'healthy']);
    expect(h.vitals.map((v) => v.points)).toEqual([25, 25, 25, 25]);
    expect(h.vitals.map((v) => v.figure)).toEqual([
      { kind: 'rupees', value: 4773349.71 },
      { kind: 'percent', value: 9.2 },
      { kind: 'days', value: 65 },
      { kind: 'days', value: 72 },
    ]);
    expect(h.score).toEqual({ value: 100, band: 'healthy', previous: null });
    expect(h.rated).toBe(4);
    expect(h.needed).toBe(3);
    expect(h.heldBy).toEqual([]);
    expect(h.mismatch).toBe(false);
    expect(h.asOf).toBe(D);
  });

  it('puts the vitals in the fixed order whatever order the rows come in', () => {
    const rows = healthy();
    const h = run([rows[3], rows[1], rows[0], rows[2]], [score()])!;
    expect(h.vitals.map((v) => v.key)).toEqual([...VITALS]);
  });

  it('is provisional while the rules are only provisional, and not once certified (AC-8)', () => {
    expect(run(healthy(), [score()])!.provisional).toBe(true);
    const certified = healthy().map((r) => ({ ...r, certification: 'certified' }));
    expect(run(certified, [score()])!.provisional).toBe(false);
  });

  it('gives last month only when the server gives one (AC-6)', () => {
    const rows = healthy();
    expect(run(rows, [score({ previous_score: 95, previous_date: '2026-11-30' })])!.score).toEqual({
      value: 100,
      band: 'healthy',
      previous: { value: 95, date: '2026-11-30' },
    });
    expect(run(rows, [score({ previous_score: null, previous_date: null })])!.score!.previous).toBeNull();
  });

  it('a negative cash figure is shown as it is, never as 0', () => {
    const row = rated('cash', 'act_now', 'no_cash', CASH(-5000, 0, 0, 0), 'none');
    expect(whyOf(row, withOne('act_now')).figure).toEqual({ kind: 'rupees', value: -5000 });
  });
});

describe('cash (AC-8: from the books, no comparison)', () => {
  it('no money: no_cash', () => {
    const row = rated('cash', 'act_now', 'no_cash', CASH(0, 4709245, 1290396, 630000), 'none');
    expect(whyOf(row, withOne('act_now')).why).toMatchObject({ code: 'no_cash' });
  });

  it('short of the bills: cash and what is due after unmatched payments', () => {
    // due = 47,09,245 + 12,90,396 − 6,30,000 = 53,69,641 > cash 47,73,349.71 → Act now
    const row = rated('cash', 'act_now', 'short_of_bills', CASH(4773349.71, 4709245, 1290396, 630000), 'none');
    const v = whyOf(row, withOne('act_now'));
    expect(v.why).toMatchObject({ code: 'short_of_bills', cash: 4773349.71, due: 5369641 });
    expect(v.rating).toBe('act_now');
    expect(v.points).toBe(5);
  });

  it('close to the bills: what is due before unmatched payments', () => {
    // due before = 20,00,000 + 15,00,000 = 35,00,000; × 1.5 = 52,50,000 > cash; after 2,00,000 = 33,00,000 ≤ cash → Watch
    const row = rated('cash', 'watch', 'close_to_bills', CASH(4773349.71, 2000000, 1500000, 200000), 'none');
    expect(whyOf(row, withOne('watch')).why).toMatchObject({ code: 'close_to_bills', due: 3500000 });
  });

  it('enough: cash_ok', () => {
    expect(whyOf(OK.cash(), score()).why).toMatchObject({ code: 'cash_ok' });
  });
});

describe('margin (AC-8: steady is not "good")', () => {
  it('zero or below: no_margin, even without a comparison', () => {
    const row = rated('margin', 'act_now', 'no_margin', MARGIN(-1.5, null, 'none'), 'none');
    const v = whyOf(row, withOne('act_now'));
    expect(v.why).toMatchObject({ code: 'no_margin' });
    expect(v.figure).toEqual({ kind: 'percent', value: -1.5 });
  });

  it('down 1.8 points on last year (Act now)', () => {
    // 11 − 9.2 = 1.8 > 1.5
    const row = rated('margin', 'act_now', 'margin_down', MARGIN(9.2, 11, 'last_year'), 'last_year');
    expect(whyOf(row, withOne('act_now')).why).toEqual({ code: 'margin_down', basis: 'last_year', points: expect.closeTo(1.8, 6) });
  });

  it('down 0.8 points on the last 3 months (Watch)', () => {
    // 10 − 9.2 = 0.8: more than 0.5, not more than 1.5
    const row = rated('margin', 'watch', 'margin_down', MARGIN(9.2, 10, 'prev_3m'), 'prev_3m');
    expect(whyOf(row, withOne('watch')).why).toEqual({ code: 'margin_down', basis: 'prev_3m', points: expect.closeTo(0.8, 6) });
  });

  it.each([
    ['down exactly 0.5', 9.5, 10, 'prev_3m'],
    ['up exactly 0.5', 10.5, 10, 'last_year'],
    ['up 0.25', 10.25, 10, 'last_year'],
    ['no change', 9.2, 9.2, 'prev_3m'],
  ])('%s is steady', (_name, gm, cmp, basis) => {
    const row = rated('margin', 'healthy', 'none', MARGIN(gm, cmp, basis), basis);
    expect(whyOf(row, score()).why).toEqual({ code: 'margin_steady', basis });
  });

  it('up more than 0.5 is up, with the points', () => {
    const a = rated('margin', 'healthy', 'none', MARGIN(10.75, 10, 'last_year'), 'last_year');
    expect(whyOf(a, score()).why).toEqual({ code: 'margin_up', basis: 'last_year', points: 0.75 });
    const b = rated('margin', 'healthy', 'none', MARGIN(10, 9.2, 'prev_3m'), 'prev_3m');
    expect(whyOf(b, score()).why).toEqual({ code: 'margin_up', basis: 'prev_3m', points: expect.closeTo(0.8, 6) });
  });
});

describe('collections', () => {
  it('overdue share (Act now): 55,00,000 of 1,00,00,000 = 55%', () => {
    const row = rated('collections', 'act_now', 'overdue_share', COLL(65, 48, 'prev_3m', 5500000, 10000000), 'prev_3m');
    expect(whyOf(row, withOne('act_now')).why).toMatchObject({ code: 'overdue_share', percent: expect.closeTo(55, 6) });
  });

  it('overdue share without a comparison still reads as a share (Watch, 30%)', () => {
    const row = rated('collections', 'watch', 'overdue_share', COLL(65, null, 'none', 3000000, 10000000), 'none');
    expect(whyOf(row, withOne('watch')).why).toMatchObject({ code: 'overdue_share', percent: expect.closeTo(30, 6) });
  });

  it('debtor days up: 65 vs 48 = +35.42% (Act now), on last year', () => {
    const row = rated('collections', 'act_now', 'debtor_days_up', COLL(65, 48, 'last_year', 1000000, 10000000), 'last_year');
    expect(whyOf(row, withOne('act_now')).why).toEqual({
      code: 'debtor_days_up',
      basis: 'last_year',
      percent: expect.closeTo(35.4167, 3),
    });
  });

  it.each([
    // [name, days, before, basis, pace]
    ['−10% is about as fast', 72, 80, 'prev_3m', 'same'],
    ['exactly −15% is about as fast (more than 15% reads faster)', 34, 40, 'prev_3m', 'same'],
    ['−15.25% is faster', 33.9, 40, 'last_year', 'faster'],
    ['−25% is faster', 30, 40, 'last_year', 'faster'],
    ['+10% (under the Watch limit) is about as fast', 44, 40, 'prev_3m', 'same'],
  ])('%s', (_name, dd, cmp, basis, pace) => {
    const row = rated('collections', 'healthy', 'none', COLL(dd, cmp, basis, 1000000, 10000000), basis);
    expect(whyOf(row, score()).why).toEqual({ code: 'collections_ok', basis, pace });
  });

  it('without a comparison the pace is unknown', () => {
    const row = rated('collections', 'healthy', 'none', COLL(65, null, 'none', 1000000, 10000000), 'none');
    expect(whyOf(row, score()).why).toEqual({ code: 'collections_ok', basis: 'none', pace: 'unknown' });
  });
});

describe('stock', () => {
  it('unsold share (Act now): 30,00,000 of 1,00,00,000 = 30%', () => {
    const row = rated('stock', 'act_now', 'unsold_share', STOCK(72, 80, 'prev_3m', 3000000, 10000000), 'prev_3m');
    expect(whyOf(row, withOne('act_now')).why).toMatchObject({ code: 'unsold_share', percent: expect.closeTo(30, 6) });
  });

  it('stock days up: 72.5 vs 50 = +45% (Act now), on last year', () => {
    const row = rated('stock', 'act_now', 'stock_days_up', STOCK(72.5, 50, 'last_year', 500000, 10000000), 'last_year');
    expect(whyOf(row, withOne('act_now')).why).toEqual({ code: 'stock_days_up', basis: 'last_year', percent: expect.closeTo(45, 6) });
  });

  it.each([
    ['−10% is about as fast', 72, 80, 'prev_3m', 'same'],
    ['exactly −20% is about as fast (more than 20% reads faster)', 40, 50, 'prev_3m', 'same'],
    ['−22% is faster', 39, 50, 'last_year', 'faster'],
    ['−15% (a debtor limit, not a stock one) is about as fast', 42.5, 50, 'prev_3m', 'same'],
  ])('%s', (_name, sd, cmp, basis, pace) => {
    const row = rated('stock', 'healthy', 'none', STOCK(sd, cmp, basis, 500000, 10000000), basis);
    expect(whyOf(row, score()).why).toEqual({ code: 'stock_ok', basis, pace });
  });

  it('without a comparison the pace is unknown', () => {
    const row = rated('stock', 'healthy', 'none', STOCK(72, null, 'none', 500000, 10000000), 'none');
    expect(whyOf(row, score()).why).toEqual({ code: 'stock_ok', basis: 'none', pace: 'unknown' });
  });
});

describe('not rated (AC-7): status and reason → why, with no figure, rating or points', () => {
  it.each([
    ['cash', 'being_checked', 'check_failed', 'being_checked'],
    ['cash', 'being_checked', 'replica_untrusted', 'being_checked'],
    ['stock', 'being_checked', 'unknown_area', 'being_checked'],
    ['cash', 'being_checked', 'too_old', 'waiting_for_tally'],
    ['margin', 'pending', null, 'updating'],
    ['collections', 'not_applicable', 'G1_no_credit_sales', 'cash_only'],
    ['margin', 'not_enough_data', 'no_comparison', 'no_comparison'],
    ['cash', 'not_enough_data', 'supplier_due_dates', 'supplier_due_dates'],
    ['cash', 'not_enough_data', 'untracked_suppliers', 'untracked_suppliers'],
    ['collections', 'not_enough_data', 'G1_too_few_due_dates', 'customer_bills'],
    ['collections', 'not_enough_data', 'G1_untracked_customers', 'customer_bills'],
    ['collections', 'not_enough_data', 'G1_bills_not_usable', 'customer_bills'],
    ['margin', 'not_enough_data', 'G4_cost_coverage_low', 'item_costs'],
    ['stock', 'not_enough_data', 'G3_negative_stock', 'item_costs'],
    ['stock', 'not_enough_data', 'G4_not_checked', 'item_costs'],
    ['margin', 'not_enough_data', 'no_value', 'not_enough'],
    ['cash', 'not_enough_data', 'supplier_bills_unknown', 'not_enough'],
    ['cash', 'no_data', 'no_consent', 'not_enough'],
    ['stock', 'not_certified', null, 'not_enough'],
    // Unknown codes never reach the screen as codes.
    ['margin', 'not_enough_data', 'brand_new_reason', 'not_enough'],
    ['margin', 'not_enough_data', null, 'not_enough'],
    ['margin', 'brand_new_status', null, 'not_enough'],
    ['margin', 'constructor', 'toString', 'not_enough'],
  ])('%s · %s · %s → %s', (vital, status, reason, code) => {
    const v = whyOf(hidden(vital, status, reason), threeHealthy);
    expect(v.why).toEqual({ code });
    expect(v.rating).toBeNull();
    expect(v.points).toBeNull();
    expect(v.figure).toBeNull();
  });

  it('an unknown test on a rated vital reads not_enough, never the code', () => {
    const row = rated('stock', 'watch', 'brand_new_test', STOCK(72, 80, 'prev_3m', 500000, 10000000), 'prev_3m');
    expect(whyOf(row, withOne('watch')).why).toEqual({ code: 'not_enough' });
  });
});

describe('score (AC-3 to AC-5)', () => {
  // Cash Act now 5 + margin Healthy 25 + collections Watch 15 + stock Healthy 25 = 70; 70 × 100 / 100 = 70.
  const mixed = () => [
    rated('cash', 'act_now', 'short_of_bills', CASH(4773349.71, 4709245, 1290396, 630000), 'none'),
    OK.margin(),
    rated('collections', 'watch', 'overdue_share', COLL(65, 60, 'prev_3m', 3000000, 10000000), 'prev_3m'),
    OK.stock(),
  ];

  it('70 of 100, Fair, up from 65 on 30 Nov; not held (below 75)', () => {
    const h = run(mixed(), [score({ score: 70, band: 'fair', previous_score: 65, previous_date: '2026-11-30' })])!;
    expect(h.score).toEqual({ value: 70, band: 'fair', previous: { value: 65, date: '2026-11-30' } });
    expect(h.vitals.map((v) => v.points)).toEqual([5, 25, 15, 25]);
    expect(h.heldBy).toEqual([]);
    expect(h.mismatch).toBe(false);
  });

  it('passes the band through: 5 + 5 + 15 + 15 = 40, Needs attention', () => {
    const rows = [
      rated('cash', 'act_now', 'no_cash', CASH(0, 0, 0, 0), 'none'),
      rated('margin', 'act_now', 'margin_down', MARGIN(9.2, 11, 'last_year'), 'last_year'),
      rated('collections', 'watch', 'overdue_share', COLL(65, 60, 'prev_3m', 3000000, 10000000), 'prev_3m'),
      rated('stock', 'watch', 'unsold_share', STOCK(72, 80, 'prev_3m', 1500000, 10000000), 'prev_3m'),
    ];
    expect(run(rows, [score({ score: 40, band: 'needs_attention' })])!.score).toEqual({
      value: 40,
      band: 'needs_attention',
      previous: null,
    });
  });

  it('held at Fair (AC-5): cash Act now 5 + 3 × 25 = 80 → heldBy cash', () => {
    const rows = swap(rated('cash', 'act_now', 'short_of_bills', CASH(4773349.71, 4709245, 1290396, 630000), 'none'));
    const h = run(rows, [score({ score: 80, band: 'fair' })])!;
    expect(h.score).toEqual({ value: 80, band: 'fair', previous: null });
    expect(h.heldBy).toEqual(['cash']);
  });

  it('held at Fair names the vital that is at Act now (margin)', () => {
    const rows = swap(rated('margin', 'act_now', 'margin_down', MARGIN(9.2, 11, 'last_year'), 'last_year'));
    expect(run(rows, [score({ score: 80, band: 'fair' })])!.heldBy).toEqual(['margin']);
  });

  it('not held below 75: stock Act now 5 + 25 + 25 over 3 rated = 55 × 100 / 75 = 73.3 → 73', () => {
    const rows = [
      OK.cash(),
      hidden('margin', 'not_enough_data', 'no_comparison'),
      OK.collections(),
      rated('stock', 'act_now', 'unsold_share', STOCK(72, 80, 'prev_3m', 3000000, 10000000), 'prev_3m'),
    ];
    const h = run(rows, [score({ score: 73, band: 'fair', rated: 3 })])!;
    expect(h.score!.value).toBe(73);
    expect(h.heldBy).toEqual([]);
    expect(h.rated).toBe(3);
  });

  it('scales over the rated vitals and rounds: 25 + 25 + 15 over 3 = 65 × 100 / 75 = 86.7 → 87', () => {
    const rows = [
      OK.cash(),
      OK.margin(),
      rated('collections', 'watch', 'overdue_share', COLL(65, 60, 'prev_3m', 3000000, 10000000), 'prev_3m'),
      hidden('stock', 'being_checked', 'check_failed'),
    ];
    const good = run(rows, [score({ score: 87, band: 'healthy', rated: 3 })])!;
    expect(good.mismatch).toBe(false);
    expect(good.score!.value).toBe(87);
    const floored = run(rows, [score({ score: 86, band: 'healthy', rated: 3 })])!;
    expect(floored.mismatch).toBe(true);
    expect(floored.score).toBeNull();
  });

  it('15 + 15 + 5 over 3 = 35 × 100 / 75 = 46.7 → 47 adds up', () => {
    const rows = [
      rated('cash', 'watch', 'close_to_bills', CASH(4773349.71, 2000000, 1500000, 200000), 'none'),
      rated('margin', 'watch', 'margin_down', MARGIN(9.2, 10, 'prev_3m'), 'prev_3m'),
      rated('collections', 'act_now', 'overdue_share', COLL(65, 60, 'prev_3m', 5500000, 10000000), 'prev_3m'),
      hidden('stock', 'pending'),
    ];
    const h = run(rows, [score({ score: 47, band: 'needs_attention', rated: 3 })])!;
    expect(h.mismatch).toBe(false);
    expect(h.score).toEqual({ value: 47, band: 'needs_attention', previous: null });
  });

  it('a score that the points do not give is a mismatch: no score, nobody held (AC-3)', () => {
    const h = run(healthy(), [score({ score: 90, band: 'healthy', previous_score: 80, previous_date: '2026-11-30' })])!;
    expect(h.mismatch).toBe(true);
    expect(h.score).toBeNull();
    expect(h.heldBy).toEqual([]);
    expect(h.vitals.map((v) => v.rating)).toEqual(['healthy', 'healthy', 'healthy', 'healthy']);
  });

  it('3 vitals rated but no score from the server (data changed between the answers) is a mismatch', () => {
    const rows = swap(hidden('stock', 'pending'));
    const h = run(rows, [score({ score: null, band: null, rated: 2 })])!;
    expect(h.mismatch).toBe(true);
    expect(h.score).toBeNull();
  });

  it('fewer than needed (AC-4): no score, how many are rated and how many are needed, not a mismatch', () => {
    const rows = [OK.cash(), hidden('margin', 'not_enough_data', 'no_comparison'), OK.collections(), hidden('stock', 'pending')];
    const h = run(rows, [score({ score: null, band: null, rated: 2, needed: 3 })])!;
    expect(h.score).toBeNull();
    expect(h.mismatch).toBe(false);
    expect(h.rated).toBe(2);
    expect(h.needed).toBe(3);
    expect(h.heldBy).toEqual([]);
    expect(h.asOf).toBe(D);
  });

  it('one rated vital is still a section (AC-1)', () => {
    const rows = [OK.cash(), hidden('margin', 'pending'), hidden('collections', 'pending'), hidden('stock', 'pending')];
    const h = run(rows, [score({ score: null, band: null, rated: 1 })])!;
    expect(h).not.toBeNull();
    expect(h.rated).toBe(1);
    expect(h.vitals.map((v) => v.why.code)).toEqual(['cash_ok', 'updating', 'updating', 'updating']);
  });
});

describe('null: nothing to show (AC-2)', () => {
  const noScore = score({ score: null, band: null, rated: 0 });

  it('no rows (not a member, sales staff)', () => {
    expect(run([], [])).toBeNull();
    expect(run([], [score()])).toBeNull();
  });

  it('no vital rated', () => {
    expect(run(VITALS.map((v) => hidden(v, 'not_certified')), [noScore])).toBeNull();
    expect(run(VITALS.map((v) => hidden(v, 'being_checked', 'too_old')), [noScore])).toBeNull();
  });

  it('a vital row missing, or twice', () => {
    expect(run(healthy().slice(1), [score({ score: 100, rated: 3 })])).toBeNull();
    expect(run([...healthy(), OK.cash()], [score()])).toBeNull();
  });

  it('no score row, or two', () => {
    expect(run(healthy(), [])).toBeNull();
    expect(run(healthy(), [score(), score()])).toBeNull();
  });

  it.each([
    ['rated without points', { ...OK.cash(), points: null }],
    ['an unknown rating', { ...OK.cash(), rating: 'great' }],
    ['rated without its main figure', { ...OK.cash(), figures: { payables_overdue: f(1) } }],
    ['rated with a figure that is not a number', { ...OK.margin(), figures: MARGIN('x' as unknown as number, 9, 'last_year') }],
    ['rated with a null figure', { ...OK.stock(), figures: STOCK(null as unknown as number, 80, 'prev_3m', 1, 10) }],
  ])('a malformed row: %s', (_name, row) => {
    expect(run(swap(row as VitalRow), [score()])).toBeNull();
  });

  it('answers that are not lists', () => {
    expect(run(null, [score()])).toBeNull();
    expect(run(healthy(), null)).toBeNull();
    expect(run({ data: healthy() }, [score()])).toBeNull();
  });
});

// ---------------------------------------------------------------- review fixes (tester, 2026-12-25)

describe('method version (review): the texts here follow method version 1 only', () => {
  // The limits behind every sentence (0.5 points steady, 15% / 20% faster, 25 points) are version 1's. A row of any
  // other version, rated or not, vital or score, hides the section rather than read a new rule with old words.
  it.each<[string, unknown]>([
    ['2', 2],
    ['0', 0],
    ['null', null],
    ['the string "1"', '1'],
  ])('a rated vital row of version %s → null', (_name, version) => {
    expect(run(swap({ ...OK.margin(), method_version: version as number }), [score()])).toBeNull();
  });

  it('an unrated vital row of version 2 → null, even with the other three rated', () => {
    const rows = swap({ ...hidden('stock', 'pending'), method_version: 2 });
    expect(run(rows, [threeHealthy])).toBeNull();
    // Control: the same rows at version 1 give the section.
    expect(run(swap(hidden('stock', 'pending')), [threeHealthy])).not.toBeNull();
  });

  it.each<[string, unknown]>([
    ['2', 2],
    ['null', null],
  ])('a score row of version %s → null', (_name, version) => {
    expect(run(healthy(), [score({ method_version: version as number })])).toBeNull();
  });

  it('a score row of version 2 without a score (fewer than needed) → null', () => {
    const rows = [OK.cash(), hidden('margin', 'pending'), hidden('collections', 'pending'), hidden('stock', 'pending')];
    expect(run(rows, [score({ score: null, band: null, rated: 1, method_version: 2 })])).toBeNull();
  });
});

describe('band (review): the band must follow from the vitals shown, else mismatch', () => {
  // Expected band = healthy when score >= 75 and no vital at Act now; fair when score >= 50 (also >= 75 with an Act now);
  // else needs_attention. Any other band from the server means the two answers disagree: mismatch, no score.
  const actCash = () => rated('cash', 'act_now', 'short_of_bills', CASH(4773349.71, 4709245, 1290396, 630000), 'none');
  const watchColl = () => rated('collections', 'watch', 'overdue_share', COLL(65, 60, 'prev_3m', 3000000, 10000000), 'prev_3m');
  const watchMargin = () => rated('margin', 'watch', 'margin_down', MARGIN(9.2, 10, 'prev_3m'), 'prev_3m');
  const watchStock = () => rated('stock', 'watch', 'unsold_share', STOCK(72, 80, 'prev_3m', 1500000, 10000000), 'prev_3m');
  const actMargin = () => rated('margin', 'act_now', 'margin_down', MARGIN(9.2, 11, 'last_year'), 'last_year');
  const actColl = () => rated('collections', 'act_now', 'overdue_share', COLL(65, 60, 'prev_3m', 5500000, 10000000), 'prev_3m');

  /** [name, the band that follows, rows, score row]. */
  type Case = [string, string, () => VitalRow[], Partial<ScoreRow>];
  const cases: Case[] = [
    // H, H, H, Act now: 25 + 25 + 25 + 5 = 80 → held at Fair.
    ['H,H,H,Act now = 80', 'fair', () => swap(actCash()), { score: 80 }],
    // H, H, H, H = 100 → Healthy.
    ['H,H,H,H = 100', 'healthy', () => healthy(), { score: 100 }],
    // H, H, W, H: 25 + 25 + 15 + 25 = 90, no Act now → Healthy.
    ['H,H,W,H = 90', 'healthy', () => swap(watchColl()), { score: 90 }],
    // Act now 5 + H 25 + W 15 + H 25 = 70 → Fair.
    ['Act now,H,W,H = 70', 'fair', () => [actCash(), OK.margin(), watchColl(), OK.stock()], { score: 70 }],
    // H, H, W over 3: 65 × 100 / 75 = 86.7 → 87, no Act now → Healthy.
    ['H,H,W over 3 = 87', 'healthy', () => [OK.cash(), OK.margin(), watchColl(), hidden('stock', 'being_checked', 'check_failed')], { score: 87, rated: 3 }],
    // Act now 5 + W 15 + W 15 + W 15 = 50 → Fair (the lower limit is Fair).
    ['Act now,W,W,W = 50', 'fair', () => [actCash(), watchMargin(), watchColl(), watchStock()], { score: 50 }],
    // Act now, Act now, W, W: 5 + 5 + 15 + 15 = 40 → Needs attention.
    ['Act now,Act now,W,W = 40', 'needs_attention', () => [rated('cash', 'act_now', 'no_cash', CASH(0, 0, 0, 0), 'none'), actMargin(), watchColl(), watchStock()], { score: 40 }],
    // W, W, Act now over 3: 35 × 100 / 75 = 46.7 → 47 → Needs attention.
    ['W,W,Act now over 3 = 47', 'needs_attention', () => [rated('cash', 'watch', 'close_to_bills', CASH(4773349.71, 2000000, 1500000, 200000), 'none'), watchMargin(), actColl(), hidden('stock', 'pending')], { score: 47, rated: 3 }],
  ];
  const BANDS = ['healthy', 'fair', 'needs_attention'];

  it.each(cases)('%s → band %s is accepted', (_name, band, rows, over) => {
    const h = run(rows(), [score({ ...over, band })])!;
    expect(h.mismatch).toBe(false);
    expect(h.score).toEqual({ value: over.score, band, previous: null });
  });

  it.each(cases.flatMap(([name, band, rows, over]) => BANDS.filter((b) => b !== band).map((b) => [name, b, rows, over] as Case)))(
    '%s with band %s from the server → mismatch, no score',
    (_name, wrong, rows, over) => {
      const h = run(rows(), [score({ ...over, band: wrong })])!;
      expect(h).not.toBeNull();
      expect(h.mismatch).toBe(true);
      expect(h.score).toBeNull();
      expect(h.heldBy).toEqual([]);
    },
  );

  it("H,H,H,Act now = 80 with band 'healthy' → mismatch (the server's band would hide that Cash holds it at Fair)", () => {
    const h = run(swap(actCash()), [score({ score: 80, band: 'healthy' })])!;
    expect(h.mismatch).toBe(true);
    expect(h.score).toBeNull();
    expect(h.heldBy).toEqual([]);
  });
});
