import { toWhy, type WhyRows } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';

export type WhyState = 'loading' | 'ok' | 'updating' | 'error';
/** `version` changes with every answer of the rows (a refresh, the one re-check). */
export type UseWhy = { why: WhyRows | null; state: WhyState; version: number; retry: () => void };

/** Rows asked for on the page; Today's card names ask for 2. */
const LIMIT = 20;

/** One answer of `action_why` for one card; `second` once the cards and rows were asked for again. */
type Answer = ({ cardId: string; rows: unknown; second: boolean } | { cardId: string; failed: true }) & { version: number };

type Res = { data: unknown; error: unknown };
/** Rows of one card, with the 10 s limit; null on any failure. Never throws; nothing is logged. */
async function ask(cardId: string): Promise<unknown[] | null> {
  try {
    const res = (await withTimeout(
      Promise.resolve(supabase.rpc('action_why' as never, { p_action_id: cardId, p_limit: LIMIT } as never) as unknown as Promise<Res>),
    )) as Res;
    return res.error || !Array.isArray(res.data) ? null : (res.data as unknown[]);
  } catch {
    return null;
  }
}

/**
 * What makes up one card's amount (06b AC-12). Asks `action_why` (limit 20) when `cardId` is known and again whenever
 * `refreshKey` changes. The rows are compared with the card's current amount at each render; if they do not add up,
 * the cards (`reloadCards`) and the rows are asked for once more, and if they still do not add up the state is
 * 'updating' with no rows until the next refresh. A late answer for another card is dropped. Kept in memory only.
 */
export function useWhy(
  cardId: string | null,
  amount: number | null,
  amountSoon: number | null,
  refreshKey: number | null,
  reloadCards: () => Promise<unknown>,
): UseWhy {
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [attempt, setAttempt] = useState(0);
  const seq = useRef(0);
  const versions = useRef(0);
  const card = useRef(cardId);
  /** The answer whose second look has been started, so it is started once. */
  const rechecked = useRef<Answer | null>(null);
  const reload = useRef(reloadCards);
  useEffect(() => {
    card.current = cardId;
    reload.current = reloadCards;
  });

  useEffect(() => {
    if (!cardId) return;
    const mine = (seq.current += 1);
    void ask(cardId).then((rows) => {
      if (mine !== seq.current || card.current !== cardId) return;
      const version = (versions.current += 1);
      setAnswer(rows ? { cardId, rows, second: false, version } : { cardId, failed: true, version });
    });
  }, [cardId, refreshKey, attempt]);

  const current = answer && cardId && answer.cardId === cardId ? answer : null;
  const why = current && !('failed' in current) ? toWhy(current.rows, amount, amountSoon) : null;
  const recheck = current && !('failed' in current) && !current.second && why && !why.addsUp ? current : null;

  useEffect(() => {
    if (!recheck || rechecked.current === recheck) return;
    rechecked.current = recheck;
    const id = recheck.cardId;
    const mine = (seq.current += 1);
    void (async () => {
      await reload.current().catch(() => undefined);
      const rows = await ask(id);
      if (mine !== seq.current || card.current !== id) return;
      const version = (versions.current += 1);
      setAnswer(rows ? { cardId: id, rows, second: true, version } : { cardId: id, failed: true, version });
    })();
  }, [recheck]);

  const retry = useCallback(() => {
    setAnswer(null);
    setAttempt((n) => n + 1);
  }, []);

  const version = current?.version ?? 0;
  if (!current) return { why: null, state: 'loading', version, retry };
  if ('failed' in current) return { why: null, state: 'error', version, retry };
  if (why?.addsUp) return { why, state: 'ok', version, retry };
  return { why: null, state: current.second ? 'updating' : 'loading', version, retry };
}
