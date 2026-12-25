/**
 * 06c PR-E step 2 — All tasks, the screen (AC-1, 2, 3, 12, 13 unit part; plan-06c "Screens / All tasks"). Mocked
 * Supabase client (answers by function name), session, store and router; fake timers only (system clock 18:30 IST
 * Thu 24 Dec 2026; this week is Mon 21 to Sat 26 Dec). Copy is written out here, never imported. Rows are the shape
 * of 06a's `metrics.actions` (supabase/migrations/20261226000301_action_rules.sql); the grouping is toTasks
 * (packages/shared/src/tasks.test.ts, choices T1 to T8).
 *
 * Contract (plan-06c "Interfaces / App"):
 *   app/(app)/tasks.tsx renders <TasksScreen /> (no props), as dashboard.tsx renders DashboardScreen.
 *   TasksScreen finds the business with useTodayHeader, reads the cards with useActions(…, { names: false }) (one
 *   `actions` call, never `action_why`), groups them with toTasks and opens a card's "Why?" page at /action/<type>.
 *
 * Choices (tester, 2026-12-25; settled from the plan's sketch and 06b's texts):
 *  K1 Header: title "All tasks" (a header, focus target as on every page), under it "This week, Monday to Saturday",
 *     then the freshness line as on the dashboard ("Data status: …"); "Back to Today" → router.replace('/').
 *  K2 Group headings (header role), in toTasks' order: "Overdue" · each day as "Thursday 24 December" (full weekday,
 *     day, full month; no "today" in the heading) · "Waiting for a place" · "Earlier".
 *     06c review: a day outside this week gets the same heading ("Monday 28 December"): an open card due after
 *     Saturday (T4), and a card with no due day answered or closed this week sits under that day (T5).
 *  K3 A row shows: the card's title (06b's titles) · its amount in exact rupees as on the "Why?" rows, so the shown and spoken text agree ("₹47,09,245";
 *     an estimate "about ₹70,000 less profit a month") or, when the figure is hidden, only the reason in the health
 *     section's words ("Waiting for Tally to sync again"); a closed card shows neither · the status in words, as its
 *     own text, with an icon beside it (the icon is not part of the words).
 *  K4 Status words:
 *       open, due today          "Open, due today"
 *       open, due another day    "Open, due Sat"                    (weekday only; the heading gives the date)
 *       open, overdue            "Overdue since Tue 22 Dec"         (06b's day format, the due day)
 *       done                     "Done, we check Tally until Tue 5 Jan" ("Done, we check Tally" without a day)
 *       dismissed                "Dismissed: already handled" / "Dismissed: not relevant" /
 *                                "Dismissed: figure looks wrong" / "Dismissed" (unknown reason)
 *       closed                   "Confirmed by Tally" / "No longer needed" (06b's closed texts)
 *       held                     "Waiting for a place"
 *  K5 One spoken label per row: the parts joined as ActionScreen's amount label does (each ends with ".", joined by
 *     " "): [day heading, only in a day group] · title · amount (exact rupees, "₹47,09,245"; estimate: its shown line)
 *     or the hidden reason · status. E.g. "Thursday 24 December. Decide which supplier bills to pay first.
 *     ₹47,09,245. Open, due today." (the plan's sketch said "₹43.7 lakh"; 06b reads exact rupees, so exact here).
 *  K6 Rows of open and held cards are buttons (named by that label) that push '/action/<type>' ('_' → '-'), for the
 *     owner and the accountant alike; hidden ones too (the page then shows the reason). Rows of answered and closed
 *     cards are not buttons (ActionScreen sends a card answered elsewhere, or closed, back to Today), but keep the
 *     same one spoken label. No Done, Dismiss or Undo on this page.
 *     06c review: a card answered in an earlier week (still live) is listed under Earlier like any answered row: not
 *     a button, the same one label (no day), its answer's status; the page is then not empty.
 *  K7 States: loading "Loading your figures"; a failed cards or Today request "We couldn't load your figures. Try
 *     again." with "Try again" that asks again; empty "No actions this week from the figures we could check." (no
 *     group heading). Sales staff: the empty line, with no `actions` request. No business or access removed (Today
 *     has no rows): back to Today, as the dashboard does.
 *  K8 Menu: MENU_PAGES gains { key: 'tasks', label: 'All tasks', helper: 'Every action this week, by day',
 *     href: '/tasks' }, after the Classic dashboard and before Data connection (plan order; All insights goes between
 *     dashboard and tasks in PR-G).
 *  K9 Privacy (AC-12): nothing is logged; the router only ever gets '/action/<type>' or '/'.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { MENU_PAGES } from '../../navigation/menuItems';
import { TasksScreen } from './TasksScreen';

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

const TITLE = {
  supplier_bills: 'Decide which supplier bills to pay first',
  overdue_collections: 'Collect overdue customer bills',
  unsold_stock: "Decide what to do with stock that isn't selling",
  margin_fall: 'Find out why your margin fell',
  sales_fall: 'Find out who is buying less',
};
const PAGE = 'All tasks';
const PERIOD = 'This week, Monday to Saturday';
const LOADING = 'Loading your figures';
const LOAD_FAILED = "We couldn't load your figures. Try again.";
const EMPTY = 'No actions this week from the figures we could check.';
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
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), cash_bank_balance: f(4773349.71), rating_method: 1 },
});
const COLLECT = card('overdue_collections', {
  vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26',
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), rating_method: 1 },
});
const STOCK = card('unsold_stock', {
  vital: 'stock', amount: 330000, kind: 'in_stock', rating: 'watch',
  figures: { stock_unsold_90d: f(330000), stock_value: f(2750000), rating_method: 1 },
});
const MARGIN = card('margin_fall', {
  vital: 'margin', amount: 70000, kind: 'profit_month', confidence: 'medium', rating: 'watch', due_on: '2026-12-22', overdue: true,
  first_on: '2026-12-14', figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), rating_method: 1 },
});
const SALES = card('sales_fall', {
  amount: 26000, kind: 'profit_month', confidence: 'medium', rating: 'watch', due_on: '2026-12-23',
  figures: { net_sales_90d: f(12000000, 14000000, 'last_year'), rating_method: 1 },
});
const hidden = (base: Row, reason: string): Row => ({
  ...base, figure_status: 'hidden', hidden_reason: reason, rating: null, amount: null, amount_soon: null, figures: null, as_of_date: null, source_as_of: null,
});
/** Answered this week (Tue 22 Dec 10:30 IST). */
const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', overdue: false, acted_at: '2026-12-22T05:00:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
const dismissed = (base: Row, reason: string, over: Row = {}): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: '2027-01-21', ...over });
const closed = (base: Row, how: string, over: Row = {}): Row => ({
  ...base, state: 'closed', overdue: false, figure_status: 'none', hidden_reason: null, rating: null, amount: null, amount_soon: null,
  figures: null, as_of_date: null, source_as_of: null, closed_on: '2026-12-23', close_reason: how, ...over,
});
const held = (base: Row): Row => ({ ...base, state: 'held', due_on: null, overdue: false });

/** The week of the plan's sketch, in the server's order. */
const WEEK = [
  MARGIN, // overdue
  SUPPLIER, // Thu, today
  COLLECT, // Sat
  held(STOCK),
  done(SALES), // Wed
  closed(COLLECT, 'cleared', { id: 'c-collect', due_on: '2026-12-17' }), // earlier
];

// ---------------------------------------------------------------- answers

type Res = { data: unknown; error: unknown };
type Answer = () => Promise<Res>;
const ok = (data: unknown): Res => ({ data, error: null });
const fail = (): Res => ({ data: null, error: { message: 'e', details: null, hint: null, code: 'XX000' } });
const answer = (r: Res): Answer => () => Promise.resolve(r);
function deferred() {
  let resolve!: (r: Res) => void;
  const promise = new Promise<Res>((r) => { resolve = r; });
  return { promise, resolve };
}

let role: string;
let headerAnswer: () => Promise<Res>;
let actionsAnswer: Answer;

const calls = (fn: string) => rpc.mock.calls.filter((c) => c[0] === fn).map((c) => c[1] as Record<string, unknown>);

/** Cold-start warm-up, as in TodayScreen.test.tsx (loads RN's lazy modules outside any test). */
beforeAll(async () => {
  jest.useFakeTimers({ now: NOW });
  rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  await render(<TasksScreen />);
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
  headerAnswer = async () => ok([{ business_id: NEXA, business_name: 'Nexa Electronics (sample)', sector: 'electronics', role, as_of: AS_OF, freshness_status: 'fresh' }]);
  actionsAnswer = answer(ok(WEEK));
  rpc.mockImplementation((fn: string) => {
    if (fn === 'today_header') return headerAnswer();
    if (fn === 'today_checks')
      return Promise.resolve(ok([{ business_id: NEXA, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF }]));
    if (fn === 'actions') return actionsAnswer();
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
  await render(<TasksScreen />);
  await settle();
}
const headers = () => screen.getAllByRole('header').map((h) => h.props.accessibilityLabel ?? [h.props.children].flat(Infinity).join(''));
const button = (name: string | RegExp) => screen.getByRole('button', { name });
const buttons = (name: RegExp) => screen.queryAllByRole('button', { name });
const label = (re: RegExp) => screen.getByLabelText(re).props.accessibilityLabel as string;
const none = (s: string | RegExp) => expect(screen.queryAllByText(s)).toHaveLength(0);

// ---------------------------------------------------------------- AC-1: groups

describe('AC-1: the week grouped by day', () => {
  it('header, period and freshness line (K1)', async () => {
    await open();
    expect(screen.getByRole('header', { name: PAGE })).toBeOnTheScreen();
    expect(screen.getByText(PERIOD)).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: /)).toBeOnTheScreen();
  });

  it('group headings in order: Overdue, each day with an item, Waiting for a place, Earlier (K2)', async () => {
    await open();
    expect(headers()).toEqual([
      PAGE,
      'Overdue',
      'Wednesday 23 December',
      'Thursday 24 December',
      'Saturday 26 December',
      WAITING,
      'Earlier',
    ]);
  });

  it('each row sits under its heading, in the server order (tree order)', async () => {
    await open();
    const json = JSON.stringify(screen.toJSON());
    const at = (s: string) => json.indexOf(JSON.stringify(s));
    const seq = [
      'Overdue', TITLE.margin_fall,
      'Wednesday 23 December', TITLE.sales_fall,
      'Thursday 24 December', TITLE.supplier_bills,
      'Saturday 26 December', TITLE.overdue_collections,
      WAITING, TITLE.unsold_stock,
      'Earlier',
    ].map(at);
    expect(seq.every((i) => i >= 0)).toBe(true);
    expect([...seq].sort((x, y) => x - y)).toEqual(seq);
    // the closed collections card is after "Earlier"
    expect(json.lastIndexOf(JSON.stringify(TITLE.overdue_collections))).toBeGreaterThan(at('Earlier'));
  });

  it('one spoken label per row: day, title, exact amount, status (K5)', async () => {
    await open();
    expect(button('Thursday 24 December. Decide which supplier bills to pay first. ₹47,09,245. Open, due today.')).toBeOnTheScreen();
    expect(button('Saturday 26 December. Collect overdue customer bills. ₹43,70,000. Open, due Sat.')).toBeOnTheScreen();
    expect(button("Decide what to do with stock that isn't selling. ₹3,30,000. Waiting for a place.")).toBeOnTheScreen();
    const margin = label(/^Overdue\. Find out why your margin fell\./);
    expect(margin).toContain('about ₹70,000 less profit a month');
    expect(margin).toMatch(/Overdue since Tue 22 Dec\.$/);
    expect(label(/^Wednesday 23 December\. Find out who is buying less\./)).toMatch(/Done, we check Tally until Tue 5 Jan\.$/);
    expect(screen.getByLabelText('Collect overdue customer bills. No longer needed.')).toBeOnTheScreen();
  });

  it('visible: amounts in exact rupees and the status in words (K3, K4)', async () => {
    await open();
    expect(screen.getByText('₹47,09,245')).toBeOnTheScreen();
    expect(screen.getByText('₹43,70,000')).toBeOnTheScreen();
    expect(screen.getByText('₹3,30,000')).toBeOnTheScreen();
    expect(screen.getByText('about ₹70,000 less profit a month')).toBeOnTheScreen();
    for (const s of ['Open, due today', 'Open, due Sat', 'Overdue since Tue 22 Dec', 'Done, we check Tally until Tue 5 Jan', 'No longer needed']) {
      expect(screen.getByText(s)).toBeOnTheScreen();
    }
    // "Waiting for a place" is both the group heading and the held row's status
    expect(screen.getAllByText(WAITING)).toHaveLength(2);
  });

  it.each<[string, Row, string]>([
    ['already handled', dismissed(SUPPLIER, 'already_handled'), 'Dismissed: already handled'],
    ['not relevant', dismissed(SUPPLIER, 'not_relevant'), 'Dismissed: not relevant'],
    ['figure looks wrong', dismissed(SUPPLIER, 'figure_looks_wrong', { returns_on: null }), 'Dismissed: figure looks wrong'],
    ['an unknown reason', dismissed(SUPPLIER, 'too_busy'), 'Dismissed'],
    ['done without a return day', done(SUPPLIER, { returns_on: null }), 'Done, we check Tally'],
    ['confirmed', closed(SUPPLIER, 'confirmed'), 'Confirmed by Tally'],
    ['an unknown close reason', closed(SUPPLIER, 'gone'), 'No longer needed'],
  ])('status: %s (K4)', async (_name, r, status) => {
    actionsAnswer = answer(ok([r]));
    await open();
    expect(screen.getByText(status)).toBeOnTheScreen();
    expect(screen.getByLabelText(new RegExp(`${status.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\.$`))).toBeOnTheScreen();
  });

  it('a closed card shows no amount and no reason (K3)', async () => {
    actionsAnswer = answer(ok([closed(SUPPLIER, 'cleared')]));
    await open();
    none(/₹/);
    none('Not enough data yet');
    expect(screen.getByLabelText('Thursday 24 December. Decide which supplier bills to pay first. No longer needed.')).toBeOnTheScreen();
  });

  it('reads the cards once, without the largest names', async () => {
    await open();
    expect(calls('actions')).toEqual([{ p_business_id: NEXA }]);
    expect(calls('action_why')).toHaveLength(0);
  });

  it('no Done, Dismiss or Undo on the page (K6)', async () => {
    await open();
    expect(buttons(/^(Done|Dismiss|Undo)/)).toHaveLength(0);
  });

  it('asks again with Today\'s refresh', async () => {
    await open();
    await tick(POLL);
    await settle();
    expect(calls('actions').length).toBeGreaterThanOrEqual(2);
  });
});

// ---------------------------------------------------------------- AC-2: tap through

describe('AC-2: a row opens "Why?"', () => {
  it.each<[string, RegExp, string]>([
    ['an open card', /^Thursday 24 December\. Decide which supplier bills/, '/action/supplier-bills'],
    ['an overdue card', /^Overdue\. Find out why your margin fell/, '/action/margin-fall'],
    ['a held card', /^Decide what to do with stock/, '/action/unsold-stock'],
  ])('%s', async (_name, name, path) => {
    await open();
    await fireEvent.press(button(name));
    expect(push.mock.calls).toEqual([[path]]);
  });

  it('answered and closed rows are not buttons (K6)', async () => {
    await open();
    expect(buttons(/Find out who is buying less/)).toHaveLength(0);
    expect(buttons(/No longer needed/)).toHaveLength(0);
    expect(screen.getAllByRole('button').filter((b) => /^(Overdue|Wednesday|Thursday|Saturday|Decide|Collect|Find)/.test(b.props.accessibilityLabel ?? ''))).toHaveLength(4);
  });

  it('the accountant gets the same rows and buttons', async () => {
    role = 'accountant';
    await open();
    await fireEvent.press(button(/^Saturday 26 December\. Collect overdue customer bills/));
    expect(push.mock.calls).toEqual([['/action/overdue-collections']]);
    expect(buttons(/^(Done|Dismiss|Undo)/)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- 06c review: days without a due day, days outside the week

describe('06c review: where a card without a due day, or due after this week, is listed', () => {
  it('a held card done this week sits under the day it was done, not a button', async () => {
    actionsAnswer = answer(ok([done(STOCK, { due_on: null })]));
    await open();
    expect(headers()).toEqual([PAGE, 'Tuesday 22 December']);
    expect(
      screen.getByLabelText("Tuesday 22 December. Decide what to do with stock that isn't selling. ₹3,30,000. Done, we check Tally until Tue 5 Jan."),
    ).toBeOnTheScreen();
    expect(buttons(/Decide what to do with stock/)).toHaveLength(0);
  });

  it('an open card due next Monday has its own day heading and opens "Why?"', async () => {
    actionsAnswer = answer(ok([SUPPLIER, { ...COLLECT, due_on: '2026-12-28' }]));
    await open();
    expect(headers()).toEqual([PAGE, 'Thursday 24 December', 'Monday 28 December']);
    await fireEvent.press(button('Monday 28 December. Collect overdue customer bills. ₹43,70,000. Open, due Mon.'));
    expect(push.mock.calls).toEqual([['/action/overdue-collections']]);
  });
});

// ---------------------------------------------------------------- AC-3: hidden

describe('AC-3: a hidden figure: no amount, only the reason', () => {
  it('open and held rows', async () => {
    actionsAnswer = answer(ok([hidden(COLLECT, 'too_old'), held(hidden(STOCK, 'check_failed'))]));
    await open();
    none(/₹/);
    expect(screen.getByText('Waiting for Tally to sync again')).toBeOnTheScreen();
    expect(screen.getByText('Being checked against Tally')).toBeOnTheScreen();
    expect(button('Saturday 26 December. Collect overdue customer bills. Waiting for Tally to sync again. Open, due Sat.')).toBeOnTheScreen();
    expect(button("Decide what to do with stock that isn't selling. Being checked against Tally. Waiting for a place.")).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- states

describe('states (K7)', () => {
  it('loading, until the cards arrive', async () => {
    const d = deferred();
    actionsAnswer = () => d.promise;
    await open();
    expect(screen.getByText(LOADING)).toBeOnTheScreen();
    expect(screen.getByRole('header', { name: PAGE })).toBeOnTheScreen();
    await act(async () => d.resolve(ok(WEEK)));
    await settle();
    none(LOADING);
    expect(screen.getByRole('header', { name: 'Overdue' })).toBeOnTheScreen();
  });

  it('the cards fail: the error, and Try again asks again', async () => {
    actionsAnswer = answer(fail());
    await open();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
    expect(replace).not.toHaveBeenCalled();
    actionsAnswer = answer(ok(WEEK));
    await fireEvent.press(button('Try again'));
    await settle();
    none(LOAD_FAILED);
    expect(screen.getByRole('header', { name: 'Overdue' })).toBeOnTheScreen();
  });

  it('Today cannot load: the error', async () => {
    headerAnswer = async () => fail();
    await open();
    expect(screen.getByText(LOAD_FAILED)).toBeOnTheScreen();
  });

  it('no actions: one line, no group, never "all is well"', async () => {
    actionsAnswer = answer(ok([]));
    await open();
    expect(screen.getByText(EMPTY)).toBeOnTheScreen();
    expect(headers()).toEqual([PAGE]);
    none(/all is well|all good|nothing to worry/i);
  });

  it('06c review: only an answer from an earlier week: listed under Earlier, not the empty line', async () => {
    // was: the empty line
    actionsAnswer = answer(ok([done(SUPPLIER, { acted_at: '2026-12-10T05:00:00+00:00', due_on: '2026-12-10' })]));
    await open();
    none(EMPTY);
    expect(headers()).toEqual([PAGE, 'Earlier']);
    expect(screen.getByLabelText('Decide which supplier bills to pay first. ₹47,09,245. Done, we check Tally until Tue 5 Jan.')).toBeOnTheScreen();
    expect(buttons(/Decide which supplier bills/)).toHaveLength(0);
  });

  it('sales staff: the empty line, without asking for the cards', async () => {
    role = 'sales_staff';
    await open();
    expect(screen.getByText(EMPTY)).toBeOnTheScreen();
    expect(calls('actions')).toHaveLength(0);
    expect(replace).not.toHaveBeenCalled();
  });

  it.each([['no business', null], ['access removed', NEXA]])('goes to Today with %s', async (_name, stored) => {
    store.get.mockResolvedValue(stored);
    headerAnswer = async () => ok([]);
    await open();
    expect(replace).toHaveBeenCalledWith('/');
    expect(calls('actions')).toHaveLength(0);
  });

  it('"Back to Today" goes back', async () => {
    await open();
    await fireEvent.press(button('Back to Today'));
    expect(replace).toHaveBeenCalledWith('/');
  });
});

// ---------------------------------------------------------------- AC-12: privacy

describe('AC-12: nothing private in the console or the address (K9)', () => {
  it('a visit and a tap log nothing and give the router only the card type', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => undefined));
    try {
      await open();
      await fireEvent.press(button(/^Thursday 24 December\. Decide which supplier bills/));
      await fireEvent.press(button('Back to Today'));
      for (const s of spies) expect(s).not.toHaveBeenCalled();
      const routed = (['push', 'replace', 'navigate', 'setParams'] as const).flatMap((m) => (router[m] as unknown as jest.Mock).mock.calls);
      expect(routed.flat().every((p) => p === '/' || /^\/action\/[a-z]+(-[a-z]+)*$/.test(String(p)))).toBe(true);
      expect(JSON.stringify(routed)).not.toMatch(/a-supplier_bills|4709245|NEXA|10000000-/);
    } finally {
      for (const s of spies) s.mockRestore();
    }
  });
});

// ---------------------------------------------------------------- AC-13: menu

describe('AC-13: one tap from Today\'s menu (K8)', () => {
  it('All tasks is in the menu, after the Classic dashboard and All insights, before Data connection', () => {
    expect(MENU_PAGES.find((p) => p.key === 'tasks')).toEqual({
      key: 'tasks',
      label: 'All tasks',
      helper: 'Every action this week, by day',
      href: '/tasks',
    });
    // 06c PR-G: + 'insights' (plan order: Classic dashboard, All insights, All tasks, Data connection)
    expect(MENU_PAGES.map((p) => p.key)).toEqual(['dashboard', 'insights', 'tasks', 'data-connection']);
  });
});
