/**
 * Step 8 — session, route guard, sign-out, expiry. AC-9, AC-15, AC-16.
 * Mocked Supabase client, mocked last-business store, and a tiny in-memory fake of
 * expo-router (path store + `router.replace`/`push` spies). Copy strings verbatim from
 * spec "Copy (exact strings)" (not imported from copy.ts on purpose).
 *
 * Contract used here (plan step 8):
 *   src/lib/session.tsx  — named `SessionProvider({ children })` and
 *     `useSession(): { status: 'loading'|'signedOut'|'signedIn'; session: Session|null;
 *                      notice: 'signedOut'|'expired'|null; signOut(): Promise<void> }`
 *     · restores the stored session with `supabase.auth.getSession()` and subscribes with
 *       `supabase.auth.onAuthStateChange` (subscribed on mount, unsubscribed on unmount)
 *     · `signOut` = `supabase.auth.signOut({ scope: 'local' })` in try/finally, then
 *       `lastBusiness.clear(<user id>)`; ends signed out with notice 'signedOut' even when
 *       the call rejects or returns `{ error }`
 *     · notice 'expired' when getSession reports a refresh-token error, or when a
 *       SIGNED_OUT event arrives that the app's own `signOut()` did not start
 *   src/navigation/AuthGate.tsx — named `AuthGate({ children })`, rendered inside
 *     `SessionProvider`; while loading shows "Loading" (spinner labelled "Loading" or the
 *     text); signed out off the sign-in route → `router.replace` to sign-in; signed in on
 *     the sign-in route → `router.replace('/')`; never `push`. It renders `children` for
 *     the route that matches the status.
 *   app/(auth)/sign-in.tsx — shows the session notice: 'signedOut' → S9, 'expired' → E8.
 */
import { Pressable, Text } from 'react-native';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react-native';
import { router, usePathname } from 'expo-router';

import SignInRoute from '../../app/(auth)/sign-in';
import { lastBusiness } from '../lib/lastBusiness';
import { SessionProvider, useSession } from '../lib/session';
import { supabase } from '../lib/supabase';
import { AuthGate } from './AuthGate';

jest.mock('../lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: jest.fn(),
      onAuthStateChange: jest.fn(),
      signOut: jest.fn(),
      signInWithOtp: jest.fn(),
      verifyOtp: jest.fn(),
    },
    rpc: jest.fn(),
    from: jest.fn(),
  },
}));

jest.mock('../lib/lastBusiness', () => ({
  lastBusiness: {
    get: jest.fn(async () => null),
    set: jest.fn(async () => undefined),
    clear: jest.fn(async () => undefined),
  },
  lastBusinessKey: (userId: string) => `aiba.lastBusinessId.${userId}`,
}));

/**
 * In-memory expo-router: one current path; `replace`/`push`/`navigate` change it.
 * Group segments are dropped ('/(auth)/sign-in' → '/sign-in', '/(app)' → '/').
 */
jest.mock('expo-router', () => {
  // eslint-disable-next-line @typescript-eslint/no-require-imports -- jest.mock factories cannot use import
  const React = require('react');
  let path = '/';
  const subs = new Set<() => void>();
  const setPath = (p: string) => {
    path = p;
    subs.forEach((fn) => fn());
  };
  const toPath = (href: unknown) => {
    const raw =
      typeof href === 'string' ? href : String((href as { pathname?: string })?.pathname ?? '');
    const p = raw.replace(/\/\([^)]+\)/g, '').replace(/\/+$/, '');
    return p === '' ? '/' : p;
  };
  const router = {
    replace: jest.fn((href: unknown) => setPath(toPath(href))),
    push: jest.fn((href: unknown) => setPath(toPath(href))),
    navigate: jest.fn((href: unknown) => setPath(toPath(href))),
    back: jest.fn(),
    canGoBack: jest.fn(() => false),
    dismissAll: jest.fn(),
  };
  const usePathname = () =>
    React.useSyncExternalStore(
      (cb: () => void) => {
        subs.add(cb);
        return () => subs.delete(cb);
      },
      () => path,
    );
  const useSegments = () => {
    const p = usePathname();
    return p === '/sign-in' ? ['(auth)', 'sign-in'] : ['(app)'];
  };
  function Redirect({ href }: { href: unknown }) {
    React.useEffect(() => {
      router.replace(href);
    }, [href]);
    return null;
  }
  return {
    router,
    useRouter: () => router,
    usePathname,
    useSegments,
    useRootNavigationState: () => ({ key: 'root', stale: false }),
    useLocalSearchParams: () => ({}),
    Redirect,
    Slot: () => null,
    __setPath: setPath,
  };
});

const { __setPath: setPath } = jest.requireMock('expo-router') as {
  __setPath: (p: string) => void;
};

type AuthCallback = (event: string, session: unknown) => void | Promise<void>;

const auth = supabase.auth as unknown as {
  getSession: jest.Mock;
  onAuthStateChange: jest.Mock;
  signOut: jest.Mock;
  signInWithOtp: jest.Mock;
  verifyOtp: jest.Mock;
};
const clearLastBusiness = lastBusiness.clear as jest.Mock;
const replace = router.replace as jest.Mock;
const push = router.push as jest.Mock;

const S9 = "You've signed out.";
const E8 = 'You were signed out for your security. Sign in again.';
const TODAY = 'TODAY-STUB';

// Synthetic session for the fixture owner (no real token material).
const OWNER_ID = '00000000-0000-4000-a000-000000000001';
const SESSION = {
  access_token: 'test-access-token',
  refresh_token: 'test-refresh-token',
  token_type: 'bearer',
  expires_in: 3600,
  expires_at: 4102444800,
  user: { id: OWNER_ID, email: 'owner@nexa.test', aud: 'authenticated' },
};

/** Shapes as supabase-js 2.x throws/returns them. */
function authError(name: string, message: string, status: number, code?: string) {
  return Object.assign(new Error(message), { name, status, code, __isAuthError: true });
}
const REFRESH_ERROR = () =>
  authError(
    'AuthApiError',
    'Invalid Refresh Token: Refresh Token Not Found',
    400,
    'refresh_token_not_found',
  );

let authCallback: AuthCallback | null;
const unsubscribe = jest.fn();

/** Emits an auth event the way supabase-js does (to every subscriber). */
async function emit(event: string, session: unknown) {
  await act(async () => {
    await authCallback?.(event, session);
  });
}

function deferred<T>() {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => {
    resolve = r;
  });
  return { promise, resolve };
}

/** Stand-in for Today: exposes the session's signOut (the ☰ menu is TodayScreen's job). */
function TodayStub() {
  const { signOut, session } = useSession();
  return (
    <>
      <Text>{TODAY}</Text>
      <Text>{session ? 'has-session' : 'no-session'}</Text>
      <Pressable accessibilityRole="button" accessibilityLabel="Sign out" onPress={() => void signOut()}>
        <Text>Sign out</Text>
      </Pressable>
    </>
  );
}

/** Route table: '/sign-in' → the real sign-in route; anything else → Today. */
function Routes() {
  const path = usePathname();
  return path === '/sign-in' ? <SignInRoute /> : <TodayStub />;
}

async function renderApp(startPath = '/') {
  setPath(startPath);
  await render(
    <SessionProvider>
      <AuthGate>
        <Routes />
      </AuthGate>
    </SessionProvider>,
  );
}

const isSignInHref = (h: unknown) => {
  const raw = typeof h === 'string' ? h : (h as { pathname?: string })?.pathname;
  return raw === '/sign-in' || raw === '/(auth)/sign-in';
};
const isTodayHref = (h: unknown) => {
  const raw = typeof h === 'string' ? h : (h as { pathname?: string })?.pathname;
  return raw === '/' || raw === '/(app)' || raw === '/(app)/';
};

const loadingShown = () =>
  screen.queryAllByLabelText('Loading').length + screen.queryAllByText('Loading').length > 0;

async function expectOnSignIn() {
  expect(await screen.findByText('Sign in')).toBeOnTheScreen();
  expect(screen.queryByText(TODAY)).not.toBeOnTheScreen();
}

async function expectOnToday() {
  expect(await screen.findByText(TODAY)).toBeOnTheScreen();
  expect(screen.queryByText('Sign in')).not.toBeOnTheScreen();
}

/**
 * Cold-start warm-up (CI fix, 2026-12-20). react-native exports its components through lazy
 * getters (e.g. ActivityIndicator ~0.75 s cold), and the first render also pulls in the sign-in
 * route's module graph. On a cold, 2-core runner with no transform cache this put the first
 * test at 3.8–5.2 s against Jest's 5 s limit. Rendering the loading state and the sign-in
 * route once here loads those modules before any test's clock starts; the hook gets its own
 * budget because it only loads modules, and the tests keep the default 5 s.
 */
beforeAll(async () => {
  auth.onAuthStateChange.mockImplementation((cb: AuthCallback) => {
    authCallback = cb;
    return { data: { subscription: { id: 'sub-1', callback: cb, unsubscribe } } };
  });
  const pending = deferred<unknown>();
  auth.getSession.mockReturnValue(pending.promise);
  await renderApp('/');
  await act(async () => {
    pending.resolve({ data: { session: null }, error: null });
  });
  await screen.findByText('Sign in');
  await act(async () => {
    screen.unmount();
  });
}, 60_000);

beforeEach(() => {
  jest.clearAllMocks();
  authCallback = null;
  auth.onAuthStateChange.mockImplementation((cb: AuthCallback) => {
    authCallback = cb;
    return { data: { subscription: { id: 'sub-1', callback: cb, unsubscribe } } };
  });
  auth.getSession.mockResolvedValue({ data: { session: null }, error: null });
  // Real `signOut({ scope: 'local' })` removes the session and emits SIGNED_OUT.
  auth.signOut.mockImplementation(async () => {
    await authCallback?.('SIGNED_OUT', null);
    return { error: null };
  });
});

describe('AC-9 route guard and session restore', () => {
  it('shows Loading (not Sign-in, not Today) while the stored session is being restored', async () => {
    const pending = deferred<unknown>();
    auth.getSession.mockReturnValue(pending.promise);
    await renderApp('/');

    expect(loadingShown()).toBe(true);
    expect(screen.queryByText(TODAY)).not.toBeOnTheScreen();
    expect(screen.queryByText('Sign in')).not.toBeOnTheScreen();

    await act(async () => {
      pending.resolve({ data: { session: null }, error: null });
    });
    await expectOnSignIn();
  });

  it('restores the session with auth.getSession() and subscribes to auth changes', async () => {
    await renderApp('/');
    await screen.findByText('Sign in');
    expect(auth.getSession).toHaveBeenCalled();
    expect(auth.onAuthStateChange).toHaveBeenCalledTimes(1);
  });

  it('signed out + open "/" (deep link) → Sign-in via router.replace, never Today', async () => {
    await renderApp('/');
    await expectOnSignIn();
    expect(replace.mock.calls.some(([h]) => isSignInHref(h))).toBe(true);
    expect(push).not.toHaveBeenCalled();
  });

  it('a plain signed-out launch shows neither S9 nor E8', async () => {
    await renderApp('/');
    await expectOnSignIn();
    expect(screen.queryByText(S9)).not.toBeOnTheScreen();
    expect(screen.queryByText(E8)).not.toBeOnTheScreen();
  });

  it('a stored session opens Today without Sign-in (reload keeps the session)', async () => {
    auth.getSession.mockResolvedValue({ data: { session: SESSION }, error: null });
    await renderApp('/');
    await expectOnToday();
    expect(screen.getByText('has-session')).toBeOnTheScreen();
    expect(replace.mock.calls.some(([h]) => isSignInHref(h))).toBe(false);
    expect(push).not.toHaveBeenCalled();
  });

  it('a stored session on the sign-in route is sent to Today with router.replace', async () => {
    auth.getSession.mockResolvedValue({ data: { session: SESSION }, error: null });
    await renderApp('/sign-in');
    await expectOnToday();
    expect(replace.mock.calls.some(([h]) => isTodayHref(h))).toBe(true);
    expect(push).not.toHaveBeenCalled();
  });

  it('a SIGNED_IN event (OTP verified) moves Sign-in → Today with router.replace', async () => {
    await renderApp('/');
    await expectOnSignIn();
    replace.mockClear();

    await emit('SIGNED_IN', SESSION);

    await expectOnToday();
    expect(replace.mock.calls.some(([h]) => isTodayHref(h))).toBe(true);
    expect(push).not.toHaveBeenCalled();
  });

  it('unsubscribes from auth changes on unmount', async () => {
    await renderApp('/');
    await screen.findByText('Sign in');
    await act(async () => {
      screen.unmount();
    });
    expect(unsubscribe).toHaveBeenCalled();
  });
});

describe('AC-15 sign-out', () => {
  async function signedInOnToday() {
    auth.getSession.mockResolvedValue({ data: { session: SESSION }, error: null });
    await renderApp('/');
    await expectOnToday();
    replace.mockClear();
  }

  async function pressSignOut() {
    await act(async () => {
      await fireEvent.press(screen.getByRole('button', { name: 'Sign out' }));
    });
  }

  async function expectSignedOutWithS9() {
    await expectOnSignIn();
    expect(await screen.findByText(S9)).toBeOnTheScreen();
    expect(screen.queryByText(E8)).not.toBeOnTheScreen();
    // Back must not return to Today: replace, never push.
    expect(replace.mock.calls.some(([h]) => isSignInHref(h))).toBe(true);
    expect(push).not.toHaveBeenCalled();
  }

  it("calls auth.signOut({ scope: 'local' }) once, clears the last business, lands on Sign-in with S9", async () => {
    await signedInOnToday();
    await pressSignOut();

    expect(auth.signOut).toHaveBeenCalledTimes(1);
    expect(auth.signOut).toHaveBeenCalledWith({ scope: 'local' });
    await waitFor(() => expect(clearLastBusiness).toHaveBeenCalledWith(OWNER_ID));
    await expectSignedOutWithS9();
  });

  it('still completes when auth.signOut rejects (network failure)', async () => {
    auth.signOut.mockRejectedValue(new TypeError('Network request failed'));
    await signedInOnToday();
    await pressSignOut();

    expect(auth.signOut).toHaveBeenCalledWith({ scope: 'local' });
    await waitFor(() => expect(clearLastBusiness).toHaveBeenCalledWith(OWNER_ID));
    await expectSignedOutWithS9();
  });

  it('still completes when auth.signOut returns { error } and emits no SIGNED_OUT', async () => {
    auth.signOut.mockResolvedValue({
      error: authError('AuthRetryableFetchError', 'Failed to fetch', 0),
    });
    await signedInOnToday();
    await pressSignOut();

    await waitFor(() => expect(clearLastBusiness).toHaveBeenCalledWith(OWNER_ID));
    await expectSignedOutWithS9();
  });
});

describe('AC-16 expired session that cannot refresh', () => {
  it('getSession returns a refresh-token error → Sign-in with E8 (not S9)', async () => {
    auth.getSession.mockResolvedValue({ data: { session: null }, error: REFRESH_ERROR() });
    await renderApp('/');
    await expectOnSignIn();
    expect(await screen.findByText(E8)).toBeOnTheScreen();
    expect(screen.queryByText(S9)).not.toBeOnTheScreen();
  });

  it('getSession rejects with a refresh-token error → Sign-in with E8', async () => {
    auth.getSession.mockRejectedValue(REFRESH_ERROR());
    await renderApp('/');
    await expectOnSignIn();
    expect(await screen.findByText(E8)).toBeOnTheScreen();
  });

  it('supabase drops the stored session on launch (SIGNED_OUT during restore) → Sign-in with E8', async () => {
    const pending = deferred<unknown>();
    auth.getSession.mockReturnValue(pending.promise);
    await renderApp('/');

    // supabase-js: _recoverAndRefresh fails the refresh, removes the session, emits SIGNED_OUT,
    // and getSession then resolves with no session and no error.
    await emit('SIGNED_OUT', null);
    await act(async () => {
      pending.resolve({ data: { session: null }, error: null });
    });

    await expectOnSignIn();
    expect(await screen.findByText(E8)).toBeOnTheScreen();
    expect(screen.queryByText(S9)).not.toBeOnTheScreen();
  });

  it('refresh fails on resume while on Today (SIGNED_OUT not started by the app) → Sign-in with E8', async () => {
    auth.getSession.mockResolvedValue({ data: { session: SESSION }, error: null });
    await renderApp('/');
    await expectOnToday();
    replace.mockClear();

    await emit('SIGNED_OUT', null);

    await expectOnSignIn();
    expect(await screen.findByText(E8)).toBeOnTheScreen();
    expect(screen.queryByText(S9)).not.toBeOnTheScreen();
    expect(replace.mock.calls.some(([h]) => isSignInHref(h))).toBe(true);
    expect(push).not.toHaveBeenCalled();
    expect(auth.signOut).not.toHaveBeenCalled();
  });
});
