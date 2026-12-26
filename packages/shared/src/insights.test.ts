/**
 * 06c PR-G step 5 — All insights, the logic (AC-5, 6, 11): rows of `metrics.insights` (06c, merged:
 * supabase/migrations/20261226000601_insight_rules.sql) → what the page lists. Pure, no texts: the sentences are
 * apps/mobile/src/features/insights/insightText.ts (tested in InsightsScreen.test.tsx and
 * tests/scripts/insight-codes.test.ts). The app never computes a figure: it keeps `figures.shown` as given.
 *
 * Contract (plan-06c "Interfaces / App", literal unless named in Choices):
 *   toInsights(rows) → Insights | null, exported from './insights' and from the package index, with the types
 *   `Insight`, `Insights`, `InsightCode`, `InsightRow` and the list `INSIGHT_CODES` (the nine codes in rank order).
 *   An unknown code is dropped.
 *
 * Choices (tester, 2026-12-25; the plan names the fields, not their shapes):
 *  I1 Insights = { watch: Insight[]; good: Insight[]; someHidden: { review: boolean; checking: boolean };
 *                  provisional: boolean; notCertified: boolean; asOf: string | null }.
 *     `asOf` (added) = the latest `as_of_date` of the rows (all rows carry the same one; "Figures to {date}").
 *  I2 Insight = { code, kind: 'watch' | 'good', shown, amount, basis, vital }:
 *       shown  = `figures.shown` as given (numbers only; a key the server stripped as null is absent);
 *       amount = the quoted certified figure: `figures.stock_unsold_90d.value` for unsold_stock,
 *                `figures.expenses_mtd.value` for expenses_up, else null;
 *       basis  = the comparison basis of the item's main figure (the first of its figures in the migration:
 *                top_supplier_share_pct, top3_customer_share_pct, net_purchases_90d, expenses_mtd, stock_unsold_90d,
 *                net_sales_90d, gross_margin_pct_90d, debtor_days, stock_days), 'last_year' | 'prev_3m', 'none' → null;
 *       vital  = the vital whose page the item links to (as the migration's item list): unsold_stock and stock_faster
 *                'stock', margin_up 'margin', collections_faster 'collections', else null.
 *     Kind and vital come from the code (the app's own table, checked against the migration in insight-codes.test.ts).
 *  I3 watch / good: rows with state `shows`, in the answer's order (the server orders by rank). A row with state
 *     `quiet` (never sent) is ignored. A known code with any other state (not `shows`, `quiet` or `unknown`) is not
 *     listed and counts as checking, never silently dropped (review N-1, 2026-12-25; stricter than the first I3).
 *     An unknown code stays dropped whatever its state (AC-11).
 *  I4 someHidden: per `unknown` row of a known code, by `hidden_reason`: `figure_not_certified`,
 *     `rating_not_certified`, `rating_limit_missing`, `card_not_certified` → review ("Some insights appear once an
 *     accountant has reviewed the rules."); any other reason, or none → checking ("Some figures are being checked, so
 *     this list may be incomplete."). Both can be true.
 *  I5 notCertified: at least one known row and every known row `unknown` with reason `not_certified` (the method is not
 *     certified for this business). Then watch and good are empty and someHidden is all false (the page shows only
 *     "Insights appear once an accountant has reviewed the rules."). A `not_certified` row beside others reads review.
 *  I6 provisional: any row says `provisional: true`.
 *  I7 A `shows` row whose text cannot be written from what was sent is not listed and counts as checking (a wrong
 *     sentence is worse than none): a needed `shown` key missing or not a finite number (shares: `share_pct`; with a
 *     comparison, `cmp_pct` and `change_points` together), amount missing for unsold_stock / expenses_up, or a basis
 *     other than last_year / prev_3m on an item whose text names the comparison (all but the shares and unsold_stock).
 *     Also (review N-2): a `shows` row without a valid `as_of_date` (missing, null, not a string, not YYYY-MM-DD, or a
 *     month outside 01-12): every listed figure must carry its "Figures to {date}".
 *  I8 null when the answer is not an array, or a row is not an object or has no string `code` / `state`.
 */
import * as shared from './index';
import { INSIGHT_CODES, toInsights } from './insights';

const AS_OF = '2026-12-24';
const SRC = '2026-12-24T12:00:00+00:00';

type Row = Record<string, unknown>;
const fig = (value: number, cmp: number | null = null, basis = cmp === null ? 'none' : 'prev_3m') => ({ value, cmp, basis, version: 1 });

const RANK: Record<string, number> = {
  supplier_share: 1, customer_share: 2, buying_ahead: 3, expenses_up: 4, unsold_stock: 5,
  sales_up: 6, margin_up: 7, collections_faster: 8, stock_faster: 9,
};
const KIND = (code: string) => (RANK[code] <= 5 ? 'watch' : 'good');

const row = (code: string, figures: Row | null, over: Row = {}): Row => ({
  rank: RANK[code] ?? 10, code, kind: KIND(code), state: 'shows', hidden_reason: null, figures, method_version: 1,
  provisional: true, as_of_date: AS_OF, source_as_of: SRC, ...over,
});

/** One `shows` row per code, figures as `metrics.insights` returns them (hand-worked cases of spec-insights.md). */
const SHOWS: Record<string, Row> = {
  // S5
  supplier_share: row('supplier_share', {
    top_supplier_share_pct: fig(72.9512, 58.04), shown: { share_pct: 73.0, cmp_pct: 58.0, change_points: 14.9 },
  }),
  // C1: shows while falling
  customer_share: row('customer_share', {
    top3_customer_share_pct: fig(61, 63, 'last_year'), shown: { share_pct: 61.0, cmp_pct: 63.0, change_points: -2.0 },
  }),
  // B2
  buying_ahead: row('buying_ahead', {
    net_purchases_90d: fig(1161000, 1000000), net_sales_90d: fig(1060000, 1000000), stock_days: fig(62.5, 50),
    shown: { purchases_change_pct: 16.1, sales_change_pct: 6.0, stock_days_change_pct: 25.0 }, health_method: 1,
  }),
  // E4
  expenses_up: row('expenses_up', { expenses_mtd: fig(125000, 100000, 'last_year'), shown: { change_pct: 25.0 } }),
  // U1
  unsold_stock: row('unsold_stock', { stock_unsold_90d: fig(330000), shown: {}, health_method: 1 }),
  sales_up: row('sales_up', { net_sales_90d: fig(1120000, 1000000, 'last_year'), shown: { change_pct: 12.0 } }),
  margin_up: row('margin_up', { gross_margin_pct_90d: fig(20.8, 20), shown: { margin_pct: 20.8, change_points: 0.8 }, health_method: 1 }),
  collections_faster: row('collections_faster', { debtor_days: fig(49.2, 60), shown: { down_pct: 18.0 }, health_method: 1 }),
  stock_faster: row('stock_faster', { stock_days: fig(39, 50), shown: { down_pct: 22.0 }, health_method: 1 }),
};
const unknown = (code: string, reason: string | null): Row => row(code, null, { state: 'unknown', hidden_reason: reason });

const run = (rows: unknown) => toInsights(rows as Parameters<typeof toInsights>[0]);
const codes = (list: { code: string }[] | undefined) => list?.map((i) => i.code);
const NONE = { review: false, checking: false };

// ---------------------------------------------------------------- the list

describe('toInsights: what the page lists (I1 to I3)', () => {
  it('is exported from the package, with the nine codes in rank order', () => {
    expect(shared.toInsights).toBe(toInsights);
    expect(shared.INSIGHT_CODES).toBe(INSIGHT_CODES);
    expect([...INSIGHT_CODES]).toEqual(Object.keys(RANK));
  });

  it('every item shown: watch then good, in the answer order, with nothing hidden', () => {
    const i = run(Object.values(SHOWS));
    expect(codes(i?.watch)).toEqual(['supplier_share', 'customer_share', 'buying_ahead', 'expenses_up', 'unsold_stock']);
    expect(codes(i?.good)).toEqual(['sales_up', 'margin_up', 'collections_faster', 'stock_faster']);
    expect(i?.someHidden).toEqual(NONE);
    expect(i?.notCertified).toBe(false);
    expect(i?.provisional).toBe(true);
    expect(i?.asOf).toBe(AS_OF);
  });

  it('an item keeps `shown` as given; the app adds nothing (I2)', () => {
    const i = run(Object.values(SHOWS))!;
    const all = [...i.watch, ...i.good];
    expect(all.find((x) => x.code === 'supplier_share')).toEqual({
      code: 'supplier_share', kind: 'watch', shown: { share_pct: 73, cmp_pct: 58, change_points: 14.9 }, amount: null, basis: 'prev_3m', vital: null,
    });
    expect(all.find((x) => x.code === 'customer_share')?.shown).toEqual({ share_pct: 61, cmp_pct: 63, change_points: -2 });
    expect(all.find((x) => x.code === 'buying_ahead')).toEqual({
      code: 'buying_ahead', kind: 'watch', shown: { purchases_change_pct: 16.1, sales_change_pct: 6, stock_days_change_pct: 25 },
      amount: null, basis: 'prev_3m', vital: null,
    });
    expect(all.find((x) => x.code === 'margin_up')).toEqual({
      code: 'margin_up', kind: 'good', shown: { margin_pct: 20.8, change_points: 0.8 }, amount: null, basis: 'prev_3m', vital: 'margin',
    });
  });

  it('the amount is the quoted figure, for unsold stock and running costs only (I2)', () => {
    const i = run(Object.values(SHOWS))!;
    const all = [...i.watch, ...i.good];
    expect(all.find((x) => x.code === 'unsold_stock')).toEqual({
      code: 'unsold_stock', kind: 'watch', shown: {}, amount: 330000, basis: null, vital: 'stock',
    });
    expect(all.find((x) => x.code === 'expenses_up')).toEqual({
      code: 'expenses_up', kind: 'watch', shown: { change_pct: 25 }, amount: 125000, basis: 'last_year', vital: null,
    });
    expect(all.filter((x) => x.amount !== null).map((x) => x.code)).toEqual(['expenses_up', 'unsold_stock']);
  });

  it('the vital each item links to (I2)', () => {
    const i = run(Object.values(SHOWS))!;
    expect(Object.fromEntries([...i.watch, ...i.good].map((x) => [x.code, x.vital]))).toEqual({
      supplier_share: null, customer_share: null, buying_ahead: null, expenses_up: null, unsold_stock: 'stock',
      sales_up: null, margin_up: 'margin', collections_faster: 'collections', stock_faster: 'stock',
    });
  });

  it('a share without a comparison keeps only its level (stripped keys stay absent)', () => {
    const r = row('supplier_share', { top_supplier_share_pct: fig(64.2), shown: { share_pct: 64.2 } });
    expect(run([r])?.watch).toEqual([{ code: 'supplier_share', kind: 'watch', shown: { share_pct: 64.2 }, amount: null, basis: null, vital: null }]);
  });

  it('no rows (everything quiet, or no access): empty lists, nothing hidden, no date', () => {
    expect(run([])).toEqual({ watch: [], good: [], someHidden: NONE, provisional: false, notCertified: false, asOf: null });
  });

  it('only watch items: good news is empty, and the other way round', () => {
    expect(run([SHOWS.supplier_share, SHOWS.unsold_stock])).toMatchObject({ good: [], someHidden: NONE });
    expect(run([SHOWS.sales_up])).toMatchObject({ watch: [], someHidden: NONE });
    expect(codes(run([SHOWS.sales_up])?.good)).toEqual(['sales_up']);
  });

  it('a quiet row is not listed and hides nothing (I3)', () => {
    const i = run([{ ...SHOWS.supplier_share, state: 'quiet' }, SHOWS.margin_up]);
    expect(i).toMatchObject({ watch: [], someHidden: NONE });
    expect(codes(i?.good)).toEqual(['margin_up']);
  });

  // Review N-1: a known item in a state the app does not know is hidden from the owner, so the list may be incomplete.
  it.each(['pending_review', 'hidden', 'shown', 'SHOWS', 'Quiet', ''])('a known code with state %j is not listed and reads as being checked (I3)', (state) => {
    const i = run([{ ...SHOWS.sales_up, state }, SHOWS.margin_up]);
    expect(i?.watch).toEqual([]);
    expect(codes(i?.good)).toEqual(['margin_up']);
    expect(i?.someHidden).toEqual({ review: false, checking: true });
    expect(i?.notCertified).toBe(false);
  });

  it('an unknown code in a state the app does not know stays dropped and hides nothing (I3, AC-11)', () => {
    const later = row('cash_squeeze', { cash: fig(1), shown: { change_pct: 5 } }, { kind: 'watch', rank: 10, state: 'pending_review' });
    const i = run([later, SHOWS.margin_up]);
    expect(i?.someHidden).toEqual(NONE);
    expect(codes(i?.good)).toEqual(['margin_up']);
  });

  it('a certified method on a real business: provisional false', () => {
    expect(run([{ ...SHOWS.supplier_share, provisional: false }])?.provisional).toBe(false);
  });

  it('asOf is the latest date sent; a row without one does not clear it', () => {
    expect(run([unknown('expenses_up', 'pending'), { ...SHOWS.supplier_share, as_of_date: null }])?.asOf).toBe(AS_OF);
    expect(run([{ ...SHOWS.supplier_share, as_of_date: '2026-12-23' }, { ...SHOWS.sales_up, as_of_date: AS_OF }])?.asOf).toBe(AS_OF);
  });
});

// ---------------------------------------------------------------- AC-6: hidden and not certified

describe('AC-6: hidden items and rules not yet reviewed (I4, I5)', () => {
  it.each([
    ['figure_not_certified', { review: true, checking: false }],
    ['rating_not_certified', { review: true, checking: false }],
    ['rating_limit_missing', { review: true, checking: false }],
    ['card_not_certified', { review: true, checking: false }],
    ['area_failed', { review: false, checking: true }],
    ['pending', { review: false, checking: true }],
    ['no_data', { review: false, checking: true }],
    ['too_old', { review: false, checking: true }],
    ['G3_negative_stock', { review: false, checking: true }],
    ['a_reason_added_later', { review: false, checking: true }],
  ])('an item hidden for %s', (reason, someHidden) => {
    const i = run([SHOWS.supplier_share, unknown('margin_up', reason)]);
    expect(i?.someHidden).toEqual(someHidden);
    expect(codes(i?.watch)).toEqual(['supplier_share']);
    expect(i?.good).toEqual([]);
    expect(i?.notCertified).toBe(false);
  });

  it('a hidden item without a reason reads as being checked', () => {
    expect(run([unknown('sales_up', null)])?.someHidden).toEqual({ review: false, checking: true });
  });

  it('both kinds of hidden item: both lines', () => {
    expect(run([unknown('margin_up', 'rating_not_certified'), unknown('expenses_up', 'being_checked')])?.someHidden).toEqual({
      review: true, checking: true,
    });
  });

  it('a hidden item never gives figures, even if some were sent', () => {
    const i = run([{ ...SHOWS.unsold_stock, state: 'unknown', hidden_reason: 'stale' }]);
    expect(i).toMatchObject({ watch: [], good: [], someHidden: { review: false, checking: true } });
  });

  it('the method not certified for this business (all nine rows not_certified): only that, nothing listed', () => {
    const rows = INSIGHT_CODES.map((c) => ({ ...unknown(c, 'not_certified'), provisional: false }));
    expect(run(rows)).toEqual({ watch: [], good: [], someHidden: NONE, provisional: false, notCertified: true, asOf: AS_OF });
  });

  it('a not_certified row beside other rows reads as review, not as the whole page', () => {
    const i = run([SHOWS.supplier_share, unknown('sales_up', 'not_certified')]);
    expect(i?.notCertified).toBe(false);
    expect(i?.someHidden).toEqual({ review: true, checking: false });
    expect(codes(i?.watch)).toEqual(['supplier_share']);
  });
});

// ---------------------------------------------------------------- AC-11: unknown codes

describe('AC-11: an unknown code is dropped', () => {
  it('shown or hidden, it is neither listed nor counted', () => {
    const later = row('cash_squeeze', { cash: fig(1), shown: { change_pct: 5 } }, { kind: 'watch', rank: 10 });
    const i = run([SHOWS.supplier_share, later, unknown('cash_squeeze', 'pending'), SHOWS.sales_up]);
    expect(codes(i?.watch)).toEqual(['supplier_share']);
    expect(codes(i?.good)).toEqual(['sales_up']);
    expect(i?.someHidden).toEqual(NONE);
  });

  it('only unknown codes, all not_certified: not "not certified" (nothing known was judged)', () => {
    expect(run([unknown('cash_squeeze', 'not_certified')])).toMatchObject({ notCertified: false, someHidden: NONE, watch: [], good: [] });
  });

  it('an item is placed by its own kind, whatever the row says', () => {
    const i = run([{ ...SHOWS.sales_up, kind: 'watch' }]);
    expect(i?.watch).toEqual([]);
    expect(codes(i?.good)).toEqual(['sales_up']);
  });
});

// ---------------------------------------------------------------- I7: a sentence that cannot be written

describe('a shown item whose text cannot be written is not listed and reads as being checked (I7)', () => {
  const broken: [string, Row][] = [
    ['no figures', { ...SHOWS.supplier_share, figures: null }],
    ['no shown', row('sales_up', { net_sales_90d: fig(1120000, 1000000, 'last_year') })],
    ['share without share_pct', row('supplier_share', { top_supplier_share_pct: fig(73, 58), shown: { cmp_pct: 58, change_points: 15 } })],
    ['share with cmp_pct but no change', row('customer_share', { top3_customer_share_pct: fig(73, 58), shown: { share_pct: 73, cmp_pct: 58 } })],
    ['a change as text', row('sales_up', { net_sales_90d: fig(1120000, 1000000, 'last_year'), shown: { change_pct: '12.0' } })],
    ['buying ahead without the stock change', row('buying_ahead', {
      net_purchases_90d: fig(1161000, 1000000), net_sales_90d: fig(1060000, 1000000), stock_days: fig(62.5, 50),
      shown: { purchases_change_pct: 16.1, sales_change_pct: 6 },
    })],
    ['margin without its points', row('margin_up', { gross_margin_pct_90d: fig(20.8, 20), shown: { margin_pct: 20.8 } })],
    ['unsold stock without its amount', row('unsold_stock', { stock_unsold_90d: fig(Number.NaN), shown: {} })],
    ['unsold stock without its figure', row('unsold_stock', { shown: {} })],
    ['running costs without the amount', row('expenses_up', { expenses_mtd: { cmp: 100000, basis: 'last_year', version: 1 }, shown: { change_pct: 25 } })],
    ['sales up with no comparison basis', row('sales_up', { net_sales_90d: fig(1120000, 1000000, 'none'), shown: { change_pct: 12 } })],
    ['faster collections with an unknown basis', row('collections_faster', { debtor_days: fig(49.2, 60, 'prev_month'), shown: { down_pct: 18 } })],
  ];
  it.each(broken)('%s', (_name, r) => {
    const i = run([SHOWS.stock_faster, r]);
    expect(codes([...(i?.watch ?? []), ...(i?.good ?? [])])).toEqual(['stock_faster']);
    expect(i?.someHidden).toEqual({ review: false, checking: true });
  });
});

// ---------------------------------------------------------------- N-2: a shown item without its date

describe('a shown item without a valid as_of_date is not listed and reads as being checked (I7, review N-2)', () => {
  const noDate = (code: string): Row => {
    const { as_of_date: _drop, ...rest } = SHOWS[code];
    return rest;
  };
  it.each<[string, Row]>([
    ['missing', noDate('supplier_share')],
    ['null', { ...SHOWS.supplier_share, as_of_date: null }],
    ['empty', { ...SHOWS.supplier_share, as_of_date: '' }],
    ['a number', { ...SHOWS.supplier_share, as_of_date: 20261224 }],
    ['not YYYY-MM-DD', { ...SHOWS.supplier_share, as_of_date: '24 Dec 2026' }],
    ['a timestamp', { ...SHOWS.supplier_share, as_of_date: SRC }],
    ['month 13', { ...SHOWS.supplier_share, as_of_date: '2026-13-01' }],
  ])('%s', (_name, r) => {
    const i = run([r, SHOWS.stock_faster]);
    expect(i?.watch).toEqual([]);
    expect(codes(i?.good)).toEqual(['stock_faster']);
    expect(i?.someHidden).toEqual({ review: false, checking: true });
    expect(i?.asOf).toBe(AS_OF);
  });

  it('the only row without its date: nothing listed, no date, being checked', () => {
    expect(run([{ ...SHOWS.unsold_stock, as_of_date: null }])).toEqual({
      watch: [], good: [], someHidden: { review: false, checking: true }, provisional: true, notCertified: false, asOf: null,
    });
  });
});

// ---------------------------------------------------------------- I8: malformed answers

describe('a malformed answer is null (I8)', () => {
  it.each<[string, unknown]>([
    ['not an array', { code: 'supplier_share' }],
    ['null', null],
    ['a row that is not an object', [SHOWS.supplier_share, 'x']],
    ['a row without a code', [{ ...SHOWS.supplier_share, code: null }]],
    ['a row without a state', [{ ...SHOWS.supplier_share, state: 3 }]],
  ])('%s', (_name, rows) => {
    expect(run(rows)).toBeNull();
  });
});
