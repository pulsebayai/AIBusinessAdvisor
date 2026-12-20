import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';

import { ALLOWED_WRITE, expect, test, writeViolations } from './write-guard';

/**
 * 01b AC-22 self-test (project `local-selftest` only; never in `smoke`): proves the write guard
 * fails a test that writes. Write attempts go to a throwaway local HTTP server or a routed URL,
 * so each request itself succeeds and only the guard can fail the test (`test.fail()`).
 * No Supabase data is touched.
 */
let server: Server;
let origin: string;

test.beforeAll(async () => {
  server = createServer((req, res) => {
    req.resume();
    res.writeHead(200, { 'content-type': 'application/json', 'access-control-allow-origin': '*' });
    res.end('{}');
  });
  await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
  origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

test.afterAll(async () => {
  await new Promise<void>((r) => server.close(() => r()));
});

test.describe('guard fails writes (expected failures)', () => {
  test('request fixture: POST /rest/v1/… makes the test fail', async ({ request }) => {
    test.fail();
    const res = await request.post(`${origin}/rest/v1/__exposure_probe`, { data: {} });
    expect(res.status()).toBe(200);
  });

  for (const method of ['put', 'patch', 'delete'] as const) {
    test(`request fixture: ${method.toUpperCase()} makes the test fail`, async ({ request }) => {
      test.fail();
      const res = await request[method](`${origin}/rest/v1/__exposure_probe`);
      expect(res.status()).toBe(200);
    });
  }

  test('request fixture: fetch with method POST makes the test fail', async ({ request }) => {
    test.fail();
    const res = await request.fetch(`${origin}/rest/v1/__exposure_probe`, { method: 'POST', data: {} });
    expect(res.status()).toBe(200);
  });

  test('page: a browser POST makes the test fail', async ({ page }) => {
    test.fail();
    await page.route('http://write-guard.invalid/**', (route) =>
      route.fulfill({ status: 200, contentType: 'application/json', body: '{}', headers: { 'access-control-allow-origin': '*' } }),
    );
    await page.setContent('<html><body>guard</body></html>');
    const status = await page.evaluate(async () => (await fetch('http://write-guard.invalid/rest/v1/x', { method: 'POST', body: '{}' })).status);
    expect(status).toBe(200);
  });

  test('POST to rpc/today_header with a query string is not the allowed call', async ({ request }) => {
    test.fail();
    const res = await request.post(`${origin}/rest/v1/rpc/today_header?x=1`, { data: {} });
    expect(res.status()).toBe(200);
  });
});

test.describe('guard allows reads (expected passes)', () => {
  test('GET and HEAD pass', async ({ request }) => {
    expect((await request.get(`${origin}/auth/v1/health`)).status()).toBe(200);
    expect((await request.head(`${origin}/auth/v1/health`)).status()).toBe(200);
  });
});

test.describe('writeViolations (pure)', () => {
  test('only the exact anon-denial probe is exempt', () => {
    expect(writeViolations([{ ...ALLOWED_WRITE }])).toEqual([]);
    expect(writeViolations([{ method: 'get', url: 'https://x.example.invalid/a' }])).toEqual([]);
    const bad = [
      { method: 'POST', url: `${ALLOWED_WRITE.url}?select=*` },
      { method: 'POST', url: ALLOWED_WRITE.url.replace('today_header', 'other_rpc') },
      { method: 'PATCH', url: ALLOWED_WRITE.url },
      { method: 'POST', url: 'https://x.example.invalid/rest/v1/rpc/today_header' },
    ];
    expect(writeViolations(bad)).toEqual(bad);
  });
});
