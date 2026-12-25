/**
 * 04b step 8 (A1-2): Today leads to Data connection. "Check your Tally connection" when nothing has synced yet, or when
 * consent or the link is missing; otherwise "Data details". No extra request.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { TodayScreen } from './TodayScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({
  lastBusiness: { get: jest.fn(async () => null), set: jest.fn(async () => undefined), clear: jest.fn() },
}));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const push = router.push as unknown as jest.Mock;
const ID = 'b1';
const AS_OF = '2026-12-25T03:12:00Z';
const CHECK = 'Check your Tally connection';

async function open(freshness: string, checks: { checks_status: string; reason: string | null }) {
  rpc.mockImplementation((fn: string) =>
    Promise.resolve({
      error: null,
      data: fn === 'today_header'
        ? [{ business_id: ID, business_name: 'Nexa', sector: 'electronics', role: 'owner', as_of: freshness === 'not_synced' ? null : AS_OF, freshness_status: freshness }]
        : [{ business_id: ID, areas_checking: [], as_of: AS_OF, ...checks }],
    }));
  await render(<TodayScreen />);
  await act(async () => void (await jest.advanceTimersByTimeAsync(0)));
}

beforeEach(() => {
  jest.useFakeTimers();
  jest.clearAllMocks();
  (useSession as jest.Mock).mockReturnValue({ status: 'signedIn', session: { user: { id: 'u1' } }, signOut: jest.fn() });
});
afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

it.each([
  ['not_synced', 'none', 'no_consent', CHECK],
  ['fresh', 'none', 'no_consent', CHECK],
  ['fresh', 'none', 'no_link', CHECK],
  ['fresh', 'passed', null, 'Data details'],
  ['stale', 'being_checked', 'too_old', 'Data details'],
])('%s / %s / %s → "%s"', async (freshness, checks_status, reason, label) => {
  await open(freshness, { checks_status, reason });
  for (const l of [CHECK, 'Data details']) expect(screen.queryAllByRole('button', { name: l })).toHaveLength(l === label ? 1 : 0);
  await fireEvent.press(screen.getByRole('button', { name: label }));
  expect(push.mock.calls).toEqual([['/data-connection']]);
  expect(rpc.mock.calls.map((c) => c[0])).toEqual(freshness === 'not_synced' ? ['today_header'] : ['today_header', 'today_checks']);
});

it('the menu lists Data connection before Sign out', async () => {
  await open('fresh', { checks_status: 'passed', reason: null });
  await fireEvent.press(screen.getByRole('button', { name: 'Menu' }));
  await fireEvent.press(screen.getByRole('button', { name: 'Data connection' }));
  expect(push.mock.calls).toEqual([['/data-connection']]);
  expect(screen.queryByRole('button', { name: 'Sign out' })).not.toBeOnTheScreen();
});
