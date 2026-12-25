/**
 * 04a AC-19, the hosted part of AC-16, and the 2 metrics cron jobs (dev only; `npm run test:hosted` in regression.yml
 * `hosted-checks`). Read-only: the psql session is set `default_transaction_read_only = on` before the SQL runs.
 * - always: aiba-metrics-refresh and aiba-metrics-maintain exist, are active and keep their schedules.
 * - "Nexa live sample" link (skipped with the reason while none exists): the last calculation is for the latest mapping
 *   (skipped while step 3 hides the whole company); recalculated as of 15 Dec 2026 the audited figures match; lag
 *   p95 over 7 days <= 120 s (skipped without a sample).
 * Local dry-run (no dev database URL, not in GitHub Actions): every test is skipped with that reason; anywhere else a
 * missing or non-dev variable fails (hostedEnv fails closed). Findings name metric codes, statuses and numbers only.
 */
import { dryRunSkipReason } from './lib/cdm-report';
import { hostedEnv, psql } from './lib/hosted-env';
import {
  type MetricsReport,
  auditFindings,
  cronFindings,
  currentFindings,
  currentSkipReason,
  lagFindings,
  lagSkipReason,
  liveSkipReason,
  parseMetricsReport,
} from './lib/metrics-report';

jest.setTimeout(2 * 60_000);

const dryRun = dryRunSkipReason(process.env);
let report: MetricsReport | undefined;
let loadError: Error | undefined;
if (!dryRun) {
  try {
    const env = hostedEnv(['dbUrl']);
    report = parseMetricsReport(psql(env.dbUrl, ['-c', 'set default_transaction_read_only = on', '-f', 'tests/hosted/metrics/metrics_checks.sql']));
  } catch (e) {
    loadError = e instanceof Error ? e : new Error(String(e));
  }
}

/** Runs the check, or skips it with its reason in the name. A load error or a throwing reason fails the test. */
function check(name: string, skipReason: (r: MetricsReport) => string | null, findings: (r: MetricsReport) => string[]): void {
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
    if (!report) throw new Error('metrics checks did not run');
    expect(findings(report)).toEqual([]);
  };
  if (why) test.skip(`${name} (skipped: ${why})`, run);
  else test(name, run);
}

describe('metrics on dev', () => {
  check('aiba-metrics-refresh (* * * * *) and aiba-metrics-maintain (47 20 * * *) exist and are active', () => null, cronFindings);
  check('AC-19: the last calculation matches the latest mapping and no figure is stuck', currentSkipReason, currentFindings);
  check('AC-19: recalculated as of 15 Dec 2026, the audited figures match', liveSkipReason, auditFindings);
  check('AC-16 hosted: metrics lag p95 over 7 days <= 120 s', (r) => liveSkipReason(r) ?? lagSkipReason(r), lagFindings);
});
