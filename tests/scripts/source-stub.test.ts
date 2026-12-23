/**
 * 02 plan step 6 (spec §Job design "Test source"): `scripts/db/source-stub.mjs` builds the local source stub.
 *   export async function run({ dbUrl }): Promise<void>
 * CLI (no arguments): `dbUrl` = `DB_URL` of `supabase status -o json`; exit 0 on success, 1 on refusal/failure.
 * Rules tested here:
 * - `classifyPgUrl(dbUrl)` (`.claude/hooks/pg-url.mjs`) must be `local`; anything else (hosted, unreadable)
 *   → `run` rejects / the CLI exits 1 **before any SQL runs**: no `psql` (or `docker`) process is started.
 * - SQL goes through `psql` via `spawnSync` (as `tests/hosted/lib/hosted-env.ts` does; no new npm dependency),
 *   and `supabase` is resolved from PATH (`npm run test:db` puts `node_modules/.bin` on PATH). The tests put
 *   fake `psql`, `supabase`, `npx` and `docker` first on a PATH that holds nothing else but node, so no real
 *   database is ever touched: the fakes only record their argv (+ PG* env) and exit.
 * - No password is ever printed: neither the DB URL's password nor the fixed stub password (`local-stub-only`,
 *   plan Decisions O5), on success or on a psql failure.
 * What the stub then contains (databases, reader role, Vault secrets) is proved by
 * `supabase/tests/05_replica_isolation_test.sql` against the real local stack.
 * Synthetic refs (one letter × 20) only; passwords are planted at run time.
 */
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'db', 'source-stub.mjs');
const helper = path.join(__dirname, 'helpers', 'call-export.mjs');

const PW = ['pw', 'PLANTED', 'stub7'].join('-');
const STUB_PW = 'local-stub-only';
const REF = 'a'.repeat(20);
const PORT = '54399'; // no server listens here; only the fakes ever see it
const LOCAL = `postgresql://postgres:${PW}@127.0.0.1:${PORT}/postgres`;
const NON_LOCAL: [string, string][] = [
  ['hosted pooler URL', `postgresql://postgres.${REF}:${PW}@aws-0-ap-south-1.pooler.supabase.com:5432/postgres`],
  ['hosted direct URL', `postgresql://postgres:${PW}@db.${REF}.supabase.co:5432/postgres`],
  ['unreadable: two @ (local first)', `postgresql://postgres:${PW}@127.0.0.1:${PORT}@db.${REF}.supabase.co/postgres`],
  ['unreadable: host= in the query', `postgresql://postgres:${PW}@127.0.0.1:${PORT}/postgres?host=db.${REF}.supabase.co`],
  ['unreadable: multi-host', `postgresql://postgres:${PW}@127.0.0.1:${PORT},db.${REF}.supabase.co/postgres`],
  ['unknown host', `postgresql://postgres:${PW}@db.example.invalid:5432/postgres`],
];

type Call = { bin: string; argv: string[]; env: Record<string, string> };
type Sandbox = { dir: string; bin: string; log: string; calls: () => Call[]; env: NodeJS.ProcessEnv };

/** A PATH with only fake tools + node. `statusUrl` = what `supabase status -o json` reports as DB_URL. */
function sandbox(opts: { statusUrl?: string; psqlExit?: number } = {}): Sandbox {
  const dir = mkdtempSync(path.join(os.tmpdir(), 'source-stub-test-'));
  const bin = path.join(dir, 'bin');
  const log = path.join(dir, 'calls.jsonl');
  mkdirSync(bin, { recursive: true });
  writeFileSync(log, '');
  const status = JSON.stringify({ API_URL: 'http://127.0.0.1:54321', DB_URL: opts.statusUrl ?? '' });
  const fake = (name: string, body: string) => {
    const p = path.join(bin, name);
    writeFileSync(
      p,
      `#!${process.execPath}
const fs = require('node:fs');
const argv = process.argv.slice(2);
const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => k.startsWith('PG')));
fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify({ bin: ${JSON.stringify(name)}, argv, env }) + '\\n');
try { if (!process.stdin.isTTY) fs.readFileSync(0); } catch {}
${body}
`,
    );
    chmodSync(p, 0o755);
  };
  const statusBody = `if (argv.includes('status')) { process.stdout.write(${JSON.stringify(status)} + '\\n'); process.exit(0); }
process.exit(1);`;
  fake('psql', `process.exit(${opts.psqlExit ?? 0});`);
  fake('supabase', statusBody);
  fake('npx', statusBody);
  fake('docker', 'process.exit(1);');
  const env: NodeJS.ProcessEnv = {
    HOME: process.env.HOME,
    PATH: [bin, path.dirname(process.execPath)].join(path.delimiter),
    GITHUB_ACTIONS: 'false',
  };
  const calls = () =>
    readFileSync(log, 'utf8')
      .split('\n')
      .filter(Boolean)
      .map((l) => JSON.parse(l) as Call);
  return { dir, bin, log, calls, env };
}

const sandboxes: Sandbox[] = [];
afterAll(() => {
  for (const s of sandboxes) rmSync(s.dir, { recursive: true, force: true });
});
function newSandbox(opts?: Parameters<typeof sandbox>[0]) {
  const s = sandbox(opts);
  sandboxes.push(s);
  return s;
}

/** Calls run({ dbUrl }) in a child process with the sandbox PATH. */
function callRun(sb: Sandbox, dbUrl: string) {
  const res = spawnSync(process.execPath, [helper, script, 'run', JSON.stringify([{ dbUrl }])], {
    encoding: 'utf8',
    env: sb.env,
    cwd: sb.dir,
    timeout: 20_000,
  });
  const line = res.stdout.trim().split('\n').pop() ?? '';
  let parsed: { ok: boolean; value?: unknown; error?: string };
  try {
    parsed = JSON.parse(line);
  } catch {
    parsed = { ok: false, error: `helper output not JSON (status ${res.status})` };
  }
  return { ...parsed, output: `${res.stdout}\n${res.stderr}` };
}

/** Runs the CLI with no arguments in the sandbox. */
function runCli(sb: Sandbox) {
  const res = spawnSync(process.execPath, [script], { encoding: 'utf8', env: sb.env, cwd: repoRoot, timeout: 20_000 });
  return { code: res.status, output: `${res.stdout}\n${res.stderr}` };
}

const HARNESS = /Cannot find module|is not a function|helper output not JSON|ERR_MODULE_NOT_FOUND/;
const sqlCalls = (sb: Sandbox) => sb.calls().filter((c) => c.bin === 'psql' || c.bin === 'docker');
const mentionsPort = (c: Call) => [...c.argv, ...Object.values(c.env)].some((v) => v.includes(PORT));

function expectNoSecret(text: string) {
  expect(text).not.toContain(PW);
  expect(text).not.toContain(encodeURIComponent(PW));
  expect(text).not.toContain(STUB_PW);
}

test('scripts/db/source-stub.mjs exists', () => {
  expect(existsSync(script)).toBe(true);
});

describe('run({ dbUrl }): non-local URLs are refused before any SQL', () => {
  test.each(NON_LOCAL)('%s → rejects, no psql/docker started, no password or host in the error', (_n, url) => {
    const sb = newSandbox();
    const r = callRun(sb, url);
    expect(r.ok).toBe(false);
    expect(r.error ?? '').not.toMatch(HARNESS);
    expect(sqlCalls(sb)).toEqual([]);
    expectNoSecret(r.output);
    expect(r.error ?? '').not.toContain(url);
    expect(r.error ?? '').not.toContain(REF);
  });
});

describe('run({ dbUrl }): a local URL is used, its password never printed', () => {
  test('psql is started, and only against the given server', () => {
    const sb = newSandbox();
    const r = callRun(sb, LOCAL);
    expect(r.error ?? '').not.toMatch(HARNESS);
    const calls = sb.calls().filter((c) => c.bin === 'psql');
    expect(calls.length).toBeGreaterThan(0);
    expect(calls.filter((c) => !mentionsPort(c))).toEqual([]);
    expectNoSecret(r.output);
  });

  test('a failing psql → run rejects; the error names no password', () => {
    const sb = newSandbox({ psqlExit: 2 });
    const r = callRun(sb, LOCAL);
    expect(r.ok).toBe(false);
    expect(r.error ?? '').not.toMatch(HARNESS);
    expectNoSecret(r.output);
  });
});

describe('CLI: DB_URL from `supabase status -o json`', () => {
  test.each(NON_LOCAL.slice(0, 2))('status reports a %s → exit 1, no SQL, nothing secret printed', (_n, url) => {
    expect(existsSync(script)).toBe(true);
    const sb = newSandbox({ statusUrl: url });
    const r = runCli(sb);
    expect(r.code).toBe(1);
    expect(sb.calls().some((c) => (c.bin === 'supabase' || c.bin === 'npx') && c.argv.includes('status'))).toBe(true);
    expect(sqlCalls(sb)).toEqual([]);
    expectNoSecret(r.output);
    expect(r.output).not.toContain(REF);
  });

  test('status reports a local URL → psql runs against it; nothing secret printed', () => {
    expect(existsSync(script)).toBe(true);
    const sb = newSandbox({ statusUrl: LOCAL });
    const r = runCli(sb);
    const calls = sb.calls().filter((c) => c.bin === 'psql');
    expect(calls.length).toBeGreaterThan(0);
    expect(calls.filter((c) => !mentionsPort(c))).toEqual([]);
    expectNoSecret(r.output);
  });

  test('status reports a local URL but psql fails → exit 1, nothing secret printed', () => {
    expect(existsSync(script)).toBe(true);
    const sb = newSandbox({ statusUrl: LOCAL, psqlExit: 2 });
    const r = runCli(sb);
    expect(r.code).toBe(1);
    expectNoSecret(r.output);
  });
});
