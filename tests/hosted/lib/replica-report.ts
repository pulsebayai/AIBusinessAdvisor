/**
 * 02 plan step 10 (AC-18; hosted parts of AC-1, AC-6, AC-12): parsing and judging the counts that
 * `tests/hosted/replica/replica_checks.sql` prints on dev. Pure functions, unit-tested in
 * `replica-report.test.ts` (runs in `npm run test`); used by `tests/hosted/replica.hosted.ts`.
 * The report holds counts, ages, ratios and booleans only: no company id, business id, host or name
 * value. `parseReplicaReport` refuses a report that carries a UUID-shaped string (fail closed).
 * Tester-owned (tests/**).
 */

export const REPLICA_CRON_JOBS = ['aiba-tally-replica-pull', 'aiba-tally-replica-maintain', 'aiba-cron-history-prune'] as const;

/** Thresholds from spec 02 (AC-1, AC-6, AC-18). Never loosen here; a change needs a spec amendment. */
export const LIMITS = {
  trustedMaxAgeS: 20 * 60, // AC-18: Nexa link trusted, last_trusted_at < 20 min old
  okRunRatio: 0.9, // AC-18: ≥ 90 % of the scheduled runs ok/partial
  lagP95S: 600, // AC-1 hosted: p95 over 7 days ≤ 600 s (only with ≥ 1 sample, M-6)
  sourceMsP95: 2000, // AC-6 hosted: p95 over unchanged runs in 24 h ≤ 2000 ms (spec 02 Amendment A5; local pgTAP stays 500 ms median)
  sourceMsMinWindowMin: 60, // AC-6 hosted: with no unchanged run yet, skip only while the link is < 60 min old
} as const;

export type ReplicaReport = {
  cron: { job: string; present: boolean; active: boolean }[];
  live_links: number;
  state: { status: string | null; trusted_age_s: number | null } | null;
  runs: { window_min: number; scheduled: number; ok_runs: number };
  lag: { samples: number; p95_s: number | null };
  source_ms: { samples: number; p95_ms: number | null };
  cron_details: { rows: number; leaks: number };
};

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;

/** Reads the `REPLICA_JSON {…}` line. Throws (never echoing the text) on a missing line, bad JSON or a UUID. */
export function parseReplicaReport(stdout: string): ReplicaReport {
  const at = stdout.indexOf('REPLICA_JSON ');
  if (at < 0) throw new Error('replica checks printed no REPLICA_JSON line');
  const text = stdout.slice(at + 'REPLICA_JSON '.length).split('\n')[0].trim();
  if (UUID.test(text)) throw new Error('replica report holds an id-shaped value; refusing to use or print it');
  let r: ReplicaReport;
  try {
    r = JSON.parse(text) as ReplicaReport;
  } catch {
    throw new Error('replica report is not valid JSON');
  }
  for (const k of ['cron', 'live_links', 'runs', 'lag', 'source_ms', 'cron_details'] as const) {
    if (r[k] === undefined || r[k] === null) throw new Error(`replica report lacks "${k}"`);
  }
  return r;
}

/** Why the live-link checks skip, or null when exactly one live link exists. More than one fails closed. */
export function liveSkipReason(r: ReplicaReport): string | null {
  if (r.live_links === 0) return 'no active Tally link for "Nexa live sample" on dev yet (plan step 11, Raja setup 5)';
  if (r.live_links === 1) return null;
  throw new Error(`expected at most 1 active "Nexa live sample" link, found ${r.live_links}`);
}

/** AC-18 run ratio: skipped while not one full 5-min slot has passed since the link's first run. */
export function runRatioSkipReason(r: ReplicaReport): string | null {
  return r.runs.scheduled < 1 ? 'less than one scheduled 5-min run since the live link\'s first run' : null;
}

/** AC-1 hosted (M-6): skipped with the reason when the last 7 days hold no lag sample. */
export function lagSkipReason(r: ReplicaReport): string | null {
  return r.lag.samples < 1 ? 'no lag sample in the last 7 days (no new Tally sync time seen; M-6)' : null;
}

/** AC-6 hosted: skipped only while the link is young and no unchanged run exists yet; later, 0 samples fail. */
export function sourceMsSkipReason(r: ReplicaReport): string | null {
  return r.source_ms.samples < 1 && r.runs.window_min < LIMITS.sourceMsMinWindowMin
    ? `no unchanged run yet and the live link is younger than ${LIMITS.sourceMsMinWindowMin} min`
    : null;
}

/** Findings (empty = pass) for each check; each finding names the check and the number, never a value. */
export function cronFindings(r: ReplicaReport): string[] {
  const out: string[] = [];
  for (const job of REPLICA_CRON_JOBS) {
    const j = r.cron.find((c) => c.job === job);
    if (!j?.present) out.push(`cron job ${job} missing`);
    else if (!j.active) out.push(`cron job ${job} inactive`);
  }
  return out;
}

export function trustedFindings(r: ReplicaReport): string[] {
  if (!r.state) return ['live link has no replica_state row'];
  const out: string[] = [];
  if (r.state.status !== 'trusted') out.push(`live link status is ${r.state.status ?? 'null'}, not trusted`);
  if (r.state.trusted_age_s === null) out.push('live link was never trusted');
  else if (r.state.trusted_age_s >= LIMITS.trustedMaxAgeS) out.push(`last trusted pull ${r.state.trusted_age_s} s ago (limit < ${LIMITS.trustedMaxAgeS})`);
  return out;
}

export function runRatioFindings(r: ReplicaReport): string[] {
  const ratio = r.runs.ok_runs / r.runs.scheduled;
  return ratio >= LIMITS.okRunRatio ? [] : [`ok/partial runs ${r.runs.ok_runs} of ${r.runs.scheduled} scheduled (< 90 %)`];
}

export function lagFindings(r: ReplicaReport): string[] {
  return r.lag.p95_s !== null && r.lag.p95_s <= LIMITS.lagP95S ? [] : [`lag p95 ${r.lag.p95_s ?? 'null'} s over 7 days (limit ${LIMITS.lagP95S})`];
}

export function sourceMsFindings(r: ReplicaReport): string[] {
  if (r.source_ms.samples < 1) return ['no unchanged run in the last 24 h'];
  return r.source_ms.p95_ms !== null && r.source_ms.p95_ms <= LIMITS.sourceMsP95
    ? []
    : [`source_ms p95 ${r.source_ms.p95_ms ?? 'null'} over ${r.source_ms.samples} unchanged runs (limit ${LIMITS.sourceMsP95})`];
}

export function leakFindings(r: ReplicaReport): string[] {
  const out: string[] = [];
  if (r.cron_details.rows < 1) out.push('no cron.job_run_details rows for the replica jobs (scan would be vacuous)');
  if (r.cron_details.leaks > 0) out.push(`${r.cron_details.leaks} cron return messages match password|host=|postgres://`);
  return out;
}
