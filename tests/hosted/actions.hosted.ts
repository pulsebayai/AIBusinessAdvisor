/**
 * 06a AC-24, the hosted part of AC-22, and the aiba-action-plan cron job (dev only; `npm run test:hosted` in
 * regression.yml `hosted-checks`). Read-only: the psql session is set `default_transaction_read_only = on` before the SQL
 * runs.
 * - always: aiba-action-plan exists, is active and runs every minute.
 * - "Nexa live sample" link (skipped with the reason while none exists, while it is hidden as a whole, without open
 *   consent, or while its latest 04a run is younger than 120 s): that run is planned (AC-22: within 2 minutes), and
 *   judging the stored figures of every firing card again gives the stored answer (AC-24).
 * - 06c: the same live link (skipped only while none exists) gets its nine insight rows from one current insight method
 *   that is certified or provisional for it (no row not_certified).
 * Local dry-run (no dev database URL, not in GitHub Actions): every test is skipped with that reason; anywhere else a
 * missing or non-dev variable fails (hostedEnv fails closed). Findings name rule codes, states and counts only.
 */
import { dryRunSkipReason } from './lib/cdm-report';
import { hostedEnv, psql } from './lib/hosted-env';
import {
  type ActionsReport,
  cronFindings,
  insightsFindings,
  insightsSkipReason,
  parseActionsReport,
  plannedFindings,
  plannedSkipReason,
  rejudgeFindings,
  rejudgeSkipReason,
} from './lib/actions-report';

jest.setTimeout(2 * 60_000);

const dryRun = dryRunSkipReason(process.env);
let report: ActionsReport | undefined;
let loadError: Error | undefined;
if (!dryRun) {
  try {
    const env = hostedEnv(['dbUrl']);
    report = parseActionsReport(psql(env.dbUrl, ['-c', 'set default_transaction_read_only = on', '-f', 'tests/hosted/actions/actions_checks.sql']));
  } catch (e) {
    loadError = e instanceof Error ? e : new Error(String(e));
  }
}

/** Runs the check, or skips it with its reason in the name. A load error or a throwing reason fails the test. */
function check(name: string, skipReason: (r: ActionsReport) => string | null, findings: (r: ActionsReport) => string[]): void {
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
    if (!report) throw new Error('actions checks did not run');
    expect(findings(report)).toEqual([]);
  };
  if (why) test.skip(`${name} (skipped: ${why})`, run);
  else test(name, run);
}

describe('action cards on dev', () => {
  check('aiba-action-plan (* * * * *) exists and is active', () => null, cronFindings);
  check('AC-24/AC-22: the latest 04a run of the sample is planned (within 2 minutes)', plannedSkipReason, plannedFindings);
  check('AC-24: judging the stored figures again gives the stored answer', rejudgeSkipReason, rejudgeFindings);
  check('06c: the sample gets its nine insight rows from a certified or provisional insight method', insightsSkipReason, insightsFindings);
});
