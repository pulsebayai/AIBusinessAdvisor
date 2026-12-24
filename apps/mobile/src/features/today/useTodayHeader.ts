import {
  toTodayChecks,
  toTodayHeader,
  type TodayChecks,
  type TodayChecksRow,
  type TodayHeader,
  type TodayHeaderRow,
} from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';

import { lastBusiness } from '../../lib/lastBusiness';
import { withTimeout } from '../../lib/net';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';

export type TodayHeaderState = 'loading' | 'ready' | 'none' | 'denied' | 'error';

type Result = {
  state: TodayHeaderState;
  header?: TodayHeader;
  /** `today_checks` for the header's business (03); null when not loaded, failed or missing. */
  checks: TodayChecks | null;
};

export type UseTodayHeader = Result & {
  retry(): void;
  /** `Date.now()` when the last load that returned 'ready' was sent; null until one has. */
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

/**
 * Only `background` pauses polling; `active`, iOS `inactive` (Control Centre, app switcher) and
 * an unknown value (no native module, Jest) count as in the foreground.
 */
function isForeground(appState: unknown): boolean {
  return appState !== 'background';
}

/**
 * Loads the Today header from `rpc('today_header')` (FR-3, AC-3), with a 10 s timeout, and then,
 * for a `fresh` or `stale` header, the checks from `rpc('today_checks')` (03).
 * - ≥ 1 rows → row 0 (C1), stored as the last business — unless a stored id is missing from
 *   the rows (C4) → 'denied' (E7)
 * - 0 rows → 'denied' if a last business is stored (access removed, C4), else 'none' (S8)
 * - error / rejection / timeout → 'error' (E6); nothing from an earlier load is kept (AC-13)
 * After a ready header whose status is `fresh` or `stale`, the checks are loaded before the
 * result is returned (03 P5: one update per load, so the first load never flips F1 → F5).
 */
async function loadTodayHeader(userId: string): Promise<Result> {
  const stored = lastBusiness.get(userId).catch(() => null);
  try {
    const { data, error } = await withTimeout(Promise.resolve(supabase.rpc('today_header')));
    if (error) return { state: 'error', checks: null };
    const rows = (data ?? []) as TodayHeaderRow[];
    const storedId = await stored;
    if (rows.length === 0) return { state: storedId ? 'denied' : 'none', checks: null };
    if (storedId && !rows.some((r) => r.business_id === storedId)) {
      return { state: 'denied', checks: null };
    }
    const header = toTodayHeader(rows[0]);
    await lastBusiness.set(userId, header.businessId).catch(() => undefined);
    const checks =
      header.freshnessStatus === 'fresh' || header.freshnessStatus === 'stale'
        ? await loadTodayChecks(header.businessId)
        : null;
    return { state: 'ready', header, checks };
  } catch {
    return { state: 'error', checks: null };
  }
}

/**
 * `rpc('today_checks')` for one business (03), with the same 10 s timeout. The row whose
 * `business_id` matches is mapped as given; any error, rejection, timeout, non-array data or
 * missing row → null (row 9: F1/F2). Never throws, so the header load never fails because of
 * the checks (UX-AC-6).
 */
async function loadTodayChecks(businessId: string): Promise<TodayChecks | null> {
  try {
    const { data, error } = await withTimeout(
      Promise.resolve(supabase.rpc('today_checks', { p_business_id: businessId })),
    );
    if (error || !Array.isArray(data)) return null;
    const row = (data as TodayChecksRow[]).find((r) => r?.business_id === businessId);
    return row ? toTodayChecks(row) : null;
  } catch {
    return null;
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
  const [result, setResult] = useState<Result>({ state: 'loading', checks: null });
  const [attempt, setAttempt] = useState(0);
  const [lastSuccessAt, setLastSuccessAt] = useState<number | null>(null);
  const [couldntRefresh, setCouldntRefresh] = useState(false);
  const [active, setActive] = useState(() => isForeground(AppState.currentState));
  // Bumped when a silent refetch settles without a new result, so the "as of" day label is
  // re-computed (e.g. after IST midnight while offline).
  const [, setSettled] = useState(0);
  const lastSuccessRef = useRef<number | null>(null);
  // Silent refetch sequence: an answer older than one already settled is ignored.
  const seqRef = useRef(0);
  const settledSeqRef = useRef(0);
  // Set on `background`; a return to `active` from there may refetch (not from `inactive`).
  const wasBackgroundRef = useRef(!isForeground(AppState.currentState));
  // The current first-load cycle; a silent result from an ended cycle (unmount, Try again,
  // another user) is dropped.
  const cycle = useRef<{ alive: boolean }>({ alive: false });
  const readyRef = useRef(false);

  // Stamped with the time the request was sent, so a slow answer does not delay F4.
  const markSuccess = useCallback((at: number) => {
    lastSuccessRef.current = at;
    setLastSuccessAt(at);
    setCouldntRefresh(false);
  }, []);

  useEffect(() => {
    if (!userId) return;
    const current = { alive: true };
    cycle.current = current;
    const startedAt = Date.now();
    loadTodayHeader(userId).then((next) => {
      if (!current.alive) return;
      setResult(next);
      if (next.state === 'ready') markSuccess(startedAt);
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
    const seq = ++seqRef.current;
    const startedAt = Date.now();
    loadTodayHeader(userId).then((next) => {
      if (!current.alive || !readyRef.current) return;
      if (seq < settledSeqRef.current) return; // a newer refetch already settled
      settledSeqRef.current = seq;
      if (next.state === 'error') {
        const last = lastSuccessRef.current;
        if (last !== null && Date.now() - last >= COULDNT_REFRESH_MS) setCouldntRefresh(true);
        setSettled((n) => n + 1);
        return;
      }
      setResult(next);
      if (next.state === 'ready') markSuccess(startedAt);
    });
  }, [userId, markSuccess]);

  // Foreground tracking; on return from `background`, one refetch if the last success is
  // > 1 min old. `inactive` changes nothing.
  useEffect(() => {
    const sub = AppState.addEventListener('change', (next) => {
      setActive(isForeground(next));
      if (next === 'background') {
        wasBackgroundRef.current = true;
        return;
      }
      if (next !== 'active' || !wasBackgroundRef.current) return;
      wasBackgroundRef.current = false;
      const last = lastSuccessRef.current;
      if (
        readyRef.current &&
        last !== null &&
        Date.now() - last > FOREGROUND_REFETCH_MS
      ) {
        refetchSilently();
      }
    });
    return () => sub?.remove();
  }, [refetchSilently]);

  // Poll every 5 min while ready, mounted and not in the background.
  useEffect(() => {
    if (!ready || !active) return;
    const timer = setInterval(refetchSilently, POLL_MS);
    return () => clearInterval(timer);
  }, [ready, active, refetchSilently]);

  const retry = useCallback(() => {
    setResult({ state: 'loading', checks: null });
    setAttempt((n) => n + 1);
  }, []);

  return { ...result, retry, lastSuccessAt, couldntRefresh };
}
