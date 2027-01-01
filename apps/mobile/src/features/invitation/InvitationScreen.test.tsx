/** 09 step 8 (AC-13): what someone without a business sees: nothing waiting, waiting, the code, ended, no connection. */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { useSession } from '../../lib/session';
import { lastBusiness } from '../../lib/lastBusiness';
import { supabase } from '../../lib/supabase';
import { InvitationScreen } from './InvitationScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { set: jest.fn(async () => undefined) } }));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const nav = router as unknown as { replace: jest.Mock; push: jest.Mock };
const ok = (data: unknown) => ({ data, error: null });
const signOut = jest.fn();
const onBusiness = jest.fn();
let answers: Record<string, unknown>;
beforeEach(() => {
  jest.clearAllMocks();
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'asha@nexa.test' } }, signOut });
  answers = { my_invitation: ok('ready'), admin_state: ok({ is_admin: false, has_code: false, code_fresh: false }), claim_invitation: ok(null) };
  rpc.mockImplementation((fn: string) => Promise.resolve(answers[fn]));
});
const settle = () => act(async () => undefined);
const open = async () => {
  await render(<InvitationScreen onBusiness={onBusiness} />);
  await settle();
};
const press = async (name: string) => {
  await fireEvent.press(screen.getByRole('button', { name }));
  await settle();
};
const LABEL = '8-digit access code';
const claims = () => rpc.mock.calls.filter((c) => c[0] === 'claim_invitation').map((c) => c[1] as unknown);

it('nothing waiting: "No business linked yet", as before', async () => {
  answers.my_invitation = ok('none');
  await open();
  expect(screen.getByText('No business linked yet')).toBeOnTheScreen();
  expect(screen.queryByRole('button', { name: 'Platform access' })).not.toBeOnTheScreen();
  await press('Sign out');
  expect(signOut).toHaveBeenCalledTimes(1);
});

it('an admin without a business gets the way to the admin page', async () => {
  answers.my_invitation = ok('none');
  answers.admin_state = ok({ is_admin: true, has_code: false, code_fresh: false });
  await open();
  await press('Platform access');
  expect(nav.push.mock.calls).toEqual([['/platform']]);
});

it('the right code opens the consent page', async () => {
  await open();
  expect(screen.getByText(/^An invitation is waiting for asha@nexa\.test\./)).toBeOnTheScreen();
  await press('Open my business');
  expect(claims()).toEqual([]);
  await fireEvent.changeText(screen.getByLabelText(LABEL), '1234 5678');
  answers.claim_invitation = ok('b1');
  await press('Open my business');
  expect(claims()).toEqual([{ p_code: '12345678' }]);
  expect(nav.replace.mock.calls).toEqual([['/consent']]);
  expect((lastBusiness.set as jest.Mock).mock.calls).toEqual([['u1', 'b1']]);
});

it('a wrong code says so; when it was the last try, the invitation has ended', async () => {
  await open();
  await fireEvent.changeText(screen.getByLabelText(LABEL), '00000000');
  await press('Open my business');
  expect(screen.getByText(/^That code did not work\./)).toBeOnTheScreen();
  expect(nav.replace).not.toHaveBeenCalled();
  answers.my_invitation = ok('ended');
  await fireEvent.changeText(screen.getByLabelText(LABEL), '00000001');
  await press('Open my business');
  expect(screen.getByText('This invitation has ended')).toBeOnTheScreen();
  expect(screen.queryByLabelText(LABEL)).not.toBeOnTheScreen();
  expect(screen.getByRole('button', { name: 'Sign out' })).toBeOnTheScreen();
});

it('a claim whose answer was lost: the next try finds the business is there', async () => {
  await open();
  await fireEvent.changeText(screen.getByLabelText(LABEL), '12345678');
  answers.claim_invitation = { data: null, error: { code: 'XX000', message: 'x' } };
  await press('Open my business');
  expect(screen.getByText(/^We couldn't check the code right now\./)).toBeOnTheScreen();
  answers.claim_invitation = ok(null);
  answers.my_invitation = ok('none');
  await press('Open my business');
  expect(onBusiness).toHaveBeenCalledTimes(1);
});

it('waiting for the notice: no code field until it is ready', async () => {
  answers.my_invitation = ok('waiting');
  await open();
  expect(screen.getByText('Your invitation is almost ready')).toBeOnTheScreen();
  expect(screen.queryByLabelText(LABEL)).not.toBeOnTheScreen();
  answers.my_invitation = ok('ready');
  await press('Check again');
  expect(screen.getByLabelText(LABEL)).toBeOnTheScreen();
});

it('no connection: an error with "Try again", never "No business linked yet"', async () => {
  answers.my_invitation = { data: null, error: { code: '', message: 'x' } };
  await open();
  expect(screen.getByText("We couldn't check for an invitation. Try again.")).toBeOnTheScreen();
  expect(screen.queryByText('No business linked yet')).not.toBeOnTheScreen();
  answers.my_invitation = ok('ready');
  await press('Try again');
  expect(screen.getByLabelText(LABEL)).toBeOnTheScreen();
});

it('while waiting, the page looks again by itself', async () => {
  jest.useFakeTimers();
  try {
    answers.my_invitation = ok('waiting');
    await render(<InvitationScreen onBusiness={onBusiness} />);
    await act(async () => void (await jest.advanceTimersByTimeAsync(0)));
    answers.my_invitation = ok('ready');
    await act(async () => void (await jest.advanceTimersByTimeAsync(30_000)));
    expect(screen.getByLabelText(LABEL)).toBeOnTheScreen();
  } finally {
    jest.useRealTimers();
  }
});
