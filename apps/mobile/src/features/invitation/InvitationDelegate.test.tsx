/** 10: after the code an owner goes on to consent; a delegate, who cannot consent, starts on Today. */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { supabase } from '../../lib/supabase';
import { InvitationScreen } from './InvitationScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: () => ({ session: { user: { id: 'u1', email: 'a@nexa.test' } }, signOut: jest.fn() }) }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { set: jest.fn(async () => undefined) } }));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const settle = () => act(async () => void (await new Promise((r) => setImmediate(r))));

it.each([
  ['delegate', 1, []],
  ['owner', 0, [['/consent']]],
])('%s', async (role, today, consent) => {
  jest.clearAllMocks();
  const answers: Record<string, unknown> = {
    my_invitation: 'ready',
    admin_state: { is_admin: false, has_code: false },
    claim_invitation: 'b1',
    today_header: [{ business_id: 'b1', business_name: 'Nexa', sector: 'electronics', role, as_of: null, freshness_status: 'not_synced' }],
    data_connection: [{ business_id: 'b1', linked: true, consent_state: 'given', can_manage: false, can_give: false }],
  };
  (supabase.rpc as unknown as jest.Mock).mockImplementation((fn: string) => Promise.resolve({ data: answers[fn], error: null }));
  const onBusiness = jest.fn();
  await render(<InvitationScreen onBusiness={onBusiness} />);
  await settle();
  await fireEvent.changeText(screen.getByLabelText('8-digit access code'), '12345678');
  await fireEvent.press(screen.getByRole('button', { name: 'Open my business' }));
  await settle();
  expect(onBusiness).toHaveBeenCalledTimes(today);
  expect((router.replace as jest.Mock).mock.calls).toEqual(consent);
});
