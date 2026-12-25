/**
 * 06a plan step 7 (AC-24, the hosted part of AC-22, the cron job): parsing and judging the facts that
 * `tests/hosted/actions/actions_checks.sql` prints on dev. Pure functions, unit-tested in `actions-report.test.ts`;
 * used by `tests/hosted/actions.hosted.ts`. The report holds states, rule codes, counts, seconds and booleans only;
 * `parseActionsReport` refuses one that carries a UUID-shaped string (fail closed). Tester-owned (tests/**).
 */

export const ACTIONS_CRON_JOBS = [{ job: 'aiba-action-plan', schedule: '* * * * *' }] as const;

/**
 * From spec 06a AC-22: a business is planned within 2 minutes of 04a's run on dev. The job runs every minute, so a run
 * older than this must be planned. Never loosen here; a change needs a spec amendment.
 */
export const LIMITS = { planLagS: 120 } as const;

export type ActionsReport = {
  live_links: number;
  is_sample: boolean | null;
  consent_open: boolean | null;
  too_old: boolean | null;
  is_current: boolean | null;
  run_age_s: number | null;
  plan_state: number;
  planned: boolean | null;
  methods_current: number;
  answers: Record<string, string[]>;
  live_actions: Record<string, number>;
  rejudge: { checked: number; mismatched: number; live_mismatched: number };
  /** 06c; optional so that a report from before 06c still parses, but insightsFindings fails without it. */
  insights?: { methods_current: number; rows: number; not_certified: number; states: Record<string, number> };
  cron: { job: string; present: boolean; active: boolean; schedule: string | null }[];
};

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;
const RULES = ['supplier_bills', 'overdue_collections', 'unsold_stock', 'margin_fall', 'sales_fall'] as const;

/** Reads the `ACTIONS_JSON {…}` line. Throws (never echoing the text) on a missing line, bad JSON, a UUID or a gap. */
export function parseActionsReport(stdout: string): ActionsReport {
  const at = stdout.indexOf('ACTIONS_JSON ');
  if (at < 0) throw new Error('actions checks printed no ACTIONS_JSON line');
  const text = stdout.slice(at + 'ACTIONS_JSON '.length).split('\n')[0].trim();
  if (UUID.test(text)) throw new Error('actions report holds an id-shaped value; refusing to use or print it');
  let r: ActionsReport;
  try {
    r = JSON.parse(text) as ActionsReport;
  } catch {
    throw new Error('actions report is not valid JSON');
  }
  for (const k of ['live_links', 'plan_state', 'methods_current', 'answers', 'live_actions', 'rejudge', 'cron'] as const) {
    if (r[k] === undefined || r[k] === null) throw new Error(`actions report lacks "${k}"`);
  }
  return r;
}

/** Why the live checks skip, or null when exactly one live link exists. More than one fails closed. */
export function liveSkipReason(r: ActionsReport): string | null {
  if (r.live_links === 0) return 'no active Tally link for "Nexa live sample" on dev yet';
  if (r.live_links === 1) return null;
  throw new Error(`expected at most 1 active "Nexa live sample" link, found ${r.live_links}`);
}

/**
 * The plan cannot be judged while the job rightly leaves the business alone: hidden as a whole, consent withdrawn, no
 * calculation for the latest mapping yet, or a calculation younger than the limit.
 */
export function plannedSkipReason(r: ActionsReport): string | null {
  const live = liveSkipReason(r);
  if (live) return live;
  if (r.too_old === true) return 'the sample company is hidden as a whole (e.g. Tally sync over 48 h old)';
  if (r.consent_open !== true) return 'consent for the sample company is not open';
  if (r.is_current !== true) return 'no 04a calculation for the latest mapping yet (04a checks that)';
  if (r.run_age_s === null) return 'no 04a calculation yet';
  if (r.run_age_s <= LIMITS.planLagS) return `the latest 04a run finished ${r.run_age_s} s ago, its plan may still be due`;
  return null;
}

/** The stored figures can be judged again only when some card fires on the current run. */
export function rejudgeSkipReason(r: ActionsReport): string | null {
  const planned = plannedSkipReason(r);
  if (planned) return planned;
  return r.rejudge.checked < 1 ? 'no card fires on the current run (nothing to judge again)' : null;
}

/** AC-24 / AC-22 hosted: the latest 04a run is planned, every rule is answered, and one method is current. */
export function plannedFindings(r: ActionsReport): string[] {
  const out: string[] = [];
  if (r.methods_current !== 1) out.push(`${r.methods_current} current card methods, expected 1`);
  if (r.plan_state !== 1) out.push(`${r.plan_state} plan states for the sample link, expected 1`);
  if (r.planned !== true) out.push(`the latest 04a run (${r.run_age_s ?? 'null'} s old) is not planned (limit ${LIMITS.planLagS} s)`);
  const answered = Object.values(r.answers).flat();
  const missing = RULES.filter((rule) => !answered.includes(rule));
  if (missing.length || answered.length !== RULES.length) out.push(`answers for ${answered.length} rules; missing: ${missing.join(', ') || 'none'}`);
  return out;
}

/** AC-24: judging the stored figures again gives the stored answer, and the live answer equals it. */
export function rejudgeFindings(r: ActionsReport): string[] {
  const out: string[] = [];
  if (r.rejudge.mismatched !== 0) out.push(`${r.rejudge.mismatched} of ${r.rejudge.checked} cards judged again differ from their stored record`);
  if (r.rejudge.live_mismatched !== 0) out.push(`${r.rejudge.live_mismatched} of ${r.rejudge.checked} live answers differ from the stored record of the same run`);
  return out;
}

export function cronFindings(r: ActionsReport): string[] {
  const out: string[] = [];
  for (const { job, schedule } of ACTIONS_CRON_JOBS) {
    const j = r.cron.find((c) => c.job === job);
    if (!j?.present) out.push(`cron job ${job} missing`);
    else {
      if (!j.active) out.push(`cron job ${job} inactive`);
      if (j.schedule !== schedule) out.push(`cron job ${job} schedule ${j.schedule ?? 'null'}, expected ${schedule}`);
    }
  }
  return out;
}

/** 06c (spec-insights.md): one insight row per item of the rules file, in R1 nine. */
export const INSIGHT_ITEMS = 9;

/**
 * The sample's insights can be judged whenever exactly one live link exists (a hidden company still gets its rows),
 * unless the business is not marked as a sample: then the provisional method rightly gives every row not_certified
 * (as the metrics and health checks, which skip or relax for the same flag). Only an explicit false skips.
 */
export function insightsSkipReason(r: ActionsReport): string | null {
  const live = liveSkipReason(r);
  if (live) return live;
  if (r.is_sample === false) return 'the live sample business is not marked as a sample, so provisional insight rules do not apply to it';
  return null;
}

/** 06c: the live sample gets its nine insight rows from one current method that is certified or provisional for it. */
export function insightsFindings(r: ActionsReport): string[] {
  const i = r.insights;
  if (!i) return ['the report has no insights (06c checks missing from actions_checks.sql)'];
  const out: string[] = [];
  if (i.methods_current !== 1) out.push(`${i.methods_current} current insight methods, expected 1`);
  if (i.rows !== INSIGHT_ITEMS) out.push(`${i.rows} insight rows for the sample, expected ${INSIGHT_ITEMS}`);
  if (i.not_certified !== 0) out.push(`${i.not_certified} insight rows not_certified: the insight method is neither certified nor provisional for the sample`);
  const counted = Object.values(i.states).reduce((a, b) => a + b, 0);
  if (counted !== i.rows) out.push(`insight states count ${counted} rows, expected ${i.rows}`);
  const odd = Object.keys(i.states).filter((s) => !['shows', 'quiet', 'unknown'].includes(s));
  if (odd.length) out.push(`unexpected insight states: ${odd.join(', ')}`);
  return out;
}
