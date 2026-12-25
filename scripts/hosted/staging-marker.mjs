#!/usr/bin/env node
// 01c AC-9 (spec D1): prove a staging run's database carries the staging marker before anything writes to it.
//
//   E2E_TARGET=staging SUPABASE_DB_URL=… node scripts/hosted/staging-marker.mjs
//
// Runs after db-guard.mjs in every job that uses the DB URL. E2E_TARGET other than `staging` → exit 0
// `staging-marker: not a staging run`, with no connection (dev behaviour unchanged). For staging it asks the
// database (psql, connection passed through PG* environment variables, never as an argument) whether schema
// `aiba_env_staging` exists (scripts/admin/mark-staging.sql): `t` → exit 0; `f`, an error or unreadable output →
// exit 1 with one line that names no URL, password or ref. psql's own output is never printed.
// `check(env, exec)` → { code, lines } is exported for tests (exec(cmd, args, opts) → { status, stdout, stderr });
// `markerQuery(dbUrl, exec)` → 't' | 'f' | { error } is shared with scripts/release/migrate.mjs.
import { spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';

import { classifyPgUrl } from '../../.claude/hooks/pg-url.mjs';

export const MARKER_SQL = "select to_regnamespace('aiba_env_staging') is not null";

const decode = (s) => {
  try {
    return decodeURIComponent(s);
  } catch {
    return s;
  }
};

/** PG* variables for a classified (hosted or local) Postgres URL; null when it cannot be read. */
export function pgEnv(dbUrl) {
  const c = classifyPgUrl(dbUrl);
  if (c.kind === 'unreadable') return null;
  let u;
  try {
    u = new URL(dbUrl);
  } catch {
    return null;
  }
  const env = {
    PGHOST: u.hostname.replace(/^\[|\]$/g, ''),
    PGPORT: u.port || '5432',
    PGUSER: decode(u.username) || 'postgres',
    PGPASSWORD: decode(u.password),
    PGDATABASE: decode(u.pathname.replace(/^\//, '')) || 'postgres',
    PGCONNECT_TIMEOUT: '15',
    PGAPPNAME: 'aiba-staging-marker',
  };
  const sslmode = u.searchParams.get('sslmode');
  if (sslmode) env.PGSSLMODE = sslmode;
  else if (c.kind === 'hosted') env.PGSSLMODE = 'require';
  return env;
}

/** Asks the database for the marker. Never throws; never returns child output. */
export function markerQuery(dbUrl, exec) {
  const env = pgEnv(dbUrl);
  if (!env) return { error: 'the database URL cannot be read' };
  let res;
  try {
    res = exec('psql', ['-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', MARKER_SQL], { env });
  } catch {
    return { error: 'psql could not be started' };
  }
  if (res?.error?.code === 'ENOENT') return { error: 'psql is not installed' };
  if (!res || res.status !== 0) return { error: 'the marker query failed' };
  const out = String(res.stdout ?? '').trim();
  if (out === 't' || out === 'f') return out;
  return { error: 'the marker query gave unreadable output' };
}

/** @returns {{ code: 0 | 1, lines: string[] }} */
export function check(env, exec) {
  try {
    if ((env.E2E_TARGET ?? '').trim() !== 'staging') return { code: 0, lines: ['staging-marker: not a staging run'] };
    const url = (env.SUPABASE_DB_URL ?? '').trim();
    if (!url) return { code: 1, lines: ['staging-marker: SUPABASE_DB_URL missing; refusing'] };
    const r = markerQuery(url, exec);
    if (r === 't') return { code: 0, lines: ['staging-marker: ok (the database carries the staging marker)'] };
    if (r === 'f') {
      return { code: 1, lines: ['staging-marker: the database has no staging marker (scripts/admin/mark-staging.sql); refusing'] };
    }
    return { code: 1, lines: [`staging-marker: ${r.error}; refusing`] };
  } catch {
    return { code: 1, lines: ['staging-marker: could not evaluate; failing closed'] };
  }
}

/** Real exec: inherited PG* variables dropped (PGSERVICE would override the host), only ours reach psql; output captured. */
export function spawnExec(cmd, args, opts = {}) {
  const base = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^PG/.test(k)));
  const res = spawnSync(cmd, args, {
    encoding: 'utf8',
    env: { ...base, ...(opts.env ?? {}) },
    input: opts.input ?? '',
    maxBuffer: 16 * 1024 * 1024,
  });
  return { status: res.status, stdout: res.stdout ?? '', stderr: res.stderr ?? '', error: res.error };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const res = check(process.env, spawnExec);
  const out = `${res.lines.join('\n')}\n`;
  if (res.code === 0) process.stdout.write(out);
  else process.stderr.write(out);
  process.exitCode = res.code;
}
