import { toVitalDetail, type VitalDetail, type VitalKey } from '@aiba/shared';
import { useCallback } from 'react';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { useKeptAnswer, type Loaded } from './useHealth';

/** Waits for one of the page's calls, 10 s at most. Gives the server's error code only: a message could name something. */
export async function settle(
  request: PromiseLike<{ data: unknown; error: { code?: string } | null }>,
): Promise<{ data: unknown; code: string | null }> {
  const { data, error } = await withTimeout(Promise.resolve(request));
  return { data, code: error ? (error.code ?? '') : null };
}

export type UseVital = {
  /** `none` = the server gave null: not an owner or accountant of this business. */
  state: 'loading' | 'ready' | 'none' | 'error';
  detail: VitalDetail | null;
  retry(): void;
  /** Resolves when its own load settles: true for a good answer (fix A). */
  reload(): Promise<boolean>;
};

/** A malformed answer is a failure, never shown. */
async function loadDetail(businessId: string, key: VitalKey): Promise<Loaded<VitalDetail>> {
  try {
    const { data, code } = await settle(supabase.rpc('health_detail', { p_business_id: businessId, p_vital: key }));
    if (code !== null) return { failed: true };
    if (data === null) return { value: null };
    const detail = toVitalDetail(data, key);
    return detail ? { value: detail } : { failed: true };
  } catch {
    return { failed: true };
  }
}

/**
 * One vital's page (05b PR-C): `health_detail`, kept, refreshed, dropped at 10 minutes and forgotten exactly as the
 * Today section's answer (`useKeptAnswer`).
 */
export function useVital(businessId: string | null, key: VitalKey, refreshKey: number | null): UseVital {
  const load = useCallback((id: string) => loadDetail(id, key), [key]);
  const kept = useKeptAnswer(businessId, refreshKey, load);
  const { failed, retry, reload } = kept;
  // An answer for another vital (the address changed on the same screen) is not this page's.
  const value = kept.value && kept.value.vital.key !== key ? undefined : kept.value;
  let state: UseVital['state'];
  if (value) state = 'ready';
  else if (value === null) state = 'none';
  else state = failed ? 'error' : 'loading';
  return { state, detail: value ?? null, retry, reload };
}
