/** 09 step 7 (AC-21): the menu has "Platform access" only for an admin, and nobody is asked before the menu opens. */
import { act, fireEvent, render, screen } from '@testing-library/react-native';

import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { TodayScreen } from './TodayScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { get: jest.fn(async () => null), set: jest.fn(async () => undefined), clear: jest.fn() } }));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const ok = (data: unknown) => ({ data, error: null });
const settle = () => act(async () => undefined);

it.each([
  ['an admin', ok({ is_admin: true, has_code: false, code_fresh: false }), 1],
  ['anyone else', ok({ is_admin: false, has_code: false, code_fresh: false }), 0],
  ['an answer that failed', { data: null, error: { code: 'XX000', message: 'x' } }, 0],
])('%s', async (_who, state, entries) => {
  jest.clearAllMocks();
  (useSession as jest.Mock).mockReturnValue({ status: 'signedIn', session: { user: { id: 'u1', email: 'a@nexa.test' } }, signOut: jest.fn() });
  rpc.mockImplementation((fn: string) =>
    Promise.resolve(
      fn === 'today_header'
        ? ok([{ business_id: 'b0000000-0000-4000-8000-000000000001', business_name: 'Nexa', sector: 'electronics', role: 'owner', as_of: null, freshness_status: 'not_synced' }])
        : fn === 'admin_state'
          ? state
          : ok([]),
    ),
  );
  await render(<TodayScreen />);
  await settle();
  expect(rpc.mock.calls.filter((c) => c[0] === 'admin_state')).toEqual([]);
  await fireEvent.press(screen.getByRole('button', { name: 'Menu' }));
  await settle();
  expect(screen.queryAllByRole('button', { name: /^Platform access/ })).toHaveLength(entries);
  expect(screen.getAllByRole('button', { name: /^Data connection/ })).toHaveLength(1);
});
