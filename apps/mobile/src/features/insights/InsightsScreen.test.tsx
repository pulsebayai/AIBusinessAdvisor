/**
 * 06c PR-G step 5 — All insights, the screen (AC-5, 6, 7, 11, 12, 13 unit part; plan-06c "Screens / All insights" and
 * the session-log entry "orchestrator · PR-G texts settled"). Mocked Supabase client (answers by function name),
 * session, store and router; fake timers only (system clock 18:30 IST Thu 24 Dec 2026). Copy is written out here,
 * never imported. Insight rows are the shape of `metrics.insights` (supabase/migrations/20261226000601_insight_rules.sql);
 * card rows the shape of `metrics.actions` (06a). The logic is toInsights (packages/shared/src/insights.test.ts, I1-I8).
 *
 * Contract (plan-06c "Interfaces / App"):
 *   app/(app)/insights.tsx renders <InsightsScreen /> (no props). InsightsScreen finds the business with
 *   useTodayHeader, reads `insights` (useInsights, features/insights/useInsights.ts) and the cards with
 *   useActions(…, { names: false }) (one `actions` call, never `action_why`). The sentences come from
 *   features/insights/insightText.ts (insightText(item)), texts in copy.insights.
 *
 * Choices (tester, 2026-12-25):
 *  S1 Header "All insights" (header role, focus target), the freshness line as on All tasks, "Back to Today".
 *  S2 Headings in order: "All insights" · "On your list" (only when an open or held card exists) · "Watch" ·
 *     "Good news". Under Watch and Good news, "Figures to 24 Dec 2026" (the rows' `as_of_date`) when the section
 *     lists an item; an empty section has only its line: "Nothing to watch from the figures we could check." /
 *     "No good news to report from the figures we could check." (never "all is well"). The words of the heading carry
 *     the kind (an icon beside it is not part of the words); an item has no chip of its own.
 *  S3 "On your list": open cards, then held cards, each in the server's order; answered, closed and earlier cards are
 *     not listed. Each is a button named "<title>." (open) or "<title>. Waiting for a place." (held), visible as the
 *     same words, that pushes '/action/<type>' ('_' → '-').
 *  S4 An item is one sentence, printed from `figures.shown` as given (".0" dropped, a minus shown as "down"); amounts
 *     in exact rupees (formatRupees(...).exact), so shown and spoken agree. Items with a vital (unsold_stock,
 *     margin_up, collections_faster, stock_faster) are buttons named exactly by the sentence that push
 *     '/health/<vital>'; the others are plain text, not buttons.
 *     {comparison}: last_year "the same time last year", prev_3m "your average over the last 3 months".
 *     Shares: ", up from {cmp}%" when change_points > 0, ", down from {cmp}%" when < 0, nothing when 0 or no comparison.
 *     Buying ahead: purchases "are up X% on {c}" / "are down X% on {c}" / "are level with {c}"; then sales: "sales X%"
 *     (sales and purchases both up), "sales are up X%", "sales are down X%", "sales are level". Margin: "1 point",
 *     otherwise "points".
 *  S5 Lines: provisional → "Rules awaiting an accountant's review" (under the title). someHidden.review → "Some
 *     insights appear once an accountant has reviewed the rules."; someHidden.checking → "Some figures are being
 *     checked, so this list may be incomplete." (both may show; after Good news). notCertified → only "Insights appear
 *     once an accountant has reviewed the rules." in place of Watch and Good news (no such headings); On your list
 *     stays.
 *  S6 States: "Loading your figures" until both answers are in. Both requests fail, or Today fails: "We couldn't load
 *     your figures. Try again." with one "Try again". Only one fails: the other part is shown, and in place of the
 *     failed part (no heading) "We couldn't load your insights. Try again." or "We couldn't load your actions. Try
 *     again." with one "Try again" that asks only the failed request again.
 *  S7 Sales staff: no `insights` or `actions` request; Watch and Good news with their empty lines, no On your list.
 *     No business or access removed: back to Today.
 *  S8 Another business: an answer asked for the earlier business that arrives late is not shown.
 *  S9 Privacy (AC-12): nothing logged; the router only gets '/', '/action/<type>' or '/health/<vital>'.
 *  S11 Review of e0752b4 (2026-12-25): I-1 the dashboard's 10-minute rule (a failed refresh keeps the items until the
 *     last good answer is 10 minutes old, also when that answer landed a moment after a poll; a new answer replaces
 *     the old one whole). N-2 a shown row without a valid date is not listed and reads as being checked. N-4 the two
 *     empty lines and the "Some …" lines are in a polite live region (as TasksScreen's Message). N-5 "Rules awaiting
 *     an accountant's review" never beside the loading line. N-6 every row provisional and not_certified: only the
 *     "Insights appear once…" line. N-7 a share whose printed level equals its printed comparison has no ", up from".
 *  S10 Menu: MENU_PAGES gains { key: 'insights', label: 'All insights', helper: 'What to watch, and what went well',
 *     href: '/insights' } between the Classic dashboard and All tasks.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { MENU_PAGES } from '../../navigation/menuItems';
import { InsightsScreen } from './InsightsScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { get: jest.fn(), set: jest.fn(), clear: jest.fn() } }));
jest.mock('expo-router', () => ({
  router: { push: jest.fn(), replace: jest.fn(), navigate: jest.fn(), setParams: jest.fn(), back: jest.fn() },
  useLocalSearchParams: jest.fn(() => ({})),
  useRouter: jest.fn(),
}));

const rpc = supabase.rpc as unknown as jest.Mock;
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock };
const replace = router.replace as unknown as jest.Mock;
const push = router.push as unknown as jest.Mock;

const NOW = new Date('2026-12-24T13:00:00Z'); // 18:30 IST Thu 24 Dec 2026
const AS_OF = '2026-12-24T12:00:00+00:00';
const POLL = 300_000;
const NEXA = '10000000-0000-4000-a000-000000000001';
const OTHER = '10000000-0000-4000-a000-0000000000ff';

const PAGE = 'All insights';
const LIST = 'On your list';
const WATCH = 'Watch';
const GOOD = 'Good news';
const FIGURES_TO = 'Figures to 24 Dec 2026';
const LOADING = 'Loading your figures';
const LOAD_FAILED = "We couldn't load your figures. Try again.";
const INSIGHTS_FAILED = "We couldn't load your insights. Try again.";
const ACTIONS_FAILED = "We couldn't load your actions. Try again.";
const NO_WATCH = 'Nothing to watch from the figures we could check.';
const NO_GOOD = 'No good news to report from the figures we could check.';
const PROVISIONAL = "Rules awaiting an accountant's review";
const NOT_CERTIFIED = 'Insights appear once an accountant has reviewed the rules.';
const SOME_REVIEW = 'Some insights appear once an accountant has reviewed the rules.';
const SOME_CHECKING = 'Some figures are being checked, so this list may be incomplete.';
const LAST_YEAR = 'the same time last year';
const PREV_3M = 'your average over the last 3 months';

const TITLE = {
  supplier_bills: 'Decide which supplier bills to pay first',
  overdue_collections: 'Collect overdue customer bills',
  unsold_stock: "Decide what to do with stock that isn't selling",
  sales_fall: 'Find out who is buying less',
};

// ---------------------------------------------------------------- insight rows

type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = cmp === null ? 'none' : 'prev_3m') => ({ value, cmp, basis, version: 1 });
const RANK: Record<string, number> = {
  supplier_share: 1, customer_share: 2, buying_ahead: 3, expenses_up: 4, unsold_stock: 5,
  sales_up: 6, margin_up: 7, collections_faster: 8, stock_faster: 9,
};
const ins = (code: string, figures: Row | null, over: Row = {}): Row => ({
  rank: RANK[code], code, kind: RANK[code] <= 5 ? 'watch' : 'good', state: 'shows', hidden_reason: null, figures,
  method_version: 1, provisional: true, as_of_date: '2026-12-24', source_as_of: AS_OF, ...over,
});
const hiddenIns = (code: string, reason: string): Row => ins(code, null, { state: 'unknown', hidden_reason: reason });

const share = (code: string, shown: Row, basis = 'prev_3m') =>
  ins(code, { [code === 'supplier_share' ? 'top_supplier_share_pct' : 'top3_customer_share_pct']: f(1, 1, basis), shown });
const buying = (shown: Row, basis = 'last_year') =>
  ins('buying_ahead', {
    net_purchases_90d: f(1, 1, basis), net_sales_90d: f(1, 1, basis), stock_days: f(1, 1, basis), shown, health_method: 1,
  });

const SUPPLIER_SHARE = share('supplier_share', { share_pct: 73.0, cmp_pct: 58.0, change_points: 14.9 });
const BUYING = buying({ purchases_change_pct: 16.1, sales_change_pct: 6.0, stock_days_change_pct: 25.0 }, 'prev_3m');
const EXPENSES = ins('expenses_up', { expenses_mtd: f(125000, 100000, 'last_year'), shown: { change_pct: 25.0 } });
const UNSOLD = ins('unsold_stock', { stock_unsold_90d: f(330000), shown: {}, health_method: 1 });
const SALES_UP = ins('sales_up', { net_sales_90d: f(1120000, 1000000, 'last_year'), shown: { change_pct: 12.0 } });
const MARGIN_UP = ins('margin_up', { gross_margin_pct_90d: f(20.8, 20), shown: { margin_pct: 20.8, change_points: 0.8 }, health_method: 1 });
const COLLECT_FASTER = ins('collections_faster', { debtor_days: f(49.2, 60), shown: { down_pct: 18.0 }, health_method: 1 });
const STOCK_FASTER = ins('stock_faster', { stock_days: f(39, 50), shown: { down_pct: 22.0 }, health_method: 1 });

const S = {
  supplier: '73% of your purchases over 90 days came from one supplier, up from 58%.',
  buying: `Purchases over 90 days are up 16.1% on ${PREV_3M}, sales 6%. Your stock now lasts 25% longer. Check whether you are buying ahead of sales.`,
  expenses: `Running costs this month so far are ₹1,25,000, 25% more than ${LAST_YEAR}.`,
  unsold: '₹3,30,000 of stock, at cost, has had no sale in 90 days.',
  sales: `Sales over 90 days are up 12% on ${LAST_YEAR}.`,
  margin: `Gross margin is 20.8%, up 0.8 points on ${PREV_3M}.`,
  collections: `Customers take 18% less time to pay than ${PREV_3M}.`,
  stock: `Stock lasts 22% fewer days than ${PREV_3M}, so it is selling faster.`,
};

// ---------------------------------------------------------------- card rows (06a `actions`)

const card = (rule: string, over: Row = {}): Row => ({
  id: `a-${rule}`, rule, vital: null, state: 'open', figure_status: 'ok', hidden_reason: null, rating: 'act_now',
  amount: 100000, amount_soon: null, kind: 'to_pay', confidence: 'high', due_on: '2026-12-24', overdue: false, first_on: '2026-12-24',
  cycle: 1, acted_at: null, acted_amount: null, dismiss_reason: null, returns_on: null, closed_on: null, close_reason: null, rank: 1,
  figures: {}, method_version: 1, as_of_date: '2026-12-24', source_as_of: AS_OF, ...over,
});
const SUPPLIER = card('supplier_bills', { vital: 'cash', amount: 4709245, amount_soon: 790396 });
const COLLECT = card('overdue_collections', { vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26', rank: 2 });
const HELD_STOCK = card('unsold_stock', { vital: 'stock', amount: 330000, kind: 'in_stock', rating: 'watch', state: 'held', due_on: null, rank: 3 });
const DONE_SALES = card('sales_fall', {
  amount: 26000, kind: 'profit_month', state: 'done', acted_at: '2026-12-22T05:00:00+00:00', acted_amount: 26000, returns_on: '2027-01-05', rank: 4,
});
const CARDS = [SUPPLIER, COLLECT, HELD_STOCK, DONE_SALES];

// ---------------------------------------------------------------- answers

type Res = { data: unknown; error: unknown };
type Answer = (args: Record<string, unknown>) => Promise<Res>;
const ok = (data: unknown): Res => ({ data, error: null });
const fail = (): Res => ({ data: null, error: { message: 'e', details: null, hint: null, code: 'XX000' } });
const answer = (r: Res): Answer => () => Promise.resolve(r);
function deferred() {
  let resolve!: (r: Res) => void;
  const promise = new Promise<Res>((r) => { resolve = r; });
  return { promise, resolve };
}

let role: string;
let business: string;
let headerAnswer: () => Promise<Res>;
let insightsAnswer: Answer;
let actionsAnswer: Answer;

const calls = (fn: string) => rpc.mock.calls.filter((c) => c[0] === fn).map((c) => c[1] as Record<string, unknown>);
const headerRow = () => ({ business_id: business, business_name: business === NEXA ? 'Nexa Electronics (sample)' : 'Other Traders (test)', sector: 'electronics', role, as_of: AS_OF, freshness_status: 'fresh' });

/** Cold-start warm-up, as in TasksScreen.test.tsx (loads RN's lazy modules outside any test). */
beforeAll(async () => {
  jest.useFakeTimers({ now: NOW });
  rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  await render(<InsightsScreen />);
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
  headerAnswer = async () => ok([headerRow()]);
  insightsAnswer = answer(ok([SUPPLIER_SHARE, UNSOLD, SALES_UP]));
  actionsAnswer = answer(ok(CARDS));
  rpc.mockImplementation((fn: string, args: Record<string, unknown>) => {
    if (fn === 'today_header') return headerAnswer();
    if (fn === 'today_checks')
      return Promise.resolve(ok([{ business_id: business, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF }]));
    if (fn === 'insights') return insightsAnswer(args);
    if (fn === 'actions') return actionsAnswer(args);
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
async function open() {
  await render(<InsightsScreen />);
  await settle();
}
const headers = () => screen.getAllByRole('header').map((h) => h.props.accessibilityLabel ?? [h.props.children].flat(Infinity).join(''));
const button = (name: string | RegExp) => screen.getByRole('button', { name });
const buttons = (name: string | RegExp) => screen.queryAllByRole('button', { name });
const none = (s: string | RegExp) => expect(screen.queryAllByText(s)).toHaveLength(0);
const shows = (s: string) => expect(screen.getByText(s)).toBeOnTheScreen();
/** The rendered tree as one string, to check order. */
const tree = () => JSON.stringify(screen.toJSON());
const inOrder = (parts: string[]) => {
  const json = tree();
  const at = parts.map((p) => json.indexOf(JSON.stringify(p)));
  expect(at.every((i) => i >= 0)).toBe(true);
  expect([...at].sort((x, y) => x - y)).toEqual(at);
};

// ---------------------------------------------------------------- the page

describe('All insights: the page (S1, S2)', () => {
  it('header, freshness line, sections in order', async () => {
    await open();
    expect(screen.getByRole('header', { name: PAGE })).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: /)).toBeOnTheScreen();
    expect(headers()).toEqual([PAGE, LIST, WATCH, GOOD]);
    inOrder([LIST, TITLE.supplier_bills, WATCH, S.supplier, S.unsold, GOOD, S.sales]);
  });

  it('asks once for the insights and once for the cards, without the largest names', async () => {
    await open();
    expect(calls('insights')).toEqual([{ p_business_id: NEXA }]);
    expect(calls('actions')).toEqual([{ p_business_id: NEXA }]);
    expect(calls('action_why')).toHaveLength(0);
  });

  it('"Figures to {date}" under each section that lists an item', async () => {
    await open();
    expect(screen.getAllByText(FIGURES_TO)).toHaveLength(2);
    inOrder([WATCH, FIGURES_TO, S.supplier]);
  });

  it('empty sections: one honest line each, no date, never "all is well"', async () => {
    insightsAnswer = answer(ok([]));
    await open();
    expect(headers()).toEqual([PAGE, LIST, WATCH, GOOD]);
    shows(NO_WATCH);
    shows(NO_GOOD);
    none(FIGURES_TO);
    none(/all is well|all good|nothing to worry/i);
  });

  it('only good news: Watch has its empty line, Good news its date', async () => {
    insightsAnswer = answer(ok([SALES_UP]));
    await open();
    shows(NO_WATCH);
    none(NO_GOOD);
    expect(screen.getAllByText(FIGURES_TO)).toHaveLength(1);
    inOrder([WATCH, NO_WATCH, GOOD, FIGURES_TO, S.sales]);
  });

  it('asks again with Today\'s refresh', async () => {
    await open();
    await tick(POLL);
    await settle();
    expect(calls('insights').length).toBeGreaterThanOrEqual(2);
  });

  it('the accountant sees the same page', async () => {
    role = 'accountant';
    await open();
    expect(headers()).toEqual([PAGE, LIST, WATCH, GOOD]);
    shows(S.supplier);
  });
});

// ---------------------------------------------------------------- On your list

describe('On your list: open and held cards, each opening "Why?" (S3)', () => {
  it('open cards, then held, in the server order; answered cards are not listed', async () => {
    await open();
    expect(button(`${TITLE.supplier_bills}.`)).toBeOnTheScreen();
    expect(button(`${TITLE.overdue_collections}.`)).toBeOnTheScreen();
    expect(button(`${TITLE.unsold_stock}. Waiting for a place.`)).toBeOnTheScreen();
    inOrder([LIST, TITLE.supplier_bills, TITLE.overdue_collections, TITLE.unsold_stock, WATCH]);
    none(TITLE.sales_fall);
    none(/₹47|₹43/); // the list names the card; its amount is on the card's page
  });

  it.each<[string, string, string]>([
    ['an open card', `${TITLE.overdue_collections}.`, '/action/overdue-collections'],
    ['a held card', `${TITLE.unsold_stock}. Waiting for a place.`, '/action/unsold-stock'],
  ])('%s opens its page', async (_name, name, path) => {
    await open();
    await fireEvent.press(button(name));
    expect(push.mock.calls).toEqual([[path]]);
  });

  it('a hidden card is still listed by its title', async () => {
    actionsAnswer = answer(ok([{ ...SUPPLIER, figure_status: 'hidden', hidden_reason: 'too_old', amount: null, amount_soon: null, figures: null }]));
    await open();
    expect(button(`${TITLE.supplier_bills}.`)).toBeOnTheScreen();
  });

  it('no open or held card: no "On your list"', async () => {
    actionsAnswer = answer(ok([DONE_SALES]));
    await open();
    expect(headers()).toEqual([PAGE, WATCH, GOOD]);
  });

  it('no Done, Dismiss or Undo on the page', async () => {
    await open();
    expect(buttons(/^(Done|Dismiss|Undo)/)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- the sentences

describe('AC-7, AC-11: each item is one sentence printed from `shown` (S4)', () => {
  it.each<[string, Row, string]>([
    ['supplier share, up', SUPPLIER_SHARE, S.supplier],
    ['customer share, down (C1)', share('customer_share', { share_pct: 61.0, cmp_pct: 63.0, change_points: -2.0 }, 'last_year'),
      'Your 3 biggest customers made 61% of sales over 90 days, down from 63%.'],
    ['a share unchanged', share('customer_share', { share_pct: 65.0, cmp_pct: 65.0, change_points: 0.0 }),
      'Your 3 biggest customers made 65% of sales over 90 days.'],
    ['a share without a comparison', ins('supplier_share', { top_supplier_share_pct: f(64.2), shown: { share_pct: 64.2 } }),
      '64.2% of your purchases over 90 days came from one supplier.'],
    ['a share just over the limit prints the limit', share('supplier_share', { share_pct: 60.0, cmp_pct: 55.0, change_points: 5.0 }),
      '60% of your purchases over 90 days came from one supplier, up from 55%.'],
    ['buying ahead, both up (B2)', BUYING, S.buying],
    ['buying ahead, sales down', buying({ purchases_change_pct: 8.0, sales_change_pct: -4.0, stock_days_change_pct: 22.5 }),
      `Purchases over 90 days are up 8% on ${LAST_YEAR}, sales are down 4%. Your stock now lasts 22.5% longer. Check whether you are buying ahead of sales.`],
    ['buying ahead, both down', buying({ purchases_change_pct: -2.0, sales_change_pct: -14.0, stock_days_change_pct: 30.0 }),
      `Purchases over 90 days are down 2% on ${LAST_YEAR}, sales are down 14%. Your stock now lasts 30% longer. Check whether you are buying ahead of sales.`],
    ['buying ahead, sales level', buying({ purchases_change_pct: 12.0, sales_change_pct: 0.0, stock_days_change_pct: 21.0 }),
      `Purchases over 90 days are up 12% on ${LAST_YEAR}, sales are level. Your stock now lasts 21% longer. Check whether you are buying ahead of sales.`],
    ['buying ahead, purchases level', buying({ purchases_change_pct: 0.0, sales_change_pct: -12.0, stock_days_change_pct: 21.0 }),
      `Purchases over 90 days are level with ${LAST_YEAR}, sales are down 12%. Your stock now lasts 21% longer. Check whether you are buying ahead of sales.`],
    ['running costs', EXPENSES, S.expenses],
    ['unsold stock', UNSOLD, S.unsold],
    ['sales up', SALES_UP, S.sales],
    ['margin up', MARGIN_UP, S.margin],
    ['margin up by exactly 1 point', ins('margin_up', { gross_margin_pct_90d: f(21, 20, 'last_year'), shown: { margin_pct: 21.0, change_points: 1.0 }, health_method: 1 }),
      `Gross margin is 21%, up 1 point on ${LAST_YEAR}.`],
    ['collections faster', COLLECT_FASTER, S.collections],
    ['stock faster', STOCK_FASTER, S.stock],
  ])('%s', async (_name, r, sentence) => {
    insightsAnswer = answer(ok([r]));
    await open();
    shows(sentence);
  });

  it('items with a vital open its page; the others are not buttons', async () => {
    insightsAnswer = answer(ok([SUPPLIER_SHARE, BUYING, EXPENSES, UNSOLD, SALES_UP, MARGIN_UP, COLLECT_FASTER, STOCK_FASTER]));
    await open();
    for (const s of [S.supplier, S.buying, S.expenses, S.sales]) expect(buttons(s)).toHaveLength(0);
    const links: [string, string][] = [
      [S.unsold, '/health/stock'], [S.margin, '/health/margin'], [S.collections, '/health/collections'], [S.stock, '/health/stock'],
    ];
    for (const [s, path] of links) {
      push.mockClear();
      await fireEvent.press(button(s)); // the spoken name is exactly the visible sentence
      expect(push.mock.calls).toEqual([[path]]);
    }
  });

  it('in rank order: watch items, then good news', async () => {
    insightsAnswer = answer(ok([SUPPLIER_SHARE, BUYING, EXPENSES, UNSOLD, SALES_UP, MARGIN_UP, COLLECT_FASTER, STOCK_FASTER]));
    await open();
    inOrder([WATCH, S.supplier, S.buying, S.expenses, S.unsold, GOOD, S.sales, S.margin, S.collections, S.stock]);
  });

  it('an unknown code is dropped and hides nothing', async () => {
    insightsAnswer = answer(ok([{ ...SALES_UP, code: 'cash_squeeze', rank: 10 }, SUPPLIER_SHARE]));
    await open();
    shows(S.supplier);
    shows(NO_GOOD);
    none(SOME_CHECKING);
  });

  it('no gain, save, free or worth wording on the page', async () => {
    insightsAnswer = answer(ok([SUPPLIER_SHARE, BUYING, EXPENSES, UNSOLD, SALES_UP, MARGIN_UP, COLLECT_FASTER, STOCK_FASTER]));
    await open();
    expect(tree()).not.toMatch(/\b(gain|save|saving|free|frees|worth)\b/i);
  });
});

// ---------------------------------------------------------------- hidden and not certified

describe('AC-6: hidden items, provisional and uncertified rules (S5)', () => {
  it('provisional rules say so', async () => {
    await open();
    shows(PROVISIONAL);
  });

  it('certified rules: no such line', async () => {
    insightsAnswer = answer(ok([{ ...SUPPLIER_SHARE, provisional: false }]));
    await open();
    none(PROVISIONAL);
  });

  it('an item being checked: the list may be incomplete', async () => {
    insightsAnswer = answer(ok([SUPPLIER_SHARE, hiddenIns('expenses_up', 'pending')]));
    await open();
    shows(SOME_CHECKING);
    none(SOME_REVIEW);
    inOrder([GOOD, SOME_CHECKING]);
  });

  it('an item waiting for review: its own line', async () => {
    insightsAnswer = answer(ok([hiddenIns('margin_up', 'rating_not_certified')]));
    await open();
    shows(SOME_REVIEW);
    none(SOME_CHECKING);
    shows(NO_GOOD);
  });

  it('both: both lines', async () => {
    insightsAnswer = answer(ok([hiddenIns('margin_up', 'card_not_certified'), hiddenIns('supplier_share', 'too_old')]));
    await open();
    shows(SOME_REVIEW);
    shows(SOME_CHECKING);
  });

  it('a hidden item shows no figure', async () => {
    insightsAnswer = answer(ok([{ ...UNSOLD, state: 'unknown', hidden_reason: 'stale' }]));
    await open();
    none(/₹/);
    shows(NO_WATCH);
  });

  it('rules not certified for this business: only that line, On your list stays', async () => {
    insightsAnswer = answer(ok(Object.keys(RANK).map((c) => ({ ...hiddenIns(c, 'not_certified'), provisional: false }))));
    await open();
    shows(NOT_CERTIFIED);
    expect(headers()).toEqual([PAGE, LIST]);
    for (const s of [NO_WATCH, NO_GOOD, SOME_REVIEW, SOME_CHECKING, FIGURES_TO]) none(s);
  });
});

// ---------------------------------------------------------------- states

describe('states (S6, S7)', () => {
  it('loading until both answers are in', async () => {
    const d = deferred();
    insightsAnswer = () => d.promise;
    await open();
    shows(LOADING);
    none(TITLE.supplier_bills);
    await act(async () => d.resolve(ok([SUPPLIER_SHARE])));
    await settle();
    none(LOADING);
    shows(S.supplier);
  });

  it('both fail: the page error, and Try again asks both again', async () => {
    insightsAnswer = answer(fail());
    actionsAnswer = answer(fail());
    await open();
    shows(LOAD_FAILED);
    expect(buttons('Try again')).toHaveLength(1);
    expect(headers()).toEqual([PAGE]);
    insightsAnswer = answer(ok([SUPPLIER_SHARE]));
    actionsAnswer = answer(ok(CARDS));
    await fireEvent.press(button('Try again'));
    await settle();
    none(LOAD_FAILED);
    shows(S.supplier);
    expect(button(`${TITLE.supplier_bills}.`)).toBeOnTheScreen();
  });

  it('Today cannot load: the page error', async () => {
    headerAnswer = async () => fail();
    await open();
    shows(LOAD_FAILED);
  });

  it('only the insights fail: On your list stays, the insights say so, Try again asks only them', async () => {
    insightsAnswer = answer(fail());
    await open();
    expect(headers()).toEqual([PAGE, LIST]);
    shows(INSIGHTS_FAILED);
    none(LOAD_FAILED);
    none(NO_WATCH);
    expect(buttons('Try again')).toHaveLength(1);
    const before = calls('actions').length;
    insightsAnswer = answer(ok([SUPPLIER_SHARE]));
    await fireEvent.press(button('Try again'));
    await settle();
    none(INSIGHTS_FAILED);
    shows(S.supplier);
    expect(calls('insights')).toHaveLength(2);
    expect(calls('actions')).toHaveLength(before);
  });

  it('only the cards fail: the insights stay, the list says so, Try again asks only the cards', async () => {
    actionsAnswer = answer(fail());
    await open();
    expect(headers()).toEqual([PAGE, WATCH, GOOD]);
    shows(ACTIONS_FAILED);
    shows(S.supplier);
    expect(buttons('Try again')).toHaveLength(1);
    actionsAnswer = answer(ok(CARDS));
    await fireEvent.press(button('Try again'));
    await settle();
    none(ACTIONS_FAILED);
    expect(headers()).toEqual([PAGE, LIST, WATCH, GOOD]);
    expect(calls('insights')).toHaveLength(1);
  });

  it('an answer that is not a list reads as failed', async () => {
    insightsAnswer = answer(ok({ code: 'supplier_share' }));
    await open();
    shows(INSIGHTS_FAILED);
  });

  it('sales staff: no request, the two empty lines', async () => {
    role = 'sales_staff';
    await open();
    expect(calls('insights')).toHaveLength(0);
    expect(calls('actions')).toHaveLength(0);
    expect(headers()).toEqual([PAGE, WATCH, GOOD]);
    shows(NO_WATCH);
    shows(NO_GOOD);
    expect(replace).not.toHaveBeenCalled();
  });

  it.each([['no business', null], ['access removed', NEXA]])('goes to Today with %s', async (_name, stored) => {
    store.get.mockResolvedValue(stored);
    headerAnswer = async () => ok([]);
    await open();
    expect(replace).toHaveBeenCalledWith('/');
    expect(calls('insights')).toHaveLength(0);
  });

  it('"Back to Today" goes back', async () => {
    await open();
    await fireEvent.press(button('Back to Today'));
    expect(replace).toHaveBeenCalledWith('/');
  });
});

// ---------------------------------------------------------------- another business

describe("another business's late answer is dropped (S8)", () => {
  it('the earlier business answers after the switch: not shown; the new one is', async () => {
    const late = deferred();
    const next = deferred();
    insightsAnswer = (args) => (args.p_business_id === NEXA ? late.promise : next.promise);
    await open();
    business = OTHER;
    await tick(POLL);
    await settle();
    expect(calls('insights').at(-1)).toEqual({ p_business_id: OTHER });
    await act(async () => late.resolve(ok([SUPPLIER_SHARE, UNSOLD])));
    await settle();
    none(S.supplier);
    none(S.unsold);
    await act(async () => next.resolve(ok([SALES_UP])));
    await settle();
    shows(S.sales);
    none(S.supplier);
  });

  it("the earlier business's insights leave the screen at once", async () => {
    await open();
    shows(S.supplier);
    business = OTHER;
    insightsAnswer = () => new Promise(() => {});
    await tick(POLL);
    await settle();
    none(S.supplier);
  });
});

// ---------------------------------------------------------------- AC-12: privacy

describe('AC-12: nothing private in the console or the address (S9)', () => {
  it('a visit and taps log nothing and give the router only page addresses', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => undefined));
    try {
      await open();
      await fireEvent.press(button(`${TITLE.supplier_bills}.`));
      await fireEvent.press(button(S.unsold));
      await fireEvent.press(button('Back to Today'));
      for (const s of spies) expect(s).not.toHaveBeenCalled();
      const routed = (['push', 'replace', 'navigate', 'setParams'] as const).flatMap((m) => (router[m] as unknown as jest.Mock).mock.calls);
      expect(routed.flat().every((p) => p === '/' || /^\/(action\/[a-z]+(-[a-z]+)*|health\/(cash|margin|collections|stock))$/.test(String(p)))).toBe(true);
      expect(JSON.stringify(routed)).not.toMatch(/a-supplier_bills|330000|NEXA|10000000-/);
    } finally {
      for (const s of spies) s.mockRestore();
    }
  });
});

// ---------------------------------------------------------------- AC-13: menu

describe("AC-13: one tap from Today's menu (S10)", () => {
  it('All insights is in the menu, between the Classic dashboard and All tasks', () => {
    expect(MENU_PAGES.find((p) => p.key === 'insights')).toEqual({
      key: 'insights',
      label: 'All insights',
      helper: 'What to watch, and what went well',
      href: '/insights',
    });
    expect(MENU_PAGES.map((p) => p.key)).toEqual(['dashboard', 'insights', 'tasks', 'data-connection']);
  });
});

// ---------------------------------------------------------------- review of e0752b4 (S11)

/** The node or one of its parents announces changes politely (as VitalScreen.test.tsx). */
function politeAround(node: unknown): boolean {
  let n = node as { props?: Record<string, unknown>; parent?: unknown } | null;
  while (n) {
    const live = n.props?.['aria-live'] ?? n.props?.accessibilityLiveRegion;
    if (live === 'polite') return true;
    n = (n.parent ?? null) as typeof n;
  }
  return false;
}

describe('I-1: the 10-minute rule and a refresh that replaces the list (as the Classic dashboard)', () => {
  it('a failed refresh keeps the items under 10 minutes, then they go; a good answer brings them back', async () => {
    await open();
    expect(calls('insights')).toHaveLength(1);
    await tick(POLL); // good answer at 5 minutes
    await settle();
    expect(calls('insights')).toHaveLength(2);
    insightsAnswer = answer(fail());
    await tick(POLL); // failed at 10 minutes: the 5-minute answer is kept
    await settle();
    expect(calls('insights')).toHaveLength(3);
    shows(S.supplier);
    shows(S.sales);
    none(INSIGHTS_FAILED);
    await tick(POLL); // failed at 15 minutes: the last good answer is 10 minutes old
    await settle();
    none(S.supplier);
    none(S.sales);
    shows(INSIGHTS_FAILED);
    expect(button(`${TITLE.supplier_bills}.`)).toBeOnTheScreen(); // the cards are not part of it
    insightsAnswer = answer(ok([SUPPLIER_SHARE]));
    await tick(POLL);
    await settle();
    shows(S.supplier);
    none(INSIGHTS_FAILED);
  });

  it('the items go at 10 minutes even when the good answer landed a moment after the poll', async () => {
    await open();
    const good = headerAnswer;
    headerAnswer = async () => {
      await new Promise((r) => { setTimeout(r, 50); });
      return good();
    };
    await tick(POLL + 60); // Today answered 50 ms after the poll; the insights were asked for then
    await settle();
    headerAnswer = good;
    insightsAnswer = answer(fail());
    await tick(POLL - 60);
    await tick(POLL); // the failed answer lands 50 ms short of 10 minutes
    await settle();
    shows(S.supplier);
    await tick(100);
    await settle();
    none(S.supplier);
    shows(INSIGHTS_FAILED);
  });

  it('a failed answer asked before the 10 minutes but landing after them removes the items', async () => {
    await open();
    const good = headerAnswer;
    headerAnswer = async () => {
      await new Promise((r) => { setTimeout(r, 50); });
      return good();
    };
    await tick(POLL + 60); // the good answer was asked for 50 ms after the 5-minute poll
    await settle();
    headerAnswer = good;
    insightsAnswer = answer(fail());
    await tick(POLL - 60); // failed at 10 minutes: kept
    await settle();
    shows(S.supplier);
    insightsAnswer = async () => {
      await new Promise((r) => { setTimeout(r, 200); });
      return fail();
    };
    await tick(POLL); // asked 50 ms before the good answer is 10 minutes old; the failure lands 150 ms after
    await settle();
    await tick(250);
    await settle();
    none(S.supplier);
    shows(INSIGHTS_FAILED);
  });

  it('a new answer replaces the list: an item it no longer sends leaves the screen', async () => {
    await open();
    shows(S.unsold);
    shows(S.sales);
    insightsAnswer = answer(ok([SUPPLIER_SHARE]));
    await tick(POLL);
    await settle();
    shows(S.supplier);
    none(S.unsold);
    none(S.sales);
    shows(NO_GOOD);
  });
});

describe('N-2: a shown item without its date', () => {
  it.each<[string, unknown]>([['no date', null], ['not a date', '24 Dec 2026']])('%s: not listed, the list may be incomplete', async (_name, date) => {
    insightsAnswer = answer(ok([{ ...UNSOLD, as_of_date: date }, SALES_UP]));
    await open();
    none(S.unsold);
    none(/₹3,30,000/);
    shows(NO_WATCH);
    shows(S.sales);
    shows(SOME_CHECKING);
  });
});

describe('N-4: the lines that replace or qualify the list are read out politely', () => {
  it('the two empty lines', async () => {
    insightsAnswer = answer(ok([]));
    await open();
    expect(politeAround(screen.getByText(NO_WATCH))).toBe(true);
    expect(politeAround(screen.getByText(NO_GOOD))).toBe(true);
  });

  it('"Some figures are being checked" and "Some insights appear once…"', async () => {
    insightsAnswer = answer(ok([SUPPLIER_SHARE, hiddenIns('margin_up', 'rating_not_certified'), hiddenIns('expenses_up', 'pending')]));
    await open();
    expect(politeAround(screen.getByText(SOME_REVIEW))).toBe(true);
    expect(politeAround(screen.getByText(SOME_CHECKING))).toBe(true);
  });

  it('a listed sentence is not a live region (the check can tell)', async () => {
    await open();
    expect(politeAround(screen.getByText(S.supplier))).toBe(false);
  });
});

describe('N-5: no review line beside the loading line', () => {
  it('insights in, cards still loading: only the loading line', async () => {
    const d = deferred();
    actionsAnswer = () => d.promise;
    await open();
    shows(LOADING);
    none(PROVISIONAL);
    await act(async () => d.resolve(ok(CARDS)));
    await settle();
    none(LOADING);
    shows(PROVISIONAL);
  });

  it('a refresh of failed cards: the loading line again, still no review line', async () => {
    actionsAnswer = answer(fail());
    await open();
    shows(ACTIONS_FAILED);
    shows(PROVISIONAL);
    actionsAnswer = () => new Promise(() => {});
    await tick(POLL);
    await settle();
    shows(LOADING);
    none(PROVISIONAL);
  });
});

describe('N-6: rules not certified, rows provisional', () => {
  it('every row provisional and not_certified: only "Insights appear once…", never the review line', async () => {
    insightsAnswer = answer(ok(Object.keys(RANK).map((c) => ({ ...hiddenIns(c, 'not_certified'), provisional: true }))));
    await open();
    shows(NOT_CERTIFIED);
    expect(politeAround(screen.getByText(NOT_CERTIFIED))).toBe(true);
    none(PROVISIONAL);
    for (const s of [NO_WATCH, NO_GOOD, SOME_REVIEW, SOME_CHECKING, FIGURES_TO]) none(s);
    expect(headers()).toEqual([PAGE, LIST]);
  });
});

describe('N-7: a share whose printed level equals its printed comparison', () => {
  it.each<[string, Row, string]>([
    ['supplier, 73.04 against 72.96', share('supplier_share', { share_pct: 73.0, cmp_pct: 73.0, change_points: 0.1 }),
      '73% of your purchases over 90 days came from one supplier.'],
    ['customers, 64.96 against 65.04', share('customer_share', { share_pct: 65.0, cmp_pct: 65.0, change_points: -0.1 }, 'last_year'),
      'Your 3 biggest customers made 65% of sales over 90 days.'],
  ])('%s: no "up from" or "down from"', async (_name, r, sentence) => {
    insightsAnswer = answer(ok([r]));
    await open();
    shows(sentence);
    none(/(up|down) from/);
  });

  it('a printed difference keeps its comparison (73% against 72.9%)', async () => {
    insightsAnswer = answer(ok([share('supplier_share', { share_pct: 73.0, cmp_pct: 72.9, change_points: 0.1 })]));
    await open();
    shows('73% of your purchases over 90 days came from one supplier, up from 72.9%.');
  });
});
