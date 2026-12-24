import { formatAsOf, type TodayChecks } from '@aiba/shared';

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
  /**
   * `today_checks` for this business (03); null when not loaded, failed or missing (row 9).
   * Optional only so 02-era calls without it still type-check; absent means null.
   */
  checks?: TodayChecks | null;
};

/** Area keys in the fixed order (03 spec §API / interfaces, `areas_checking`). */
const AREA_ORDER = Object.keys(copy.today.areaNames);

/**
 * {Areas} (03 spec, A1-6, A1-15): 1 area → its owner name; 2 → "First and second" in the fixed
 * order, "Some" if either name contains "and"; 0, 3 or more, or any unknown key → "Some".
 * A value that is not a list reads "Some"; repeated keys count once.
 */
function areasWord(value: unknown): string {
  const some = copy.today.someAreas;
  if (!Array.isArray(value)) return some;
  const areas = [...new Set<unknown>(value)];
  if (areas.length === 0 || areas.length > 2) return some;
  if (areas.some((a) => typeof a !== 'string' || !AREA_ORDER.includes(a))) return some;
  const names = (areas as string[])
    .sort((a, b) => AREA_ORDER.indexOf(a) - AREA_ORDER.indexOf(b))
    .map((a) => copy.today.areaNames[a]);
  if (names.length === 1) return names[0];
  if (names.some((n) => /\band\b/.test(n))) return some;
  return `${names[0]} and ${names[1].toLowerCase()}`;
}

const validTime = (t: string | null): t is string => !!t && !Number.isNaN(Date.parse(t));

/**
 * Freshness line for the header. 03 spec "One line per state", first matching row wins:
 * 1 not_synced → S6 · 2 being_checked, an unknown status, or fresh/stale with no `asOf` → F3 ·
 * 3 checks reason too_old → F7 · 4 couldntRefresh → F4 (02 rule) · 5 checks being_checked, or
 * none + not_yet_mapped → F6 · 6 stale → F2 · 7 checks partial → F5 · 8 checks passed → F1+ ·
 * 9 fresh otherwise → F1. Checks are read only for fresh/stale. `{when}` in rows 3, 7, 8 is the
 * checks' `asOf` (the header's if null); the other rows use the header's (A1-8). A checks
 * `asOf` that is present but not a valid time makes the whole checks answer count as missing
 * (A1-15), because the figures' time is then unknown.
 */
export function freshnessLine({
  status,
  asOf,
  now,
  couldntRefresh,
  checks: given = null,
}: FreshnessLineInput): FreshnessLineProps {
  if (status === 'not_synced') return { state: 'never', text: copy.today.notSynced };
  if ((status !== 'fresh' && status !== 'stale') || !validTime(asOf)) {
    return { state: 'checking', text: copy.today.beingChecked };
  }
  const checks = given && given.asOf != null && !validTime(given.asOf) ? null : given;
  const when = formatAsOf(asOf, now);
  const checkedWhen = checks && validTime(checks.asOf) ? formatAsOf(checks.asOf, now) : when;
  if (checks?.reason === 'too_old') {
    return {
      state: 'stale',
      text: copy.today.tooOld(checkedWhen.text),
      spokenText: copy.today.tooOldSpoken(checkedWhen.spoken),
    };
  }
  if (couldntRefresh) {
    return {
      state: 'stale',
      text: copy.today.couldntRefresh(when.text),
      spokenText: copy.today.couldntRefreshSpoken(when.spoken),
    };
  }
  if (
    checks &&
    (checks.checksStatus === 'being_checked' ||
      (checks.checksStatus === 'none' && checks.reason === 'not_yet_mapped'))
  ) {
    return {
      state: 'checking',
      text: copy.today.checking(when.text),
      spokenText: copy.today.checkingSpoken(when.spoken),
    };
  }
  if (status === 'stale') {
    return {
      state: 'stale',
      text: copy.today.stale(when.text),
      spokenText: copy.today.staleSpoken(when.spoken),
    };
  }
  if (checks?.checksStatus === 'partial') {
    const areas = areasWord(checks.areasChecking);
    return {
      state: 'partial',
      text: copy.today.partial(checkedWhen.text, areas),
      spokenText: copy.today.partialSpoken(checkedWhen.spoken, areas),
    };
  }
  if (checks?.checksStatus === 'passed') {
    return {
      state: 'synced',
      text: copy.today.syncedChecked(checkedWhen.text),
      spokenText: copy.today.syncedCheckedSpoken(checkedWhen.spoken),
    };
  }
  return {
    state: 'synced',
    text: copy.today.synced(when.text),
    spokenText: copy.today.syncedSpoken(when.spoken),
  };
}
