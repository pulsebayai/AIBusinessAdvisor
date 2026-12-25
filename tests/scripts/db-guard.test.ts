/**
 * 01b A8 R1 / N5 / N11: `scripts/hosted/db-guard.mjs` exports
 *   guard(env, devRefs): { code: 0 | 1, lines: string[] }
 * and is a thin CLI reading `process.env` (refs from `.claude/hooks/refs.json` `dev`), printing
 * `lines` and exiting with `code`. Rules:
 * - `SUPABASE_DB_URL` and `SUPABASE_REF` both required: missing → `db-guard: <names> missing`;
 * - `classifyPgUrl(SUPABASE_DB_URL)`: `local` → allowed only when `GITHUB_ACTIONS !== 'true'`;
 *   `hosted` → ref must equal `SUPABASE_REF` and be a dev ref; `unreadable` → refused;
 * - every refusal: code 1, exactly one line, names only (never the URL, password or a ref);
 * - success in Actions: first `::add-mask::<decoded password>`, then (if different)
 *   `::add-mask::<raw password>`, none for an empty password, then `db-guard: ok`; outside Actions
 *   no mask lines.
 * The URL is never a process argument: the CLI cases pass it through env only.
 * Synthetic refs (one letter × 20) plus the dev ref; passwords planted at run time.
 */
import { spawnSync } from 'node:child_process';
import path from 'node:path';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'db-guard.mjs');
const DEV = 'yyzwkuhxkuodzpatpkfc';
const FOREIGN = 'a'.repeat(20);
const OTHER = 'c'.repeat(20);
const PW = ['pw', 'PLANTED', 'x1'].join('-');
const PW_RAW = ['p%40ss', 'PLANTED', 'x2'].join('-'); // decodes to p@ss-PLANTED-x2
const PW_DECODED = decodeURIComponent(PW_RAW);
const POOLER = 'aws-0-ap-south-1.pooler.supabase.com';
const pooler = (ref: string, pw = PW) => `postgresql://postgres.${ref}:${pw}@${POOLER}:5432/postgres`;
const direct = (ref: string, pw = PW) => `postgresql://postgres:${pw}@db.${ref}.supabase.co:5432/postgres`;
const LOCAL = `postgresql://postgres:${PW}@127.0.0.1:54322/postgres`;

type Result = { code: 0 | 1; lines: string[] };

function guard(env: Record<string, string>, devRefs: string[] = [DEV]): Result {
  const res = callExport(script, 'guard', [env, devRefs]);
  if (!res.ok) throw new Error(`guard failed: ${res.error}`);
  return res.value as Result;
}

const inActions = (env: Record<string, string>) => ({ ...env, GITHUB_ACTIONS: 'true' });

function expectRefusal(r: Result, url: string) {
  expect(r.code).toBe(1);
  expect(r.lines).toHaveLength(1);
  const line = r.lines[0];
  expect(line.trim()).not.toBe('');
  expect(line).not.toMatch(/\n/);
  expect(line).not.toMatch(/::add-mask::/);
  if (url) expect(line).not.toContain(url);
  expect(line).not.toContain('://');
  expect(line).not.toContain('PLANTED');
  for (const ref of [DEV, FOREIGN, OTHER]) expect(line).not.toContain(ref);
}

describe('guard: required variables', () => {
  test.each([
    ['SUPABASE_DB_URL', { SUPABASE_REF: DEV }],
    ['SUPABASE_REF', { SUPABASE_DB_URL: pooler(DEV) }],
    ['SUPABASE_DB_URL,SUPABASE_REF', {}],
    ['SUPABASE_DB_URL (empty)', { SUPABASE_REF: DEV, SUPABASE_DB_URL: '' }],
  ])('missing %s → "db-guard: <names> missing", one line, no values', (names, env) => {
    const r = guard(inActions(env as Record<string, string>));
    expectRefusal(r, (env as Record<string, string>).SUPABASE_DB_URL ?? '');
    expect(r.lines[0]).toMatch(/^db-guard: .*missing/);
    for (const n of names.replace(' (empty)', '').split(',')) expect(r.lines[0]).toContain(n);
  });
});

describe('guard: local URLs', () => {
  test('local DB URL inside GitHub Actions → refused', () => {
    expectRefusal(guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: LOCAL })), LOCAL);
  });

  test.each([
    ['GITHUB_ACTIONS unset', {}],
    ['GITHUB_ACTIONS=false', { GITHUB_ACTIONS: 'false' }],
  ])('local DB URL outside Actions (%s) → allowed, no mask lines', (_n, extra) => {
    const r = guard({ SUPABASE_REF: DEV, SUPABASE_DB_URL: LOCAL, ...extra });
    expect(r.code).toBe(0);
    expect(r.lines.filter((l) => l.startsWith('::add-mask::'))).toEqual([]);
    expect(r.lines[r.lines.length - 1]).toBe('db-guard: ok');
  });
});

describe('guard: hosted URLs must be the target dev ref', () => {
  test.each([
    ['pooler URL of a foreign ref', DEV, pooler(FOREIGN), [DEV]],
    ['direct URL of a foreign ref', DEV, direct(FOREIGN), [DEV]],
    ['URL ref = SUPABASE_REF but not a dev ref', OTHER, pooler(OTHER), [DEV]],
    ['URL ref is dev but SUPABASE_REF is another ref', OTHER, pooler(DEV), [DEV]],
  ])('%s → refused', (_n, ref, url, refs) => {
    expectRefusal(guard(inActions({ SUPABASE_REF: ref, SUPABASE_DB_URL: url }), refs), url);
  });

  test.each([
    ['two @ in the authority', `postgresql://postgres:${PW}@localhost:1@db.${DEV}.supabase.co/postgres`],
    ['host= in the query', `postgresql://postgres:${PW}@127.0.0.1:54322/postgres?host=db.${DEV}.supabase.co`],
    ['multi-host', `postgresql://postgres:${PW}@localhost,db.${DEV}.supabase.co/postgres`],
    ['not a Postgres URL', `https://${DEV}.supabase.co`],
    ['pooler user on a foreign host', `postgresql://postgres.${DEV}:${PW}@evil.example.invalid:5432/postgres`],
  ])('unreadable: %s → refused (also outside Actions)', (_n, url) => {
    expectRefusal(guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: url })), url);
    expectRefusal(guard({ SUPABASE_REF: DEV, SUPABASE_DB_URL: url }), url);
  });
});

describe('guard: success and password masks', () => {
  test('dev pooler URL in Actions → mask for the password, then "db-guard: ok"', () => {
    const r = guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: pooler(DEV) }));
    expect(r).toEqual({ code: 0, lines: [`::add-mask::${PW}`, 'db-guard: ok'] });
  });

  test('dev direct URL in Actions → same', () => {
    const r = guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: direct(DEV) }));
    expect(r).toEqual({ code: 0, lines: [`::add-mask::${PW}`, 'db-guard: ok'] });
  });

  test('percent-encoded password → decoded mask first, then the raw form', () => {
    const r = guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: pooler(DEV, PW_RAW) }));
    expect(PW_DECODED).not.toBe(PW_RAW);
    expect(r).toEqual({ code: 0, lines: [`::add-mask::${PW_DECODED}`, `::add-mask::${PW_RAW}`, 'db-guard: ok'] });
  });

  test('empty password → no mask line', () => {
    const r = guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: `postgresql://postgres.${DEV}@${POOLER}:5432/postgres` }));
    expect(r).toEqual({ code: 0, lines: ['db-guard: ok'] });
  });

  test('outside Actions → no mask lines', () => {
    const r = guard({ SUPABASE_REF: DEV, SUPABASE_DB_URL: pooler(DEV) });
    expect(r).toEqual({ code: 0, lines: ['db-guard: ok'] });
  });
});

describe('db-guard CLI (env only, refs.json dev)', () => {
  function cli(env: Record<string, string>) {
    const res = spawnSync(process.execPath, [script], {
      cwd: repoRoot,
      encoding: 'utf8',
      timeout: 20_000,
      env: { PATH: process.env.PATH ?? '', ...env },
    });
    return { status: res.status, out: `${res.stdout}${res.stderr}` };
  }

  test('foreign pooler URL in Actions → exit 1, one line, no URL/password/ref', () => {
    const r = cli({ GITHUB_ACTIONS: 'true', SUPABASE_REF: DEV, SUPABASE_DB_URL: pooler(FOREIGN) });
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.out.trim().split('\n')).toHaveLength(1);
    expect(r.out).not.toContain('PLANTED');
    expect(r.out).not.toContain(FOREIGN);
    expect(r.out).not.toContain(DEV);
  });

  test('dev pooler URL in Actions → exit 0, mask then ok (refs from refs.json)', () => {
    const r = cli({ GITHUB_ACTIONS: 'true', SUPABASE_REF: DEV, SUPABASE_DB_URL: pooler(DEV) });
    expect(r.status).toBe(0);
    expect(r.out.trim().split('\n')).toEqual([`::add-mask::${PW}`, 'db-guard: ok']);
  });

  test('variables missing → exit 1 naming both', () => {
    const r = cli({ GITHUB_ACTIONS: 'true' });
    expect(r.status).toBe(1);
    expect(r.out).toContain('SUPABASE_DB_URL');
    expect(r.out).toContain('SUPABASE_REF');
  });
});

/**
 * 01c AC-8: with `E2E_TARGET=staging` the guard accepts a hosted URL whose ref equals `SUPABASE_REF` and is not a
 * dev ref (same masks, same one-line refusals); it refuses a dev ref. Any other `E2E_TARGET` behaves as before.
 */
describe('01c AC-8: E2E_TARGET=staging', () => {
  const staging = (env: Record<string, string>) => ({ ...env, E2E_TARGET: 'staging' });

  test.each([
    ['pooler', pooler(OTHER)],
    ['direct', direct(OTHER)],
  ])('%s URL of SUPABASE_REF (not a dev ref) in Actions → mask then ok', (_n, url) => {
    const r = guard(inActions(staging({ SUPABASE_REF: OTHER, SUPABASE_DB_URL: url })));
    expect(r).toEqual({ code: 0, lines: [`::add-mask::${PW}`, 'db-guard: ok'] });
  });

  test('percent-encoded password → decoded then raw mask, as for dev', () => {
    const r = guard(inActions(staging({ SUPABASE_REF: OTHER, SUPABASE_DB_URL: pooler(OTHER, PW_RAW) })));
    expect(r).toEqual({ code: 0, lines: [`::add-mask::${PW_DECODED}`, `::add-mask::${PW_RAW}`, 'db-guard: ok'] });
  });

  test.each([
    ['the dev ref', DEV, pooler(DEV)],
    ['URL ref differs from SUPABASE_REF', OTHER, pooler(FOREIGN)],
    ['SUPABASE_REF is dev, URL is another ref', DEV, pooler(OTHER)],
    ['a local URL in Actions', OTHER, LOCAL],
    ['two @ in the authority', OTHER, `postgresql://postgres:${PW}@localhost:1@db.${OTHER}.supabase.co/postgres`],
  ])('%s → refused, one line, no values', (_n, ref, url) => {
    expectRefusal(guard(inActions(staging({ SUPABASE_REF: ref, SUPABASE_DB_URL: url }))), url);
  });

  test.each([[undefined], ['dev'], ['prod'], ['local'], ['production']])(
    'E2E_TARGET=%s: a non-dev ref is still refused (unchanged)',
    (t) => {
      const env: Record<string, string> = { SUPABASE_REF: OTHER, SUPABASE_DB_URL: pooler(OTHER) };
      if (t !== undefined) env.E2E_TARGET = t;
      expectRefusal(guard(inActions(env)), pooler(OTHER));
    },
  );

  test.each([['dev'], ['prod'], ['local']])('E2E_TARGET=%s: the dev URL is still allowed (unchanged)', (t) => {
    const r = guard(inActions({ SUPABASE_REF: DEV, SUPABASE_DB_URL: pooler(DEV), E2E_TARGET: t }));
    expect(r).toEqual({ code: 0, lines: [`::add-mask::${PW}`, 'db-guard: ok'] });
  });

  test('CLI: staging URL of SUPABASE_REF in Actions → exit 0, mask then ok', () => {
    const res = spawnSync(process.execPath, [script], {
      cwd: repoRoot,
      encoding: 'utf8',
      timeout: 20_000,
      env: { PATH: process.env.PATH ?? '', GITHUB_ACTIONS: 'true', E2E_TARGET: 'staging', SUPABASE_REF: OTHER, SUPABASE_DB_URL: pooler(OTHER) },
    });
    expect(res.status).toBe(0);
    expect(`${res.stdout}${res.stderr}`.trim().split('\n')).toEqual([`::add-mask::${PW}`, 'db-guard: ok']);
  });
});
