/**
 * 06b PR-C step 2 — Today asks for the action cards and saves the owner's taps (AC-1 to 11, 14, 16; D1, D4). Mocked
 * Supabase client (answers by function name), session and store; fake timers only (system clock 18:30 IST Thu 24 Dec
 * 2026). The section's texts are tested in features/actions/ActionsSection.test.tsx; here only what proves the flow.
 *
 * Contract (plan-06b "Interfaces", literal unless named in Choices):
 *   useActions(businessId | null, refreshKey) → { actions, loading, tap(id, tap, reason?), saving, failed } (+ `largest`,
 *   ActionsSection.test.tsx C1). Asks rpc('actions', { p_business_id }) with Today's 10 s limit, then for each open card
 *   whose figure is shown rpc('action_why', { p_action_id, p_limit: 2 }) for the names; a failed name request leaves the
 *   card without names. Same loading and 10-minute rules as useHealth. `tap` calls rpc('tap_action', { p_action_id,
 *   p_tap, p_reason? }); nothing changes on screen until the server answers; after success, AIB61 or AIB62 it asks for
 *   the cards again; 55P03 is tried twice more, one second apart.
 * Rows are the shape of 06a's `metrics.actions` and `metrics.action_why` (supabase/migrations/20261226000301_action_rules.sql).
 * Choices (tester, 2026-12-25), beside ActionsSection.test.tsx's:
 *  T1 the cards are asked for exactly when the health section is (header `fresh` or `stale`, not sales staff), after
 *     the two health calls.
 *  T2 D1: with an open card the section is above Business health; without one, its lines are below it.
 *  T3 the no-action line needs the health section on screen (AC-3); with health missing and cards open, the cards show
 *     and the empty box does not ("Your advice will appear here" would be false).
 *  T4 any error other than 55P03, AIB61 and AIB62, or a rejected request, shows "We couldn't save that. Try again."
 *     at once, with no retry; while a tap is being saved its card's buttons send nothing more.
 *  T5 D4: a vital with an open card has the line "On your list, due Thu" (weekday of the due day) on its tile.
 *  T6 the role comes from Today's header: only `owner` may tap.
 * Settled after review (plan-06b "reviewer · PR-C", changes 2 to 5; tester, 2026-12-25):
 *  T7 the names: `action_why` rows with an amount of 0 or less are left out (an improved item, a credit); an estimate
 *     card lists the rest without amounts ("Largest: A, B").
 *  T8 D4 for an overdue card: the tile says "On your list, overdue" (no weekday).
 *  T9 after a saved tap (or AIB61/AIB62) whose reload fails, the cards are asked once more, within 1 s, and then not
 *     again until the next poll; a tap that failed (any error, a rejection, 55P03 three times) also asks for the cards
 *     once, and "We couldn't save that. Try again." stays after that answer.
 *  T10 "Figure looks wrong" is reported only when the card was among the open cards on screen before the tap.
 *  T11 another business frees the buttons at once (`saving` null, `failed` null in the same render); the old tap's
 *     end then changes nothing: no message, no `saving`, no reload of either business.
 *  T12 an answer to an earlier request for the cards that arrives after a tap's reload is not shown.
 */
import { act, fireEvent, render, renderHook, screen, within } from '@testing-library/react-native';
import { AppState } from 'react-native';

import { reportFigureLooksWrong } from '../../lib/figureReport';
import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { useActions } from '../actions/useActions';
import { TodayScreen } from './TodayScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: {
    auth: { getSession: jest.fn(), onAuthStateChange: jest.fn(), signOut: jest.fn() },
    rpc: jest.fn(),
    from: jest.fn(),
    schema: jest.fn(),
  },
}));

jest.mock('../../lib/figureReport', () => ({ reportFigureLooksWrong: jest.fn() }));
jest.mock('../../lib/session', () => ({
  useSession: jest.fn(),
  SessionProvider: ({ children }: { children: unknown }) => children,
}));

jest.mock('../../lib/lastBusiness', () => ({
  lastBusiness: { get: jest.fn(), set: jest.fn(), clear: jest.fn() },
  lastBusinessKey: (userId: string) => `aiba.lastBusinessId.${userId}`,
}));

jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const client = supabase as unknown as { rpc: jest.Mock; from: jest.Mock; schema: jest.Mock };
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock; clear: jest.Mock };
const mockUseSession = useSession as jest.Mock;
const appState = AppState as unknown as { addEventListener: jest.Mock; currentState: unknown };

const NOW = new Date('2026-12-24T13:00:00Z'); // 18:30 IST Thu 24 Dec 2026
const AS_OF = '2026-12-24T12:00:00Z';
const POLL = 300_000;
const TIMEOUT = 10_000;

const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const NEXA_ID = '10000000-0000-4000-a000-000000000001';
const OTHER_ID = '10000000-0000-4000-a000-000000000002';
const NAME = 'Nexa Electronics (sample)';

const S7_TITLE = 'Your advice will appear here';
const HEALTH = 'Business health';
const HEADING = 'To do this week';
const SUPPLIER_TITLE = 'Decide which supplier bills to pay first';
const COLLECT_TITLE = 'Collect overdue customer bills';
const NO_ACTION = 'No action this week from the figures we could check.';
const COULDNT_SAVE = "We couldn't save that. Try again.";
const TOO_LATE = 'It is too late to undo. The card returns by itself if the problem remains.';
const MARKED_DONE = 'Marked done. We will check Tally until Tue 5 Jan.';

// ---------------------------------------------------------------- answers

type Res = { data: unknown; error: unknown };
type Answer = (args?: Record<string, unknown>) => Promise<Res>;
const ok = (data: unknown): Res => ({ data, error: null });
const fail = (code: string): Res => ({ data: null, error: { message: 'e', details: null, hint: null, code } });
const answer = (r: Res): Answer => () => Promise.resolve(r);
const never: Answer = () => new Promise(() => {});
const reject: Answer = () => Promise.reject(new TypeError('Network request failed'));

const headerRow = (freshness_status = 'fresh', over: Record<string, unknown> = {}) => ({
  business_id: NEXA_ID, business_name: NAME, sector: 'electronics', role: 'owner', as_of: AS_OF, freshness_status, ...over,
});
const checksRow = (business_id = NEXA_ID) => ({ business_id, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF });

const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const vbase = { method_version: 1, certification: 'provisional', as_of_date: '2026-12-24', source_as_of: AS_OF, status: 'rated', reason: null };
const VITAL_ROWS = [
  { ...vbase, vital: 'cash', rating: 'act_now', points: 5, test: 'short_of_bills', comparison_basis: 'none',
    figures: { cash_bank_balance: f(4773349.71), payables_overdue: f(4709245), payables_due_7d: f(1290396), payables_unmatched: f(630000) } },
  { ...vbase, vital: 'margin', rating: 'healthy', points: 25, test: 'none', comparison_basis: 'last_year',
    figures: { gross_margin_pct_90d: f(9.2, 9.0, 'last_year') } },
  { ...vbase, vital: 'collections', rating: 'watch', points: 15, test: 'overdue_share', comparison_basis: 'prev_3m',
    figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(3000000), receivables_ageing: f(10000000) } },
  { ...vbase, vital: 'stock', rating: 'healthy', points: 25, test: 'none', comparison_basis: 'prev_3m',
    figures: { stock_days: f(72, 80, 'prev_3m'), stock_unsold_90d: f(500000), stock_value: f(10000000) } },
];
const SCORE_ROWS = [{ score: 70, band: 'fair', rated: 4, needed: 3, method_version: 1, previous_score: 65, previous_date: '2026-11-30' }];

type Row = Record<string, unknown>;
const row = (rule: string, over: Row = {}): Row => ({
  id: `a-${rule}`, rule, vital: null, state: 'open', figure_status: 'ok', hidden_reason: null, rating: 'act_now',
  amount: 0, amount_soon: null, kind: 'to_pay', confidence: 'high', due_on: '2026-12-24', overdue: false, first_on: '2026-12-24',
  cycle: 1, acted_at: null, acted_amount: null, dismiss_reason: null, returns_on: null, closed_on: null, close_reason: null, rank: 1,
  figures: {}, method_version: 1, as_of_date: '2026-12-24', source_as_of: AS_OF, ...over,
});
const SUPPLIER = row('supplier_bills', {
  vital: 'cash', amount: 4709245, amount_soon: 790396, rank: 1,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), payables_unmatched: f(630000), cash_bank_balance: f(4773349.71), net_sales_90d: f(14000000), rating_method: 1 },
});
const COLLECT = row('overdue_collections', {
  vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26', rank: 2,
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), debtor_days: f(65, 60, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
const hiddenRow = (base: Row, reason: string): Row => ({
  ...base, figure_status: 'hidden', hidden_reason: reason, rating: null, amount: null, amount_soon: null, figures: null, as_of_date: null, source_as_of: null,
});
const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', acted_at: '2026-12-24T12:30:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
const dismissed = (base: Row, reason: string, returnsOn: string | null): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: returnsOn });

const WHY: Record<string, Row[]> = {
  'a-supplier_bills': [
    { subject_kind: 'party', subject_id: 'p1', name: 'Sharma Traders (test)', amount: 1820000, details: {} },
    { subject_kind: 'party', subject_id: 'p2', name: 'Gupta Distributors (test)', amount: 1710000, details: {} },
    { subject_kind: 'other', subject_id: null, name: null, amount: 1179245, details: { count: 9 } },
  ],
  'a-overdue_collections': [
    { subject_kind: 'party', subject_id: 'p3', name: 'Mehta Retail (test)', amount: 2050000, details: {} },
    { subject_kind: 'party', subject_id: 'p4', name: 'Rao Electronics (test)', amount: 1500000, details: {} },
    { subject_kind: 'other', subject_id: null, name: null, amount: 820000, details: { count: 4 } },
  ],
};
const SUPPLIER_NAMES = 'Largest: Sharma Traders (test) ₹18.2L, Gupta Distributors (test) ₹17.1L';

let headerAnswer: Answer;
let checksAnswer: Answer;
let vitalsAnswer: Answer;
let scoreAnswer: Answer;
let actionsAnswer: Answer;
let whyAnswer: Answer;
let tapAnswer: Answer;

function installRpc() {
  client.rpc.mockImplementation((fn: string, args?: Record<string, unknown>) => {
    if (fn === 'today_header') return headerAnswer(args);
    if (fn === 'today_checks') return checksAnswer(args);
    if (fn === 'health_vitals') return vitalsAnswer(args);
    if (fn === 'health_score') return scoreAnswer(args);
    if (fn === 'actions') return actionsAnswer(args);
    if (fn === 'action_why') return whyAnswer(args);
    if (fn === 'tap_action') return tapAnswer(args);
    return Promise.resolve(fail('XX000'));
  });
}

const callsTo = (fn: string) => client.rpc.mock.calls.filter((c) => c[0] === fn);
const taps = () =>
  callsTo('tap_action').map(([, a]) => [a.p_action_id, a.p_tap, a.p_reason ?? null] as [string, string, string | null]);
let appStateHandlers: ((s: string) => void)[] = [];

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

async function renderToday(name = NAME) {
  await render(<TodayScreen />);
  for (let i = 0; i < 6; i += 1) await tick(0);
  await screen.findByText(name);
}
async function press(name: RegExp, index = 0) {
  await fireEvent.press(screen.getAllByRole('button', { name })[index]);
  await tick(0);
  await tick(0);
}
const buttons = (name: RegExp) => screen.queryAllByRole('button', { name });
const body = () => within(screen.getByTestId('today-body'));
const order = () => JSON.stringify(screen.toJSON());

function expectNoCards() {
  expect(screen.queryByText(HEADING)).toBeNull();
  expect(screen.queryByText(SUPPLIER_TITLE)).toBeNull();
  expect(screen.queryByText(NO_ACTION)).toBeNull();
  expect(buttons(/^(Why\?|Done|Dismiss|Undo)/)).toHaveLength(0);
}

/** Cold-start warm-up, as in TodayScreen.test.tsx (loads RN's lazy modules outside any test). */
beforeAll(async () => {
  jest.useFakeTimers({ now: NOW });
  client.rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  mockUseSession.mockReturnValue({
    status: 'signedIn', session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } }, notice: null, signOut: jest.fn(),
  });
  await render(<TodayScreen />);
  await act(async () => {
    screen.unmount();
  });
  jest.clearAllTimers();
  jest.useRealTimers();
}, 60_000);

beforeEach(() => {
  jest.useFakeTimers({ now: NOW });
  jest.clearAllMocks();
  client.rpc.mockReset();
  headerAnswer = answer(ok([headerRow()]));
  checksAnswer = answer(ok([checksRow()]));
  vitalsAnswer = answer(ok(VITAL_ROWS));
  scoreAnswer = answer(ok(SCORE_ROWS));
  actionsAnswer = answer(ok([SUPPLIER, COLLECT]));
  whyAnswer = (args) => Promise.resolve(ok(WHY[String(args?.p_action_id)] ?? []));
  tapAnswer = answer(fail('XX000'));
  installRpc();
  store.get.mockResolvedValue(NEXA_ID);
  store.set.mockResolvedValue(undefined);
  store.clear.mockResolvedValue(undefined);
  mockUseSession.mockReturnValue({
    status: 'signedIn', session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } }, notice: null, signOut: jest.fn(),
  });
  appStateHandlers = [];
  appState.currentState = 'active';
  appState.addEventListener.mockImplementation((type: string, handler: (s: string) => void) => {
    if (type === 'change') appStateHandlers.push(handler);
    return { remove: jest.fn(() => { appStateHandlers = appStateHandlers.filter((h) => h !== handler); }) };
  });
});

afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

// ---------------------------------------------------------------- AC-1: the cards on Today

describe('AC-1: open actions are on Today', () => {
  it.each(['fresh', 'stale'])('%s header → actions for the business, then the names of each shown card', async (status) => {
    headerAnswer = answer(ok([headerRow(status)]));
    await renderToday();
    expect(callsTo('actions')).toEqual([['actions', { p_business_id: NEXA_ID }]]);
    expect(callsTo('action_why')).toEqual([
      ['action_why', { p_action_id: 'a-supplier_bills', p_limit: 2 }],
      ['action_why', { p_action_id: 'a-overdue_collections', p_limit: 2 }],
    ]);
    const names = client.rpc.mock.calls.map((c) => c[0]);
    expect(names.indexOf('actions')).toBeLessThan(names.indexOf('action_why'));
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    expect(screen.getByText(COLLECT_TITLE)).toBeOnTheScreen();
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
    expect(screen.getByText(SUPPLIER_NAMES)).toBeOnTheScreen();
    expect(screen.getByText('Largest: Mehta Retail (test) ₹20.5L, Rao Electronics (test) ₹15.0L')).toBeOnTheScreen();
    expect(client.from).not.toHaveBeenCalled();
    expect(client.schema).not.toHaveBeenCalled();
  });

  it('D1: the cards come first, above Business health (T2)', async () => {
    await renderToday();
    const json = order();
    expect(json.indexOf(HEADING)).toBeGreaterThan(-1);
    expect(json.indexOf(HEADING)).toBeLessThan(json.indexOf(HEALTH));
    expect(json.indexOf(SUPPLIER_TITLE)).toBeLessThan(json.indexOf(HEALTH));
    expect(body().queryByText(S7_TITLE)).toBeNull();
  });

  it('no names are asked for a hidden card', async () => {
    actionsAnswer = answer(ok([SUPPLIER, hiddenRow(COLLECT, 'too_old')]));
    await renderToday();
    expect(callsTo('action_why')).toEqual([['action_why', { p_action_id: 'a-supplier_bills', p_limit: 2 }]]);
    expect(screen.getByText('Waiting for Tally to sync again')).toBeOnTheScreen();
  });

  it.each<[string, Answer]>([
    ['an error', answer(fail('XX000'))],
    ['a rejection', reject],
    ['no answer in 10 s', never],
  ])('names: %s → the card without names', async (_name, why) => {
    whyAnswer = why;
    await renderToday();
    await tick(TIMEOUT);
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
    expect(screen.queryAllByText(/^Largest:/)).toHaveLength(0);
  });

  it('D4: the vital of an open card says it is on the list (T5)', async () => {
    await renderToday();
    expect(within(screen.getByLabelText(/^Cash\b/)).getByText('On your list, due Thu')).toBeOnTheScreen();
    expect(within(screen.getByLabelText(/^Collections\b/)).getByText('On your list, due Sat')).toBeOnTheScreen();
    expect(within(screen.getByLabelText(/^Margin\b/)).queryAllByText(/^On your list/)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- AC-2: nothing to show

describe('AC-2: Today looks as it does without cards', () => {
  it.each([
    ['not_synced', null],
    ['being_checked', AS_OF],
  ])('%s header → no actions call', async (status, asOf) => {
    headerAnswer = answer(ok([headerRow(status, { as_of: asOf })]));
    await renderToday();
    expect(callsTo('actions')).toHaveLength(0);
    expectNoCards();
  });

  it('sales staff → never asked, even across a poll', async () => {
    headerAnswer = answer(ok([headerRow('fresh', { role: 'sales_staff' })]));
    await renderToday();
    await tick(POLL);
    expect(callsTo('actions')).toHaveLength(0);
    expectNoCards();
  });

  it.each<[string, Answer]>([
    ['an error', answer(fail('XX000'))],
    ['a rejection', reject],
    ['data that is not a list', answer(ok({ rows: [SUPPLIER] }))],
    ['a malformed row', answer(ok([{ ...SUPPLIER, id: null }]))],
  ])('actions: %s → no cards, no error, health as before', async (_name, a) => {
    actionsAnswer = a;
    await renderToday();
    expectNoCards();
    expect(screen.getByText(HEALTH)).toBeOnTheScreen();
    expect(screen.getByText('70 of 100')).toBeOnTheScreen();
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
    expect(screen.queryByRole('button', { name: 'Try again' })).toBeNull();
  });

  it('no answer within 10 seconds → no cards; the header and health never wait for it', async () => {
    actionsAnswer = never;
    await renderToday();
    expect(screen.getByText('70 of 100')).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: Tally synced today/)).toBeOnTheScreen();
    await tick(TIMEOUT);
    expectNoCards();
  });

  it('health failing does not hide the cards, and the empty box is not drawn beside them (T3)', async () => {
    vitalsAnswer = answer(fail('XX000'));
    await renderToday();
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    expect(body().queryByText(S7_TITLE)).toBeNull();
    expect(screen.queryByText(HEALTH)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-3: no cards

describe('AC-3: no action this week', () => {
  it('health shown and no rows → the one line, below Business health (T2)', async () => {
    actionsAnswer = answer(ok([]));
    await renderToday();
    expect(screen.getByText(NO_ACTION)).toBeOnTheScreen();
    const json = order();
    expect(json.indexOf(HEALTH)).toBeLessThan(json.indexOf(NO_ACTION));
    expect(callsTo('action_why')).toHaveLength(0);
  });

  it('health not shown → no line, the empty box as before (T3)', async () => {
    actionsAnswer = answer(ok([]));
    vitalsAnswer = answer(fail('XX000'));
    await renderToday();
    expect(screen.queryByText(NO_ACTION)).toBeNull();
    expect(body().getByText(S7_TITLE)).toBeOnTheScreen();
  });

  it('only a held card → no card, the line and "1 more is waiting for a place"', async () => {
    actionsAnswer = answer(ok([{ ...COLLECT, state: 'held', due_on: null }]));
    await renderToday();
    expect(screen.getByText(NO_ACTION)).toBeOnTheScreen();
    expect(screen.getByText('1 more is waiting for a place')).toBeOnTheScreen();
    expect(screen.queryByText(COLLECT_TITLE)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-7: done

describe('AC-7: Done is one tap; the card changes only after the server has answered', () => {
  it('while saving nothing changes and a second tap sends nothing (T4)', async () => {
    tapAnswer = never;
    await renderToday();
    await press(/^Done/);
    expect(taps()).toEqual([['a-supplier_bills', 'done', null]]);
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
    expect(screen.queryByText(MARKED_DONE)).toBeNull();
    await fireEvent.press(screen.getAllByRole('button', { name: /^Done/ })[0]);
    await tick(0);
    expect(callsTo('tap_action')).toHaveLength(1);
  });

  it('saved → the cards are asked again and the card shrinks to its line with Undo; no rating changes', async () => {
    await renderToday();
    tapAnswer = answer(ok('done'));
    actionsAnswer = answer(ok([done(SUPPLIER), COLLECT]));
    await press(/^Done/);
    expect(taps()).toEqual([['a-supplier_bills', 'done', null]]);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(screen.queryByText('₹47.1L')).toBeNull();
    expect(buttons(/^Undo/)).toHaveLength(1);
    expect(screen.getByLabelText(/^Cash\b/).props.accessibilityLabel).toMatch(/Act now/);
    expect(callsTo('health_vitals')).toHaveLength(1);
    expect(screen.getByText('70 of 100')).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- AC-8: dismiss

describe('AC-8: Dismiss with a reason', () => {
  it('Cancel saves nothing', async () => {
    await renderToday();
    await press(/^Dismiss/);
    await press(/^Cancel$/);
    expect(callsTo('tap_action')).toHaveLength(0);
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
  });

  it.each([
    ['Already handled', 'already_handled', '2027-01-05', 'Noted. We will check Tally until Tue 5 Jan.'],
    ['Not relevant', 'not_relevant', '2027-01-21', 'Hidden until Thu 21 Jan.'],
    ['Figure looks wrong', 'figure_looks_wrong', null, 'Thank you. We will check this figure. The card stays away until then.'],
  ])('%s → saved with its reason; its own text afterwards', async (label, reason, returnsOn, line) => {
    await renderToday();
    tapAnswer = answer(ok('dismissed'));
    actionsAnswer = answer(ok([SUPPLIER, dismissed(COLLECT, reason, returnsOn)]));
    await press(/^Dismiss/, 1);
    await press(new RegExp(`^${label}$`));
    expect(taps()).toEqual([['a-overdue_collections', 'dismiss', reason]]);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.getByText(line)).toBeOnTheScreen();
    expect(screen.queryByText('₹43.7L')).toBeNull();
    // D5: only a saved "Figure looks wrong" is reported, with the card type and nothing else.
    expect(jest.mocked(reportFigureLooksWrong).mock.calls).toEqual(reason === 'figure_looks_wrong' ? [['overdue_collections']] : []);
  });

  it('D5: a "Figure looks wrong" that was not saved is not reported', async () => {
    await renderToday();
    tapAnswer = answer(fail('XX000'));
    await press(/^Dismiss/, 1);
    await press(/^Figure looks wrong$/);
    expect(reportFigureLooksWrong).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------- AC-9: undo

describe('AC-9: Undo until the week ends', () => {
  it('Undo → saved → the card is back', async () => {
    actionsAnswer = answer(ok([done(SUPPLIER), COLLECT]));
    await renderToday();
    tapAnswer = answer(ok('open'));
    actionsAnswer = answer(ok([SUPPLIER, COLLECT]));
    await press(/^Undo/);
    expect(taps()).toEqual([['a-supplier_bills', 'undo', null]]);
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
    expect(screen.queryByText(MARKED_DONE)).toBeNull();
  });

  it('too late (AIB61) → the cards are asked again and the owner is told', async () => {
    actionsAnswer = answer(ok([done(SUPPLIER), COLLECT]));
    await renderToday();
    tapAnswer = answer(fail('AIB61'));
    await press(/^Undo/);
    expect(callsTo('tap_action')).toHaveLength(1);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.getByText(TOO_LATE)).toBeOnTheScreen();
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-10: failed taps

describe('AC-10: a failed tap', () => {
  it('busy (55P03) is tried twice more, one second apart, then "couldn\'t save"; the choice stays', async () => {
    tapAnswer = answer(fail('55P03'));
    await renderToday();
    await press(/^Done/);
    expect(callsTo('tap_action')).toHaveLength(1);
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
    await tick(999);
    expect(callsTo('tap_action')).toHaveLength(1);
    await tick(1);
    expect(callsTo('tap_action')).toHaveLength(2);
    await tick(1_000);
    expect(callsTo('tap_action')).toHaveLength(3);
    await tick(0);
    expect(screen.getByText(COULDNT_SAVE)).toBeOnTheScreen();
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
    expect(buttons(/^Done/)).toHaveLength(2);
    await tick(10_000);
    expect(callsTo('tap_action')).toHaveLength(3);
    expect(callsTo('actions')).toHaveLength(2); // T9: a failed tap also asks for the cards once
    expect(screen.getByText(COULDNT_SAVE)).toBeOnTheScreen();
  });

  it('busy once, then saved → done, with no error', async () => {
    let n = 0;
    tapAnswer = () => Promise.resolve((n += 1) === 1 ? fail('55P03') : ok('done'));
    await renderToday();
    actionsAnswer = answer(ok([done(SUPPLIER), COLLECT]));
    await press(/^Done/);
    await tick(1_000);
    await tick(0);
    expect(callsTo('tap_action')).toHaveLength(2);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
  });

  it.each<[string, Answer]>([
    ['a server error', answer(fail('XX000'))],
    ['not allowed (42501)', answer(fail('42501'))],
    ['a rejection', reject],
  ])('%s → "couldn\'t save" at once, no retry, nothing else changes (T4)', async (_name, t) => {
    tapAnswer = t;
    await renderToday();
    await press(/^Done/);
    await tick(5_000);
    expect(callsTo('tap_action')).toHaveLength(1);
    expect(screen.getByText(COULDNT_SAVE)).toBeOnTheScreen();
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
    expect(buttons(/^Done/)).toHaveLength(2);
  });

  it('changed elsewhere (AIB62) → the cards are asked again, no error', async () => {
    tapAnswer = answer(fail('AIB62'));
    await renderToday();
    actionsAnswer = answer(ok([done(SUPPLIER), COLLECT]));
    await press(/^Done/);
    expect(callsTo('tap_action')).toHaveLength(1);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-11: role

describe('AC-11: the accountant reads but does not act', () => {
  it('cards and "Why?", no Done, Dismiss or Undo, no tap', async () => {
    headerAnswer = answer(ok([headerRow('fresh', { role: 'accountant' })]));
    actionsAnswer = answer(ok([SUPPLIER, done(COLLECT)]));
    await renderToday();
    expect(callsTo('actions')).toHaveLength(1);
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    expect(buttons(/^Why\?/)).toHaveLength(1);
    expect(buttons(/^(Done|Dismiss|Undo)/)).toHaveLength(0);
    expect(callsTo('tap_action')).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- AC-14: cleared

describe('AC-14: a card closed in the last 7 days', () => {
  it('after Done → "Confirmed by Tally"', async () => {
    const closed = { ...done(COLLECT), state: 'closed', figure_status: 'none', amount: null, figures: null, as_of_date: null, closed_on: '2026-12-23', close_reason: 'confirmed' };
    actionsAnswer = answer(ok([SUPPLIER, closed]));
    await renderToday();
    expect(screen.getByText('Confirmed by Tally')).toBeOnTheScreen();
    expect(screen.getByText(COLLECT_TITLE)).toBeOnTheScreen();
    expect(screen.queryByText('₹43.7L')).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-16: refresh

describe('AC-16: the cards refresh with Today', () => {
  it('asks again at each 5-minute poll and shows the new answer', async () => {
    await renderToday();
    actionsAnswer = answer(ok([COLLECT]));
    await tick(POLL);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.queryByText(SUPPLIER_TITLE)).toBeNull();
    expect(screen.getByText(COLLECT_TITLE)).toBeOnTheScreen();
  });

  it('a failed refresh keeps the cards under 10 minutes from the last good answer, then drops them', async () => {
    await renderToday();
    actionsAnswer = answer(fail('XX000'));
    await tick(POLL);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    await tick(POLL - 1_000);
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    await tick(1_000);
    expectNoCards();
    actionsAnswer = answer(ok([SUPPLIER]));
    await tick(POLL);
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
  });

  it('back from the background after more than 10 minutes with no timer fired, header failing: no cards', async () => {
    await renderToday();
    await act(async () => {
      appState.currentState = 'background';
      for (const h of appStateHandlers) h('background');
    });
    headerAnswer = answer(fail('XX000'));
    jest.setSystemTime(NOW.getTime() + 11 * 60_000);
    await act(async () => {
      appState.currentState = 'active';
      for (const h of appStateHandlers) h('active');
    });
    await tick(0);
    expect(screen.queryByText(SUPPLIER_TITLE)).toBeNull();
  });

  it('another business drops the cards at once', async () => {
    store.get.mockResolvedValue(null);
    await renderToday();
    headerAnswer = answer(ok([headerRow('fresh', { business_id: OTHER_ID, business_name: 'Other Traders (test)' })]));
    checksAnswer = answer(ok([checksRow(OTHER_ID)]));
    actionsAnswer = never;
    await tick(POLL);
    await screen.findByText('Other Traders (test)');
    expect(callsTo('actions').at(-1)).toEqual(['actions', { p_business_id: OTHER_ID }]);
    expect(screen.queryByText(SUPPLIER_TITLE)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-18 (unit part): nothing logged

describe('AC-18: no name, amount or id in logs', () => {
  it('loads, taps, retries and failures log nothing', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => {}));
    try {
      tapAnswer = answer(fail('55P03'));
      await renderToday();
      await press(/^Done/);
      await tick(3_000);
      tapAnswer = answer(fail('AIB61'));
      whyAnswer = reject;
      actionsAnswer = answer(fail('XX000'));
      await tick(POLL);
      for (const s of spies) expect(s).not.toHaveBeenCalled();
    } finally {
      for (const s of spies) s.mockRestore();
    }
  });
});

// ---------------------------------------------------------------- the hook

describe('useActions', () => {
  it('asks for nothing without a business', async () => {
    const { result } = await renderHook(() => useActions(null, 1));
    await tick(0);
    expect(client.rpc).not.toHaveBeenCalled();
    expect(result.current.actions).toBeNull();
    expect(result.current.loading).toBe(false);
  });

  it('loads, then gives null at once for another business', async () => {
    const { result, rerender } = await renderHook(({ id }: { id: string | null }) => useActions(id, 1), { initialProps: { id: NEXA_ID } });
    await tick(0);
    await tick(0);
    expect(result.current.actions?.open.map((a) => a.type)).toEqual(['supplier_bills', 'overdue_collections']);
    expect(result.current.loading).toBe(false);
    expect(result.current.saving).toBeNull();
    expect(result.current.failed).toBeNull();
    actionsAnswer = never;
    await rerender({ id: OTHER_ID });
    expect(result.current.actions).toBeNull();
  });

  it('loads again only when the refresh key changes', async () => {
    const { rerender } = await renderHook(({ key }: { key: number }) => useActions(NEXA_ID, key), { initialProps: { key: 1 } });
    await tick(0);
    await rerender({ key: 1 });
    await tick(0);
    expect(callsTo('actions')).toHaveLength(1);
    await rerender({ key: 2 });
    await tick(0);
    expect(callsTo('actions')).toHaveLength(2);
  });
});

// ---------------------------------------------------------------- review changes (plan-06b "reviewer · PR-C")

type Deferred = { promise: Promise<Res>; resolve: (r: Res) => void };
function deferred(): Deferred {
  let resolve: (r: Res) => void = () => {};
  const promise = new Promise<Res>((r) => {
    resolve = r;
  });
  return { promise, resolve };
}
/** Answers in turn; the last one repeats. */
const inTurn = (...list: Answer[]): Answer => {
  let n = 0;
  return (args) => list[Math.min(n++, list.length - 1)](args);
};

const MARGIN = row('margin_fall', {
  vital: 'margin', amount: 70000, kind: 'profit_month', confidence: 'medium', rating: 'watch', due_on: '2026-12-26', rank: 3,
  figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), net_sales_90d: f(14000000, 15000000, 'last_year'), rating_method: 1 },
});

describe('AC-5 (change 2): only names with an amount above 0 are listed (T7)', () => {
  it('a bills card leaves out a name at 0 and one below 0', async () => {
    whyAnswer = (args) =>
      Promise.resolve(
        ok(
          args?.p_action_id === 'a-supplier_bills'
            ? [
                { subject_kind: 'party', subject_id: 'p1', name: 'Sharma Traders (test)', amount: 1820000, details: {} },
                { subject_kind: 'party', subject_id: 'p2', name: 'Gupta Distributors (test)', amount: 0, details: {} },
              ]
            : [
                { subject_kind: 'party', subject_id: 'p3', name: 'Mehta Retail (test)', amount: -50000, details: {} },
                { subject_kind: 'party', subject_id: 'p4', name: 'Rao Electronics (test)', amount: -20000, details: {} },
              ],
        ),
      );
    await renderToday();
    expect(screen.getByText('Largest: Sharma Traders (test) ₹18.2L')).toBeOnTheScreen();
    expect(screen.queryAllByText(/Gupta|Mehta|Rao/)).toHaveLength(0);
    expect(screen.getAllByText(/^Largest:/)).toHaveLength(1);
  });

  it('an estimate card: "Largest: A", without amounts, and an improved item is left out', async () => {
    actionsAnswer = answer(ok([MARGIN]));
    whyAnswer = () =>
      Promise.resolve(
        ok([
          { subject_kind: 'item', subject_id: 'i1', name: 'LED TV 43in (test)', amount: 40000, details: {} },
          { subject_kind: 'item', subject_id: 'i2', name: 'Soundbar 2.1 (test)', amount: -5000, details: {} },
        ]),
      );
    await renderToday();
    expect(screen.getByText('about ₹70,000 less profit a month')).toBeOnTheScreen();
    expect(screen.getByText('Largest: LED TV 43in (test)')).toBeOnTheScreen();
    expect(screen.queryAllByText(/Soundbar/)).toHaveLength(0);
  });
});

describe('AC-6 (change 3): the tile of an overdue card (T8)', () => {
  it('says "On your list, overdue"', async () => {
    actionsAnswer = answer(ok([{ ...SUPPLIER, due_on: '2026-12-22', overdue: true, first_on: '2026-12-14' }, COLLECT]));
    await renderToday();
    const cash = within(screen.getByLabelText(/^Cash\b/));
    expect(cash.getByText('On your list, overdue')).toBeOnTheScreen();
    expect(cash.queryAllByText(/^On your list, due/)).toHaveLength(0);
    expect(within(screen.getByLabelText(/^Collections\b/)).getByText('On your list, due Sat')).toBeOnTheScreen();
  });
});

describe('AC-10 (change 4): reloading after a tap (T9)', () => {
  it('saved, the reload fails → asked once more, and the card shows its line', async () => {
    await renderToday();
    tapAnswer = answer(ok('done'));
    actionsAnswer = inTurn(answer(fail('XX000')), answer(ok([done(SUPPLIER), COLLECT])));
    await press(/^Done/);
    await tick(1_000);
    expect(callsTo('actions')).toHaveLength(3);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
  });

  it('saved, both reloads fail → no third try before the poll, and no "couldn\'t save"', async () => {
    await renderToday();
    tapAnswer = answer(ok('done'));
    actionsAnswer = answer(fail('XX000'));
    await press(/^Done/);
    await tick(1_000);
    expect(callsTo('actions')).toHaveLength(3);
    await tick(60_000);
    expect(callsTo('actions')).toHaveLength(3);
    expect(callsTo('tap_action')).toHaveLength(1);
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
  });

  it('changed elsewhere (AIB62), the reload fails → asked once more', async () => {
    tapAnswer = answer(fail('AIB62'));
    await renderToday();
    actionsAnswer = inTurn(answer(fail('XX000')), answer(ok([done(SUPPLIER), COLLECT])));
    await press(/^Done/);
    await tick(1_000);
    expect(callsTo('actions')).toHaveLength(3);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
  });

  it.each<[string, Answer]>([
    ['a server error', answer(fail('XX000'))],
    ['a rejection', reject],
  ])('a failed tap (%s) asks for the cards once; its message stays after the answer', async (_name, t) => {
    tapAnswer = t;
    await renderToday();
    await press(/^Done/);
    await tick(5_000);
    expect(callsTo('tap_action')).toHaveLength(1);
    expect(callsTo('actions')).toHaveLength(2);
    expect(screen.getByText(COULDNT_SAVE)).toBeOnTheScreen();
    expect(screen.getByText('₹47.1L')).toBeOnTheScreen();
  });
});

describe('D5 (change 4): "Figure looks wrong" is reported only for a card that was open (T10)', () => {
  it('an answered card: saved, not reported', async () => {
    actionsAnswer = answer(ok([SUPPLIER, dismissed(COLLECT, 'not_relevant', '2027-01-21')]));
    tapAnswer = answer(ok('dismissed'));
    const { result } = await renderHook(() => useActions(NEXA_ID, 1));
    await tick(0);
    await tick(0);
    expect(result.current.actions?.answered.map((a) => a.id)).toEqual(['a-overdue_collections']);
    await act(async () => {
      await result.current.tap('a-overdue_collections', 'dismiss', 'figure_looks_wrong');
    });
    expect(taps()).toEqual([['a-overdue_collections', 'dismiss', 'figure_looks_wrong']]);
    expect(reportFigureLooksWrong).not.toHaveBeenCalled();
  });

  it('an open card: saved and reported with its type', async () => {
    tapAnswer = answer(ok('dismissed'));
    const { result } = await renderHook(() => useActions(NEXA_ID, 1));
    await tick(0);
    await tick(0);
    await act(async () => {
      await result.current.tap('a-overdue_collections', 'dismiss', 'figure_looks_wrong');
    });
    expect(jest.mocked(reportFigureLooksWrong).mock.calls).toEqual([['overdue_collections']]);
  });
});

describe('change 5: another business while a tap is being saved (T11)', () => {
  const OTHER_CARD = { ...SUPPLIER, id: 'b-supplier_bills' };

  it.each<[string, Res]>([
    ['the old tap then fails', fail('XX000')],
    ['the old tap then saves', ok('done')],
  ])('the hook: buttons free at once; %s → nothing changes', async (_name, end) => {
    const pending = deferred();
    tapAnswer = () => pending.promise;
    const { result, rerender } = await renderHook(({ id }: { id: string }) => useActions(id, 1), { initialProps: { id: NEXA_ID } });
    await tick(0);
    await tick(0);
    await act(async () => {
      void result.current.tap('a-supplier_bills', 'done');
    });
    expect(result.current.saving).toBe('a-supplier_bills');
    actionsAnswer = answer(ok([OTHER_CARD]));
    await rerender({ id: OTHER_ID });
    expect(result.current.saving).toBeNull();
    expect(result.current.failed).toBeNull();
    await tick(0);
    await tick(0);
    expect(result.current.actions?.open.map((a) => a.id)).toEqual(['b-supplier_bills']);
    const loads = callsTo('actions').length;
    await act(async () => {
      pending.resolve(end);
    });
    await tick(1_000);
    expect(result.current.saving).toBeNull();
    expect(result.current.failed).toBeNull();
    expect(callsTo('actions')).toHaveLength(loads);
    expect(result.current.actions?.open.map((a) => a.id)).toEqual(['b-supplier_bills']);
  });

  it('the hook: the new business can tap while the old tap is still out', async () => {
    tapAnswer = never;
    const { result, rerender } = await renderHook(({ id }: { id: string }) => useActions(id, 1), { initialProps: { id: NEXA_ID } });
    await tick(0);
    await tick(0);
    await act(async () => {
      void result.current.tap('a-supplier_bills', 'done');
    });
    actionsAnswer = answer(ok([OTHER_CARD]));
    await rerender({ id: OTHER_ID });
    await tick(0);
    await tick(0);
    await act(async () => {
      void result.current.tap('b-supplier_bills', 'done');
    });
    expect(taps()).toEqual([
      ['a-supplier_bills', 'done', null],
      ['b-supplier_bills', 'done', null],
    ]);
    expect(result.current.saving).toBe('b-supplier_bills');
  });

  it('on Today: the new business\'s Done works, and the old tap\'s failure is not shown', async () => {
    const pending = deferred();
    store.get.mockResolvedValue(null);
    await renderToday();
    await tick(POLL - 3_000); // the tap goes out 3 s before the poll, well inside its 10 s limit
    tapAnswer = () => pending.promise;
    await press(/^Done/);
    expect(taps()).toEqual([['a-supplier_bills', 'done', null]]);
    headerAnswer = answer(ok([headerRow('fresh', { business_id: OTHER_ID, business_name: 'Other Traders (test)' })]));
    checksAnswer = answer(ok([checksRow(OTHER_ID)]));
    actionsAnswer = answer(ok([OTHER_CARD]));
    await tick(3_000);
    await screen.findByText('Other Traders (test)');
    for (let i = 0; i < 4; i += 1) await tick(0);
    expect(screen.getByText(SUPPLIER_TITLE)).toBeOnTheScreen();
    const doneButton = screen.getAllByRole('button', { name: /^Done/ })[0];
    expect(doneButton).toBeEnabled();
    tapAnswer = never;
    await press(/^Done/);
    expect(taps()).toEqual([
      ['a-supplier_bills', 'done', null],
      ['b-supplier_bills', 'done', null],
    ]);
    const nexaLoads = () => callsTo('actions').filter(([, a]) => a.p_business_id === NEXA_ID).length;
    const before = nexaLoads();
    await act(async () => {
      pending.resolve(fail('XX000'));
    });
    await tick(1_000);
    expect(screen.queryByText(COULDNT_SAVE)).toBeNull();
    expect(nexaLoads()).toBe(before);
  });
});

describe('change 4/5: a poll answer arriving after a tap\'s reload is not shown (T12)', () => {
  it('the older answer is dropped', async () => {
    await renderToday();
    const poll = deferred();
    actionsAnswer = inTurn(() => poll.promise, answer(ok([done(SUPPLIER), COLLECT])));
    await tick(POLL); // the poll's request for the cards is out
    expect(callsTo('actions')).toHaveLength(2);
    tapAnswer = answer(ok('done'));
    await press(/^Done/);
    expect(callsTo('actions')).toHaveLength(3);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    await act(async () => {
      poll.resolve(ok([SUPPLIER, COLLECT]));
    });
    await tick(0);
    expect(screen.getByText(MARKED_DONE)).toBeOnTheScreen();
    expect(screen.queryByText('₹47.1L')).toBeNull();
  });
});
