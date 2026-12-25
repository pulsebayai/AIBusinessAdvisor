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

/** The gate's Postgres-URL classifier (spec 01b A8 R2): one parser for the hook, CI scripts and these tests. */
export const pgUrlModule = path.join(repoRoot, '.claude', 'hooks', 'pg-url.mjs');

/**
 * The project ref of a Postgres URL, via `classifyPgUrl` (A8 R2): `hosted` → its ref; `local` or
 * `unreadable` → null. The ESM module runs in a child process (the Jest project is CJS); the URL goes
 * through stdin, never argv (A8 N11). Throws when the classifier cannot be loaded (fail closed).
 */
export function dbUrlRef(url: string): string | null {
  const program = [
    "import { readFileSync } from 'node:fs';",
    "import { pathToFileURL } from 'node:url';",
    'const { classifyPgUrl } = await import(pathToFileURL(process.argv[1]).href);',
    "const r = classifyPgUrl(readFileSync(0, 'utf8'));",
    "process.stdout.write(JSON.stringify(r && r.kind === 'hosted' ? r.ref : null));",
  ].join('\n');
  const res = spawnSync(process.execPath, ['--input-type=module', '-e', program, pgUrlModule], {
    encoding: 'utf8',
    input: url,
    timeout: 20_000,
  });
  if (res.status !== 0) throw new Error('hosted tests: the Postgres URL classifier (.claude/hooks/pg-url.mjs) could not run');
  const ref = JSON.parse(res.stdout) as unknown;
  return typeof ref === 'string' ? ref : null;
}

export type HostedEnv = { ref: string; url: string; dbUrl: string; accessToken: string };

/**
 * Throws (names only, never values) unless every needed variable is set and points at dev.
 * 01c AC-11: with `E2E_TARGET=staging` the project is instead `SUPABASE_REF`, which must be a ref and not a dev
 * ref (same rule as the staging purge, AC-10); URL and DB URL must name that same ref. Other targets: dev only.
 */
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
  const staging = (env.E2E_TARGET ?? '').trim() === 'staging';
  const project = staging ? 'staging' : 'dev';
  if (staging) {
    if (!/^[a-z]{20}$/.test(ref) || devRefs().includes(ref)) {
      throw new Error('hosted tests: on staging, SUPABASE_REF must be a project ref that is not the dev ref');
    }
  } else if (!devRefs().includes(ref)) {
    throw new Error('hosted tests: SUPABASE_REF is not the dev ref in refs.json');
  }
  if (all.has('url')) {
    let host = '';
    try {
      host = new URL(env.SUPABASE_URL as string).hostname;
    } catch {
      /* reported below */
    }
    if (host !== `${ref}.supabase.co`) throw new Error(`hosted tests: SUPABASE_URL is not the ${project} project`);
  }
  if (all.has('dbUrl') && dbUrlRef(env.SUPABASE_DB_URL as string) !== ref) {
    throw new Error(`hosted tests: SUPABASE_DB_URL is not the ${project} project`);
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
