/**
 * 01b step 6 (AC-15–AC-19 plumbing): hosted Jest tests run only through `npm run test:hosted`.
 * - root script `test:hosted` = `jest -c jest.hosted.config.js --ci`;
 * - `jest.hosted.config.js` lists exactly `tests/hosted/**\/*.hosted.ts` and writes JUnit to
 *   `reports/junit/hosted.xml`;
 * - the default `npm run test` never lists a `*.hosted.ts` file but keeps `tests/hosted/lib/*.test.ts`.
 * Checked with Jest's own resolution (`--listTests`), which runs no test.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
jest.setTimeout(120_000);

const withoutJestVars = (env: NodeJS.ProcessEnv) =>
  Object.fromEntries(Object.entries(env).filter(([k]) => !k.startsWith('JEST_')));

function listTests(args: string[]): string[] {
  const res = spawnSync('npx', ['jest', ...args, '--listTests', '--json'], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 110_000,
    env: withoutJestVars(process.env),
  });
  if (res.status !== 0) throw new Error(`jest --listTests exited ${res.status}: ${res.stderr.split('\n')[0] ?? ''}`);
  return (JSON.parse(res.stdout) as string[]).map((f) => path.relative(repoRoot, f).split(path.sep).join('/')).sort();
}

const hostedFiles = () =>
  readdirSync(path.join(repoRoot, 'tests', 'hosted'))
    .filter((f) => f.endsWith('.hosted.ts'))
    .map((f) => `tests/hosted/${f}`)
    .sort();

describe('npm run test:hosted (01b step 6)', () => {
  test('root package.json script test:hosted = "jest -c jest.hosted.config.js --ci"', () => {
    const pkg = JSON.parse(readFileSync(path.join(repoRoot, 'package.json'), 'utf8')) as { scripts?: Record<string, string> };
    expect(pkg.scripts?.['test:hosted']).toBe('jest -c jest.hosted.config.js --ci');
  });

  test('jest.hosted.config.js exists and lists exactly the *.hosted.ts files', () => {
    expect(existsSync(path.join(repoRoot, 'jest.hosted.config.js'))).toBe(true);
    expect(hostedFiles()).toEqual([
      'tests/hosted/actions.hosted.ts',
      'tests/hosted/cdm-perf.hosted.ts',
      'tests/hosted/cdm.hosted.ts',
      'tests/hosted/config.hosted.ts',
      'tests/hosted/fixture.hosted.ts',
      'tests/hosted/health.hosted.ts',
      'tests/hosted/metrics.hosted.ts',
      'tests/hosted/perf.hosted.ts',
      'tests/hosted/replica.hosted.ts',
    ]);
    expect(listTests(['-c', 'jest.hosted.config.js'])).toEqual(hostedFiles());
  });

  test('jest.hosted.config.js writes JUnit to reports/junit/hosted.xml', () => {
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const cfg = require(path.join(repoRoot, 'jest.hosted.config.js')) as { reporters?: unknown[] };
    const junit = (cfg.reporters ?? []).find((r) => Array.isArray(r) && r[0] === 'jest-junit') as
      | [string, { outputDirectory?: string; outputName?: string }]
      | undefined;
    expect(junit).toBeDefined();
    expect(path.join(junit?.[1].outputDirectory ?? '', junit?.[1].outputName ?? '')).toBe(path.join('reports', 'junit', 'hosted.xml'));
  });
});

describe('default npm run test (01b step 6)', () => {
  test('lists no *.hosted.ts file and keeps tests/hosted/lib/*.test.ts', () => {
    const files = listTests([]);
    expect(files.filter((f) => f.endsWith('.hosted.ts'))).toEqual([]);
    expect(files).toEqual(
      expect.arrayContaining([
        'tests/hosted/lib/admin-target.test.ts',
        'tests/hosted/lib/auth-config.test.ts',
        'tests/hosted/lib/hosted-env.test.ts',
      ]),
    );
  });
});
