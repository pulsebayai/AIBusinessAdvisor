/**
 * 05a AC-18, the hosted part of AC-16, and the record job (dev only; `npm run test:hosted` in regression.yml
 * `hosted-checks`). Read-only: the psql session is set `default_transaction_read_only = on` before the SQL runs.
 * - always: aiba-health-record exists, is active, runs every minute with its exact command; one current method.
 * - "Nexa live sample" link (skipped with the reason while none exists): the current 04a calculation, once over 2 minutes
 *   old, is recorded with one row per vital of the current method (skipped while it is not current); re-rating every
 *   recorded rated row from its stored figures and method gives the stored rating, test and points; record lag p95 over
 *   7 days <= 120 s, judged only on runs that finished after the first recording (skipped without one).
 * Local dry-run (no dev database URL, not in GitHub Actions): every test is skipped with that reason; anywhere else a
 * missing or non-dev variable fails (hostedEnv fails closed). Findings name vitals, ratings, tests, dates and numbers
 * of seconds only.
 */
import { dryRunSkipReason } from './lib/cdm-report';
import {
  type HealthReport,
  cronFindings,
  lagFindings,
  lagSkipReason,
  methodFindings,
  parseHealthReport,
  recordFindings,
  recordSkipReason,
  rerateFindings,
  rerateSkipReason,
} from './lib/health-report';
import { hostedEnv, psql } from './lib/hosted-env';

jest.setTimeout(2 * 60_000);

const dryRun = dryRunSkipReason(process.env);
let report: HealthReport | undefined;
let loadError: Error | undefined;
if (!dryRun) {
  try {
    const env = hostedEnv(['dbUrl']);
    report = parseHealthReport(psql(env.dbUrl, ['-c', 'set default_transaction_read_only = on', '-f', 'tests/hosted/health/health_checks.sql']));
  } catch (e) {
    loadError = e instanceof Error ? e : new Error(String(e));
  }
}

/** Runs the check, or skips it with its reason in the name. A load error or a throwing reason fails the test. */
function check(name: string, skipReason: (r: HealthReport) => string | null, findings: (r: HealthReport) => string[]): void {
  let why = dryRun;
  let failure = loadError;
  if (report && !why) {
    try {
      why = skipReason(report);
    } catch (e) {
      failure = e instanceof Error ? e : new Error(String(e));
    }
  }
  const run = () => {
    if (failure) throw failure;
    if (!report) throw new Error('health checks did not run');
    expect(findings(report)).toEqual([]);
  };
  if (why) test.skip(`${name} (skipped: ${why})`, run);
  else test(name, run);
}

describe('health record on dev', () => {
  check('aiba-health-record (* * * * *, select metrics.record_health()) exists and is active', () => null, cronFindings);
  check('exactly one current health method', () => null, methodFindings);
  check('AC-18: the current metrics calculation is recorded, one row per vital of the current method', recordSkipReason, recordFindings);
  check('AC-18: re-rating the recorded figures with their method gives the recorded ratings', rerateSkipReason, rerateFindings);
  check('AC-16 hosted: a calculation is recorded within 120 s of its run (p95 over 7 days)', lagSkipReason, lagFindings);
});
