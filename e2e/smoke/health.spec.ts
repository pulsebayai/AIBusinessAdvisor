import { expect, supabaseApiUrl, test } from './write-guard';

/**
 * 01b AC-21 (a), (b), (e) — read-only, anon, prod-safe. URL and publishable key from the
 * environment (never literals); runs under the write guard (AC-22).
 */
const key =
  process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.PUBLISHABLE_KEY ?? process.env.ANON_KEY ?? '';

const codeOf = (body: unknown) =>
  body && typeof body === 'object' && 'code' in body ? String((body as { code: unknown }).code) : undefined;

test.describe('smoke: API health (AC-21)', () => {
  test.beforeAll(() => {
    if (!key) throw new Error('Set EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY (or export `supabase status -o env`).');
  });

  test('(a) GET /auth/v1/health → 200', async ({ request }) => {
    const res = await request.get(`${supabaseApiUrl}/auth/v1/health`, { headers: { apikey: key } });
    expect(res.status()).toBe(200);
  });

  test('(b) GET /rest/v1/__exposure_probe (metrics) answers a PostgREST error code, not 5xx', async ({ request }) => {
    const res = await request.get(`${supabaseApiUrl}/rest/v1/__exposure_probe`, {
      headers: { apikey: key, 'Accept-Profile': 'metrics' },
    });
    const code = codeOf(await res.json().catch(() => undefined));
    expect(res.status()).toBeLessThan(500);
    expect(code, 'response must carry a PostgREST error code').toMatch(/^(PGRST\d{3}|\d{5}|[0-9A-Z]{5})$/);
  });

  test('(e) anon POST /rest/v1/rpc/today_header is denied (the one allowed write-shaped call)', async ({ request }) => {
    const res = await request.post(`${supabaseApiUrl}/rest/v1/rpc/today_header`, {
      headers: { apikey: key, 'Content-Profile': 'metrics', 'Content-Type': 'application/json' },
      data: {},
    });
    const code = codeOf(await res.json().catch(() => undefined));
    expect({ status: res.status(), code }).toEqual({ status: 401, code: '42501' });
  });
});
