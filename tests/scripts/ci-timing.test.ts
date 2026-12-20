/**
 * 01b AC-2 (unit): `scripts/ci-timing.mjs`.
 * Contract (plan step 2):
 * - `export function median(runs: { startedAt, completedAt, code }[]): number` — median wall time in
 *   **minutes** (`completedAt − startedAt`; `completedAt` = last job end) over runs with `code === true`
 *   only (docs-only runs, `code === false`, are excluded). Odd count → middle value; even → mean of the two.
 * - CLI `node scripts/ci-timing.mjs --workflow ci.yml --last 10 --from-file <json>` reads the runs from
 *   the file instead of calling `gh` (tests never call `gh`), keeps the newest 10 code runs by
 *   `startedAt` (file order is not trusted), prints the median; exit 1 when fewer than 10 code runs
 *   exist (prints how many it found) or when the median > 10 min. `--json` prints `{ median_min, n }`.
 * Fixtures `fixtures/ci/*.json` (synthetic run ids and times).
 */
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'ci-timing.mjs');
const fixture = (name: string) => path.join(repoRoot, 'fixtures', 'ci', name);
const runsOf = (name: string): unknown => JSON.parse(readFileSync(fixture(name), 'utf8'));

function cli(args: string[]) {
  const res = spawnSync(process.execPath, [script, '--workflow', 'ci.yml', '--last', '10', ...args], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 20_000,
    // No GITHUB_TOKEN / GH_TOKEN: --from-file must not need gh.
    env: { PATH: process.env.PATH ?? '', HOME: process.env.HOME ?? '' },
  });
  return { status: res.status, stdout: res.stdout, stderr: res.stderr, out: res.stdout + res.stderr };
}

describe('median(runs) (AC-2 unit)', () => {
  test('odd count (11 code runs) → middle value 6', () => {
    expect(callExport(script, 'median', [runsOf('runs-odd.json')])).toEqual({ ok: true, value: 6 });
  });

  test('even count (10 code runs) → mean of the middle two, 8.5', () => {
    expect(callExport(script, 'median', [runsOf('runs-even.json')])).toEqual({ ok: true, value: 8.5 });
  });

  test('docs-only runs (code=false) are excluded → 7 (6 if they were counted)', () => {
    expect(callExport(script, 'median', [runsOf('runs-docs-only.json')])).toEqual({ ok: true, value: 7 });
  });
});

describe('ci-timing CLI with --from-file (AC-2)', () => {
  test('10 code runs, median 8.5 ≤ 10 → exit 0 and prints the median', () => {
    const r = cli(['--from-file', fixture('runs-even.json')]);
    expect({ status: r.status, hasMedian: r.stdout.includes('8.5') }).toEqual({ status: 0, hasMedian: true });
  });

  test('--json prints { median_min, n }', () => {
    const r = cli(['--from-file', fixture('runs-even.json'), '--json']);
    expect(r.status).toBe(0);
    expect(JSON.parse(r.stdout.trim())).toEqual({ median_min: 8.5, n: 10 });
  });

  test('takes the newest 10 code runs by startedAt (11 in a shuffled file) → 5.5', () => {
    const r = cli(['--from-file', fixture('runs-odd.json'), '--json']);
    expect(r.status).toBe(0);
    expect(JSON.parse(r.stdout.trim())).toEqual({ median_min: 5.5, n: 10 });
  });

  test('docs-only runs are not counted: 10 code runs among 15 → median 7, n 10', () => {
    const r = cli(['--from-file', fixture('runs-docs-only.json'), '--json']);
    expect(r.status).toBe(0);
    expect(JSON.parse(r.stdout.trim())).toEqual({ median_min: 7, n: 10 });
  });

  test('fewer than 10 code runs (7 of 11 completed) → exit 1 and prints how many it found', () => {
    const r = cli(['--from-file', fixture('runs-short.json')]);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.out).toMatch(/\b7\b/);
  });

  test('median 13.5 > 10 min → exit 1 and prints the median', () => {
    const r = cli(['--from-file', fixture('runs-slow.json')]);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.out).toContain('13.5');
  });
});
