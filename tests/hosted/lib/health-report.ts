/**
 * 05a plan step 6 (AC-16 record lag, AC-18, the record job): parsing and judging the facts that
 * `tests/hosted/health/health_checks.sql` prints on dev. Pure functions, unit-tested in `health-report.test.ts`;
 * used by `tests/hosted/health.hosted.ts`. The report holds counts, versions, vital names, ratings, test names, dates,
 * seconds and booleans only; `parseHealthReport` refuses one that carries a UUID-shaped string (fail closed).
 * Tester-owned (tests/**).
 */

export const HEALTH_CRON_JOB = { job: 'aiba-health-record', schedule: '* * * * *', command: 'select metrics.record_health()' } as const;
export const VITALS = ['cash', 'collections', 'margin', 'stock'] as const;

/**
 * From spec 05a AC-16: a calculation is recorded within 2 minutes of 04a's run (p95 over 7 days, as 04a's lag check).
 * A run finished less than this ago may rightly not be recorded yet (the job runs every minute). Never loosen here; a
 * change needs a spec amendment.
 */
export const LIMITS = { recordLagP95S: 120 } as const;
export const SETTLE_S = 120;

export type Mismatch = {
  as_of_date: string;
  vital: string;
  rating: string | null;
  test: string | null;
  points: number | null;
  re_rating: string | null;
  re_test: string | null;
  re_points: number | null;
};

export type HealthReport = {
  live_links: number;
  is_sample: boolean | null;
  method: { current: number; version: number | null };
  current: { has_run: boolean; is_current: boolean | null; run_s_ago: number | null; recorded: string[] };
  rerate: { checked: number; mismatches: number; first: Mismatch[] };
  lag: { samples: number; p95_s: number | null; max_s: number | null };
  cron: { job: string; present: boolean; active: boolean; schedule: string | null; command: string | null }[];
};

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;

/** Reads the `HEALTH_JSON {…}` line. Throws (never echoing the text) on a missing line, bad JSON, a UUID or a gap. */
export function parseHealthReport(stdout: string): HealthReport {
  const at = stdout.indexOf('HEALTH_JSON ');
  if (at < 0) throw new Error('health checks printed no HEALTH_JSON line');
  const text = stdout.slice(at + 'HEALTH_JSON '.length).split('\n')[0].trim();
  if (UUID.test(text)) throw new Error('health report holds an id-shaped value; refusing to use or print it');
  let r: HealthReport;
  try {
    r = JSON.parse(text) as HealthReport;
  } catch {
    throw new Error('health report is not valid JSON');
  }
  for (const k of ['live_links', 'method', 'current', 'rerate', 'lag', 'cron'] as const) {
    if (r[k] === undefined || r[k] === null) throw new Error(`health report lacks "${k}"`);
  }
  return r;
}

/** Why the live checks skip, or null when exactly one live link exists. More than one fails closed. */
export function liveSkipReason(r: HealthReport): string | null {
  if (r.live_links === 0) return 'no active Tally link for "Nexa live sample" on dev yet';
  if (r.live_links === 1) return null;
  throw new Error(`expected at most 1 active "Nexa live sample" link, found ${r.live_links}`);
}

/**
 * AC-18 is judged only on a current 04a calculation that finished at least SETTLE_S ago. A calculation that is not
 * current is the metrics check's finding, not this one's. An unknown age fails closed.
 */
export function recordSkipReason(r: HealthReport): string | null {
  const live = liveSkipReason(r);
  if (live) return live;
  if (!r.current.has_run) return 'no metrics calculation for the sample company yet';
  if (r.current.is_current !== true) return 'the last metrics calculation is not for the latest mapping (the metrics check judges that)';
  if (r.current.run_s_ago === null) throw new Error('the age of the current metrics calculation is unknown');
  if (r.current.run_s_ago < SETTLE_S) return `the current metrics calculation finished ${r.current.run_s_ago} s ago, its record may still be due`;
  return null;
}

export function rerateSkipReason(r: HealthReport): string | null {
  const live = liveSkipReason(r);
  if (live) return live;
  if (r.rerate.checked < 1) {
    return `no rated vital recorded for the sample company yet${r.is_sample === false ? ' (the business is not marked as a sample)' : ''}`;
  }
  return null;
}

export function lagSkipReason(r: HealthReport): string | null {
  const live = liveSkipReason(r);
  if (live) return live;
  return r.lag.samples < 1 ? 'no metrics calculation in the last 7 days finished after the first health recording and is still in the record' : null;
}

/** Exactly one current method (the record and every rating use it). */
export function methodFindings(r: HealthReport): string[] {
  return r.method.current === 1 && r.method.version !== null ? [] : [`${r.method.current} current health methods, expected 1`];
}

/** AC-18: the current calculation is recorded with one row per vital of the current method. */
export function recordFindings(r: HealthReport): string[] {
  const got = [...r.current.recorded].sort();
  const want = [...VITALS];
  if (got.length === want.length && got.every((v, i) => v === want[i])) return [];
  return [
    `the current metrics calculation is recorded for [${got.join(', ')}] under method ${r.method.version ?? 'null'}, expected [${want.join(', ')}]`,
  ];
}

const triple = (rating: string | null, test: string | null, points: number | null) => `${rating ?? 'null'}/${test ?? 'null'}/${points ?? 'null'}`;

/** AC-11/AC-18: re-rating the stored figures with the stored method gives the stored rating, test and points. */
export function rerateFindings(r: HealthReport): string[] {
  if (r.rerate.mismatches === 0) return [];
  return [
    `${r.rerate.mismatches} of ${r.rerate.checked} recorded ratings differ when re-rated`,
    ...r.rerate.first.map(
      (m) => `${m.as_of_date} ${m.vital}: stored ${triple(m.rating, m.test, m.points)}, re-rated ${triple(m.re_rating, m.re_test, m.re_points)}`,
    ),
  ];
}

/** AC-16: p95 of (first recording of a run − the run's finish) over 7 days. */
export function lagFindings(r: HealthReport): string[] {
  return r.lag.p95_s !== null && r.lag.p95_s <= LIMITS.recordLagP95S
    ? []
    : [`health record lag p95 ${r.lag.p95_s ?? 'null'} s (max ${r.lag.max_s ?? 'null'} s) over ${r.lag.samples} runs in 7 days (limit ${LIMITS.recordLagP95S})`];
}

export function cronFindings(r: HealthReport): string[] {
  const { job, schedule, command } = HEALTH_CRON_JOB;
  const j = r.cron.find((c) => c.job === job);
  if (!j?.present) return [`cron job ${job} missing`];
  const out: string[] = [];
  if (!j.active) out.push(`cron job ${job} inactive`);
  if (j.schedule !== schedule) out.push(`cron job ${job} schedule ${j.schedule ?? 'null'}, expected ${schedule}`);
  if (j.command !== command) out.push(`cron job ${job} command differs, expected ${command}`);
  return out;
}
