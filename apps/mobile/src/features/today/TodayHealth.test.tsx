/**
 * 05b step 2 — Today asks for the health section (AC-1, 2, 3, 16, 19 unit part). Mocked Supabase client (answers by
 * function name), session and store; fake timers only (system clock 18:30 IST 24 Dec 2026).
 *
 * Contract (plan-05b "Interfaces (PR-A)", literal):
 *   useHealth(businessId | null, refreshKey) → { health: Health | null, loading: boolean }. Asks for
 *   rpc('health_vitals', { p_business_id }) and rpc('health_score', { p_business_id }) together, with Today's 10 s limit.
 *   Loads again when refreshKey (Today's lastSuccessAt) changes. On mismatch, one more try. On failure, keeps the last
 *   answer until it is 10 minutes old, then null. Another business: null at once.
 *   TodayScreen shows HealthSection in place of the empty box when health is not null, and asks only when the header
 *   status is `fresh` or `stale`.
 * Rows are the shape of 05a's functions (supabase/migrations/20261225000600_health_rules.sql). Points by hand:
 * cash Act now 5 + margin Healthy 25 + collections Watch 15 + stock Healthy 25 = 70 → "70 of 100", Fair.
 */
import { act, render, renderHook, screen, within } from '@testing-library/react-native';
import { AppState } from 'react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { useHealth } from '../health/useHealth';
import { TodayScreen } from './TodayScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: {
    auth: { getSession: jest.fn(), onAuthStateChange: jest.fn(), signOut: jest.fn() },
    rpc: jest.fn(),
    from: jest.fn(),
    schema: jest.fn(),
  },
}));

jest.mock('../../lib/session', () => ({
  useSession: jest.fn(),
  SessionProvider: ({ children }: { children: unknown }) => children,
}));

jest.mock('../../lib/lastBusiness', () => ({
  lastBusiness: { get: jest.fn(), set: jest.fn(), clear: jest.fn() },
  lastBusinessKey: (userId: string) => `aiba.lastBusinessId.${userId}`,
}));

const client = supabase as unknown as { rpc: jest.Mock; from: jest.Mock; schema: jest.Mock };
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock; clear: jest.Mock };
const mockUseSession = useSession as jest.Mock;
const appState = AppState as unknown as { addEventListener: jest.Mock; currentState: unknown };

const NOW = new Date('2026-12-24T13:00:00Z'); // 18:30 IST 24 Dec 2026
const AS_OF = '2026-12-24T12:00:00Z';
const POLL = 300_000;
const TIMEOUT = 10_000;

const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const NEXA_ID = '10000000-0000-4000-a000-000000000001';
const OTHER_ID = '10000000-0000-4000-a000-000000000002';
const NAME = 'Nexa Electronics (sample)';
const OTHER_NAME = 'Other Traders (test)';

const S7_TITLE = 'Your advice will appear here';
const E6 = "We couldn't load your business. Try again.";
const EYEBROW = 'Business health';
const SCORE = '70 of 100';

// ---------------------------------------------------------------- answers

type Res = { data: unknown; error: unknown };
type Answer = () => Promise<Res>;
const ok = (data: unknown): Res => ({ data, error: null });
const serverError = (): Res => ({ data: null, error: { message: 'internal error', details: '', hint: '', code: 'XX000' } });
const answer = (r: Res): Answer => () => Promise.resolve(r);
const never: Answer = () => new Promise(() => {});
const reject: Answer = () => Promise.reject(new TypeError('Network request failed'));

const headerRow = (freshness_status = 'fresh', over: Record<string, unknown> = {}) => ({
  business_id: NEXA_ID, business_name: NAME, sector: 'electronics', role: 'owner', as_of: AS_OF, freshness_status, ...over,
});
const checksRow = (business_id = NEXA_ID) => ({ business_id, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF });

const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const base = { method_version: 1, certification: 'provisional', as_of_date: '2026-12-24', source_as_of: AS_OF, status: 'rated', reason: null };
const VITAL_ROWS = [
  { ...base, vital: 'cash', rating: 'act_now', points: 5, test: 'short_of_bills', comparison_basis: 'none',
    figures: { cash_bank_balance: f(4773349.71), payables_overdue: f(4709245), payables_due_7d: f(1290396), payables_unmatched: f(630000) } },
  { ...base, vital: 'margin', rating: 'healthy', points: 25, test: 'none', comparison_basis: 'last_year',
    figures: { gross_margin_pct_90d: f(9.2, 9.0, 'last_year') } },
  { ...base, vital: 'collections', rating: 'watch', points: 15, test: 'overdue_share', comparison_basis: 'prev_3m',
    figures: { debtor_days: f(65, 60, 'prev_3m'), overdue_receivables: f(3000000), receivables_ageing: f(10000000) } },
  { ...base, vital: 'stock', rating: 'healthy', points: 25, test: 'none', comparison_basis: 'prev_3m',
    figures: { stock_days: f(72, 80, 'prev_3m'), stock_unsold_90d: f(500000), stock_value: f(10000000) } },
];
const scoreRow = (score: number | null = 70, over: Record<string, unknown> = {}) => ({
  score, band: score === null ? null : 'fair', rated: 4, needed: 3, method_version: 1, previous_score: 65, previous_date: '2026-11-30', ...over,
});
const NOT_RATED = VITAL_ROWS.map((r) => ({
  ...r, status: 'not_certified', rating: null, points: null, test: null, comparison_basis: null, figures: {}, as_of_date: null, source_as_of: null,
}));

let headerAnswer: Answer;
let checksAnswer: Answer;
let vitalsAnswer: Answer;
let scoreAnswer: Answer;

function installRpc() {
  client.rpc.mockImplementation((fn: string) => {
    if (fn === 'today_header') return headerAnswer();
    if (fn === 'today_checks') return checksAnswer();
    if (fn === 'health_vitals') return vitalsAnswer();
    if (fn === 'health_score') return scoreAnswer();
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
async function setAppState(next: 'active' | 'background') {
  appState.currentState = next;
  await act(async () => {
    for (const h of appStateHandlers) h(next);
  });
  await tick(0);
}

async function renderToday(name = NAME) {
  await render(<TodayScreen />);
  for (let i = 0; i < 5; i += 1) await tick(0);
  await screen.findByText(name);
}

const body = () => within(screen.getByTestId('today-body'));
function expectSection() {
  expect(body().getByText(EYEBROW)).toBeOnTheScreen();
  expect(body().queryByText(S7_TITLE)).toBeNull();
}
function expectTodayAsBefore(name = NAME) {
  expect(body().getByText(S7_TITLE)).toBeOnTheScreen();
  expect(screen.queryByText(EYEBROW)).toBeNull();
  expect(screen.queryByText(E6)).toBeNull();
  expect(screen.queryByRole('button', { name: 'Try again' })).toBeNull();
  expect(screen.getByText(name)).toBeOnTheScreen();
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
  scoreAnswer = answer(ok([scoreRow()]));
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

// ---------------------------------------------------------------- AC-1: the section replaces the empty box

describe('AC-1: a rated vital puts the section on Today', () => {
  it.each(['fresh', 'stale'])('%s header → both health calls for the business, and the section instead of the empty box', async (status) => {
    headerAnswer = answer(ok([headerRow(status)]));
    await renderToday();
    expect(callsTo('health_vitals')).toEqual([['health_vitals', { p_business_id: NEXA_ID }]]);
    expect(callsTo('health_score')).toEqual([['health_score', { p_business_id: NEXA_ID }]]);
    expectSection();
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    expect(screen.getByText('Up 5 since 30 Nov.')).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Cash\b/)).toBeOnTheScreen();
    expect(client.from).not.toHaveBeenCalled();
    expect(client.schema).not.toHaveBeenCalled();
  });

  it('one rated vital is enough for the section', async () => {
    vitalsAnswer = answer(ok([VITAL_ROWS[0], ...NOT_RATED.slice(1)]));
    scoreAnswer = answer(ok([scoreRow(null, { rated: 1 })]));
    await renderToday();
    expectSection();
    expect(screen.getByText('No score yet')).toBeOnTheScreen();
  });

  it('the header and its line stay as they were', async () => {
    await renderToday();
    expect(screen.getByText('Electronics')).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: Tally synced today/)).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- AC-2: nothing to show

describe('AC-2: Today looks exactly as it does now', () => {
  it.each([
    ['not_synced', null],
    ['being_checked', AS_OF],
  ])('%s header → no health call at all (not asked before the first sync or while checked)', async (status, asOf) => {
    headerAnswer = answer(ok([headerRow(status, { as_of: asOf })]));
    await renderToday();
    expect(callsTo('health_vitals')).toHaveLength(0);
    expect(callsTo('health_score')).toHaveLength(0);
    expectTodayAsBefore();
  });

  it.each<[string, () => void]>([
    ['health_vitals { error }', () => { vitalsAnswer = answer(serverError()); }],
    ['health_score { error }', () => { scoreAnswer = answer(serverError()); }],
    ['health_vitals rejects', () => { vitalsAnswer = reject; }],
    ['health_score rejects', () => { scoreAnswer = reject; }],
    ['no rows (not a member)', () => { vitalsAnswer = answer(ok([])); scoreAnswer = answer(ok([])); }],
    ['nothing rated', () => { vitalsAnswer = answer(ok(NOT_RATED)); scoreAnswer = answer(ok([scoreRow(null, { rated: 0 })])); }],
    ['data that is not a list', () => { vitalsAnswer = answer(ok({ rows: VITAL_ROWS })); }],
  ])('%s → the empty box, no error', async (_kind, arrange) => {
    arrange();
    await renderToday();
    expectTodayAsBefore();
  });

  it('no answer within 10 seconds → the empty box, no error', async () => {
    vitalsAnswer = never;
    await renderToday();
    await tick(TIMEOUT);
    expectTodayAsBefore();
  });

  it('sales staff get no rows → the empty box', async () => {
    headerAnswer = answer(ok([headerRow('fresh', { role: 'sales_staff' })]));
    vitalsAnswer = answer(ok([]));
    scoreAnswer = answer(ok([]));
    await renderToday();
    expectTodayAsBefore();
  });

  it('a slow health answer never holds the header back', async () => {
    vitalsAnswer = never;
    scoreAnswer = never;
    await renderToday();
    expect(screen.getByLabelText(/^Data status: Tally synced today/)).toBeOnTheScreen();
    expectTodayAsBefore();
  });
});

// ---------------------------------------------------------------- AC-3: points that do not add up

describe('AC-3: a mismatch asks once more', () => {
  it('first answer does not add up, the second does → the score, after exactly two asks', async () => {
    let n = 0;
    scoreAnswer = () => Promise.resolve(ok([scoreRow((n += 1) === 1 ? 90 : 70)]));
    await renderToday();
    await tick(0);
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(callsTo('health_score')).toHaveLength(2);
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
  });

  it('twice not adding up → the vitals without a score, and no third ask', async () => {
    scoreAnswer = answer(ok([scoreRow(90)]));
    await renderToday();
    await tick(TIMEOUT);
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(callsTo('health_score')).toHaveLength(2);
    expectSection();
    expect(screen.queryByText(/of 100/)).toBeNull();
    expect(screen.getByLabelText(/^Cash\b/)).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- AC-16: refresh with Today

describe('AC-16: the section refreshes with Today', () => {
  it('asks again at each 5-minute poll and shows the new answer', async () => {
    await renderToday();
    expect(callsTo('health_vitals')).toHaveLength(1);
    const better = VITAL_ROWS.map((r) => (r.vital === 'collections' ? { ...r, rating: 'healthy', points: 25, test: 'none' } : r));
    vitalsAnswer = answer(ok(better)); // 5 + 25 + 25 + 25 = 80
    scoreAnswer = answer(ok([scoreRow(80)]));
    await tick(POLL);
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(callsTo('health_score')).toHaveLength(2);
    expect(screen.getByText('80 of 100')).toBeOnTheScreen();
    expect(screen.getByText('Held at Fair because Cash needs action now.')).toBeOnTheScreen();
  });

  it('asks again on return to the app after more than a minute', async () => {
    await renderToday();
    await tick(1_000);
    await setAppState('background');
    await tick(60_000);
    await setAppState('active');
    await tick(0);
    expect(callsTo('health_vitals')).toHaveLength(2);
  });

  it('a failed refresh keeps the section under 10 minutes, then drops it; a good answer brings it back', async () => {
    await renderToday();
    vitalsAnswer = answer(serverError());
    await tick(POLL);
    expect(callsTo('health_vitals')).toHaveLength(2);
    expectSection();
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    await tick(POLL - 1_000); // 9 min 59 s after the last good answer was asked for
    expectSection();
    await tick(1_000);
    expectTodayAsBefore();
    expect(screen.queryByText(SCORE)).toBeNull();
    vitalsAnswer = answer(ok(VITAL_ROWS));
    await tick(POLL);
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
  });

  it('a header that turns being_checked stops asking; the section goes', async () => {
    await renderToday();
    headerAnswer = answer(ok([headerRow('being_checked')]));
    await tick(POLL);
    expect(callsTo('health_vitals')).toHaveLength(1);
    expectTodayAsBefore();
  });
});

// ---------------------------------------------------------------- review fixes (tester, 2026-12-25)

describe('AC-16 (review): kept figures go 10 minutes after the last good health answer was asked for', () => {
  it('header calls fail (no new health load): the section is there at 9 min 59 s and gone at 10 min', async () => {
    await renderToday();
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    headerAnswer = answer(serverError());
    await tick(POLL); // 5 min: the header poll fails, so Today's refresh key does not change
    expect(callsTo('today_header').length).toBeGreaterThanOrEqual(2);
    expect(callsTo('health_vitals')).toHaveLength(1);
    expectSection();
    await tick(POLL - 1_000); // 9 min 59 s after the health answer was asked for
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    await tick(1_000); // 10 min
    expect(callsTo('health_vitals')).toHaveLength(1);
    expect(screen.queryByText(SCORE)).toBeNull();
    expectTodayAsBefore();
  });

  it('back from the background after more than 10 minutes with no timer fired, header failing: no section', async () => {
    await renderToday();
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    await setAppState('background');
    headerAnswer = answer(serverError());
    // The phone slept: the clock moved 11 minutes but no timer ran.
    jest.setSystemTime(NOW.getTime() + 11 * 60_000);
    await setAppState('active');
    await tick(0);
    expect(callsTo('health_vitals')).toHaveLength(1);
    expect(screen.queryByText(SCORE)).toBeNull();
    expectTodayAsBefore();
  });

  it('back from the background before 10 minutes with no timer fired, header failing: the section stays', async () => {
    await renderToday();
    await setAppState('background');
    headerAnswer = answer(serverError());
    jest.setSystemTime(NOW.getTime() + 9 * 60_000);
    await setAppState('active');
    await tick(0);
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
  });
});

describe('AC-16 (review): fresh → being_checked → fresh for the same business never redraws the old ratings', () => {
  /** Leaves the app for just over a minute and comes back, so the header is asked again (foreground refetch). */
  async function awayAndBack() {
    await setAppState('background');
    await tick(61_000);
    await setAppState('active');
    await tick(0);
    await tick(0);
  }

  async function freshThenChecked() {
    await renderToday();
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    headerAnswer = answer(ok([headerRow('being_checked')]));
    await tick(1_000);
    await awayAndBack();
    expect(callsTo('health_vitals')).toHaveLength(1);
    expectTodayAsBefore();
    headerAnswer = answer(ok([headerRow('fresh')]));
  }

  it('while the new health load is pending, the ratings from before are not drawn', async () => {
    await freshThenChecked();
    vitalsAnswer = never;
    scoreAnswer = never;
    await awayAndBack();
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(screen.queryByText(SCORE)).toBeNull();
    expect(screen.queryByLabelText(/^Cash\b/)).toBeNull();
    expectTodayAsBefore();
  });

  it('if the new health load fails, the ratings from before are not drawn', async () => {
    await freshThenChecked();
    vitalsAnswer = answer(serverError());
    await awayAndBack();
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(screen.queryByText(SCORE)).toBeNull();
    expectTodayAsBefore();
  });

  it('a good new answer brings the section back', async () => {
    await freshThenChecked();
    await awayAndBack();
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
  });
});

describe('AC-2 (review): sales staff are never asked for health', () => {
  it("header role 'sales_staff' → neither health call, the empty box stays (even across a poll)", async () => {
    headerAnswer = answer(ok([headerRow('fresh', { role: 'sales_staff' })]));
    // Even if the server were to answer with rated rows, nothing is asked.
    await renderToday();
    expect(callsTo('health_vitals')).toHaveLength(0);
    expect(callsTo('health_score')).toHaveLength(0);
    expectTodayAsBefore();
    await tick(POLL);
    expect(callsTo('today_header').length).toBeGreaterThanOrEqual(2);
    expect(callsTo('health_vitals')).toHaveLength(0);
    expect(callsTo('health_score')).toHaveLength(0);
    expectTodayAsBefore();
  });
});

describe('another business drops the section at once', () => {
  it('the next header is another business: no figures of the first while the second is asked', async () => {
    store.get.mockResolvedValue(null);
    await renderToday();
    expect(screen.getByText(SCORE)).toBeOnTheScreen();
    headerAnswer = answer(ok([headerRow('fresh', { business_id: OTHER_ID, business_name: OTHER_NAME })]));
    checksAnswer = answer(ok([checksRow(OTHER_ID)]));
    vitalsAnswer = never;
    scoreAnswer = never;
    await tick(POLL);
    await screen.findByText(OTHER_NAME);
    expect(callsTo('health_vitals').at(-1)).toEqual(['health_vitals', { p_business_id: OTHER_ID }]);
    expect(screen.queryByText(SCORE)).toBeNull();
    expectTodayAsBefore(OTHER_NAME);
  });
});

// ---------------------------------------------------------------- AC-19: nothing logged

describe('AC-19: no figure or rating in logs', () => {
  it('a load, a mismatch and a failure log nothing', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => {}));
    try {
      let n = 0;
      scoreAnswer = () => Promise.resolve(ok([scoreRow((n += 1) === 1 ? 90 : 70)]));
      await renderToday();
      vitalsAnswer = reject;
      await tick(POLL);
      vitalsAnswer = answer(serverError());
      await tick(POLL);
      for (const s of spies) expect(s).not.toHaveBeenCalled();
    } finally {
      for (const s of spies) s.mockRestore();
    }
  });
});

// ---------------------------------------------------------------- the hook

describe('useHealth', () => {
  it('asks for nothing without a business', async () => {
    const { result } = await renderHook(() => useHealth(null, 1));
    await tick(0);
    expect(client.rpc).not.toHaveBeenCalled();
    expect(result.current.health).toBeNull();
  });

  it('loads both answers, then gives null at once for another business', async () => {
    const { result, rerender } = await renderHook(({ id, key }: { id: string | null; key: number }) => useHealth(id, key), {
      initialProps: { id: NEXA_ID, key: 1 },
    });
    await tick(0);
    await tick(0);
    expect(result.current.health?.score?.value).toBe(70);
    expect(result.current.loading).toBe(false);
    vitalsAnswer = never;
    scoreAnswer = never;
    await rerender({ id: OTHER_ID, key: 1 });
    expect(result.current.health).toBeNull();
    await tick(0);
    expect(result.current.health).toBeNull();
    expect(callsTo('health_vitals').at(-1)).toEqual(['health_vitals', { p_business_id: OTHER_ID }]);
  });

  it('loads again only when the refresh key changes', async () => {
    const { rerender } = await renderHook(({ key }: { key: number }) => useHealth(NEXA_ID, key), { initialProps: { key: 1 } });
    await tick(0);
    await rerender({ key: 1 });
    await tick(0);
    expect(callsTo('health_vitals')).toHaveLength(1);
    await rerender({ key: 2 });
    await tick(0);
    expect(callsTo('health_vitals')).toHaveLength(2);
    expect(callsTo('health_score')).toHaveLength(2);
  });

  it('keeps the last answer through a failure under 10 minutes, then null', async () => {
    const { result, rerender } = await renderHook(({ key }: { key: number }) => useHealth(NEXA_ID, key), { initialProps: { key: 1 } });
    await tick(0);
    await tick(0);
    expect(result.current.health).not.toBeNull();
    scoreAnswer = answer(serverError());
    await tick(POLL);
    await rerender({ key: 2 });
    await tick(0);
    expect(result.current.health).not.toBeNull();
    await tick(POLL - 1);
    expect(result.current.health).not.toBeNull();
    await tick(1);
    expect(result.current.health).toBeNull();
  });
});
