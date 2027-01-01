/**
 * Spec 01b A17 F3 (R7, A17-T4): `node scripts/hosted/check-eas-env.mjs --expected-ref <dev ref>`,
 * run in CI under `eas env:exec development "…"`, validates the EAS `development` EXPO_PUBLIC_*
 * values that `eas update`/`eas build` inline:
 * - `export function checkEasEnv(env, expectedRef)` → `{ problems: [{ name, reason }], host }`;
 * - `export function run(argv, env)` → `{ code, out, err }`;
 * - CLI: exit 0 + one OK line on stdout; exit 1 + one `::error` line per bad variable + a fix line
 *   on stderr; exit 2 + usage / not-a-dev-ref line on bad arguments.
 * The only value ever printed is the passing URL's host. Tested through the CLI with a clean env
 * (PATH only + the variables under test) and the pure exports via `callExport` (child process).
 * All values are synthetic and built at run time; the dev ref comes from `.claude/hooks/refs.json`.
 */
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'check-eas-env.mjs');
const refs = JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as { dev: string[] };
const DEV_REF = refs.dev[0];
const OTHER_REF = 'bbbbbbbbbbbbbbbbbbbb';
const HOST = `${DEV_REF}.supabase.co`;
const URL_OK = `https://${HOST}`;

// Synthetic planted values (no real key/DSN literal in the repo).
const MARK = `PLANTED${process.pid}`;
const KEY = ['sb', 'publishable', `${MARK}KEYVALUE0123`].join('_');
const DSN_KEY = Array.from({ length: 32 }, (_, i) => ((i * 7 + process.pid) % 16).toString(16)).join('');
const DSN_HOST = 'o0.ingest.example.invalid';
const DSN = ['https://', DSN_KEY, '@', DSN_HOST, '/0'].join('');
const UNRELATED = `unrelated-${MARK}-secret`;

const U = 'EXPO_PUBLIC_SUPABASE_URL';
const K = 'EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY';
const A = 'EXPO_PUBLIC_APP_ENV';
const D = 'EXPO_PUBLIC_SENTRY_DSN';

const goodEnv = (): Record<string, string> => ({ [U]: URL_OK, [K]: KEY, [A]: 'dev', [D]: DSN, OTHER_VALUE: UNRELATED });

const USAGE = 'check-eas-env: usage: check-eas-env.mjs --expected-ref <dev ref>';
const NOT_DEV = 'check-eas-env: --expected-ref is not a dev ref (refs.json)';
const FIX = "check-eas-env: fix the EAS environment 'development' variables (Expo dashboard); see sdlc/releases/README.md";
const OK_LINE = `check-eas-env: EAS environment 'development' OK (Supabase host ${HOST}, APP_ENV dev, publishable key and Sentry DSN present)`;
const errLine = (name: string, reason: string) => `::error title=check-eas-env::EAS environment 'development': ${name} ${reason}`;

const SHAPE = 'must be https://<ref>.supabase.co with no path, port, query or credentials';
const NOT_DEV_HOST = 'host is not the dev project (SUPABASE_REF)';
const NOT_PUB = 'is not a publishable key (sb_publishable_…)';
const NOT_DSN = 'is not a Sentry DSN (https://<key>@<host>/<project>)';

function cli(args: string[], vars: Record<string, string | undefined>) {
  const env: Record<string, string> = { PATH: process.env.PATH ?? '' };
  for (const [k, v] of Object.entries(vars)) if (v !== undefined) env[k] = v;
  const res = spawnSync(process.execPath, [script, ...args], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000, env });
  return { status: res.status, stdout: res.stdout, stderr: res.stderr, out: res.stdout + res.stderr };
}

/** No planted secret-ish value ever appears in the output. */
function expectNoPlanted(out: string, extra: string[] = []) {
  for (const v of [KEY, DSN, DSN_KEY, DSN_HOST, UNRELATED, MARK, ...extra]) {
    expect({ leaked: v, found: out.includes(v) }).toEqual({ leaked: v, found: false });
  }
}

describe('check-eas-env: happy path', () => {
  test('correct env → exit 0, the OK line on stdout naming only the host, stderr empty', () => {
    const r = cli(['--expected-ref', DEV_REF], goodEnv());
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(0);
    expect(r.stdout.trim()).toBe(OK_LINE);
    expect(r.stderr).toBe('');
    expectNoPlanted(r.out);
  });

  test('--expected-ref=<ref> form → exit 0', () => {
    const r = cli([`--expected-ref=${DEV_REF}`], goodEnv());
    expect(r.status).toBe(0);
    expect(r.stdout.trim()).toBe(OK_LINE);
  });

  test('URL with a bare trailing slash (pathname "/") passes', () => {
    const r = cli(['--expected-ref', DEV_REF], { ...goodEnv(), [U]: `${URL_OK}/` });
    expect(r.status).toBe(0);
    expect(r.stdout.trim()).toBe(OK_LINE);
  });
});

type Case = [label: string, name: string, value: string | undefined, reason: string, planted: string[]];

const CASES: Case[] = [
  // 1. EXPO_PUBLIC_SUPABASE_URL
  ['URL missing', U, undefined, 'missing', []],
  ['URL empty', U, '', 'missing', []],
  ['URL leading space', U, ` ${URL_OK}`, 'has leading or trailing whitespace', [` ${URL_OK}`]],
  ['URL trailing space', U, `${URL_OK} `, 'has leading or trailing whitespace', [`${URL_OK} `]],
  ['URL not a URL', U, `not a url ${MARK}`, 'is not a valid URL', []],
  ['URL http', U, `http://${HOST}`, 'is not https', [`http://${HOST}`]],
  ['URL with path', U, `${URL_OK}/rest`, SHAPE, [`${URL_OK}/rest`]],
  ['URL with port', U, `${URL_OK}:8443`, SHAPE, [':8443']],
  ['URL with query', U, `${URL_OK}?x=1`, SHAPE, ['?x=1']],
  ['URL with hash', U, `${URL_OK}#frag`, SHAPE, ['#frag']],
  ['URL with credentials', U, `https://u:p@${HOST}`, SHAPE, ['u:p@']],
  ['URL other ref', U, `https://${OTHER_REF}.supabase.co`, NOT_DEV_HOST, [OTHER_REF]],
  ['URL lookalike host', U, `${URL_OK}.evil.example`, NOT_DEV_HOST, ['evil.example']],
  // 2. EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY
  ['key missing', K, undefined, 'missing', []],
  ['key empty', K, '', 'missing', []],
  ['key is a secret key', K, ['sb', 'secret', `${MARK}SECRET0123`].join('_'), NOT_PUB, ['sb_secret_']],
  ['key prefix only', K, 'sb_publishable_', NOT_PUB, []],
  ['key with a space', K, ['sb', 'publishable', `${MARK}A B`].join('_'), 'contains whitespace', []],
  ['key with trailing newline', K, `${KEY}\n`, 'contains whitespace', []],
  // 3. EXPO_PUBLIC_APP_ENV
  ['APP_ENV missing', A, undefined, 'must be dev', []],
  ['APP_ENV Dev', A, 'Dev', 'must be dev', []],
  ['APP_ENV staging', A, 'staging', 'must be dev', ['staging']],
  ['APP_ENV "dev "', A, 'dev ', 'must be dev', []],
  // 4. EXPO_PUBLIC_SENTRY_DSN
  ['DSN missing', D, undefined, 'missing', []],
  ['DSN empty', D, '', 'missing', []],
  ['DSN not a URL', D, `not a dsn ${MARK}`, 'is not a valid URL', []],
  ['DSN http', D, `http://${DSN_KEY}@${DSN_HOST}/1`, 'is not https', []],
  ['DSN without key', D, `https://${DSN_HOST}/1`, NOT_DSN, []],
  ['DSN without project', D, `https://${DSN_KEY}@${DSN_HOST}/`, NOT_DSN, []],
];

describe('check-eas-env: one refusal per R7 rule (exit 1, names the variable, prints no value)', () => {
  test.each(CASES)('%s', (_label, name, value, reason, planted) => {
    const r = cli(['--expected-ref', DEV_REF], { ...goodEnv(), [name]: value });
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.stdout).toBe('');
    const lines = r.stderr.trim().split('\n');
    expect(lines.filter((l) => l.startsWith('::error'))).toEqual([errLine(name, reason)]);
    expect(lines[lines.length - 1]).toBe(FIX);
    expect(lines).toHaveLength(2);
    expectNoPlanted(r.out, planted);
  });

  test('all four bad at once → four ::error lines in R7 order, then the fix line', () => {
    const r = cli(['--expected-ref', DEV_REF], {
      [U]: `https://${OTHER_REF}.supabase.co`,
      [K]: ['sb', 'secret', `${MARK}X`].join('_'),
      [A]: 'staging',
      [D]: `http://${DSN_KEY}@${DSN_HOST}/1`,
    });
    expect(r.status).toBe(1);
    expect(r.stdout).toBe('');
    const lines = r.stderr.trim().split('\n');
    expect(lines).toEqual([
      errLine(U, NOT_DEV_HOST),
      errLine(K, NOT_PUB),
      errLine(A, 'must be dev'),
      errLine(D, 'is not https'),
      FIX,
    ]);
    expectNoPlanted(r.out, [OTHER_REF, 'sb_secret_', 'staging']);
  });
});

describe('check-eas-env: arguments (exit 2)', () => {
  test.each<[string, string[]]>([
    ['no arguments', []],
    ['--expected-ref without a value', ['--expected-ref']],
    ['--expected-ref= empty', ['--expected-ref=']],
    ['a ref that is not 20 lowercase letters', ['--expected-ref', 'ABC']],
    ['an uppercase 20-letter ref', ['--expected-ref', DEV_REF.toUpperCase()]],
    ['the flag repeated', ['--expected-ref', DEV_REF, '--expected-ref', DEV_REF]],
    ['two refs', ['--expected-ref', DEV_REF, OTHER_REF]],
    ['an unknown flag', ['--expected-ref', DEV_REF, '--verbose']],
  ])('%s → exit 2 with the usage line', (_label, args) => {
    const r = cli(args, goodEnv());
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(2);
    expect(r.stdout).toBe('');
    expect(r.stderr.trim()).toBe(USAGE);
    expectNoPlanted(r.out);
  });

  test('the ref comes from the argument only: SUPABASE_REF in env and no argument → exit 2', () => {
    const r = cli([], { ...goodEnv(), SUPABASE_REF: DEV_REF });
    expect(r.status).toBe(2);
    expect(r.stderr.trim()).toBe(USAGE);
  });

  test('a well-shaped ref not in refs.json dev → exit 2 with the not-a-dev-ref line', () => {
    const r = cli(['--expected-ref', OTHER_REF], { ...goodEnv(), [U]: `https://${OTHER_REF}.supabase.co` });
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(2);
    expect(r.stdout).toBe('');
    expect(r.stderr.trim()).toBe(NOT_DEV);
  });
});

describe('check-eas-env: pure exports', () => {
  type Check = { problems: { name: string; reason: string }[]; host: string | null };
  type Run = { code: number; out: string; err: string };

  function call<T>(name: string, args: unknown[]): T {
    const res = callExport(script, name, args);
    if (!res.ok) throw new Error(`${name} failed: ${res.error}`);
    return res.value as T;
  }

  test('checkEasEnv(good env) → no problems, host = <dev ref>.supabase.co', () => {
    expect(call<Check>('checkEasEnv', [goodEnv(), DEV_REF])).toEqual({ problems: [], host: HOST });
  });

  test('checkEasEnv(bad URL) → one problem for the URL, host null', () => {
    const c = call<Check>('checkEasEnv', [{ ...goodEnv(), [U]: `http://${HOST}` }, DEV_REF]);
    expect(c).toEqual({ problems: [{ name: U, reason: 'is not https' }], host: null });
  });

  test('checkEasEnv reports every bad variable, at most one problem each', () => {
    const c = call<Check>('checkEasEnv', [{}, DEV_REF]);
    expect(c.problems).toEqual([
      { name: U, reason: 'missing' },
      { name: K, reason: 'missing' },
      { name: A, reason: 'must be dev' },
      { name: D, reason: 'missing' },
    ]);
    expect(c.host).toBeNull();
  });

  test('run(argv, env) matches the CLI contract', () => {
    expect(call<Run>('run', [['--expected-ref', DEV_REF], goodEnv()])).toEqual({ code: 0, out: OK_LINE, err: '' });
    const bad = call<Run>('run', [['--expected-ref', DEV_REF], { ...goodEnv(), [A]: 'Dev' }]);
    expect(bad).toEqual({ code: 1, out: '', err: [errLine(A, 'must be dev'), FIX].join('\n') });
    expect(call<Run>('run', [[], goodEnv()])).toEqual({ code: 2, out: '', err: USAGE });
  });
});

/**
 * 01c AC-19: `--target staging|prod` checks the EAS environment a release build uses (`preview`, `production`):
 * the ref must not be a dev ref, APP_ENV is `staging` / `production`, and the support contact must be set.
 */
describe('01c AC-19: check-eas-env --target staging|prod', () => {
  const C = 'EXPO_PUBLIC_SUPPORT_CONTACT';
  const CONTACT = `help-${MARK}@advisor.test`;
  const release = (appEnv: string): Record<string, string> => ({ ...goodEnv(), [U]: `https://${OTHER_REF}.supabase.co`, [A]: appEnv, [C]: CONTACT });

  test.each([
    ['staging', 'staging', 'preview'],
    ['prod', 'production', 'production'],
  ])('%s: right values → exit 0; no value printed, not even the host', (target, appEnv, easEnv) => {
    const r = cli(['--target', target, '--expected-ref', OTHER_REF], release(appEnv));
    expect(r.status).toBe(0);
    expect(r.stdout).toContain(`EAS environment '${easEnv}' OK`);
    expectNoPlanted(r.out, [CONTACT, OTHER_REF]);
  });

  test.each([
    ['another project', { [U]: 'https://cccccccccccccccccccc.supabase.co' }, U],
    ['the dev project', { [U]: URL_OK }, U],
    ["another environment's name", { [A]: 'dev' }, A],
    ['no key', { [K]: undefined }, K],
    ['no Sentry DSN', { [D]: undefined }, D],
    ['no contact', { [C]: undefined }, C],
    ['a blank contact', { [C]: '  ' }, C],
  ])('%s → exit 1 naming the variable, never a value', (_n, over, name) => {
    for (const [target, appEnv] of [['staging', 'staging'], ['prod', 'production']]) {
      const r = cli(['--target', target, '--expected-ref', OTHER_REF], { ...release(appEnv), ...over });
      expect(r.status).toBe(1);
      expect(r.stderr).toContain(name);
      expectNoPlanted(r.out, [CONTACT, OTHER_REF, 'cccccccccccccccccccc']);
    }
  });

  test('APP_ENV of the other release target is refused', () => {
    expect(cli(['--target', 'staging', '--expected-ref', OTHER_REF], release('production')).status).toBe(1);
    expect(cli(['--target', 'prod', '--expected-ref', OTHER_REF], release('staging')).status).toBe(1);
  });

  test.each([
    ['a dev ref for staging', ['--target', 'staging', '--expected-ref', DEV_REF]],
    ['a dev ref for prod', ['--target', 'prod', '--expected-ref', DEV_REF]],
    ['an unknown target', ['--target', 'production', '--expected-ref', OTHER_REF]],
    ['no ref', ['--target', 'staging']],
    ['two targets', ['--target', 'staging', '--target', 'prod', '--expected-ref', OTHER_REF]],
    ['no target and a ref that is not dev', ['--expected-ref', OTHER_REF]],
  ])('%s → exit 2', (_n, args) => {
    expect(cli(args, release('staging')).status).toBe(2);
  });
});
