/**
 * 02 step 4 — silent refresh of the Today header (spec "Refresh behaviour"). UX-AC-8, UX-AC-9.
 *
 * Contract (plan step 4, literal):
 *   useTodayHeader() also returns `lastSuccessAt: number | null` and `couldntRefresh: boolean`.
 *   - `setInterval` 300 000 ms while mounted and the app is active → silent `rpc('today_header')`.
 *   - AppState 'change' to 'active' → refetch once if now − lastSuccessAt > 60 000.
 *   - A silent refetch shows no loading text, never moves focus, never drops to E6.
 *   - A failed silent refetch (rejection, { error }, 10 s timeout) keeps the header and sets
 *     `couldntRefresh` once now − lastSuccessAt ≥ 600 000 → F4 "Tally synced {when} · Couldn't
 *     refresh" (◷); the next success clears it (F1 again).
 *   - A refetch with 0 rows or without the stored business → E7, as in 01a.
 *   - First load and "Try again" unchanged (TodayScreen.test.tsx, unchanged, covers them).
 * AppState is react-native's Jest mock (`addEventListener` jest.fn, `currentState` set here to
 * 'active'); the 'change' handler the hook registers is captured and called by the tests.
 * Fake timers only (system clock starts at 11:30 IST 22 Dec 2026); no real waits.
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

const client = supabase as unknown as { rpc: jest.Mock };
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock; clear: jest.Mock };
const mockUseSession = useSession as jest.Mock;
const appState = AppState as unknown as { addEventListener: jest.Mock; currentState: unknown };
const a11y = AccessibilityInfo as unknown as {
  sendAccessibilityEvent: jest.Mock;
  setAccessibilityFocus: jest.Mock;
};

const NOW = new Date('2026-12-22T06:00:00Z'); // 11:30 IST 22 Dec 2026
const AS_OF = '2026-12-22T03:12:00Z'; // 08:42 IST 22 Dec 2026
const POLL = 300_000;

const NAME = 'Nexa Electronics (sample)';
const OTHER_NAME = 'Other Traders (test)';
const F1 = 'Tally synced today, 8:42 AM';
const F2 = 'Tally synced today, 8:42 AM · Update delayed on our side';
const F3 = 'Tally data being checked';
const F4 = "Tally synced today, 8:42 AM · Couldn't refresh";
const F4_NAME = "Data status: Tally synced today, 8:42 AM. Couldn't refresh.";
const S6 = 'Not yet synced with Tally';
const S7_TITLE = 'Your advice will appear here';
const E6 = "We couldn't load your business. Try again.";
const E7 =
  "You don't have access to this business any more. Sign out and sign in with another email.";
const LOADING = 'Loading your business';

const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const NEXA_ID = '10000000-0000-4000-a000-000000000001';
const OTHER_ID = '10000000-0000-4000-a000-000000000002';

const row = (freshness_status = 'fresh', as_of: string | null = AS_OF, over = {}) => ({
  business_id: NEXA_ID,
  business_name: NAME,
  sector: 'electronics',
  role: 'owner',
  as_of,
  freshness_status,
  ...over,
});
const ok = (data: unknown[]) => ({ data, error: null, status: 200, statusText: 'OK', count: null });
const serverError = () => ({
  data: null,
  error: { message: 'internal error', details: '', hint: '', code: 'XX000' },
  status: 500,
  statusText: 'Internal Server Error',
  count: null,
});

/** Failure kinds of a silent refetch (spec: offline, timeout, 5xx). */
const FAILURES: [string, () => unknown][] = [
  ['network rejection', () => Promise.reject(new TypeError('Network request failed'))],
  ['5xx returned as { error }', () => Promise.resolve(serverError())],
  ['no answer (10 s timeout)', () => new Promise(() => {})],
];

let appStateHandlers: ((s: string) => void)[] = [];

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

async function setAppState(next: 'active' | 'background' | 'inactive') {
  appState.currentState = next;
  await act(async () => {
    for (const h of appStateHandlers) h(next);
  });
  await tick(0);
}

/** Renders Today and lets the first load (row `first`) settle at t = 0. */
async function renderToday(first = row()) {
  client.rpc.mockResolvedValueOnce(ok([first]));
  await render(<TodayScreen />);
  await tick(0);
  await tick(0);
  await screen.findByText(first.business_name);
}

// 03 D3(a): from 03 a fresh/stale load also calls today_checks (TodayChecks.test.tsx), so the
// poll counts here are today_header calls only.
const headerCalls = () => client.rpc.mock.calls.filter((c) => c[0] === 'today_header');
const calls = () => headerCalls().length;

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
  // Default for any call a test does not arrange: the same good row.
  client.rpc.mockImplementation(() => Promise.resolve(ok([row()])));
  // The real store keeps what was set; the first load stores Nexa, so model that here.
  store.get.mockResolvedValue(NEXA_ID);
  store.set.mockResolvedValue(undefined);
  store.clear.mockResolvedValue(undefined);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } },
    notice: null,
    signOut: jest.fn(),
  });
  appStateHandlers = [];
  appState.currentState = 'active';
  appState.addEventListener.mockImplementation((type: string, handler: (s: string) => void) => {
    if (type === 'change') appStateHandlers.push(handler);
    return {
      remove: jest.fn(() => {
        appStateHandlers = appStateHandlers.filter((h) => h !== handler);
      }),
    };
  });
});

afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

describe('UX-AC-9 silent poll every 5 min while open and active', () => {
  it('calls today_header again at 300 000 ms (not before), and again at 600 000 ms', async () => {
    await renderToday();
    expect(calls()).toBe(1);
    await tick(POLL - 1);
    expect(calls()).toBe(1);
    await tick(1);
    expect(calls()).toBe(2);
    expect(headerCalls().at(-1)).toEqual(['today_header']); // 03 D3(a): the last today_header call, no args
    await tick(POLL);
    expect(calls()).toBe(3);
  });

  it('shows no loading text, keeps the header and body, and moves no focus while it runs', async () => {
    await renderToday();
    const focusEvents = a11y.sendAccessibilityEvent.mock.calls.length;
    client.rpc.mockImplementationOnce(() => new Promise(() => {})); // poll still in flight
    await tick(POLL);
    expect(calls()).toBe(2);
    expect(screen.queryByText(LOADING)).not.toBeOnTheScreen();
    expect(screen.queryByLabelText(LOADING)).not.toBeOnTheScreen();
    expect(screen.getByText(NAME)).toBeOnTheScreen();
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expect(within(screen.getByTestId('today-body')).getByText(S7_TITLE)).toBeOnTheScreen();
    expect(a11y.sendAccessibilityEvent.mock.calls.length).toBe(focusEvents);
    expect(a11y.setAccessibilityFocus).not.toHaveBeenCalled();
  });

  it('a poll that returns a new status updates the line (fresh → stale)', async () => {
    await renderToday();
    client.rpc.mockImplementationOnce(() => Promise.resolve(ok([row('stale')])));
    await tick(POLL);
    expect(screen.getByText(F2)).toBeOnTheScreen();
    expect(screen.queryByText(F1)).not.toBeOnTheScreen();
  });

  it('stops polling after unmount', async () => {
    await renderToday();
    await act(async () => {
      screen.unmount();
    });
    await tick(3 * POLL);
    expect(calls()).toBe(1);
  });

  it('does not poll while the app is in the background', async () => {
    await renderToday();
    await setAppState('background');
    await tick(2 * POLL);
    expect(calls()).toBe(1);
  });
});

describe('UX-AC-9 return to the foreground', () => {
  it('after > 1 min since the last load → exactly one call', async () => {
    await renderToday();
    await tick(1_000);
    await setAppState('background');
    await tick(60_000);
    await setAppState('active');
    expect(calls()).toBe(2);
    await tick(0);
    expect(calls()).toBe(2);
  });

  it('after ≤ 1 min since the last load → no call', async () => {
    await renderToday();
    await setAppState('background');
    await tick(60_000);
    await setAppState('active');
    expect(calls()).toBe(1);
  });

  it('after 10 min in the background → exactly one call on return, none while away', async () => {
    await renderToday();
    await setAppState('background');
    await tick(2 * POLL);
    expect(calls()).toBe(1);
    await setAppState('active');
    expect(calls()).toBe(2);
  });
});

describe('UX-AC-8 failed silent refetch keeps the screen; F4 from 10 min', () => {
  it.each(FAILURES)('%s: F1 kept at 5 min, F4 at 10 min, never E6', async (_kind, fail) => {
    await renderToday();
    client.rpc.mockImplementation(fail);

    await tick(POLL + 10_000); // first failed poll settled (timeout case included)
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expect(screen.queryByText(F4)).not.toBeOnTheScreen();
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();

    await tick(POLL); // t = 610 000: second failed poll settled, last success 10 min ago
    expect(screen.getByText(F4)).toBeOnTheScreen();
    expect(screen.getByLabelText(F4_NAME)).toBeOnTheScreen();
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Try again' })).not.toBeOnTheScreen();
    expect(screen.getByText(NAME)).toBeOnTheScreen();
    expect(screen.getByText('Electronics')).toBeOnTheScreen();
    expect(within(screen.getByTestId('today-body')).getByText(S7_TITLE)).toBeOnTheScreen();
    expect(screen.queryByText(LOADING)).not.toBeOnTheScreen();
  });

  it('F4 carries the ◷ icon', async () => {
    await renderToday();
    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(2 * POLL + 10_000);
    const line = screen.getByLabelText(F4_NAME);
    expect(within(line).getByText('◷', { includeHiddenElements: true })).toBeTruthy();
  });

  it('the next successful refetch clears F4 (F1 back)', async () => {
    await renderToday();
    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(2 * POLL + 10_000);
    expect(screen.getByText(F4)).toBeOnTheScreen();

    client.rpc.mockImplementation(() => Promise.resolve(ok([row()])));
    await tick(POLL);
    expect(screen.getByText(F1)).toBeOnTheScreen();
    expect(screen.queryByText(F4)).not.toBeOnTheScreen();
  });

  it('stale + failures → F4 too', async () => {
    await renderToday(row('stale'));
    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(2 * POLL + 10_000);
    expect(screen.getByText(F4)).toBeOnTheScreen();
  });

  it('not_synced + failures → S6 unchanged (O4), no E6', async () => {
    await renderToday(row('not_synced', null));
    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(2 * POLL + 10_000);
    expect(calls()).toBe(3);
    expect(screen.getByText(S6)).toBeOnTheScreen();
    expect(screen.queryByText(/Couldn't refresh/)).not.toBeOnTheScreen();
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
  });

  it('being_checked + failures → F3 unchanged (O4), no E6', async () => {
    await renderToday(row('being_checked'));
    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(2 * POLL + 10_000);
    expect(calls()).toBe(3);
    expect(screen.getByText(F3)).toBeOnTheScreen();
    expect(screen.queryByText(/Couldn't refresh/)).not.toBeOnTheScreen();
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
  });
});

describe('refetch with 0 rows or without the business → E7 (as 01a)', () => {
  it('0 rows', async () => {
    await renderToday();
    client.rpc.mockImplementation(() => Promise.resolve(ok([])));
    await tick(POLL);
    expect(screen.getByText(E7)).toBeOnTheScreen();
    expect(screen.queryByText(NAME)).not.toBeOnTheScreen();
  });

  it('rows without the stored business', async () => {
    await renderToday();
    client.rpc.mockImplementation(() =>
      Promise.resolve(ok([row('fresh', AS_OF, { business_id: OTHER_ID, business_name: OTHER_NAME })])),
    );
    await tick(POLL);
    expect(screen.getByText(E7)).toBeOnTheScreen();
    expect(screen.queryByText(NAME)).not.toBeOnTheScreen();
    expect(screen.queryByText(OTHER_NAME)).not.toBeOnTheScreen();
  });
});

describe('useTodayHeader() exposes lastSuccessAt and couldntRefresh', () => {
  it('lastSuccessAt = time of the last good load; couldntRefresh flips at ≥ 10 min and clears', async () => {
    client.rpc.mockResolvedValueOnce(ok([row()]));
    const { result } = await renderHook(() => useTodayHeader());
    await tick(0);
    await tick(0);
    expect(result.current.state).toBe('ready');
    expect(result.current.lastSuccessAt).toBe(NOW.getTime());
    expect(result.current.couldntRefresh).toBe(false);

    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(POLL);
    expect(result.current.couldntRefresh).toBe(false);
    expect(result.current.lastSuccessAt).toBe(NOW.getTime());
    await tick(POLL);
    expect(result.current.couldntRefresh).toBe(true);
    expect(result.current.state).toBe('ready');
    expect(result.current.lastSuccessAt).toBe(NOW.getTime());

    client.rpc.mockImplementation(() => Promise.resolve(ok([row()])));
    await tick(POLL);
    expect(result.current.couldntRefresh).toBe(false);
    expect(result.current.lastSuccessAt).toBe(NOW.getTime() + 3 * POLL);
  });
});

/*
 * Review findings on useTodayHeader (02, UX-AC-8/9/10), added by the tester 2026-12-22.
 * Additive only; the cases above are unchanged.
 */

/** A pending rpc answer the test settles by hand (resolve before the 10 s timeout). */
function deferred<T>() {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => {
    resolve = r;
  });
  return { promise, resolve };
}

describe('UX-AC-8 review: F4 after exactly two missed polls, whatever the last answer took', () => {
  it('last good poll answered in 400 ms, the next two fail at once → F4 at the second miss (10 min), not the third', async () => {
    await renderToday();
    // Poll 1 (t = 300 000) succeeds but its answer arrives 400 ms later.
    client.rpc.mockImplementationOnce(
      () => new Promise((r) => setTimeout(() => r(ok([row()])), 400)),
    );
    await tick(POLL + 400);
    expect(calls()).toBe(2);
    expect(screen.getByText(F1)).toBeOnTheScreen();

    client.rpc.mockImplementation(FAILURES[0][1]); // rejects immediately
    await tick(POLL - 400); // t = 600 000: first missed poll
    expect(calls()).toBe(3);
    expect(screen.queryByText(F4)).not.toBeOnTheScreen();

    await tick(POLL); // t = 900 000: second missed poll
    expect(calls()).toBe(4);
    expect(screen.getByText(F4)).toBeOnTheScreen();
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
  });

  it('hook: couldntRefresh is true after the second miss when the last success answered in 400 ms', async () => {
    client.rpc.mockResolvedValueOnce(ok([row()]));
    const { result } = await renderHook(() => useTodayHeader());
    await tick(0);
    await tick(0);
    expect(result.current.state).toBe('ready');

    client.rpc.mockImplementationOnce(
      () => new Promise((r) => setTimeout(() => r(ok([row()])), 400)),
    );
    await tick(POLL + 400);
    client.rpc.mockImplementation(FAILURES[0][1]);
    await tick(POLL - 400);
    expect(result.current.couldntRefresh).toBe(false);
    await tick(POLL);
    expect(calls()).toBe(4);
    expect(result.current.couldntRefresh).toBe(true);
  });
});

describe('UX-AC-10 review: offline across IST midnight, every settled refetch re-renders the line', () => {
  const AS_OF_9PM = '2026-12-22T15:30:00Z'; // 21:00 IST 22 Dec
  const TODAY_9PM = 'Tally synced today, 9:00 PM';
  const YESTERDAY_9PM = 'Tally synced yesterday, 9:00 PM';
  const F4_TODAY_9PM = "Tally synced today, 9:00 PM · Couldn't refresh";
  const F4_YESTERDAY_9PM = "Tally synced yesterday, 9:00 PM · Couldn't refresh";

  it.each(FAILURES)(
    '%s before F4: first load 23:56 IST "today", failed poll at 00:01 IST → "yesterday"',
    async (_kind, fail) => {
      jest.setSystemTime(new Date('2026-12-22T18:26:00Z')); // 23:56 IST 22 Dec
      await renderToday(row('fresh', AS_OF_9PM));
      expect(screen.getByText(TODAY_9PM)).toBeOnTheScreen();

      client.rpc.mockImplementation(fail);
      await tick(POLL + 10_000); // poll at 00:01 IST 23 Dec settled (timeout case included)
      expect(calls()).toBe(2);
      expect(screen.getByText(YESTERDAY_9PM)).toBeOnTheScreen();
      expect(screen.queryByText(TODAY_9PM)).not.toBeOnTheScreen();
      expect(screen.queryByText(/Couldn't refresh/)).not.toBeOnTheScreen();
    },
  );

  it.each(FAILURES)(
    '%s while F4 shows: F4 "today" at 23:56 IST, the 00:01 IST failed poll → F4 "yesterday"',
    async (_kind, fail) => {
      jest.setSystemTime(new Date('2026-12-22T18:16:00Z')); // 23:46 IST 22 Dec
      await renderToday(row('fresh', AS_OF_9PM));
      client.rpc.mockImplementation(fail);

      await tick(2 * POLL + 10_000); // second miss settled, 23:56 IST
      expect(calls()).toBe(3);
      expect(screen.getByText(F4_TODAY_9PM)).toBeOnTheScreen();

      await tick(POLL); // third miss settled, 00:01 IST 23 Dec
      expect(calls()).toBe(4);
      expect(screen.getByText(F4_YESTERDAY_9PM)).toBeOnTheScreen();
      expect(screen.queryByText(F4_TODAY_9PM)).not.toBeOnTheScreen();
    },
  );
});

describe('UX-AC-9 review: an older in-flight silent answer that lands after a newer one is ignored', () => {
  it('poll A (fresh) still in flight, foreground refetch B (stale) answers first, then A → F2 stays', async () => {
    await renderToday();
    const older = deferred<unknown>();
    client.rpc.mockImplementationOnce(() => older.promise); // poll A at t = 300 000
    client.rpc.mockImplementationOnce(() => Promise.resolve(ok([row('stale')]))); // refetch B

    await tick(POLL);
    expect(calls()).toBe(2);
    await setAppState('background');
    await tick(100);
    await setAppState('active'); // last success 5 min ago → refetch B
    expect(calls()).toBe(3);
    await tick(0);
    expect(screen.getByText(F2)).toBeOnTheScreen();

    await act(async () => {
      older.resolve(ok([row('fresh')])); // A lands 300 ms after it started, before its timeout
    });
    await tick(0);
    expect(screen.getByText(F2)).toBeOnTheScreen();
    expect(screen.queryByText(F1)).not.toBeOnTheScreen();
  });

  it('hook: the older answer does not replace the newer header', async () => {
    client.rpc.mockResolvedValueOnce(ok([row()]));
    const { result } = await renderHook(() => useTodayHeader());
    await tick(0);
    await tick(0);
    const older = deferred<unknown>();
    client.rpc.mockImplementationOnce(() => older.promise);
    client.rpc.mockImplementationOnce(() => Promise.resolve(ok([row('stale')])));

    await tick(POLL);
    await setAppState('background');
    await tick(100);
    await setAppState('active');
    expect(calls()).toBe(3);
    expect(result.current.header?.freshnessStatus).toBe('stale');

    await act(async () => {
      older.resolve(ok([row('fresh')]));
    });
    await tick(0);
    expect(result.current.header?.freshnessStatus).toBe('stale');
  });
});

describe('UX-AC-9 review: iOS `inactive` neither pauses nor restarts the poll clock', () => {
  it('inactive at 200 s, active at 210 s → no extra call, next poll still at 300 000 ms', async () => {
    await renderToday();
    await tick(200_000);
    await setAppState('inactive'); // e.g. Control Centre pulled down
    await tick(10_000);
    await setAppState('active');
    expect(calls()).toBe(1); // never left the foreground: no return-to-foreground refetch
    await tick(POLL - 210_000 - 1);
    expect(calls()).toBe(1);
    await tick(1);
    expect(calls()).toBe(2);
  });

  it('still inactive at 300 000 ms → the poll runs', async () => {
    await renderToday();
    await tick(1_000);
    await setAppState('inactive');
    await tick(POLL - 1_000);
    expect(calls()).toBe(2);
  });

  it('background still pauses: background at 200 s → no poll at 300 000 ms', async () => {
    await renderToday();
    await tick(200_000);
    await setAppState('background');
    await tick(POLL);
    expect(calls()).toBe(1);
  });
});
