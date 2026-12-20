import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';

/**
 * 01b hosted tests (`*.hosted.ts`, run only by `npm run test:hosted` in regression.yml on dev).
 * Reads the dev environment and refuses anything that is not the dev project in refs.json
 * before any request. Never prints a value (URL, key, token, response body).
 * Tester-owned (tests/**).
 */
export const repoRoot = path.resolve(__dirname, '..', '..', '..');

export function devRefs(): string[] {
  const parsed = JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as {
    dev?: unknown;
  };
  return Array.isArray(parsed.dev) ? parsed.dev.filter((r): r is string => typeof r === 'string') : [];
}

/** The project ref of a Postgres URL: pooler user `postgres.<ref>` or host `db.<ref>.supabase.co`; else null. */
export function dbUrlRef(url: string): string | null {
  let u: URL;
  try {
    u = new URL(url);
  } catch {
    return null;
  }
  if (u.protocol !== 'postgres:' && u.protocol !== 'postgresql:') return null;
  const user = /^postgres\.([a-z]{20})$/.exec(decodeURIComponent(u.username));
  const host = /^db\.([a-z]{20})\.supabase\.co$/.exec(u.hostname);
  if (user && host && user[1] !== host[1]) return null;
  if (user && (u.hostname.endsWith('.pooler.supabase.com') || host)) return user[1];
  if (host) return host[1];
  return null;
}

export type HostedEnv = { ref: string; url: string; dbUrl: string; accessToken: string };

/** Throws (names only, never values) unless every needed variable is set and points at dev. */
export function hostedEnv(needs: readonly (keyof HostedEnv)[], env: NodeJS.ProcessEnv = process.env): HostedEnv {
  const names: Record<keyof HostedEnv, string> = {
    ref: 'SUPABASE_REF',
    url: 'SUPABASE_URL',
    dbUrl: 'SUPABASE_DB_URL',
    accessToken: 'SUPABASE_ACCESS_TOKEN',
  };
  const all = new Set<keyof HostedEnv>(['ref', ...needs]);
  const missing = [...all].filter((k) => !env[names[k]]).map((k) => names[k]);
  if (missing.length) throw new Error(`hosted tests: missing ${missing.join(', ')}`);
  const ref = env.SUPABASE_REF as string;
  if (!devRefs().includes(ref)) throw new Error('hosted tests: SUPABASE_REF is not the dev ref in refs.json');
  if (all.has('url')) {
    let host = '';
    try {
      host = new URL(env.SUPABASE_URL as string).hostname;
    } catch {
      /* reported below */
    }
    if (host !== `${ref}.supabase.co`) throw new Error('hosted tests: SUPABASE_URL is not the dev project');
  }
  if (all.has('dbUrl') && dbUrlRef(env.SUPABASE_DB_URL as string) !== ref) {
    throw new Error('hosted tests: SUPABASE_DB_URL is not the dev project');
  }
  return {
    ref,
    url: (env.SUPABASE_URL ?? '').replace(/\/$/, ''),
    dbUrl: env.SUPABASE_DB_URL ?? '',
    accessToken: env.SUPABASE_ACCESS_TOKEN ?? '',
  };
}

/**
 * Runs psql against `dbUrl` (argument, never echoed). On failure the error holds the exit code and
 * the first `ERROR:` line with the URL masked; stdout is returned to the caller only.
 */
export function psql(dbUrl: string, args: string[], input?: string): string {
  const res = spawnSync('psql', [dbUrl, '-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', ...args], {
    cwd: repoRoot,
    encoding: 'utf8',
    input,
    timeout: 15 * 60_000,
    maxBuffer: 64 * 1024 * 1024,
    env: process.env,
  });
  if (res.status !== 0) {
    const line = (res.stderr ?? '').split('\n').find((l) => /ERROR:/.test(l)) ?? '';
    const masked = line.split(dbUrl).join('<db url>').replace(/postgres(ql)?:\/\/\S+/g, '<db url>');
    throw new Error(`psql exited ${res.status ?? res.signal}${masked ? `: ${masked.trim()}` : ''}`);
  }
  return res.stdout;
}

/**
 * One SQL text through stdin (`-f -`), so psql variables (`:'name'`) are interpolated; values are
 * passed with `-v name=value` and never printed.
 */
export function psqlQuery(dbUrl: string, sql: string, vars: Record<string, string> = {}): string {
  const v = Object.entries(vars).flatMap(([k, val]) => ['-v', `${k}=${val}`]);
  return psql(dbUrl, [...v, '-f', '-'], sql);
}
