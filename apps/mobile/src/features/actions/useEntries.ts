import { toEntries, type Entry } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';

import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';

/** Entries asked for at a time. */
export const ENTRIES_PAGE = 50;

export type UseEntries = {
  entries: Entry[];
  state: 'loading' | 'ok' | 'error';
  /** Fewer entries are shown than the server's total: there are more. */
  more: boolean;
  loadMore: () => void;
  /** Asks again for the page that failed. */
  retry: () => void;
};

type Loaded = { key: string; entries: Entry[]; more: boolean; state: UseEntries['state'] };
type Res = { data: unknown; error: unknown };

/** One page of `action_entries`; null on any failure. Never throws; nothing is logged. */
async function ask(cardId: string, subjectId: string, offset: number) {
  try {
    const res = (await withTimeout(
      Promise.resolve(
        supabase.rpc(
          'action_entries' as never,
          { p_action_id: cardId, p_subject_id: subjectId, p_limit: ENTRIES_PAGE, p_offset: offset } as never,
        ) as unknown as Promise<Res>,
      ),
    )) as Res;
    return res.error ? null : toEntries(res.data);
  } catch {
    return null;
  }
}

/**
 * The Tally entries behind one row of "Why?" (06b AC-13), `ENTRIES_PAGE` at a time by offset; asked for only while a
 * row is open (`subjectId` not null). An answer for another card or row, or after the row was closed, is dropped.
 * A new `refreshKey` (the rows were asked for again) drops the entries and asks for the first page again.
 */
export function useEntries(cardId: string | null, subjectId: string | null, refreshKey = 0): UseEntries {
  const key = cardId && subjectId ? `${cardId}|${subjectId}|${refreshKey}` : null;
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const current = useRef(key);
  const seq = useRef(0);
  useEffect(() => {
    current.current = key;
  });

  const fetchPage = useCallback(
    (offset: number, before: Entry[]) => {
      if (!cardId || !subjectId || !key) return;
      const mine = (seq.current += 1);
      void ask(cardId, subjectId, offset).then((page) => {
        if (mine !== seq.current || current.current !== key) return;
        if (!page) setLoaded({ key, entries: before, more: false, state: 'error' });
        else {
          const entries = [...before, ...page.entries];
          setLoaded({ key, entries, more: page.entries.length > 0 && entries.length < page.total, state: 'ok' });
        }
      });
    },
    [cardId, subjectId, key],
  );

  // A new row starts with no entries (read as 'loading', since nothing is kept for its key); a closed or changed row
  // drops what is still on the way.
  useEffect(() => {
    seq.current += 1;
    if (key) fetchPage(0, []);
  }, [key, fetchPage]);

  const mine = loaded && loaded.key === key ? loaded : null;
  const entries = mine?.entries ?? [];
  /** Shows 'loading' under the entries already on screen, then asks for the next page. */
  const next = () => {
    if (!key) return;
    setLoaded({ key, entries, more: false, state: 'loading' });
    fetchPage(entries.length, entries);
  };
  const loadMore = () => {
    if (mine?.state === 'ok' && mine.more) next();
  };
  const retry = () => {
    if (mine?.state === 'error') next();
  };
  return { entries, state: mine?.state ?? 'loading', more: mine?.state === 'ok' && mine.more, loadMore, retry };
}
