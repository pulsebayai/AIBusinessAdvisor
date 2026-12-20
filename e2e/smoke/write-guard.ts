import { expect, test as base, type APIRequestContext } from '@playwright/test';

/**
 * 01b AC-22 write guard: every smoke test uses this `test`. It records each request made by the
 * `page` (request event) and by the `request` fixture (wrapped), and after the test fails if any
 * request used a method other than GET, HEAD or OPTIONS — except exactly
 * `POST <SUPABASE_URL>/rest/v1/rpc/today_header` (the anon-denial probe, AC-21 e).
 * The guard does not depend on `page`, so API-only specs (exposure) launch no browser.
 * The failure message lists method + URL path only (no query strings, headers or bodies).
 */
export const supabaseApiUrl = (
  process.env.EXPO_PUBLIC_SUPABASE_URL ??
  process.env.API_URL ??
  'http://127.0.0.1:54321'
).replace(/\/$/, '');

export const ALLOWED_WRITE = { method: 'POST', url: `${supabaseApiUrl}/rest/v1/rpc/today_header` } as const;

const READ_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);

export type Recorded = { method: string; url: string };

export function writeViolations(log: Recorded[]): Recorded[] {
  return log.filter(
    (r) =>
      !READ_METHODS.has(r.method.toUpperCase()) &&
      !(r.method.toUpperCase() === ALLOWED_WRITE.method && r.url === ALLOWED_WRITE.url),
  );
}

const pathOnly = (url: string) => {
  try {
    const u = new URL(url);
    return `${u.origin}${u.pathname}`;
  } catch {
    return '<unparseable url>';
  }
};

/**
 * The guard's violation list, exactly as the teardown reports it: one `"<METHOD> <origin><path>"`
 * per write that is not the allowed probe (query string and fragment dropped). The self-test
 * asserts this list so an expected failure is proven to be the guard's (01b step 5a).
 */
export function guardMessage(log: Recorded[]): string[] {
  return writeViolations(log).map((r) => `${r.method} ${pathOnly(r.url)}`);
}

const METHOD_OF: Record<string, string | undefined> = {
  get: 'GET',
  head: 'HEAD',
  post: 'POST',
  put: 'PUT',
  patch: 'PATCH',
  delete: 'DELETE',
};

function recordingRequest(ctx: APIRequestContext, log: Recorded[], baseURL: string | undefined): APIRequestContext {
  const resolve = (u: unknown) => {
    const s = typeof u === 'string' ? u : (u as { url?: () => string })?.url?.() ?? String(u);
    try {
      return new URL(s, baseURL).href;
    } catch {
      return s;
    }
  };
  return new Proxy(ctx, {
    get(target, prop, receiver) {
      const value = Reflect.get(target, prop, receiver) as unknown;
      if (typeof value !== 'function') return value;
      const name = String(prop);
      if (name in METHOD_OF) {
        return (url: unknown, options?: unknown) => {
          log.push({ method: METHOD_OF[name] as string, url: resolve(url) });
          return (value as (...a: unknown[]) => unknown).call(target, url, options);
        };
      }
      if (name === 'fetch') {
        return (url: unknown, options?: { method?: string }) => {
          const fromRequest = (url as { method?: () => string })?.method?.();
          log.push({ method: (options?.method ?? fromRequest ?? 'GET').toUpperCase(), url: resolve(url) });
          return (value as (...a: unknown[]) => unknown).call(target, url, options);
        };
      }
      return (value as (...a: unknown[]) => unknown).bind(target);
    },
  });
}

export const test = base.extend<{ writeLog: Recorded[] }>({
  writeLog: [
    // eslint-disable-next-line no-empty-pattern -- Playwright fixtures must destructure their first argument
    async ({}, provide) => {
      const log: Recorded[] = [];
      await provide(log);
      const bad = guardMessage(log);
      expect(bad, `smoke must be read-only: ${bad.length} write request(s)`).toEqual([]);
    },
    { auto: true },
  ],
  page: async ({ page, writeLog }, provide) => {
    page.on('request', (r) => writeLog.push({ method: r.method(), url: r.url() }));
    await provide(page);
  },
  request: async ({ request, writeLog, baseURL }, provide) => {
    await provide(recordingRequest(request, writeLog, baseURL));
  },
});

export { expect };
