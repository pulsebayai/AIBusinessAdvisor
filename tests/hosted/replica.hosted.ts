/**
 * 02 AC-18 (hosted, dev only; `npm run test:hosted` in regression.yml `hosted-checks`), plus the hosted parts of
 * AC-1 (lag p95 over 7 days ≤ 600 s, only with ≥ 1 sample, M-6), AC-6 (source_ms p95 of unchanged runs in 24 h
 * ≤ 2000 ms, spec Amendment A5) and AC-12 (no `password`, `host=` or `postgres://` in the replica jobs' cron return messages).
 * AC-18: the 3 cron jobs exist and are active; the "Nexa live sample" link is `trusted` with last_trusted_at
 * < 20 min old; ≥ 90 % of the scheduled runs over min(24 h, time since the link's first run) are ok/partial.
 * While no live link exists on dev, the live-link checks are reported as SKIPPED with the reason in the test
 * name (Jest decides at collection time, so the facts are read once, synchronously, when this file loads).
 * Read-only: the psql session is set `default_transaction_read_only = on` before the SQL runs. The SQL
 * (`tests/hosted/replica/replica_checks.sql`) returns counts and ages only, names no company id, and the
 * parser refuses any id-shaped value. Judging logic: `lib/replica-report.ts` (unit-tested in `npm run test`).
 */
import { hostedEnv, psql } from './lib/hosted-env';
import {
  type ReplicaReport,
  cronFindings,
  lagFindings,
  lagSkipReason,
  leakFindings,
  liveSkipReason,
  parseReplicaReport,
  runRatioFindings,
  runRatioSkipReason,
  sourceMsFindings,
  sourceMsSkipReason,
  trustedFindings,
} from './lib/replica-report';

jest.setTimeout(2 * 60_000);

let report: ReplicaReport | undefined;
let loadError: Error | undefined;
try {
  const env = hostedEnv(['dbUrl']);
  report = parseReplicaReport(
    psql(env.dbUrl, ['-c', 'set default_transaction_read_only = on', '-f', 'tests/hosted/replica/replica_checks.sql']),
  );
} catch (e) {
  loadError = e instanceof Error ? e : new Error(String(e));
}

/** The report, or the load error re-thrown inside the test that needs it (so it fails, never skips). */
function facts(): ReplicaReport {
  if (!report) throw loadError ?? new Error('replica checks did not run');
  return report;
}

/** A test that runs, or a skipped one whose name carries the reason. A throwing reason fails as a test. */
function testOrSkip(name: string, reason: () => string | null, fn: () => void): void {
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

describe('replica on dev: always (AC-14 cron, AC-12)', () => {
  test('the 3 replica cron jobs exist and are active', () => {
    expect(cronFindings(facts())).toEqual([]);
  });

  test('AC-12 hosted: no cron return message of the replica jobs contains password, host= or postgres://', () => {
    expect(leakFindings(facts())).toEqual([]);
  });
});

describe('replica on dev: the "Nexa live sample" link (AC-18, AC-1, AC-6)', () => {
  const live = () => liveSkipReason(facts());

  testOrSkip('AC-18: the live link is trusted, last trusted pull < 20 min ago', live, () => {
    expect(trustedFindings(facts())).toEqual([]);
  });

  testOrSkip(
    'AC-18: >= 90 % of the scheduled runs since min(24 h, first run) are ok/partial',
    () => live() ?? runRatioSkipReason(facts()),
    () => {
      expect(runRatioFindings(facts())).toEqual([]);
    },
  );

  testOrSkip('AC-1 hosted: lag p95 over 7 days <= 600 s', () => live() ?? lagSkipReason(facts()), () => {
    expect(lagFindings(facts())).toEqual([]);
  });

  testOrSkip(
    'AC-6 hosted: source_ms p95 of unchanged runs in 24 h <= 2000 ms',
    () => live() ?? sourceMsSkipReason(facts()),
    () => {
      expect(sourceMsFindings(facts())).toEqual([]);
    },
  );
});
