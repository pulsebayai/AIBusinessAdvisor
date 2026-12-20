import { readFileSync } from 'node:fs';
import path from 'node:path';

/**
 * 01b AC-20: where e2e admin helpers (secret key: create user, generate_link) may run.
 * - The Supabase URL is loopback (local stack), or
 * - `E2E_TARGET=dev` and the URL is exactly `https://<ref>.supabase.co` with `<ref>` in
 *   `.claude/hooks/refs.json` `dev` (positive allowlist; staging/prod refs are never in the repo).
 * Anything else throws before any request. The error names no URL, host or ref.
 * Tester-owned (e2e/**); unit-tested in `tests/hosted/lib/admin-target.test.ts`.
 */
export type E2ETarget = 'local' | 'dev' | 'staging' | 'prod';

const TARGETS: readonly E2ETarget[] = ['local', 'dev', 'staging', 'prod'];
const LOOPBACK = new Set(['127.0.0.1', 'localhost', '[::1]', '::1']);
const REF = /^[a-z]{20}$/;

/** `E2E_TARGET` (default `local`); an unknown value throws (fail closed). */
export function e2eTarget(env: NodeJS.ProcessEnv = process.env): E2ETarget {
  const raw = (env.E2E_TARGET ?? '').trim();
  if (raw === '') return 'local';
  if ((TARGETS as readonly string[]).includes(raw)) return raw as E2ETarget;
  throw new Error('E2E_TARGET must be one of local, dev, staging, prod.');
}

/** True for the hosted sign-in path (UI send intercepted, code from admin generate_link). */
export function isHostedTarget(env: NodeJS.ProcessEnv = process.env): boolean {
  return e2eTarget(env) !== 'local';
}

/** The dev refs from `.claude/hooks/refs.json` (the hook's allowlist). */
export function devRefs(): string[] {
  const file = path.resolve(__dirname, '..', '..', '.claude', 'hooks', 'refs.json');
  const parsed = JSON.parse(readFileSync(file, 'utf8')) as { dev?: unknown };
  return Array.isArray(parsed.dev) ? parsed.dev.filter((r): r is string => typeof r === 'string') : [];
}

export function assertAdminTarget(url: string, env: NodeJS.ProcessEnv, refs: string[]): void {
  let u: URL;
  try {
    u = new URL(url);
  } catch {
    throw new Error('e2e admin helpers: the Supabase URL is not a valid URL.');
  }
  if ((u.protocol === 'http:' || u.protocol === 'https:') && LOOPBACK.has(u.hostname) && !u.username && !u.password) {
    return;
  }
  let target: E2ETarget;
  try {
    target = e2eTarget(env);
  } catch {
    throw new Error('e2e admin helpers: E2E_TARGET is not a known target.');
  }
  if (target !== 'dev') {
    throw new Error('e2e admin helpers run only against the local stack or (E2E_TARGET=dev) the dev project.');
  }
  const m = /^([a-z]{20})\.supabase\.co$/.exec(u.hostname);
  const ok =
    u.protocol === 'https:' &&
    u.port === '' &&
    !u.username &&
    !u.password &&
    m !== null &&
    REF.test(m[1]) &&
    refs.includes(m[1]);
  if (!ok) {
    throw new Error('e2e admin helpers: the Supabase URL is not the dev project listed in .claude/hooks/refs.json.');
  }
}
