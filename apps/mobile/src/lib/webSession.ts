/**
 * Limits for a browser sign-in: it ends after 7 days unused or 30 days in total. A browser keeps the
 * session in localStorage, so it must not live forever as it may on the owner's own phone.
 * This ends the session on an honest device; it cannot stop someone who copied the tokens. Production
 * also needs the same limits in Supabase Auth (Pro plan), which the server enforces.
 */
export const DAY_MS = 24 * 60 * 60 * 1000;
export const IDLE_LIMIT_MS = 7 * DAY_MS;
export const TOTAL_LIMIT_MS = 30 * DAY_MS;

const LAST_USED_KEY = 'aiba.web.lastUsed';
const WRITE_EVERY_MS = 60_000;

type Store = Pick<Storage, 'getItem' | 'setItem'>;

/** When this session was signed in (ms), from the token's `amr` claim; it survives token refreshes. */
export function signedInAt(accessToken: string): number | null {
  try {
    const part = accessToken.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
    const { amr } = JSON.parse(atob(part)) as { amr?: { timestamp?: unknown }[] };
    const times = (Array.isArray(amr) ? amr : [])
      .map((a) => a.timestamp)
      .filter((t): t is number => typeof t === 'number');
    return times.length > 0 ? Math.min(...times) * 1000 : null;
  } catch {
    return null;
  }
}

export type WebSessionLimits = {
  /** Record that the owner used the app. */
  touch(now: number): void;
  /** True when the session has reached a limit. */
  ended(accessToken: string, now: number): boolean;
};

export function createWebSessionLimits(store: Store): WebSessionLimits {
  // Kept in memory too, so blocked storage still gives a limit while the page is open.
  let lastUsed: number | null = null;

  const read = (): number | null => {
    try {
      const stored = Number(store.getItem(LAST_USED_KEY));
      if (stored > 0) return Math.max(stored, lastUsed ?? 0);
    } catch {
      // Storage blocked: use the in-memory time.
    }
    return lastUsed;
  };

  const touch = (now: number) => {
    if (lastUsed !== null && now - lastUsed < WRITE_EVERY_MS) return;
    lastUsed = now;
    try {
      store.setItem(LAST_USED_KEY, String(now));
    } catch {
      // Storage blocked: the in-memory time stands.
    }
  };

  return {
    touch,
    ended(accessToken, now) {
      const signedIn = signedInAt(accessToken);
      if (signedIn !== null && now - signedIn >= TOTAL_LIMIT_MS) return true;
      const used = Math.max(read() ?? 0, signedIn ?? 0);
      if (used === 0) {
        touch(now);
        return false;
      }
      return now - used >= IDLE_LIMIT_MS;
    },
  };
}
