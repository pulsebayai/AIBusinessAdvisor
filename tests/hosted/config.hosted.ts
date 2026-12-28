/**
 * 01b AC-15 + AC-16 (hosted, dev only; `npm run test:hosted` in regression.yml `hosted-checks`).
 * - Auth config: Management API `GET /v1/projects/{ref}/config/auth` → `checkAuthConfig` has no
 *   findings (fields named, never values of strings).
 * - Exposure: `GET /v1/projects/{ref}/postgrest` → `db_schema` is exactly `metrics`.
 * Uses SUPABASE_ACCESS_TOKEN (dev environment only, D3). Never prints a response body.
 */
import { checkAuthConfig, expectationsFromRepo } from './lib/auth-config';
import { hostedEnv } from './lib/hosted-env';

const API = 'https://api.supabase.com';
jest.setTimeout(60_000);

async function management(pathname: string): Promise<unknown> {
  const env = hostedEnv(['accessToken']);
  const res = await fetch(`${API}/v1/projects/${env.ref}${pathname}`, {
    headers: { Authorization: `Bearer ${env.accessToken}`, Accept: 'application/json' },
  });
  // Status only: the body holds SMTP user names and template HTML.
  if (!res.ok) throw new Error(`Management API GET ${pathname} → ${res.status}`);
  return res.json();
}

describe('dev auth config (AC-15)', () => {
  test('matches the expected dev settings', async () => {
    const findings = checkAuthConfig(await management('/config/auth'), expectationsFromRepo());
    expect(findings.map((f) => f.detail)).toEqual([]);
  });
});

describe('dev authenticator apps (09)', () => {
  test('can be set up and used, because platform admins must have one', async () => {
    const body = (await management('/config/auth')) as Record<string, unknown>;
    expect(body.mfa_totp_enroll_enabled).toBe(true);
    expect(body.mfa_totp_verify_enabled).toBe(true);
  });
});

describe('dev Data API exposure (AC-16)', () => {
  test('db_schema is exactly "metrics"', async () => {
    const body = (await management('/postgrest')) as { db_schema?: unknown };
    expect(typeof body.db_schema).toBe('string');
    const schemas = String(body.db_schema)
      .split(',')
      .map((s) => s.trim())
      .filter((s) => s !== '');
    expect(schemas).toEqual(['metrics']);
  });
});
