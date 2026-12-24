/**
 * The Today checks result, as the app uses it (camelCase). 03 spec §API / interfaces:
 * `metrics.today_checks()` → one row per member business. Values are kept as given (an unknown
 * `checks_status`, reason or area key included): the Today line, not the mapper, decides what
 * to show (UX-AC-6).
 */
export type TodayChecks = {
  businessId: string;
  checksStatus: string;
  reason: string | null;
  areasChecking: string[];
  asOf: string | null;
};

/**
 * One row of `metrics.today_checks()`. Hand-written (as `TodayHeaderRow` overrides `as_of`):
 * the type generator cannot express SQL nullability.
 */
export type TodayChecksRow = {
  business_id: string;
  checks_status: string;
  reason: string | null;
  areas_checking: string[] | null;
  as_of: string | null;
};

/** Maps one `today_checks` row to `TodayChecks`. Values pass through; `areas_checking` null → `[]`. */
export function toTodayChecks(row: TodayChecksRow): TodayChecks {
  return {
    businessId: row.business_id,
    checksStatus: row.checks_status,
    reason: row.reason,
    areasChecking: row.areas_checking ?? [],
    asOf: row.as_of,
  };
}
