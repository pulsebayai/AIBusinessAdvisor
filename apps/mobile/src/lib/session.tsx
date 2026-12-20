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

import { lastBusiness } from './lastBusiness';
import { supabase } from './supabase';

export type SessionStatus = 'loading' | 'signedOut' | 'signedIn';
/** Shown once on Sign-in: 'signedOut' → S9, 'expired' → E8. */
export type SessionNotice = 'signedOut' | 'expired' | null;

export type SessionValue = {
  status: SessionStatus;
  session: Session | null;
  notice: SessionNotice;
  signOut(): Promise<void>;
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

/**
 * Owns the auth session (FR-1, FR-2). Restores the stored session with `getSession()` and
 * follows `onAuthStateChange`. A SIGNED_OUT the app did not start (refresh failed on launch or
 * resume) ends signed out with notice 'expired' (AC-16). `signOut()` is local-scope and never
 * blocks: whatever the network does, the user ends signed out with notice 'signedOut' (AC-15).
 */
export function SessionProvider({ children }: { children: ReactNode }) {
  const [state, setState] = useState<State>({ status: 'loading', session: null, notice: null });
  const sessionRef = useRef<Session | null>(null);
  const signingOut = useRef<Promise<void> | null>(null);

  useEffect(() => {
    let alive = true;

    const signedIn = (session: Session) => {
      sessionRef.current = session;
      setState({ status: 'signedIn', session, notice: null });
    };
    const signedOut = (notice: SessionNotice) => {
      sessionRef.current = null;
      setState({ status: 'signedOut', session: null, notice });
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

    return () => {
      alive = false;
      data.subscription.unsubscribe();
    };
  }, []);

  const signOut = useCallback((): Promise<void> => {
    if (signingOut.current) return signingOut.current;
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

  const value = useMemo<SessionValue>(() => ({ ...state, signOut }), [state, signOut]);
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>;
}

export function useSession(): SessionValue {
  const value = useContext(SessionContext);
  if (!value) throw new Error('useSession must be used inside <SessionProvider>.');
  return value;
}
