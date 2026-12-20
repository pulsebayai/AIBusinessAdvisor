import path from 'node:path';

import type { BrowserContextOptions } from '@playwright/test';

import { assertAdminTarget, devRefs } from './target';

/**
 * Test users and sessions for e2e (step 10; 01b AC-20 hosted mode).
 *
 * - Fixture users come from `fixtures/nexa/seed.sql` (synthetic, `.test` emails).
 * - Per-run users (`e2e-<runId>-<tag>-<n>@nexa.test`) are for flows that request codes
 *   repeatedly, so OTP rate limits (1 code / email / 60 s) never collide across tests.
 * - Admin calls use the secret key, read from the environment at runtime: locally
 *   `eval "$(supabase status -o env)"` exports SECRET_KEY / SERVICE_ROLE_KEY; on dev the
 *   `regression.yml` e2e job sets SUPABASE_SECRET_KEY. Never a literal, never a committed file.
 *   Every admin call first passes `assertAdminTarget` (loopback, or E2E_TARGET=dev + dev ref).
 * - Nothing here logs an email, a code or a token (AC-27).
 */

export const FIXTURE = {
  owner: 'owner@nexa.test',
  other: 'other@nexa.test',
  multi: 'multi@nexa.test',
  nomember: 'nomember@nexa.test',
} as const;

export const BUSINESS = {
  nexa: 'Nexa Electronics (sample)',
  other: 'Other Traders (test)',
} as const;

/** storageState files written by `auth.setup.ts` (under the git-ignored `test-results/`). */
const STATE_DIR = path.resolve(__dirname, '..', '..', 'test-results', '.auth');
export const STATE = {
  owner: path.join(STATE_DIR, 'owner.json'),
  multi: path.join(STATE_DIR, 'multi.json'),
  nomember: path.join(STATE_DIR, 'nomember.json'),
} as const;

export function supabaseUrl(): string {
  const url = (process.env.EXPO_PUBLIC_SUPABASE_URL ?? process.env.API_URL ?? '').replace(/\/$/, '');
  if (!url) {
    throw new Error('Set EXPO_PUBLIC_SUPABASE_URL (or export `supabase status -o env`).');
  }
  return url;
}

export function publishableKey(): string {
  const key =
    process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.PUBLISHABLE_KEY ?? process.env.ANON_KEY;
  if (!key) {
    throw new Error('Set EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY (or export `supabase status -o env`).');
  }
  return key;
}

const LOOPBACK = new Set(['127.0.0.1', 'localhost', '[::1]', '::1']);

export function isLocalSupabase(): boolean {
  try {
    return LOOPBACK.has(new URL(supabaseUrl()).hostname);
  } catch {
    return false;
  }
}

/**
 * Throws unless admin helpers may run against this Supabase URL (01b AC-20): the local stack, or
 * E2E_TARGET=dev with the dev ref from `.claude/hooks/refs.json`. Never a staging/prod project.
 */
export function assertAdminAllowed(): void {
  assertAdminTarget(supabaseUrl(), process.env, devRefs());
}

function secretKey(): string {
  assertAdminAllowed();
  const key =
    process.env.E2E_SUPABASE_SECRET_KEY ??
    process.env.SUPABASE_SECRET_KEY ??
    process.env.SECRET_KEY ??
    process.env.SERVICE_ROLE_KEY;
  if (!key) {
    throw new Error('Export the secret key: eval "$(supabase status -o env)" (SECRET_KEY), or SUPABASE_SECRET_KEY on dev.');
  }
  return key;
}

const RUN_ID = `${Date.now().toString(36)}${process.pid.toString(36)}`;
let counter = 0;

/** A fresh synthetic address for this worker process; never a fixture user. */
export function uniqueEmail(tag: string): string {
  counter += 1;
  return `e2e-${RUN_ID}-${tag}-${counter}@nexa.test`;
}

async function call(pathname: string, init: { method: string; body?: unknown; admin?: boolean }): Promise<unknown> {
  const key = init.admin ? secretKey() : publishableKey();
  const res = await fetch(`${supabaseUrl()}${pathname}`, {
    method: init.method,
    headers: {
      apikey: key,
      ...(init.admin ? { Authorization: `Bearer ${key}` } : {}),
      'Content-Type': 'application/json',
    },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
  });
  const body: unknown = await res.json().catch(() => undefined);
  if (!res.ok) {
    // Status and error code only: the body may echo the email.
    const code = body && typeof body === 'object' && 'error_code' in body ? String(body.error_code) : '';
    throw new Error(`${init.method} ${pathname.split('?')[0]} failed: ${res.status} ${code}`);
  }
  return body;
}

/** Creates a confirmed user with no membership (a "known" account). Returns its id. */
export async function createUser(email: string): Promise<string> {
  const body = (await call('/auth/v1/admin/users', {
    method: 'POST',
    admin: true,
    body: { email, email_confirm: true },
  })) as { id: string };
  return body.id;
}

/** Asks auth to send an OTP email (as the app does), without a browser. */
export async function requestOtpApi(email: string): Promise<void> {
  await call('/auth/v1/otp', { method: 'POST', body: { email, create_user: true } });
}

export type AuthSession = {
  access_token: string;
  refresh_token: string;
  expires_at: number;
  expires_in: number;
  token_type: string;
  user: { id: string; email?: string };
};

/**
 * Mints a sign-in code for `email` with admin `generate_link` (`type: magiclink`, field
 * `email_otp`); no email is sent. Hosted e2e types it into the UI (01b AC-20). Never logged.
 * Note: it resets the user's OTP send window.
 */
export async function mintOtp(email: string): Promise<string> {
  const link = (await call('/auth/v1/admin/generate_link', {
    method: 'POST',
    admin: true,
    body: { type: 'magiclink', email },
  })) as { email_otp?: string };
  if (!link.email_otp) throw new Error('generate_link returned no OTP');
  return link.email_otp;
}

/**
 * A new, independent session for an existing user, without email: admin `generate_link`
 * returns the OTP, which is verified directly. Used by tests that end their session
 * (sign-out) so they never revoke the shared setup sessions. Note: it resets the user's
 * OTP send window, so never mint for a user whose UI sign-in may be in flight.
 */
export async function mintSession(email: string): Promise<AuthSession> {
  const token = await mintOtp(email);
  return (await call('/auth/v1/verify', {
    method: 'POST',
    body: { type: 'email', email, token },
  })) as AuthSession;
}

export type StorageState = Exclude<BrowserContextOptions['storageState'], string | undefined>;

const AUTH_KEY = /^sb-.+-auth-token$/;

/**
 * Copies a storageState written by `auth.setup.ts` and edits its supabase-js session entry.
 * The key is found by shape (`sb-<ref>-auth-token`), not hard-coded.
 */
export function editSession(
  state: StorageState,
  edit: (session: AuthSession) => AuthSession,
): StorageState {
  let found = false;
  const origins = state.origins.map((o) => ({
    ...o,
    localStorage: o.localStorage.map((item) => {
      if (!AUTH_KEY.test(item.name)) return item;
      found = true;
      return { ...item, value: JSON.stringify(edit(JSON.parse(item.value) as AuthSession)) };
    }),
  }));
  if (!found) throw new Error('storageState has no supabase-js auth entry');
  return { cookies: state.cookies, origins };
}

export function hasAuthEntry(entries: { name: string }[]): boolean {
  return entries.some((e) => AUTH_KEY.test(e.name));
}
