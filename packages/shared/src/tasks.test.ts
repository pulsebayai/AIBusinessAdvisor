/**
 * 06c PR-E step 1 — All tasks, the logic (AC-1, AC-3): the cards of `toActions` → groups by day. Pure, no texts.
 *
 * Contract (plan-06c "Interfaces / App", literal unless named in Choices):
 *   toTasks(actions: Actions, today) → { groups: { key: 'overdue' | ISODate | 'waiting' | 'earlier', items: Task[] }[] }
 *   exported from './tasks' and from the package index, with the types `Task` and `Tasks`.
 *
 * Choices (tester, 2026-12-25; the plan is silent or cannot work as written):
 *  T1 `Actions` only counted held cards (`waiting: number`), so `toActions` gains `held: Action[]` (the held cards in
 *     the server's order, built like open ones; `waiting` stays their number). See actions.test.ts "06c".
 *  T2 A Task is the card itself (`Task = Action`), unchanged: same fields, same values.
 *  T3 Group order: Overdue · each day Monday to Saturday of today's week (weekDays) that has an item, in date order ·
 *     Waiting for a place · Earlier. A group with no item is left out; no actions → `{ groups: [] }`.
 *  T4 Overdue = open cards the server marks overdue, whatever their due day. Every other open card goes under its
 *     due day.
 *  T5 Answered (done, dismissed) and closed cards go under their due day when it is in this week; with a due day before
 *     this Monday, or with no due day at all (a held card that was answered or closed has none), under Earlier.
 *  T6 Held cards → Waiting for a place, in the server's order. A held card has no due day.
 *  T7 Within a group: open cards first, then answered, then closed, each in the server's order (`toActions` keeps
 *     the server's order inside each list; the server ranks open cards first).
 *  T8 A hidden card keeps its place and its reason, with no amount (AC-3): toTasks never changes a card.
 */
import { toActions, type Actions } from './actions';
import * as shared from './index';
import { toTasks } from './tasks';

const TODAY = '2026-12-24'; // Thursday; its week is Mon 21 Dec to Sat 26 Dec
const AS_OF = '2026-12-24';
const SRC = '2026-12-24T12:00:00+00:00';

type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });

const row = (rule: string, over: Row = {}): Row => ({
  id: `a-${rule}`, rule, vital: null, state: 'open', figure_status: 'ok', hidden_reason: null, rating: 'act_now',
  amount: 100000, amount_soon: null, kind: 'to_pay', confidence: 'high', due_on: TODAY, overdue: false, first_on: TODAY,
  cycle: 1, acted_at: null, acted_amount: null, dismiss_reason: null, returns_on: null, closed_on: null, close_reason: null,
  rank: 1, figures: {}, method_version: 1, as_of_date: AS_OF, source_as_of: SRC, ...over,
});

const SUPPLIER = row('supplier_bills', {
  vital: 'cash', amount: 4709245, amount_soon: 790396,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), cash_bank_balance: f(4773349.71), rating_method: 1 },
});
const COLLECT = row('overdue_collections', { vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26' });
const MARGIN = row('margin_fall', {
  vital: 'margin', amount: 70000, kind: 'profit_month', rating: 'watch', due_on: '2026-12-22', overdue: true, first_on: '2026-12-14',
});
const SALES = row('sales_fall', { amount: 26000, kind: 'profit_month', rating: 'watch', due_on: '2026-12-23' });
const STOCK = row('unsold_stock', { vital: 'stock', amount: 330000, kind: 'in_stock', rating: 'watch', due_on: '2026-12-21' });

const hidden = (base: Row, reason: string): Row => ({
  ...base, figure_status: 'hidden', hidden_reason: reason, rating: null, amount: null, amount_soon: null, figures: null,
  as_of_date: null, source_as_of: null,
});
/** Answered this week (Tue 22 Dec 10:30 IST). */
const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', overdue: false, acted_at: '2026-12-22T05:00:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
const dismissed = (base: Row, over: Row = {}): Row => done(base, { state: 'dismissed', dismiss_reason: 'not_relevant', returns_on: '2027-01-21', ...over });
const closed = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'closed', overdue: false, figure_status: 'none', hidden_reason: null, rating: null, amount: null, amount_soon: null,
  figures: null, as_of_date: null, source_as_of: null, closed_on: '2026-12-23', close_reason: 'cleared', ...over,
});
const held = (base: Row, over: Row = {}): Row => ({ ...base, state: 'held', due_on: null, overdue: false, ...over });

const actionsOf = (rows: Row[], today = TODAY): Actions => {
  const a = toActions(rows as unknown as Parameters<typeof toActions>[0], today);
  if (!a) throw new Error('fixture rows are malformed');
  return a;
};
const tasks = (rows: Row[], today = TODAY) => toTasks(actionsOf(rows, today), today);
/** The groups as [key, ids]. */
const shape = (rows: Row[], today = TODAY) => tasks(rows, today).groups.map((g) => [g.key, g.items.map((t) => t.id)]);

// ---------------------------------------------------------------- AC-1: groups

describe('AC-1: All tasks groups the week by day', () => {
  it('overdue, each day with an item, waiting for a place, earlier (T3 to T6)', () => {
    const rows = [
      MARGIN, // open, overdue (due Tue)
      SUPPLIER, // open, due Thu (today)
      COLLECT, // open, due Sat
      held(STOCK, { id: 'h-stock' }),
      done(SALES), // due Wed, done Tue
      closed(SUPPLIER, { id: 'c-supplier', due_on: '2026-12-17' }), // due last week
      dismissed(COLLECT, { id: 'd-collect', due_on: '2026-12-18' }), // due last week, dismissed this week
    ];
    expect(shape(rows)).toEqual([
      ['overdue', ['a-margin_fall']],
      ['2026-12-23', ['a-sales_fall']],
      ['2026-12-24', ['a-supplier_bills']],
      ['2026-12-26', ['a-overdue_collections']],
      ['waiting', ['h-stock']],
      ['earlier', ['d-collect', 'c-supplier']],
    ]);
  });

  it('a day without any item has no group; no actions → no groups', () => {
    expect(tasks([]).groups).toEqual([]);
    expect(shape([SUPPLIER])).toEqual([['2026-12-24', ['a-supplier_bills']]]);
  });

  it('an overdue card due in an earlier week is under Overdue, never Earlier (T4)', () => {
    expect(shape([{ ...MARGIN, due_on: '2026-12-15' }])).toEqual([['overdue', ['a-margin_fall']]]);
  });

  it('answered and closed cards due this week stay on their day (T5)', () => {
    const rows = [done(SUPPLIER, { due_on: '2026-12-21' }), closed(COLLECT, { due_on: '2026-12-22' }), dismissed(SALES, { due_on: '2026-12-26' })];
    expect(shape(rows)).toEqual([
      ['2026-12-21', ['a-supplier_bills']],
      ['2026-12-22', ['a-overdue_collections']],
      ['2026-12-26', ['a-sales_fall']],
    ]);
  });

  it('a held card that was answered or closed has no due day: Earlier (T5)', () => {
    expect(shape([done(STOCK, { due_on: null }), closed(COLLECT, { due_on: null })])).toEqual([
      ['earlier', ['a-unsold_stock', 'a-overdue_collections']],
    ]);
  });

  it('held cards keep the server order and have no due day (T6)', () => {
    const g = tasks([SUPPLIER, held(COLLECT), held(STOCK)]).groups;
    expect(g.map((x) => x.key)).toEqual(['2026-12-24', 'waiting']);
    const waiting = g[1].items;
    expect(waiting.map((t) => t.id)).toEqual(['a-overdue_collections', 'a-unsold_stock']);
    expect(waiting.map((t) => t.due)).toEqual([null, null]);
  });

  it('within a day: open, then answered, then closed, each in the server order (T7)', () => {
    const rows = [
      SUPPLIER,
      { ...COLLECT, due_on: TODAY },
      done(SALES, { due_on: TODAY }),
      dismissed(STOCK, { due_on: TODAY }),
      closed(MARGIN, { due_on: TODAY }),
    ];
    expect(shape(rows)).toEqual([
      ['2026-12-24', ['a-supplier_bills', 'a-overdue_collections', 'a-sales_fall', 'a-unsold_stock', 'a-margin_fall']],
    ]);
    // the server's order of the same list is kept when it differs from the rule order
    expect(shape([{ ...COLLECT, due_on: TODAY }, SUPPLIER])).toEqual([['2026-12-24', ['a-overdue_collections', 'a-supplier_bills']]]);
  });

  it('two overdue cards keep the server order', () => {
    const rows = [{ ...SUPPLIER, due_on: '2026-12-23', overdue: true }, MARGIN];
    expect(shape(rows)).toEqual([['overdue', ['a-supplier_bills', 'a-margin_fall']]]);
  });

  it('on a Sunday the week is the one that began the Monday before', () => {
    const rows = [{ ...COLLECT, due_on: '2026-12-26', overdue: true }, done(SUPPLIER, { due_on: '2026-12-26' })];
    expect(shape(rows, '2026-12-27')).toEqual([
      ['overdue', ['a-overdue_collections']],
      ['2026-12-26', ['a-supplier_bills']],
    ]);
  });

  it('an answer from an earlier week is not listed (toActions leaves it out)', () => {
    expect(tasks([done(SUPPLIER, { acted_at: '2026-12-10T05:00:00+00:00', due_on: '2026-12-10' })]).groups).toEqual([]);
  });

  it('each card is listed once, as the card itself (T2)', () => {
    const a = actionsOf([MARGIN, SUPPLIER, held(STOCK), done(SALES)]);
    const listed = toTasks(a, TODAY).groups.flatMap((g) => g.items);
    expect(listed).toHaveLength(4);
    expect(new Set(listed.map((t) => t.id)).size).toBe(4);
    expect(listed.find((t) => t.id === 'a-supplier_bills')).toEqual(a.open.find((x) => x.id === 'a-supplier_bills'));
    expect(listed.find((t) => t.id === 'a-unsold_stock')).toEqual(a.held[0]);
  });

  it('does not change its input', () => {
    const a = actionsOf([MARGIN, SUPPLIER, held(STOCK), done(SALES)]);
    const before = JSON.stringify(a);
    toTasks(a, TODAY);
    expect(JSON.stringify(a)).toBe(before);
  });
});

// ---------------------------------------------------------------- AC-3: hidden

describe('AC-3: a card whose figure is hidden keeps its place, with no amount, only the reason (T8)', () => {
  it('open and held', () => {
    const g = tasks([hidden(COLLECT, 'too_old'), held(hidden(STOCK, 'G3_negative_stock'))]).groups;
    expect(g.map((x) => x.key)).toEqual(['2026-12-26', 'waiting']);
    expect(g[0].items[0]).toMatchObject({ status: 'hidden', reason: 'waiting_for_tally', amount: null, amountSoon: null });
    expect(g[1].items[0]).toMatchObject({ status: 'hidden', reason: 'item_costs', amount: null });
  });
});

// ---------------------------------------------------------------- package index

describe('the package index', () => {
  it('exports toTasks', () => {
    expect(shared.toTasks).toBe(toTasks);
  });
});
