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
    // A8 V2: local mode pinned (setup only), so the ambient E2E_TARGET never changes the listing.
    env: { ...withoutJestVars(process.env), CI: '', DO_NOT_TRACK: '1', E2E_TARGET: 'local' },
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
  // Verifier F1: local mode pinned while the config loads (as listFiles/listSpecs do), so the
  // ambient E2E_TARGET never changes the project list; restored afterwards.
  const prev = process.env.E2E_TARGET;
  process.env.E2E_TARGET = 'local';
  try {
    let mod: { default?: { projects?: Project[] } } = {};
    jest.isolateModules(() => {
      // eslint-disable-next-line @typescript-eslint/no-require-imports
      mod = require(path.join(repoRoot, 'playwright.config.ts')) as { default?: { projects?: Project[] } };
    });
    return mod.default?.projects ?? [];
  } finally {
    if (prev === undefined) delete process.env.E2E_TARGET;
    else process.env.E2E_TARGET = prev;
  }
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

/**
 * 01b AC-20 (step 6): hosted mode. `E2E_TARGET` ≠ local → every project resolves `trace: 'off'` and
 * `video: 'off'`, and tests tagged `@local-only` (need Mailpit or real sends) are excluded by the
 * config; `e2e/hosted/**` (tagged `@hosted-only`) runs only in hosted mode. Local → `@hosted-only`
 * is excluded and `@local-only` tests still run.
 */
type ListedSpec = { file?: string; title?: string; tags?: string[]; tests?: { projectName?: string }[] };
type ListedSuite = { file?: string; specs?: ListedSpec[]; suites?: ListedSuite[] };

function listSpecs(env: NodeJS.ProcessEnv, extraArgs: string[] = []): { specs: ListedSpec[]; error: string } {
  const res = spawnSync('npx', ['playwright', 'test', '--list', '--reporter=json', ...extraArgs], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 110_000,
    env: { ...withoutJestVars(process.env), CI: '', DO_NOT_TRACK: '1', E2E_TARGET: '', ...env },
  });
  let parsed: { suites?: ListedSuite[]; errors?: { message?: string }[] } = {};
  try {
    parsed = JSON.parse(res.stdout) as typeof parsed;
  } catch {
    return { specs: [], error: `no JSON from playwright --list (status ${res.status}): ${res.stderr.split('\n')[0] ?? ''}` };
  }
  const specs: ListedSpec[] = [];
  const walk = (s: ListedSuite, file?: string) => {
    const f = s.file ?? file;
    for (const sp of s.specs ?? []) specs.push({ ...sp, file: (sp.file ?? f ?? '').split(path.sep).join('/') });
    (s.suites ?? []).forEach((c) => walk(c, f));
  };
  (parsed.suites ?? []).forEach((s) => walk(s));
  return { specs, error: (parsed.errors ?? []).map((e) => e.message ?? '').join(' | ') };
}

const hasTag = (s: ListedSpec, tag: string) => (s.tags ?? []).some((t) => t === tag || `@${t}` === tag) || (s.title ?? '').includes(tag);

type UseOpts = { trace?: unknown; video?: unknown };
type FullProject = Project & { use?: UseOpts };
type FullConfig = { use?: UseOpts; projects?: FullProject[] };

function loadConfigWith(target: string): FullConfig {
  const prev = process.env.E2E_TARGET;
  process.env.E2E_TARGET = target;
  try {
    let cfg: FullConfig = {};
    jest.isolateModules(() => {
      // eslint-disable-next-line @typescript-eslint/no-require-imports
      const mod = require(path.join(repoRoot, 'playwright.config.ts')) as { default?: FullConfig };
      cfg = mod.default ?? {};
    });
    return cfg;
  } finally {
    if (prev === undefined) delete process.env.E2E_TARGET;
    else process.env.E2E_TARGET = prev;
  }
}

describe('Playwright hosted mode (AC-20)', () => {
  test('E2E_TARGET=dev: every project resolves trace "off" and video "off"', () => {
    const cfg = loadConfigWith('dev');
    const projects = cfg.projects ?? [];
    expect(projects.length).toBeGreaterThan(0);
    const resolved = projects.map((p) => ({
      name: p.name,
      trace: p.use?.trace ?? cfg.use?.trace,
      video: p.use?.video ?? cfg.use?.video,
    }));
    expect(resolved).toEqual(projects.map((p) => ({ name: p.name, trace: 'off', video: 'off' })));
  });

  test('E2E_TARGET=dev: no @local-only test is listed, and the @hosted-only Sentry canary is', () => {
    const { specs, error } = listSpecs({ E2E_TARGET: 'dev' });
    expect(error).toBe('');
    expect(specs.filter((s) => hasTag(s, '@local-only')).map((s) => `${s.file} › ${s.title}`)).toEqual([]);
    expect(specs.some((s) => s.file === 'hosted/sentry-canary.spec.ts' && hasTag(s, '@hosted-only'))).toBe(true);
  });

  test('local: no @hosted-only test is listed in any project', () => {
    const { specs, error } = listSpecs({ E2E_TARGET: 'local' });
    expect(error).toBe('');
    expect(specs.length).toBeGreaterThan(0);
    expect(specs.filter((s) => hasTag(s, '@hosted-only') || s.file?.startsWith('hosted/')).map((s) => s.file)).toEqual([]);
  });

  test('local: @local-only tests are listed (they still run on the local stack)', () => {
    const { specs, error } = listSpecs({ E2E_TARGET: 'local' }, ['--grep', '@local-only']);
    expect(error).toBe('');
    expect(specs.map((s) => `${s.file} › ${s.title}`)).toContain(
      'auth.spec.ts › AC-1: known and unknown emails get the same OTP screen; one request with create_user',
    );
  });
});
