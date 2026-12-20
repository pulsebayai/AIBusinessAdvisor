/**
 * 01b AC-9 (unit): `node scripts/hosted/preflight.mjs --target <dev|staging|prod> --mode <full|smoke|deploy>`.
 * Env: `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` (the target environment's
 * variables), `GITHUB_OUTPUT` (file). Refs allowlist: `.claude/hooks/refs.json` `dev`.
 * Exit 1 with a one-line reason when: prod + full ("prod accepts smoke only"); staging + full
 * ("staging full regression ships with 01c"); any of the three variables empty (reason
 * "environment '<t>' is not configured: <NAMES> missing; see sdlc/releases/README.md", names only,
 * never values); URL host ≠ `<SUPABASE_REF>.supabase.co`; target dev with a ref not in refs.json
 * `dev`; target staging/prod whose ref **is** the dev ref; mode `deploy` with target ≠ dev.
 * Otherwise exit 0 and append `target=…`, `mode=…`, `ref=…` lines to `$GITHUB_OUTPUT`.
 * Also fail closed (non-zero, nothing written) on an unknown or missing target/mode.
 * Tested through the CLI with a clean env (no inherited Supabase variables). Synthetic refs only.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'preflight.mjs');
const DEV_REF = 'yyzwkuhxkuodzpatpkfc';
const OTHER_REF = 'bbbbbbbbbbbbbbbbbbbb';
const KEY = ['sb', 'publishable', 'PLANTEDKEYVALUE0123456789'].join('_');

let tmp: string;
let outFile: string;
beforeEach(() => {
  tmp = mkdtempSync(path.join(tmpdir(), 'aiba-preflight-'));
  outFile = path.join(tmp, 'github_output');
  writeFileSync(outFile, '');
});
afterEach(() => {
  rmSync(tmp, { recursive: true, force: true });
});

const envFor = (ref: string): Record<string, string> => ({
  SUPABASE_REF: ref,
  SUPABASE_URL: `https://${ref}.supabase.co`,
  SUPABASE_PUBLISHABLE_KEY: KEY,
});

function preflight(args: string[], vars: Record<string, string>) {
  const res = spawnSync(process.execPath, [script, ...args], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 20_000,
    env: { PATH: process.env.PATH ?? '', GITHUB_OUTPUT: outFile, ...vars },
  });
  const written = existsSync(outFile) ? readFileSync(outFile, 'utf8') : '';
  return { status: res.status, stdout: res.stdout, stderr: res.stderr, out: res.stdout + res.stderr, written };
}

function expectRefusal(r: ReturnType<typeof preflight>, reason: string | RegExp) {
  expect(r.out).not.toMatch(/Cannot find module/);
  expect(r.status).toBe(1);
  const line = r.stderr.trim();
  expect(line).not.toBe('');
  expect(line.split('\n')).toHaveLength(1); // one-line reason
  if (typeof reason === 'string') expect(line).toContain(reason);
  else expect(line).toMatch(reason);
  expect(r.written).toBe('');
}

describe('preflight refusals (AC-9)', () => {
  test('prod + full → "prod accepts smoke only"', () => {
    expectRefusal(preflight(['--target', 'prod', '--mode', 'full'], envFor(OTHER_REF)), 'prod accepts smoke only');
  });

  test('staging + full → "staging full regression ships with 01c"', () => {
    expectRefusal(
      preflight(['--target', 'staging', '--mode', 'full'], envFor(OTHER_REF)),
      'staging full regression ships with 01c',
    );
  });

  const NAMES = ['SUPABASE_REF', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY'] as const;

  test.each([...NAMES, NAMES.join(',')])('missing %s (prod + smoke) → names listed, values never printed', (list) => {
    const missing = list.split(',');
    const vars = envFor(OTHER_REF);
    for (const n of missing) vars[n] = '';
    const r = preflight(['--target', 'prod', '--mode', 'smoke'], vars);
    expectRefusal(r, "environment 'prod' is not configured:");
    for (const n of missing) expect(r.stderr).toContain(n);
    expect(r.stderr).toContain('see sdlc/releases/README.md');
    expect(r.out).not.toContain(KEY);
    expect(r.out).not.toContain(OTHER_REF);
  });

  test('variables unset (not just empty) on dev → names listed', () => {
    const r = preflight(['--target', 'dev', '--mode', 'full'], {});
    expectRefusal(r, "environment 'dev' is not configured:");
    for (const n of NAMES) expect(r.stderr).toContain(n);
  });

  test.each([
    ['another ref', `https://${OTHER_REF}.supabase.co`],
    ['loopback', 'http://127.0.0.1:54321'],
    ['ref as a prefix of another host', `https://${DEV_REF}.supabase.co.example.com`],
    ['other domain', `https://${DEV_REF}.example.com`],
  ])('dev: URL host is not <SUPABASE_REF>.supabase.co (%s) → refused', (_n, url) => {
    const r = preflight(['--target', 'dev', '--mode', 'full'], { ...envFor(DEV_REF), SUPABASE_URL: url });
    expectRefusal(r, /\S/);
    expect(r.out).not.toContain(KEY);
  });

  test('dev: ref not in refs.json dev → refused', () => {
    expectRefusal(preflight(['--target', 'dev', '--mode', 'full'], envFor(OTHER_REF)), /\S/);
  });

  test.each([
    ['staging', 'smoke'],
    ['prod', 'smoke'],
  ])('%s + %s with the dev ref → refused', (target, mode) => {
    expectRefusal(preflight(['--target', target, '--mode', mode], envFor(DEV_REF)), /\S/);
  });

  test.each([
    ['staging', 'deploy'],
    ['prod', 'deploy'],
  ])('mode deploy with target %s → refused', (target, mode) => {
    expectRefusal(preflight(['--target', target, '--mode', mode], envFor(OTHER_REF)), /\S/);
  });

  test.each([
    ['unknown target', ['--target', 'local', '--mode', 'smoke']],
    ['missing target', ['--mode', 'smoke']],
    ['unknown mode', ['--target', 'dev', '--mode', 'quick']],
    ['missing mode', ['--target', 'dev']],
  ])('%s → fails closed', (_n, args) => {
    const r = preflight(args, envFor(DEV_REF));
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).not.toBe(0);
    expect(r.status).not.toBeNull();
    expect(r.written).toBe('');
  });
});

describe('preflight happy paths write outputs (AC-9)', () => {
  test.each([
    ['dev', 'full', DEV_REF],
    ['dev', 'smoke', DEV_REF],
    ['dev', 'deploy', DEV_REF],
    ['staging', 'smoke', OTHER_REF],
    ['prod', 'smoke', OTHER_REF],
  ])('%s + %s → exit 0, writes target/mode/ref', (target, mode, ref) => {
    const r = preflight(['--target', target, '--mode', mode], envFor(ref));
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    const lines = r.written.split('\n').filter(Boolean);
    expect(lines).toEqual(expect.arrayContaining([`target=${target}`, `mode=${mode}`, `ref=${ref}`]));
    expect(r.out).not.toContain(KEY);
  });
});
