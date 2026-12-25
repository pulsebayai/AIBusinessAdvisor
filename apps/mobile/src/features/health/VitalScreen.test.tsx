/**
 * 05b step 5 (PR-C, tests first) — the vital page (AC-9 to AC-14, 16, 19 unit part). Mocked Supabase client (answers
 * by function name), session, store and router; fake timers only (system clock 18:30 IST 24 Dec 2026). Copy is written
 * out here from spec-05b "Vital page" and plan-05b "Interfaces (PR-C)", never imported.
 *
 * Contract (plan-05b "Interfaces (PR-C)", literal):
 *   useVital(businessId | null, key, refreshKey): one call, rpc('health_detail', { p_business_id, p_vital }), 10 s limit,
 *   refresh, 10-minute drop and forgetting exactly as useHealth. `none` = server gave null.
 *   VitalScreen({ vital }): same frame as DashboardScreen (useTodayHeader, PageHeader, back to Today, freshness line,
 *   error with "Try again"). An unknown name in the address, no access, no business or sales staff: router.replace('/').
 *   Header being_checked or not_synced: no call; "Being checked against Tally" / "Waiting for Tally to sync again".
 *   Bars: fewer than 2 values → no history, the line "Not enough months yet to show your history.".
 *   Feedback: three buttons as a radio group, rpc('save_health_feedback', { p_business_id, p_vital, p_rating, p_answer });
 *   one request at a time; AIB71 → reload and "This rating has just changed. Please look again."; any other failure →
 *   "We couldn't save that. Try again." and the choice stays open.
 *   BusinessType: "Compared with distributors." and, for the owner, "Change" opening Distributor, Retailer, Both;
 *   rpc('set_business_type', { p_business_id, p_type }), then reload. Failure: the same text as feedback.
 *   Range block: cash "There is no sector range for cash: what is enough depends on your own bills." · both types
 *   "There is no single range for a business that does both." · none for the sector "No sector range yet."
 * Answers are the shape of design/m3-health_screens.sql's health_detail (20 keys, with `certification`).
 * Choices where the spec and plan are silent (tester, 2026-12-25):
 * - the page title is the vital's name ("Collections"), a header;
 * - each "What would change it" line starts "Act now:" or "Watch:", as the spec's example "Watch: more than 25%
 *   overdue. You: 37%."; the other lines' words are not fixed here, only the numbers they carry (percent whole,
 *   margin points one decimal, rupees in the short form);
 * - each history value is shown as the figure is (days "52 days"), in a text or a spoken label;
 * - the range line for retailers names retailers and "0 to 9 days" (the spec gives only "Distributors: 38 to 53 days");
 * - the three feedback buttons have role radio and names "Yes", "Too harsh", "Too soft"; the stored answer is checked;
 * - the business type choices are pressable by their words; a choice is saved at once (no confirm step);
 * - after the 10-minute drop the page shows the load error, as the classic dashboard does.
 * Agreed review fixes (PR-C, 2026-12-25; /describe "review fixes" below and the lines changed in AC-9):
 * - A: `reload()` settles only with the load it started. Business type: after a good save the choices stay disabled
 *   until the new answer arrives; saved but not reloaded → "Saved. We couldn't load the page again. Try again." with
 *   "Try again"; a good change → "Changed." in a polite live region. Feedback after AIB71: the old choices stay
 *   disabled until the new rating arrives; that load failing → "We couldn't load this rating. Try again." + Try again.
 * - B: cash and margin start with their zero line ("Act now: zero or below. You: ₹30.0L." / "Act now: 0% or below.
 *   You: 9.2%."), margin also without a comparison.
 * - C: a save that ends after the rating shown has changed does not mark the new rating as answered.
 * - D: "Act now: debtor days up more than 30%. You: up 8%." · "stock days up more than 40%" · cash "Act now: less than
 *   ₹20.0L, the supplier bills overdue or due in 7 days after unmatched payments. You: ₹30.0L."
 * - E: a "you" that reads as the limit even at one more decimal is "just over 25%" / "just under 25%"; equal is "25%".
 * - F: a share whose total is 0 reads 0% (metrics.rate_vitals rates it 0), not left out.
 * - G: the current business type is selected; "Change" is expanded or collapsed.
 * - J: the margin line says "down" for a fall and "up" for a rise.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';
import { AppState } from 'react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { VitalScreen } from './VitalScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: {
    auth: { getSession: jest.fn(), onAuthStateChange: jest.fn(), signOut: jest.fn() },
    rpc: jest.fn(),
    from: jest.fn(),
    schema: jest.fn(),
  },
}));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { get: jest.fn(), set: jest.fn(), clear: jest.fn() } }));
jest.mock('expo-router', () => ({ router: { push: jest.fn(), navigate: jest.fn(), replace: jest.fn() } }));

const client = supabase as unknown as { rpc: jest.Mock; from: jest.Mock; schema: jest.Mock };
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock; clear: jest.Mock };
const replace = router.replace as jest.Mock;
const appState = AppState as unknown as { addEventListener: jest.Mock; currentState: unknown };

const NOW = new Date('2026-12-24T13:00:00Z'); // 18:30 IST 24 Dec 2026
const AS_OF = '2026-12-24T12:00:00+00:00';
const D = '2026-12-24';
const POLL = 300_000;
const NEXA = '10000000-0000-4000-a000-000000000001';

// ---------------------------------------------------------------- copy (spec-05b "Vital page", plan-05b PR-C)

const LOADING = 'Loading this rating';
const ERROR = "We couldn't load this rating. Try again.";
const DATE = /^Figures to 24 Dec 2026, from your Tally books\.?$/;
const RANGE_INFO = 'For information. It does not change your rating.';
const QUESTION = 'Does this rating feel right?';
const THANKS = 'Thanks. You can change your answer.';
const SAVE_FAILED = "We couldn't save that. Try again.";
const CHANGED = 'This rating has just changed. Please look again.';
const CASH_NOTE = 'Not counted: unused overdraft, salaries, taxes and money you expect from customers.';
const NO_CASH_RANGE = 'There is no sector range for cash: what is enough depends on your own bills.';
const NO_BOTH_RANGE = 'There is no single range for a business that does both.';
const NO_RANGE = 'No sector range yet.';
const FEW_MONTHS = 'Not enough months yet to show your history.';
const PROVISIONAL = "Rules awaiting an accountant's review";
const COMPARED = 'Compared with distributors.';
const FULL_RULE = 'Full rule';
const CHANGE_IT = 'What would change it';
const HISTORY_TITLE = 'Your history';
const BEING_CHECKED = 'Being checked against Tally';
const WAITING = 'Waiting for Tally to sync again';
const ANSWERS = ['Yes', 'Too harsh', 'Too soft'] as const;
const COLL_RULE =
  'Act now when more than 50% of the money on open customer bills is overdue, or debtor days are up by more than 30%.';

// ---------------------------------------------------------------- answers

type Res = { data: unknown; error: unknown };
type Answer = () => Promise<Res>;
const ok = (data: unknown): Res => ({ data, error: null });
const serverError = (): Res => ({ data: null, error: { message: 'internal error', details: '', hint: '', code: 'XX000' } });
const aib71 = (): Res => ({ data: null, error: { message: 'rating changed', details: null, hint: null, code: 'AIB71' } });
const answer = (r: Res): Answer => () => Promise.resolve(r);

const LIMITS = {
  cash_watch_ratio: 1.5, no_due_date_max_pct: 10, untracked_suppliers_max_pct: 10, margin_watch_points: 0.5,
  margin_act_points: 1.5, debtor_days_watch_pct: 15, debtor_days_act_pct: 30, overdue_watch_pct: 25, overdue_act_pct: 50,
  stock_days_watch_pct: 20, stock_days_act_pct: 40, unsold_watch_pct: 10, unsold_act_pct: 25,
};
const RANGES: Record<string, Record<string, Record<string, unknown>>> = {
  distributor: {
    margin: { low: 3, high: 6, unit: 'percent', confidence: 'likely', source: 'Rashi Peripherals (Alphaspread); Flash Distribution (CRISIL)', source_period: 'FY2019, FY2024 to FY2026', basis_note: 'From much larger companies. Supplier schemes may be counted differently.' },
    collections: { low: 38, high: 53, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'Published as 45 to 63 days on sales without GST; converted to include 18% GST. IT distributors; mobile phone distributors collect faster.' },
    stock: { low: 22, high: 62, unit: 'days', confidence: 'likely', source: 'Redington, Rashi Peripherals (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'From much larger IT distributors. Mobile phone distributors hold less stock.' },
  },
  retailer: {
    collections: { low: 0, high: 9, unit: 'days', confidence: 'likely', source: 'Electronics Mart India, Aditya Vision (Screener)', source_period: 'FY2024 to FY2026', basis_note: 'Published as 0 to 11 days on sales without GST; converted to include 18% GST. From large store chains.' },
  },
};

const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const PTS: Record<string, number> = { healthy: 25, watch: 15, act_now: 5 };

type Row = Record<string, unknown>;
/** The four pages' rated answers; points and limits by hand in each comment. */
const RATED: Record<string, Row> = {
  // 30,00,000 ≥ 15,00,000 + 10,00,000 − 5,00,000 = 20,00,000, < 1.5 × 25,00,000 = 37,50,000 → Watch
  cash: { vital: 'cash', rating: 'watch', test: 'close_to_bills', comparison_basis: 'none', figures: {
    cash_bank_balance: f(3000000), payables_overdue: f(1500000), payables_due_7d: f(1000000), payables_unmatched: f(500000),
    supplier_checks: { pct_untracked_suppliers: 0, pct_without_due_date: 0 } },
    history: [{ date: '2026-10-31', value: 2600000 }, { date: '2026-11-30', value: 2800000 }, { date: D, value: 3000000 }] },
  // 10.0 − 9.2 = 0.8 points fall (> 0.5, ≤ 1.5) → Watch
  margin: { vital: 'margin', rating: 'watch', test: 'margin_down', comparison_basis: 'last_year',
    figures: { gross_margin_pct_90d: f(9.2, 10.0, 'last_year') },
    history: [{ date: '2026-10-31', value: 9.9 }, { date: '2026-11-30', value: 9.6 }, { date: D, value: 9.2 }] },
  // 30,00,000 / 1,00,00,000 = 30% overdue (> 25, ≤ 50); 65 / 60 = +8.3% (≤ 15) → Watch
  collections: { vital: 'collections', rating: 'watch', test: 'overdue_share', comparison_basis: 'prev_3m',
    figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(3000000), receivables_ageing: f(10000000) },
    history: [{ date: '2026-10-31', value: 52 }, { date: '2026-11-30', value: 58 }, { date: D, value: 65 }] },
  // 5,00,000 / 1,00,00,000 = 5% unsold (≤ 10); 72 / 80 = −10% → Healthy
  stock: { vital: 'stock', rating: 'healthy', test: 'none', comparison_basis: 'prev_3m',
    figures: { stock_days: f(72, 80, 'prev_3m'), stock_unsold_90d: f(500000), stock_value: f(10000000) },
    history: [{ date: '2026-10-31', value: 77 }, { date: '2026-11-30', value: 74 }, { date: D, value: 72 }] },
};

let businessType: string;
let storedAnswer: string | null;
let certification: string;

/** health_detail's answer for `vital`, built from the current business type and stored answer. */
function detail(vital: string, over: Row = {}): Row {
  const r = RATED[vital];
  return {
    status: 'rated', reason: null, points: PTS[r.rating as string], as_of_date: D, source_as_of: AS_OF, method_version: 1,
    certification, rule: vital === 'collections' ? COLL_RULE : `The ${vital} rule.`, limits: LIMITS, max_points: 25,
    range: vital === 'cash' ? null : (RANGES[businessType]?.[vital] ?? null), answer: storedAnswer,
    business_type: businessType, may_change_type: role === 'owner',
    ...r, ...over,
  };
}
const notRatedDetail = (vital: string, status: string, reason: string | null): Row => ({
  ...detail(vital), status, reason, rating: null, points: null, test: null, comparison_basis: null, figures: {}, as_of_date: null,
});

let role: string;
let headerStatus: string;
let headerAnswer: Answer;
let detailAnswer: (args: { p_vital: string }) => Promise<Res>;
let saveAnswer: Answer;
let typeAnswer: Answer;

function installRpc() {
  client.rpc.mockImplementation((fn: string, args: Record<string, unknown>) => {
    if (fn === 'today_header') return headerAnswer();
    if (fn === 'today_checks')
      return Promise.resolve(ok([{ business_id: NEXA, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF }]));
    if (fn === 'health_detail') return detailAnswer(args as { p_vital: string });
    if (fn === 'save_health_feedback')
      return saveAnswer().then((r) => {
        if (!r.error) storedAnswer = args.p_answer as string;
        return r;
      });
    if (fn === 'set_business_type')
      return typeAnswer().then((r) => {
        if (!r.error) businessType = args.p_type as string;
        return r;
      });
    return Promise.resolve(serverError());
  });
}

const callsTo = (fn: string) => client.rpc.mock.calls.filter((c) => c[0] === fn);
let appStateHandlers: ((s: string) => void)[] = [];

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}
async function settle() {
  for (let i = 0; i < 5; i += 1) await tick(0);
}
async function setAppState(next: 'active' | 'background') {
  appState.currentState = next;
  await act(async () => {
    for (const h of appStateHandlers) h(next);
  });
  await tick(0);
}
async function open(vital = 'collections') {
  await render(<VitalScreen vital={vital} />);
  await settle();
}

/** Every visible text (nested texts joined) and every spoken label on screen. */
function textOf(node: { children: unknown[] }): string {
  return node.children.map((c) => (typeof c === 'string' ? c : textOf(c as { children: unknown[] }))).join('');
}
function shown(): string[] {
  const texts = screen.queryAllByText(/\S/).map((n) => textOf(n as unknown as { children: unknown[] }));
  const labels = screen
    .queryAllByLabelText(/\S/)
    .map((n) => String(n.props.accessibilityLabel ?? n.props['aria-label'] ?? ''));
  return [...texts, ...labels];
}
const anyShown = (test: (s: string) => boolean) => shown().some(test);
/** A "What would change it" line: starts with the rating and holds every part. */
const limitLine = (rating: 'Act now' | 'Watch', ...parts: string[]) =>
  anyShown((s) => s.startsWith(`${rating}:`) && parts.every((p) => s.includes(p)));
const limitLines = () => [...new Set(shown().filter((s) => /^(Act now|Watch):/.test(s)))];

function expectNoRatingParts() {
  expect(screen.queryByText(/of 25 points/)).toBeNull();
  expect(screen.queryByText(QUESTION)).toBeNull();
  expect(screen.queryAllByRole('radio')).toHaveLength(0);
  expect(screen.queryByText(CHANGE_IT)).toBeNull();
  expect(screen.queryByText(HISTORY_TITLE)).toBeNull();
  expect(screen.queryByText(RANGE_INFO)).toBeNull();
  expect(screen.queryByRole('button', { name: FULL_RULE })).toBeNull();
  expect(limitLines()).toEqual([]);
}

/** Cold-start warm-up, as in TodayHealth.test.tsx (loads RN's lazy modules outside any test). */
beforeAll(async () => {
  jest.useFakeTimers({ now: NOW });
  client.rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  await render(<VitalScreen vital="collections" />);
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
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  store.get.mockResolvedValue(NEXA);
  store.set.mockResolvedValue(undefined);
  role = 'owner';
  headerStatus = 'fresh';
  businessType = 'distributor';
  storedAnswer = null;
  certification = 'provisional';
  headerAnswer = () =>
    Promise.resolve(ok([{ business_id: NEXA, business_name: 'Nexa Electronics (sample)', sector: 'electronics', role, as_of: headerStatus === 'not_synced' ? null : AS_OF, freshness_status: headerStatus }]));
  detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital)));
  saveAnswer = answer(ok(null));
  typeAnswer = answer(ok(null));
  installRpc();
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

// ---------------------------------------------------------------- AC-9: a rated page, per vital

describe('AC-9: a rated vital page', () => {
  it('collections: one call; title, freshness, rating, figure, reason, points, date, limits, history, range, feedback', async () => {
    await open('collections');
    expect(callsTo('health_detail')).toEqual([['health_detail', { p_business_id: NEXA, p_vital: 'collections' }]]);
    expect(client.from).not.toHaveBeenCalled();
    expect(screen.getByRole('header', { name: 'Collections' })).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: Tally synced today/)).toBeOnTheScreen();
    expect(screen.getAllByText('Watch').length).toBeGreaterThanOrEqual(1);
    expect(screen.getAllByText('65 days').length).toBeGreaterThanOrEqual(1);
    expect(screen.getByText('30% of open customer bills are overdue.')).toBeOnTheScreen();
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    expect(screen.getByText(DATE)).toBeOnTheScreen();
    // What would change it: overdue 50 / 25, debtor days 30 / 15; you 30% and +8.3% (whole: 8%)
    expect(screen.getByText(CHANGE_IT)).toBeOnTheScreen();
    expect(screen.getByText('Watch: more than 25% overdue. You: 30%.')).toBeOnTheScreen();
    expect(limitLine('Act now', '50%', '30%')).toBe(true);
    // Review fix D: the debtor-days lines name debtor days; Act now first per test
    expect(limitLines()).toEqual([
      'Act now: more than 50% overdue. You: 30%.',
      'Watch: more than 25% overdue. You: 30%.',
      'Act now: debtor days up more than 30%. You: up 8%.',
      'Watch: debtor days up more than 15%. You: up 8%.',
    ]);
    // History: two month-ends and today
    expect(screen.getByText(HISTORY_TITLE)).toBeOnTheScreen();
    expect(anyShown((s) => /\b52 days\b/.test(s))).toBe(true);
    expect(anyShown((s) => /\b58 days\b/.test(s))).toBe(true);
    expect(screen.queryByText(FEW_MONTHS)).toBeNull();
    // Sector range with source, period, confidence and note (AC-12)
    expect(screen.getByText('Distributors: 38 to 53 days')).toBeOnTheScreen();
    expect(anyShown((s) => s.includes('Redington, Rashi Peripherals (Screener)'))).toBe(true);
    expect(anyShown((s) => s.includes('FY2024 to FY2026'))).toBe(true);
    expect(anyShown((s) => /\bLikely\b/.test(s))).toBe(true);
    expect(anyShown((s) => s.includes('IT distributors; mobile phone distributors collect faster.'))).toBe(true);
    expect(screen.getByText(RANGE_INFO)).toBeOnTheScreen();
    expect(screen.getByText(COMPARED)).toBeOnTheScreen();
    // Feedback, no answer yet
    expect(screen.getByText(QUESTION)).toBeOnTheScreen();
    for (const name of ANSWERS) expect(screen.getByRole('radio', { name })).not.toBeChecked();
    expect(screen.queryByText(THANKS)).toBeNull();
    // Not cash
    expect(screen.queryByText(CASH_NOTE)).toBeNull();
  });

  it('cash: the figure from the books, the note on what is not counted, rupee limits, and why there is no range', async () => {
    await open('cash');
    expect(screen.getByRole('header', { name: 'Cash' })).toBeOnTheScreen();
    expect(screen.getAllByText('₹30.0L').length).toBeGreaterThanOrEqual(1);
    expect(screen.getByText('Less than 1.5 times the ₹25.0L of supplier bills overdue or due in 7 days.')).toBeOnTheScreen();
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    expect(screen.getByText(CASH_NOTE)).toBeOnTheScreen();
    // Act now below 15,00,000 + 10,00,000 − 5,00,000 = ₹20.0L; Watch below 1.5 × 25,00,000 = ₹37.5L; you ₹30.0L
    expect(limitLine('Act now', '₹20.0L', '₹30.0L')).toBe(true);
    expect(limitLine('Watch', '₹37.5L', '₹30.0L')).toBe(true);
    // Review fixes B and D: the zero line first, then the short-of-bills line in the agreed words
    expect(limitLines()[0]).toBe('Act now: zero or below. You: ₹30.0L.');
    expect(screen.getByText('Act now: less than ₹20.0L, the supplier bills overdue or due in 7 days after unmatched payments. You: ₹30.0L.')).toBeOnTheScreen();
    expect(limitLines()).toHaveLength(3);
    expect(screen.getByText(NO_CASH_RANGE)).toBeOnTheScreen();
    expect(screen.queryByText(RANGE_INFO)).toBeNull();
  });

  it('margin: one decimal for points, the fall as "you", and the percent range', async () => {
    await open('margin');
    expect(screen.getByRole('header', { name: 'Margin' })).toBeOnTheScreen();
    expect(screen.getAllByText('9.2%').length).toBeGreaterThanOrEqual(1);
    expect(screen.getByText('Down 0.8 points on the same time last year.')).toBeOnTheScreen();
    expect(limitLine('Act now', '1.5', '0.8')).toBe(true);
    expect(limitLine('Watch', '0.5', '0.8')).toBe(true);
    // Review fix B: the zero line first, you = the margin; fix J: a fall says "down"
    expect(limitLines()[0]).toBe('Act now: 0% or below. You: 9.2%.');
    expect(limitLines()).toHaveLength(3);
    expect(limitLines().slice(1).every((l) => l.includes('You: down 0.8'))).toBe(true);
    expect(anyShown((s) => /^Distributors: 3%? to 6 ?%/.test(s))).toBe(true);
    expect(screen.getByText(RANGE_INFO)).toBeOnTheScreen();
    expect(screen.queryByText(CASH_NOTE)).toBeNull();
  });

  it('stock: Healthy, 25 of 25 points, unsold and stock-days limits, range 22 to 62 days', async () => {
    await open('stock');
    expect(screen.getByRole('header', { name: 'Stock' })).toBeOnTheScreen();
    expect(screen.getAllByText('Healthy').length).toBeGreaterThanOrEqual(1);
    expect(screen.getAllByText('72 days').length).toBeGreaterThanOrEqual(1);
    expect(screen.getByText('Stock is moving about as fast as your last 3 months.')).toBeOnTheScreen();
    expect(screen.getByText('25 of 25 points')).toBeOnTheScreen();
    expect(limitLine('Act now', '25%', '5%')).toBe(true);
    expect(limitLine('Watch', '10%', '5%')).toBe(true);
    expect(limitLine('Act now', '40%')).toBe(true);
    expect(limitLine('Watch', '20%')).toBe(true);
    // Review fix D: the stock-days lines name stock days; 72 vs 80 days is a fall of 10%
    expect(screen.getByText('Act now: stock days up more than 40%. You: down 10%.')).toBeOnTheScreen();
    expect(screen.getByText('Watch: stock days up more than 20%. You: down 10%.')).toBeOnTheScreen();
    expect(screen.getByText('Distributors: 22 to 62 days')).toBeOnTheScreen();
  });

  it('the full rule is closed, and opens to the reviewed text', async () => {
    await open('collections');
    expect(screen.queryByText(COLL_RULE)).toBeNull();
    await fireEvent.press(screen.getByRole('button', { name: FULL_RULE }));
    expect(screen.getByText(COLL_RULE)).toBeOnTheScreen();
  });

  it('provisional rules say so (AC-8); certified rules do not', async () => {
    await open('collections');
    expect(screen.getByText(PROVISIONAL)).toBeOnTheScreen();
    await act(async () => {
      screen.unmount();
    });
    certification = 'certified';
    await open('collections');
    expect(screen.queryByText(PROVISIONAL)).toBeNull();
  });

  it('goes back to Today', async () => {
    await open('collections');
    await fireEvent.press(screen.getByRole('button', { name: 'Back to Today' }));
    expect(replace).toHaveBeenCalledWith('/');
  });
});

// ---------------------------------------------------------------- AC-11: history

describe('AC-11: fewer than 2 history values', () => {
  it.each([
    ['one value', [{ date: D, value: 65 }]],
    ['none', []],
  ])('%s → no chart, one line', async (_n, history) => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, { history })));
    await open('collections');
    expect(screen.getByText(FEW_MONTHS)).toBeOnTheScreen();
    expect(anyShown((s) => /\b52 days\b|\b58 days\b/.test(s))).toBe(false);
  });

  it('null and malformed values are left out, not drawn as zero', async () => {
    const history = [{ date: '2026-09-30', value: null }, { date: '2026-10-31', value: 52 }, { date: '2026-11-30', value: 'x' }, { date: D, value: 65 }];
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, { history })));
    await open('collections');
    expect(anyShown((s) => /\b52 days\b/.test(s))).toBe(true);
    expect(anyShown((s) => /(^|\D)0 days\b/.test(s))).toBe(false);
    expect(screen.queryByText(FEW_MONTHS)).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-12: range variants

describe('AC-12: the sector range block', () => {
  it('a business that does both: says there is no single range', async () => {
    businessType = 'distributor_retailer';
    await open('collections');
    expect(screen.getByText(NO_BOTH_RANGE)).toBeOnTheScreen();
    expect(screen.queryByText(RANGE_INFO)).toBeNull();
    expect(screen.queryByText(/38 to 53/)).toBeNull();
  });

  it('no range for the sector: "No sector range yet."', async () => {
    businessType = 'retailer';
    await open('margin'); // no retailer margin range in this answer
    expect(screen.getByText(NO_RANGE)).toBeOnTheScreen();
    expect(screen.queryByText(RANGE_INFO)).toBeNull();
  });

  it('a retailer sees the retailer range', async () => {
    businessType = 'retailer';
    await open('collections');
    expect(anyShown((s) => /retailer/i.test(s) && /\b0 to 9 days\b/.test(s))).toBe(true);
    expect(screen.queryByText('Distributors: 38 to 53 days')).toBeNull();
  });
});

// ---------------------------------------------------------------- AC-10: hidden means hidden

describe('AC-10: a vital that is not rated shows the reason only', () => {
  it.each([
    ['being_checked', null, BEING_CHECKED],
    ['not_enough_data', 'G1_bills_not_usable', 'Too many customer bills have no due date or are not matched in Tally'],
    ['pending', null, 'Updating. This takes about a minute'],
    ['not_certified', null, 'Not enough data yet'],
  ])('%s / %s → "%s"; no figure, history, range or feedback, even if the server sent them', async (status, reason, text) => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(notRatedDetail(p_vital, status, reason)));
    storedAnswer = 'right';
    await open('collections');
    expect(screen.getByRole('header', { name: 'Collections' })).toBeOnTheScreen();
    expect(screen.getByText(text)).toBeOnTheScreen();
    expectNoRatingParts();
    expect(anyShown((s) => /\b(52|58|65) days\b/.test(s))).toBe(false);
    expect(screen.queryByText(/38 to 53/)).toBeNull();
    expect(screen.queryByText(DATE)).toBeNull();
    expect(screen.queryByText(COLL_RULE)).toBeNull();
    for (const word of ['Healthy', 'Watch', 'Act now']) expect(screen.queryByText(word)).toBeNull();
  });
});

// ---------------------------------------------------------------- states

describe('states', () => {
  it('loading, then an error with Try again, which loads again', async () => {
    let fail!: (e: Error) => void;
    detailAnswer = () => new Promise((_, reject) => { fail = reject; });
    await open('collections');
    expect(screen.getByText(LOADING)).toBeOnTheScreen();
    expect(screen.queryByText(ERROR)).toBeNull();
    await act(async () => fail(new TypeError('Network request failed')));
    await settle();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    expect(screen.queryByText(LOADING)).toBeNull();
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital)));
    await fireEvent.press(screen.getByRole('button', { name: 'Try again' }));
    await settle();
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    expect(screen.queryByText(ERROR)).toBeNull();
  });

  it('a server error shows the error', async () => {
    detailAnswer = () => Promise.resolve(serverError());
    await open('collections');
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    expect(screen.queryByText(/of 25 points/)).toBeNull();
  });

  it('gives up after 10 seconds without an answer', async () => {
    detailAnswer = () => new Promise(() => undefined);
    await open('collections');
    await tick(10_000);
    await settle();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
  });

  it('a malformed answer (another method version) is never shown: the error, or back to Today', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, { method_version: 2 })));
    await open('collections');
    expect(screen.queryByText(/of 25 points/)).toBeNull();
    expect(screen.queryByText('65 days')).toBeNull();
    expect(screen.queryByText(ERROR) !== null || replace.mock.calls.some((c) => c[0] === '/')).toBe(true);
  });

  it('Today itself failing shows the error, and Try again recovers', async () => {
    const good = headerAnswer;
    headerAnswer = answer(serverError());
    await open('collections');
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    headerAnswer = good;
    await fireEvent.press(screen.getByRole('button', { name: 'Try again' }));
    await settle();
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
  });

  it('no access (the server gives null) → back to Today', async () => {
    detailAnswer = () => Promise.resolve(ok(null));
    await open('collections');
    expect(replace).toHaveBeenCalledWith('/');
    expect(screen.queryByText(/of 25 points/)).toBeNull();
  });

  it('sales staff → back to Today without asking', async () => {
    role = 'sales_staff';
    await open('collections');
    expect(replace).toHaveBeenCalledWith('/');
    expect(callsTo('health_detail')).toHaveLength(0);
  });

  it.each([['no business', null], ['access removed', NEXA]])('%s → back to Today without asking', async (_n, stored) => {
    store.get.mockResolvedValue(stored);
    headerAnswer = answer(ok([]));
    await open('collections');
    expect(replace).toHaveBeenCalledWith('/');
    expect(callsTo('health_detail')).toHaveLength(0);
  });

  it.each(['profit', 'Cash', '', 'cash/1', 'score'])('an unknown name in the address (%p) → back to Today without asking', async (name) => {
    await open(name);
    expect(replace).toHaveBeenCalledWith('/');
    expect(callsTo('health_detail')).toHaveLength(0);
  });

  it.each([
    ['being_checked', BEING_CHECKED],
    ['not_synced', WAITING],
  ])('header %s → no call; the page says "%s"', async (status, text) => {
    headerStatus = status;
    await open('collections');
    expect(callsTo('health_detail')).toHaveLength(0);
    expect(screen.getByText(text)).toBeOnTheScreen();
    expectNoRatingParts();
    expect(replace).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------- AC-16: refresh and the 10-minute drop

describe('AC-16: refresh with Today; kept figures dropped 10 minutes after the last good answer', () => {
  it('asks again at each 5-minute poll and shows the new answer', async () => {
    await open('collections');
    expect(callsTo('health_detail')).toHaveLength(1);
    // 20,00,000 / 1,00,00,000 = 20% (≤ 25) and 65 / 60 = +8.3% → Healthy
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, {
      rating: 'healthy', points: 25, test: 'none',
      figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(2000000), receivables_ageing: f(10000000) },
    })));
    await tick(POLL);
    await settle();
    expect(callsTo('health_detail')).toHaveLength(2);
    expect(screen.getByText('25 of 25 points')).toBeOnTheScreen();
  });

  it('a failing refresh keeps the page under 10 minutes, then drops it', async () => {
    await open('collections');
    detailAnswer = () => Promise.resolve(serverError());
    await tick(POLL);
    await settle();
    expect(callsTo('health_detail').length).toBeGreaterThanOrEqual(2);
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    await tick(POLL - 1_000 - 5); // just under 10 minutes after the good answer was asked for
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    await tick(1_005);
    await settle();
    expect(screen.queryByText('15 of 25 points')).toBeNull();
    expect(screen.queryByText('65 days')).toBeNull();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
  });

  it('Today failing (no new load): the page is there at 9 min 59 s and gone at 10 min', async () => {
    await open('collections');
    headerAnswer = answer(serverError());
    await tick(POLL);
    expect(callsTo('health_detail')).toHaveLength(1);
    await tick(POLL - 1_000);
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    await tick(1_000);
    await settle();
    expect(screen.queryByText('15 of 25 points')).toBeNull();
  });

  it('back from the background after more than 10 minutes with no timer fired: no figures', async () => {
    await open('collections');
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
    await setAppState('background');
    headerAnswer = answer(serverError());
    detailAnswer = () => Promise.resolve(serverError());
    jest.setSystemTime(NOW.getTime() + 11 * 60_000);
    await setAppState('active');
    await settle();
    expect(screen.queryByText('15 of 25 points')).toBeNull();
    expect(screen.queryByText('65 days')).toBeNull();
  });

  it('back from the background before 10 minutes: the figures stay', async () => {
    await open('collections');
    await setAppState('background');
    headerAnswer = answer(serverError());
    detailAnswer = () => Promise.resolve(serverError());
    jest.setSystemTime(NOW.getTime() + 9 * 60_000);
    await setAppState('active');
    await settle();
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
  });

  it('access gone at a refresh → back to Today, figures gone', async () => {
    await open('collections');
    detailAnswer = () => Promise.resolve(ok(null));
    await tick(POLL);
    await settle();
    expect(replace).toHaveBeenCalledWith('/');
    expect(screen.queryByText('15 of 25 points')).toBeNull();
  });

  it('a header that turns being_checked stops asking; the figures go', async () => {
    await open('collections');
    headerStatus = 'being_checked';
    await tick(POLL);
    await settle();
    expect(callsTo('health_detail')).toHaveLength(1);
    expect(screen.queryByText('15 of 25 points')).toBeNull();
    expect(screen.getByText(BEING_CHECKED)).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- AC-13: feedback

describe('AC-13: "Does this rating feel right?"', () => {
  const saved = () => callsTo('save_health_feedback').map((c) => c[1]);

  it.each([
    ['Yes', 'right'],
    ['Too harsh', 'too_harsh'],
    ['Too soft', 'too_soft'],
  ])('%s saves %s for the rating shown, then thanks', async (name, value) => {
    await open('collections');
    await fireEvent.press(screen.getByRole('radio', { name }));
    await settle();
    expect(saved()).toEqual([{ p_business_id: NEXA, p_vital: 'collections', p_rating: 'watch', p_answer: value }]);
    expect(screen.getByRole('radio', { name })).toBeChecked();
    expect(screen.getByText(THANKS)).toBeOnTheScreen();
  });

  it('a stored answer is shown checked and can be changed', async () => {
    storedAnswer = 'right';
    await open('collections');
    expect(screen.getByRole('radio', { name: 'Yes' })).toBeChecked();
    await fireEvent.press(screen.getByRole('radio', { name: 'Too soft' }));
    await settle();
    expect(saved()).toEqual([{ p_business_id: NEXA, p_vital: 'collections', p_rating: 'watch', p_answer: 'too_soft' }]);
    expect(screen.getByRole('radio', { name: 'Too soft' })).toBeChecked();
    expect(screen.getByRole('radio', { name: 'Yes' })).not.toBeChecked();
  });

  it('AIB71 (the rating changed meanwhile): the page loads the new rating and says so', async () => {
    await open('collections');
    expect(callsTo('health_detail')).toHaveLength(1);
    saveAnswer = answer(aib71());
    // Now Act now: 60,00,000 / 1,00,00,000 = 60% overdue (> 50)
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, {
      rating: 'act_now', points: 5,
      figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(6000000), receivables_ageing: f(10000000) },
    })));
    await fireEvent.press(screen.getByRole('radio', { name: 'Too harsh' }));
    await settle();
    expect(callsTo('health_detail')).toHaveLength(2);
    expect(screen.getByText(CHANGED)).toBeOnTheScreen();
    expect(screen.getByText('5 of 25 points')).toBeOnTheScreen();
    expect(screen.getByText('60% of open customer bills are overdue.')).toBeOnTheScreen();
    for (const name of ANSWERS) expect(screen.getByRole('radio', { name })).not.toBeChecked();
    expect(screen.queryByText(THANKS)).toBeNull();
    expect(screen.queryByText(SAVE_FAILED)).toBeNull();
  });

  it.each<[string, Answer]>([
    ['a server error', answer(serverError())],
    ['no network', () => Promise.reject(new TypeError('Network request failed'))],
    ['a refusal (42501)', answer({ data: null, error: { message: 'not allowed', details: null, hint: null, code: '42501' } })],
  ])('%s: "We couldn\'t save that. Try again." and the choice stays open', async (_n, fail) => {
    saveAnswer = fail;
    await open('collections');
    await fireEvent.press(screen.getByRole('radio', { name: 'Yes' }));
    await settle();
    expect(screen.getByText(SAVE_FAILED)).toBeOnTheScreen();
    expect(screen.queryByText(THANKS)).toBeNull();
    for (const name of ANSWERS) expect(screen.getByRole('radio', { name })).not.toBeChecked();
    expect(screen.queryByText(/of 25 points/)).toBeOnTheScreen(); // the page stays
    saveAnswer = answer(ok(null));
    await fireEvent.press(screen.getByRole('radio', { name: 'Yes' }));
    await settle();
    expect(callsTo('save_health_feedback')).toHaveLength(2);
    expect(screen.getByRole('radio', { name: 'Yes' })).toBeChecked();
    expect(screen.queryByText(SAVE_FAILED)).toBeNull();
  });

  it('one request at a time: a double tap, or another answer while saving, sends one request', async () => {
    let release!: () => void;
    saveAnswer = () => new Promise((resolve) => { release = () => resolve(ok(null)); });
    await open('collections');
    await fireEvent.press(screen.getByRole('radio', { name: 'Yes' }));
    await fireEvent.press(screen.getByRole('radio', { name: 'Yes' }));
    await fireEvent.press(screen.getByRole('radio', { name: 'Too harsh' }));
    await settle();
    expect(callsTo('save_health_feedback')).toHaveLength(1);
    await act(async () => release());
    await settle();
    expect(callsTo('save_health_feedback')).toHaveLength(1);
    expect(screen.getByText(THANKS)).toBeOnTheScreen();
  });

  it('the accountant can answer too', async () => {
    role = 'accountant';
    await open('collections');
    await fireEvent.press(screen.getByRole('radio', { name: 'Yes' }));
    await settle();
    expect(callsTo('save_health_feedback')).toHaveLength(1);
  });
});

// ---------------------------------------------------------------- AC-14: business type

describe('AC-14: business type', () => {
  it('the owner changes it: three choices, saved, and the new range shows at once', async () => {
    await open('collections');
    expect(screen.getByText(COMPARED)).toBeOnTheScreen();
    await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
    for (const choice of ['Distributor', 'Retailer', 'Both']) expect(screen.getByText(choice)).toBeOnTheScreen();
    await fireEvent.press(screen.getByText('Retailer'));
    await settle();
    expect(callsTo('set_business_type').map((c) => c[1])).toEqual([{ p_business_id: NEXA, p_type: 'retailer' }]);
    expect(callsTo('health_detail')).toHaveLength(2);
    expect(anyShown((s) => /retailer/i.test(s) && /\b0 to 9 days\b/.test(s))).toBe(true);
    expect(screen.queryByText('Distributors: 38 to 53 days')).toBeNull();
    expect(anyShown((s) => /^Compared with retailers/.test(s))).toBe(true);
    // No rating changes (AC-14)
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen();
  });

  it('"Both" → the page says there is no single range', async () => {
    await open('collections');
    await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
    await fireEvent.press(screen.getByText('Both'));
    await settle();
    expect(callsTo('set_business_type').map((c) => c[1])).toEqual([{ p_business_id: NEXA, p_type: 'distributor_retailer' }]);
    expect(screen.getByText(NO_BOTH_RANGE)).toBeOnTheScreen();
  });

  it('a failure says "We couldn\'t save that. Try again." and keeps the old range', async () => {
    typeAnswer = answer(serverError());
    await open('collections');
    await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
    await fireEvent.press(screen.getByText('Retailer'));
    await settle();
    expect(screen.getByText(SAVE_FAILED)).toBeOnTheScreen();
    expect(screen.getByText('Distributors: 38 to 53 days')).toBeOnTheScreen();
  });

  it('only the owner: the accountant sees the type but no Change', async () => {
    role = 'accountant';
    await open('collections');
    expect(screen.getByText(COMPARED)).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Change' })).toBeNull();
    expect(callsTo('set_business_type')).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- AC-19: nothing logged

describe('AC-19: no figure or rating in logs', () => {
  it('a load, a failed save, AIB71, a type failure and a failed refresh log nothing', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => {}));
    try {
      await open('collections');
      saveAnswer = answer(serverError());
      await fireEvent.press(screen.getByRole('radio', { name: 'Yes' }));
      await settle();
      saveAnswer = answer(aib71());
      await fireEvent.press(screen.getByRole('radio', { name: 'Too soft' }));
      await settle();
      typeAnswer = () => Promise.reject(new TypeError('Network request failed'));
      await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
      await fireEvent.press(screen.getByText('Retailer'));
      await settle();
      detailAnswer = () => Promise.reject(new TypeError('Network request failed'));
      await tick(POLL);
      await settle();
      for (const s of spies) expect(s).not.toHaveBeenCalled();
    } finally {
      for (const s of spies) s.mockRestore();
    }
  });
});

// ---------------------------------------------------------------- agreed review fixes (PR-C, tester, 2026-12-25)

const SAVED_NOT_RELOADED = "Saved. We couldn't load the page again. Try again.";
const CHANGED_TYPE = 'Changed.';
/** Collections at Act now: 60,00,000 / 1,00,00,000 = 60% overdue (> 50). */
const COLL_ACT_NOW: Row = {
  rating: 'act_now', points: 5,
  figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(6000000), receivables_ageing: f(10000000) },
};
/** Collections with `overdue` of 1,00,00,000 open; 65 vs 60 days = +8.3% (≤ 15). */
const collWith = (overdue: number, rating: string, test: string, ageing = 10000000): Row => ({
  rating, points: PTS[rating], test,
  figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(overdue), receivables_ageing: f(ageing) },
});
/** The node or one of its parents announces changes politely. */
function politeAround(node: unknown): boolean {
  let n = node as { props?: Record<string, unknown>; parent?: unknown } | null;
  while (n) {
    const live = n.props?.['aria-live'] ?? n.props?.accessibilityLiveRegion;
    if (live === 'polite') return true;
    n = (n.parent ?? null) as typeof n;
  }
  return false;
}
const radio = (name: string) => screen.getByRole('radio', { name });

describe('review fix B: the zero lines', () => {
  it('cash with nothing due: only the zero line', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, {
      rating: 'healthy', points: 25, test: 'none',
      figures: { cash_bank_balance: f(3000000), payables_overdue: f(0), payables_due_7d: f(0), payables_unmatched: f(0), supplier_checks: { pct_untracked_suppliers: 0, pct_without_due_date: 0 } },
    })));
    await open('cash');
    expect(limitLines()).toEqual(['Act now: zero or below. You: ₹30.0L.']);
  });

  it('margin at zero or below without a comparison: the zero line only', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, {
      rating: 'act_now', points: 5, test: 'no_margin', comparison_basis: 'none', figures: { gross_margin_pct_90d: f(-1, null, 'none') },
    })));
    await open('margin');
    expect(screen.getByText('5 of 25 points')).toBeOnTheScreen();
    expect(limitLines()).toHaveLength(1);
    expect(limitLine('Act now', '0% or below', 'You: ')).toBe(true);
  });
});

describe('review fix J: the margin line says "down" for a fall and "up" for a rise', () => {
  it('9.2% against 9.0% is a rise of 0.2 points: "up", never "down"', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, {
      rating: 'healthy', points: 25, test: 'none', figures: { gross_margin_pct_90d: f(9.2, 9.0, 'last_year') },
    })));
    await open('margin');
    const lines = limitLines().filter((l) => !l.includes('0% or below'));
    expect(lines).toHaveLength(2);
    for (const l of lines) {
      expect(l).toContain('You: up 0.2');
      expect(l).not.toContain('down 0.2');
    }
  });

  it('9.2% against 10.0% is a fall of 0.8 points: "down", never "up"', async () => {
    await open('margin');
    const lines = limitLines().filter((l) => !l.includes('0% or below'));
    expect(lines).toHaveLength(2);
    for (const l of lines) {
      expect(l).toContain('You: down 0.8');
      expect(l).not.toContain('up 0.8');
    }
  });
});

describe('review fix E: "just over" / "just under" a limit', () => {
  it.each<[string, number, string, string, string]>([
    // 25,00,400 / 1,00,00,000 = 25.004%: "25.0" at one more decimal is still the limit
    ['25.004%', 2500400, 'watch', 'overdue_share', 'Watch: more than 25% overdue. You: just over 25%.'],
    // 24,99,600 / 1,00,00,000 = 24.996%
    ['24.996%', 2499600, 'healthy', 'none', 'Watch: more than 25% overdue. You: just under 25%.'],
    // exactly 25%: equal stays "25%"
    ['25%', 2500000, 'healthy', 'none', 'Watch: more than 25% overdue. You: 25%.'],
    // 25.3%: one more decimal tells it from the limit
    ['25.3%', 2530000, 'watch', 'overdue_share', 'Watch: more than 25% overdue. You: 25.3%.'],
  ])('%s overdue: the Watch line is right (overdue %d)', async (_n, overdue, rating, test, line) => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, collWith(overdue, rating, test))));
    await open('collections');
    expect(screen.getByText(line)).toBeOnTheScreen();
    expect(anyShown((s) => /\d\.\d0%|25\.00/.test(s))).toBe(false);
  });

  it('far from a limit nothing is added: 25.004% against 50% reads 25%', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, collWith(2500400, 'watch', 'overdue_share'))));
    await open('collections');
    expect(screen.getByText('Act now: more than 50% overdue. You: 25%.')).toBeOnTheScreen();
  });
});

describe('review fix F: a share whose total is 0 reads 0%, as the server rates it', () => {
  it('collections with no open customer bills: the overdue lines say 0%', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, collWith(0, 'healthy', 'none', 0))));
    await open('collections');
    expect(screen.getByText('Act now: more than 50% overdue. You: 0%.')).toBeOnTheScreen();
    expect(screen.getByText('Watch: more than 25% overdue. You: 0%.')).toBeOnTheScreen();
    expect(limitLines()).toHaveLength(4);
  });

  it('stock with no stock value: the unsold lines say 0%', async () => {
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, {
      figures: { stock_days: f(72, 80, 'prev_3m'), stock_unsold_90d: f(0), stock_value: f(0) },
    })));
    await open('stock');
    expect(limitLine('Act now', '25%', 'You: 0%.')).toBe(true);
    expect(limitLine('Watch', '10%', 'You: 0%.')).toBe(true);
    expect(limitLines()).toHaveLength(4);
  });
});

describe('review fixes A and C: feedback while the rating changes', () => {
  it('A: after AIB71 the old choices stay disabled until the new rating has arrived', async () => {
    await open('collections');
    saveAnswer = answer(aib71());
    let release!: () => void;
    detailAnswer = ({ p_vital }) => new Promise((resolve) => { release = () => resolve(ok(detail(p_vital, COLL_ACT_NOW))); });
    await fireEvent.press(radio('Too harsh'));
    await settle();
    expect(callsTo('health_detail')).toHaveLength(2);
    expect(screen.getByText('15 of 25 points')).toBeOnTheScreen(); // the old rating, still waiting
    for (const name of ANSWERS) expect(radio(name)).toBeDisabled();
    await fireEvent.press(radio('Yes'));
    await settle();
    expect(callsTo('save_health_feedback')).toHaveLength(1);
    await act(async () => release());
    await settle();
    expect(screen.getByText('5 of 25 points')).toBeOnTheScreen();
    expect(screen.getByText(CHANGED)).toBeOnTheScreen();
    for (const name of ANSWERS) expect(radio(name)).toBeEnabled();
  });

  it('A: after AIB71 the new rating fails to load: "We couldn\'t load this rating. Try again."; Try again loads it', async () => {
    await open('collections');
    saveAnswer = answer(aib71());
    detailAnswer = () => Promise.resolve(serverError());
    await fireEvent.press(radio('Too harsh'));
    await settle();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    expect(screen.queryByText(SAVE_FAILED)).toBeNull();
    expect(screen.queryByText(THANKS)).toBeNull();
    for (const name of ANSWERS) expect(radio(name)).toBeDisabled();
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, COLL_ACT_NOW)));
    await fireEvent.press(screen.getByRole('button', { name: 'Try again' }));
    await settle();
    expect(callsTo('health_detail')).toHaveLength(3);
    expect(screen.getByText('5 of 25 points')).toBeOnTheScreen();
    expect(screen.queryByText(ERROR)).toBeNull();
    for (const name of ANSWERS) expect(radio(name)).toBeEnabled();
    expect(callsTo('save_health_feedback')).toHaveLength(1);
  });

  it('C: a save that finishes after the rating shown has changed does not mark the new rating as answered', async () => {
    let release!: () => void;
    saveAnswer = () => new Promise((resolve) => { release = () => resolve(ok(null)); });
    await open('collections');
    await fireEvent.press(radio('Yes'));
    await settle();
    expect(callsTo('save_health_feedback')).toHaveLength(1);
    // Meanwhile a refresh on return to the app brings a new rating, no answer stored. The clock moves 2 minutes with no
    // timer fired (as in the background), so the save's own 10 s limit has not run out.
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital, { ...COLL_ACT_NOW, answer: null })));
    await setAppState('background');
    jest.setSystemTime(NOW.getTime() + 2 * 60_000);
    await setAppState('active');
    await settle();
    expect(callsTo('health_detail')).toHaveLength(2);
    expect(screen.getByText('5 of 25 points')).toBeOnTheScreen();
    await act(async () => release());
    await settle();
    expect(screen.queryByText(SAVE_FAILED)).toBeNull(); // the save itself went through
    for (const name of ANSWERS) expect(radio(name)).not.toBeChecked();
    expect(screen.queryByText(THANKS)).toBeNull();
  });
});

describe('review fixes A and G: business type', () => {
  it('G: the current type is selected, and "Change" says whether the choices are open', async () => {
    await open('collections');
    expect(screen.getByRole('button', { name: 'Change' })).toBeCollapsed();
    await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
    expect(screen.getByRole('button', { name: 'Change' })).toBeExpanded();
    expect(screen.getByRole('button', { name: 'Distributor' })).toBeSelected();
    expect(screen.getByRole('button', { name: 'Retailer' })).not.toBeSelected();
    expect(screen.getByRole('button', { name: 'Both' })).not.toBeSelected();
  });

  it('A: after a good save the choices stay disabled until the new answer arrives; then "Changed." politely', async () => {
    await open('collections');
    let release!: () => void;
    detailAnswer = ({ p_vital }) => new Promise((resolve) => { release = () => resolve(ok(detail(p_vital))); });
    await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
    await fireEvent.press(screen.getByRole('button', { name: 'Retailer' }));
    await settle();
    expect(callsTo('set_business_type')).toHaveLength(1);
    expect(callsTo('health_detail')).toHaveLength(2);
    for (const name of ['Distributor', 'Retailer', 'Both']) expect(screen.getByRole('button', { name })).toBeDisabled();
    expect(screen.getByText('Distributors: 38 to 53 days')).toBeOnTheScreen();
    expect(screen.queryByText(CHANGED_TYPE)).toBeNull();
    await act(async () => release());
    await settle();
    expect(anyShown((s) => /retailer/i.test(s) && /\b0 to 9 days\b/.test(s))).toBe(true);
    const changed = screen.getByText(CHANGED_TYPE);
    expect(politeAround(changed)).toBe(true);
    expect(screen.queryByText(SAVE_FAILED)).toBeNull();
  });

  it('A: saved, but the page could not load again: says so, and Try again loads it', async () => {
    await open('collections');
    detailAnswer = () => Promise.resolve(serverError());
    await fireEvent.press(screen.getByRole('button', { name: 'Change' }));
    await fireEvent.press(screen.getByRole('button', { name: 'Retailer' }));
    await settle();
    expect(callsTo('set_business_type')).toHaveLength(1);
    expect(screen.getByText(SAVED_NOT_RELOADED)).toBeOnTheScreen();
    expect(screen.queryByText(SAVE_FAILED)).toBeNull();
    expect(screen.queryByText(CHANGED_TYPE)).toBeNull();
    detailAnswer = ({ p_vital }) => Promise.resolve(ok(detail(p_vital)));
    await fireEvent.press(screen.getByRole('button', { name: 'Try again' }));
    await settle();
    expect(callsTo('health_detail')).toHaveLength(3);
    expect(callsTo('set_business_type')).toHaveLength(1);
    expect(anyShown((s) => /retailer/i.test(s) && /\b0 to 9 days\b/.test(s))).toBe(true);
    expect(screen.queryByText(SAVED_NOT_RELOADED)).toBeNull();
  });
});
