/**
 * 03 step 14 — Today loads `today_checks` with the header (screen and hook level).
 * UX-AC-1–4 on screen, UX-AC-5 samples, UX-AC-6 (checks missing, failing or odd → F1/F2, never
 * E6 or a blank header), UX-AC-9 (fake timers: one polite announcement per state change, none
 * when only the areas or the time change), P5 (the header waits for the checks: one update).
 *
 * Contract (plan step 14, literal):
 *   useTodayHeader()'s result gains `checks: TodayChecks | null`.
 *   loadTodayHeader, after a ready header whose status is `fresh` or `stale`, awaits
 *     withTimeout(Promise.resolve(supabase.rpc('today_checks', { p_business_id: header.businessId })))
 *   casts the data to TodayChecksRow[], takes the row whose business_id equals the header's and
 *   maps it (toTodayChecks). Any error, rejection, timeout (10 s) or missing row → checks null,
 *   and `state` never changes because of the checks. Silent refetches replace header and checks
 *   together. No checks call after any other header status. TodayScreen passes `checks` to
 *   freshnessLine.
 * The mocked client answers by function name. Copy strings are spec literals (spec §UX flows &
 * screens). RNTL's default text matcher folds U+00A0, so "8:42 AM" matches either space.
 * Fake timers only; system clock 11:30 IST 22 Dec 2026 unless a test sets another.
 */
import { act, render, renderHook, screen, within } from '@testing-library/react-native';
import { AccessibilityInfo, AppState } from 'react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { TodayScreen } from './TodayScreen';
import { useTodayHeader } from './useTodayHeader';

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
const a11y = AccessibilityInfo as unknown as {
  announceForAccessibility: jest.Mock;
  announceForAccessibilityWithOptions: jest.Mock;
};

const NOW = new Date('2026-12-22T06:00:00Z'); // 11:30 IST 22 Dec 2026
const AS_OF = '2026-12-22T03:12:00Z'; // 08:42 IST 22 Dec 2026
const AS_OF_LATER = '2026-12-22T03:47:00Z'; // 09:17 IST 22 Dec 2026
const POLL = 300_000;
const TIMEOUT = 10_000;

const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const NEXA_ID = '10000000-0000-4000-a000-000000000001';
const OTHER_ID = '10000000-0000-4000-a000-000000000002';
const NAME = 'Nexa Electronics (sample)';

const WHEN = 'Tally synced today, 8:42 AM';
const S6 = 'Not yet synced with Tally';
const F1 = WHEN;
const F1_NAME = `Data status: ${WHEN}`;
const F1_PLUS = `${WHEN} · Figures match Tally`;
const F1_PLUS_NAME = `Data status: ${WHEN}. Figures match Tally.`;
const F2 = `${WHEN} · Update delayed on our side`;
const F3 = 'Tally data being checked';
const F5_STOCK = `${WHEN} · Stock figures being checked`;
const F5_STOCK_NAME = `Data status: ${WHEN}. Stock figures being checked.`;
const F5_TWO = `${WHEN} · Bill and stock figures being checked`;
const F5_SOME = `${WHEN} · Some figures being checked`;
const F6 = `${WHEN} · Figures being checked`;
const F6_NAME = `Data status: ${WHEN}. Figures being checked.`;
const E6 = "We couldn't load your business. Try again.";
const LOADING = 'Loading your business';
const S7_TITLE = 'Your advice will appear here';

// ---------------------------------------------------------------- mocked client

type Answer = () => Promise<unknown>;

const ok = (data: unknown) => ({ data, error: null, status: 200, statusText: 'OK', count: null });
const serverError = () => ({
  data: null,
  error: { message: 'internal error', details: '', hint: '', code: 'XX000' },
  status: 500,
  statusText: 'Internal Server Error',
  count: null,
});
/** PostgREST's answer when the function does not exist (an old server without M10). */
const missingFunction = () => ({
  data: null,
  error: {
    message: 'Could not find the function metrics.today_checks(p_business_id) in the schema cache',
    details: 'Searched for the function metrics.today_checks with parameter p_business_id',
    hint: null,
    code: 'PGRST202',
  },
  status: 404,
  statusText: 'Not Found',
  count: null,
});

const headerRow = (freshness_status = 'fresh', as_of: string | null = AS_OF, over = {}) => ({
  business_id: NEXA_ID,
  business_name: NAME,
  sector: 'electronics',
  role: 'owner',
  as_of,
  freshness_status,
  ...over,
});

const checksRow = (
  checks_status: string,
  over: Partial<{
    business_id: string;
    reason: string | null;
    areas_checking: string[] | null;
    as_of: string | null;
  }> = {},
) => ({
  business_id: NEXA_ID,
  checks_status,
  reason: checks_status === 'passed' ? null : 'not_built',
  areas_checking: checks_status === 'partial' ? ['stock'] : [],
  as_of: AS_OF,
  ...over,
});

const answer = (v: unknown): Answer => () => Promise.resolve(v);
const never: Answer = () => new Promise(() => {});

/** What each function answers next; tests change these between polls. */
let headerAnswer: Answer;
let checksAnswer: Answer;

function installRpc() {
  client.rpc.mockImplementation((fn: string) => {
    if (fn === 'today_header') return headerAnswer();
    if (fn === 'today_checks') return checksAnswer();
    return Promise.resolve(missingFunction());
  });
}

const callsTo = (fn: string) => client.rpc.mock.calls.filter((c) => c[0] === fn);

/** Every announcement made so far, whichever native API was used. */
function announcements(): string[] {
  return [
    ...a11y.announceForAccessibility.mock.calls.map((c) => String(c[0])),
    ...a11y.announceForAccessibilityWithOptions.mock.calls.map((c) => String(c[0])),
  ];
}

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

/** Renders Today and lets the first load settle (both answers immediate). */
async function renderToday() {
  await render(<TodayScreen />);
  await tick(0);
  await tick(0);
  await tick(0);
  await screen.findByText(NAME);
}

function expectIcon(name: string, glyph: string) {
  const line = screen.getByLabelText(name);
  expect(within(line).getByText(glyph, { includeHiddenElements: true })).toBeTruthy();
}

function expectNoErrorScreen() {
  expect(screen.queryByText(E6)).not.toBeOnTheScreen();
  expect(screen.queryByRole('button', { name: 'Try again' })).not.toBeOnTheScreen();
  expect(screen.getByText(NAME)).toBeOnTheScreen();
  expect(screen.getByText('Electronics')).toBeOnTheScreen();
  expect(within(screen.getByTestId('today-body')).getByText(S7_TITLE)).toBeOnTheScreen();
}

/** Cold-start warm-up, as in TodayScreen.test.tsx (loads RN's lazy modules outside any test). */
beforeAll(async () => {
  jest.useFakeTimers({ now: NOW });
  client.rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } },
    notice: null,
    signOut: jest.fn(),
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
  a11y.announceForAccessibility.mockClear();
  a11y.announceForAccessibilityWithOptions.mockClear();
  headerAnswer = answer(ok([headerRow()]));
  checksAnswer = answer(ok([checksRow('passed')]));
  installRpc();
  store.get.mockResolvedValue(NEXA_ID);
  store.set.mockResolvedValue(undefined);
  store.clear.mockResolvedValue(undefined);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } },
    notice: null,
    signOut: jest.fn(),
  });
  appState.currentState = 'active';
  appState.addEventListener.mockImplementation(() => ({ remove: jest.fn() }));
});

afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

// ---------------------------------------------------------------- the call

describe('today_checks is called after a fresh or stale header, with the header business', () => {
  it.each(['fresh', 'stale'])('%s header → one today_checks call with p_business_id, after today_header', async (status) => {
    headerAnswer = answer(ok([headerRow(status)]));
    await renderToday();
    expect(callsTo('today_header')).toHaveLength(1);
    expect(callsTo('today_checks')).toEqual([['today_checks', { p_business_id: NEXA_ID }]]);
    expect(client.rpc.mock.calls[0][0]).toBe('today_header');
    expect(client.rpc.mock.calls.map((c) => c[0])).toEqual(['today_header', 'today_checks', 'health_vitals', 'health_score', 'actions']);
    expect(client.from).not.toHaveBeenCalled();
    expect(client.schema).not.toHaveBeenCalled();
  });

  it('the business of the first header row is used when the user has several', async () => {
    store.get.mockResolvedValue(null);
    headerAnswer = answer(
      ok([headerRow('fresh', AS_OF, { business_id: OTHER_ID, business_name: 'Other Traders (test)' }), headerRow()]),
    );
    checksAnswer = answer(ok([checksRow('passed', { business_id: OTHER_ID })]));
    await render(<TodayScreen />);
    await tick(0);
    await tick(0);
    await tick(0);
    await screen.findByText('Other Traders (test)');
    expect(callsTo('today_checks')).toEqual([['today_checks', { p_business_id: OTHER_ID }]]);
    expect(screen.getByText(F1_PLUS)).toBeOnTheScreen();
  });

  it.each([
    ['not_synced', null, S6],
    ['being_checked', AS_OF, F3],
    ['paused (unknown)', AS_OF, F3],
  ])('%s header → no today_checks call; the 02 line shows', async (status, asOf, text) => {
    headerAnswer = answer(ok([headerRow(status.split(' ')[0], asOf)]));
    await renderToday();
    expect(callsTo('today_header')).toHaveLength(1);
    expect(callsTo('today_checks')).toHaveLength(0);
    expect(screen.getByText(text)).toBeOnTheScreen();
  });

  it.each([
    ['{ error }', () => Promise.resolve(serverError())],
    ['rejection', () => Promise.reject(new TypeError('Network request failed'))],
    ['0 rows', () => Promise.resolve(ok([]))],
  ])('header %s → no today_checks call', async (_kind, fail) => {
    headerAnswer = fail;
    await render(<TodayScreen />);
    await tick(0);
    await tick(0);
    await tick(0);
    expect(callsTo('today_checks')).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- UX-AC-1–5 on screen

describe('UX-AC-1–3 the line uses the checks', () => {
  it('UX-AC-1 fresh + passed → ✓ "… · Figures match Tally"', async () => {
    await renderToday();
    expect(screen.getByText(F1_PLUS)).toBeOnTheScreen();
    expectIcon(F1_PLUS_NAME, '✓');
  });

  it('UX-AC-2 fresh + partial [stock] → ◐ "… · Stock figures being checked", named per UX-AC-8', async () => {
    checksAnswer = answer(ok([checksRow('partial', { areas_checking: ['stock'] })]));
    await renderToday();
    expect(screen.getByText(F5_STOCK)).toBeOnTheScreen();
    expectIcon(F5_STOCK_NAME, '\u25D0');
  });

  it('UX-AC-2 fresh + partial [bills, stock] → "… · Bill and stock figures being checked"', async () => {
    checksAnswer = answer(ok([checksRow('partial', { areas_checking: ['bills', 'stock'] })]));
    await renderToday();
    expect(screen.getByText(F5_TWO)).toBeOnTheScreen();
  });

  it.each([
    ['3 areas', ['sales', 'bills', 'stock']],
    ['an unknown key', ['stock', 'warehouse']],
    ['areas_checking null (A1-8)', null],
  ])('UX-AC-2 fresh + partial with %s → "… · Some figures being checked"', async (_k, areas) => {
    checksAnswer = answer(ok([checksRow('partial', { areas_checking: areas })]));
    await renderToday();
    expect(screen.getByText(F5_SOME)).toBeOnTheScreen();
  });

  it('UX-AC-3 fresh + being_checked → ◷ "… · Figures being checked"', async () => {
    checksAnswer = answer(ok([checksRow('being_checked', { reason: 'check_failed' })]));
    await renderToday();
    expect(screen.getByText(F6)).toBeOnTheScreen();
    expectIcon(F6_NAME, '◷');
  });

  it('UX-AC-3 fresh + none with reason not_yet_mapped → F6', async () => {
    checksAnswer = answer(ok([checksRow('none', { reason: 'not_yet_mapped' })]));
    await renderToday();
    expect(screen.getByText(F6)).toBeOnTheScreen();
  });

  it('UX-AC-4 too_old → ◷ "Tally synced Sun 20 Dec, 9:00 PM · Waiting for Tally to sync again", no "being checked"', async () => {
    jest.setSystemTime(new Date('2026-12-22T16:00:00Z'));
    headerAnswer = answer(ok([headerRow('fresh', '2026-12-20T15:30:00Z')]));
    checksAnswer = answer(
      ok([checksRow('being_checked', { reason: 'too_old', as_of: '2026-12-20T15:30:00Z' })]),
    );
    await renderToday();
    const text = 'Tally synced Sun 20 Dec, 9:00 PM · Waiting for Tally to sync again';
    const name = 'Data status: Tally synced Sunday 20 December, 9:00 PM. Waiting for Tally to sync again.';
    expect(screen.getByText(text)).toBeOnTheScreen();
    expectIcon(name, '◷');
    expect(screen.queryByText(/being checked/i)).not.toBeOnTheScreen();
  });
});

describe('UX-AC-5 precedence on screen (samples; the full table is labelsChecks.test.ts)', () => {
  it('stale + partial → F2 (one suffix only)', async () => {
    headerAnswer = answer(ok([headerRow('stale')]));
    checksAnswer = answer(ok([checksRow('partial')]));
    await renderToday();
    expect(screen.getByText(F2)).toBeOnTheScreen();
    expect(screen.queryByText(/Stock figures/)).not.toBeOnTheScreen();
  });

  it('stale + being_checked checks → F6', async () => {
    headerAnswer = answer(ok([headerRow('stale')]));
    checksAnswer = answer(ok([checksRow('being_checked')]));
    await renderToday();
    expect(screen.getByText(F6)).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- P5: one update

describe('P5 / A1-6 the first load waits for the checks (never F1 then F5)', () => {
  it('while today_checks is pending the screen stays on loading; then F5 shows at once, with no announcement', async () => {
    let release!: (v: unknown) => void;
    const pending = new Promise((r) => {
      release = r;
    });
    checksAnswer = () => pending;
    await render(<TodayScreen />);
    await tick(0);
    await tick(0);
    await tick(0);
    expect(callsTo('today_checks')).toHaveLength(1);
    expect(screen.getByText(LOADING)).toBeOnTheScreen();
    expect(screen.queryByText(NAME)).not.toBeOnTheScreen();
    expect(screen.queryByLabelText(/^Data status: /)).not.toBeOnTheScreen();

    await tick(TIMEOUT - 1_000);
    expect(screen.queryByLabelText(/^Data status: /)).not.toBeOnTheScreen();

    await act(async () => {
      release(ok([checksRow('partial')]));
    });
    await tick(0);
    await tick(0);
    expect(screen.getByText(NAME)).toBeOnTheScreen();
    expect(screen.getByText(F5_STOCK)).toBeOnTheScreen();
    expect(screen.queryByText(F1)).not.toBeOnTheScreen();
    expect(announcements()).toEqual([]);
  });
});

// ---------------------------------------------------------------- UX-AC-6

describe('UX-AC-6 checks missing, failing or odd → F1 (F2 when stale), never E6 or a blank header', () => {
  const FAILS: [string, Answer][] = [
    ['rejection', () => Promise.reject(new TypeError('Network request failed'))],
    ['{ error } 5xx', answer(serverError())],
    ['PGRST202 (old server without the function)', answer(missingFunction())],
    ['0 rows', answer(ok([]))],
    ['data null', answer(ok(null))],
    ['data not an array', answer(ok({ checks_status: 'passed' }))],
    ['only a row of another business', answer(ok([checksRow('passed', { business_id: OTHER_ID })]))],
    ['unknown checks_status', answer(ok([checksRow('paused', { reason: null })]))],
    ['unknown reason with status none', answer(ok([checksRow('none', { reason: 'mystery' })]))],
  ];

  it.each(FAILS)('fresh + %s → F1 "Tally synced today, 8:42 AM"', async (_kind, fail) => {
    checksAnswer = fail;
    await renderToday();
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expectIcon(F1_NAME, '✓');
    expectNoErrorScreen();
  });

  it.each(FAILS)('stale + %s → F2', async (_kind, fail) => {
    headerAnswer = answer(ok([headerRow('stale')]));
    checksAnswer = fail;
    await renderToday();
    expect(screen.getByText(F2)).toBeOnTheScreen();
    expectNoErrorScreen();
  });

  it('no answer: F1 at the 10 s timeout, not before; never E6', async () => {
    checksAnswer = never;
    await render(<TodayScreen />);
    await tick(0);
    await tick(0);
    await tick(TIMEOUT - 1);
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
    expect(screen.queryByLabelText(/^Data status: /)).not.toBeOnTheScreen();
    await tick(1);
    await tick(0);
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expectNoErrorScreen();
  });

  it('the matching row is taken when rows of other businesses come first', async () => {
    checksAnswer = answer(
      ok([checksRow('being_checked', { business_id: OTHER_ID }), checksRow('partial', { areas_checking: ['stock'] })]),
    );
    await renderToday();
    expect(screen.getByText(F5_STOCK)).toBeOnTheScreen();
  });

  it('a failing checks call does not count as a failed load (no F4 later while headers succeed)', async () => {
    checksAnswer = () => Promise.reject(new TypeError('Network request failed'));
    await renderToday();
    await tick(2 * POLL);
    expect(callsTo('today_header')).toHaveLength(3);
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expect(screen.queryByText(/Couldn't refresh/)).not.toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- polls and UX-AC-9

describe('each silent poll fetches the checks after a fresh or stale header', () => {
  it('poll at 5 min and 10 min: one today_checks per today_header', async () => {
    await renderToday();
    await tick(POLL);
    expect(callsTo('today_header')).toHaveLength(2);
    expect(callsTo('today_checks')).toHaveLength(2);
    await tick(POLL);
    expect(callsTo('today_header')).toHaveLength(3);
    expect(callsTo('today_checks')).toHaveLength(3);
    for (const c of callsTo('today_checks')) expect(c[1]).toEqual({ p_business_id: NEXA_ID });
  });

  it('a poll whose header is not_synced or being_checked makes no checks call', async () => {
    await renderToday();
    headerAnswer = answer(ok([headerRow('being_checked')]));
    await tick(POLL);
    expect(callsTo('today_header')).toHaveLength(2);
    expect(callsTo('today_checks')).toHaveLength(1);
    expect(screen.getByText(F3)).toBeOnTheScreen();
    headerAnswer = answer(ok([headerRow('not_synced', null)]));
    await tick(POLL);
    expect(callsTo('today_header')).toHaveLength(3);
    expect(callsTo('today_checks')).toHaveLength(1);
    expect(screen.getByText(S6)).toBeOnTheScreen();
  });

  it('a poll replaces header and checks together: passed → partial', async () => {
    await renderToday();
    expect(screen.getByText(F1_PLUS)).toBeOnTheScreen();
    checksAnswer = answer(ok([checksRow('partial')]));
    await tick(POLL);
    expect(screen.getByText(F5_STOCK)).toBeOnTheScreen();
    expect(screen.queryByText(F1_PLUS)).not.toBeOnTheScreen();
  });

  it('a poll whose checks fail drops the old checks (F5 → F1), keeps the header, no E6', async () => {
    checksAnswer = answer(ok([checksRow('partial')]));
    await renderToday();
    expect(screen.getByText(F5_STOCK)).toBeOnTheScreen();
    checksAnswer = () => Promise.reject(new TypeError('Network request failed'));
    await tick(POLL);
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expect(screen.queryByText(F5_STOCK)).not.toBeOnTheScreen();
    expectNoErrorScreen();
  });

  it('a poll whose header fails keeps the last header and checks (F5 at 5 min)', async () => {
    checksAnswer = answer(ok([checksRow('partial')]));
    await renderToday();
    headerAnswer = () => Promise.reject(new TypeError('Network request failed'));
    await tick(POLL);
    expect(callsTo('today_checks')).toHaveLength(1);
    expect(screen.getByText(F5_STOCK)).toBeOnTheScreen();
    expectNoErrorScreen();
  });
});

describe('UX-AC-9 one polite announcement per state change; none for areas or time only', () => {
  it('passed → partial announces the F5 name once; the same answer again announces nothing', async () => {
    await renderToday();
    expect(announcements()).toEqual([]);
    checksAnswer = answer(ok([checksRow('partial')]));
    await tick(POLL);
    expect(announcements()).toEqual([F5_STOCK_NAME]);
    await tick(POLL);
    expect(announcements()).toEqual([F5_STOCK_NAME]);
  });

  it('partial [stock] → partial [bills, stock] → partial 3 areas: text changes, nothing announced', async () => {
    checksAnswer = answer(ok([checksRow('partial', { areas_checking: ['stock'] })]));
    await renderToday();
    checksAnswer = answer(ok([checksRow('partial', { areas_checking: ['bills', 'stock'] })]));
    await tick(POLL);
    expect(screen.getByText(F5_TWO)).toBeOnTheScreen();
    checksAnswer = answer(ok([checksRow('partial', { areas_checking: ['sales', 'bills', 'stock'] })]));
    await tick(POLL);
    expect(screen.getByText(F5_SOME)).toBeOnTheScreen();
    expect(announcements()).toEqual([]);
  });

  it('a time-only change (new as_of in header and checks, still partial) announces nothing', async () => {
    checksAnswer = answer(ok([checksRow('partial')]));
    await renderToday();
    headerAnswer = answer(ok([headerRow('fresh', AS_OF_LATER)]));
    checksAnswer = answer(ok([checksRow('partial', { as_of: AS_OF_LATER })]));
    await tick(POLL);
    expect(screen.getByText('Tally synced today, 9:17 AM · Stock figures being checked')).toBeOnTheScreen();
    expect(announcements()).toEqual([]);
  });

  it('partial → being_checked → passed: one announcement per change, in order', async () => {
    checksAnswer = answer(ok([checksRow('partial')]));
    await renderToday();
    checksAnswer = answer(ok([checksRow('being_checked')]));
    await tick(POLL);
    checksAnswer = answer(ok([checksRow('passed')]));
    await tick(POLL);
    expect(announcements()).toEqual([F6_NAME, F1_PLUS_NAME]);
  });

  it('passed (✓ synced) → checks fail (✓ synced, F1): same state, nothing announced', async () => {
    await renderToday();
    checksAnswer = answer(serverError());
    await tick(POLL);
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expect(announcements()).toEqual([]);
  });
});

// ---------------------------------------------------------------- hook

describe('useTodayHeader() exposes checks', () => {
  async function renderUse() {
    const hook = await renderHook(() => useTodayHeader());
    await tick(0);
    await tick(0);
    await tick(0);
    return hook;
  }

  it('fresh + a row → checks mapped (toTodayChecks), state ready', async () => {
    checksAnswer = answer(
      ok([checksRow('partial', { reason: 'not_built', areas_checking: ['bills', 'stock'], as_of: AS_OF })]),
    );
    const { result } = await renderUse();
    expect(result.current.state).toBe('ready');
    expect(result.current.checks).toEqual({
      businessId: NEXA_ID,
      checksStatus: 'partial',
      reason: 'not_built',
      areasChecking: ['bills', 'stock'],
      asOf: AS_OF,
    });
  });

  it.each([
    ['rejection', () => Promise.reject(new TypeError('Network request failed'))],
    ['{ error }', answer(serverError())],
    ['PGRST202', answer(missingFunction())],
    ['0 rows', answer(ok([]))],
    ['another business only', answer(ok([checksRow('passed', { business_id: OTHER_ID })]))],
  ])('checks %s → checks null, state ready, header kept', async (_kind, fail) => {
    checksAnswer = fail;
    const { result } = await renderUse();
    expect(result.current.state).toBe('ready');
    expect(result.current.header?.businessId).toBe(NEXA_ID);
    expect(result.current.checks).toBeNull();
  });

  it('timeout → checks null at 10 s, state ready', async () => {
    checksAnswer = never;
    const { result } = await renderUse();
    expect(result.current.state).toBe('loading');
    await tick(TIMEOUT);
    await tick(0);
    expect(result.current.state).toBe('ready');
    expect(result.current.checks).toBeNull();
  });

  it('not_synced → checks null and no call', async () => {
    headerAnswer = answer(ok([headerRow('not_synced', null)]));
    const { result } = await renderUse();
    expect(result.current.state).toBe('ready');
    expect(result.current.checks).toBeNull();
    expect(callsTo('today_checks')).toHaveLength(0);
  });

  it('a silent poll replaces checks with the new answer', async () => {
    const { result } = await renderUse();
    expect(result.current.checks?.checksStatus).toBe('passed');
    checksAnswer = answer(ok([checksRow('partial')]));
    await tick(POLL);
    expect(result.current.checks?.checksStatus).toBe('partial');
    expect(result.current.checks?.areasChecking).toEqual(['stock']);
  });
});
