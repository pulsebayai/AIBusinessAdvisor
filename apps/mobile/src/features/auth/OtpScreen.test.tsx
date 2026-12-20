/**
 * Step 7 — OTP entry screen. AC-4, AC-5 (C5 merged path), AC-6, AC-7/AC-8 (verify and
 * resend), auto-submit at 6 digits, AC-35 (unit part).
 *
 * C5: the step-3 spike showed wrong and expired codes return the same error
 * (`otp_expired`, 403), so both show the merged message, the field is cleared and
 * refocused, and "Send a new code" follows the 60 s countdown (plan Decisions).
 *
 * Contract: `<OtpScreen email onChangeEmail />` (named export). The 60 s resend countdown
 * starts when the screen mounts (it mounts right after a code was sent) and shows
 * remaining = 60 − elapsed whole seconds. Mocked Supabase client, fake timers, copy
 * verbatim from the spec.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { TextInput } from 'react-native';

import { supabase } from '../../lib/supabase';
import { OtpScreen } from './OtpScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: { auth: { signInWithOtp: jest.fn(), verifyOtp: jest.fn() } },
}));

const auth = supabase.auth as unknown as { signInWithOtp: jest.Mock; verifyOtp: jest.Mock };

const EMAIL = 'owner@nexa.test';
const S2 = `We sent a 6-digit code to ${EMAIL}. It can take a minute to arrive. Check your spam folder too.`;
const C5 = 'Code is wrong or expired. Request a new one.';
const E2 = "Can't connect. Check your internet and try again.";
const E3 = "That code didn't work. Check it and try again.";
const E4 = 'This code has expired. Send a new code.';
const E5 = 'Too many tries. Please wait a few minutes and try again.';

const NO_SESSION = { data: { user: null, session: null } };
const OK_SEND = { ...NO_SESSION, error: null };

function authError(name: string, message: string, status: number, code?: string) {
  return Object.assign(new Error(message), { name, status, code, __isAuthError: true });
}
const OTP_EXPIRED = () =>
  authError('AuthApiError', 'Token has expired or is invalid', 403, 'otp_expired');

// Captured before jest.useFakeTimers() replaces it.
const realSetImmediate = (globalThis as unknown as { setImmediate: (cb: () => void) => unknown })
  .setImmediate;

async function tick(ms: number) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

/**
 * Fires an event without awaiting the handler's own promise: RNTL v14's `fireEvent`
 * resolves with the handler's return value, so an async handler whose request is
 * pending on purpose (hang / "Sending…" cases) would never settle under fake timers.
 */
async function fire(event: Promise<unknown>) {
  event.catch(() => {});
  // Let fireEvent's own act() finish (one real macrotask) before the next act() starts.
  await new Promise<void>((resolve) => realSetImmediate(() => resolve()));
  await tick(0);
}

const codeField = () => screen.getByLabelText('6-digit code');

async function enterCode(code: string) {
  await fire(fireEvent.changeText(codeField(), code));
}

type Node = ReturnType<typeof screen.getByText> | null;

function liveRegionOf(node: Node): string | undefined {
  for (let n: Node = node; n; n = n.parent) {
    const live = n.props['aria-live'] ?? n.props.accessibilityLiveRegion;
    if (live) return live;
  }
  return undefined;
}

let focusSpy: jest.SpyInstance;

beforeEach(() => {
  jest.useFakeTimers();
  auth.signInWithOtp.mockReset();
  auth.verifyOtp.mockReset();
  focusSpy = jest.spyOn(TextInput.prototype as unknown as { focus: () => void }, 'focus');
  focusSpy.mockClear();
});

afterEach(() => {
  focusSpy.mockRestore();
  jest.clearAllTimers();
  jest.useRealTimers();
});

async function renderOtp(onChangeEmail = jest.fn()) {
  await render(<OtpScreen email={EMAIL} onChangeEmail={onChangeEmail} />);
  return { onChangeEmail };
}

describe('OTP screen layout (AC-35 unit part)', () => {
  it('shows the title, S2 with the email, the code field, Verify and Change email', async () => {
    await renderOtp();
    expect(screen.getByText('Enter your code')).toBeOnTheScreen();
    expect(screen.getByText(S2)).toBeOnTheScreen();
    expect(codeField()).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Verify' })).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Change email' })).toBeOnTheScreen();
  });

  it('the code field is one numeric one-time-code input of length 6', async () => {
    await renderOtp();
    const field = codeField();
    expect(field).toHaveProp('autoComplete', 'one-time-code');
    expect(field).toHaveProp('textContentType', 'oneTimeCode');
    expect(field).toHaveProp('maxLength', 6);
    expect(['number-pad', 'numeric']).toContain(field.props.keyboardType);
    expect(screen.getAllByLabelText('6-digit code')).toHaveLength(1);
  });

  it('"Change email" calls onChangeEmail', async () => {
    const { onChangeEmail } = await renderOtp();
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Change email' })));
    expect(onChangeEmail).toHaveBeenCalledTimes(1);
  });
});

describe('auto-submit at 6 digits', () => {
  it('does not verify with fewer than 6 digits', async () => {
    await renderOtp();
    await enterCode('12345');
    expect(auth.verifyOtp).not.toHaveBeenCalled();
  });

  it('verifies once with type email when the 6th digit arrives (also covers paste)', async () => {
    auth.verifyOtp.mockReturnValue(new Promise(() => {}));
    await renderOtp();
    await enterCode('123456');
    expect(auth.verifyOtp).toHaveBeenCalledTimes(1);
    expect(auth.verifyOtp).toHaveBeenCalledWith({ email: EMAIL, token: '123456', type: 'email' });
  });

  it('shows "Checking…" while verifying', async () => {
    auth.verifyOtp.mockReturnValue(new Promise(() => {}));
    await renderOtp();
    await enterCode('123456');
    expect(screen.getByText('Checking…')).toBeOnTheScreen();
  });

  it('shows no error when the code is accepted', async () => {
    auth.verifyOtp.mockResolvedValue({
      data: { user: { id: 'a0000000-0000-4000-8000-000000000001' }, session: { access_token: 'x' } },
      error: null,
    });
    await renderOtp();
    await enterCode('123456');
    await tick(0);
    for (const s of [C5, E2, E3, E4, E5]) expect(screen.queryByText(s)).not.toBeOnTheScreen();
  });
});

describe('AC-4 wrong code (C5 merged message)', () => {
  beforeEach(() => auth.verifyOtp.mockResolvedValue({ ...NO_SESSION, error: OTP_EXPIRED() }));

  it('shows the merged message, clears and refocuses the field, stays on OTP', async () => {
    await renderOtp();
    await enterCode('000000');

    const msg = await screen.findByText(C5);
    expect(msg).toBeOnTheScreen();
    expect(codeField()).toHaveDisplayValue('');
    const focusedLabels = focusSpy.mock.contexts.map(
      (c) => (c as { props?: { accessibilityLabel?: string } })?.props?.accessibilityLabel,
    );
    expect(focusedLabels).toContain('6-digit code');
    expect(screen.getByText('Enter your code')).toBeOnTheScreen();
    expect(screen.getByText(S2)).toBeOnTheScreen();
  });

  it('announces the message assertively (A11Y-2)', async () => {
    await renderOtp();
    await enterCode('000000');
    expect(liveRegionOf(await screen.findByText(C5))).toBe('assertive');
  });

  it('never shows the split E3/E4 strings', async () => {
    await renderOtp();
    await enterCode('000000');
    await screen.findByText(C5);
    expect(screen.queryByText(E3)).not.toBeOnTheScreen();
    expect(screen.queryByText(E4)).not.toBeOnTheScreen();
  });

  it('lets the user try another code after the error', async () => {
    await renderOtp();
    await enterCode('000000');
    await screen.findByText(C5);
    await enterCode('111111');
    expect(auth.verifyOtp).toHaveBeenCalledTimes(2);
    expect(auth.verifyOtp).toHaveBeenLastCalledWith({ email: EMAIL, token: '111111', type: 'email' });
  });
});

describe('AC-5 expired code (C5 merged message)', () => {
  beforeEach(() => auth.verifyOtp.mockResolvedValue({ ...NO_SESSION, error: OTP_EXPIRED() }));

  it('after the countdown, shows the merged message with "Send a new code" enabled', async () => {
    await renderOtp();
    await tick(60_000);
    await enterCode('123456');

    expect(await screen.findByText(C5)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Send a new code' })).toBeEnabled();
  });

  it('during the countdown, the error does not skip it (resend follows the 60 s rule)', async () => {
    await renderOtp();
    await tick(15_000);
    await enterCode('123456');

    expect(await screen.findByText(C5)).toBeOnTheScreen();
    expect(screen.getByText('Send a new code in 0:45')).toBeOnTheScreen();
    expect(
      screen.getByRole('button', { name: 'Send a new code, available in 45 seconds' }),
    ).toBeDisabled();
  });
});

describe('AC-6 resend countdown', () => {
  it('right after send, the button is disabled and counts down from 60 s', async () => {
    await renderOtp();
    expect(screen.getByText(/^Send a new code in (1:00|0:59)$/)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: /^Send a new code, available in (60|59) seconds$/ })).toBeDisabled();
  });

  it('reads 0:45 at 15 s with the spoken name "available in 45 seconds" (AC-35)', async () => {
    await renderOtp();
    await tick(15_000);
    expect(screen.getByText('Send a new code in 0:45')).toBeOnTheScreen();
    expect(
      screen.getByRole('button', { name: 'Send a new code, available in 45 seconds' }),
    ).toBeDisabled();
  });

  it('reads 0:01 at 59 s and is enabled as "Send a new code" at 60 s', async () => {
    await renderOtp();
    await tick(59_000);
    expect(screen.getByText('Send a new code in 0:01')).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Send a new code' })).not.toBeOnTheScreen();

    await tick(1_000);
    expect(screen.queryByText(/Send a new code in/)).not.toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Send a new code' })).toBeEnabled();
  });

  it('does not resend while counting down', async () => {
    await renderOtp();
    await tick(30_000);
    await fire(fireEvent.press(screen.getByRole('button', { name: /^Send a new code, available in/ })));
    expect(auth.signInWithOtp).not.toHaveBeenCalled();
  });

  it('at 0:00 it resends the same email once and restarts the countdown', async () => {
    auth.signInWithOtp.mockResolvedValue(OK_SEND);
    await renderOtp();
    await tick(60_000);

    await fire(fireEvent.press(screen.getByRole('button', { name: 'Send a new code' })));
    await tick(0);

    expect(auth.signInWithOtp).toHaveBeenCalledTimes(1);
    expect(auth.signInWithOtp).toHaveBeenCalledWith({
      email: EMAIL,
      options: { shouldCreateUser: true },
    });
    await tick(15_000);
    expect(screen.getByText('Send a new code in 0:45')).toBeOnTheScreen();
  });
});

describe('AC-7 rate-limited → E5, input kept', () => {
  it('on verify: E5, the code stays in the field, still on OTP', async () => {
    auth.verifyOtp.mockResolvedValue({
      ...NO_SESSION,
      error: authError('AuthApiError', 'Request rate limit reached', 429, 'over_request_rate_limit'),
    });
    await renderOtp();
    await enterCode('123456');

    expect(await screen.findByText(E5)).toBeOnTheScreen();
    expect(codeField()).toHaveDisplayValue('123456');
    expect(screen.getByText('Enter your code')).toBeOnTheScreen();
  });

  it('on resend: E5 and still on OTP', async () => {
    auth.signInWithOtp.mockResolvedValue({
      ...NO_SESSION,
      error: authError('AuthApiError', 'email rate limit exceeded', 429, 'over_email_send_rate_limit'),
    });
    await renderOtp();
    await tick(60_000);
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Send a new code' })));

    expect(await screen.findByText(E5)).toBeOnTheScreen();
    expect(screen.getByText('Enter your code')).toBeOnTheScreen();
  });
});

describe('AC-8 verify offline or timed out → E2 + "Try again", code kept', () => {
  it('shows E2 when the fetch rejects', async () => {
    auth.verifyOtp.mockRejectedValue(new TypeError('Network request failed'));
    await renderOtp();
    await enterCode('123456');

    expect(await screen.findByText(E2)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeOnTheScreen();
    expect(codeField()).toHaveDisplayValue('123456');
  });

  it('shows E2 after 10 s with no response, not before', async () => {
    auth.verifyOtp.mockReturnValue(new Promise(() => {}));
    await renderOtp();
    await enterCode('123456');

    await tick(9_999);
    expect(screen.queryByText(E2)).not.toBeOnTheScreen();
    await tick(1);
    expect(screen.getByText(E2)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeOnTheScreen();
    expect(codeField()).toHaveDisplayValue('123456');
  });

  it('"Try again" verifies the same code again', async () => {
    auth.verifyOtp
      .mockRejectedValueOnce(new TypeError('Network request failed'))
      .mockReturnValueOnce(new Promise(() => {}));
    await renderOtp();
    await enterCode('123456');

    await fire(fireEvent.press(await screen.findByRole('button', { name: 'Try again' })));

    expect(auth.verifyOtp).toHaveBeenCalledTimes(2);
    expect(auth.verifyOtp).toHaveBeenLastCalledWith({ email: EMAIL, token: '123456', type: 'email' });
  });
});
