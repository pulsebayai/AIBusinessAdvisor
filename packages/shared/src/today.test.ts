/**
 * AC-21 (FR-3, API) — mapper part: `toTodayHeader` maps one `metrics.today_header()` row
 * (snake_case, as generated in database.types.ts) to the app's camelCase `TodayHeader`.
 * The DB shape itself is pinned by supabase/tests/03_today_header_test.sql.
 */
import * as shared from './index';
import { toTodayHeader, type FreshnessStatus, type TodayHeader } from './today';

type Row = Parameters<typeof toTodayHeader>[0];

const NEXA_ID = 'b0000000-0000-4000-8000-000000000001';

function row(overrides: Partial<Row> = {}): Row {
  return {
    business_id: NEXA_ID,
    business_name: 'Nexa Electronics (sample)',
    sector: 'electronics',
    role: 'owner',
    as_of: null,
    freshness_status: 'not_synced',
    ...overrides,
  } as Row;
}

describe('AC-21 toTodayHeader', () => {
  it('maps the 01a not-synced row to camelCase exactly', () => {
    const expected: TodayHeader = {
      businessId: NEXA_ID,
      businessName: 'Nexa Electronics (sample)',
      sector: 'electronics',
      role: 'owner',
      asOf: null,
      freshnessStatus: 'not_synced',
    };
    expect(toTodayHeader(row())).toEqual(expected);
  });

  it('keeps as_of null as asOf null (never a made-up date)', () => {
    const h = toTodayHeader(row({ as_of: null }));
    expect(h.asOf).toBeNull();
  });

  it('passes a non-null as_of through unchanged', () => {
    const ts = '2026-12-20T04:30:00+00:00';
    expect(toTodayHeader(row({ as_of: ts, freshness_status: 'fresh' })).asOf).toBe(ts);
  });

  it.each<FreshnessStatus>(['not_synced', 'fresh', 'stale', 'being_checked'])(
    'passes freshness_status %s through as FreshnessStatus',
    (status) => {
      expect(toTodayHeader(row({ freshness_status: status })).freshnessStatus).toBe(status);
    },
  );

  it.each<TodayHeader['role']>(['owner', 'accountant', 'sales_staff'])('keeps role %s', (role) => {
    expect(toTodayHeader(row({ role })).role).toBe(role);
  });

  it('keeps the business name and sector verbatim (no trimming or relabelling)', () => {
    const h = toTodayHeader(
      row({ business_name: 'Other Traders (test)', sector: 'edible_oil', role: 'accountant' }),
    );
    expect(h).toMatchObject({
      businessName: 'Other Traders (test)',
      sector: 'edible_oil',
      role: 'accountant',
    });
  });

  it('returns only the six TodayHeader keys (no snake_case leftovers)', () => {
    expect(Object.keys(toTodayHeader(row())).sort()).toEqual(
      ['asOf', 'businessId', 'businessName', 'freshnessStatus', 'role', 'sector'].sort(),
    );
  });

  it('is exported from the @aiba/shared entry point', () => {
    expect(shared).toHaveProperty('toTodayHeader', toTodayHeader);
  });
});
