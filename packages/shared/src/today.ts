import type { Database } from './database.types';

/** Freshness of a business's data (spec M3). 01a only returns `not_synced`. */
export type FreshnessStatus = 'not_synced' | 'fresh' | 'stale' | 'being_checked';

export type MemberRole = 'owner' | 'delegate' | 'accountant' | 'sales_staff';

/** The Today header, as the app uses it (camelCase). */
export type TodayHeader = {
  businessId: string;
  businessName: string;
  sector: string;
  role: MemberRole;
  asOf: string | null;
  freshnessStatus: FreshnessStatus;
};

type GeneratedTodayHeaderRow =
  Database['metrics']['Functions']['today_header']['Returns'][number];

/**
 * One row of `metrics.today_header()`, as generated in database.types.ts — except `as_of`,
 * which the generator types as `string` (it cannot see SQL nullability) but is `null`
 * until data has synced (spec M3).
 */
export type TodayHeaderRow = Omit<GeneratedTodayHeaderRow, 'as_of'> & { as_of: string | null };

/** Maps one `today_header` row to `TodayHeader`. Values pass through unchanged. */
export function toTodayHeader(row: TodayHeaderRow): TodayHeader {
  return {
    businessId: row.business_id,
    businessName: row.business_name,
    sector: row.sector,
    role: row.role as MemberRole,
    asOf: row.as_of,
    freshnessStatus: row.freshness_status as FreshnessStatus,
  };
}
