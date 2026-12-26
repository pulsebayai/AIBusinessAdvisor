/**
 * 03 AC-8, AC-18 (jobs) and the hosted part of AC-1 (dev only; `npm run test:hosted` in regression.yml
 * `hosted-checks`), plus AC-4's "cdm cannot be exposed" (anon/authenticated hold no USAGE on schema cdm).
 * - always: the 2 cdm cron jobs exist, are active and keep their schedules; no API role can use schema cdm.
 * - "Nexa live sample" link (skipped with the reason while none exists): published, and the 7 area answers are
 *   those the mapping version expects (03a: six ledger areas usable, stock being_checked/not_built; 03b: all 7
 *   usable; lib/cdm-report.ts, plan P10); mapping lag p95 over 7 days ≤ 120 s (skipped while no sample exists);
 *   03c AC-10: its `version` remap at 03c.* wrote 0 rows (skipped before 03c or without such a run).
 * Read-only: the psql session is set `default_transaction_read_only = on` before the SQL runs. The SQL
 * (`tests/hosted/cdm/cdm_checks.sql`) returns area keys, statuses, counts and booleans only and names no id;
 * the parser refuses any id-shaped value. Findings name areas, jobs and numbers, never a company or business.
 * Local dry-run (no SUPABASE_DB_URL / SUPABASE_REF, not in GitHub Actions): every test is skipped with that reason;
 * anywhere else a missing or non-dev variable fails (hostedEnv fails closed).
 */
import { hostedEnv, psql } from './lib/hosted-env';
import {
  type CdmReport,
  areaFindings,
  cronFindings,
  dryRunSkipReason,
  exposureFindings,
  lagFindings,
  lagSkipReason,
  liveSkipReason,
  parseCdmReport,
  versionRunFindings,
  versionRunSkipReason,
} from './lib/cdm-report';

jest.setTimeout(2 * 60_000);

const dryRun = dryRunSkipReason(process.env);
let report: CdmReport | undefined;
let loadError: Error | undefined;
if (!dryRun) {
  try {
    const env = hostedEnv(['dbUrl']);
    report = parseCdmReport(psql(env.dbUrl, ['-c', 'set default_transaction_read_only = on', '-f', 'tests/hosted/cdm/cdm_checks.sql']));
  } catch (e) {
    loadError = e instanceof Error ? e : new Error(String(e));
  }
}

/** The report, or the load error re-thrown inside the test that needs it (so it fails, never skips). */
function facts(): CdmReport {
  if (!report) throw loadError ?? new Error('cdm checks did not run');
  return report;
}

/** A test that runs, or a skipped one whose name carries the reason. A throwing reason fails as a test. */
function testOrSkip(name: string, reason: () => string | null, fn: () => void): void {
  if (dryRun) {
    test.skip(`${name} (skipped: ${dryRun})`, fn);
    return;
  }
  let why: string | null = null;
  try {
    why = report ? reason() : null;
  } catch (e) {
    test(name, () => {
      throw e;
    });
    return;
  }
  if (why) test.skip(`${name} (skipped: ${why})`, fn);
  else test(name, fn);
}

describe('cdm on dev: always (AC-18 jobs, AC-4)', () => {
  testOrSkip('AC-18: aiba-cdm-map (* * * * *) and aiba-cdm-maintain (37 20 * * *) exist and are active', () => null, () => {
    expect(cronFindings(facts())).toEqual([]);
  });

  testOrSkip('AC-4: anon and authenticated hold no USAGE on schema cdm', () => null, () => {
    expect(exposureFindings(facts())).toEqual([]);
  });
});

describe('cdm on dev: the "Nexa live sample" link (AC-8, AC-1)', () => {
  const live = () => liveSkipReason(facts());

  testOrSkip('AC-8: the live link is published and its 7 area answers match the mapping version', live, () => {
    expect(areaFindings(facts())).toEqual([]);
  });

  testOrSkip('AC-1 hosted: mapping lag p95 over 7 days <= 120 s', () => live() ?? lagSkipReason(facts()), () => {
    expect(lagFindings(facts())).toEqual([]);
  });

  testOrSkip('03c AC-10: the live link\'s version remap to 03c wrote 0 rows (inserted, updated, deleted)',
    () => live() ?? versionRunSkipReason(facts()), () => {
      expect(versionRunFindings(facts())).toEqual([]);
    });
});
