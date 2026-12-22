import { toTodayHeader, type TodayHeader, type TodayHeaderRow } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { withTimeout } from '../../lib/net';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';

export type TodayHeaderState = 'loading' | 'ready' | 'none' | 'denied' | 'error';

type Result = { state: TodayHeaderState; header?: TodayHeader };

export type UseTodayHeader = Result & {
  retry(): void;
  /** `Date.now()` of the last load that returned 'ready'; null until one has. */
  lastSuccessAt: number | null;
  /** A silent refetch failed and the last success is ≥ 10 min old (F4). */
  couldntRefresh: boolean;
};

/** Silent refetch cadence while Today is open and the app is active (= the pull cadence). */
export const POLL_MS = 300_000;
/** On return to the foreground, refetch if the last success is older than this. */
export const FOREGROUND_REFETCH_MS = 60_000;
/** A failed silent refetch shows F4 once the last success is at least this old. */
export const COULDNT_REFRESH_MS = 600_000;

/** react-native's AppState; an unknown value (no native module, Jest) counts as active. */
function isActive(appState: unknown): boolean {
  return typeof appState !== 'string' || appState === 'active';
}

/**
 * Loads the Today header from `rpc('today_header')` only (FR-3, AC-3), with a 10 s timeout.
 * - ≥ 1 rows → row 0 (C1), stored as the last business — unless a stored id is missing from
 *   the rows (C4) → 'denied' (E7)
 * - 0 rows → 'denied' if a last business is stored (access removed, C4), else 'none' (S8)
 * - error / rejection / timeout → 'error' (E6); nothing from an earlier load is kept (AC-13)
 */
async function loadTodayHeader(userId: string): Promise<Result> {
  const stored = lastBusiness.get(userId).catch(() => null);
  try {
    const { data, error } = await withTimeout(Promise.resolve(supabase.rpc('today_header')));
    if (error) return { state: 'error' };
    const rows = (data ?? []) as TodayHeaderRow[];
    const storedId = await stored;
    if (rows.length === 0) return { state: storedId ? 'denied' : 'none' };
    if (storedId && !rows.some((r) => r.business_id === storedId)) return { state: 'denied' };
    const header = toTodayHeader(rows[0]);
    await lastBusiness.set(userId, header.businessId).catch(() => undefined);
    return { state: 'ready', header };
  } catch {
    return { state: 'error' };
  }
}

/**
 * First load and "Try again" as in 01a. Once 'ready', refetches silently (02 spec "Refresh
 * behaviour"): every 5 min while mounted and the app is active, and on return to the
 * foreground if the last success is > 1 min old. A silent refetch never shows loading or E6:
 * on failure the header stays and `couldntRefresh` turns on once the last success is ≥ 10 min
 * old; a success replaces the result (0 rows / missing business → E7 as in 01a).
 */
export function useTodayHeader(): UseTodayHeader {
  const { session } = useSession();
  const userId = session?.user.id ?? null;
  const [result, setResult] = useState<Result>({ state: 'loading' });
  const [attempt, setAttempt] = useState(0);
  const [lastSuccessAt, setLastSuccessAt] = useState<number | null>(null);
  const [couldntRefresh, setCouldntRefresh] = useState(false);
  const [active, setActive] = useState(() => isActive(AppState.currentState));
  const lastSuccessRef = useRef<number | null>(null);
  // The current first-load cycle; a silent result from an ended cycle (unmount, Try again,
  // another user) is dropped.
  const cycle = useRef<{ alive: boolean }>({ alive: false });
  const readyRef = useRef(false);

  const markSuccess = useCallback(() => {
    const at = Date.now();
    lastSuccessRef.current = at;
    setLastSuccessAt(at);
    setCouldntRefresh(false);
  }, []);

  useEffect(() => {
    if (!userId) return;
    const current = { alive: true };
    cycle.current = current;
    loadTodayHeader(userId).then((next) => {
      if (!current.alive) return;
      setResult(next);
      if (next.state === 'ready') markSuccess();
    });
    return () => {
      current.alive = false;
    };
  }, [userId, attempt, markSuccess]);

  const ready = result.state === 'ready';
  useEffect(() => {
    readyRef.current = ready;
  }, [ready]);

  const refetchSilently = useCallback(() => {
    if (!userId) return;
    const current = cycle.current;
    loadTodayHeader(userId).then((next) => {
      if (!current.alive || !readyRef.current) return;
      if (next.state === 'error') {
        const last = lastSuccessRef.current;
        if (last !== null && Date.now() - last >= COULDNT_REFRESH_MS) setCouldntRefresh(true);
        return;
      }
      setResult(next);
      if (next.state === 'ready') markSuccess();
    });
  }, [userId, markSuccess]);

  // Foreground tracking; on return, one refetch if the last success is > 1 min old.
  useEffect(() => {
    const sub = AppState.addEventListener('change', (next) => {
      const nowActive = isActive(next);
      setActive(nowActive);
      const last = lastSuccessRef.current;
      if (
        nowActive &&
        readyRef.current &&
        last !== null &&
        Date.now() - last > FOREGROUND_REFETCH_MS
      ) {
        refetchSilently();
      }
    });
    return () => sub?.remove();
  }, [refetchSilently]);

  // Poll every 5 min while ready, mounted and active.
  useEffect(() => {
    if (!ready || !active) return;
    const timer = setInterval(refetchSilently, POLL_MS);
    return () => clearInterval(timer);
  }, [ready, active, refetchSilently]);

  const retry = useCallback(() => {
    setResult({ state: 'loading' });
    setAttempt((n) => n + 1);
  }, []);

  return { ...result, retry, lastSuccessAt, couldntRefresh };
}
