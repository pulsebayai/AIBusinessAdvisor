import { toHealth, type Health, type HealthScoreRow, type HealthVitalRow } from '@aiba/shared';
import { useEffect, useState } from 'react';
import { AppState } from 'react-native';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { COULDNT_REFRESH_MS } from '../today/useTodayHeader';

type Answer = { health: Health | null } | { failed: true };

/** The answer on screen: whose, what, and when it was asked for (a good answer is kept 10 minutes from then). */
type Shown = { businessId: string; health: Health | null; sentAt: number };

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

const expired = (shown: Shown, now: number) => now - shown.sentAt >= COULDNT_REFRESH_MS;

/**
 * The health section's answer for Today (05b). Loads when `businessId` is known and again whenever `refreshKey`
 * (Today's `lastSuccessAt`) changes. A good answer is shown until it is 10 minutes old (from when it was asked for),
 * whether or not another load happens or fails, then null; the age is also checked when the app comes back to the
 * foreground, since timers do not run in the background. A null `businessId` forgets the answer; another business
 * gives null at once. Kept in memory only.
 */
export function useHealth(businessId: string | null, refreshKey: number | null): UseHealth {
  const [shown, setShown] = useState<Shown | null>(null);
  const [settled, setSettled] = useState<{ businessId: string; refreshKey: number | null } | null>(null);
  const [prevBusinessId, setPrevBusinessId] = useState(businessId);

  // Nothing to ask: forget the kept answer, so it is not drawn again when the business is askable once more.
  if (prevBusinessId !== businessId) {
    setPrevBusinessId(businessId);
    if (!businessId && shown) setShown(null);
  }

  // Loads; a failed load keeps what is shown (its own expiry still applies).
  useEffect(() => {
    if (!businessId) return;
    let current = true;
    const sentAt = Date.now();
    void load(businessId).then((next) => {
      if (!current) return; // a newer load, another business or an unmount
      setSettled({ businessId, refreshKey });
      if (!('failed' in next)) setShown({ businessId, health: next.health, sentAt });
    });
    return () => {
      current = false;
    };
  }, [businessId, refreshKey]);

  // Expiry of the shown answer: a timer, and a check when the app becomes active (native timers pause meanwhile).
  useEffect(() => {
    if (!shown?.health) return;
    const drop = () => setShown(null);
    const timer = setTimeout(drop, Math.max(0, shown.sentAt + COULDNT_REFRESH_MS - Date.now()));
    const sub = AppState.addEventListener('change', (next) => {
      if (next === 'active' && expired(shown, Date.now())) drop();
    });
    return () => {
      clearTimeout(timer);
      sub.remove();
    };
  }, [shown]);

  if (!businessId) return { health: null, loading: false };
  const health = shown?.businessId === businessId ? shown.health : null;
  const loading = settled?.businessId !== businessId || settled.refreshKey !== refreshKey;
  return { health, loading };
}
