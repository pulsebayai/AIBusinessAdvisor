/**
 * 06b PR-D step 4 — the "Why?" page's pure logic (AC-12, 13): rows of `metrics.action_why` and `metrics.action_entries`
 * (06a, merged: supabase/migrations/20261226000301_action_rules.sql) → what the page shows. Pure, no texts. A separate
 * file from actions.test.ts, so a missing export fails only these tests.
 *
 * Contract (plan-06b "Interfaces" and "PR-D (step 4), settled"; literal unless named in Choices):
 *   toWhy(rows, amount, amountSoon) → { rows, other, addsUp }, compared in paisa.
 * Choices (tester, 2026-12-25; the plan names the function but not its shapes):
 *  W1 `rows` = the rows with a subject, in the server's order (largest first):
 *     { kind: 'party' | 'item', id: string, name: string | null, amount: number, details: object }.
 *  W2 `other` = the one row of kind `other` (the server's last row: what is not listed) as { amount, count }, or null
 *     when the server sent none (the listed rows are everything).
 *  W3 `addsUp` = the listed rows plus `other` equal `amount` once each is rounded to the paisa. When `amountSoon` is not
 *     null (supplier bills), the rows' `details.due_soon` (a missing one counts 0) plus `other`'s must also equal it.
 *     No rows at all never adds up (the server returns none when the card cannot be read).
 *  W4 a malformed answer (not a list; a row whose amount is not a number; an unknown subject kind; a second `other`
 *     row; a subject row without an id) gives { rows: [], other: null, addsUp: false }: the page then asks once more.
 *  W5 negative rows (an item whose margin improved) are kept as they are; they count in the sum.
 *   toEntries(rows) → { entries, total } | null: one row of `action_entries` each, in the server's order.
 *  E1 Entry = { date, voucher: { type: string, number: string | null } | null, bill: string | null, due: string | null,
 *     quantity: number | null, amount: number }. `voucher` is null when the row has no voucher type (an opening bill:
 *     the page reads "Opening balance"); `number` is null when the voucher has no number or an empty one ("No number in
 *     Tally"). `total` = the rows' `total` (the whole list's length); 0 for no rows.
 *  E2 malformed (not a list; a row without a YYYY-MM-DD date or a numeric amount) → null.
 */
import { toEntries, toWhy } from './actions';

type Row = Record<string, unknown>;
const party = (id: string, name: string | null, amount: number, details: Row = {}): Row => ({
  subject_kind: 'party', subject_id: id, name, amount, details,
});
const item = (id: string, name: string, amount: number, details: Row = {}): Row => ({
  subject_kind: 'item', subject_id: id, name, amount, details,
});
const other = (amount: number, count: number, details: Row = {}): Row => ({
  subject_kind: 'other', subject_id: null, name: null, amount, details: { count, ...details },
});

// Supplier bills: 47,09,245 overdue and 7,90,396 due in 7 days (made-up names).
const SUPPLIER_ROWS = [
  party('p1', 'Sharma Traders (test)', 1820000, { bills: 3, oldest_due: '2026-11-02', due_soon: 300000 }),
  party('p2', 'Gupta Distributors (test)', 1710000, { bills: 2, oldest_due: '2026-11-20', due_soon: 200000 }),
  other(1179245, 9, { due_soon: 290396 }),
];

describe('toWhy: the rows add up to the card amount, to the paisa (AC-12)', () => {
  it('lists the subject rows in the server order and the rest apart (W1, W2)', () => {
    const why = toWhy(SUPPLIER_ROWS, 4709245, 790396);
    expect(why.rows).toEqual([
      { kind: 'party', id: 'p1', name: 'Sharma Traders (test)', amount: 1820000, details: { bills: 3, oldest_due: '2026-11-02', due_soon: 300000 } },
      { kind: 'party', id: 'p2', name: 'Gupta Distributors (test)', amount: 1710000, details: { bills: 2, oldest_due: '2026-11-20', due_soon: 200000 } },
    ]);
    expect(why.other).toEqual({ amount: 1179245, count: 9 });
    expect(why.addsUp).toBe(true);
  });

  it('one paisa short does not add up', () => {
    expect(toWhy(SUPPLIER_ROWS, 4709245.01, 790396).addsUp).toBe(false);
    expect(toWhy(SUPPLIER_ROWS, 4709244.99, 790396).addsUp).toBe(false);
  });

  it('compares in paisa, not in floating point', () => {
    const rows = [item('i1', 'A (test)', 100.1), item('i2', 'B (test)', 200.2)];
    expect(100.1 + 200.2).not.toBe(300.3); // the reason for the rule
    expect(toWhy(rows, 300.3, null).addsUp).toBe(true);
    expect(toWhy(rows, 300.31, null).addsUp).toBe(false);
  });

  it('supplier bills: the due-soon parts must add up too (W3)', () => {
    expect(toWhy(SUPPLIER_ROWS, 4709245, 790397).addsUp).toBe(false);
    const missing = [SUPPLIER_ROWS[0], party('p2', 'Gupta Distributors (test)', 1710000), other(1179245, 9, { due_soon: 490396 })];
    expect(toWhy(missing, 4709245, 790396).addsUp).toBe(true); // a missing due_soon counts 0
  });

  it('without an amount due soon, due_soon is not compared', () => {
    const rows = [party('c1', 'Mehta Retail (test)', 2050000), other(2320000, 6)];
    expect(toWhy(rows, 4370000, null).addsUp).toBe(true);
  });

  it('no rest row: the listed rows are everything (W2)', () => {
    const rows = [party('c1', 'Mehta Retail (test)', 2050000), party('c2', 'Rao Electronics (test)', 2320000)];
    const why = toWhy(rows, 4370000, null);
    expect(why.other).toBeNull();
    expect(why.addsUp).toBe(true);
  });

  it('only a rest row (no subject could be listed) adds up when it is the whole amount', () => {
    const why = toWhy([other(800000, 0, { due_soon: 200000 })], 800000, 200000);
    expect(why.rows).toEqual([]);
    expect(why.other).toEqual({ amount: 800000, count: 0 });
    expect(why.addsUp).toBe(true);
  });

  it('negative rows are kept and counted (W5)', () => {
    const rows = [item('i1', 'LED TV 43in (test)', 40000), item('i2', 'Soundbar 2.1 (test)', 33000), item('i3', 'Wall Fridge (test)', -3000)];
    const why = toWhy(rows, 70000, null);
    expect(why.rows.map((r) => r.amount)).toEqual([40000, 33000, -3000]);
    expect(why.addsUp).toBe(true);
    expect(toWhy(rows.slice(0, 2), 70000, null).addsUp).toBe(false);
  });

  it('no rows at all never adds up (W3)', () => {
    expect(toWhy([], 4709245, 790396)).toEqual({ rows: [], other: null, addsUp: false });
  });

  it.each<[string, unknown]>([
    ['not a list', null],
    ['an object', { rows: [] }],
    ['an amount that is not a number', [party('p1', 'A (test)', '1820000' as unknown as number), other(2889245, 9)]],
    ['an unknown subject kind', [{ ...party('p1', 'A (test)', 4709245), subject_kind: 'ledger' }]],
    ['two rest rows', [other(4000000, 3), other(709245, 2)]],
    ['a subject row without an id', [{ ...party('p1', 'A (test)', 4709245), subject_id: null }]],
  ])('malformed: %s → nothing, and it does not add up (W4)', (_name, rows) => {
    expect(toWhy(rows as never, 4709245, null)).toEqual({ rows: [], other: null, addsUp: false });
  });

  it('a party without a name keeps its row, name null (the page decides the words)', () => {
    const why = toWhy([party('p1', null, 4709245)], 4709245, null);
    expect(why.rows).toEqual([{ kind: 'party', id: 'p1', name: null, amount: 4709245, details: {} }]);
    expect(why.addsUp).toBe(true);
  });
});

describe('toEntries: the Tally entries behind one row (AC-13)', () => {
  const entry = (over: Row = {}): Row => ({
    entry_date: '2026-10-24', voucher_type: 'Purchase', voucher_number: 'P-001', bill_name: 'B-001', due_date: '2026-11-23',
    quantity: null, amount: 410000, total: 3, ...over,
  });

  it('keeps the server order and the total', () => {
    const out = toEntries([entry(), entry({ voucher_number: 'P-002', bill_name: 'B-002', amount: 120000 }), entry({ voucher_number: 'P-003' })]);
    expect(out).toEqual({
      total: 3,
      entries: [
        { date: '2026-10-24', voucher: { type: 'Purchase', number: 'P-001' }, bill: 'B-001', due: '2026-11-23', quantity: null, amount: 410000 },
        { date: '2026-10-24', voucher: { type: 'Purchase', number: 'P-002' }, bill: 'B-002', due: '2026-11-23', quantity: null, amount: 120000 },
        { date: '2026-10-24', voucher: { type: 'Purchase', number: 'P-003' }, bill: 'B-001', due: '2026-11-23', quantity: null, amount: 410000 },
      ],
    });
  });

  it('an entry without a voucher is an opening balance (voucher null)', () => {
    const out = toEntries([entry({ entry_date: '2026-03-31', voucher_type: null, voucher_number: null, bill_name: 'OB-17', total: 1 })]);
    expect(out?.entries[0]).toEqual({ date: '2026-03-31', voucher: null, bill: 'OB-17', due: '2026-11-23', quantity: null, amount: 410000 });
  });

  it.each([null, '', '   '])('a voucher number %j reads as no number (number null)', (number) => {
    const out = toEntries([entry({ voucher_type: 'Sales', voucher_number: number, total: 1 })]);
    expect(out?.entries[0].voucher).toEqual({ type: 'Sales', number: null });
  });

  it('a stock movement keeps its quantity and has no bill or due date', () => {
    const out = toEntries([entry({ voucher_type: 'Purchase', bill_name: null, due_date: null, quantity: 10, amount: 600000, total: 1 })]);
    expect(out?.entries[0]).toEqual({ date: '2026-10-24', voucher: { type: 'Purchase', number: 'P-001' }, bill: null, due: null, quantity: 10, amount: 600000 });
  });

  it('no rows: no entries, total 0', () => {
    expect(toEntries([])).toEqual({ entries: [], total: 0 });
  });

  it.each<[string, unknown]>([
    ['not a list', null],
    ['an amount that is not a number', [entry({ amount: null })]],
    ['a date that is not a date', [entry({ entry_date: '24/10/2026' })]],
  ])('malformed: %s → null', (_name, rows) => {
    expect(toEntries(rows as never)).toBeNull();
  });
});
