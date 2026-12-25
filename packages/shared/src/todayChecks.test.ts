/**
 * 03 step 2 — `toTodayChecks` maps one `metrics.today_checks()` row (spec §API / interfaces)
 * to the app's camelCase `TodayChecks`. UX-AC-1–3 (mapper part), UX-AC-6 (tolerant mapper:
 * unknown values kept as given, so the line, not the mapper, decides what to show).
 *
 * Contract (plan step 2, literal):
 *   packages/shared/src/todayChecks.ts
 *     export type TodayChecks = { businessId: string; checksStatus: string; reason: string | null;
 *                                 areasChecking: string[]; asOf: string | null }
 *     export type TodayChecksRow = { business_id: string; checks_status: string; reason: string | null;
 *                                    areas_checking: string[] | null; as_of: string | null }
 *     export function toTodayChecks(row: TodayChecksRow): TodayChecks
 *   exported from index.ts.
 * - Values pass through unchanged; `areas_checking` null → `[]`; an unknown `checks_status`,
 *   reason or area key is kept as given (never relabelled, filtered or reordered).
 * The DB shape itself is pinned by the 03 pgTAP files (AC-17).
 */
import * as shared from './index';
import { toTodayChecks, type TodayChecks, type TodayChecksRow } from './todayChecks';

const NEXA_ID = 'b0000000-0000-4000-8000-000000000001';
const AS_OF = '2026-12-22T03:12:00+00:00';

function row(overrides: Partial<TodayChecksRow> = {}): TodayChecksRow {
  return {
    business_id: NEXA_ID,
    checks_status: 'partial',
    reason: 'not_built',
    areas_checking: ['stock'],
    as_of: AS_OF,
    ...overrides,
  };
}

describe('toTodayChecks', () => {
  it('maps the 03a Nexa row (partial, [stock]) to camelCase exactly', () => {
    const expected: TodayChecks = {
      businessId: NEXA_ID,
      checksStatus: 'partial',
      reason: 'not_built',
      areasChecking: ['stock'],
      asOf: AS_OF,
    };
    expect(toTodayChecks(row())).toEqual(expected);
  });

  it('maps a passed row: reason null, areas empty', () => {
    expect(toTodayChecks(row({ checks_status: 'passed', reason: null, areas_checking: [] }))).toEqual({
      businessId: NEXA_ID,
      checksStatus: 'passed',
      reason: null,
      areasChecking: [],
      asOf: AS_OF,
    });
  });

  it('areas_checking null → [] (never null in the app)', () => {
    const c = toTodayChecks(row({ checks_status: 'being_checked', reason: 'too_old', areas_checking: null }));
    expect(c.areasChecking).toEqual([]);
  });

  it('keeps areas_checking in the order given, unknown keys included', () => {
    const areas = ['bills', 'stock', 'ledgers', 'sales'];
    expect(toTodayChecks(row({ areas_checking: areas })).areasChecking).toEqual([
      'bills',
      'stock',
      'ledgers',
      'sales',
    ]);
  });

  it.each(['passed', 'partial', 'being_checked', 'none'])('passes checks_status %s through', (status) => {
    expect(toTodayChecks(row({ checks_status: status })).checksStatus).toBe(status);
  });

  it.each(['mystery', '', 'PASSED'])('keeps an unknown checks_status "%s" as given', (status) => {
    expect(toTodayChecks(row({ checks_status: status })).checksStatus).toBe(status);
  });

  it.each(['too_old', 'not_yet_mapped', 'no_link', 'check_failed', 'some_future_reason'])(
    'passes reason %s through unchanged',
    (reason) => {
      expect(toTodayChecks(row({ reason })).reason).toBe(reason);
    },
  );

  it('keeps reason null and as_of null as null (never a made-up date)', () => {
    const c = toTodayChecks(row({ checks_status: 'none', reason: null, as_of: null, areas_checking: [] }));
    expect(c.reason).toBeNull();
    expect(c.asOf).toBeNull();
  });

  it('passes a non-null as_of through unchanged', () => {
    const ts = '2026-12-20T15:30:00+00:00';
    expect(toTodayChecks(row({ as_of: ts })).asOf).toBe(ts);
  });

  it('keeps business_id verbatim', () => {
    const other = 'b0000000-0000-4000-8000-000000000002';
    expect(toTodayChecks(row({ business_id: other })).businessId).toBe(other);
  });

  it('returns only the five TodayChecks keys (no snake_case leftovers)', () => {
    expect(Object.keys(toTodayChecks(row())).sort()).toEqual(
      ['areasChecking', 'asOf', 'businessId', 'checksStatus', 'reason'].sort(),
    );
  });

  it('is exported from the @aiba/shared entry point', () => {
    expect(shared).toHaveProperty('toTodayChecks', toTodayChecks);
  });
});
