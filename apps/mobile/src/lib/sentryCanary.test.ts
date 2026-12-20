/**
 * 01b AC-27 (unit): the dev-only Sentry canary (`./sentryCanary`).
 * Test contract (tester, plan step 4): besides the hook `useSentryCanary(): void` (wired in
 * `app/_layout.tsx`; it reads the URL's search params and calls the function below), the module
 * exports the pure decision + send
 *   `sendSentryCanary(params: { sentry_canary?: string | string[]; sentry_payload?: string | string[] },
 *                     appEnv: string | undefined): boolean`
 * It acts only when `appEnv === 'dev'` and `sentry_canary` is a single string matching
 * `^[a-f0-9]{16}$`: then it sends exactly one Sentry event (`captureMessage` or `captureException`)
 * whose text holds the payload (so the scrubber must remove it) with capture context
 * `tags: { canary: <nonce> }`, and returns true. Otherwise it sends nothing and returns false.
 * The hook's wiring is proven end-to-end by `e2e/hosted/sentry-canary.spec.ts` (AC-27, Phase 2).
 */
import * as Sentry from '@sentry/react-native';

import { sendSentryCanary, useSentryCanary } from './sentryCanary';

jest.mock(
  '@sentry/react-native',
  () => ({ captureMessage: jest.fn(), captureException: jest.fn(), init: jest.fn(), wrap: jest.fn((c: unknown) => c) }),
  { virtual: true },
);

const captureMessage = Sentry.captureMessage as unknown as jest.Mock;
const captureException = Sentry.captureException as unknown as jest.Mock;

const NONCE = '0f1e2d3c4b5a6978';
const PAYLOAD = 'planted canary text 42';

beforeEach(() => {
  captureMessage.mockClear();
  captureException.mockClear();
});

/** All capture calls as { text, tags }. */
function captures() {
  const msg = captureMessage.mock.calls.map((c) => ({ text: String(c[0]), ctx: c[1] as { tags?: Record<string, string> } }));
  const exc = captureException.mock.calls.map((c) => ({
    text: c[0] instanceof Error ? c[0].message : String(c[0]),
    ctx: c[1] as { tags?: Record<string, string> },
  }));
  return [...msg, ...exc];
}

describe('sendSentryCanary (AC-27 unit)', () => {
  test('dev + 16-hex nonce → one event tagged canary=<nonce> carrying the payload; returns true', () => {
    expect(sendSentryCanary({ sentry_canary: NONCE, sentry_payload: PAYLOAD }, 'dev')).toBe(true);
    const c = captures();
    expect(c).toHaveLength(1);
    expect(c[0].ctx?.tags?.canary).toBe(NONCE);
    expect(c[0].text).toContain(PAYLOAD);
  });

  test.each([['staging'], ['production'], ['local'], [undefined], ['DEV']])(
    'APP_ENV %p → nothing sent, returns false',
    (appEnv) => {
      expect(sendSentryCanary({ sentry_canary: NONCE, sentry_payload: PAYLOAD }, appEnv)).toBe(false);
      expect(captures()).toEqual([]);
    },
  );

  test.each([
    ['15 hex', NONCE.slice(1)],
    ['17 hex', `${NONCE}a`],
    ['uppercase hex', NONCE.toUpperCase()],
    ['non-hex', 'zzzzzzzzzzzzzzzz'],
    ['empty', ''],
    ['with a suffix', `${NONCE}&x=1`],
  ])('nonce %s → nothing sent, returns false', (_n, nonce) => {
    expect(sendSentryCanary({ sentry_canary: nonce, sentry_payload: PAYLOAD }, 'dev')).toBe(false);
    expect(captures()).toEqual([]);
  });

  test('no nonce → nothing sent', () => {
    expect(sendSentryCanary({ sentry_payload: PAYLOAD }, 'dev')).toBe(false);
    expect(captures()).toEqual([]);
  });

  test('repeated nonce param (array) → nothing sent', () => {
    expect(sendSentryCanary({ sentry_canary: [NONCE, NONCE], sentry_payload: PAYLOAD }, 'dev')).toBe(false);
    expect(captures()).toEqual([]);
  });
});

describe('useSentryCanary export (AC-27)', () => {
  test('is a function (hook wired in app/_layout.tsx)', () => {
    expect(typeof useSentryCanary).toBe('function');
  });
});
