import { toInsights, type InsightRow, type Insights } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { COULDNT_REFRESH_MS } from '../today/useTodayHeader';

type Loaded = { businessId: string; insights: Insights } | { businessId: string; failed: true };

export type UseInsights = {
  state: 'loading' | 'ready' | 'error';
  insights: Insights | null;
  /** Asks for the insights again now (the page's Try again). */
  retry(): void;
};

/** One answer of `metrics.insights`, with Today's 10 s limit. Never throws; nothing is logged. */
async function load(businessId: string): Promise<Loaded> {
  try {
    const { data, error } = await withTimeout(
      Promise.resolve(supabase.rpc('insights', { p_business_id: businessId })),
    );
    const insights = !error && Array.isArray(data) ? toInsights(data as InsightRow[]) : null;
    return insights ? { businessId, insights } : { businessId, failed: true };
  } catch {
    return { businessId, failed: true };
  }
}

/**
 * The insights of All insights (06c), with the dashboard's rules: loads when `businessId` is known and again whenever
 * `refreshKey` (Today's `lastSuccessAt`) changes; a failed refresh keeps a good answer until it is 10 minutes old;
 * another business, or an answer asked for an earlier one, is never shown. Kept in memory only.
 */
export function useInsights(businessId: string | null, refreshKey: number | null): UseInsights {
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const [attempt, setAttempt] = useState(0);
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
    lastGood.current = null;
    setLoaded(null);
    setAttempt((n) => n + 1);
  }, []);

  if (!businessId || !loaded || loaded.businessId !== businessId) return { state: 'loading', insights: null, retry };
  if ('failed' in loaded) return { state: 'error', insights: null, retry };
  return { state: 'ready', insights: loaded.insights, retry };
}
