/**
 * 01b AC-33 / AC-34 (unit): `scripts/hosted/purge-test-data.mjs`.
 * Contract (plan step 3): the script exports `run(argv, env, fetchImpl): Promise<number>` (argv =
 * the CLI args after the script path; output via process.stdout/stderr; returns the exit code) and
 * runs its CLI only when executed directly. Tests call `run` through
 * `tests/scripts/helpers/run-with-fetch.mjs` with a fake admin API and record every request.
 *
 * AC-33: exit 2 with a reason and **no request at all** when `--target` ≠ dev (prod, staging, local,
 *   missing); `SUPABASE_URL` host is not `<ref>.supabase.co` with ref in refs.json `dev`;
 *   `SUPABASE_SECRET_KEY` empty.
 * AC-34: lists `GET /auth/v1/admin/users?page=<n>&per_page=1000` until a short page; selects only
 *   `.test` emails matching `^e2e-[a-z0-9]+-` (+ exactly the 4 fixture emails with
 *   `--include-fixture`); a non-`.test` email is never selected; `--dry-run` sends no DELETE;
 *   `DELETE /auth/v1/admin/users/<id>`; output = counts only (`listed`, `selected`, `deleted`,
 *   `failed`, `remaining_test_users`), never an email or id; exit 1 if any delete failed.
 * Data: synthetic only — `.test` addresses, plus reserved `example.com`/`example.org` addresses to
 * prove non-`.test` users are never selected; the secret key is built at run time.
 */
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'purge-test-data.mjs');
const harness = path.join(__dirname, 'helpers', 'run-with-fetch.mjs');
const DEV_REF = 'yyzwkuhxkuodzpatpkfc';
const DEV_URL = `https://${DEV_REF}.supabase.co`;
const SECRET = ['sb', 'secret', `Pq7${'x'.repeat(24)}Zr1`].join('_');
const FIXTURE_EMAILS = ['owner@nexa.test', 'multi@nexa.test', 'nomember@nexa.test', 'other@nexa.test'];

type User = { id: string; email: string };
type Call = { method: string; url: string };

let tmp: string;
beforeEach(() => {
  tmp = mkdtempSync(path.join(tmpdir(), 'aiba-purge-'));
});
afterEach(() => {
  rmSync(tmp, { recursive: true, force: true });
});

let seq = 0;
const uid = () => `00000000-0000-4000-8000-${String(++seq).padStart(12, '0')}`;
const u = (email: string): User => ({ id: uid(), email });
/** `n` non-test users (reserved example.com) to force a second page. */
const pads = (n: number) => Array.from({ length: n }, (_, i) => u(`pad-${String(i).padStart(4, '0')}@example.com`));

function purge(argv: string[], users: User[], opts: { env?: NodeJS.ProcessEnv; failDeleteIds?: string[] } = {}) {
  const callsOut = path.join(tmp, 'calls.json');
  const scenario = path.join(tmp, 'scenario.json');
  const env = opts.env ?? { SUPABASE_URL: DEV_URL, SUPABASE_SECRET_KEY: SECRET };
  writeFileSync(scenario, JSON.stringify({ argv, env, users, failDeleteIds: opts.failDeleteIds ?? [], callsOut }));
  const res = spawnSync(process.execPath, [harness, script, scenario], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 30_000,
    env: { PATH: process.env.PATH ?? '' },
  });
  let calls: Call[] = [];
  try {
    calls = JSON.parse(readFileSync(callsOut, 'utf8')) as Call[];
  } catch {
    calls = [];
  }
  return { status: res.status, stdout: res.stdout, stderr: res.stderr, out: res.stdout + res.stderr, calls };
}

const deletedIds = (calls: Call[]) =>
  calls.filter((c) => c.method === 'DELETE').map((c) => decodeURIComponent(new URL(c.url).pathname.split('/').pop() ?? ''));

function count(out: string, key: string): number | undefined {
  const m = new RegExp(`${key}\\W*(\\d+)`).exec(out);
  return m ? Number(m[1]) : undefined;
}

function expectNoIdentifiers(out: string, users: User[]) {
  for (const x of users) {
    expect(out).not.toContain(x.email);
    expect(out).not.toContain(x.id);
  }
  expect(out).not.toContain(SECRET);
}

describe('purge refusals before any request (AC-33)', () => {
  const users = [u('e2e-run1-owner-1@nexa.test')];

  test.each([
    ['--target prod', ['--target', 'prod']],
    ['--target staging', ['--target', 'staging']],
    ['--target local', ['--target', 'local']],
    ['--target missing', []],
    ['--target prod --dry-run', ['--target', 'prod', '--dry-run']],
  ])('%s → exit 2, reason, no request', (_n, argv) => {
    const r = purge(argv, users);
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect({ status: r.status, calls: r.calls }).toEqual({ status: 2, calls: [] });
    expect(r.stderr.trim()).not.toBe('');
  });

  test.each([
    ['non-dev ref', 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co'],
    ['loopback', 'http://127.0.0.1:54321'],
    ['dev ref as a prefix of another host', `https://${DEV_REF}.supabase.co.example.com`],
    ['other domain', `https://${DEV_REF}.example.com`],
    ['empty', ''],
  ])('SUPABASE_URL %s → exit 2, no request', (_n, url) => {
    const r = purge(['--target', 'dev'], users, { env: { SUPABASE_URL: url, SUPABASE_SECRET_KEY: SECRET } });
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect({ status: r.status, calls: r.calls }).toEqual({ status: 2, calls: [] });
    expect(r.stderr.trim()).not.toBe('');
  });

  test('empty SUPABASE_SECRET_KEY → exit 2, no request', () => {
    const r = purge(['--target', 'dev'], users, { env: { SUPABASE_URL: DEV_URL, SUPABASE_SECRET_KEY: '' } });
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect({ status: r.status, calls: r.calls }).toEqual({ status: 2, calls: [] });
  });
});

describe('purge selection and deletion (AC-34)', () => {
  const perRun = () => [
    u('e2e-abc123-owner-1@nexa.test'),
    u('e2e-r42-signin-3@nexa.test'),
    u('e2e-0x9-today-2@other.test'),
  ];
  const decoysTest = () => [
    u('x-e2e-run1-a-1@nexa.test'), // does not start with e2e-
    u('e2e--a-1@nexa.test'), // empty run id
    u('e2e-run1@nexa.test'), // no "-" after the run id
    u('perf-multi@nexa.test'),
    u('owner2@nexa.test'),
  ];
  const nonTest = () => [
    u('e2e-run1-owner-1@example.com'),
    u('owner@example.org'),
    u('e2e-run1-owner-1@nexa.test.example.com'),
    u('success@simulator.amazonses.com'),
  ];

  test('lists with per_page=1000 until a short page, then deletes only per-run .test users', () => {
    const sel = perRun();
    const users = [...pads(1000), ...decoysTest(), ...sel, ...nonTest(), ...FIXTURE_EMAILS.map(u)];
    const r = purge(['--target', 'dev'], users);
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect(r.status).toBe(0);
    const firstDelete = r.calls.findIndex((c) => c.method === 'DELETE');
    const listing = r.calls.slice(0, firstDelete === -1 ? r.calls.length : firstDelete);
    const pages = listing.map((c) => new URL(c.url));
    expect(pages.map((p) => [p.pathname, p.searchParams.get('page'), p.searchParams.get('per_page')])).toEqual([
      ['/auth/v1/admin/users', '1', '1000'],
      ['/auth/v1/admin/users', '2', '1000'],
    ]);
    expect(r.calls.every((c) => c.url.startsWith(`${DEV_URL}/auth/v1/admin/users`))).toBe(true);
    expect(new Set(deletedIds(r.calls))).toEqual(new Set(sel.map((x) => x.id)));
    expect(deletedIds(r.calls)).toHaveLength(sel.length);
    expect(count(r.stdout, 'listed')).toBe(users.length);
    expect(count(r.stdout, 'selected')).toBe(3);
    expect(count(r.stdout, 'deleted')).toBe(3);
    expect(count(r.stdout, 'failed')).toBe(0);
    expect(count(r.stdout, 'remaining_test_users')).toBeDefined();
    expectNoIdentifiers(r.out, users);
  });

  test('--include-fixture adds exactly the 4 fixture emails', () => {
    const sel = perRun();
    const fixture = FIXTURE_EMAILS.map(u);
    const users = [...decoysTest(), ...sel, ...fixture, ...nonTest()];
    const r = purge(['--target', 'dev', '--include-fixture'], users);
    expect(r.status).toBe(0);
    expect(new Set(deletedIds(r.calls))).toEqual(new Set([...sel, ...fixture].map((x) => x.id)));
    expect(count(r.stdout, 'selected')).toBe(7);
    expectNoIdentifiers(r.out, users);
  });

  test.each([[[]], [['--include-fixture']], [['--include-fixture', '--dry-run']]])(
    'a non-.test email is never selected (flags %j)',
    (flags) => {
      const nt = nonTest();
      const r = purge(['--target', 'dev', ...flags], [...perRun(), ...nt]);
      const del = new Set(deletedIds(r.calls));
      expect(r.stderr).not.toMatch(/HARNESS:/);
      expect(r.status).toBe(0);
      for (const x of nt) expect(del.has(x.id)).toBe(false);
      expect(count(r.stdout, 'selected')).toBe(3);
    },
  );

  test('--dry-run sends no DELETE and reports deleted 0', () => {
    const users = [...perRun(), ...FIXTURE_EMAILS.map(u)];
    const r = purge(['--target', 'dev', '--dry-run', '--include-fixture'], users);
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect(r.status).toBe(0);
    expect(r.calls.filter((c) => c.method !== 'GET')).toEqual([]);
    expect(r.calls.length).toBeGreaterThan(0);
    expect(count(r.stdout, 'selected')).toBe(7);
    expect(count(r.stdout, 'deleted')).toBe(0);
    expectNoIdentifiers(r.out, users);
  });

  test('all deletes succeed → remaining_test_users 0 from a re-list after the deletes', () => {
    const users = [...perRun(), ...FIXTURE_EMAILS.map(u), ...nonTest()];
    const r = purge(['--target', 'dev', '--include-fixture'], users);
    expect(r.status).toBe(0);
    const lastDelete = r.calls.map((c) => c.method).lastIndexOf('DELETE');
    expect(r.calls.slice(lastDelete + 1).some((c) => c.method === 'GET')).toBe(true);
    expect(count(r.stdout, 'remaining_test_users')).toBe(0);
  });

  test('a failed DELETE → exit 1, failed 1, remaining_test_users 1, still no identifiers', () => {
    const sel = perRun();
    const users = [...sel, ...FIXTURE_EMAILS.map(u)];
    const r = purge(['--target', 'dev', '--include-fixture'], users, { failDeleteIds: [sel[1].id] });
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect(r.status).toBe(1);
    expect(deletedIds(r.calls)).toHaveLength(7);
    expect(count(r.stdout, 'deleted')).toBe(6);
    expect(count(r.stdout, 'failed')).toBe(1);
    expect(count(r.stdout, 'remaining_test_users')).toBe(1);
    expectNoIdentifiers(r.out, users);
  });
});

/**
 * 01c AC-10: `--target staging` runs only when `E2E_TARGET=staging` and the `SUPABASE_URL` host ref equals
 * `SUPABASE_REF` and is not a dev ref, inside GitHub Actions; otherwise exit 2 before any request. dev is unchanged; prod is always
 * refused. Synthetic staging ref s…s.
 */
describe('01c AC-10: purge --target staging', () => {
  const STG = 's'.repeat(20);
  const stgEnv = (over: Record<string, string> = {}) => ({
    GITHUB_ACTIONS: 'true',
    E2E_TARGET: 'staging',
    SUPABASE_REF: STG,
    SUPABASE_URL: `https://${STG}.supabase.co`,
    SUPABASE_SECRET_KEY: SECRET,
    ...over,
  });
  const users = [u('e2e-stg1-owner-1@nexa.test'), u('owner@example.org')];

  test('E2E_TARGET=staging, URL ref = SUPABASE_REF (not dev) → lists and deletes only per-run .test users there', () => {
    const r = purge(['--target', 'staging'], users, { env: stgEnv() });
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect(r.status).toBe(0);
    expect(r.calls.length).toBeGreaterThan(0);
    expect(r.calls.every((c) => c.url.startsWith(`https://${STG}.supabase.co/auth/v1/admin/users`))).toBe(true);
    expect(deletedIds(r.calls)).toEqual([users[0].id]);
    expectNoIdentifiers(r.out, users);
  });

  test.each([
    ['a terminal, not GitHub Actions', { GITHUB_ACTIONS: '' }],
    ['E2E_TARGET unset', { E2E_TARGET: '' }],
    ['E2E_TARGET=dev', { E2E_TARGET: 'dev' }],
    ['E2E_TARGET=prod', { E2E_TARGET: 'prod' }],
    ['SUPABASE_REF missing', { SUPABASE_REF: '' }],
    ['URL ref differs from SUPABASE_REF', { SUPABASE_URL: `https://${'t'.repeat(20)}.supabase.co` }],
    ['the dev ref', { SUPABASE_REF: DEV_REF, SUPABASE_URL: DEV_URL }],
    ['URL over http', { SUPABASE_URL: `http://${STG}.supabase.co` }],
    ['URL with a port', { SUPABASE_URL: `https://${STG}.supabase.co:8443` }],
    ['ref as a prefix of another host', { SUPABASE_URL: `https://${STG}.supabase.co.example.com` }],
    ['empty secret key', { SUPABASE_SECRET_KEY: '' }],
  ])('%s → exit 2, no request', (_n, over) => {
    const r = purge(['--target', 'staging'], users, { env: stgEnv(over as Record<string, string>) });
    expect(r.stderr).not.toMatch(/HARNESS:/);
    expect({ status: r.status, calls: r.calls }).toEqual({ status: 2, calls: [] });
    expect(r.out).not.toContain(SECRET);
  });

  test.each([
    ['E2E_TARGET=prod', { E2E_TARGET: 'prod' }],
    ['E2E_TARGET=staging', {}],
  ])('--target prod with %s → exit 2, no request (prod is always refused)', (_n, over) => {
    const r = purge(['--target', 'prod'], users, { env: stgEnv(over as Record<string, string>) });
    expect({ status: r.status, calls: r.calls }).toEqual({ status: 2, calls: [] });
  });

  test('--target dev is unchanged: E2E_TARGET=staging does not open dev rules to a staging URL', () => {
    const r = purge(['--target', 'dev'], users, { env: stgEnv() });
    expect({ status: r.status, calls: r.calls }).toEqual({ status: 2, calls: [] });
    const ok = purge(['--target', 'dev'], users, { env: { SUPABASE_URL: DEV_URL, SUPABASE_SECRET_KEY: SECRET, E2E_TARGET: 'staging' } });
    expect(ok.status).toBe(0);
  });
});
