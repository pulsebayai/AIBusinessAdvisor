import type { FreshnessStatus } from '@aiba/shared';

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

/**
 * Freshness line for the header. 01a only returns `not_synced` (S6). Other states get their
 * copy with the features that produce them (02+); until then no line is shown for them,
 * never a freshness claim the app cannot back.
 */
export function freshnessLine(status: FreshnessStatus): FreshnessLineProps | undefined {
  if (status === 'not_synced') return { state: 'never', text: copy.today.notSynced };
  return undefined;
}
