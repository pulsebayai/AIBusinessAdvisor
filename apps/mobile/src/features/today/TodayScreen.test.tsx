/**
 * Step 9 — Today shell. AC-3, AC-11, AC-12, AC-13, AC-14 (incl. C4), AC-15 (☰ part),
 * AC-35 unit part (freshness name), C8 (no "Sector not set").
 * Mocked Supabase client, mocked session and last-business store, fake timers.
 * Copy strings verbatim from spec "Copy (exact strings)" (not imported from copy.ts).
 *
 * Contract used here (plan step 9 + Decisions C1/C4):
 *   <TodayScreen />  — named export, no props; reads `useSession()` from '../../lib/session'
 *     (session.user.id / .email, signOut) and loads via `useTodayHeader()`, which calls
 *     `supabase.rpc('today_header')` with no args (awaited directly, no chaining), wrapped in
 *     `withTimeout` (10 s). Nothing else on the client is called (`from`, `schema`).
 *   useTodayHeader(): { state: 'loading'|'ready'|'none'|'denied'|'error', header?, retry() }
 *     rows ≥ 1 and stored id absent or among rows → 'ready' with row 0 (C1), then
 *       `lastBusiness.set(userId, row0.business_id)`
 *     rows ≥ 1 and stored id not among rows   → 'denied' (E7)   (C4)
 *     0 rows and a stored id                  → 'denied' (E7)   (C4)
 *     0 rows and no stored id                 → 'none'  → <NoBusinessScreen /> (S8)
 *     rpc error / rejection / 10 s timeout    → 'error' (E6 + "Try again" → retry())
 *   The body (below the header) carries testID "today-body".
 *   Header: AppHeader with brand, business name, ☰ "Menu"; sector Chip; FreshnessLine
 *     state 'never' text S6 (spoken "Data status: Not yet synced with Tally").
 *   ☰ → AppMenu item "Sign out" (helper "You'll need a new code to sign in again") →
 *     `useSession().signOut()`.
 */
import { act, fireEvent, render, screen, within } from '@testing-library/react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { TodayScreen } from './TodayScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: jest.fn(),
      onAuthStateChange: jest.fn(),
      signOut: jest.fn(),
    },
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

const APP = 'AI Business Advisor';
const S6 = 'Not yet synced with Tally';
const S6_NAME = 'Data status: Not yet synced with Tally';
const S7_TITLE = 'Your advice will appear here';
const S7_BODY =
  "Once your Tally data is connected and checked, you'll see your business health and the 1–2 things to do today.";
const S8_TITLE = 'No business linked yet';
const E6 = "We couldn't load your business. Try again.";
const E7 =
  "You don't have access to this business any more. Sign out and sign in with another email.";
const MENU_HELPER = "You'll need a new code to sign in again";

// Synthetic ids/names from fixtures/nexa/seed.sql style (no real data).
const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const NEXA_ID = '10000000-0000-4000-a000-000000000001';
const OTHER_ID = '10000000-0000-4000-a000-000000000002';
const GONE_ID = '10000000-0000-4000-a000-0000000000ff';

type Row = {
  business_id: string;
  business_name: string;
  sector: string;
  role: string;
  as_of: string | null;
  freshness_status: string;
};
const row = (over: Partial<Row> = {}): Row => ({
  business_id: NEXA_ID,
  business_name: 'Nexa Electronics (sample)',
  sector: 'electronics',
  role: 'owner',
  as_of: null,
  freshness_status: 'not_synced',
  ...over,
});
const NEXA = row();
const OTHER = row({ business_id: OTHER_ID, business_name: 'Other Traders (test)' });

const ok = (data: Row[]) => ({ data, error: null, status: 200, statusText: 'OK', count: null });
const serverError = () => ({
  data: null,
  error: { message: 'internal error', details: '', hint: '', code: 'XX000' },
  status: 500,
  statusText: 'Internal Server Error',
  count: null,
});

const signOut = jest.fn(async () => undefined);

// Captured before jest.useFakeTimers() replaces it.
const realSetImmediate = (globalThis as unknown as { setImmediate: (cb: () => void) => unknown })
  .setImmediate;

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

/** Fire without awaiting the handler's own promise (see SignInScreen.test.tsx). */
async function fire(event: Promise<unknown>) {
  event.catch(() => {});
  await new Promise<void>((resolve) => realSetImmediate(() => resolve()));
  await tick(0);
}

async function renderToday() {
  await render(<TodayScreen />);
  await tick(0);
  await tick(0);
}

/** All text under a host element, hidden icons included. */
function textOf(node: unknown): string {
  if (node == null || typeof node === 'boolean') return '';
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  const children = (node as { children?: unknown[] }).children ?? [];
  return children.map(textOf).join(' ');
}

const brandShown = () =>
  screen.queryAllByLabelText(APP).length + screen.queryAllByText(APP).length > 0;

/**
 * Cold-start warm-up (CI fix, 2026-12-20). react-native exports its components through lazy
 * getters; `Modal` (used by AppMenu) costs ~3.7 s to require on a cold, 2-core runner with no
 * transform cache. Without this, that cost lands inside the first test, which then exceeds the
 * 5 s test timeout; its still-pending act() overlaps later tests ("overlapping act() calls") and
 * they all fail. One throw-away render here (RPC pending, its timers cleared) loads every module the
 * subject touches before any test's clock starts. The hook gets its own budget because it does
 * only module loading; the tests keep Jest's default 5 s.
 */
beforeAll(async () => {
  jest.useFakeTimers();
  client.rpc.mockReturnValue(new Promise(() => {}));
  store.get.mockResolvedValue(null);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } },
    notice: null,
    signOut,
  });
  await render(<TodayScreen />);
  await act(async () => {
    screen.unmount();
  });
  jest.clearAllTimers();
  jest.useRealTimers();
}, 60_000);

beforeEach(() => {
  jest.useFakeTimers();
  jest.clearAllMocks();
  client.rpc.mockReset();
  store.get.mockResolvedValue(null);
  store.set.mockResolvedValue(undefined);
  store.clear.mockResolvedValue(undefined);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } },
    notice: null,
    signOut,
  });
});

afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

describe('loading', () => {
  it('shows "Loading your business" and no name or figures while the RPC is pending', async () => {
    client.rpc.mockReturnValue(new Promise(() => {}));
    await renderToday();
    expect(
      screen.queryAllByText('Loading your business').length +
        screen.queryAllByLabelText('Loading your business').length,
    ).toBeGreaterThan(0);
    expect(screen.queryByText('Nexa Electronics (sample)')).not.toBeOnTheScreen();
    expect(screen.queryByText(S7_TITLE)).not.toBeOnTheScreen();
  });
});

describe('AC-3 Today header from today_header only', () => {
  it('shows the business name, the "Electronics" chip and S6', async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    expect(await screen.findByText('Nexa Electronics (sample)')).toBeOnTheScreen();
    expect(screen.getByText('Electronics')).toBeOnTheScreen();
    expect(screen.getByText(S6)).toBeOnTheScreen();
    expect(brandShown()).toBe(true);
    expect(screen.getByRole('button', { name: 'Menu' })).toBeOnTheScreen();
  });

  it("calls only rpc('today_header') with no args; never from() or schema()", async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    await screen.findByText('Nexa Electronics (sample)');
    expect(client.rpc).toHaveBeenCalled();
    for (const call of client.rpc.mock.calls) {
      expect(call[0]).toBe('today_header');
      expect(call[1]).toBeUndefined();
    }
    expect(client.from).not.toHaveBeenCalled();
    expect(client.schema).not.toHaveBeenCalled();
  });

  it('reads and then stores the last business for the signed-in user (C4)', async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    await screen.findByText('Nexa Electronics (sample)');
    expect(store.get).toHaveBeenCalledWith(OWNER_ID);
    expect(store.set).toHaveBeenCalledWith(OWNER_ID, NEXA_ID);
  });

  it.each([
    ['electronics', 'Electronics'],
    ['liquor', 'Liquor'],
    ['edible_oil', 'Edible oil'],
  ])('sector %s → chip "%s" (never "Sector not set", C8)', async (sector, label) => {
    client.rpc.mockResolvedValue(ok([row({ sector })]));
    await renderToday();
    expect(await screen.findByText(label)).toBeOnTheScreen();
    expect(screen.queryByText('Sector not set')).not.toBeOnTheScreen();
  });
});

describe('AC-11 two memberships → row 0 (C1), no picker', () => {
  it('names the first returned row and renders no picker', async () => {
    client.rpc.mockResolvedValue(ok([OTHER, NEXA]));
    await renderToday();
    expect(await screen.findByText('Other Traders (test)')).toBeOnTheScreen();
    expect(screen.queryByText('Nexa Electronics (sample)')).not.toBeOnTheScreen();
    for (const role of ['combobox', 'radiogroup', 'tablist', 'list', 'menu'] as const) {
      expect(screen.queryAllByRole(role)).toHaveLength(0);
    }
    expect(store.set).toHaveBeenCalledWith(OWNER_ID, OTHER_ID);
  });

  it('a stored id among the rows still shows row 0 (C1) and stores it', async () => {
    store.get.mockResolvedValue(NEXA_ID);
    client.rpc.mockResolvedValue(ok([OTHER, NEXA]));
    await renderToday();
    expect(await screen.findByText('Other Traders (test)')).toBeOnTheScreen();
    expect(screen.queryByText(E7)).not.toBeOnTheScreen();
    expect(store.set).toHaveBeenCalledWith(OWNER_ID, OTHER_ID);
  });
});

describe('AC-12 never synced: S6 with an icon, S7, no figures', () => {
  it('the freshness line is named "Data status: Not yet synced with Tally" and carries an icon', async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    await screen.findByText('Nexa Electronics (sample)');
    const line = screen.getByLabelText(S6_NAME);
    const text = textOf(line);
    expect(text).toContain(S6);
    // Something besides the words: the icon glyph (status never by words or colour alone).
    expect(text.replace(S6, '').trim().length).toBeGreaterThan(0);
  });

  it('the body shows S7 and, apart from the S7 copy, no digits and no ₹', async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    await screen.findByText('Nexa Electronics (sample)');
    const body = screen.getByTestId('today-body');
    expect(within(body).getByText(S7_TITLE)).toBeOnTheScreen();
    expect(within(body).getByText(S7_BODY)).toBeOnTheScreen();
    // S7 itself says "1–2 things"; everything else in the body must be digit-free.
    const rest = textOf(body).replace(S7_BODY, '').replace(S7_TITLE, '');
    expect(rest).not.toMatch(/\d/);
    expect(rest).not.toContain('₹');
  });
});

describe('AC-13 today_header fails → brand + E6 + "Try again"', () => {
  it.each([
    ['5xx returned as { error }', () => client.rpc.mockResolvedValue(serverError())],
    [
      'network rejection',
      () => client.rpc.mockRejectedValue(new TypeError('Network request failed')),
    ],
  ])('%s', async (_label, arrange) => {
    arrange();
    await renderToday();
    expect(await screen.findByText(E6)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeOnTheScreen();
    expect(brandShown()).toBe(true);
    expect(screen.queryByText('Nexa Electronics (sample)')).not.toBeOnTheScreen();
    expect(screen.queryByText(S7_TITLE)).not.toBeOnTheScreen();
    expect(store.set).not.toHaveBeenCalled();
  });

  it('no response within 10 s → E6 (not before)', async () => {
    client.rpc.mockReturnValue(new Promise(() => {}));
    await renderToday();
    await tick(9_999);
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
    await tick(1);
    expect(screen.getByText(E6)).toBeOnTheScreen();
  });

  it('after an earlier good load, a failing reload shows no stale business name', async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    expect(await screen.findByText('Nexa Electronics (sample)')).toBeOnTheScreen();
    await act(async () => {
      screen.unmount();
    });

    store.get.mockResolvedValue(NEXA_ID);
    client.rpc.mockResolvedValue(serverError());
    await renderToday();
    expect(await screen.findByText(E6)).toBeOnTheScreen();
    expect(screen.queryByText('Nexa Electronics (sample)')).not.toBeOnTheScreen();
    expect(screen.queryByText('Electronics')).not.toBeOnTheScreen();
  });

  it('"Try again" calls today_header again and shows the business once it succeeds', async () => {
    client.rpc.mockResolvedValueOnce(serverError()).mockResolvedValueOnce(ok([NEXA]));
    await renderToday();
    expect(await screen.findByText(E6)).toBeOnTheScreen();

    await fire(fireEvent.press(screen.getByRole('button', { name: 'Try again' })));
    await tick(0);

    expect(await screen.findByText('Nexa Electronics (sample)')).toBeOnTheScreen();
    expect(screen.queryByText(E6)).not.toBeOnTheScreen();
    expect(client.rpc).toHaveBeenCalledTimes(2);
  });

  it('"Try again" that fails again keeps E6 and still shows no name', async () => {
    client.rpc.mockResolvedValue(serverError());
    await renderToday();
    await screen.findByText(E6);
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Try again' })));
    await tick(0);
    expect(screen.getByText(E6)).toBeOnTheScreen();
    expect(client.rpc).toHaveBeenCalledTimes(2);
  });
});

describe('AC-14 access removed → E7 + "Sign out" (C4)', () => {
  it('0 rows with a stored last-business id → E7 and a "Sign out" button', async () => {
    store.get.mockResolvedValue(NEXA_ID);
    client.rpc.mockResolvedValue(ok([]));
    await renderToday();
    expect(await screen.findByText(E7)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Sign out' })).toBeOnTheScreen();
    expect(screen.queryByText(S8_TITLE)).not.toBeOnTheScreen();
    expect(screen.queryByText('Nexa Electronics (sample)')).not.toBeOnTheScreen();
  });

  it('rows that do not contain the stored id → E7, none of the rows shown', async () => {
    store.get.mockResolvedValue(GONE_ID);
    client.rpc.mockResolvedValue(ok([OTHER, NEXA]));
    await renderToday();
    expect(await screen.findByText(E7)).toBeOnTheScreen();
    expect(screen.queryByText('Other Traders (test)')).not.toBeOnTheScreen();
    expect(screen.queryByText('Nexa Electronics (sample)')).not.toBeOnTheScreen();
    expect(store.set).not.toHaveBeenCalled();
  });

  it('"Sign out" on E7 calls useSession().signOut', async () => {
    store.get.mockResolvedValue(NEXA_ID);
    client.rpc.mockResolvedValue(ok([]));
    await renderToday();
    await screen.findByText(E7);
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Sign out' })));
    expect(signOut).toHaveBeenCalledTimes(1);
  });
});

describe('Web channel: ☰ → Sign out everywhere', () => {
  const FAILED =
    "We couldn't sign you out everywhere. You're still signed in. Check your internet and try again.";
  const press = async (signOutEverywhere: jest.Mock) => {
    mockUseSession.mockReturnValue({ ...mockUseSession(), signOutEverywhere });
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    await screen.findByText('Nexa Electronics (sample)');
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Menu' })));
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Sign out everywhere' })));
    expect(signOutEverywhere).toHaveBeenCalledTimes(1);
    expect(signOut).not.toHaveBeenCalled();
  };

  it('success shows no error', async () => {
    await press(jest.fn(async () => true));
    expect(screen.queryByText(FAILED)).not.toBeOnTheScreen();
  });

  it('failure says the owner is still signed in, keeps Today, and can be tried again', async () => {
    await press(jest.fn(async () => false));
    expect(screen.getByText(FAILED)).toBeOnTheScreen();
    expect(screen.getByText('Nexa Electronics (sample)')).toBeOnTheScreen();
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Menu' })));
    expect(screen.getByRole('button', { name: 'Sign out everywhere' })).toBeEnabled();
  });
});

describe('AC-15 ☰ → Sign out', () => {
  it('opens the menu with "Sign out" + helper and signs out on tap', async () => {
    client.rpc.mockResolvedValue(ok([NEXA]));
    await renderToday();
    await screen.findByText('Nexa Electronics (sample)');
    expect(screen.queryByText(MENU_HELPER)).not.toBeOnTheScreen();

    await fire(fireEvent.press(screen.getByRole('button', { name: 'Menu' })));

    expect(screen.getByText(MENU_HELPER)).toBeOnTheScreen();
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Sign out' })));
    expect(signOut).toHaveBeenCalledTimes(1);
  });
});
