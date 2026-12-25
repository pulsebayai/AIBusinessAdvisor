import { randomBytes, randomInt } from 'node:crypto';

import { e2eTarget } from '../helpers/target';
import { expect, test } from '../helpers/test';

/**
 * 01b AC-27 web canary (@hosted-only: runs only with E2E_TARGET=dev against the dev web build,
 * built with EXPO_PUBLIC_APP_ENV=dev and the Sentry DSN).
 * Opens `/?sentry_canary=<16 hex nonce>&sentry_payload=<planted text>` where the planted text holds
 * a `.test` email, a 6-digit number and a JWT built at run time. Within 5 min the Sentry API must
 * return an event tagged `canary=<nonce>` with `environment=dev`, and the full event JSON must
 * hold none of the planted email, number, JWT or its payload segment.
 * A13 (Raja, 2026-12-21): the project events list is narrowed with `query=<nonce>` (matched as a
 * substring of the event message `sentry canary <nonce>: …`, not as tag syntax) and
 * `statsPeriod=1h`, then filtered by tag `canary=<nonce>` client-side, so correctness never depends
 * on the server honouring `query`.
 * Needs SENTRY_API_READ_TOKEN (event:read only), SENTRY_ORG, SENTRY_PROJECT, SENTRY_URL; missing →
 * the test fails (never skips) on dev. Nothing from the Sentry response is printed.
 * 01c AC-12: the canary runs on dev only; on any other E2E_TARGET (staging full runs) it is skipped with its
 * reason, before any Sentry variable is read.
 */
const b64url = (s: string) => Buffer.from(s).toString('base64url');

function plantedValues() {
  const nonce = randomBytes(8).toString('hex');
  const email = [`canary-${nonce.slice(0, 6)}`, ['nexa', 'test'].join('.')].join('@');
  const number = String(randomInt(100000, 1000000));
  const payloadSegment = b64url(JSON.stringify({ sub: `canary-${nonce}`, role: 'authenticated' }));
  const jwt = [b64url(JSON.stringify({ alg: 'HS256', typ: 'JWT' })), payloadSegment, b64url(`sig-${nonce}`)].join('.');
  return { nonce, email, number, jwt, payloadSegment };
}

function sentryEnv() {
  const names = ['SENTRY_API_READ_TOKEN', 'SENTRY_ORG', 'SENTRY_PROJECT', 'SENTRY_URL'] as const;
  const missing = names.filter((n) => !process.env[n]);
  if (missing.length) throw new Error(`sentry canary: missing ${missing.join(', ')}`);
  return {
    token: process.env.SENTRY_API_READ_TOKEN as string,
    org: process.env.SENTRY_ORG as string,
    project: process.env.SENTRY_PROJECT as string,
    base: (process.env.SENTRY_URL as string).replace(/\/$/, ''),
  };
}

type SentryTag = { key?: string; value?: string };
type SentryEvent = { eventID?: string; id?: string; tags?: SentryTag[]; environment?: string };

async function sentryGet(pathname: string): Promise<unknown> {
  const s = sentryEnv();
  const res = await fetch(`${s.base}${pathname}`, { headers: { Authorization: `Bearer ${s.token}` } });
  // Status only: the body may hold event data.
  if (!res.ok) throw new Error(`Sentry GET ${pathname.split('?')[0]} → ${res.status}`);
  return res.json();
}

const tagValue = (e: SentryEvent, key: string) => (e.tags ?? []).find((t) => t.key === key)?.value;

async function findCanaryEvent(nonce: string): Promise<Record<string, unknown> | null> {
  const s = sentryEnv();
  const base = `/api/0/projects/${encodeURIComponent(s.org)}/${encodeURIComponent(s.project)}/events/`;
  const list = (await sentryGet(`${base}?full=true&statsPeriod=1h&query=${encodeURIComponent(nonce)}`)) as SentryEvent[];
  // Filter client-side too: the list must not be trusted to honour the query.
  const hit = (Array.isArray(list) ? list : []).find((e) => tagValue(e, 'canary') === nonce);
  if (!hit) return null;
  const id = hit.eventID ?? hit.id;
  if (!id) return null;
  return (await sentryGet(`${base}${encodeURIComponent(id)}/`)) as Record<string, unknown>;
}

const notAsDigits = (n: string) => new RegExp(`(?<!\\d)${n}(?!\\d)`);

test.describe('Sentry web canary (AC-27)', { tag: '@hosted-only' }, () => {
  test('the dev build sends a scrubbed canary event to Sentry', async ({ page, secrets }) => {
    test.skip(e2eTarget() !== 'dev', 'Sentry canary runs on dev only (01c AC-12): other targets have no dev DSN');
    test.setTimeout(7 * 60_000);
    sentryEnv(); // fail fast, before opening the app
    const p = plantedValues();
    for (const v of [p.email, p.number, p.jwt, p.payloadSegment]) secrets.add(v);
    const payload = `canary for ${p.email} code ${p.number} token ${p.jwt}`;

    await page.goto(`/?sentry_canary=${p.nonce}&sentry_payload=${encodeURIComponent(payload)}`);
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();

    let event: Record<string, unknown> | null = null;
    await expect
      .poll(async () => (event = await findCanaryEvent(p.nonce)) !== null, {
        message: 'Sentry has the canary event (≤ 5 min)',
        timeout: 5 * 60_000,
        intervals: [10_000, 15_000, 20_000],
      })
      .toBe(true);

    const ev = event as unknown as SentryEvent & Record<string, unknown>;
    expect(tagValue(ev, 'canary')).toBe(p.nonce);
    const env = ev.environment ?? tagValue(ev, 'environment');
    expect(env).toBe('dev');
    const json = JSON.stringify(ev);
    // Booleans only: never print event text.
    expect(json.includes(p.email), 'planted email absent').toBe(false);
    expect(notAsDigits(p.number).test(json), 'planted 6-digit number absent').toBe(false);
    expect(json.includes(p.jwt), 'planted JWT absent').toBe(false);
    expect(json.includes(p.payloadSegment), 'planted JWT payload segment absent').toBe(false);
  });
});
