import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';

import { maySeeFigures } from '../../lib/roles';
import { loadBusiness, loadFigures, type Business, type Figures } from './api';

/** Same cadence as Today. */
const POLL_MS = 300_000;

export type ConnectionResult =
  | { state: 'loading' }
  | { state: 'error' }
  /** No business, or access was removed: Today explains it. */
  | { state: 'none' }
  /** `figures` only with consent, and only for an owner or accountant. */
  | { state: 'ready'; business: Business; figures: Figures | null };

async function load(): Promise<ConnectionResult> {
  try {
    const business = await loadBusiness();
    if (!business) return { state: 'none' };
    const may = maySeeFigures(business.role);
    const given = business.connection.linked && business.connection.consentState === 'given';
    return { state: 'ready', business, figures: may && given ? await loadFigures(business.id) : null };
  } catch {
    return { state: 'error' };
  }
}

/**
 * Loads the Data connection page: on open, every 5 minutes in the foreground, and on return to the
 * app. A failed refresh replaces the page with the error, so nothing old is shown as current.
 */
export function useConnection(): { result: ConnectionResult; reload(): Promise<void>; retry(): void } {
  const [result, setResult] = useState<ConnectionResult>({ state: 'loading' });
  const latest = useRef(0);

  const reload = useCallback(async () => {
    const mine = ++latest.current;
    const next = await load();
    if (mine === latest.current) setResult(next);
  }, []);

  useEffect(() => {
    void reload();
    let background = AppState.currentState === 'background';
    const timer = setInterval(() => {
      if (!background) void reload();
    }, POLL_MS);
    const sub = AppState.addEventListener('change', (next) => {
      if (next === 'active' && background) void reload();
      if (next === 'active' || next === 'background') background = next === 'background';
    });
    return () => {
      latest.current += 1; // an answer after leaving the page is dropped
      clearInterval(timer);
      sub?.remove();
    };
  }, [reload]);

  const retry = useCallback(() => {
    setResult({ state: 'loading' });
    void reload();
  }, [reload]);

  return { result, reload, retry };
}
