/**
 * 04a plan step 10 (AC-16 lag, AC-19, jobs): parsing and judging the facts that
 * `tests/hosted/metrics/metrics_checks.sql` prints on dev. Pure functions, unit-tested in `metrics-report.test.ts`;
 * used by `tests/hosted/metrics.hosted.ts`. The report holds statuses, metric codes, counts, percentages and booleans
 * only; `parseMetricsReport` refuses one that carries a UUID-shaped string (fail closed). Tester-owned (tests/**).
 */

export const METRICS_CRON_JOBS = [
  { job: 'aiba-metrics-refresh', schedule: '* * * * *' },
  { job: 'aiba-metrics-maintain', schedule: '47 20 * * *' },
] as const;

/**
 * From spec 04a (AC-16) and the audit of 15 Dec 2026 (AC-19, A4). The audit's 72.4% ignored purchase returns; our
 * definition nets them, which gives 72.1% on the same vouchers. Both are checked, so a change in either shows.
 * Never loosen here; a change needs a spec amendment.
 */
export const LIMITS = { lagP95S: 120 } as const;
/** A mapping published less than this ago may rightly not be calculated yet (the job runs every minute). */
export const SETTLE_S = 180;
export const AUDIT = { supplier_share_pct: 72.1, supplier_share_audit_pct: 72.4, duplicate_groups: 1, overdue_matched: 7 } as const;

export type MetricsReport = {
  live_links: number;
  is_sample: boolean | null;
  too_old: boolean | null;
  published_s_ago: number | null;
  is_current: boolean | null;
  definitions: number;
  answers: Record<string, string[]>;
  audit: { supplier_share_pct: number | null; supplier_share_audit_pct: number | null; duplicate_groups: number | null; overdue_matched: number };
  lag: { samples: number; p95_s: number | null };
  cron: { job: string; present: boolean; active: boolean; schedule: string | null }[];
};

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;

/** Reads the `METRICS_JSON {…}` line. Throws (never echoing the text) on a missing line, bad JSON, a UUID or a gap. */
export function parseMetricsReport(stdout: string): MetricsReport {
  const at = stdout.indexOf('METRICS_JSON ');
  if (at < 0) throw new Error('metrics checks printed no METRICS_JSON line');
  const text = stdout.slice(at + 'METRICS_JSON '.length).split('\n')[0].trim();
  if (UUID.test(text)) throw new Error('metrics report holds an id-shaped value; refusing to use or print it');
  let r: MetricsReport;
  try {
    r = JSON.parse(text) as MetricsReport;
  } catch {
    throw new Error('metrics report is not valid JSON');
  }
  for (const k of ['live_links', 'definitions', 'answers', 'audit', 'lag', 'cron'] as const) {
    if (r[k] === undefined || r[k] === null) throw new Error(`metrics report lacks "${k}"`);
  }
  return r;
}

/** Why the live checks skip, or null when exactly one live link exists. More than one fails closed. */
export function liveSkipReason(r: MetricsReport): string | null {
  if (r.live_links === 0) return 'no active Tally link for "Nexa live sample" on dev yet';
  if (r.live_links === 1) return null;
  throw new Error(`expected at most 1 active "Nexa live sample" link, found ${r.live_links}`);
}

/** The latest calculation cannot be judged while step 3 hides the whole business (its own nightly check fails then). */
export function currentSkipReason(r: MetricsReport): string | null {
  const live = liveSkipReason(r);
  if (live) return live;
  if (r.too_old === true) return 'the sample company is hidden as a whole (e.g. Tally sync over 48 h old)';
  if (r.published_s_ago !== null && r.published_s_ago < SETTLE_S) return `a mapping was published ${r.published_s_ago} s ago, its calculation may still be due`;
  return null;
}

export function lagSkipReason(r: MetricsReport): string | null {
  return r.lag.samples < 1 ? 'no new mapping calculated in the last 7 days' : null;
}

/** AC-19: the last calculation matches the latest mapping, every definition is answered and none is stuck. */
export function currentFindings(r: MetricsReport): string[] {
  const out: string[] = [];
  if (r.is_current !== true) out.push('the last calculation is not for the latest mapping run and Tally date');
  const answered = Object.values(r.answers).flat().length;
  if (r.definitions < 1 || answered !== r.definitions) out.push(`${answered} answers for ${r.definitions} definitions`);
  const stuck = ['pending', 'being_checked', 'no_data', ...(r.is_sample === true ? ['not_certified'] : [])];
  for (const s of stuck) if (r.answers[s]?.length) out.push(`${s}: ${r.answers[s].join(', ')}`);
  return out;
}

/** AC-19: recalculated as of 15 Dec 2026, the audited figures match. */
export function auditFindings(r: MetricsReport): string[] {
  return (Object.keys(AUDIT) as (keyof typeof AUDIT)[])
    .filter((k) => r.audit[k] !== AUDIT[k])
    .map((k) => `${k} is ${r.audit[k] ?? 'null'}, expected ${AUDIT[k]}`);
}

/** AC-16: p95 of (calculation done − mapping done) over 7 days. */
export function lagFindings(r: MetricsReport): string[] {
  return r.lag.p95_s !== null && r.lag.p95_s <= LIMITS.lagP95S
    ? []
    : [`metrics lag p95 ${r.lag.p95_s ?? 'null'} s over ${r.lag.samples} samples in 7 days (limit ${LIMITS.lagP95S})`];
}

export function cronFindings(r: MetricsReport): string[] {
  const out: string[] = [];
  for (const { job, schedule } of METRICS_CRON_JOBS) {
    const j = r.cron.find((c) => c.job === job);
    if (!j?.present) out.push(`cron job ${job} missing`);
    else {
      if (!j.active) out.push(`cron job ${job} inactive`);
      if (j.schedule !== schedule) out.push(`cron job ${job} schedule ${j.schedule ?? 'null'}, expected ${schedule}`);
    }
  }
  return out;
}
