#!/usr/bin/env node
// Test helper (tester-owned, 01c): call `check(env, exec)` (staging-marker.mjs) or `run({ argv, env, io, exec })`
// (release/migrate.mjs) with a fake `exec` and `io`, in a child process (the CJS Jest project needs no ESM mode).
// Usage: node tests/scripts/helpers/run-with-exec.mjs <module path> <scenario.json>
// scenario: { fn: 'check' | 'run', env, argv, isTTY, answers: { url, ref, confirm }, world, out }
// world (the fake machine): dirty, fetchStatus, onMain, marker ('t' | 'f' | 'error' | <other text>),
//   kind ('fresh' | 'advisor' | 'other' | 'error' | <other text>; default: fresh), dryRunStatus, pushStatus, missing (a version left out of the target's history), versions, url, password,
//   throwOn (a command word whose exec throws).
// exec(cmd, args): git (status/diff/fetch/merge-base/branch --contains/other), psql (marker query when the args
//   mention aiba_env_staging, history when they mention schema_migrations, project kind when they hold the text of
//   scripts/release/project-kind.sql), `npx --no-install supabase` (db push
//   [--dry-run], migration list). Child output deliberately holds the URL and the password (redaction proof).
// io.ask(question, { hidden }): hidden → the URL; a question naming "apply to" → the confirmation; else the ref.
// Writes { result, prints, asks, calls, stray } to `out`; `stray` is anything written to stdout/stderr directly.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [modPath, scenarioPath] = process.argv.slice(2);
const sc = JSON.parse(readFileSync(scenarioPath, 'utf8'));
const w = sc.world ?? {};
const prints = [];
const asks = [];
const calls = [];
let stray = '';
const leak = `${w.url ?? ''} password=${w.password ?? ''}`;
const ok = (stdout = '', stderr = '') => ({ status: 0, stdout, stderr });
const fail = (status, stderr = '') => ({ status, stdout: '', stderr });

function respond(cmd, a) {
  const line = a.join(' ');
  if (w.throwOn && (cmd === w.throwOn || a.includes(w.throwOn))) throw new Error(`spawn failed for ${leak}`);
  if (cmd === 'git') {
    if (a.includes('status')) return ok(w.dirty ? ' M scripts/release/migrate.mjs\n' : '');
    if (a.includes('diff') || a.includes('diff-index')) return w.dirty ? { status: 1, stdout: 'scripts/x\n', stderr: '' } : ok();
    if (a.includes('fetch')) return (w.fetchStatus ?? 0) === 0 ? ok() : fail(w.fetchStatus, 'fatal: could not read from remote');
    if (a.includes('merge-base')) return w.onMain === false ? fail(1) : ok();
    if (a.includes('--contains')) return ok(w.onMain === false ? '  origin/feat/other\n' : '  origin/main\n');
    return ok('0123456789abcdef0123456789abcdef01234567\n');
  }
  if (cmd === 'psql') {
    if (/aiba_env_staging/.test(line)) {
      if (w.marker === 'error') return fail(2, `psql: error: connection to ${leak} failed`);
      return ok(`${w.marker ?? 'f'}\n`, `NOTICE: connected to ${leak}\n`);
    }
    if (/'fresh'/.test(line)) {
      if (w.kind === 'error') return fail(2, `psql: error: connection to ${leak} failed`);
      return ok(`${w.kind ?? 'fresh'}\n`);
    }
    if (/schema_migrations/.test(line)) return ok(`${(w.versions ?? []).filter((v) => v !== w.missing).join('\n')}\n`);
    return ok();
  }
  if (cmd === 'npx' && a[0] === '--no-install' && a[1] === 'supabase') {
    if (a.includes('push')) {
      const dry = a.includes('--dry-run');
      const status = dry ? (w.dryRunStatus ?? 0) : (w.pushStatus ?? 0);
      const out = dry
        ? `Connecting to remote database ${leak}\nWould push these migrations:\n • 20991231000000_synthetic.sql\n`
        : `Connecting to remote database ${leak}\nApplying migration 20991231000000_synthetic.sql...\n`;
      return { status, stdout: out, stderr: status ? `failed to connect to ${leak}` : `Connecting to ${leak}` };
    }
    if (a.includes('migration') && a.includes('list')) {
      const migrations = (w.versions ?? []).map((v) => ({ local: v, remote: v === w.missing ? '' : v }));
      return ok(JSON.stringify({ migrations }), `Connecting to remote database ${leak}\n`);
    }
    return ok();
  }
  return fail(127, `unexpected command ${cmd}`);
}

function exec(cmd, args = []) {
  const a = (args ?? []).map(String);
  calls.push({ cmd: String(cmd), args: a });
  return respond(String(cmd), a);
}

const io = {
  isTTY: sc.isTTY !== false,
  print: (text) => prints.push(String(text)),
  ask: async (question, opts = {}) => {
    const q = String(question);
    asks.push({ question: q, hidden: Boolean(opts?.hidden) });
    if (opts?.hidden) return sc.answers?.url ?? '';
    if (/apply to/i.test(q)) return sc.answers?.confirm ?? '';
    return sc.answers?.ref ?? '';
  },
};

const origOut = process.stdout.write.bind(process.stdout);
const origErr = process.stderr.write.bind(process.stderr);
process.stdout.write = (chunk, ...rest) => ((stray += String(chunk)), typeof rest.at(-1) === 'function' && rest.at(-1)(), true);
process.stderr.write = (chunk, ...rest) => ((stray += String(chunk)), typeof rest.at(-1) === 'function' && rest.at(-1)(), true);

let result;
try {
  const mod = await import(pathToFileURL(path.resolve(modPath)).href);
  if (typeof mod[sc.fn] !== 'function') throw new Error(`export "${sc.fn}" is not a function`);
  result =
    sc.fn === 'check'
      ? await mod.check(sc.env ?? {}, exec)
      : await mod.run({ argv: sc.argv ?? [], env: sc.env ?? {}, io, exec });
} catch (e) {
  result = { harnessError: String(e?.message ?? e).split('\n')[0] };
}
process.stdout.write = origOut;
process.stderr.write = origErr;
writeFileSync(sc.out, JSON.stringify({ result: result ?? null, prints, asks, calls, stray }));
