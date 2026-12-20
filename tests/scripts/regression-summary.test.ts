/**
 * 01b AC-30 (unit): `node scripts/regression-summary.mjs <artifacts-dir> --run-url <url> --target <t>
 *   --mode <m> --sha <sha> [--out <file>] [--ci-median <json file>]`.
 * Reads every `**\/*.xml` JUnit file and every `reports/hosted/*.json` under the dir and writes Markdown.
 *
 * Contract asserted here:
 * - header holds target, mode, sha, run URL and a UTC date (YYYY-MM-DD);
 * - one table row per JUnit report file, `| Suite | Env | Passed | Failed | Skipped | Errors |`: the
 *   Suite cell names the file (e.g. contains "jest" for `jest.xml`), the last four cells are integers
 *   counted from `<testcase>` elements (passed = no failure/error/skipped child);
 * - ≤ 20 failing test names per suite; names only — never `<failure>`/`<error>` bodies or `message`
 *   attributes, never `<system-out>`/`<system-err>` (planted markers in the fixtures must be absent);
 * - a hosted-checks table (heading contains "hosted checks") listing every check in `hosted.xml`;
 * - a perf table from `reports/hosted/perf.json` (dataset id, p95 per user, threshold);
 * - `--ci-median <file>` (the `ci-timing.mjs --json` output, spec `regression.yml` job 10) adds the AC-2
 *   line with the median;
 * - exit 1 when the dir holds no report at all, or when a file is not parseable (stderr names it).
 * Fixtures: `fixtures/junit/**` (good set) and `fixtures/junit-broken/broken.xml` (kept apart so the
 * plan's proof command over `fixtures/junit` prints the tables and exits 0).
 */
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'regression-summary.mjs');
const goodDir = path.join(repoRoot, 'fixtures', 'junit');
const brokenFile = path.join(repoRoot, 'fixtures', 'junit-broken', 'broken.xml');
const RUN_URL = 'https://example.invalid/acme/run/4242';
const SHA = '0000000';
const PLANTED = [
  'PLANTED-FAILURE-BODY-7f3a',
  'PLANTED-FAILURE-MESSAGE-1b4d',
  'PLANTED-SYSTEM-OUT-9c2e',
  'PLANTED-SYSTEM-ERR-5e8b',
];

let tmp: string;
beforeEach(() => {
  tmp = mkdtempSync(path.join(tmpdir(), 'aiba-summary-'));
});
afterEach(() => {
  rmSync(tmp, { recursive: true, force: true });
});

function run(dir: string, extra: string[] = []) {
  const res = spawnSync(
    process.execPath,
    [script, dir, '--run-url', RUN_URL, '--target', 'dev', '--mode', 'full', '--sha', SHA, ...extra],
    { cwd: repoRoot, encoding: 'utf8', timeout: 20_000 },
  );
  return { status: res.status, stdout: res.stdout, stderr: res.stderr, out: res.stdout + res.stderr };
}

type Counts = { passed: number; failed: number; skipped: number; errors: number };

/** Table rows whose first cell names `suite` and whose last four cells are integers. */
function suiteRows(md: string, suite: string): Counts[] {
  return md
    .split('\n')
    .filter((l) => l.trim().startsWith('|'))
    .map((l) => l.trim().replace(/^\||\|$/g, '').split('|').map((c) => c.trim()))
    .filter((cells) => cells.length >= 6 && cells[0].toLowerCase().includes(suite))
    .filter((cells) => cells.slice(-4).every((c) => /^\d+$/.test(c)))
    .map((cells) => {
      const [passed, failed, skipped, errors] = cells.slice(-4).map(Number);
      return { passed, failed, skipped, errors };
    });
}

describe('regression-summary on the good fixture set (AC-30)', () => {
  test('exit 0; header has target, mode, sha, run URL and a UTC date', () => {
    const r = run(goodDir);
    expect(r.status).toBe(0);
    for (const s of ['dev', 'full', SHA, RUN_URL]) expect(r.stdout).toContain(s);
    expect(r.stdout).toMatch(/\b\d{4}-\d{2}-\d{2}\b/);
  });

  test('has the suite table header', () => {
    const r = run(goodDir);
    expect(r.stdout).toMatch(/\|\s*Suite\s*\|\s*Env\s*\|\s*Passed\s*\|\s*Failed\s*\|\s*Skipped\s*\|\s*Errors\s*\|/);
  });

  test.each([
    ['jest', { passed: 5, failed: 1, skipped: 1, errors: 0 }],
    ['pgtap', { passed: 3, failed: 1, skipped: 1, errors: 1 }],
    ['e2e', { passed: 2, failed: 23, skipped: 1, errors: 0 }],
    ['maestro', { passed: 2, failed: 0, skipped: 0, errors: 0 }],
    ['hosted', { passed: 3, failed: 1, skipped: 0, errors: 0 }],
  ] as const)('one row for %s with counts from <testcase> elements', (suite, counts) => {
    const r = run(goodDir);
    expect(suiteRows(r.stdout, suite)).toEqual([counts]);
  });

  test('failing names are listed, at most 20 per suite (e2e has 23)', () => {
    const r = run(goodDir);
    const e2eNames = Array.from({ length: 23 }, (_, i) => `e2e failing case ${String(i + 1).padStart(2, '0')}`);
    const shown = e2eNames.filter((n) => r.stdout.includes(n));
    expect(shown.length).toBe(20);
    for (const n of ['jest failing case 01', 'pgtap failing case 01', 'pgtap erroring case 01', 'auth config: no findings']) {
      expect(r.stdout).toContain(n);
    }
  });

  test('never prints failure/error bodies, failure messages, system-out or system-err', () => {
    const r = run(goodDir);
    expect(r.status).toBe(0);
    for (const m of PLANTED) expect(r.out).not.toContain(m);
  });

  test('hosted-checks table lists every hosted check', () => {
    const r = run(goodDir);
    expect(r.stdout).toMatch(/hosted checks/i);
    for (const n of [
      'drift: migration history matches files',
      'auth config: no findings',
      'exposure: db_schema is metrics',
      'perf: today_header p95 under threshold',
    ]) {
      expect(r.stdout).toContain(n);
    }
  });

  test('perf table from reports/hosted/perf.json', () => {
    const r = run(goodDir);
    expect(r.stdout).toMatch(/perf/i);
    for (const s of ['D5-1000b-5000u-multi20', 'today_header', '7.4', '9.8', '50']) expect(r.stdout).toContain(s);
  });

  test('--ci-median <file> adds the AC-2 median line', () => {
    const f = path.join(tmp, 'ci-median.json');
    writeFileSync(f, `${JSON.stringify({ median_min: 8.5, n: 10 })}\n`);
    const r = run(goodDir, ['--ci-median', f]);
    expect(r.status).toBe(0);
    const line = r.stdout.split('\n').find((l) => /median/i.test(l) && l.includes('8.5'));
    expect(line).toBeDefined();
  });

  test('--out <file> writes the Markdown to the file', () => {
    const outFile = path.join(tmp, 'summary.md');
    const r = run(goodDir, ['--out', outFile]);
    expect(r.status).toBe(0);
    expect(existsSync(outFile)).toBe(true);
    const md = readFileSync(outFile, 'utf8');
    expect(md).toContain(RUN_URL);
    expect(suiteRows(md, 'jest')).toEqual([{ passed: 5, failed: 1, skipped: 1, errors: 0 }]);
  });
});

describe('regression-summary failure modes (AC-30)', () => {
  test('empty dir → exit 1 with a "no report" reason', () => {
    const r = run(tmp);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.stderr).toMatch(/report/i);
  });

  test('a file that is not parseable → exit 1 and stderr names the file', () => {
    cpSync(goodDir, tmp, { recursive: true });
    mkdirSync(path.join(tmp, 'db-junit'), { recursive: true });
    cpSync(brokenFile, path.join(tmp, 'db-junit', 'broken.xml'));
    const r = run(tmp);
    expect(r.status).toBe(1);
    expect(r.stderr).toContain('broken.xml');
  });
});

/**
 * 01b AC-30 amendment A1: the excluded `@local-only` count comes from every `**\/local-only.list.json`
 * under the artifacts dir (raw stdout of `playwright test --list --grep @local-only --reporter=json`).
 * Count = entries in `tests[]` of every `specs[]` element, walking `suites[]` recursively, summed over
 * files. Line exactly `Excluded @local-only tests: <n>`; no file → `... not reported` (exit 0); file not
 * JSON or without a top-level `suites` array → exit 1 naming the file; the file alone is not a report.
 * Fixture `fixtures/junit/e2e/local-only.list.json`: 3 specs over 2 nested suite levels, 5 tests
 * (1 + 2 projects + 2 projects).
 */
describe('regression-summary excluded @local-only count (AC-30, A1)', () => {
  const listName = 'local-only.list.json';
  const listFixture = path.join(goodDir, 'e2e', listName);
  const countLine = (n: number | string) => new RegExp(`^[^\\n]*Excluded @local-only tests: ${n}(?![\\w])[^\\n]*$`, 'm');

  test('the good fixture set prints the count line with n = 5', () => {
    const r = run(goodDir);
    expect(r.status).toBe(0);
    expect(r.stdout).toMatch(countLine(5));
    expect(r.stdout).not.toMatch(/not reported/);
  });

  test('counts are summed over every local-only.list.json at any depth', () => {
    cpSync(goodDir, tmp, { recursive: true });
    mkdirSync(path.join(tmp, 'e2e-reports', 'reports', 'e2e'), { recursive: true });
    cpSync(listFixture, path.join(tmp, 'e2e-reports', 'reports', 'e2e', listName));
    const r = run(tmp);
    expect(r.status).toBe(0);
    expect(r.stdout).toMatch(countLine(10));
  });

  test('no list file → "not reported", exit 0, tables still printed', () => {
    cpSync(goodDir, tmp, { recursive: true });
    rmSync(path.join(tmp, 'e2e', listName));
    const r = run(tmp);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(0);
    expect(r.stdout).toMatch(countLine('not reported'));
    expect(suiteRows(r.stdout, 'jest')).toEqual([{ passed: 5, failed: 1, skipped: 1, errors: 0 }]);
  });

  test.each([
    ['not JSON', '{ "suites": [ truncated'],
    ['JSON without a top-level suites array', `${JSON.stringify({ config: {}, errors: [], stats: {} })}\n`],
    ['suites is not an array', `${JSON.stringify({ suites: { title: 'x' } })}\n`],
  ])('a broken list file (%s) → exit 1 and stderr names it', (_n, body) => {
    cpSync(goodDir, tmp, { recursive: true });
    rmSync(path.join(tmp, 'e2e', listName));
    mkdirSync(path.join(tmp, 'e2e-reports'), { recursive: true });
    writeFileSync(path.join(tmp, 'e2e-reports', listName), body);
    const r = run(tmp);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.stderr).toContain(listName);
  });

  test('a dir holding only a list file has no report → exit 1', () => {
    mkdirSync(path.join(tmp, 'e2e'), { recursive: true });
    cpSync(listFixture, path.join(tmp, 'e2e', listName));
    const r = run(tmp);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.stderr).toMatch(/report/i);
  });

  test('the list file does not add a suite row', () => {
    const r = run(goodDir);
    expect(r.status).toBe(0);
    expect(suiteRows(r.stdout, 'local-only')).toEqual([]);
  });
});

/**
 * 01b A7: smoke mode uploads only `smoke-reports` (Playwright JUnit `reports/junit/e2e.xml`), so the
 * summary job's artifacts dir holds `smoke-reports/e2e.xml` alone. The script must summarise it
 * (exit 0, Env = target) without any fallback. Fixture kept apart from `fixtures/junit` (like
 * `junit-broken`) so the good-set row counts above stay unchanged.
 */
describe('regression-summary on a smoke-only artifacts dir (01b A7)', () => {
  const smokeDir = path.join(repoRoot, 'fixtures', 'junit-smoke-only');

  test('only smoke-reports/e2e.xml with --target prod --mode smoke → exit 0, one suite row with Env prod', () => {
    expect(existsSync(path.join(smokeDir, 'smoke-reports', 'e2e.xml'))).toBe(true);
    const res = spawnSync(
      process.execPath,
      [script, smokeDir, '--run-url', RUN_URL, '--target', 'prod', '--mode', 'smoke', '--sha', SHA],
      { cwd: repoRoot, encoding: 'utf8', timeout: 20_000 },
    );
    expect(res.stderr).toBe('');
    expect(res.status).toBe(0);
    for (const s of ['prod', 'smoke', SHA, RUN_URL]) expect(res.stdout).toContain(s);
    const rows = res.stdout
      .split('\n')
      .filter((l) => l.trim().startsWith('|'))
      .map((l) => l.trim().replace(/^\||\|$/g, '').split('|').map((c) => c.trim()))
      .filter((cells) => cells.length >= 6 && cells.slice(-4).every((c) => /^\d+$/.test(c)));
    expect(rows).toEqual([['smoke-reports/e2e.xml', 'prod', '3', '0', '1', '0']]);
    expect(res.stdout).toMatch(/^[^\n]*Excluded @local-only tests: not reported[^\n]*$/m);
  });
});
