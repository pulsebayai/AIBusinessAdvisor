/**
 * 06b PR-C step 1 — the action cards' logic (AC-1, 3 to 6, 14, 15): rows of `metrics.actions` (06a, merged:
 * supabase/migrations/20261226000301_action_rules.sql) → what Today shows. Pure, no texts. `toWhy` is PR-D.
 *
 * Contract (plan-06b "Interfaces", literal unless named in Choices):
 *   toActions(rows, today) → Actions | null; null when the answer is not a list or a row is malformed.
 *   Actions = { open, answered, closed: Action[]; waiting: number }, each list in the server's order (`rank`).
 *   06c (plan-06c decision 5, tester 2026-12-25): Actions also has `held: Action[]`, the held cards in the server's
 *   order, built like open ones (no due day, no answer); `waiting` stays their number. Two exact assertions gain
 *   `held` (marked "06c: + held"); nothing else changes.
 *   06c review (plan-06c reviewer · PR-E, item 1 and 2; tester 2026-12-25): Actions also has `earlier: Action[]`, the
 *   cards answered (done, dismissed) before this week's Monday that the server still returns, in the server's order;
 *   Today ignores it. Every answer gains `on`, the India day of `acted_at` (YYYY-MM-DD), so All tasks can place a card
 *   with no due day. Assertions extended: the two exact ones above (marked "06c review: + earlier"), the dismissed
 *   `answer` toEqual (+ `on`), and "an answer from an earlier week" (now listed in `earlier`, still in none of Today's
 *   lists).
 *   Action = { id, type, vital, status: 'ok'|'hidden'|'updating', reason, rating, amount, amountSoon, kind, estimate,
 *              due, overdue, since, comparison, answer: { how, returnsOn, canUndo, on } | null,
 *              closed: { on, how: 'confirmed'|'cleared' } | null, asOf }.
 *   An unknown type is left out; an unknown reason becomes `other`.
 *   weekDays(today) → the dates Monday to Saturday of today's week.
 * The codes (AC-15) are read from the merged migrations, as tests/scripts/health-codes.test.ts does, so a new code in
 * SQL without a meaning here fails and names it.
 *
 * Choices (tester, 2026-12-25; the plan is silent or cannot work as written):
 *  C1 `toActions` takes a second argument, `today` (IST day, YYYY-MM-DD). "Answered this week", "since" (from the
 *     second week) and Undo need it, and `metrics.actions` returns no `week_start`. [reported as a contradiction]
 *  C2 open = state `open`; answered = state `done` or `dismissed` with `acted_at` in today's IST week (Mon 00:00 IST
 *     onwards); closed = state `closed` (the server already keeps only the last 7 days); waiting = number of `held`
 *     rows. Anything else (an unknown state, an answer without a readable `acted_at`) is in no list.
 *     06c review: an answer with `acted_at` before Monday 00:00 IST → `earlier` (was: in no list).
 *  C3 `type` is the rule code as in SQL (`supplier_bills`); the page address turns `_` into `-` (PR-D).
 *  C4 `since` = `first_on` when it is before today's Monday, else null.
 *  C5 `estimate` is true for kind `profit_month` (margin and sales falls), false otherwise.
 *  C6 `answer.how` = `done` for state done, else the dismiss reason; an unknown dismiss reason gives `other` (the plan's
 *     union gains `other`, read "Dismissed."). `returnsOn` = `returns_on`; `canUndo` is true for every answered card
 *     (it is answered this week; a week change is caught by the server's AIB61).
 *     06c review: `on` = the India date of `acted_at` (a Monday 00:30 IST answer is on Monday). A card in `earlier`
 *     has the same `answer` with `canUndo` false (Undo is for this week only; AIB61 would refuse it).
 *  C7 `closed.how` = `close_reason`; an unknown close reason reads as `cleared` (claims nothing).
 *  C8 `reason` is null for status `ok`/`updating`; for `hidden` it is one of 05b's not-rated codes (so the card reads
 *     the health section's text for the same cause) or `other`. Raw reasons map as in health-codes.test.ts: area reasons
 *     by the status `app.area_status` gives them (too_old → waiting_for_tally), gates G1 → customer_bills, G3/G4 →
 *     item_costs (G1_no_credit_sales → cash_only, as 05b), statuses and vital reasons as 05b; `not_certified` and
 *     `hidden` → not_enough.
 *  C9 An unknown `figure_status` on an open card reads as `hidden` with reason `other` and no amount.
 *  C10 `weekDays(today)` returns six YYYY-MM-DD strings, Monday first; a Sunday belongs to the week before (as
 *     Postgres `date_trunc('week')`).
 *  C11 `comparison` has no fixed shape here; its sentences are tested on screen (ActionsSection.test.tsx).
 */
import { toActions, weekDays } from './actions';

// ---------------------------------------------------------------- rows

const TODAY = '2026-12-24'; // Thursday; its week is Mon 21 Dec to Sat 26 Dec
const AS_OF = '2026-12-24';
const SRC = '2026-12-24T12:00:00+00:00';

type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });

/** One row of `metrics.actions()`: an open card whose figures can be shown. */
const row = (rule: string, over: Row = {}): Row => ({
  id: `a-${rule}`,
  rule,
  vital: { supplier_bills: 'cash', overdue_collections: 'collections', unsold_stock: 'stock', margin_fall: 'margin', sales_fall: null }[rule] ?? null,
  state: 'open',
  figure_status: 'ok',
  hidden_reason: null,
  rating: 'act_now',
  amount: 4709245,
  amount_soon: null,
  kind: 'to_pay',
  confidence: 'high',
  due_on: TODAY,
  overdue: false,
  first_on: TODAY,
  cycle: 1,
  acted_at: null,
  acted_amount: null,
  dismiss_reason: null,
  returns_on: null,
  closed_on: null,
  close_reason: null,
  rank: 1,
  figures: { payables_overdue: f(4709245), rating_method: 1 },
  method_version: 1,
  as_of_date: AS_OF,
  source_as_of: SRC,
  ...over,
});

const SUPPLIER = row('supplier_bills', {
  amount: 4709245, amount_soon: 790396, kind: 'to_pay', rank: 1,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), payables_unmatched: f(630000), cash_bank_balance: f(4773349.71), net_sales_90d: f(14000000), rating_method: 1 },
});
const COLLECT = row('overdue_collections', {
  amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26', rank: 2,
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), debtor_days: f(65, 60, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
const MARGIN = row('margin_fall', {
  amount: 70000, kind: 'profit_month', confidence: 'medium', rating: 'watch', due_on: '2026-12-22', overdue: true, first_on: '2026-12-14', rank: 3,
  figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), net_sales_90d: f(14000000, 15000000, 'last_year'), rating_method: 1 },
});
const SALES = row('sales_fall', {
  amount: 26000, kind: 'profit_month', confidence: 'medium', rating: 'watch', rank: 4,
  figures: { net_sales_90d: f(12000000, 14000000, 'last_year'), gross_margin_pct_90d: f(9.2, 11, 'last_year'), rating_method: 1 },
});
const STOCK = row('unsold_stock', {
  amount: 330000, kind: 'in_stock', rating: 'watch', rank: 5,
  figures: { stock_unsold_90d: f(330000), stock_value: f(2750000), stock_days: f(72, 80, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});

/** A card whose figure is hidden now: the server gives no amount, rating, figures or date, and the reason. */
const hidden = (base: Row, reason: string | null, status = 'hidden'): Row => ({
  ...base, figure_status: status, hidden_reason: status === 'hidden' ? reason : null, rating: null, amount: null, amount_soon: null,
  figures: null, as_of_date: null, source_as_of: null,
});
/** Answered this week (Tue 22 Dec 10:30 IST). */
const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', acted_at: '2026-12-22T05:00:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
const dismissed = (base: Row, reason: string, returnsOn: string | null): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: returnsOn });
const closed = (base: Row, how: string): Row => ({
  ...base, state: 'closed', figure_status: 'none', hidden_reason: null, rating: null, amount: null, amount_soon: null, figures: null,
  as_of_date: null, source_as_of: null, due_on: '2026-12-21', closed_on: '2026-12-23', close_reason: how,
  acted_at: how === 'confirmed' ? '2026-12-21T05:00:00+00:00' : null, dismiss_reason: null, rank: 9,
});
const held = (base: Row): Row => ({ ...base, state: 'held', due_on: null, overdue: false, rank: 8 });

const run = (rows: unknown, today = TODAY) => toActions(rows as Parameters<typeof toActions>[0], today);
const types = (list: { type: string }[] | undefined) => list?.map((a) => a.type);

// ---------------------------------------------------------------- AC-1: the cards, in 06a's order

describe('AC-1: open cards with their figures, in the server order', () => {
  it('five open cards keep the server order; nothing else is listed', () => {
    const a = run([SUPPLIER, COLLECT, MARGIN, SALES, STOCK]);
    expect(types(a?.open)).toEqual(['supplier_bills', 'overdue_collections', 'margin_fall', 'sales_fall', 'unsold_stock']);
    expect(a?.answered).toEqual([]);
    expect(a?.closed).toEqual([]);
    expect(a?.waiting).toBe(0);
  });

  it('a card carries its id, vital, rating, amounts, kind, due day and Tally date', () => {
    const [s] = run([SUPPLIER])!.open;
    expect(s).toMatchObject({
      id: 'a-supplier_bills', type: 'supplier_bills', vital: 'cash', status: 'ok', reason: null, rating: 'act_now',
      amount: 4709245, amountSoon: 790396, kind: 'to_pay', estimate: false, due: TODAY, overdue: false, since: null,
      answer: null, closed: null, asOf: AS_OF,
    });
    expect(s.comparison).not.toBeNull();
  });

  it('a sales fall has no vital', () => {
    expect(run([SALES])!.open[0]).toMatchObject({ type: 'sales_fall', vital: null, amount: 26000 });
  });

  it('a held card is not listed, only counted', () => {
    const a = run([SUPPLIER, held(COLLECT), held(STOCK)]);
    expect(types(a?.open)).toEqual(['supplier_bills']);
    expect(a?.waiting).toBe(2);
    expect([...a!.answered, ...a!.closed]).toEqual([]);
  });

  it('06c: held cards are also listed in `held`, in the server order, with their figures and no due day', () => {
    const a = run([SUPPLIER, held(COLLECT), held(hidden(STOCK, 'too_old'))])!;
    expect(a.held.map((x) => x.id)).toEqual(['a-overdue_collections', 'a-unsold_stock']);
    expect(a.waiting).toBe(a.held.length);
    expect(a.held[0]).toMatchObject({
      type: 'overdue_collections', status: 'ok', amount: 4370000, due: null, overdue: false, answer: null, closed: null, asOf: AS_OF,
    });
    expect(a.held[1]).toMatchObject({ type: 'unsold_stock', status: 'hidden', reason: 'waiting_for_tally', amount: null, due: null });
  });
});

// ---------------------------------------------------------------- AC-3: an empty answer is an answer

describe('AC-3: no card is still an answer', () => {
  it('no rows → empty lists, not null', () => {
    expect(run([])).toEqual({ open: [], answered: [], closed: [], held: [], earlier: [], waiting: 0 }); // 06c: + held; 06c review: + earlier
  });

  it.each<[string, unknown]>([
    ['not a list', { rows: [SUPPLIER] }],
    ['null', null],
    ['a row that is not an object', [SUPPLIER, 'x']],
    ['a row without an id', [{ ...SUPPLIER, id: null }]],
    ['a row without a state', [{ ...SUPPLIER, state: null }]],
    ['a shown card without an amount', [{ ...SUPPLIER, amount: null }]],
    ['a shown card with an amount that is not a number', [{ ...SUPPLIER, amount: '4709245' }]],
    ['an open card without a due day', [{ ...SUPPLIER, due_on: null }]],
  ])('%s → null', (_name, rows) => {
    expect(run(rows)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-4: hidden figures

describe('AC-4: a card whose figure is hidden keeps its title and due day, and says why', () => {
  it('no amount, rating or date; the reason as a not-rated code', () => {
    const [c] = run([hidden(COLLECT, 'too_old')])!.open;
    expect(c).toMatchObject({
      type: 'overdue_collections', status: 'hidden', reason: 'waiting_for_tally', amount: null, amountSoon: null,
      rating: null, due: '2026-12-26', asOf: null,
    });
  });

  it('an open card whose rule went quiet is "updating", with no amount and no reason', () => {
    const [c] = run([hidden(COLLECT, null, 'updating')])!.open;
    expect(c).toMatchObject({ status: 'updating', reason: null, amount: null });
  });

  it('an unknown reason becomes other (C8); an unknown figure status reads hidden (C9)', () => {
    expect(run([hidden(COLLECT, 'some_new_reason')])!.open[0]).toMatchObject({ status: 'hidden', reason: 'other' });
    const odd = { ...COLLECT, figure_status: 'resting' };
    expect(run([odd])!.open[0]).toMatchObject({ status: 'hidden', reason: 'other', amount: null });
  });
});

// ---------------------------------------------------------------- AC-5: estimates and kinds

describe('AC-5: estimates, and amounts never added', () => {
  it('the two monthly profit cards are estimates; bills and stock are not', () => {
    const a = run([SUPPLIER, COLLECT, MARGIN, SALES, STOCK])!;
    expect(Object.fromEntries(a.open.map((x) => [x.type, [x.kind, x.estimate]]))).toEqual({
      supplier_bills: ['to_pay', false],
      overdue_collections: ['to_collect', false],
      margin_fall: ['profit_month', true],
      sales_fall: ['profit_month', true],
      unsold_stock: ['in_stock', false],
    });
  });

  it('bills due in 7 days stay beside the overdue amount, never inside it', () => {
    const [s] = run([SUPPLIER])!.open;
    expect([s.amount, s.amountSoon]).toEqual([4709245, 790396]);
  });

  it('the answer has no total of any kind', () => {
    expect(Object.keys(run([SUPPLIER, COLLECT])!).sort()).toEqual(['answered', 'closed', 'earlier', 'held', 'open', 'waiting']); // 06c: + held; 06c review: + earlier
  });
});

// ---------------------------------------------------------------- AC-6: overdue and "since"

describe('AC-6: overdue, and on the list since an earlier week', () => {
  it('the server decides overdue; since is the first day when that was before this Monday', () => {
    const [m] = run([MARGIN])!.open;
    expect(m).toMatchObject({ overdue: true, due: '2026-12-22', since: '2026-12-14' });
  });

  it('found this Monday → no since', () => {
    expect(run([{ ...MARGIN, first_on: '2026-12-21' }])!.open[0].since).toBeNull();
  });

  it('found last Sunday → since', () => {
    expect(run([{ ...MARGIN, first_on: '2026-12-20' }])!.open[0].since).toBe('2026-12-20');
  });

  it('on a Sunday the week is the one that began the Monday before', () => {
    expect(run([{ ...MARGIN, first_on: '2026-12-21' }], '2026-12-27')!.open[0].since).toBeNull();
    expect(run([{ ...MARGIN, first_on: '2026-12-21' }], '2026-12-28')!.open[0].since).toBe('2026-12-21');
  });
});

// ---------------------------------------------------------------- answered this week (AC-7 to 9 logic)

describe('answered this week', () => {
  it('done → answered with the day Tally is checked until, and Undo', () => {
    const a = run([done(SUPPLIER)])!;
    expect(a.open).toEqual([]);
    expect(a.answered[0]).toMatchObject({ type: 'supplier_bills', answer: { how: 'done', returnsOn: '2027-01-05', canUndo: true } });
  });

  it.each([
    ['already_handled', '2027-01-05'],
    ['not_relevant', '2027-01-21'],
    ['figure_looks_wrong', null],
  ])('dismissed %s → its reason and return day', (reason, returnsOn) => {
    expect(run([dismissed(COLLECT, reason, returnsOn)])!.answered[0].answer).toEqual({ how: reason, returnsOn, canUndo: true, on: '2026-12-22' }); // 06c review: + on
  });

  it('an unknown dismiss reason → other (C6)', () => {
    expect(run([dismissed(COLLECT, 'too_busy', null)])!.answered[0].answer?.how).toBe('other');
  });

  it('the IST week starts Monday 00:00 IST: 23:30 IST Sunday is last week, 00:30 IST Monday is this week', () => {
    expect(run([done(SUPPLIER, { acted_at: '2026-12-20T18:00:00+00:00' })])!.answered).toEqual([]);
    expect(run([done(SUPPLIER, { acted_at: '2026-12-20T19:00:00+00:00' })])!.answered).toHaveLength(1);
  });

  it('an answer from an earlier week is in none of Today\'s lists, only in `earlier` (06c review: was "in no list")', () => {
    const a = run([done(SUPPLIER, { acted_at: '2026-12-10T05:00:00+00:00' })])!;
    expect([...a.open, ...a.answered, ...a.closed, ...a.held]).toEqual([]);
    expect(a.waiting).toBe(0);
    expect(a.earlier.map((x) => x.id)).toEqual(['a-supplier_bills']); // 06c review: + earlier
  });
});

// ---------------------------------------------------------------- 06c review: the day of an answer, earlier answers

describe('06c review: the day of an answer, and answers from earlier weeks', () => {
  it('an answer carries the India day of acted_at', () => {
    expect(run([done(SUPPLIER)])!.answered[0].answer?.on).toBe('2026-12-22');
    // 23:30 IST Wednesday is still Wednesday; 00:30 IST Monday is Monday
    expect(run([done(SUPPLIER, { acted_at: '2026-12-23T18:00:00+00:00' })])!.answered[0].answer?.on).toBe('2026-12-23');
    expect(run([done(SUPPLIER, { acted_at: '2026-12-20T19:00:00+00:00' })])!.answered[0].answer?.on).toBe('2026-12-21');
    expect(run([dismissed(COLLECT, 'not_relevant', '2027-01-21')])!.answered[0].answer?.on).toBe('2026-12-22');
  });

  it('a card answered before Monday 00:00 IST is in `earlier`, with its answer, its day and no Undo', () => {
    const a = run([
      SUPPLIER,
      dismissed(COLLECT, 'already_handled', '2027-01-05'),
      done(STOCK, { acted_at: '2026-12-20T18:00:00+00:00', returns_on: '2026-12-31' }), // 23:30 IST Sunday 20 Dec
      { ...dismissed(MARGIN, 'not_relevant', '2027-01-14'), acted_at: '2026-12-15T05:00:00+00:00' },
    ])!;
    expect(a.earlier.map((x) => x.id)).toEqual(['a-unsold_stock', 'a-margin_fall']);
    expect(a.earlier[0].answer).toEqual({ how: 'done', returnsOn: '2026-12-31', canUndo: false, on: '2026-12-20' });
    expect(a.earlier[1].answer).toEqual({ how: 'not_relevant', returnsOn: '2027-01-14', canUndo: false, on: '2026-12-15' });
    expect(a.earlier[0]).toMatchObject({ type: 'unsold_stock', status: 'ok', amount: 330000, closed: null });
  });

  it('an answer without a readable acted_at is in no list', () => {
    const a = run([done(SUPPLIER, { acted_at: null }), done(COLLECT, { acted_at: 'yesterday' })])!;
    expect([...a.open, ...a.answered, ...a.closed, ...a.held, ...a.earlier]).toEqual([]);
  });

  it('Today is unchanged by `earlier`: every other list and the count are the same without the earlier answers', () => {
    const live = [SUPPLIER, MARGIN, done(SALES), closed(COLLECT, 'cleared'), held(STOCK)];
    const old = [
      done({ ...COLLECT, id: 'e-collect' }, { acted_at: '2026-12-14T05:00:00+00:00' }),
      { ...dismissed({ ...STOCK, id: 'e-stock' }, 'not_relevant', '2027-01-07'), acted_at: '2026-12-18T05:00:00+00:00' },
    ];
    const { earlier: none, ...without } = run(live)!;
    const { earlier, ...withOld } = run([...live.slice(0, 2), old[0], ...live.slice(2), old[1]])!;
    expect(none).toEqual([]);
    expect(earlier.map((x) => x.id)).toEqual(['e-collect', 'e-stock']);
    expect(withOld).toEqual(without);
  });
});

// ---------------------------------------------------------------- AC-14: cleared

describe('AC-14: closed in the last 7 days', () => {
  it.each(['confirmed', 'cleared'])('%s → closed with its day', (how) => {
    const a = run([SUPPLIER, closed(COLLECT, how)])!;
    expect(types(a.open)).toEqual(['supplier_bills']);
    expect(a.closed[0]).toMatchObject({ type: 'overdue_collections', closed: { on: '2026-12-23', how }, amount: null });
  });

  it('an unknown close reason reads cleared, never confirmed (C7)', () => {
    expect(run([closed(COLLECT, 'gone')])!.closed[0].closed).toEqual({ on: '2026-12-23', how: 'cleared' });
  });
});

// ---------------------------------------------------------------- AC-15: unknown types

describe('AC-15: an unknown rule or state is left out, never shown as a code', () => {
  it('unknown rule → left out, the rest kept', () => {
    expect(types(run([SUPPLIER, row('cash_forecast', { id: 'x', rank: 2 })])?.open)).toEqual(['supplier_bills']);
  });

  it('unknown state → left out', () => {
    expect(types(run([SUPPLIER, { ...COLLECT, state: 'snoozed' }])?.open)).toEqual(['supplier_bills']);
  });
});

// ---------------------------------------------------------------- weekDays

describe('weekDays', () => {
  it.each([
    ['2026-12-24', '2026-12-21'],
    ['2026-12-21', '2026-12-21'],
    ['2026-12-26', '2026-12-21'],
    ['2026-12-27', '2026-12-21'],
    ['2026-12-28', '2026-12-28'],
  ])('%s → Monday %s to Saturday', (today, monday) => {
    const days = weekDays(today);
    expect(days).toHaveLength(6);
    expect(days[0]).toBe(monday);
    const ms = (d: string) => Date.parse(`${d}T00:00:00Z`);
    expect(days.map((d) => (ms(d) - ms(monday)) / 86_400_000)).toEqual([0, 1, 2, 3, 4, 5]);
  });

  it('across a year end', () => {
    expect(weekDays('2027-01-01')).toEqual(['2026-12-28', '2026-12-29', '2026-12-30', '2026-12-31', '2027-01-01', '2027-01-02']);
  });
});

// ---------------------------------------------------------------- AC-15: every code 06a can return has a meaning

type Fs = { readFileSync(p: string, enc: 'utf8'): string; readdirSync(p: string): string[] };
const fs = jest.requireActual<Fs>('fs');
const root = (expect.getState().testPath ?? '').replace(/[\\/]packages[\\/]shared[\\/]src[\\/][^\\/]+$/, '');
const dir = `${root}/supabase/migrations`;
const sql = fs
  .readdirSync(dir)
  .filter((n) => n.endsWith('.sql'))
  .sort()
  .map((n) => fs.readFileSync(`${dir}/${n}`, 'utf8'))
  .join('\n');

/** Body of the last definition of a function. */
function body(name: string): string {
  const at = Math.max(sql.lastIndexOf(`create function ${name}(`), sql.lastIndexOf(`create or replace function ${name}(`));
  if (at < 0) throw new Error(`${name} not found`);
  const rest = sql.slice(at);
  const tag = /\$\w*\$/.exec(rest)![0];
  const from = rest.indexOf(tag) + tag.length;
  return rest.slice(from, rest.indexOf(tag, from));
}
const matches = (text: string, re: RegExp) => [...new Set([...text.matchAll(re)].map((m) => m[1]))];
const enumOf = (name: string) => {
  const e = new RegExp(`create type ${name.replace('.', '\\.')} as enum \\(([^)]*)\\)`).exec(sql);
  if (!e) throw new Error(`${name} not found`);
  return matches(e[1], /'([a-z_]+)'/g);
};

const RULES = enumOf('metrics.action_rule');
const STATES = enumOf('metrics.action_state');
const DISMISS = enumOf('metrics.dismiss_reason');
const CLOSE = (() => {
  const m = /close_reason text check \(close_reason in \(([^)]*)\)\)/.exec(sql);
  if (!m) throw new Error('close_reason check not found');
  return matches(m[1], /'([a-z_]+)'/g);
})();
const actionsBody = body('metrics.actions');
const FIGURE_STATUS = (() => {
  const m = /r\.state::text, (case [\s\S]*? end),/.exec(actionsBody);
  if (!m) throw new Error('figure_status case not found');
  return matches(m[1], /(?:then|else) '([a-z_]+)'/g);
})();

/** Every raw `hidden_reason` 06a can give, with the not-rated code it must read as (C8). */
const HIDDEN: { raw: string; want: string; from: string }[] = (() => {
  const out: { raw: string; want: string; from: string }[] = [];
  const answer = body('metrics.action_answer');
  // action_answer's own words
  for (const raw of matches(answer, /when not o\.ok then '([a-z_]+)'/g)) out.push({ raw, want: 'not_enough', from: 'action_answer' });
  for (const raw of matches(answer, /coalesce\(bad\.reason, v\.reason, v\.status, '([a-z_]+)'\)/g)) out.push({ raw, want: 'not_enough', from: 'action_answer' });
  for (const raw of matches(answer, /coalesce\(a\.reason, a\.status, '([a-z_]+)'\)/g)) out.push({ raw, want: 'not_enough', from: 'action_answer' });
  // metric_answer statuses that are not ok (a reason-less status passes through as the reason)
  const metric = body('metrics.metric_answer');
  const STATUS_READS: Record<string, string> = {
    not_certified: 'not_enough', pending: 'updating', off: 'not_enough', no_value: 'not_enough', being_checked: 'being_checked', no_data: 'not_enough',
  };
  for (const raw of matches(metric, /then '([a-z_]+)'/g).filter((s) => s !== 'ok')) out.push({ raw, want: STATUS_READS[raw] ?? `?${raw}`, from: 'metric_answer status' });
  // area reasons, by the status app.area_status gives them; too_old reads "waiting for Tally"
  const area = body('app.area_status');
  const noData = /when r\.rank in \(([\d, ]+)\) then 'no_data'/.exec(area);
  if (!noData) throw new Error('area_status rank rule not found');
  const ranks = noData[1].split(',').map((n) => Number(n.trim()));
  for (const m of area.matchAll(/\(\s*(\d+), '([a-z_]+)',/g)) {
    if (m[2] === 'ok') continue;
    const want = m[2] === 'too_old' ? 'waiting_for_tally' : ranks.includes(Number(m[1])) ? 'not_enough' : 'being_checked';
    out.push({ raw: m[2], want, from: 'area_status' });
  }
  for (const raw of matches(metric, /coalesce\(x\.reason, '([a-z_]+)'\)/g)) out.push({ raw, want: 'being_checked', from: 'metric_answer area' });
  // gate reasons of the metrics the rules need
  const need = /need\(rule, code\) as \(values([\s\S]*?\))\),\n/.exec(answer);
  if (!need) throw new Error('action_answer need list not found');
  const codes = matches(need[1], /, '([a-z0-9_]+)'\)/g);
  if (codes.length !== 12) throw new Error(`action_answer need list: ${codes.length} codes`);
  const yaml = fs.readFileSync(`${root}/packages/metrics/r1-metrics.yaml`, 'utf8');
  const gatesOf = (code: string) => {
    const m = new RegExp(`- name: ${code}\\n[\\s\\S]*?"gates": \\[(.*?)\\]`).exec(yaml);
    if (!m) throw new Error(`no gates for ${code}`);
    return matches(m[1], /"(G\d)"/g);
  };
  const GATE_READS: Record<string, string> = { G1: 'customer_bills', G3: 'item_costs', G4: 'item_costs' };
  const gates = body('metrics.calc_gates');
  const notChecked = matches(metric, /coalesce\(q\.reason, '([a-z_]+)'\)/g);
  for (const g of [...new Set(codes.flatMap(gatesOf))]) {
    const n = g.slice(1);
    const reasons = [
      ...[...gates.matchAll(new RegExp(`s${n} := '(\\w+)'; r${n} := '(\\w+)'`, 'g'))].filter((m) => !['pass', 'partial'].includes(m[1])).map((m) => m[2]),
      ...notChecked,
    ];
    for (const r of reasons) {
      const raw = `${g}_${r}`;
      out.push({ raw, want: raw === 'G1_no_credit_sales' ? 'cash_only' : (GATE_READS[g] ?? `?${g}`), from: 'calc_gates' });
    }
  }
  // vital_answer: its statuses that are not rated, and its own reasons
  const statuses = /create table metrics\.health_snapshot[\s\S]*?status text not null check \(status in \(([^)]*)\)\)/.exec(sql);
  if (!statuses) throw new Error('health_snapshot status check not found');
  const VITAL_STATUS: Record<string, string> = {
    pending: 'updating', not_certified: 'not_enough', being_checked: 'being_checked', no_data: 'not_enough', not_enough_data: 'not_enough', not_applicable: 'cash_only',
  };
  for (const raw of matches(statuses[1], /'([a-z_]+)'/g).filter((s) => s !== 'rated')) out.push({ raw, want: VITAL_STATUS[raw] ?? `?${raw}`, from: 'vital_answer status' });
  const vital = body('metrics.vital_answer');
  const VITAL_REASON: Record<string, string> = {
    no_comparison: 'no_comparison', no_value: 'not_enough', supplier_due_dates: 'supplier_due_dates', untracked_suppliers: 'untracked_suppliers', supplier_bills_unknown: 'not_enough',
  };
  const own = [
    ...matches(vital, /when o\.bad_st = 'no_value' then '([a-z_]+)'/g),
    ...matches(vital, /, '([a-z_]+)'\) end,\n/g),
    ...matches(/sup as \(([\s\S]*?)\n  r as/.exec(vital)?.[1] ?? '', /then '([a-z_]+)'/g),
  ];
  for (const raw of own) out.push({ raw, want: VITAL_REASON[raw] ?? `?${raw}`, from: 'vital_answer reason' });
  return out;
})();

describe('AC-15: every code from the merged migrations has a meaning', () => {
  it('every rule gives a card of that type', () => {
    expect(RULES).toEqual(['supplier_bills', 'overdue_collections', 'unsold_stock', 'margin_fall', 'sales_fall']);
    const rows = RULES.map((rule, i) => row(rule, { id: `id-${rule}`, rank: i + 1 }));
    expect(types(run(rows)?.open)).toEqual(RULES);
  });

  it('every state has its place (unknown ones named)', () => {
    const PLACE: Record<string, string> = { open: 'open', held: 'waiting', done: 'answered', dismissed: 'answered', closed: 'closed' };
    expect(STATES.filter((s) => !Object.hasOwn(PLACE, s))).toEqual([]);
    const failures: string[] = [];
    for (const state of STATES) {
      const r =
        state === 'closed' ? closed(COLLECT, 'cleared')
        : state === 'held' ? held(COLLECT)
        : state === 'done' ? done(COLLECT)
        : state === 'dismissed' ? dismissed(COLLECT, 'not_relevant', '2027-01-21')
        : COLLECT;
      const a = run([r]);
      const got = !a ? 'null' : a.waiting === 1 ? 'waiting' : a.open.length ? 'open' : a.answered.length ? 'answered' : a.closed.length ? 'closed' : 'none';
      if (got !== PLACE[state]) failures.push(`${state}: ${got}`);
    }
    expect(failures).toEqual([]);
  });

  it('every figure status has a meaning (unknown ones named)', () => {
    const STATUS: Record<string, string | null> = { ok: 'ok', hidden: 'hidden', updating: 'updating', none: null };
    expect(FIGURE_STATUS.sort()).toEqual(['hidden', 'none', 'ok', 'updating']);
    expect(FIGURE_STATUS.filter((s) => !Object.hasOwn(STATUS, s))).toEqual([]);
    expect(run([COLLECT])!.open[0].status).toBe('ok');
    expect(run([hidden(COLLECT, 'pending')])!.open[0].status).toBe('hidden');
    expect(run([hidden(COLLECT, null, 'updating')])!.open[0].status).toBe('updating');
    expect(run([closed(COLLECT, 'cleared')])!.closed).toHaveLength(1);
  });

  it('every dismiss reason is kept as itself', () => {
    expect(DISMISS.sort()).toEqual(['already_handled', 'figure_looks_wrong', 'not_relevant']);
    for (const reason of DISMISS) expect(run([dismissed(COLLECT, reason, null)])!.answered[0].answer?.how).toBe(reason);
  });

  it('every close reason is kept as itself', () => {
    expect(CLOSE.sort()).toEqual(['cleared', 'confirmed']);
    for (const how of CLOSE) expect(run([closed(COLLECT, how)])!.closed[0].closed?.how).toBe(how);
  });

  it('every hidden reason reads as the health section reads the same cause (unknown ones named)', () => {
    expect(HIDDEN.length).toBeGreaterThanOrEqual(35);
    expect(HIDDEN.filter((h) => h.want.startsWith('?')).map((h) => `${h.from}: ${h.raw}`)).toEqual([]);
    expect(HIDDEN.map((h) => h.raw)).toEqual(expect.arrayContaining(['not_certified', 'hidden', 'too_old', 'pending', 'G1_not_checked', 'no_comparison']));
    const failures: string[] = [];
    for (const { raw, want, from } of HIDDEN) {
      const got = run([hidden(COLLECT, raw)])?.open[0]?.reason;
      if (got !== want) failures.push(`${from} ${raw}: ${String(got)} (want ${want})`);
    }
    expect(failures).toEqual([]);
  });
});
