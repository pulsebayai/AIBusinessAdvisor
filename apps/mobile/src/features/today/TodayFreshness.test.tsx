/**
 * 02 step 3 — Today header freshness line and body per `freshness_status` (screen level).
 * UX-AC-1, 2, 5, 6, 7 and S7b (spec "Body (empty state)"); icon + colour part of UX-AC-14.
 *
 * Contract (plan step 3): TodayScreen passes
 *   freshnessLine({ status: header.freshnessStatus, asOf: header.asOf, now: <device now>, couldntRefresh })
 * to AppHeader; body = S7 (title + body) for `not_synced`, S7 title + S7b for any other status.
 * Mocked Supabase client, session and last-business store as in TodayScreen.test.tsx; fake
 * timers with the system clock fixed at 11:30 IST 22 Dec 2026. Copy verbatim from the spec.
 * RNTL's default text matcher folds U+00A0 into a space, so "8:42 AM" matches either.
 */
import { act, render, screen, within } from '@testing-library/react-native';
import { StyleSheet } from 'react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { colors } from '../../ui/tokens';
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

const client = supabase as unknown as { rpc: jest.Mock };
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock; clear: jest.Mock };
const mockUseSession = useSession as jest.Mock;

const NOW = new Date('2026-12-22T06:00:00Z'); // 11:30 IST 22 Dec 2026
const AS_OF = '2026-12-22T03:12:00Z'; // 08:42 IST 22 Dec 2026

const S6 = 'Not yet synced with Tally';
const F1 = 'Tally synced today, 8:42 AM';
const F2 = 'Tally synced today, 8:42 AM · Update delayed on our side';
const F2_NAME = 'Data status: Tally synced today, 8:42 AM. Update delayed on our side.';
const F3 = 'Tally data being checked';
const S7_TITLE = 'Your advice will appear here';
const S7_BODY =
  "Once your Tally data is connected and checked, you'll see your business health and the 1–2 things to do today.";
const S7B =
  "Your Tally data is coming in. We show a figure only after it matches Tally. Then you'll see your business health and the 1–2 things to do today.";

const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const NEXA_ID = '10000000-0000-4000-a000-000000000001';
const NAME = 'Nexa Electronics (sample)';

const row = (freshness_status: string, as_of: string | null) => ({
  business_id: NEXA_ID,
  business_name: NAME,
  sector: 'electronics',
  role: 'owner',
  as_of,
  freshness_status,
});
const ok = (data: unknown[]) => ({ data, error: null, status: 200, statusText: 'OK', count: null });

async function tick(ms = 0) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

async function renderWith(status: string, asOf: string | null) {
  client.rpc.mockResolvedValue(ok([row(status, asOf)]));
  await render(<TodayScreen />);
  await tick(0);
  await tick(0);
  await screen.findByText(NAME);
}

/** All text under a host element, hidden icons included. */
function textOf(node: unknown): string {
  if (node == null || typeof node === 'boolean') return '';
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  const children = (node as { children?: unknown[] }).children ?? [];
  return children.map(textOf).join(' ');
}

function iconColour(line: Parameters<typeof within>[0], glyph: string) {
  const icon = within(line).getByText(glyph, { includeHiddenElements: true });
  return StyleSheet.flatten(icon.props.style).color;
}

function expectBodyS7b() {
  const body = screen.getByTestId('today-body');
  expect(within(body).getByText(S7_TITLE)).toBeOnTheScreen();
  expect(within(body).getByText(S7B)).toBeOnTheScreen();
  expect(within(body).queryByText(S7_BODY)).not.toBeOnTheScreen();
  // S7b: no ₹, no figures, no digits beyond "1–2".
  const rest = textOf(body).replace(S7B, '').replace(S7_TITLE, '');
  expect(rest).not.toMatch(/\d/);
  expect(textOf(body)).not.toContain('₹');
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
  store.get.mockResolvedValue(null);
  store.set.mockResolvedValue(undefined);
  store.clear.mockResolvedValue(undefined);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: OWNER_ID, email: 'owner@nexa.test' } },
    notice: null,
    signOut: jest.fn(),
  });
});

afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

describe('UX-AC-1 not_synced', () => {
  it('○ "Not yet synced with Tally" and the S7 body (01a, unchanged)', async () => {
    await renderWith('not_synced', null);
    const line = screen.getByLabelText(`Data status: ${S6}`);
    expect(textOf(line)).toContain('○');
    const body = screen.getByTestId('today-body');
    expect(within(body).getByText(S7_TITLE)).toBeOnTheScreen();
    expect(within(body).getByText(S7_BODY)).toBeOnTheScreen();
    expect(within(body).queryByText(S7B)).not.toBeOnTheScreen();
  });
});

describe('UX-AC-2 fresh', () => {
  it('✓ "Tally synced today, 8:42 AM" in greenInk, named "Data status: …", body S7b', async () => {
    await renderWith('fresh', AS_OF);
    expect(screen.getByText(F1)).toBeOnTheScreen();
    const line = screen.getByLabelText(`Data status: ${F1}`);
    expect(iconColour(line, '✓')).toBe(colors.greenInk);
    expect(screen.queryByText(S6)).not.toBeOnTheScreen();
    expectBodyS7b();
  });

  it('keeps the no-break space before AM in the visible text', async () => {
    await renderWith('fresh', AS_OF);
    const shown = screen.getByText(F1);
    expect(textOf(shown)).toContain('8:42\u00a0AM');
  });
});

describe('UX-AC-5 stale', () => {
  it('◷ "… · Update delayed on our side" in amber, spoken with ". ", body S7b', async () => {
    await renderWith('stale', AS_OF);
    expect(screen.getByText(F2)).toBeOnTheScreen();
    const line = screen.getByLabelText(F2_NAME);
    expect(iconColour(line, '◷')).toBe(colors.amber);
    expectBodyS7b();
  });
});

describe('UX-AC-6 being_checked', () => {
  it('◷ "Tally data being checked" in amber, no digit in the line, body S7b', async () => {
    await renderWith('being_checked', AS_OF);
    expect(screen.getByText(F3)).toBeOnTheScreen();
    const line = screen.getByLabelText(`Data status: ${F3}`);
    expect(iconColour(line, '◷')).toBe(colors.amber);
    expect(textOf(line)).not.toMatch(/\d/);
    expectBodyS7b();
  });
});

describe('UX-AC-7 unknown status / missing as_of', () => {
  it.each([
    ['paused', AS_OF],
    ['fresh', null],
    ['stale', null],
  ])('status "%s", as_of %s → F3 and no crash', async (status, asOf) => {
    await renderWith(status, asOf);
    expect(screen.getByText(NAME)).toBeOnTheScreen();
    expect(screen.getByLabelText(`Data status: ${F3}`)).toBeOnTheScreen();
    expect(screen.getByText(F3)).toBeOnTheScreen();
    expectBodyS7b();
  });
});
