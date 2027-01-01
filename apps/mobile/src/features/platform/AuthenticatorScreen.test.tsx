/** 09 step 7: setting up an authenticator app. Nothing is created until "Start"; a half-finished try is cleaned up. */
import { act, fireEvent, render, screen } from '@testing-library/react-native';

import { supabase } from '../../lib/supabase';
import { AuthenticatorScreen } from './AuthenticatorScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: { auth: { mfa: { listFactors: jest.fn(), enroll: jest.fn(), unenroll: jest.fn(), challengeAndVerify: jest.fn() } } },
}));
jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));

const mfa = supabase.auth.mfa as unknown as Record<'listFactors' | 'enroll' | 'unenroll' | 'challengeAndVerify', jest.Mock>;
const ok = (data: unknown) => ({ data, error: null });
const DONE = 'Your authenticator is set up.';
beforeEach(() => {
  jest.clearAllMocks();
  mfa.listFactors.mockResolvedValue(ok({ all: [], totp: [] }));
  mfa.enroll.mockResolvedValue(ok({ id: 'f2', totp: { secret: 'ABCDEFGHIJKLMNOP', uri: 'otpauth://totp/x', qr_code: 'data:image/svg+xml;utf-8,<svg/>' } }));
  mfa.unenroll.mockResolvedValue(ok({}));
  mfa.challengeAndVerify.mockResolvedValue(ok({}));
});
const settle = () => act(async () => undefined);
const press = async (name: string) => {
  await fireEvent.press(screen.getByRole('button', { name }));
  await settle();
};

it('starts only when asked, shows the key in groups, and a correct code finishes it', async () => {
  await render(<AuthenticatorScreen />);
  await settle();
  expect(mfa.enroll).not.toHaveBeenCalled();
  await press('Start');
  expect(screen.getByText('ABCD EFGH IJKL MNOP')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Authenticator code'), '123456');
  await press('Continue');
  expect(mfa.challengeAndVerify.mock.calls).toEqual([[{ factorId: 'f2', code: '123456' }]]);
  expect(screen.getByText(DONE)).toBeOnTheScreen();
  expect(screen.queryByText('ABCD EFGH IJKL MNOP')).not.toBeOnTheScreen();
});

it('an unfinished try is removed first; a finished one is never touched', async () => {
  mfa.listFactors.mockResolvedValue(ok({ all: [{ id: 'old', factor_type: 'totp', status: 'unverified' }], totp: [] }));
  await render(<AuthenticatorScreen />);
  await settle();
  await press('Start');
  expect(mfa.unenroll.mock.calls).toEqual([[{ factorId: 'old' }]]);
  await act(async () => void screen.unmount());

  mfa.unenroll.mockClear();
  mfa.listFactors.mockResolvedValue(ok({ all: [{ id: 'f1', factor_type: 'totp', status: 'verified' }], totp: [{ id: 'f1' }] }));
  await render(<AuthenticatorScreen />);
  await settle();
  expect(screen.getByText(DONE)).toBeOnTheScreen();
  expect(screen.queryByRole('button', { name: 'Start' })).not.toBeOnTheScreen();
  expect(mfa.unenroll).not.toHaveBeenCalled();
});

it('a failure to start says so and can be tried again', async () => {
  mfa.enroll.mockResolvedValueOnce({ data: null, error: Object.assign(new Error('x'), { status: 500 }) });
  await render(<AuthenticatorScreen />);
  await settle();
  await press('Start');
  expect(screen.getByText("We couldn't start this. Try again.")).toBeOnTheScreen();
  await press('Start');
  expect(screen.getByText('ABCD EFGH IJKL MNOP')).toBeOnTheScreen();
});
