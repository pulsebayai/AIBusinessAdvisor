import { toDashboard, type Dashboard, type DashboardRow } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { COULDNT_REFRESH_MS } from '../today/useTodayHeader';

type Loaded = { businessId: string; dashboard: Dashboard | null } | { businessId: string; failed: true };

export type UseDashboard = {
  /** `none` = the server gave no rows: not an owner or accountant of this business. */
  state: 'loading' | 'ready' | 'none' | 'error';
  dashboard: Dashboard | null;
  retry(): void;
};

async function load(businessId: string): Promise<Loaded> {
  try {
    const { data, error } = await withTimeout(
      Promise.resolve(supabase.rpc('classic_dashboard', { p_business_id: businessId })),
    );
    if (error || !Array.isArray(data)) return { businessId, failed: true };
    return { businessId, dashboard: toDashboard(data as DashboardRow[]) };
  } catch {
    return { businessId, failed: true };
  }
}

/**
 * The dashboard's figures (07 AC-12). Loads when `businessId` is known and again whenever `refreshKey` changes, which
 * is Today's `lastSuccessAt`, so both follow one refresh. A failed refresh keeps the figures until they are 10 minutes
 * old; then the error replaces them. Figures are kept in memory only.
 */
export function useDashboard(businessId: string | null, refreshKey: number | null): UseDashboard {
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const [attempt, setAttempt] = useState(0);
  /** The last answer shown, by the time it was asked for. */
  const lastGood = useRef<{ businessId: string; sentAt: number } | null>(null);

  useEffect(() => {
    if (!businessId) return;
    let current = true;
    let expiry: ReturnType<typeof setTimeout> | undefined;
    const sentAt = Date.now();
    void load(businessId).then((next) => {
      if (!current) return; // a newer request, another business or an unmount
      if (!('failed' in next)) {
        lastGood.current = { businessId, sentAt };
        setLoaded(next);
        return;
      }
      const good = lastGood.current;
      const left = good?.businessId === businessId ? good.sentAt + COULDNT_REFRESH_MS - Date.now() : 0;
      if (left > 0) expiry = setTimeout(() => setLoaded(next), left);
      else setLoaded(next);
    });
    return () => {
      current = false;
      clearTimeout(expiry);
    };
  }, [businessId, refreshKey, attempt]);

  const retry = useCallback(() => {
    lastGood.current = null; // a failed retry shows the error, not "loading"
    setLoaded(null);
    setAttempt((n) => n + 1);
  }, []);

  if (!loaded || loaded.businessId !== businessId) return { state: 'loading', dashboard: null, retry };
  if ('failed' in loaded) return { state: 'error', dashboard: null, retry };
  return { state: loaded.dashboard ? 'ready' : 'none', dashboard: loaded.dashboard, retry };
}
