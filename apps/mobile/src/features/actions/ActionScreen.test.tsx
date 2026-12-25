/// <reference types="node" />
/**
 * 06b PR-D step 4 — the "Why?" page of one card (AC-11, 12, 13, 15, 17 unit part, 18; spec-06b "Why page"), with
 * `useWhy` and `useEntries` tested through it. Mocked Supabase client (answers by function name), session, store,
 * router and figure report; fake timers only (system clock 18:30 IST Thu 24 Dec 2026). Copy is written out here from
 * spec-06b, never imported; the rule texts are read from packages/metrics/r1-actions.yaml.
 *
 * Contract (plan-06b "PR-D (step 4), settled"; literal unless named in Choices):
 *   app/(app)/action/[type].tsx renders ActionScreen; the slug is that of ActionsSection's links (`_` → `-`). An
 *   unknown slug, or a type with no open card, goes back to Today (router.replace('/')).
 *   ActionScreen finds the business as Today and /dashboard do (useTodayHeader), loads the cards with useActions, finds
 *   its card by type, and uses the card's tap, failure and answered texts and DismissSheet. After a saved tap the page
 *   shows the result line with Undo; focus moves to it.
 *   useWhy(cardId | null, amount, amountSoon, refreshKey) → { why, state, retry }: rpc('action_why', { p_action_id,
 *   p_limit: 20 }); when toWhy(...).addsUp is false it reloads the cards and the rows once, then 'updating' with no rows.
 *   useEntries(cardId, subjectId) → { entries, state, more, loadMore, retry }: only once a row is opened;
 *   rpc('action_entries', { p_action_id, p_subject_id, p_limit: 50, p_offset }); `more` after a full page. A late
 *   answer for another card, row or business is dropped.
 * Rows are the shape of 06a's functions (supabase/migrations/20261226000301_action_rules.sql); names end in "(test)".
 *
 * Choices (tester, 2026-12-25), where the plan leaves the builder to decide:
 *  P1 ActionScreen takes the address part as a prop: `<ActionScreen slug={type} />` (the route reads it with
 *     useLocalSearchParams). The expo-router mock also answers useLocalSearchParams with the same `{ type }`.
 *  P2 the page title (a header) is the card's title, known from the slug; "Back to Today" goes back with
 *     router.replace('/'); the freshness line is the dashboard's ("Data status: …").
 *  P3 states: loading "Loading your figures"; a failed cards, rows or Today request "We couldn't load your figures. Try
 *     again." with a "Try again" button that asks again; no answer in 10 s is a failure. Hidden: the title and the
 *     health section's reason only (no amount, no rows, no "Why?" request, no Done). Sales staff: back to Today, no
 *     cards request. A card answered this week opened by its address: back to Today (not open).
 *  P4 the amount as on the card (short, "₹47.1L"); then the header "What makes up this amount"; one item per row,
 *     largest first as the server sends them. A row with a subject is a button whose spoken label starts with its name
 *     and holds its exact amount ("₹18,20,000") and its share of the card's amount, whole percent ("39%"); its
 *     accessibilityState.expanded tells whether its entries are open. One row open at a time.
 *  P5 the rest row is the last item, not a button, its label starting with its text and holding its exact amount and
 *     share: "{n} other suppliers" (supplier bills), "{n} other customers" (collections, sales fall), "{n} other items"
 *     (unsold stock, margin fall); 1 → "1 other supplier" / "1 other customer" / "1 other item"; a count of 0 reads
 *     "Everything else".
 *  P6 estimate cards (margin, sales fall): a row reads "₹40,000 less profit a month"; a row below 0 reads
 *     "+₹3,000 a month" (never "−₹3,000"), and the page then says "Some items improved, which lowers the total."
 *     (sales fall: see P14).
 *  P7 rows that do not add up: one more `actions` and one more limit-20 `action_why`; if those add up the rows show
 *     (with the card's new amount), else "These figures are being updated" and no rows, and nothing more is asked
 *     until Today's next refresh.
 *  P8 an entry is one element whose spoken label holds: the date "24 Oct 2026"; "{voucher type} {number}" ("Purchase
 *     P-001"), or "Opening balance" (no voucher), or "{voucher type}, No number in Tally" (no number); "Bill {bill}";
 *     "Due {date}"; the exact amount. The same words are visible. "Show more" asks for the next 50. A failed entries
 *     request reads "We couldn't load these entries." with a "Try again" button for that page.
 *  P9 "How this is worked out" is a button, collapsed at first (accessibilityState.expanded false); open, it shows the
 *     card type's rule text from r1-actions.yaml `method.rules`, word for word.
 *  P10 the owner gets Done and Dismiss (named "Done…" and "Dismiss…") on an open card whose figure is shown, Undo on
 *     an answered one; the accountant none of them but the same rows and entries.
 *  P11 nothing private (name, amount, card or subject id) is logged to the console or passed to the router; the
 *     router only ever gets '/'.
 *
 * PR-D review changes (plan-06b "reviewer · PR-D", settled 2026-12-25), tests first:
 *  P12 (1) a refresh of the rows (Today's refresh) drops the open row's entries and asks for its first page again
 *     (offset 0); while that page is on the way no entry is shown. A row that is no longer listed closes for good: if
 *     it is listed again later it is closed and nothing is asked for it.
 *  P13 (2) when only Today's silent refresh had failed (its 10-minute "couldn't refresh"), "Try again" also asks for
 *     Today's header again, and the page comes back.
 *  P14 (3) sales fall with an improved customer (a row below 0): "Some customers bought more, which lowers the total."
 *     (not the items sentence); margin fall keeps "Some items improved, which lowers the total."
 *  P15 (4) a stock entry (quantity not null) reads "{n} in" or "{n} out" (the number without a sign, "5 in", "2 out")
 *     and its amount without a sign; on the unsold-stock page an "out" entry shows no amount at all (it is the sale
 *     value, the card is at cost), in its label or its visible text. No "+", "-" or "−" before a number or ₹.
 *  P16 (5) on an estimate card with a row below 0, no row (listed or rest) shows a share; without one, shares stay.
 *  P17 (6) `more` comes from the server's `total`: "Show more" only while fewer than `total` entries are shown (a list
 *     of exactly 50 or 100 has none after its last page).
 *  P18 (7) the page never asks for Today's largest names (`action_why` with a limit other than 20), also not after
 *     a refresh.
 *  (9) Node's types come from the reference at the top of this file, not from apps/mobile/tsconfig.json.
 *
 * 06c PR-E step 2 (plan-06c decision 5, tester 2026-12-25), tests first: a held card (state `held`, no due day) has a
 * page too; All tasks opens it.
 *  H1 A held card opened by its address stays (it is not sent back to Today): title, amount, the line "Waiting for a
 *     place", the rows and "How this is worked out"; no due line (a held card has no due day).
 *  H2 The owner gets Done and Dismiss on it (the server allows them on `held`); a saved tap shows the result line as
 *     on an open card; Undo brings the held card back. The accountant gets neither. Hidden: the title, the reason and
 *     "Waiting for a place", no amount, no rows.
 *  H3 An open card's page never says "Waiting for a place".
 *  No existing assertion changes: "a type with no open card" still has no card of that type at all.
 */
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router, useLocalSearchParams } from 'expo-router';
import { AccessibilityInfo, Modal } from 'react-native';
import { parse } from 'yaml';

import { reportFigureLooksWrong } from '../../lib/figureReport';
import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { ActionScreen } from './ActionScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { get: jest.fn(), set: jest.fn(), clear: jest.fn() } }));
jest.mock('../../lib/figureReport', () => ({ reportFigureLooksWrong: jest.fn() }));
jest.mock('expo-router', () => ({
  router: { push: jest.fn(), replace: jest.fn(), navigate: jest.fn(), setParams: jest.fn(), back: jest.fn() },
  useLocalSearchParams: jest.fn(),
  useRouter: jest.fn(),
}));

const rpc = supabase.rpc as unknown as jest.Mock;
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock };
const replace = router.replace as unknown as jest.Mock;
const params = useLocalSearchParams as unknown as jest.Mock;
const a11yEvent = AccessibilityInfo.sendAccessibilityEvent as unknown as jest.Mock;

const NOW = new Date('2026-12-24T13:00:00Z'); // 18:30 IST Thu 24 Dec 2026
const AS_OF = '2026-12-24T12:00:00+00:00';
const POLL = 300_000;
const NEXA = '10000000-0000-4000-a000-000000000001';
const OTHER = '10000000-0000-4000-a000-000000000002';

const RULES = (
  parse(readFileSync(path.resolve(__dirname, '../../../../../packages/metrics/r1-actions.yaml'), 'utf8')) as {
    method: { rules: Record<string, string> };
  }
).method.rules;

const TITLE = {
  supplier_bills: 'Decide which supplier bills to pay first',
  overdue_collections: 'Collect overdue customer bills',
  unsold_stock: "Decide what to do with stock that isn't selling",
  margin_fall: 'Find out why your margin fell',
  sales_fall: 'Find out who is buying less',
};
const LOADING = 'Loading your figures';
const LOAD_FAILED = "We couldn't load your figures. Try again.";
const MAKES_UP = 'What makes up this amount';
const UPDATING = 'These figures are being updated';
const IMPROVED = 'Some items improved, which lowers the total.';
const HOW = 'How this is worked out';
const ENTRIES_FAILED = "We couldn't load these entries.";
const COULDNT_SAVE = "We couldn't save that. Try again.";
const MARKED_DONE = 'Marked done. We will check Tally until Tue 5 Jan.';
const WAITING = 'Waiting for a place';

// ---------------------------------------------------------------- rows

type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const card = (rule: string, over: Row = {}): Row => ({
  id: `a-${rule}`, rule, vital: null, state: 'open', figure_status: 'ok', hidden_reason: null, rating: 'act_now',
  amount: 0, amount_soon: null, kind: 'to_pay', confidence: 'high', due_on: '2026-12-24', overdue: false, first_on: '2026-12-24',
  cycle: 1, acted_at: null, acted_amount: null, dismiss_reason: null, returns_on: null, closed_on: null, close_reason: null, rank: 1,
  figures: {}, method_version: 1, as_of_date: '2026-12-24', source_as_of: AS_OF, ...over,
});
const SUPPLIER = card('supplier_bills', {
  vital: 'cash', amount: 4709245, amount_soon: 790396,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), payables_unmatched: f(630000), cash_bank_balance: f(4773349.71), net_sales_90d: f(14000000), rating_method: 1 },
});
const COLLECT = card('overdue_collections', {
  vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26', rank: 2,
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), debtor_days: f(65, 60, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
const STOCK = card('unsold_stock', {
  vital: 'stock', amount: 330000, kind: 'in_stock', rating: 'watch', rank: 3,
  figures: { stock_unsold_90d: f(330000), stock_value: f(2750000), stock_days: f(72, 80, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
const MARGIN = card('margin_fall', {
  vital: 'margin', amount: 70000, kind: 'profit_month', confidence: 'medium', rating: 'watch', rank: 4,
  figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), net_sales_90d: f(14000000, 15000000, 'last_year'), rating_method: 1 },
});
const SALES = card('sales_fall', {
  amount: 26000, kind: 'profit_month', confidence: 'medium', rating: 'watch', rank: 5,
  figures: { net_sales_90d: f(12000000, 14000000, 'last_year'), gross_margin_pct_90d: f(9.2, 11, 'last_year'), rating_method: 1 },
});
const hidden = (base: Row, reason: string): Row => ({
  ...base, figure_status: 'hidden', hidden_reason: reason, rating: null, amount: null, amount_soon: null, figures: null, as_of_date: null, source_as_of: null,
});
const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', acted_at: '2026-12-24T12:30:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
const dismissed = (base: Row, reason: string, returnsOn: string | null): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: returnsOn });

const party = (id: string, name: string, amount: number, details: Row = {}): Row => ({ subject_kind: 'party', subject_id: id, name, amount, details });
const item = (id: string, name: string, amount: number, details: Row = {}): Row => ({ subject_kind: 'item', subject_id: id, name, amount, details });
const rest = (amount: number, count: number, details: Row = {}): Row => ({
  subject_kind: 'other', subject_id: null, name: null, amount, details: { count, ...details },
});

const WHY: Record<string, Row[]> = {
  'a-supplier_bills': [
    party('p1', 'Sharma Traders (test)', 1820000, { bills: 3, due_soon: 300000 }),
    party('p2', 'Gupta Distributors (test)', 1710000, { bills: 2, due_soon: 200000 }),
    rest(1179245, 9, { due_soon: 290396 }),
  ],
  'a-overdue_collections': [party('p3', 'Mehta Retail (test)', 2050000), rest(2320000, 6)],
  'a-unsold_stock': [item('i9', 'Old Router (test)', 200000), rest(130000, 3)],
  'a-margin_fall': [item('i1', 'LED TV 43in (test)', 40000), item('i2', 'Soundbar 2.1 (test)', 33000), item('i3', 'Wall Fridge (test)', -3000)],
  'a-sales_fall': [party('p5', 'Kumar Agencies (test)', 20000), rest(6000, 4)],
};

const entry = (n: number, over: Row = {}): Row => ({
  entry_date: '2026-10-24', voucher_type: 'Purchase', voucher_number: `P-${String(n).padStart(3, '0')}`, bill_name: `B-${String(n).padStart(3, '0')}`,
  due_date: '2026-11-23', quantity: null, amount: 10000 + n, total: 1, ...over,
});
/** Entries `from`..`to` (inclusive) of a list of `total`. */
const page = (from: number, to: number, total: number, over: Row = {}) =>
  Array.from({ length: to - from + 1 }, (_, i) => entry(from + i, { total, ...over }));

// ---------------------------------------------------------------- answers

type Res = { data: unknown; error: unknown };
type Answer = (args: Record<string, unknown>) => Promise<Res>;
const ok = (data: unknown): Res => ({ data, error: null });
const fail = (code = 'XX000'): Res => ({ data: null, error: { message: 'e', details: null, hint: null, code } });
const answer = (r: Res): Answer => () => Promise.resolve(r);
const never: Answer = () => new Promise(() => {});
function deferred() {
  let resolve!: (r: Res) => void;
  const promise = new Promise<Res>((r) => { resolve = r; });
  return { promise, resolve };
}

let role: string;
let business: string;
let headerAnswer: () => Promise<Res>;
let actionsAnswer: Answer;
let whyAnswer: Answer;
let entriesAnswer: Answer;
let tapAnswer: Answer;
let slug: string;

const calls = (fn: string) => rpc.mock.calls.filter((c) => c[0] === fn).map((c) => c[1] as Record<string, unknown>);
/** The page's own "Why?" requests (Today's card names ask with a limit of 2). */
const whyCalls = () => calls('action_why').filter((a) => a.p_limit === 20);

/** Cold-start warm-up, as in TodayScreen.test.tsx (loads RN's lazy modules, `Modal` included, outside any test). */
beforeAll(async () => {
  jest.useFakeTimers({ now: NOW });
  expect(Modal).toBeDefined();
  rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  params.mockReturnValue({ type: 'supplier-bills' });
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  await render(<ActionScreen slug="supplier-bills" />);
  await act(async () => {
    screen.unmount();
  });
  jest.clearAllTimers();
  jest.useRealTimers();
}, 60_000);

beforeEach(() => {
  jest.useFakeTimers({ now: NOW });
  jest.clearAllMocks();
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  store.get.mockResolvedValue(null);
  store.set.mockResolvedValue(undefined);
  role = 'owner';
  business = NEXA;
  slug = 'supplier-bills';
  params.mockImplementation(() => ({ type: slug }));
  headerAnswer = async () => ok([{ business_id: business, business_name: business === NEXA ? 'Nexa Electronics (sample)' : 'Other Traders (test)', sector: 'electronics', role, as_of: AS_OF, freshness_status: 'fresh' }]);
  actionsAnswer = answer(ok([SUPPLIER, COLLECT, STOCK, MARGIN, SALES]));
  whyAnswer = (args) => Promise.resolve(ok(WHY[String(args.p_action_id)] ?? []));
  entriesAnswer = (args) => Promise.resolve(ok(String(args.p_subject_id) === 'p1' ? page(1, 3, 3) : []));
  tapAnswer = answer(fail());
  rpc.mockImplementation((fn: string, args: Record<string, unknown> = {}) => {
    if (fn === 'today_header') return headerAnswer();
    if (fn === 'today_checks')
      return Promise.resolve(ok([{ business_id: business, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF }]));
    if (fn === 'actions') return actionsAnswer(args);
    if (fn === 'action_why') return whyAnswer(args);
    if (fn === 'action_entries') return entriesAnswer(args);
    if (fn === 'tap_action') return tapAnswer(args);
    return Promise.resolve(fail());
  });
});
afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}
async function settle() {
  for (let i = 0; i < 8; i += 1) await tick(0);
}
async function open(s = slug) {
  slug = s;
  const r = await render(<ActionScreen slug={s} />);
  await settle();
  return r;
}
async function press(el: Parameters<typeof fireEvent.press>[0]) {
  await fireEvent.press(el);
  await settle();
}
const button = (name: string | RegExp) => screen.getByRole('button', { name });
const buttons = (name: RegExp) => screen.queryAllByRole('button', { name });
const label = (re: RegExp) => screen.getByLabelText(re).props.accessibilityLabel as string;
const none = (s: string | RegExp) => expect(screen.queryAllByText(s)).toHaveLength(0);
/** The texts (spoken label, else the text) of the elements focus was sent to, in order. */
const focused = () =>
  a11yEvent.mock.calls
    .filter((c) => c[1] === 'focus')
    .map((c) => {
      const props = (c[0] as { props?: { accessibilityLabel?: string; children?: unknown } } | null)?.props;
      return props?.accessibilityLabel ?? [props?.children].flat(Infinity).filter((x) => typeof x === 'string').join('');
    });

// ---------------------------------------------------------------- AC-12: the rows

describe('AC-12: what makes up the amount', () => {
  it('the title, the amount and the rows with their shares, in the server order (P2, P4, P5)', async () => {
    await open();
    expect(screen.getByRole('header', { name: TITLE.supplier_bills })).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: /)).toBeOnTheScreen();
    expect(screen.getAllByText('₹47.1L').length).toBeGreaterThan(0);
    expect(screen.getByRole('header', { name: MAKES_UP })).toBeOnTheScreen();
    expect(whyCalls()).toEqual([{ p_action_id: 'a-supplier_bills', p_limit: 20 }]);

    const sharma = button(/^Sharma Traders \(test\)/);
    expect(sharma.props.accessibilityLabel).toMatch(/₹18,20,000/);
    expect(sharma.props.accessibilityLabel).toMatch(/\b39%/); // 18,20,000 / 47,09,245 = 38.6%
    expect(label(/^Gupta Distributors \(test\)/)).toMatch(/₹17,10,000.*\b36%|\b36%.*₹17,10,000/);
    expect(screen.getByText('9 other suppliers')).toBeOnTheScreen();
    const other = label(/^9 other suppliers/);
    expect(other).toMatch(/₹11,79,245/);
    expect(other).toMatch(/\b25%/);
    expect(buttons(/^9 other suppliers/)).toHaveLength(0);

    const json = JSON.stringify(screen.toJSON());
    const at = ['Sharma Traders (test)', 'Gupta Distributors (test)', '9 other suppliers'].map((t) => json.indexOf(JSON.stringify(t)));
    expect(at.every((i) => i >= 0)).toBe(true);
    expect([...at].sort((x, y) => x - y)).toEqual(at);
  });

  it('collections: one customer and the rest', async () => {
    await open('overdue-collections');
    expect(screen.getByRole('header', { name: TITLE.overdue_collections })).toBeOnTheScreen();
    expect(label(/^Mehta Retail \(test\)/)).toMatch(/₹20,50,000/);
    expect(label(/^Mehta Retail \(test\)/)).toMatch(/\b47%/);
    expect(label(/^6 other customers/)).toMatch(/\b53%/);
  });

  it.each<[string, Row, Row[], string]>([
    ['supplier-bills', SUPPLIER, [party('p1', 'Sharma Traders (test)', 4000000, { due_soon: 790396 }), rest(709245, 1)], '1 other supplier'],
    ['overdue-collections', COLLECT, [party('p3', 'Mehta Retail (test)', 4000000), rest(370000, 1)], '1 other customer'],
    ['unsold-stock', STOCK, WHY['a-unsold_stock'], '3 other items'],
    ['margin-fall', MARGIN, [item('i1', 'LED TV 43in (test)', 40000), rest(30000, 2)], '2 other items'],
    ['sales-fall', SALES, WHY['a-sales_fall'], '4 other customers'],
    ['unsold-stock', STOCK, [item('i9', 'Old Router (test)', 200000), rest(130000, 1)], '1 other item'],
    ['overdue-collections', COLLECT, [party('p3', 'Mehta Retail (test)', 4000000), rest(370000, 0)], 'Everything else'],
  ])('%s: the rest row is named (P5, case %#)', async (s, base, rows, text) => {
    actionsAnswer = answer(ok([base]));
    whyAnswer = (args) => Promise.resolve(ok(args.p_limit === 20 ? rows : rows.slice(0, 1)));
    await open(s);
    expect(screen.getByText(text)).toBeOnTheScreen();
    none(UPDATING);
  });

  it('estimate rows read per month; an improved item reads "+" and the page says so (P6)', async () => {
    await open('margin-fall');
    expect(screen.getByText('₹40,000 less profit a month')).toBeOnTheScreen();
    expect(screen.getByText('₹33,000 less profit a month')).toBeOnTheScreen();
    expect(screen.getByText('+₹3,000 a month')).toBeOnTheScreen();
    expect(screen.getByText(IMPROVED)).toBeOnTheScreen();
    none(/−₹3,000|-₹3,000/);
    expect(label(/^Wall Fridge \(test\)/)).toMatch(/\+₹3,000/);
  });

  it('without an improved item there is no such sentence', async () => {
    await open('sales-fall');
    expect(screen.getByText('₹20,000 less profit a month')).toBeOnTheScreen();
    none(IMPROVED);
  });

  it('rows that do not add up are asked for once more with the cards; then they show with the new amount (P7)', async () => {
    let n = 0;
    actionsAnswer = () => Promise.resolve(ok([n++ === 0 ? SUPPLIER : { ...SUPPLIER, amount: 4800000 }]));
    whyAnswer = (args) =>
      Promise.resolve(ok(args.p_limit === 20 ? [party('p1', 'Sharma Traders (test)', 1820000, { due_soon: 790396 }), rest(2980000, 9)] : []));
    await open();
    expect(calls('actions')).toHaveLength(2);
    expect(whyCalls()).toHaveLength(2);
    expect(screen.getAllByText('₹48.0L').length).toBeGreaterThan(0);
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
    none(UPDATING);
  });

  it('still not adding up: "These figures are being updated", no rows, and nothing more is asked (P7)', async () => {
    whyAnswer = (args) => Promise.resolve(ok(args.p_limit === 20 ? [party('p1', 'Sharma Traders (test)', 1820000), rest(1179245, 9)] : []));
    await open();
    expect(screen.getByText(UPDATING)).toBeOnTheScreen();
    none('Sharma Traders (test)');
    none('9 other suppliers');
    expect(calls('actions')).toHaveLength(2);
    expect(whyCalls()).toHaveLength(2);
    await tick(60_000);
    expect(calls('actions')).toHaveLength(2);
    expect(whyCalls()).toHaveLength(2);
  });

  it('no rows at all (the card could not be read) also ends in "being updated", never in an empty list', async () => {
    whyAnswer = () => Promise.resolve(ok([]));
    await open();
    expect(screen.getByText(UPDATING)).toBeOnTheScreen();
  });

  it('"How this is worked out" is closed, and opens the rule in the accountant\'s words (P9)', async () => {
    await open();
    const how = screen.getByRole('button', { name: HOW, expanded: false });
    none(RULES.supplier_bills);
    await press(how);
    expect(screen.getByRole('button', { name: HOW, expanded: true })).toBeOnTheScreen();
    expect(screen.getByText(RULES.supplier_bills)).toBeOnTheScreen();
  });

  it.each(Object.keys(TITLE))('%s has its own rule text (AC-15)', async (type) => {
    await open(type.replace(/_/g, '-'));
    await press(button(HOW));
    expect(typeof RULES[type]).toBe('string');
    expect(screen.getByText(RULES[type])).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- AC-13: entries

describe('AC-13: the entries of a row', () => {
  it('nothing is asked until a row is opened; then its entries, with every part', async () => {
    await open();
    expect(calls('action_entries')).toHaveLength(0);
    await press(button(/^Sharma Traders \(test\)/));
    expect(screen.getByRole('button', { name: /^Sharma Traders \(test\)/, expanded: true })).toBeOnTheScreen();
    expect(calls('action_entries')).toEqual([{ p_action_id: 'a-supplier_bills', p_subject_id: 'p1', p_limit: 50, p_offset: 0 }]);
    const one = label(/Purchase P-001/);
    for (const part of ['24 Oct 2026', 'Purchase P-001', 'Bill B-001', 'Due 23 Nov 2026', '₹10,001']) expect(one).toContain(part);
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(3);
    expect(screen.getAllByText(/Purchase P-001/).length).toBeGreaterThan(0);
    expect(buttons(/^Show more/)).toHaveLength(0);
  });

  it('an entry without a voucher reads "Opening balance"; one without a number "No number in Tally" (P8)', async () => {
    entriesAnswer = () =>
      Promise.resolve(ok([
        entry(1, { entry_date: '2026-03-31', voucher_type: null, voucher_number: null, bill_name: 'OB-17', total: 2 }),
        entry(2, { voucher_type: 'Sales', voucher_number: null, bill_name: 'S-9', total: 2 }),
      ]));
    await open('overdue-collections');
    await press(button(/^Mehta Retail \(test\)/));
    const opening = label(/Opening balance/);
    expect(opening).toContain('31 Mar 2026');
    expect(opening).toContain('Bill OB-17');
    const noNumber = label(/No number in Tally/);
    expect(noNumber).toContain('Sales');
    expect(screen.getAllByText(/Opening balance/).length).toBeGreaterThan(0);
    expect(screen.getAllByText(/No number in Tally/).length).toBeGreaterThan(0);
    for (const l of [opening, noNumber]) expect(l).not.toMatch(/null|undefined|NaN/);
  });

  it('50 at a time: "Show more" asks for the next page until the last one', async () => {
    entriesAnswer = (args) => {
      const offset = Number(args.p_offset);
      return Promise.resolve(ok(offset === 0 ? page(1, 50, 120) : offset === 50 ? page(51, 100, 120) : page(101, 120, 120)));
    };
    await open();
    await press(button(/^Sharma Traders \(test\)/));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(50);
    await press(button(/^Show more/));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(100);
    await press(button(/^Show more/));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(120);
    expect(buttons(/^Show more/)).toHaveLength(0);
    expect(calls('action_entries').map((a) => [a.p_limit, a.p_offset])).toEqual([[50, 0], [50, 50], [50, 100]]);
  });

  it('one row open at a time', async () => {
    entriesAnswer = (args) => Promise.resolve(ok(args.p_subject_id === 'p1' ? page(1, 2, 2) : page(1, 1, 1, { voucher_number: 'G-001' })));
    await open();
    await press(button(/^Sharma Traders \(test\)/));
    await press(button(/^Gupta Distributors \(test\)/));
    expect(screen.getByRole('button', { name: /^Sharma Traders \(test\)/, expanded: false })).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: /^Gupta Distributors \(test\)/, expanded: true })).toBeOnTheScreen();
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
    expect(screen.getAllByLabelText(/Purchase G-001/)).toHaveLength(1);
    await press(button(/^Gupta Distributors \(test\)/));
    expect(screen.getByRole('button', { name: /^Gupta Distributors \(test\)/, expanded: false })).toBeOnTheScreen();
    expect(screen.queryAllByLabelText(/Purchase G-001/)).toHaveLength(0);
  });

  it('a failed request says so and Try again asks for the same page', async () => {
    let n = 0;
    entriesAnswer = () => Promise.resolve(n++ === 0 ? fail() : ok(page(1, 3, 3)));
    await open();
    await press(button(/^Sharma Traders \(test\)/));
    expect(screen.getByText(ENTRIES_FAILED)).toBeOnTheScreen();
    await press(button('Try again'));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(3);
    none(ENTRIES_FAILED);
    expect(calls('action_entries').map((a) => a.p_offset)).toEqual([0, 0]);
  });

  it('a late answer for another row is dropped', async () => {
    const sharma = deferred();
    entriesAnswer = (args) => (args.p_subject_id === 'p1' ? sharma.promise : Promise.resolve(ok(page(1, 1, 1, { voucher_number: 'G-001' }))));
    await open();
    await press(button(/^Sharma Traders \(test\)/));
    await press(button(/^Gupta Distributors \(test\)/));
    await act(async () => sharma.resolve(ok(page(1, 3, 3))));
    await settle();
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
    expect(screen.getAllByLabelText(/Purchase G-001/)).toHaveLength(1);
  });

  it('a late answer for a row that was closed is dropped', async () => {
    const sharma = deferred();
    entriesAnswer = () => sharma.promise;
    await open();
    await press(button(/^Sharma Traders \(test\)/));
    await press(button(/^Sharma Traders \(test\)/));
    await act(async () => sharma.resolve(ok(page(1, 3, 3))));
    await settle();
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
    expect(screen.getByRole('button', { name: /^Sharma Traders \(test\)/, expanded: false })).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- late answers for another card or business

describe('a late "Why?" answer for another card or business is dropped', () => {
  it('another card', async () => {
    const supplier = deferred();
    whyAnswer = (args) => (args.p_limit === 20 && args.p_action_id === 'a-supplier_bills' ? supplier.promise : Promise.resolve(ok(WHY[String(args.p_action_id)] ?? [])));
    const r = await open();
    slug = 'overdue-collections';
    await act(async () => {
      await r.rerender(<ActionScreen slug={slug} />);
    });
    await settle();
    expect(label(/^Mehta Retail \(test\)/)).toMatch(/₹20,50,000/);
    await act(async () => supplier.resolve(ok(WHY['a-supplier_bills'])));
    await settle();
    none('Sharma Traders (test)');
    expect(screen.getByRole('header', { name: TITLE.overdue_collections })).toBeOnTheScreen();
  });

  it('another business', async () => {
    const nexa = deferred();
    const OTHER_SUPPLIER = { ...SUPPLIER, id: 'b-supplier_bills' };
    actionsAnswer = (args) => Promise.resolve(ok(args.p_business_id === OTHER ? [OTHER_SUPPLIER] : [SUPPLIER]));
    whyAnswer = (args) => {
      if (args.p_limit !== 20) return Promise.resolve(ok([]));
      if (args.p_action_id === 'a-supplier_bills') return nexa.promise;
      return Promise.resolve(ok([party('p8', 'Kumar Agencies (test)', 4709245, { due_soon: 790396 })]));
    };
    await open();
    business = OTHER;
    await tick(POLL);
    await settle();
    expect(calls('actions').at(-1)).toEqual({ p_business_id: OTHER });
    expect(label(/^Kumar Agencies \(test\)/)).toMatch(/₹47,09,245/);
    await act(async () => nexa.resolve(ok(WHY['a-supplier_bills'])));
    await settle();
    none('Sharma Traders (test)');
    expect(button(/^Kumar Agencies \(test\)/)).toBeOnTheScreen();
  });

  it('entries of a row of another card are dropped', async () => {
    const sharma = deferred();
    entriesAnswer = (args) => (args.p_subject_id === 'p1' ? sharma.promise : never(args));
    const r = await open();
    await press(button(/^Sharma Traders \(test\)/));
    slug = 'overdue-collections';
    await act(async () => {
      await r.rerender(<ActionScreen slug={slug} />);
    });
    await settle();
    await press(button(/^Mehta Retail \(test\)/)); // its own entries still on the way
    await act(async () => sharma.resolve(ok(page(1, 3, 3))));
    await settle();
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- states

describe('states (P3)', () => {
  it('loading, until the cards arrive', async () => {
    const d = deferred();
    actionsAnswer = () => d.promise;
    await open();
    expect(screen.getByText(LOADING)).toBeOnTheScreen();
    expect(screen.getByRole('header', { name: TITLE.supplier_bills })).toBeOnTheScreen();
    await act(async () => d.resolve(ok([SUPPLIER])));
    await settle();
    none(LOADING);
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
  });

  it('the cards fail: an error with Try again, which loads again', async () => {
    actionsAnswer = answer(fail());
    await open();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
    actionsAnswer = answer(ok([SUPPLIER]));
    await press(button('Try again'));
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
    none(LOAD_FAILED);
  });

  it('the rows fail: an error with Try again, which asks for the rows again', async () => {
    let n = 0;
    whyAnswer = (args) => (args.p_limit === 20 && n++ === 0 ? Promise.resolve(fail()) : Promise.resolve(ok(WHY[String(args.p_action_id)] ?? [])));
    await open();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
    await press(button('Try again'));
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
    expect(whyCalls().length).toBeGreaterThanOrEqual(2);
  });

  it('the rows do not answer in 10 s: the error', async () => {
    whyAnswer = (args) => (args.p_limit === 20 ? never(args) : Promise.resolve(ok([])));
    await open();
    await tick(10_000);
    await settle();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
  });

  it('Today cannot load: the error', async () => {
    headerAnswer = async () => fail();
    await open();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
  });

  it('hidden: the title and the reason only', async () => {
    actionsAnswer = answer(ok([hidden(SUPPLIER, 'too_old')]));
    await open();
    expect(screen.getByRole('header', { name: TITLE.supplier_bills })).toBeOnTheScreen();
    expect(screen.getByText('Waiting for Tally to sync again')).toBeOnTheScreen();
    none(/₹/);
    none(MAKES_UP);
    expect(whyCalls()).toHaveLength(0);
    expect(buttons(/^Done/)).toHaveLength(0);
    expect(replace).not.toHaveBeenCalled();
  });

  it.each<[string, string, Row[]]>([
    ['an unknown address', 'nothing-here', [SUPPLIER]],
    ['an address with "_"', 'supplier_bills', [SUPPLIER]],
    ['a type with no open card', 'supplier-bills', [COLLECT]],
    ['a card already answered this week', 'supplier-bills', [done(SUPPLIER)]],
    ['no cards at all', 'supplier-bills', []],
  ])('%s: back to Today', async (_name, s, rows) => {
    actionsAnswer = answer(ok(rows));
    await open(s);
    expect(replace).toHaveBeenCalledWith('/');
    expect(whyCalls()).toHaveLength(0);
  });

  it('sales staff: back to Today, without asking for the cards', async () => {
    role = 'sales_staff';
    await open();
    expect(replace).toHaveBeenCalledWith('/');
    expect(calls('actions')).toHaveLength(0);
  });

  it('"Back to Today" goes back', async () => {
    await open();
    await press(button('Back to Today'));
    expect(replace).toHaveBeenCalledWith('/');
  });
});

// ---------------------------------------------------------------- AC-11 and taps on the page

describe('AC-11: the accountant reads but does not act (P10)', () => {
  it('rows and entries, no Done, Dismiss or Undo', async () => {
    role = 'accountant';
    actionsAnswer = answer(ok([SUPPLIER, done(COLLECT)]));
    await open();
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
    await press(button(/^Sharma Traders \(test\)/));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(3);
    expect(buttons(/^(Done|Dismiss|Undo)/)).toHaveLength(0);
  });
});

describe('taps on the page', () => {
  it('Done: nothing changes until the server answers; then the result line with Undo, focus on it, and no leaving', async () => {
    const tap = deferred();
    tapAnswer = () => tap.promise;
    await open();
    await press(button(/^Done/));
    expect(calls('tap_action')).toEqual([{ p_action_id: 'a-supplier_bills', p_tap: 'done' }]);
    none(MARKED_DONE);
    expect(screen.getAllByText('₹47.1L').length).toBeGreaterThan(0);
    actionsAnswer = answer(ok([done(SUPPLIER), COLLECT]));
    await act(async () => tap.resolve(ok('done')));
    await settle();
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(button(/^Undo/)).toBeOnTheScreen();
    expect(buttons(/^Done/)).toHaveLength(0);
    expect(focused().at(-1)).toBe(MARKED_DONE);
    expect(replace).not.toHaveBeenCalled();
  });

  it('Undo brings the card back on the page', async () => {
    actionsAnswer = answer(ok([SUPPLIER]));
    tapAnswer = answer(ok('done'));
    await open();
    actionsAnswer = answer(ok([done(SUPPLIER)]));
    await press(button(/^Done/));
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    tapAnswer = answer(ok('open'));
    actionsAnswer = answer(ok([SUPPLIER]));
    await press(button(/^Undo/));
    expect(calls('tap_action').at(-1)).toEqual({ p_action_id: 'a-supplier_bills', p_tap: 'undo' });
    none(MARKED_DONE);
    expect(button(/^Done/)).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
  });

  it('Dismiss: three reasons and Cancel; a reason saves and shows its own text', async () => {
    tapAnswer = answer(ok('dismissed'));
    await open();
    await press(button(/^Dismiss/));
    for (const name of ['Already handled', 'Not relevant', 'Figure looks wrong', 'Cancel']) expect(button(name)).toBeOnTheScreen();
    actionsAnswer = answer(ok([dismissed(SUPPLIER, 'not_relevant', '2027-01-21')]));
    await press(button('Not relevant'));
    expect(calls('tap_action')).toEqual([{ p_action_id: 'a-supplier_bills', p_tap: 'dismiss', p_reason: 'not_relevant' }]);
    expect(screen.getByText('Hidden until Thu 21 Jan.')).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
  });

  it('"Figure looks wrong" is reported with the card type only', async () => {
    tapAnswer = answer(ok('dismissed'));
    await open();
    await press(button(/^Dismiss/));
    actionsAnswer = answer(ok([dismissed(SUPPLIER, 'figure_looks_wrong', null)]));
    await press(button('Figure looks wrong'));
    expect(screen.getByText('Thank you. We will check this figure. The card stays away until then.')).toBeOnTheScreen();
    expect((reportFigureLooksWrong as jest.Mock).mock.calls).toEqual([['supplier_bills']]);
  });

  it('a failed tap: "couldn\'t save", the card and Done stay', async () => {
    tapAnswer = answer(fail('XX000'));
    await open();
    await press(button(/^Done/));
    expect(screen.getByText(COULDNT_SAVE)).toBeOnTheScreen();
    expect(button(/^Done/)).toBeOnTheScreen();
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- 06c: a held card

describe('06c: a held card opened by its address (H1 to H3)', () => {
  const HELD = { ...SUPPLIER, state: 'held', due_on: null, overdue: false };

  it('stays, with its amount, "Waiting for a place" and its rows; no due day (H1)', async () => {
    actionsAnswer = answer(ok([HELD]));
    await open();
    expect(replace).not.toHaveBeenCalled();
    expect(screen.getByRole('header', { name: TITLE.supplier_bills })).toBeOnTheScreen();
    expect(screen.getByText(WAITING)).toBeOnTheScreen();
    expect(screen.getAllByText('₹47.1L').length).toBeGreaterThan(0);
    expect(screen.getByRole('header', { name: MAKES_UP })).toBeOnTheScreen();
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
    expect(whyCalls()).toEqual([{ p_action_id: 'a-supplier_bills', p_limit: 20 }]);
    expect(button(HOW)).toBeOnTheScreen();
    none(/^Due /);
    none(/^Overdue/);
  });

  it('the owner gets Done and Dismiss; Done saves and shows the result line, Undo brings it back (H2)', async () => {
    actionsAnswer = answer(ok([HELD]));
    tapAnswer = answer(ok('done'));
    await open();
    expect(button(/^Done/)).toBeOnTheScreen();
    expect(button(/^Dismiss/)).toBeOnTheScreen();
    actionsAnswer = answer(ok([done(HELD, { returns_on: '2027-01-05' })]));
    await press(button(/^Done/));
    expect(calls('tap_action')).toEqual([{ p_action_id: 'a-supplier_bills', p_tap: 'done' }]);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
    tapAnswer = answer(ok('held'));
    actionsAnswer = answer(ok([HELD]));
    await press(button(/^Undo/));
    expect(calls('tap_action').at(-1)).toEqual({ p_action_id: 'a-supplier_bills', p_tap: 'undo' });
    expect(screen.getByText(WAITING)).toBeOnTheScreen();
    expect(button(/^Done/)).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
  });

  it('Dismiss on a held card saves its reason (H2)', async () => {
    actionsAnswer = answer(ok([HELD]));
    tapAnswer = answer(ok('dismissed'));
    await open();
    await press(button(/^Dismiss/));
    actionsAnswer = answer(ok([dismissed(HELD, 'not_relevant', '2027-01-21')]));
    await press(button('Not relevant'));
    expect(calls('tap_action')).toEqual([{ p_action_id: 'a-supplier_bills', p_tap: 'dismiss', p_reason: 'not_relevant' }]);
    expect(screen.getByText('Hidden until Thu 21 Jan.')).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
  });

  it('"Figure looks wrong" on a held card is reported too, with the card type only', async () => {
    actionsAnswer = answer(ok([HELD]));
    tapAnswer = answer(ok('dismissed'));
    await open();
    await press(button(/^Dismiss/));
    actionsAnswer = answer(ok([dismissed(SUPPLIER, 'figure_looks_wrong', null)]));
    await press(button('Figure looks wrong'));
    expect((reportFigureLooksWrong as jest.Mock).mock.calls).toEqual([['supplier_bills']]);
  });

  it('the accountant: the page and the rows, no Done or Dismiss (H2)', async () => {
    role = 'accountant';
    actionsAnswer = answer(ok([HELD]));
    await open();
    expect(screen.getByText(WAITING)).toBeOnTheScreen();
    expect(button(/^Sharma Traders \(test\)/)).toBeOnTheScreen();
    expect(buttons(/^(Done|Dismiss|Undo)/)).toHaveLength(0);
  });

  it('hidden: the title, the reason and "Waiting for a place"; no amount or rows (H2)', async () => {
    actionsAnswer = answer(ok([{ ...hidden(SUPPLIER, 'too_old'), state: 'held', due_on: null }]));
    await open();
    expect(replace).not.toHaveBeenCalled();
    expect(screen.getByText('Waiting for Tally to sync again')).toBeOnTheScreen();
    expect(screen.getByText(WAITING)).toBeOnTheScreen();
    none(/₹/);
    expect(whyCalls()).toHaveLength(0);
  });

  it('another held type on the list does not keep a type with no card (still back to Today)', async () => {
    actionsAnswer = answer(ok([{ ...COLLECT, state: 'held', due_on: null }]));
    await open('supplier-bills');
    expect(replace).toHaveBeenCalledWith('/');
  });

  it('an open card\'s page never says "Waiting for a place" (H3)', async () => {
    await open();
    none(WAITING);
  });
});

// ---------------------------------------------------------------- AC-18

describe('AC-18: nothing private in the address or the console (P11)', () => {
  it('a full visit logs nothing private and gives the router only "/"', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => undefined));
    try {
      tapAnswer = answer(ok('done'));
      entriesAnswer = () => Promise.resolve(fail());
      await open();
      await press(button(/^Sharma Traders \(test\)/));
      await press(button(HOW));
      actionsAnswer = answer(ok([done(SUPPLIER)]));
      await press(button(/^Done/));
      await press(button('Back to Today'));
      const logged = JSON.stringify(spies.map((s) => s.mock.calls));
      for (const secret of ['Sharma', 'Gupta', 'a-supplier_bills', '"p1"', '4709245', '47,09,245', '18,20,000', '1820000', NEXA]) {
        expect(logged).not.toContain(secret);
      }
      const routed = (['push', 'replace', 'navigate', 'setParams'] as const).flatMap((m) => (router[m] as unknown as jest.Mock).mock.calls);
      expect(routed).toEqual(routed.map(() => ['/']));
    } finally {
      spies.forEach((s) => s.mockRestore());
    }
  });
});

// ---------------------------------------------------------------- PR-D review changes (P12 to P18)

describe('PR-D review changes', () => {
  const OLD_ROUTER = /^Old Router \(test\)/;
  const SHARMA = /^Sharma Traders \(test\)/;
  const CUSTOMERS_BOUGHT_MORE = 'Some customers bought more, which lowers the total.';
  /** A "+", "-" or "−" in front of a number or ₹, or a ₹ followed by a sign. */
  const SIGNED = /(^|\s)[-−+]\s?₹?\d|₹\s?[-−+]/;
  /** Entries by offset from a list of `total`, P-001 onwards. */
  const pages = (total: number): Answer => (args) => {
    const from = Number(args.p_offset) + 1;
    return Promise.resolve(ok(from > total ? [] : page(from, Math.min(from + 49, total), total)));
  };
  const entryOffsets = () => calls('action_entries').map((a) => a.p_offset);

  it('1: a refresh of the rows drops the open row\'s entries and asks for its first page again (P12)', async () => {
    entriesAnswer = pages(120);
    await open();
    await press(button(SHARMA));
    await press(button(/^Show more/));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(100);
    const first = deferred();
    entriesAnswer = () => first.promise;
    await tick(POLL);
    await settle();
    expect(whyCalls()).toHaveLength(2);
    expect(screen.getByRole('button', { name: SHARMA, expanded: true })).toBeOnTheScreen();
    expect(entryOffsets()).toEqual([0, 50, 0]);
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
    await act(async () => first.resolve(ok(page(1, 50, 120))));
    await settle();
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(50);
    expect(button(/^Show more/)).toBeOnTheScreen();
  });

  it('1: a row that is no longer listed closes for good (P12)', async () => {
    await open();
    await press(button(SHARMA));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(3);
    whyAnswer = (args) =>
      Promise.resolve(ok(args.p_limit === 20
        ? [party('p2', 'Gupta Distributors (test)', 1710000, { due_soon: 200000 }), rest(2999245, 10, { due_soon: 590396 })]
        : []));
    await tick(POLL);
    await settle();
    none('Sharma Traders (test)');
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
    whyAnswer = (args) => Promise.resolve(ok(args.p_limit === 20 ? WHY['a-supplier_bills'] : []));
    await tick(POLL);
    await settle();
    expect(screen.getByRole('button', { name: SHARMA, expanded: false })).toBeOnTheScreen();
    expect(screen.queryAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(0);
    expect(entryOffsets()).toEqual([0]);
  });

  it('2: when only Today\'s refresh had failed, "Try again" asks for the header again and the page comes back (P13)', async () => {
    const good = headerAnswer;
    await open();
    headerAnswer = async () => fail();
    await tick(POLL);
    await settle();
    await tick(POLL);
    await settle();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
    const asked = calls('today_header').length;
    headerAnswer = good;
    await press(button('Try again'));
    expect(calls('today_header').length).toBeGreaterThan(asked);
    none(LOAD_FAILED);
    expect(button(SHARMA)).toBeOnTheScreen();
  });

  it('3: sales fall with a customer who bought more says so in its own words (P14)', async () => {
    actionsAnswer = answer(ok([SALES]));
    whyAnswer = (args) =>
      Promise.resolve(ok(args.p_limit === 20
        ? [party('p5', 'Kumar Agencies (test)', 20000), party('p6', 'Rao Electronics (test)', -4000), rest(10000, 4)]
        : []));
    await open('sales-fall');
    expect(screen.getByText('+₹4,000 a month')).toBeOnTheScreen();
    expect(screen.getByText(CUSTOMERS_BOUGHT_MORE)).toBeOnTheScreen();
    none(IMPROVED);
  });

  it('3: margin fall keeps the items sentence (P14)', async () => {
    await open('margin-fall');
    expect(screen.getByText(IMPROVED)).toBeOnTheScreen();
    none(CUSTOMERS_BOUGHT_MORE);
  });

  it('4: unsold stock: "5 in" with its amount, "2 out" with no amount, never a sign (P15)', async () => {
    entriesAnswer = () =>
      Promise.resolve(ok([
        entry(1, { voucher_number: 'P-001', bill_name: null, due_date: null, quantity: 5, amount: 60000, total: 2 }),
        entry(2, { voucher_type: 'Sales', voucher_number: 'S-001', bill_name: null, due_date: null, quantity: -2, amount: -30000, total: 2 }),
      ]));
    await open('unsold-stock');
    await press(button(OLD_ROUTER));
    const bought = label(/Purchase P-001/);
    expect(bought).toContain('5 in');
    expect(bought).toContain('₹60,000');
    expect(bought).not.toMatch(SIGNED);
    const sold = label(/Sales S-001/);
    expect(sold).toContain('2 out');
    expect(sold).not.toContain('₹');
    expect(sold).not.toMatch(/30,000/);
    expect(sold).not.toMatch(SIGNED);
    expect(screen.getAllByText(/\b5 in\b/).length).toBeGreaterThan(0);
    expect(screen.getAllByText(/\b2 out\b/).length).toBeGreaterThan(0);
    none(/(^|[^\d,])30,000/);
    none(SIGNED);
  });

  it('4: margin fall: an "out" entry shows its amount, without a sign (P15)', async () => {
    entriesAnswer = () =>
      Promise.resolve(ok([
        entry(1, { voucher_type: 'Sales', voucher_number: 'S-002', bill_name: null, due_date: null, quantity: -2, amount: -30000, total: 1 }),
      ]));
    await open('margin-fall');
    await press(button(/^LED TV 43in \(test\)/));
    const sold = label(/Sales S-002/);
    expect(sold).toContain('2 out');
    expect(sold).toContain('₹30,000');
    expect(sold).not.toMatch(SIGNED);
    expect(screen.getAllByText(/₹30,000/).length).toBeGreaterThan(0);
    none(/[-−]₹30,000|₹[-−]30,000/);
  });

  it('5: an estimate card with an improved row shows no share on any row (P16)', async () => {
    whyAnswer = (args) =>
      Promise.resolve(ok(args.p_limit === 20
        ? [item('i1', 'LED TV 43in (test)', 40000), item('i3', 'Wall Fridge (test)', -3000), rest(33000, 2)]
        : []));
    await open('margin-fall');
    for (const re of [/^LED TV 43in \(test\)/, /^Wall Fridge \(test\)/, /^2 other items/]) expect(label(re)).not.toMatch(/%/);
    none(/%/);
  });

  it('5: without an improved row an estimate card keeps its shares (P16)', async () => {
    await open('sales-fall');
    expect(label(/^Kumar Agencies \(test\)/)).toMatch(/\b77%/); // 20,000 / 26,000 = 76.9%
    expect(label(/^4 other customers/)).toMatch(/\b23%/);
  });

  it.each([50, 100])('6: a list of exactly %i has no "Show more" after its last page (P17)', async (total) => {
    entriesAnswer = pages(total);
    await open();
    await press(button(SHARMA));
    if (total > 50) await press(button(/^Show more/));
    expect(screen.getAllByLabelText(/Purchase P-\d{3}/)).toHaveLength(total);
    expect(buttons(/^Show more/)).toHaveLength(0);
    expect(entryOffsets()).toEqual(total > 50 ? [0, 50] : [0]);
  });

  it('7: the page never asks for the largest names (P18)', async () => {
    await open();
    await tick(POLL);
    await settle();
    expect(whyCalls().length).toBeGreaterThanOrEqual(2);
    expect(calls('action_why').filter((a) => a.p_limit !== 20)).toEqual([]);
  });
});
