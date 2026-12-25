/**
 * 03 AC-19 (hosted, dev only): server-side p95 of `metrics.today_checks()` and `metrics.data_status()` on the D5
 * dataset plus 03 mapping state. Runs `tests/hosted/perf/today_checks_p95.sql` with psql in one transaction ending
 * in `rollback` (the scale rows are added inside it); writes `reports/hosted/cdm-perf.json`; asserts p95 < 50 ms
 * for both RPCs and both users (owner@nexa.test, perf-multi@nexa.test), and that the `app.business` and
 * `app.mapping_state` counts are unchanged (the rollback held). Prints numbers only.
 * Local dry-run (no SUPABASE_DB_URL / SUPABASE_REF, not in GitHub Actions): skipped with that reason; anywhere
 * else a missing or non-dev variable fails (hostedEnv fails closed).
 */
import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';

import { dryRunSkipReason } from './lib/cdm-report';
import { hostedEnv, psql, repoRoot } from './lib/hosted-env';

jest.setTimeout(10 * 60_000);

type PerfRow = {
  rpc: string;
  user: string;
  n: number;
  p50_ms: number;
  p95_ms: number;
  max_ms: number;
  threshold_ms: number;
  pass: boolean;
};
type PerfReport = { formula: string; dataset: string; results: PerfRow[] };

function parsePerfOutput(stdout: string): PerfReport {
  const at = stdout.indexOf('PERF_JSON ');
  if (at < 0) throw new Error('perf SQL printed no PERF_JSON line');
  return JSON.parse(stdout.slice(at + 'PERF_JSON '.length).trim()) as PerfReport;
}

const counts = (dbUrl: string) =>
  psql(dbUrl, ['-c', 'select (select count(*) from app.business) || \'|\' || (select count(*) from app.mapping_state)']).trim();

const dryRun = dryRunSkipReason(process.env);
const name = 'today_checks and data_status p95 < 50 ms for both users; nothing persists';

describe('today_checks / data_status p95 on D5 + mapping state (AC-19 hosted)', () => {
  (dryRun ? test.skip : test)(dryRun ? `${name} (skipped: ${dryRun})` : name, () => {
    const env = hostedEnv(['dbUrl']);
    const before = counts(env.dbUrl);
    const report = parsePerfOutput(psql(env.dbUrl, ['--single-transaction', '-f', 'tests/hosted/perf/today_checks_p95.sql']));
    const after = counts(env.dbUrl);

    const out = path.join(repoRoot, 'reports', 'hosted');
    mkdirSync(out, { recursive: true });
    writeFileSync(path.join(out, 'cdm-perf.json'), `${JSON.stringify(report, null, 2)}\n`);

    expect(report.formula).toBe('p95 of 200 server-side calls after 20 warm-up');
    expect(report.results.map((r) => `${r.rpc}:${r.user}`).sort()).toEqual([
      'data_status:owner@nexa.test',
      'data_status:perf-multi@nexa.test',
      'today_checks:owner@nexa.test',
      'today_checks:perf-multi@nexa.test',
    ]);
    for (const r of report.results) {
      expect(r.n).toBe(200);
      expect(r.threshold_ms).toBe(50);
      expect(r.p95_ms).toBeLessThan(50);
      expect(r.pass).toBe(true);
    }
    expect(after).toBe(before);
  });
});
