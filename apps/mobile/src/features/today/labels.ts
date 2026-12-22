import { formatAsOf } from '@aiba/shared';

import { copy } from '../../copy';
import type { FreshnessLineProps } from '../../ui';

const SECTOR_LABELS: Record<string, string> = {
  electronics: 'Electronics',
  liquor: 'Liquor',
  edible_oil: 'Edible oil',
};

/**
 * Sector chip label. `business.sector` is NOT NULL, so there is no "Sector not set" state (C8);
 * an unknown value shows no chip rather than a guess.
 */
export function sectorLabel(sector: string): string | undefined {
  return SECTOR_LABELS[sector];
}

export type FreshnessLineInput = {
  /** `freshness_status` as returned; a `string`, so an unknown value maps to F3 (UX-AC-7). */
  status: string;
  asOf: string | null;
  /** Device now; the day label ("today", "yesterday") is recomputed from it on every render. */
  now: Date;
  /** Last successful load ≥ 10 min ago and the latest silent refetch failed (F4). */
  couldntRefresh: boolean;
};

/**
 * Freshness line for the header (02 spec "Freshness line: one line per state"):
 * not_synced → S6 · fresh → F1 · stale → F2 · being_checked → F3 · couldntRefresh on
 * fresh/stale → F4 (O4: ignored for not_synced/being_checked) · an unknown status, or
 * fresh/stale with no `asOf` → F3, never a time the app cannot back.
 */
export function freshnessLine({
  status,
  asOf,
  now,
  couldntRefresh,
}: FreshnessLineInput): FreshnessLineProps {
  if (status === 'not_synced') return { state: 'never', text: copy.today.notSynced };
  if ((status !== 'fresh' && status !== 'stale') || !asOf || Number.isNaN(Date.parse(asOf))) {
    return { state: 'checking', text: copy.today.beingChecked };
  }
  const when = formatAsOf(asOf, now);
  if (couldntRefresh) {
    return {
      state: 'stale',
      text: copy.today.couldntRefresh(when.text),
      spokenText: copy.today.couldntRefreshSpoken(when.spoken),
    };
  }
  if (status === 'stale') {
    return {
      state: 'stale',
      text: copy.today.stale(when.text),
      spokenText: copy.today.staleSpoken(when.spoken),
    };
  }
  return {
    state: 'synced',
    text: copy.today.synced(when.text),
    spokenText: copy.today.syncedSpoken(when.spoken),
  };
}
