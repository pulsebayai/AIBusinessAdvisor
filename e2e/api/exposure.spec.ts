import { expect, test } from '../smoke/write-guard';

// AC-19/20 (HTTP part): the Data API exposes only `metrics`. 01b AC-21 (f): also in the `smoke` project, under the AC-22 write guard.
// Anon, read-only: safe for prod smoke. URL and key come from the environment
// at runtime (`eval "$(supabase status -o env)"` locally, or the EXPO_PUBLIC_*
// names), never from literals.
const apiUrl = (process.env.EXPO_PUBLIC_SUPABASE_URL ?? process.env.API_URL ?? '').replace(/\/$/, '');
const anonKey =
  process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.PUBLISHABLE_KEY ?? process.env.ANON_KEY ?? '';

// A relation that never exists: the response then tells us only whether the
// profile (schema) itself was accepted, without reading any data.
const PROBE_PATH = '/rest/v1/__exposure_probe';
const SCHEMA_NOT_EXPOSED = 'PGRST106';

type ProbeResult = { status: number; code: string | undefined };

test.describe('Data API schema exposure (AC-19/20)', () => {
  test.beforeAll(() => {
    if (!apiUrl || !anonKey) {
      throw new Error(
        'Set EXPO_PUBLIC_SUPABASE_URL + EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY, or export `supabase status -o env` (API_URL, PUBLISHABLE_KEY/ANON_KEY).',
      );
    }
  });

  async function probe(
    request: import('@playwright/test').APIRequestContext,
    profile: string,
  ): Promise<ProbeResult> {
    const res = await request.get(`${apiUrl}${PROBE_PATH}`, {
      headers: { apikey: anonKey, 'Accept-Profile': profile },
    });
    const body: unknown = await res.json().catch(() => undefined);
    const code =
      body && typeof body === 'object' && 'code' in body ? String((body as { code: unknown }).code) : undefined;
    return { status: res.status(), code };
  }

  for (const profile of ['src_tally', 'cdm', 'app', 'public', 'graphql_public']) {
    test(`profile "${profile}" is rejected`, async ({ request }) => {
      const { status, code } = await probe(request, profile);
      expect({ status, code }, `Accept-Profile: ${profile} must be rejected as not exposed`).toEqual({
        status: 406,
        code: SCHEMA_NOT_EXPOSED,
      });
    });
  }

  test('profile "metrics" is accepted', async ({ request }) => {
    const { status, code } = await probe(request, 'metrics');
    // Non-vacuity: the answer must be a PostgREST error body (e.g. PGRST205 or
    // 42501), not a gateway 401 for a bad key or an empty body.
    expect(code, 'response must carry a PostgREST error code').toBeDefined();
    expect(code, 'Accept-Profile: metrics must not be rejected as not exposed').not.toBe(SCHEMA_NOT_EXPOSED);
    expect(status, 'Accept-Profile: metrics must not answer 406').not.toBe(406);
  });

  // AC-19 (HTTP part, step 10): anon cannot execute metrics.today_header through the Data API.
  test('anon POST /rpc/today_header is denied', async ({ request }) => {
    const res = await request.post(`${apiUrl}/rest/v1/rpc/today_header`, {
      headers: { apikey: anonKey, 'Content-Profile': 'metrics', 'Content-Type': 'application/json' },
      data: {},
    });
    const body: unknown = await res.json().catch(() => undefined);
    const code =
      body && typeof body === 'object' && 'code' in body ? String((body as { code: unknown }).code) : undefined;
    // 42501 insufficient_privilege (PostgREST answers 401 for anon); never 200 with rows.
    expect({ status: res.status(), code }).toEqual({ status: 401, code: '42501' });
  });
});
