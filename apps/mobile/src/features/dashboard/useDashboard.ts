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
  const lastSuccess = useRef(0);

  useEffect(() => {
    if (!businessId) return;
    let current = true;
    const sentAt = Date.now();
    void load(businessId).then((next) => {
      if (!current) return; // a newer request, another business or an unmount
      if (!('failed' in next)) lastSuccess.current = sentAt;
      setLoaded((previous) => {
        const keep =
          'failed' in next &&
          previous !== null &&
          !('failed' in previous) &&
          previous.businessId === businessId &&
          Date.now() - lastSuccess.current < COULDNT_REFRESH_MS;
        return keep ? previous : next;
      });
    });
    return () => {
      current = false;
    };
  }, [businessId, refreshKey, attempt]);

  const retry = useCallback(() => {
    setLoaded(null);
    setAttempt((n) => n + 1);
  }, []);

  if (!loaded || loaded.businessId !== businessId) return { state: 'loading', dashboard: null, retry };
  if ('failed' in loaded) return { state: 'error', dashboard: null, retry };
  return { state: loaded.dashboard ? 'ready' : 'none', dashboard: loaded.dashboard, retry };
}
