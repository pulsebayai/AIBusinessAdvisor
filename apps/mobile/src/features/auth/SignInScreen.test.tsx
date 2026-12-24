/**
 * Step 7 — Sign-in (email) screen. AC-1, AC-2, AC-7 (request), AC-8 (request), AC-35 (unit).
 * Mocked Supabase client (`src/lib/supabase.ts` exports `supabase`), fake timers, copy
 * strings verbatim from spec "Copy (exact strings)" (not imported from copy.ts on purpose).
 *
 * Contract used here (plan step 7 + Decisions: OTP is a second step hosted by
 * app/(auth)/sign-in.tsx, email kept in local state):
 *   <SignInScreen initialEmail? onCodeSent={(email) => …} />   — named export
 *   <OtpScreen email onChangeEmail={() => …} />                 — named export
 */
import { useState } from 'react';
import { act, fireEvent, render, screen } from '@testing-library/react-native';

import { supabase } from '../../lib/supabase';
import { OtpScreen } from './OtpScreen';
import { SignInScreen } from './SignInScreen';

jest.mock('../../lib/supabase', () => ({
  supabase: { auth: { signInWithOtp: jest.fn(), verifyOtp: jest.fn() } },
}));

const auth = supabase.auth as unknown as { signInWithOtp: jest.Mock; verifyOtp: jest.Mock };

const S1 = "Enter your email. We'll send you a 6-digit code to sign in.";
const S2 = (email: string) =>
  `We sent a 6-digit code to ${email}. It can take a minute to arrive. Check your spam folder too.`;
const E1 = 'Enter a valid email, like name@business.com.';
const E2 = "Can't connect. Check your internet and try again.";
const E5 = 'Too many tries. Please wait a few minutes and try again.';

const FIXTURE_EMAIL = 'owner@nexa.test';
const UNKNOWN_EMAIL = 'someone-new@nexa.test';

const OK = { data: { user: null, session: null }, error: null };

/** An error shaped like supabase-js's AuthApiError / AuthRetryableFetchError. */
function authError(name: string, message: string, status: number, code?: string) {
  return Object.assign(new Error(message), { name, status, code, __isAuthError: true });
}

/** Test-only host mirroring app/(auth)/sign-in.tsx: step 1 email → step 2 OTP. */
function Host() {
  const [email, setEmail] = useState<string | null>(null);
  return email === null ? (
    <SignInScreen onCodeSent={setEmail} />
  ) : (
    <OtpScreen email={email} onChangeEmail={() => setEmail(null)} />
  );
}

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

async function submitEmail(email: string) {
  await fire(fireEvent.changeText(screen.getByLabelText('Email'), email));
  await fire(fireEvent.press(screen.getByRole('button', { name: 'Send code' })));
}

beforeEach(() => {
  jest.useFakeTimers();
  auth.signInWithOtp.mockReset();
  auth.verifyOtp.mockReset();
});

afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
});

describe('Sign-in screen layout (AC-35 unit part)', () => {
  it('shows the title, S1, an Email field and a "Send code" button', async () => {
    await render(<SignInScreen onCodeSent={jest.fn()} />);
    expect(screen.getByText('Sign in')).toBeOnTheScreen();
    expect(screen.getByText(S1)).toBeOnTheScreen();
    expect(screen.getByLabelText('Email')).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Send code' })).toBeEnabled();
  });

  it('the Email field is set up for email entry', async () => {
    await render(<SignInScreen onCodeSent={jest.fn()} />);
    const field = screen.getByLabelText('Email');
    expect(field).toHaveProp('keyboardType', 'email-address');
    expect(field).toHaveProp('autoComplete', 'email');
    expect(field).toHaveProp('autoCapitalize', 'none');
  });

  it('starts with initialEmail in the field (email kept after "Change email")', async () => {
    await render(<SignInScreen initialEmail={FIXTURE_EMAIL} onCodeSent={jest.fn()} />);
    expect(screen.getByLabelText('Email')).toHaveDisplayValue(FIXTURE_EMAIL);
  });
});

describe('AC-1 valid email → OTP step with S2, no account enumeration', () => {
  it('calls signInWithOtp once with shouldCreateUser: true and reports the email', async () => {
    auth.signInWithOtp.mockResolvedValue(OK);
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);

    expect(auth.signInWithOtp).toHaveBeenCalledTimes(1);
    expect(auth.signInWithOtp).toHaveBeenCalledWith({
      email: FIXTURE_EMAIL,
      options: { shouldCreateUser: true },
    });
    expect(onCodeSent).toHaveBeenCalledTimes(1);
    expect(onCodeSent).toHaveBeenCalledWith(FIXTURE_EMAIL);
  });

  it('shows "Sending…" on a disabled button while the request runs', async () => {
    auth.signInWithOtp.mockReturnValue(new Promise(() => {}));
    await render(<SignInScreen onCodeSent={jest.fn()} />);

    await submitEmail(FIXTURE_EMAIL);

    expect(screen.getByText('Sending…')).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: /Sending…|Send code/ })).toBeDisabled();
  });

  it('the host then shows the OTP step with S2 naming that email', async () => {
    auth.signInWithOtp.mockResolvedValue(OK);
    await render(<Host />);

    await submitEmail(FIXTURE_EMAIL);

    expect(await screen.findByText(S2(FIXTURE_EMAIL))).toBeOnTheScreen();
    expect(screen.getByText('Enter your code')).toBeOnTheScreen();
  });

  it('renders identical copy for a fixture email and an unknown email', async () => {
    auth.signInWithOtp.mockResolvedValue(OK);
    const snapshotFor = async (email: string) => {
      const view = await render(<Host />);
      await submitEmail(email);
      await screen.findByText(S2(email));
      const text = JSON.stringify(screen.toJSON()).split(email).join('{email}');
      await view.unmount();
      return text;
    };

    const known = await snapshotFor(FIXTURE_EMAIL);
    const unknown = await snapshotFor(UNKNOWN_EMAIL);

    expect(unknown).toEqual(known);
    expect(auth.signInWithOtp).toHaveBeenNthCalledWith(2, {
      email: UNKNOWN_EMAIL,
      options: { shouldCreateUser: true },
    });
  });
});

describe('AC-2 invalid email → E1, no request', () => {
  it.each(['', 'owner', 'owner@', '@nexa.test', 'owner.nexa.test', 'owner @nexa.test'])(
    'rejects %p without calling Supabase',
    async (bad) => {
      const onCodeSent = jest.fn();
      await render(<SignInScreen onCodeSent={onCodeSent} />);

      await submitEmail(bad);

      expect(screen.getByText(E1)).toBeOnTheScreen();
      expect(auth.signInWithOtp).not.toHaveBeenCalled();
      expect(onCodeSent).not.toHaveBeenCalled();
    },
  );
});

describe('AC-7 request rate-limited → E5, email kept', () => {
  it('shows E5 on a 429, keeps the email and stays on Sign-in', async () => {
    auth.signInWithOtp.mockResolvedValue({
      data: { user: null, session: null },
      error: authError('AuthApiError', 'email rate limit exceeded', 429, 'over_email_send_rate_limit'),
    });
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);

    expect(await screen.findByText(E5)).toBeOnTheScreen();
    expect(screen.getByLabelText('Email')).toHaveDisplayValue(FIXTURE_EMAIL);
    expect(onCodeSent).not.toHaveBeenCalled();
    expect(screen.getByRole('button', { name: 'Send code' })).toBeEnabled();
  });
});

describe('AC-8 request offline or timed out → E2 + "Try again", email kept', () => {
  it.each<[string, () => void]>([
    ['the fetch rejects', () => auth.signInWithOtp.mockRejectedValue(new TypeError('Network request failed'))],
    [
      'supabase-js returns AuthRetryableFetchError',
      () =>
        auth.signInWithOtp.mockResolvedValue({
          data: { user: null, session: null },
          error: authError('AuthRetryableFetchError', 'Failed to fetch', 0),
        }),
    ],
  ])('shows E2 when %s', async (_label, arrange) => {
    arrange();
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);

    expect(await screen.findByText(E2)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeOnTheScreen();
    expect(screen.getByLabelText('Email')).toHaveDisplayValue(FIXTURE_EMAIL);
    expect(onCodeSent).not.toHaveBeenCalled();
  });

  it('shows E2 after 10 s with no response, not before', async () => {
    auth.signInWithOtp.mockReturnValue(new Promise(() => {}));
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);
    await tick(9_999);
    expect(screen.queryByText(E2)).not.toBeOnTheScreen();

    await tick(1);
    expect(screen.getByText(E2)).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeOnTheScreen();
    expect(screen.getByLabelText('Email')).toHaveDisplayValue(FIXTURE_EMAIL);
    expect(onCodeSent).not.toHaveBeenCalled();
  });

  it('"Try again" resends the same email and proceeds once it succeeds', async () => {
    auth.signInWithOtp
      .mockRejectedValueOnce(new TypeError('Network request failed'))
      .mockResolvedValueOnce(OK);
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);
    await fire(fireEvent.press(await screen.findByRole('button', { name: 'Try again' })));

    expect(auth.signInWithOtp).toHaveBeenCalledTimes(2);
    expect(auth.signInWithOtp).toHaveBeenLastCalledWith({
      email: FIXTURE_EMAIL,
      options: { shouldCreateUser: true },
    });
    expect(onCodeSent).toHaveBeenCalledWith(FIXTURE_EMAIL);
  });
});

/**
 * Spec 01b A17 (A17-UX-1, -4, -5; A17-T1): a server failure on "Send code" shows E9, never E2.
 * auth-js throws `AuthRetryableFetchError` with status = HTTP status for 5xx; an
 * `AuthApiError`/500 is also covered. Copy verbatim from spec A17 (not imported from copy.ts).
 */
describe('A17 "Send code" server failure → E9 + "Try again", email kept', () => {
  const E9 = "We couldn't send the code right now. Try again in a minute.";

  type Node = ReturnType<typeof screen.getByText> | null;
  /**
   * The nearest ancestor with role `alert` (InlineAlert's View is not an accessibility element,
   * so RNTL's *ByRole cannot see it; the role prop is what screen readers get).
   */
  function alertOf(node: Node): Node {
    for (let n: Node = node; n; n = n.parent) {
      if (n.props.role === 'alert' || n.props.accessibilityRole === 'alert') return n;
    }
    return null;
  }

  it.each<[string, () => Error]>([
    ['AuthRetryableFetchError 500', () => authError('AuthRetryableFetchError', 'Internal Server Error', 500)],
    ['AuthApiError 500 unexpected_failure', () => authError('AuthApiError', 'x', 500, 'unexpected_failure')],
  ])('%s → E9 in role alert (polite, ⚠ + words), E2 absent, email kept', async (_label, make) => {
    auth.signInWithOtp.mockResolvedValue({ data: { user: null, session: null }, error: make() });
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);

    const message = await screen.findByText(E9);
    const alert = alertOf(message);
    expect(alert).not.toBeNull();
    expect(alertOf(screen.getByText('⚠', { includeHiddenElements: true }))).toBe(alert);
    expect(alert?.props['aria-live'] ?? alert?.props.accessibilityLiveRegion).toBe('polite');
    expect(screen.queryByText(E2)).not.toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeEnabled();
    expect(screen.getByLabelText('Email')).toHaveDisplayValue(FIXTURE_EMAIL);
    expect(onCodeSent).not.toHaveBeenCalled();
  });

  it.each<[string, () => Error]>([
    ['AuthRetryableFetchError 500', () => authError('AuthRetryableFetchError', 'Internal Server Error', 500)],
    ['AuthApiError 500 unexpected_failure', () => authError('AuthApiError', 'x', 500, 'unexpected_failure')],
  ])('%s: "Try again" re-sends the same email and proceeds once it succeeds', async (_label, make) => {
    auth.signInWithOtp
      .mockResolvedValueOnce({ data: { user: null, session: null }, error: make() })
      .mockResolvedValueOnce(OK);
    const onCodeSent = jest.fn();
    await render(<SignInScreen onCodeSent={onCodeSent} />);

    await submitEmail(FIXTURE_EMAIL);
    expect(await screen.findByText(E9)).toBeOnTheScreen();
    await fire(fireEvent.press(screen.getByRole('button', { name: 'Try again' })));

    expect(auth.signInWithOtp).toHaveBeenCalledTimes(2);
    expect(auth.signInWithOtp).toHaveBeenLastCalledWith({
      email: FIXTURE_EMAIL,
      options: { shouldCreateUser: true },
    });
    expect(onCodeSent).toHaveBeenCalledWith(FIXTURE_EMAIL);
  });

  it('A17-UX-5: a status-0 AuthRetryableFetchError still shows E2, not E9', async () => {
    auth.signInWithOtp.mockResolvedValue({
      data: { user: null, session: null },
      error: authError('AuthRetryableFetchError', 'Failed to fetch', 0),
    });
    await render(<SignInScreen onCodeSent={jest.fn()} />);

    await submitEmail(FIXTURE_EMAIL);

    expect(await screen.findByText(E2)).toBeOnTheScreen();
    expect(screen.queryByText(E9)).not.toBeOnTheScreen();
  });

  it('A17-UX-5: a 429 still shows E5, not E9', async () => {
    auth.signInWithOtp.mockResolvedValue({
      data: { user: null, session: null },
      error: authError('AuthApiError', 'email rate limit exceeded', 429, 'over_email_send_rate_limit'),
    });
    await render(<SignInScreen onCodeSent={jest.fn()} />);

    await submitEmail(FIXTURE_EMAIL);

    expect(await screen.findByText(E5)).toBeOnTheScreen();
    expect(screen.queryByText(E9)).not.toBeOnTheScreen();
  });
});
