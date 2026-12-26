#!/usr/bin/env node
// 01c AC-14 to AC-17 (spec D3): apply the migrations to staging or production, run by Raja from a terminal.
//
//   node scripts/release/migrate.mjs --target <staging|prod>
//
// Never run by CI or an agent. The same steps for both targets:
//   1. refuse (before asking for anything) an unknown target, CI, no terminal, uncommitted changes, or a HEAD
//      that is not on origin/main after `git fetch origin main`;
//   2. ask for the session pooler URL in a hidden prompt (never argv or env) and for the project ref (visible);
//      refuse a URL that is not a hosted Supabase URL, a dev ref, or a ref other than the one typed;
//   3. ask the database for the staging marker (psql; connection through PG* environment variables): prod must be
//      unmarked, staging marked; an unreadable marker refuses. Then ask what the project is (project-kind.sql):
//      only a new, empty project or an existing advisor database goes on, so the Tally sync DB or another live
//      project is refused before the dry run;
//   4. show `supabase db push --skip-vault --dry-run`, apply only after the exact words `apply to <target>` (always
//      `--skip-vault`), then check that every migration file is in the target's history.
// Output never holds the URL or the password (raw or percent-decoded), including the Supabase CLI's own output.
// "Nothing was applied" is said only for refusals and cancellations before the push.
// The Supabase CLI runs as `npx --no-install supabase` (the repo's pinned CLI; run `npm ci` first). Needs psql.
// Accepted risk (spec): the URL is visible in the local process list while the Supabase CLI runs.
// `run({ argv, env, io, exec, which })` resolves to the exit code (tests pass a fake io and exec).
import { spawnSync } from 'node:child_process';
import { accessSync, constants, readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { classifyPgUrl } from '../../.claude/hooks/pg-url.mjs';
import { markerQuery, pgEnv } from '../hosted/staging-marker.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.join(HERE, '..', '..');
const REFS_FILE = path.join(REPO, '.claude', 'hooks', 'refs.json');
const MIGRATIONS = path.join(REPO, 'supabase', 'migrations');
const TARGETS = ['staging', 'prod'];
const KIND_FILE = path.join(HERE, 'project-kind.sql');
const HISTORY_SQL = 'select version from supabase_migrations.schema_migrations order by version';
const USAGE = 'usage: node scripts/release/migrate.mjs --target <staging|prod>';
const SUPABASE = ['--no-install', 'supabase'];

class Refusal extends Error {}

function parseArgs(argv) {
  let target;
  for (let i = 0; i < argv.length; i++) {
    const a = String(argv[i]);
    if (a === '--target') target = argv[++i];
    else if (a.startsWith('--target=')) target = a.slice('--target='.length);
    else throw new Refusal(`unknown argument (the URL is only ever asked for); ${USAGE}`);
  }
  if (!TARGETS.includes(target)) throw new Refusal(`--target must be staging or prod; ${USAGE}`);
  return target;
}

const truthy = (v) => v !== undefined && v !== '' && !['false', '0'].includes(String(v).toLowerCase());

function decode(s) {
  try {
    return decodeURIComponent(s);
  } catch {
    return s;
  }
}

/** The password between the userinfo's first ':' and its '@', raw (as typed) and percent-decoded. */
export function passwords(url) {
  const m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#]*)@/i.exec(url);
  if (!m) return [];
  const userinfo = m[1];
  const colon = userinfo.indexOf(':');
  if (colon === -1) return [];
  const raw = userinfo.slice(colon + 1);
  return [raw, decode(raw)].filter(Boolean);
}

/** Removes the URL, its password (raw and decoded) and any other URL from text. */
export function makeRedactor(url) {
  const secrets = [...new Set([url, ...passwords(url)].filter((s) => s && s.length > 0))].sort((a, b) => b.length - a.length);
  return (text) => {
    let t = String(text ?? '');
    for (const s of secrets) t = t.split(s).join('***');
    return t.replace(/\b[a-z][a-z0-9+.-]*:\/\/\S+/gi, '<url>');
  };
}

function localVersions() {
  return readdirSync(MIGRATIONS)
    .filter((f) => /^\d+_.*\.sql$/.test(f))
    .map((f) => f.split('_')[0])
    .sort();
}

export function readDevRefs() {
  const refs = JSON.parse(readFileSync(REFS_FILE, 'utf8'));
  if (!Array.isArray(refs.dev)) throw new Refusal('.claude/hooks/refs.json has no "dev" array; failing closed');
  return new Set(refs.dev);
}

/** Exit code. Every git, psql and supabase call goes through exec(cmd, args, opts). */
export async function run({ argv = [], env = {}, io, exec, which } = {}) {
  let stage = 'before'; // 'before' the push → "nothing was applied"; 'push' or later → never say so
  let redact = (t) => String(t ?? '').replace(/\b[a-z][a-z0-9+.-]*:\/\/\S+/gi, '<url>');
  const say = (text) => io.print(redact(text));
  const refuse = (msg) => {
    say(`migrate: refused: ${msg}. Nothing was applied.`);
    return 1;
  };
  const showChild = (res) => {
    const out = `${res?.stdout ?? ''}${res?.stderr ? `\n${res.stderr}` : ''}`.trim();
    if (out) say(out);
  };

  try {
    // 1. before asking for anything
    const target = parseArgs(argv);
    if (truthy(env.CI) || env.GITHUB_ACTIONS === 'true') throw new Refusal('this script never runs in CI');
    if (!io?.isTTY) throw new Refusal('run it from an interactive terminal');
    const status = exec('git', ['status', '--porcelain']);
    if (!status || status.status !== 0) throw new Refusal('git status failed; run it from the repository');
    if (String(status.stdout ?? '').trim() !== '') throw new Refusal('the working tree has uncommitted changes');
    const fetched = exec('git', ['fetch', '--quiet', 'origin', 'main']);
    if (!fetched || fetched.status !== 0) throw new Refusal('git fetch origin main failed');
    const onMain = exec('git', ['merge-base', '--is-ancestor', 'HEAD', 'origin/main']);
    if (!onMain || onMain.status !== 0) throw new Refusal('HEAD is not on origin/main; check out main and pull');
    if (which && !which('psql')) {
      throw new Refusal('psql (the PostgreSQL client) is not installed or not on PATH; install it (macOS: brew install libpq, then brew link --force libpq)');
    }

    // 2. the URL (hidden) and the ref the user expects
    const url = String((await io.ask(`Session pooler connection string of the ${target} project (hidden): `, { hidden: true })) ?? '').trim();
    redact = makeRedactor(url);
    const typed = String((await io.ask(`Project ref of the ${target} project (20 letters, as in its dashboard URL): `, { hidden: false })) ?? '').trim();
    const c = classifyPgUrl(url);
    if (c.kind !== 'hosted') throw new Refusal('the connection string is not a hosted Supabase Postgres URL');
    if (readDevRefs().has(c.ref)) throw new Refusal('the connection string is the dev project');
    if (!/^[a-z]{20}$/.test(typed) || typed !== c.ref) throw new Refusal('the connection string is not the project ref you typed');
    if (!pgEnv(url)) throw new Refusal('the connection string cannot be read');

    // 3. the staging marker decides
    const marker = markerQuery(url, exec);
    if (marker !== 't' && marker !== 'f') throw new Refusal(`could not read the staging marker (${marker.error})`);
    if (target === 'prod' && marker === 't') throw new Refusal('this database carries the staging marker; it is not production');
    if (target === 'staging' && marker === 'f') {
      throw new Refusal('this database has no staging marker (scripts/admin/mark-staging.sql); it is not staging');
    }
    const asked = exec('psql', ['-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', readFileSync(KIND_FILE, 'utf8')], { env: pgEnv(url) });
    const kind = asked?.status === 0 ? String(asked.stdout ?? '').trim() : 'unreadable';
    if (kind === 'other') {
      throw new Refusal('this project is neither new and empty nor an advisor database (it holds other tables or accounts); check you copied the right connection string');
    }
    if (kind !== 'fresh' && kind !== 'advisor') throw new Refusal('could not read what this project holds');
    const what = kind === 'fresh' ? 'a new, empty project' : 'an existing advisor database';
    say(`migrate: ${target} project checked: ${what}, ref as typed, ${marker === 't' ? 'staging marker present' : 'no staging marker'}.`);

    // 4. dry run, exact confirmation, push, history
    const remote = `--remote=${url}`;
    const dry = exec('npx', [...SUPABASE, 'db', 'push', remote, '--skip-vault', '--dry-run'], {});
    showChild(dry);
    if (!dry || dry.status !== 0) {
      throw new Refusal('the dry run failed (is the Supabase CLI installed? run npm ci)');
    }
    const words = `apply to ${target}`;
    const answer = String((await io.ask(`Type "${words}" to apply the migrations above to ${target}: `, { hidden: false })) ?? '').trim();
    if (answer !== words) {
      say('migrate: cancelled. Nothing was applied.');
      return 1;
    }

    stage = 'push';
    const pushed = exec('npx', [...SUPABASE, 'db', 'push', remote, '--skip-vault', '--yes'], {});
    showChild(pushed);
    if (!pushed || pushed.status !== 0) {
      say(`migrate: the push failed. Some migrations may have been applied; check the ${target} migration history (supabase_migrations.schema_migrations) before running again.`);
      return 1;
    }

    stage = 'history';
    const hist = exec('psql', ['-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', HISTORY_SQL], { env: pgEnv(url) });
    if (!hist || hist.status !== 0) {
      say(`migrate: the push finished, but the ${target} migration history could not be read; check it before going on.`);
      return 1;
    }
    const applied = new Set(String(hist.stdout ?? '').split('\n').map((l) => l.trim()).filter(Boolean));
    const missing = localVersions().filter((v) => !applied.has(v));
    if (missing.length) {
      say(`migrate: the push finished, but ${missing.length} migration file(s) are not in the ${target} history: ${missing.join(', ')}.`);
      return 1;
    }
    say(`migrate: done. Every migration file is in the ${target} history.`);
    return 0;
  } catch (e) {
    if (e instanceof Refusal) return refuse(e.message);
    if (e?.name === 'Cancelled') {
      say(stage === 'before' ? 'migrate: cancelled. Nothing was applied.' : 'migrate: interrupted; check the migration history.');
      return 130;
    }
    if (stage === 'before') return refuse('an unexpected error stopped it before the push');
    say('migrate: an unexpected error stopped it after the push started. Some migrations may have been applied; check the migration history.');
    return 1;
  }
}

// ------------------------------------------------------------------ terminal wiring (not used by tests)

/** exec for the CLI: repo root, captured output, inherited PG* variables dropped (only ours reach psql). */
function realExec(cmd, args, opts = {}) {
  const base = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^PG/.test(k)));
  const res = spawnSync(cmd, args, {
    cwd: REPO,
    encoding: 'utf8',
    env: { ...base, ...(opts.env ?? {}) },
    stdio: ['ignore', 'pipe', 'pipe'],
    maxBuffer: 64 * 1024 * 1024,
  });
  return { status: res.status, stdout: res.stdout ?? '', stderr: res.stderr ?? '', error: res.error };
}

function onPath(cmd) {
  for (const dir of (process.env.PATH ?? '').split(path.delimiter).filter(Boolean)) {
    try {
      accessSync(path.join(dir, cmd), constants.X_OK);
      return true;
    } catch {
      /* next */
    }
  }
  return false;
}

function cancelled() {
  const e = new Error('cancelled');
  e.name = 'Cancelled';
  return e;
}

/** Reads one line without echo (raw mode); Ctrl-C or Ctrl-D cancels. */
function askHidden(question) {
  return new Promise((resolve, reject) => {
    const stdin = process.stdin;
    process.stdout.write(question);
    let buf = '';
    const done = (err) => {
      stdin.removeListener('data', onData);
      stdin.setRawMode(false);
      stdin.pause();
      process.stdout.write('\n');
      if (err) reject(err);
      else resolve(buf);
    };
    const onData = (chunk) => {
      for (const ch of String(chunk)) {
        if (ch === '\r' || ch === '\n') return done();
        if (ch === '\u0003' || ch === '\u0004') return done(cancelled());
        if (ch === '\u007f' || ch === '\b') buf = buf.slice(0, -1);
        else if (ch >= ' ') buf += ch;
      }
    };
    stdin.setEncoding('utf8');
    stdin.setRawMode(true);
    stdin.resume();
    stdin.on('data', onData);
  });
}

function askVisible(question) {
  return new Promise((resolve, reject) => {
    const rl = createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    let answered = false;
    rl.on('SIGINT', () => {
      rl.close();
      reject(cancelled());
    });
    rl.on('close', () => {
      if (!answered) reject(cancelled());
    });
    rl.question(question, (a) => {
      answered = true;
      rl.close();
      resolve(a);
    });
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const io = {
    isTTY: Boolean(process.stdin.isTTY && process.stdout.isTTY),
    print: (text) => process.stdout.write(`${text}\n`),
    ask: (question, opts = {}) => (opts.hidden ? askHidden(question) : askVisible(question)),
  };
  run({ argv: process.argv.slice(2), env: process.env, io, exec: realExec, which: onPath }).then((code) => {
    process.exitCode = code;
  });
}
