/**
 * Step 9 — No-business screen (S8). AC-10.
 * Mocked Supabase client, session and last-business store. Copy verbatim from spec.
 *
 * Contract used here (plan step 9 + Decisions C4):
 *   <NoBusinessScreen />  — named export, no props; reads `useSession()` (session.user.email,
 *     signOut). Shows S8 title + body with the signed-in email and a "Sign out" button.
 *   <TodayScreen />       — renders <NoBusinessScreen /> when `today_header` returns 0 rows and
 *     no last-business id is stored (`useTodayHeader` state 'none'); the Today header is not
 *     rendered then (Today is not reachable).
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { NoBusinessScreen } from './NoBusinessScreen';
import { TodayScreen } from './TodayScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: {
    auth: { getSession: jest.fn(), onAuthStateChange: jest.fn(), signOut: jest.fn() },
    rpc: jest.fn(),
    from: jest.fn(),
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

const client = supabase as unknown as { rpc: jest.Mock; from: jest.Mock };
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock; clear: jest.Mock };
const mockUseSession = useSession as jest.Mock;

const NOMEMBER_ID = '00000000-0000-4000-a000-000000000003';
const EMAIL = 'nomember@nexa.test';

const S8_TITLE = 'No business linked yet';
const S8_BODY = (email: string) =>
  `${email} isn't linked to a business. Ask the person who set up AI Business Advisor to add you, or sign in with a different email.`;
const S6_NAME = 'Data status: Not yet synced with Tally';
const S7_TITLE = 'Your advice will appear here';
const E7 =
  "You don't have access to this business any more. Sign out and sign in with another email.";

const signOut = jest.fn(async () => undefined);

beforeEach(() => {
  jest.clearAllMocks();
  store.get.mockResolvedValue(null);
  store.set.mockResolvedValue(undefined);
  mockUseSession.mockReturnValue({
    status: 'signedIn',
    session: { user: { id: NOMEMBER_ID, email: EMAIL } },
    notice: null,
    signOut,
  });
});

describe('NoBusinessScreen (S8)', () => {
  it('shows the S8 title, the body with the signed-in email, and "Sign out"', async () => {
    await render(<NoBusinessScreen />);
    expect(screen.getByText(S8_TITLE)).toBeOnTheScreen();
    expect(screen.getByText(S8_BODY(EMAIL))).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Sign out' })).toBeOnTheScreen();
  });

  it('"Sign out" calls useSession().signOut', async () => {
    await render(<NoBusinessScreen />);
    await act(async () => {
      await fireEvent.press(screen.getByRole('button', { name: 'Sign out' }));
    });
    expect(signOut).toHaveBeenCalledTimes(1);
  });

  it('makes no data request of its own', async () => {
    await render(<NoBusinessScreen />);
    expect(client.rpc).not.toHaveBeenCalled();
    expect(client.from).not.toHaveBeenCalled();
  });
});

describe('AC-10 0 memberships → S8 instead of Today', () => {
  it('today_header with 0 rows and no stored id → S8 with the email; Today is not rendered', async () => {
    client.rpc.mockResolvedValue({ data: [], error: null, status: 200 });
    await render(<TodayScreen />);

    expect(await screen.findByText(S8_TITLE)).toBeOnTheScreen();
    expect(screen.getByText(S8_BODY(EMAIL))).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Sign out' })).toBeOnTheScreen();

    // No Today header or body: no freshness line, no ☰, no S7, not E7.
    expect(screen.queryByLabelText(S6_NAME)).not.toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Menu' })).not.toBeOnTheScreen();
    expect(screen.queryByText(S7_TITLE)).not.toBeOnTheScreen();
    expect(screen.queryByText(E7)).not.toBeOnTheScreen();
    expect(store.get).toHaveBeenCalledWith(NOMEMBER_ID);
    expect(store.set).not.toHaveBeenCalled();
  });
});
