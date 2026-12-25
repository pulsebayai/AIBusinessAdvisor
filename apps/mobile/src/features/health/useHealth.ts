import { toHealth, type Health, type HealthScoreRow, type HealthVitalRow } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { COULDNT_REFRESH_MS } from '../today/useTodayHeader';

export type UseHealth = { health: Health | null; loading: boolean };

/** Both of 05a's answers together, each with Today's 10 s limit. Never throws; nothing is logged. */
async function ask(businessId: string): Promise<Loaded<Health>> {
  try {
    const args = { p_business_id: businessId };
    const [vitals, score] = await Promise.all([
      withTimeout(Promise.resolve(supabase.rpc('health_vitals', args))),
      withTimeout(Promise.resolve(supabase.rpc('health_score', args))),
    ]);
    if (vitals.error || score.error || !Array.isArray(vitals.data) || !Array.isArray(score.data)) return { failed: true };
    return {
      value: toHealth(vitals.data as unknown as HealthVitalRow[], score.data as unknown as HealthScoreRow[]),
    };
  } catch {
    return { failed: true };
  }
}

/** One load: when the points do not give the score, one more try; a failed second try keeps the first answer. */
async function loadHealth(businessId: string): Promise<Loaded<Health>> {
  const first = await ask(businessId);
  if ('failed' in first || !first.value?.mismatch) return first;
  const second = await ask(businessId);
  return 'failed' in second ? first : second;
}

/** What one load gave: a value to show (null = nothing to show) or a failure. */
export type Loaded<T> = { value: T | null } | { failed: true };

/** The answer on screen: whose, what, and when it was asked for (a good answer is kept 10 minutes from then). */
type Shown<T> = { businessId: string; value: T | null; sentAt: number };

const expired = (sentAt: number, now: number) => now - sentAt >= COULDNT_REFRESH_MS;

export type KeptAnswer<T> = {
  /** The answer for this business: a value, null (nothing to show), or undefined (none yet, failed or dropped). */
  value: T | null | undefined;
  /** No load has settled yet for this business, refresh key and attempt. */
  loading: boolean;
  /** The last load failed, or the shown answer was dropped at 10 minutes. */
  failed: boolean;
  retry(): void;
  /**
   * Loads again without hiding what is shown. Resolves only when the load it started has settled (or a newer load that
   * overtook it): true for a good answer, false otherwise; false at once without a business, and on unmount.
   */
  reload(): Promise<boolean>;
};

/**
 * One answer of the server, kept as Today keeps its figures (05b, shared by the section and the vital page). Loads
 * when `businessId` is known and again whenever `refreshKey` (Today's `lastSuccessAt`) changes. A good answer is shown
 * until it is 10 minutes old (from when it was asked for), whether or not another load happens or fails, then dropped;
 * the age is also checked when the app comes back to the foreground, since timers do not run in the background. A
 * failed load keeps what is shown. A null `businessId` forgets the answer; another business gives nothing at once.
 * `load` must be stable (module level or memoised). Kept in memory only; never throws; nothing is logged.
 */
export function useKeptAnswer<T>(
  businessId: string | null,
  refreshKey: number | null,
  load: (businessId: string) => Promise<Loaded<T>>,
): KeptAnswer<T> {
  const [shown, setShown] = useState<Shown<T> | null>(null);
  const [settled, setSettled] = useState<{
    businessId: string;
    refreshKey: number | null;
    attempt: number;
    failed: boolean;
  } | null>(null);
  const [attempt, setAttempt] = useState(0);
  const [prevBusinessId, setPrevBusinessId] = useState(businessId);
  /** The attempt last asked for (ahead of `attempt` until React renders), and who waits for which attempt. */
  const asked = useRef(0);
  const waiting = useRef<{ attempt: number; resolve: (good: boolean) => void }[]>([]);
  const askable = useRef(businessId);
  useEffect(() => {
    askable.current = businessId;
  }, [businessId]);

  /** Settles every reload whose load is this attempt or an earlier one (a newer load overtakes the older). */
  const settle = useCallback((upTo: number, good: boolean) => {
    const done = waiting.current.filter((w) => w.attempt <= upTo);
    waiting.current = waiting.current.filter((w) => w.attempt > upTo);
    done.forEach((w) => w.resolve(good));
  }, []);

  // Nothing to ask: forget the kept answer, so it is not drawn again when the business is askable once more.
  if (prevBusinessId !== businessId) {
    setPrevBusinessId(businessId);
    if (!businessId && shown) setShown(null);
  }

  // Loads; a failed load keeps what is shown (its own expiry still applies).
  useEffect(() => {
    if (!businessId) {
      settle(Infinity, false);
      return;
    }
    let current = true;
    const sentAt = Date.now();
    void load(businessId).then((next) => {
      if (!current) return; // a newer load, another business or an unmount
      const failed = 'failed' in next;
      setSettled({ businessId, refreshKey, attempt, failed });
      if (!('failed' in next)) setShown({ businessId, value: next.value, sentAt });
      settle(attempt, !failed && next.value !== null);
    });
    return () => {
      current = false;
    };
  }, [businessId, refreshKey, attempt, load, settle]);

  // Unmounted: nobody is left to answer a reload.
  useEffect(() => () => settle(Infinity, false), [settle]);

  // Expiry of the shown answer: a timer, and a check when the app becomes active (native timers pause meanwhile).
  useEffect(() => {
    if (!shown || shown.value === null) return;
    const drop = () => {
      setShown(null);
      setSettled((s) => (s ? { ...s, failed: true } : s));
    };
    const timer = setTimeout(drop, Math.max(0, shown.sentAt + COULDNT_REFRESH_MS - Date.now()));
    const sub = AppState.addEventListener('change', (next) => {
      if (next === 'active' && expired(shown.sentAt, Date.now())) drop();
    });
    return () => {
      clearTimeout(timer);
      sub.remove();
    };
  }, [shown]);

  const retry = useCallback(() => {
    setSettled(null); // a failed retry shows the error, not what failed before
    asked.current += 1;
    setAttempt(asked.current);
  }, []);
  const reload = useCallback(
    () =>
      new Promise<boolean>((resolve) => {
        if (!askable.current) {
          resolve(false);
          return;
        }
        asked.current += 1;
        waiting.current.push({ attempt: asked.current, resolve });
        setAttempt(asked.current);
      }),
    [],
  );

  if (!businessId) return { value: undefined, loading: false, failed: false, retry, reload };
  const mine = settled?.businessId === businessId ? settled : null;
  return {
    value: shown?.businessId === businessId ? shown.value : undefined,
    loading: mine?.refreshKey !== refreshKey || mine.attempt !== attempt,
    failed: !!mine?.failed,
    retry,
    reload,
  };
}

/** The health section's answer for Today (05b), kept as `useKeptAnswer` keeps it. */
export function useHealth(businessId: string | null, refreshKey: number | null): UseHealth {
  const { value, loading } = useKeptAnswer(businessId, refreshKey, loadHealth);
  return { health: value ?? null, loading };
}
