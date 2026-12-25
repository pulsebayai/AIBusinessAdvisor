/**
 * 01b AC-9 (unit): `node scripts/hosted/preflight.mjs --target <dev|staging|prod> --mode <full|smoke|deploy>`.
 * Env: `SUPABASE_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` (the target environment's
 * variables), `GITHUB_OUTPUT` (file). Refs allowlist: `.claude/hooks/refs.json` `dev`.
 * Exit 1 with a one-line reason when: prod + full ("prod accepts smoke only"); any of the three variables empty (reason
 * "environment '<t>' is not configured: <NAMES> missing; see sdlc/releases/README.md", names only,
 * never values); URL host ≠ `<SUPABASE_REF>.supabase.co`; target dev with a ref not in refs.json
 * `dev`; target staging/prod whose ref **is** the dev ref; mode `deploy` with target prod.
 * 01c AC-7 (spec "Existing tests changed"): staging + full and staging + deploy move from refused to allowed, with
 * the same required names as dev; the dev ref stays refused for staging.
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

const DB_PW = ['dbpw', 'PLANTEDPASS', String(process.pid)].join('-');
const POOLER = 'aws-0-ap-south-1.pooler.supabase.com';
const poolerUrl = (ref: string) => `postgresql://postgres.${ref}:${DB_PW}@${POOLER}:5432/postgres`;
const directUrl = (ref: string) => `postgresql://postgres:${DB_PW}@db.${ref}.supabase.co:5432/postgres`;

// A12 (flagged helper change): synthetic public-shape Sentry DSN on the reserved .example.invalid
// host; the 32-hex key part is built at run time (no DSN-shaped literal in the repo).
const DSN_KEY = Array.from({ length: 32 }, (_, i) => ((i * 7 + process.pid) % 16).toString(16)).join('');
const DSN = ['https://', DSN_KEY, '@o0.ingest.example.invalid/0'].join('');

// A8 (flagged helper change): envFor gains SUPABASE_DB_URL (synthetic pooler URL for that ref,
// run-time password), so the dev full/deploy URL/ref cases still reach their own rule.
// A12 (flagged helper change): envFor gains SENTRY_DSN, so the dev + full happy path and the full
// URL/ref/DB-URL refusal cases still reach their own rule instead of the new missing-DSN rule.
// A14 (flagged helper change): envFor gains REGRESSION_ASSIGNEE (a synthetic login built at run
// time), so every smoke/full happy path and every URL/ref/DB-URL refusal case still reaches its own
// rule instead of the new missing-assignee rule.
const ASSIGNEE = ['aiba', 'assignee', String(process.pid)].join('-');
const envFor = (ref: string): Record<string, string> => ({
  SUPABASE_REF: ref,
  SUPABASE_URL: `https://${ref}.supabase.co`,
  SUPABASE_PUBLISHABLE_KEY: KEY,
  SUPABASE_DB_URL: poolerUrl(ref),
  SENTRY_DSN: DSN,
  REGRESSION_ASSIGNEE: ASSIGNEE,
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

  // 01c AC-7: was 'staging + full → "staging full regression ships with 01c"'; staging + full is now allowed
  // (happy path below). The refusal that stays: staging with the dev ref, in every mode.
  test.each(['full', 'deploy'])('01c: staging + %s with the dev ref → refused', (mode) => {
    expectRefusal(preflight(['--target', 'staging', '--mode', mode], envFor(DEV_REF)), /\S/);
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
    expect(r.stderr).toContain('SUPABASE_DB_URL'); // A8: fourth required variable in full/deploy
    expect(r.stderr).toContain('SENTRY_DSN'); // A12: fifth required variable in full
    expect(r.stderr).toContain('REGRESSION_ASSIGNEE'); // A14: required in full and smoke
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

  // 01c AC-7: staging + deploy moved to the happy paths; prod + deploy stays refused.
  test.each([['prod', 'deploy']])('mode deploy with target %s → refused', (target, mode) => {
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

/**
 * 01b A8 R1(a): in modes full and deploy `SUPABASE_DB_URL` is a fourth required variable (named when
 * missing) and, after the URL/ref checks, `classifyPgUrl(SUPABASE_DB_URL)` must be `hosted` with a ref
 * equal to `SUPABASE_REF`; refusals name variables only, never the ref, URL or password. smoke ignores it.
 */
describe('preflight: SUPABASE_DB_URL (A8 R1)', () => {
  const OTHER_DB_REF = 'c'.repeat(20);

  function expectNoValues(r: ReturnType<typeof preflight>) {
    expect(r.out).not.toContain(DB_PW);
    expect(r.out).not.toContain('PLANTEDPASS');
    expect(r.out).not.toContain('://');
    expect(r.out).not.toContain(DEV_REF);
    expect(r.out).not.toContain(OTHER_DB_REF);
    expect(r.out).not.toContain(OTHER_REF);
    expect(r.out).not.toContain(KEY);
  }

  test.each([
    ['full', 'empty'],
    ['full', 'unset'],
    ['deploy', 'empty'],
    ['deploy', 'unset'],
  ])('dev + %s with SUPABASE_DB_URL %s → "not configured", name listed', (mode, how) => {
    const vars = envFor(DEV_REF);
    if (how === 'empty') vars.SUPABASE_DB_URL = '';
    else delete vars.SUPABASE_DB_URL;
    const r = preflight(['--target', 'dev', '--mode', mode], vars);
    expectRefusal(r, "environment 'dev' is not configured:");
    expect(r.stderr).toContain('SUPABASE_DB_URL');
    expect(r.stderr).not.toMatch(/SUPABASE_URL\b|SUPABASE_REF\b|SUPABASE_PUBLISHABLE_KEY/);
    expect(r.stderr).not.toContain('REGRESSION_ASSIGNEE'); // A14: tightening, still only SUPABASE_DB_URL named
    expectNoValues(r);
  });

  const badDbUrls: [string, string][] = [
    ['pooler URL of another ref', poolerUrl(OTHER_DB_REF)],
    ['direct URL of another ref', directUrl(OTHER_DB_REF)],
    ['two @ in the authority', `postgresql://u:${DB_PW}@localhost:1@db.${DEV_REF}.supabase.co/postgres`],
    ['host= in the query', `postgresql://postgres:${DB_PW}@127.0.0.1:54322/postgres?host=db.${DEV_REF}.supabase.co`],
    ['loopback', `postgresql://postgres:${DB_PW}@127.0.0.1:54322/postgres`],
    ['not a Postgres URL', `https://${DEV_REF}.supabase.co`],
  ];

  test.each(['full', 'deploy'].flatMap((mode) => badDbUrls.map(([n, u]) => [mode, n, u] as const)))(
    'dev + %s, SUPABASE_DB_URL %s → refused, no ref/URL/password printed',
    (mode, _n, url) => {
      const r = preflight(['--target', 'dev', '--mode', mode], { ...envFor(DEV_REF), SUPABASE_DB_URL: url });
      expectRefusal(r, /\S/);
      expectNoValues(r);
    },
  );

  test.each([
    ['prod', OTHER_REF],
    ['staging', OTHER_REF],
    ['dev', DEV_REF],
  ])('%s + smoke without SUPABASE_DB_URL → exit 0 (smoke ignores it)', (target, ref) => {
    const vars = envFor(ref);
    delete vars.SUPABASE_DB_URL;
    const r = preflight(['--target', target, '--mode', 'smoke'], vars);
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expect(r.written.split('\n').filter(Boolean)).toEqual(expect.arrayContaining([`target=${target}`, 'mode=smoke', `ref=${ref}`]));
  });

  test('prod + smoke with a foreign SUPABASE_DB_URL → still exit 0 (ignored)', () => {
    const r = preflight(['--target', 'prod', '--mode', 'smoke'], { ...envFor(OTHER_REF), SUPABASE_DB_URL: poolerUrl(OTHER_DB_REF) });
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
  });

  test.each(['full', 'deploy'])('dev + %s with the dev direct-host URL → exit 0', (mode) => {
    const r = preflight(['--target', 'dev', '--mode', mode], { ...envFor(DEV_REF), SUPABASE_DB_URL: directUrl(DEV_REF) });
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expectNoValues({ ...r, out: r.out.replace(`ref=${DEV_REF}`, '') });
  });
});

/**
 * 01b A12 R1: in mode full `SENTRY_DSN` is a fifth required variable (named when missing, value never
 * printed); empty or whitespace-only counts as missing. smoke and deploy never read it.
 */
describe('preflight: SENTRY_DSN in full mode (A12 R1)', () => {
  test.each([
    ['empty', ''],
    ['whitespace-only', ' \t '],
    ['unset', undefined],
  ])('dev + full with SENTRY_DSN %s → "not configured", only SENTRY_DSN named', (_how, value) => {
    const vars = envFor(DEV_REF);
    if (value === undefined) delete vars.SENTRY_DSN;
    else vars.SENTRY_DSN = value;
    const r = preflight(['--target', 'dev', '--mode', 'full'], vars);
    expectRefusal(r, "environment 'dev' is not configured:");
    expect(r.stderr).toContain('SENTRY_DSN');
    expect(r.stderr).toContain('see sdlc/releases/README.md');
    expect(r.stderr).not.toMatch(/SUPABASE_URL\b|SUPABASE_REF\b|SUPABASE_PUBLISHABLE_KEY|SUPABASE_DB_URL/);
    expect(r.stderr).not.toContain('REGRESSION_ASSIGNEE'); // A14: tightening, still only SENTRY_DSN named
    expect(r.out).not.toContain(DSN);
    expect(r.out).not.toContain(DSN_KEY);
    expect(r.out).not.toContain(KEY);
    expect(r.out).not.toContain(DEV_REF);
  });

  test('dev + full with SENTRY_DSN set → value never printed, not an output', () => {
    const r = preflight(['--target', 'dev', '--mode', 'full'], envFor(DEV_REF));
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expect(r.out + r.written).not.toContain(DSN_KEY);
    expect(r.written).not.toMatch(/sentry/i);
  });

  test.each([
    ['dev', 'smoke', DEV_REF],
    ['dev', 'deploy', DEV_REF],
    ['prod', 'smoke', OTHER_REF],
    ['staging', 'smoke', OTHER_REF],
  ])('%s + %s without SENTRY_DSN → exit 0 (only full needs it)', (target, mode, ref) => {
    const vars = envFor(ref);
    delete vars.SENTRY_DSN;
    const r = preflight(['--target', target, '--mode', mode], vars);
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expect(r.written.split('\n').filter(Boolean)).toEqual(
      expect.arrayContaining([`target=${target}`, `mode=${mode}`, `ref=${ref}`]),
    );
  });
});

/**
 * 01b A14 R1: in modes full and smoke `REGRESSION_ASSIGNEE` is also required (listed last by name when
 * missing, never its value; empty or whitespace-only counts as missing). deploy never reads it. The
 * login is never an output (`$GITHUB_OUTPUT` stays target/mode/ref).
 */
describe('preflight: REGRESSION_ASSIGNEE (A14 R1)', () => {
  const cases = [
    ['dev', 'full', DEV_REF],
    ['dev', 'smoke', DEV_REF],
    ['staging', 'smoke', OTHER_REF],
    ['prod', 'smoke', OTHER_REF],
  ] as const;
  const hows = [
    ['empty', ''],
    ['whitespace-only', ' \t '],
    ['unset', undefined],
  ] as const;

  test.each(cases.flatMap(([t, m, ref]) => hows.map(([how, value]) => [t, m, how, ref, value] as const)))(
    '%s + %s with REGRESSION_ASSIGNEE %s → "not configured", only REGRESSION_ASSIGNEE named',
    (target, mode, _how, ref, value) => {
      const vars = envFor(ref);
      if (value === undefined) delete vars.REGRESSION_ASSIGNEE;
      else vars.REGRESSION_ASSIGNEE = value;
      const r = preflight(['--target', target, '--mode', mode], vars);
      expectRefusal(r, `environment '${target}' is not configured:`);
      expect(r.stderr).toContain('REGRESSION_ASSIGNEE');
      expect(r.stderr).toContain('see sdlc/releases/README.md');
      expect(r.stderr).not.toMatch(/SUPABASE_URL\b|SUPABASE_REF\b|SUPABASE_PUBLISHABLE_KEY|SUPABASE_DB_URL|SENTRY_DSN/);
      expect(r.out).not.toContain(ASSIGNEE);
      expect(r.out).not.toContain(KEY);
      expect(r.out).not.toContain(ref);
    },
  );

  test('dev + full with everything unset → REGRESSION_ASSIGNEE listed last', () => {
    const r = preflight(['--target', 'dev', '--mode', 'full'], {});
    expectRefusal(r, "environment 'dev' is not configured:");
    const at = r.stderr.indexOf('REGRESSION_ASSIGNEE');
    expect(at).toBeGreaterThan(-1);
    for (const n of ['SUPABASE_REF', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY', 'SUPABASE_DB_URL', 'SENTRY_DSN']) {
      expect(r.stderr.indexOf(n)).toBeGreaterThan(-1);
      expect(r.stderr.indexOf(n)).toBeLessThan(at);
    }
  });

  test.each(['empty', 'unset'])('dev + deploy with REGRESSION_ASSIGNEE %s → exit 0 (deploy ignores it)', (how) => {
    const vars = envFor(DEV_REF);
    if (how === 'empty') vars.REGRESSION_ASSIGNEE = '';
    else delete vars.REGRESSION_ASSIGNEE;
    const r = preflight(['--target', 'dev', '--mode', 'deploy'], vars);
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expect(r.written.split('\n').filter(Boolean)).toEqual(
      expect.arrayContaining(['target=dev', 'mode=deploy', `ref=${DEV_REF}`]),
    );
  });

  test.each([
    ['dev', 'full', DEV_REF],
    ['prod', 'smoke', OTHER_REF],
  ])('%s + %s with REGRESSION_ASSIGNEE set → exit 0, login never printed, not an output', (target, mode, ref) => {
    const r = preflight(['--target', target, '--mode', mode], envFor(ref));
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expect(r.stdout + r.stderr + r.written).not.toContain(ASSIGNEE);
    expect(r.written).not.toMatch(/assignee/i);
    expect(r.written.split('\n').filter(Boolean)).toEqual(
      expect.arrayContaining([`target=${target}`, `mode=${mode}`, `ref=${ref}`]),
    );
  });
});

/**
 * 01c AC-7: staging + full and staging + deploy pass with the same required names as dev (full: + SUPABASE_DB_URL,
 * SENTRY_DSN, REGRESSION_ASSIGNEE; deploy: + SUPABASE_DB_URL), and the DB URL must be a hosted URL of SUPABASE_REF.
 * prod stays smoke only.
 */
describe('01c AC-7: staging full and deploy', () => {
  test.each(['full', 'deploy'])('staging + %s → exit 0, writes target/mode/ref', (mode) => {
    const r = preflight(['--target', 'staging', '--mode', mode], envFor(OTHER_REF));
    expect({ status: r.status, stderr: r.stderr }).toEqual({ status: 0, stderr: '' });
    expect(r.written.split('\n').filter(Boolean)).toEqual(expect.arrayContaining(['target=staging', `mode=${mode}`, `ref=${OTHER_REF}`]));
    expect(r.out).not.toContain(DB_PW);
  });

  test.each([
    ['full', ['SUPABASE_DB_URL', 'SENTRY_DSN', 'REGRESSION_ASSIGNEE']],
    ['deploy', ['SUPABASE_DB_URL']],
  ])('staging + %s with nothing set → the same names as dev are listed', (mode, extra) => {
    const r = preflight(['--target', 'staging', '--mode', mode as string], {});
    expectRefusal(r, "environment 'staging' is not configured:");
    for (const n of ['SUPABASE_REF', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY', ...(extra as string[])]) expect(r.stderr).toContain(n);
    if (mode === 'deploy') expect(r.stderr).not.toMatch(/SENTRY_DSN|REGRESSION_ASSIGNEE/);
  });

  test.each(['full', 'deploy'])('staging + %s with a DB URL of another project → refused, no values', (mode) => {
    const r = preflight(['--target', 'staging', '--mode', mode], { ...envFor(OTHER_REF), SUPABASE_DB_URL: poolerUrl('c'.repeat(20)) });
    expectRefusal(r, /\S/);
    for (const v of [DB_PW, OTHER_REF, 'c'.repeat(20), '://']) expect(r.out).not.toContain(v);
  });

  test('prod + full and prod + deploy stay refused', () => {
    expectRefusal(preflight(['--target', 'prod', '--mode', 'full'], envFor(OTHER_REF)), 'prod accepts smoke only');
    expectRefusal(preflight(['--target', 'prod', '--mode', 'deploy'], envFor(OTHER_REF)), /\S/);
  });
});
