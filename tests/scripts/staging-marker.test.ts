/**
 * 01c AC-9: `scripts/hosted/staging-marker.mjs` exports `check(env, exec)` → `{ code, lines }` (plan Decisions;
 * `exec(cmd, args)` → `{ status, stdout, stderr }`) and is a thin CLI over `process.env`.
 * - `E2E_TARGET` other than `staging` (unset, local, dev, prod, unknown) → code 0, lines
 *   [`staging-marker: not a staging run`], and no `exec` call (no connection).
 * - staging: one `psql` call asking whether schema `aiba_env_staging` exists (URL from `SUPABASE_DB_URL`); `t` →
 *   code 0; `f`, a psql error, unreadable output, a missing URL or a throwing exec → code 1 with exactly one line
 *   that holds no value (URL, password, ref). The fake psql echoes the URL and password in its output.
 * Synthetic ref `a…a`; the password is built at run time.
 */
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

import { runWithExec } from './helpers/exec-harness';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'staging-marker.mjs');
const REF = 'a'.repeat(20);
const PW = ['pw', 'PLANTED', String(process.pid)].join('-');
const URL_ = `postgresql://postgres.${REF}:${PW}@aws-0-ap-south-1.pooler.supabase.com:5432/postgres`;
const world = (marker: string) => ({ marker, url: URL_, password: PW });

test('01c: spawnExec drops inherited PG* variables (PGSERVICE would override the host), keeps the given ones', () => {
  const code = `import(${JSON.stringify(pathToFileURL(script).href)}).then((m) => {
    const r = m.spawnExec(process.execPath, ['-e', 'console.log(JSON.stringify(Object.keys(process.env).filter((k) => k.startsWith("PG")).sort()))'], { env: { PGHOST: 'x' } });
    process.stdout.write(r.stdout);
  });`;
  const res = spawnSync(process.execPath, ['-e', code], { encoding: 'utf8', env: { PATH: process.env.PATH ?? '', PGSERVICE: 'other', PGHOST: 'y' } });
  expect(JSON.parse(res.stdout)).toEqual(['PGHOST']);
});

type Res = { code: number; lines: string[] };
function check(env: Record<string, string>, marker = 't', extra: Record<string, unknown> = {}) {
  const rec = runWithExec(script, { fn: 'check', env, world: { ...world(marker), ...extra } });
  return { ...rec, res: rec.result as Res };
}

function expectOneCleanLine(r: ReturnType<typeof check>, code: number) {
  expect(r.result).not.toHaveProperty('harnessError');
  expect(r.res.code).toBe(code);
  expect(r.res.lines).toHaveLength(1);
  const text = JSON.stringify(r.res.lines) + r.stray;
  for (const v of [URL_, PW, 'PLANTED', REF, '://']) expect(text).not.toContain(v);
}

describe('staging-marker: not a staging run (AC-9)', () => {
  test.each([[{}], [{ E2E_TARGET: '' }], [{ E2E_TARGET: 'local' }], [{ E2E_TARGET: 'dev' }], [{ E2E_TARGET: 'prod' }], [{ E2E_TARGET: 'production' }]])(
    'env %j → exit 0 "staging-marker: not a staging run", no connection',
    (env) => {
      const r = check({ ...env, SUPABASE_DB_URL: URL_, SUPABASE_REF: REF });
      expect(r.result).not.toHaveProperty('harnessError');
      expect(r.res).toEqual({ code: 0, lines: ['staging-marker: not a staging run'] });
      expect(r.calls).toEqual([]);
    },
  );
});

describe('staging-marker: staging runs ask the database (AC-9)', () => {
  const env = { E2E_TARGET: 'staging', SUPABASE_DB_URL: URL_, SUPABASE_REF: REF };

  test('marker present (t) → exit 0 after one psql call about aiba_env_staging', () => {
    const r = check(env, 't');
    expect(r.result).not.toHaveProperty('harnessError');
    expect(r.res.code).toBe(0);
    expect(r.calls).toHaveLength(1);
    expect(r.calls[0].cmd).toBe('psql');
    expect(r.calls[0].args.join(' ')).toMatch(/aiba_env_staging/);
    expect(JSON.stringify(r.res.lines) + r.stray).not.toContain(PW);
  });

  test.each([
    ['marker absent (f)', 'f', {}],
    ['psql fails (output names the URL)', 'error', {}],
    ['unreadable output', 'maybe', {}],
    ['empty output', '', {}],
    ['exec throws', 't', { throwOn: 'psql' }],
  ])('%s → exit 1, one line, no value', (_n, marker, extra) => {
    expectOneCleanLine(check(env, marker, extra), 1);
  });

  test('SUPABASE_DB_URL missing → exit 1 without a connection', () => {
    const r = check({ E2E_TARGET: 'staging', SUPABASE_REF: REF });
    expectOneCleanLine(r, 1);
    expect(r.calls).toEqual([]);
  });
});

describe('staging-marker CLI', () => {
  const cli = (env: Record<string, string>) => {
    const res = spawnSync(process.execPath, [script], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000, env: { PATH: process.env.PATH ?? '', ...env } });
    return { status: res.status, out: `${res.stdout}${res.stderr}` };
  };

  test('E2E_TARGET=dev → exit 0, prints the not-a-staging-run line', () => {
    const r = cli({ E2E_TARGET: 'dev', SUPABASE_DB_URL: URL_ });
    expect(r.out).not.toMatch(/Cannot find module/);
    expect({ status: r.status, out: r.out.trim() }).toEqual({ status: 0, out: 'staging-marker: not a staging run' });
  });

  test('E2E_TARGET=staging without SUPABASE_DB_URL → exit 1, one line', () => {
    const r = cli({ E2E_TARGET: 'staging' });
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.out.trim().split('\n')).toHaveLength(1);
  });
});
