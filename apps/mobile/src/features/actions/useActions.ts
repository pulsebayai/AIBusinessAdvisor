import { toActions, type ActionRow, type Actions } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';

import { reportFigureLooksWrong } from '../../lib/figureReport';
import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { COULDNT_REFRESH_MS } from '../today/useTodayHeader';

export type TapKind = 'done' | 'dismiss' | 'undo';
export type DismissReason = 'already_handled' | 'not_relevant' | 'figure_looks_wrong';
/** Card id → up to two of the largest names behind its amount (from `action_why`). */
export type Largest = Record<string, { name: string; amount: number }[]>;
export type TapFailure = { id: string; why: 'failed' | 'too_late' };

export type UseActions = {
  actions: Actions | null;
  largest: Largest;
  /** The IST day the cards were read for (YYYY-MM-DD). */
  today: string;
  loading: boolean;
  tap: (id: string, tap: TapKind, reason?: DismissReason) => Promise<void>;
  /** Id of the card whose tap is being saved. */
  saving: string | null;
  failed: TapFailure | null;
  /** Asks for the cards again now (the "Why?" page's Try again and its one re-check of rows that do not add up). */
  reload: () => Promise<'shown' | 'failed' | 'stale'>;
};

/** The answer on screen: whose, what, and when it was asked for (a good answer is kept 10 minutes from then). */
type Shown = { businessId: string; actions: Actions | null; largest: Largest; today: string; sentAt: number };

const IST_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;
const BUSY = '55P03';
const TOO_LATE = 'AIB61';
const CHANGED = 'AIB62';
const RETRY_MS = 1_000;
const TRIES = 3;

/** Today's date in India, YYYY-MM-DD. */
export const istToday = (ms = Date.now()) => new Date(ms + IST_OFFSET_MS).toISOString().slice(0, 10);

type Res = { data: unknown; error: { code?: string } | null };
const rpc = (fn: string, args: Record<string, unknown>) =>
  withTimeout(Promise.resolve(supabase.rpc(fn as never, args as never) as unknown as Promise<Res>));

/** One answer of `metrics.actions`, with Today's 10 s limit. Never throws; nothing is logged. */
async function ask(businessId: string, today: string): Promise<{ actions: Actions | null } | { failed: true }> {
  try {
    const res = await rpc('actions', { p_business_id: businessId });
    if (res.error || !Array.isArray(res.data)) return { failed: true };
    return { actions: toActions(res.data as ActionRow[], today) };
  } catch {
    return { failed: true };
  }
}

/**
 * The two largest names of each open card whose figure is shown; only amounts above 0 (an improved item or a credit
 * is left out). A failed request leaves that card without names.
 */
async function namesOf(actions: Actions | null): Promise<Largest> {
  const cards = actions?.open.filter((a) => a.status === 'ok') ?? [];
  const found = await Promise.all(
    cards.map(async (a) => {
      try {
        const res = await rpc('action_why', { p_action_id: a.id, p_limit: 2 });
        if (res.error || !Array.isArray(res.data)) return [a.id, []] as const;
        const rows = (res.data as Record<string, unknown>[])
          .filter((r) => r && r.subject_kind !== 'other' && typeof r.name === 'string' && r.name !== '' && typeof r.amount === 'number' && r.amount > 0)
          .slice(0, 2)
          .map((r) => ({ name: r.name as string, amount: r.amount as number }));
        return [a.id, rows] as const;
      } catch {
        return [a.id, []] as const;
      }
    }),
  );
  return Object.fromEntries(found.filter(([, rows]) => rows.length > 0));
}

const expired = (shown: Shown, now: number) => now - shown.sentAt >= COULDNT_REFRESH_MS;
const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/**
 * The action cards for Today (06b), with the same loading and 10-minute rules as `useHealth`: loads when
 * `businessId` is known and again whenever `refreshKey` changes; a good answer is shown until it is 10 minutes old;
 * another business gives null at once. `tap` saves an owner's tap: nothing changes until the server has answered;
 * a busy answer is tried twice more, one second apart; after a save, "too late" or "changed elsewhere" the cards are
 * asked for again, once more if that fails; a failed tap also asks once. Another business frees the buttons at once
 * and the old tap's end changes nothing. Kept in memory only; nothing is logged. With `names: false` (the "Why?"
 * page) the largest names are not asked for.
 */
export function useActions(businessId: string | null, refreshKey: number | null, options: { names?: boolean } = {}): UseActions {
  const names = options.names ?? true;
  const [shown, setShown] = useState<Shown | null>(null);
  const [settled, setSettled] = useState<{ businessId: string; refreshKey: number | null } | null>(null);
  const [prevBusinessId, setPrevBusinessId] = useState(businessId);
  const [saving, setSaving] = useState<string | null>(null);
  const [failed, setFailed] = useState<TapFailure | null>(null);
  const business = useRef(businessId);
  const seq = useRef(0);
  /** The tap being saved for the business on screen; a change of business clears it. */
  const active = useRef<number | null>(null);
  const tapSeq = useRef(0);
  const shownRef = useRef<Shown | null>(null);
  // Kept for the async load and tap, which outlive a render.
  useEffect(() => {
    if (business.current !== businessId) active.current = null;
    business.current = businessId;
    shownRef.current = shown;
  });

  if (prevBusinessId !== businessId) {
    setPrevBusinessId(businessId);
    if (!businessId && shown) setShown(null);
    if (failed) setFailed(null);
    if (saving) setSaving(null);
  }

  /**
   * Asks for the cards: 'shown' once a good answer is on screen, 'failed' when the request failed, 'stale' when a
   * later request or another business came first. The names follow without being waited for.
   */
  const load = useCallback(async (id: string): Promise<'shown' | 'failed' | 'stale'> => {
    const mine = (seq.current += 1);
    const sentAt = Date.now();
    const today = istToday(sentAt);
    const next = await ask(id, today);
    const stale = mine !== seq.current || business.current !== id;
    if (stale || 'failed' in next) return stale ? 'stale' : 'failed';
    setShown({ businessId: id, actions: next.actions, largest: {}, today, sentAt });
    if (!names) return 'shown';
    void namesOf(next.actions).then((largest) => {
      if (mine !== seq.current) return;
      setShown((s) => (s && s.sentAt === sentAt && s.businessId === id ? { ...s, largest } : s));
    });
    return 'shown';
  }, [names]);

  useEffect(() => {
    if (!businessId) return;
    let current = true;
    void load(businessId).then(() => {
      if (current) setSettled({ businessId, refreshKey });
    });
    return () => {
      current = false;
    };
  }, [businessId, refreshKey, load]);

  useEffect(() => {
    if (!shown?.actions) return;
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

  const tap = useCallback(
    async (id: string, kind: TapKind, reason?: DismissReason) => {
      const owner = business.current;
      if (!owner || active.current !== null) return;
      const token = (tapSeq.current += 1);
      active.current = token;
      // False once another business (or a later tap after it) took over: this tap's end then changes nothing.
      const mine = () => active.current === token && business.current === owner;
      setSaving(id);
      setFailed(null);
      // Reported only for a card that was open on screen before the tap.
      const before = shownRef.current?.actions;
      const type = [...(before?.open ?? []), ...(before?.held ?? [])].find((x) => x.id === id)?.type;
      const args = reason ? { p_action_id: id, p_tap: kind, p_reason: reason } : { p_action_id: id, p_tap: kind };

      let outcome: 'saved' | 'too_late' | 'changed' | 'failed' = 'failed';
      for (let i = 0; i < TRIES; i += 1) {
        try {
          const res = await rpc('tap_action', args);
          const code = res.error?.code;
          if (!res.error) outcome = 'saved';
          else if (code === TOO_LATE) outcome = 'too_late';
          else if (code === CHANGED) outcome = 'changed';
          else if (code === BUSY && i < TRIES - 1) {
            await sleep(RETRY_MS);
            continue;
          }
        } catch {
          outcome = 'failed';
        }
        break;
      }

      if (outcome === 'saved' && reason === 'figure_looks_wrong' && type) reportFigureLooksWrong(type);
      if (!mine()) return;
      // The cards are asked for again after every tap; after a saved one whose reload failed, once more.
      const reloaded = await load(owner);
      if (reloaded === 'failed' && outcome !== 'failed' && mine()) await load(owner);
      if (!mine()) return;
      active.current = null;
      setSaving(null);
      setFailed(outcome === 'failed' ? { id, why: 'failed' } : outcome === 'too_late' ? { id, why: 'too_late' } : null);
    },
    [load],
  );

  const reload = useCallback(async () => {
    const id = business.current;
    return id ? load(id) : ('stale' as const);
  }, [load]);

  if (!businessId) return { actions: null, largest: {}, today: istToday(), loading: false, tap, saving, failed, reload };
  const mine = shown?.businessId === businessId ? shown : null;
  const loading = settled?.businessId !== businessId || settled.refreshKey !== refreshKey;
  return {
    actions: mine?.actions ?? null,
    largest: mine?.largest ?? {},
    today: mine?.today ?? istToday(),
    loading,
    tap,
    saving,
    failed,
    reload,
  };
}
