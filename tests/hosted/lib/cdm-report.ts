/**
 * 03 plan step 12 (AC-8, AC-18 jobs, hosted part of AC-1, AC-4 cdm not exposable): parsing and judging the
 * facts that `tests/hosted/cdm/cdm_checks.sql` prints on dev. Pure functions, unit-tested in
 * `cdm-report.test.ts` (runs in `npm run test`); used by `tests/hosted/cdm.hosted.ts`.
 * The report holds area keys, statuses, reasons, the mapping version, counts, a p95 and booleans only: no
 * company id, business id, host or name value. `parseCdmReport` refuses a report that carries a UUID-shaped
 * string (fail closed). Judging reads the mapping version (plan P10): `03a.*` expects the six ledger areas
 * usable and stock `being_checked`/`not_built`; `03b.*` and `03c.*` (03c opening bills, AC-10) expect all 7 usable;
 * any other version fails, so a later version needs a deliberate change here.
 * Tester-owned (tests/**).
 */

export const CDM_CRON_JOBS = [
  { job: 'aiba-cdm-map', schedule: '* * * * *' },
  { job: 'aiba-cdm-maintain', schedule: '37 20 * * *' },
] as const;

/** The 7 areas in the fixed order of spec §Area status. */
export const AREAS = ['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'other', 'stock'] as const;

/** Thresholds from spec 03 (AC-1 hosted). Never loosen here; a change needs a spec amendment. */
export const LIMITS = {
  lagP95S: 120, // AC-1 hosted: mapping lag p95 over 7 days ≤ 120 s (only with ≥ 1 sample)
} as const;

export type AreaRow = { area: string; status: string; reason: string };

export type CdmReport = {
  mapping_version: string;
  live_links: number;
  published: boolean | null;
  areas: AreaRow[];
  lag: { samples: number; p95_s: number | null };
  cron: { job: string; present: boolean; active: boolean; schedule: string | null }[];
  api_usage: { anon: boolean; authenticated: boolean };
  /** 03c AC-10: the live link's latest `version` remap at the current mapping version (null/absent: none). */
  version_run?: { rows_inserted: number; rows_updated: number; rows_deleted: number } | null;
  /** 03c AC-10: hours since the live link's first mapping_link_run at the current mapping version (null/absent: unknown). */
  version_age_h?: number | null;
};

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;

/** Reads the `CDM_JSON {…}` line. Throws (never echoing the text) on a missing line, bad JSON, a UUID or a gap. */
export function parseCdmReport(stdout: string): CdmReport {
  const at = stdout.indexOf('CDM_JSON ');
  if (at < 0) throw new Error('cdm checks printed no CDM_JSON line');
  const text = stdout.slice(at + 'CDM_JSON '.length).split('\n')[0].trim();
  if (UUID.test(text)) throw new Error('cdm report holds an id-shaped value; refusing to use or print it');
  let r: CdmReport;
  try {
    r = JSON.parse(text) as CdmReport;
  } catch {
    throw new Error('cdm report is not valid JSON');
  }
  for (const k of ['mapping_version', 'live_links', 'areas', 'lag', 'cron', 'api_usage'] as const) {
    if (r[k] === undefined || r[k] === null) throw new Error(`cdm report lacks "${k}"`);
  }
  return r;
}

/**
 * Why the whole hosted file skips: only on a local dry-run, i.e. no dev database named at all and not in
 * GitHub Actions. A partly set environment, or any run in Actions, never skips: `hostedEnv` then fails closed.
 */
export function dryRunSkipReason(env: NodeJS.ProcessEnv): string | null {
  if (env.SUPABASE_DB_URL || env.SUPABASE_REF) return null;
  if (env.GITHUB_ACTIONS === 'true') return null;
  return 'no dev database URL (SUPABASE_DB_URL and SUPABASE_REF unset): local dry-run';
}

/** Why the live-link checks skip, or null when exactly one live link exists. More than one fails closed. */
export function liveSkipReason(r: CdmReport): string | null {
  if (r.live_links === 0) return 'no active Tally link for "Nexa live sample" on dev yet';
  if (r.live_links === 1) return null;
  throw new Error(`expected at most 1 active "Nexa live sample" link, found ${r.live_links}`);
}

/** AC-1 hosted: skipped with the reason when the last 7 days hold no `changed` lag sample. */
export function lagSkipReason(r: CdmReport): string | null {
  return r.lag.samples < 1 ? 'no mapping lag sample in the last 7 days (no changed pull mapped yet)' : null;
}

/** The expected answer per area for a mapping version, or null for a version this file does not know. */
export function expectedAreas(version: string): Record<string, AreaRow> | null {
  const usable = (area: string): AreaRow => ({ area, status: 'usable', reason: 'ok' });
  if (version.startsWith('03a.')) {
    const out: Record<string, AreaRow> = {};
    for (const a of AREAS) out[a] = a === 'stock' ? { area: a, status: 'being_checked', reason: 'not_built' } : usable(a);
    return out;
  }
  if (version.startsWith('03b.') || version.startsWith('03c.')) {
    return Object.fromEntries(AREAS.map((a) => [a, usable(a)]));
  }
  return null;
}

/** AC-8: the live link is published and each of the 7 areas has the answer its mapping version expects. */
export function areaFindings(r: CdmReport): string[] {
  const expected = expectedAreas(r.mapping_version);
  if (!expected) return [`unknown mapping version ${r.mapping_version} (cdm-report.ts knows 03a.*, 03b.*, 03c.*)`];
  const out: string[] = [];
  if (r.published !== true) out.push('live link has no published mapping');
  const seen = new Set<string>();
  for (const row of r.areas) {
    if (seen.has(row.area)) out.push(`area ${row.area} reported twice`);
    seen.add(row.area);
    const want = expected[row.area];
    if (!want) {
      out.push(`unexpected area ${row.area}`);
      continue;
    }
    if (row.status !== want.status || row.reason !== want.reason) {
      out.push(`area ${row.area} is ${row.status}/${row.reason}, expected ${want.status}/${want.reason}`);
    }
  }
  for (const a of AREAS) if (!seen.has(a)) out.push(`area ${a} missing`);
  return out;
}

/** AC-1 hosted: p95 of lag_seconds over 7 days ≤ 120 s. */
export function lagFindings(r: CdmReport): string[] {
  return r.lag.p95_s !== null && r.lag.p95_s <= LIMITS.lagP95S
    ? []
    : [`mapping lag p95 ${r.lag.p95_s ?? 'null'} s over ${r.lag.samples} samples in 7 days (limit ${LIMITS.lagP95S})`];
}

/** AC-18: both cdm cron jobs exist, are active and keep their exact schedules. */
export function cronFindings(r: CdmReport): string[] {
  const out: string[] = [];
  for (const { job, schedule } of CDM_CRON_JOBS) {
    const j = r.cron.find((c) => c.job === job);
    if (!j?.present) out.push(`cron job ${job} missing`);
    else {
      if (!j.active) out.push(`cron job ${job} inactive`);
      if (j.schedule !== schedule) out.push(`cron job ${job} schedule ${j.schedule ?? 'null'}, expected ${schedule}`);
    }
  }
  return out;
}

/** AC-4: anon and authenticated hold no USAGE on schema cdm, so the Data API cannot serve it. */
export function exposureFindings(r: CdmReport): string[] {
  const out: string[] = [];
  if (r.api_usage.anon) out.push('anon holds USAGE on schema cdm');
  if (r.api_usage.authenticated) out.push('authenticated holds USAGE on schema cdm');
  return out;
}

/** 03c AC-10 hosted: how long a missing `version` remap is skipped after the version is first mapped. */
export const VERSION_RUN_GRACE_H = 24;

/**
 * 03c AC-10 hosted: skipped with the reason before 03c, or while the live link has no `version` remap at the
 * current mapping version and that version was first mapped on it less than 24 h ago. After 24 h, or when the
 * report lacks that time, a missing remap is not skipped: `versionRunFindings` fails it (never a silent skip).
 */
export function versionRunSkipReason(r: CdmReport): string | null {
  if (!r.mapping_version.startsWith('03c.')) return `mapping version ${r.mapping_version} is not 03c.* (AC-10 checks the 03c upgrade)`;
  if (r.version_run) return null;
  const h = r.version_age_h;
  if (typeof h === 'number' && h < VERSION_RUN_GRACE_H) {
    return `the live link has no version remap at ${r.mapping_version} yet (first mapped under it ${h} h ago, grace ${VERSION_RUN_GRACE_H} h)`;
  }
  return null;
}

/** 03c AC-10 hosted: the live link's `version` remap wrote nothing (0 inserted, 0 updated, 0 deleted). */
export function versionRunFindings(r: CdmReport): string[] {
  const v = r.version_run;
  if (!v) {
    const h = r.version_age_h;
    return [
      typeof h === 'number'
        ? `no version remap of the live link at ${r.mapping_version}, ${h} h after it was first mapped under it (grace ${VERSION_RUN_GRACE_H} h)`
        : `no version remap of the live link at ${r.mapping_version}, and the time it was first mapped under it is not in the report`,
    ];
  }
  const out: string[] = [];
  for (const k of ['rows_inserted', 'rows_updated', 'rows_deleted'] as const) {
    if (v[k] !== 0) out.push(`version remap at ${r.mapping_version}: ${k} ${v[k]}, expected 0`);
  }
  return out;
}
