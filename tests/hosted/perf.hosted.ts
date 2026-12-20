/**
 * 01b AC-17 (hosted, dev only): server-side p95 of `metrics.today_header()` on the D5 dataset.
 * Runs `tests/hosted/perf/today_header_p95.sql` with psql in one transaction ending in `rollback`;
 * writes `reports/hosted/perf.json`; asserts p95 < 50 ms for owner@nexa.test and
 * perf-multi@nexa.test, and that the `app.business` count is unchanged (the rollback held).
 */
import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';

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

const businessCount = (dbUrl: string) => Number(psql(dbUrl, ['-c', 'select count(*) from app.business']).trim());

describe('today_header p95 on D5 (AC-17)', () => {
  test('p95 < 50 ms for both users; nothing persists', () => {
    const env = hostedEnv(['dbUrl']);
    const before = businessCount(env.dbUrl);
    const report = parsePerfOutput(
      psql(env.dbUrl, ['--single-transaction', '-f', 'tests/hosted/perf/today_header_p95.sql']),
    );
    const after = businessCount(env.dbUrl);

    const out = path.join(repoRoot, 'reports', 'hosted');
    mkdirSync(out, { recursive: true });
    writeFileSync(path.join(out, 'perf.json'), `${JSON.stringify(report, null, 2)}\n`);

    expect(report.formula).toBe('p95 of 200 server-side calls after 20 warm-up');
    expect(report.results.map((r) => r.user).sort()).toEqual(['owner@nexa.test', 'perf-multi@nexa.test']);
    for (const r of report.results) {
      expect(r.n).toBe(200);
      expect(r.threshold_ms).toBe(50);
      expect(r.p95_ms).toBeLessThan(50);
      expect(r.pass).toBe(true);
    }
    expect(after).toBe(before);
  });
});
