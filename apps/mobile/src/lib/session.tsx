import type { Session } from '@supabase/supabase-js';
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react';
import { Platform } from 'react-native';

import { lastBusiness } from './lastBusiness';
import { supabase } from './supabase';
import { createWebSessionLimits } from './webSession';

export type SessionStatus = 'loading' | 'signedOut' | 'signedIn';
/** Shown once on Sign-in: 'signedOut' → S9, 'expired' → E8. */
export type SessionNotice = 'signedOut' | 'expired' | null;

export type SessionValue = {
  status: SessionStatus;
  session: Session | null;
  notice: SessionNotice;
  signOut(): Promise<void>;
  /** Ends every session of this account. False = the server could not be told; still signed in. */
  signOutEverywhere(): Promise<boolean>;
};

type State = Pick<SessionValue, 'status' | 'session' | 'notice'>;

const SessionContext = createContext<SessionValue | null>(null);

/**
 * AC-16: `createClient` starts restoring the stored session as soon as `./supabase` is imported.
 * When the refresh token is dead it removes the session and emits SIGNED_OUT before any
 * component has mounted, and `getSession()` then resolves with no session and no error. This
 * listener is registered at import (before the first render, while the restore is still
 * pending) so that drop is remembered and the provider can show E8 instead of a plain launch.
 */
let restoreDropped = false;
let watchingRestore = true;
supabase.auth.onAuthStateChange?.((event) => {
  if (watchingRestore && event === 'SIGNED_OUT') restoreDropped = true;
});

/** Web only: a browser sign-in ends after 7 days unused or 30 days in total (webSession.ts). */
const webLimits =
  Platform.OS === 'web'
    ? createWebSessionLimits({
        // Read on each call: a browser that blocks storage throws here, which webSession.ts handles.
        getItem: (key) => window.localStorage.getItem(key),
        setItem: (key, value) => window.localStorage.setItem(key, value),
      })
    : null;
const CHECK_EVERY_MS = 60_000;
const USE_EVENTS = ['pointerdown', 'keydown', 'visibilitychange'] as const;

/**
 * Owns the auth session (FR-1, FR-2). Restores the stored session with `getSession()` and
 * follows `onAuthStateChange`. A SIGNED_OUT the app did not start (refresh failed on launch or
 * resume) ends signed out with notice 'expired' (AC-16). `signOut()` is local-scope and never
 * blocks: whatever the network does, the user ends signed out with notice 'signedOut' (AC-15).
 */
export function SessionProvider({ children }: { children: ReactNode }) {
  const [state, setState] = useState<State>({ status: 'loading', session: null, notice: null });
  const sessionRef = useRef<Session | null>(null);
  const signingOut = useRef<Promise<unknown> | null>(null);

  useEffect(() => {
    let alive = true;
    // Opening the app counts as use once; later token refreshes in an idle tab do not.
    let opened = false;

    const signedIn = (session: Session) => {
      if (webLimits?.ended(session.access_token, Date.now())) {
        endAtLimit();
        return;
      }
      sessionRef.current = session;
      if (webLimits && document.visibilityState === 'visible' && !opened) {
        opened = true;
        webLimits.touch(Date.now());
      }
      setState({ status: 'signedIn', session, notice: null });
    };
    const signedOut = (notice: SessionNotice) => {
      sessionRef.current = null;
      setState({ status: 'signedOut', session: null, notice });
    };
    // Deferred: auth-js holds its lock while it notifies listeners, so signing out inside one hangs.
    const endAtLimit = () => {
      signedOut('expired');
      setTimeout(() => void supabase.auth.signOut({ scope: 'local' }).catch(() => undefined), 0);
    };

    // Subscribe first, so a SIGNED_OUT emitted while the session is restored is seen.
    const { data } = supabase.auth.onAuthStateChange((event, session) => {
      if (!alive) return;
      if (event === 'SIGNED_OUT') {
        // Our own signOut() sets the outcome itself (S9).
        if (!signingOut.current) signedOut('expired');
        return;
      }
      if (session) signedIn(session);
    });

    supabase.auth
      .getSession()
      .then(
        ({ data: restored, error }) => {
          // The launch restore has settled; later SIGNED_OUTs reach the listener above.
          const dropped = restoreDropped;
          watchingRestore = false;
          restoreDropped = false;
          if (!alive) return;
          if (restored.session) {
            signedIn(restored.session);
          } else if (error || dropped) {
            signedOut('expired');
          } else {
            // Keep 'expired' if the library already dropped a dead session (SIGNED_OUT above).
            sessionRef.current = null;
            setState((prev) => ({
              status: 'signedOut',
              session: null,
              notice: prev.status === 'signedOut' ? prev.notice : null,
            }));
          }
        },
        () => {
          if (alive) signedOut('expired');
        },
      );

    // Web: check the limits before counting this as use, so coming back too late ends the session.
    const checkLimit = () => {
      const current = sessionRef.current;
      if (current && webLimits?.ended(current.access_token, Date.now())) endAtLimit();
    };
    const used = () => {
      if (document.visibilityState !== 'visible') return;
      checkLimit();
      if (sessionRef.current) webLimits?.touch(Date.now());
    };
    const timer = webLimits ? setInterval(checkLimit, CHECK_EVERY_MS) : undefined;
    if (webLimits) {
      for (const e of USE_EVENTS) document.addEventListener(e, used);
    }

    return () => {
      alive = false;
      data.subscription.unsubscribe();
      if (webLimits) {
        clearInterval(timer);
        for (const e of USE_EVENTS) document.removeEventListener(e, used);
      }
    };
  }, []);

  const signOut = useCallback((): Promise<void> => {
    if (signingOut.current) return signingOut.current.then(() => undefined);
    const userId = sessionRef.current?.user.id ?? null;
    const run = (async () => {
      try {
        await supabase.auth.signOut({ scope: 'local' });
      } catch {
        // Network failure: the local session is still cleared below (sign-out never blocks).
      } finally {
        if (userId) {
          try {
            await lastBusiness.clear(userId);
          } catch {
            // Storage failure must not keep the user signed in.
          }
        }
        sessionRef.current = null;
        setState({ status: 'signedOut', session: null, notice: 'signedOut' });
        signingOut.current = null;
      }
    })();
    signingOut.current = run;
    return run;
  }, []);

  // `global` revokes every refresh token; auth-js clears this device only once the server has agreed.
  // Other devices stop at their next token refresh (up to an hour).
  const signOutEverywhere = useCallback(async (): Promise<boolean> => {
    if (signingOut.current) return false;
    const userId = sessionRef.current?.user.id ?? null;
    const run = (async () => {
      try {
        const { error } = await supabase.auth.signOut({ scope: 'global' });
        if (error) return false;
        if (userId) await lastBusiness.clear(userId).catch(() => undefined);
        sessionRef.current = null;
        setState({ status: 'signedOut', session: null, notice: 'signedOut' });
        return true;
      } catch {
        return false;
      } finally {
        signingOut.current = null;
      }
    })();
    signingOut.current = run;
    return run;
  }, []);

  const value = useMemo<SessionValue>(
    () => ({ ...state, signOut, signOutEverywhere }),
    [state, signOut, signOutEverywhere],
  );
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>;
}

export function useSession(): SessionValue {
  const value = useContext(SessionContext);
  if (!value) throw new Error('useSession must be used inside <SessionProvider>.');
  return value;
}
