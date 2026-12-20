/**
 * 01b AC-21 / AC-22 (config): Playwright projects, checked through Playwright's own resolution
 * (`playwright test --list --project=<p> --reporter=json`; listing runs no globalSetup, no
 * webServer, no browser) plus the exported config object.
 * - `smoke` = every `e2e/smoke/*.spec.ts` + `e2e/api/exposure.spec.ts`, never `*.selftest.spec.ts`,
 *   no `dependencies` (no `setup`, so no admin key and no Mailpit).
 * - `local-selftest` runs exactly `e2e/smoke/write-guard.selftest.spec.ts`.
 * - `web` runs neither `smoke/**`, `hosted/**` nor self-tests.
 */
import { spawnSync } from 'node:child_process';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
jest.setTimeout(120_000);

function withoutJestVars(env: NodeJS.ProcessEnv): NodeJS.ProcessEnv {
  return Object.fromEntries(Object.entries(env).filter(([k]) => !k.startsWith('JEST_')));
}

type Suite = { file?: string; suites?: Suite[] };

function listFiles(project: string): { files: string[]; error: string } {
  const res = spawnSync('npx', ['playwright', 'test', '--list', `--project=${project}`, '--reporter=json'], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 110_000,
    // Playwright refuses to run when it sees Jest's worker variables; drop them for the child.
    env: { ...withoutJestVars(process.env), CI: '', DO_NOT_TRACK: '1' },
  });
  let parsed: { suites?: Suite[]; errors?: { message?: string }[] } = {};
  try {
    parsed = JSON.parse(res.stdout) as typeof parsed;
  } catch {
    return { files: [], error: `no JSON from playwright --list (status ${res.status}): ${res.stderr.split('\n')[0] ?? ''}` };
  }
  const files = new Set<string>();
  const walk = (s: Suite) => {
    if (s.file) files.add(s.file.split(path.sep).join('/'));
    (s.suites ?? []).forEach(walk);
  };
  (parsed.suites ?? []).forEach(walk);
  return { files: [...files].sort(), error: (parsed.errors ?? []).map((e) => e.message ?? '').join(' | ') };
}

type Project = { name?: string; dependencies?: string[] };

function loadProjects(): Project[] {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const mod = require(path.join(repoRoot, 'playwright.config.ts')) as { default?: { projects?: Project[] } };
  return mod.default?.projects ?? [];
}

describe('Playwright project "smoke" (AC-21)', () => {
  test('lists every smoke spec and exposure.spec.ts, and nothing else', () => {
    const { files, error } = listFiles('smoke');
    expect(error).toBe('');
    expect(files).toEqual([
      'api/exposure.spec.ts',
      'smoke/app-opens.spec.ts',
      'smoke/auth-redirect.spec.ts',
      'smoke/health.spec.ts',
    ]);
  });

  test('has no dependencies (no setup project → no admin key, no Mailpit)', () => {
    const smoke = loadProjects().find((p) => p.name === 'smoke');
    expect(smoke).toBeDefined();
    expect(smoke?.dependencies ?? []).toEqual([]);
  });
});

describe('Playwright project "local-selftest" (AC-22)', () => {
  test('exists and runs exactly the write-guard self-test', () => {
    expect(loadProjects().some((p) => p.name === 'local-selftest')).toBe(true);
    const { files } = listFiles('local-selftest');
    expect(files).toEqual(['smoke/write-guard.selftest.spec.ts']);
  });
});

describe('Playwright project "web"', () => {
  test('runs no smoke, hosted or self-test files', () => {
    const { files, error } = listFiles('web');
    expect(error).toBe('');
    expect(files.length).toBeGreaterThan(0);
    expect(files.filter((f) => /^(smoke|hosted)\/|selftest/.test(f))).toEqual([]);
  });
});
