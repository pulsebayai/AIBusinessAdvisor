import { toHealth, type Health, type HealthScoreRow, type HealthVitalRow } from '@aiba/shared';
import { useEffect, useRef, useState } from 'react';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { COULDNT_REFRESH_MS } from '../today/useTodayHeader';

type Answer = { health: Health | null } | { failed: true };

export type UseHealth = { health: Health | null; loading: boolean };

/** Both of 05a's answers together, each with Today's 10 s limit. Never throws; nothing is logged. */
async function ask(businessId: string): Promise<Answer> {
  try {
    const args = { p_business_id: businessId };
    const [vitals, score] = await Promise.all([
      withTimeout(Promise.resolve(supabase.rpc('health_vitals', args))),
      withTimeout(Promise.resolve(supabase.rpc('health_score', args))),
    ]);
    if (vitals.error || score.error || !Array.isArray(vitals.data) || !Array.isArray(score.data)) return { failed: true };
    return {
      health: toHealth(vitals.data as unknown as HealthVitalRow[], score.data as unknown as HealthScoreRow[]),
    };
  } catch {
    return { failed: true };
  }
}

/** One load: when the points do not give the score, one more try; a failed second try keeps the first answer. */
async function load(businessId: string): Promise<Answer> {
  const first = await ask(businessId);
  if ('failed' in first || !first.health?.mismatch) return first;
  const second = await ask(businessId);
  return 'failed' in second ? first : second;
}

/**
 * The health section's answer for Today (05b). Loads when `businessId` is known and again whenever `refreshKey`
 * (Today's `lastSuccessAt`) changes. A failed load keeps the last answer until it is 10 minutes old (from when it was
 * asked for), then gives null; another business gives null at once. Kept in memory only.
 */
export function useHealth(businessId: string | null, refreshKey: number | null): UseHealth {
  const [shown, setShown] = useState<{ businessId: string; health: Health | null } | null>(null);
  const [settled, setSettled] = useState<{ businessId: string; refreshKey: number | null } | null>(null);
  const lastGood = useRef<{ businessId: string; sentAt: number } | null>(null);

  useEffect(() => {
    if (!businessId) return;
    let current = true;
    let expiry: ReturnType<typeof setTimeout> | undefined;
    const sentAt = Date.now();
    void load(businessId).then((next) => {
      if (!current) return; // a newer load, another business or an unmount
      setSettled({ businessId, refreshKey });
      if (!('failed' in next)) {
        lastGood.current = { businessId, sentAt };
        setShown({ businessId, health: next.health });
        return;
      }
      const good = lastGood.current;
      const left = good?.businessId === businessId ? good.sentAt + COULDNT_REFRESH_MS - Date.now() : 0;
      const drop = () => setShown({ businessId, health: null });
      if (left > 0) expiry = setTimeout(drop, left);
      else drop();
    });
    return () => {
      current = false;
      clearTimeout(expiry);
    };
  }, [businessId, refreshKey]);

  if (!businessId) return { health: null, loading: false };
  const health = shown?.businessId === businessId ? shown.health : null;
  const loading = settled?.businessId !== businessId || settled.refreshKey !== refreshKey;
  return { health, loading };
}
