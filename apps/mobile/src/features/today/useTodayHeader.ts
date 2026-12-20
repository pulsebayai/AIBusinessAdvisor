import { toTodayHeader, type TodayHeader, type TodayHeaderRow } from '@aiba/shared';
import { useCallback, useEffect, useState } from 'react';

import { lastBusiness } from '../../lib/lastBusiness';
import { withTimeout } from '../../lib/net';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';

export type TodayHeaderState = 'loading' | 'ready' | 'none' | 'denied' | 'error';

type Result = { state: TodayHeaderState; header?: TodayHeader };

export type UseTodayHeader = Result & { retry(): void };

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

export function useTodayHeader(): UseTodayHeader {
  const { session } = useSession();
  const userId = session?.user.id ?? null;
  const [result, setResult] = useState<Result>({ state: 'loading' });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    if (!userId) return;
    let alive = true;
    loadTodayHeader(userId).then((next) => {
      if (alive) setResult(next);
    });
    return () => {
      alive = false;
    };
  }, [userId, attempt]);

  const retry = useCallback(() => {
    setResult({ state: 'loading' });
    setAttempt((n) => n + 1);
  }, []);

  return { ...result, retry };
}
