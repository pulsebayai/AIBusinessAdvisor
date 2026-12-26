/**
 * 01b AC-26: `scrubEvent` / `scrubBreadcrumb` (`./scrub`, pure, never throw; on an internal error they
 * return `null`, i.e. the event/breadcrumb is dropped).
 * Replaced with "[redacted]": email addresses; any `\b\d{6}\b`; JWT-shaped strings; `sb_publishable_…` /
 * `sb_secret_…`; values of keys matching
 * /(e-?mail|otp|code|token|access_token|refresh_token|apikey|authorization|password|cookie|session)/i
 * at any depth in `request`, `extra`, `contexts`, `tags`, `breadcrumbs[].data`. Query strings of every
 * URL (`request.url`, breadcrumb `data.url`, `data.to`/`data.from`) are removed, except the
 * `sentry_canary` nonce. `event.user` is deleted; `request.data` and `request.cookies` are dropped.
 * Messages, exception values and breadcrumb messages are scrubbed in place. The canary nonce and
 * non-PII text ("TypeError: x is undefined") survive.
 * Synthetic values only, built at run time (no email/JWT/key literals; 01a AC-25 rule).
 */
import { scrubBreadcrumb, scrubEvent } from './scrub';

type Ev = Parameters<typeof scrubEvent>[0];
type Bc = Parameters<typeof scrubBreadcrumb>[0];

const R = '[redacted]';
const email = (local: string) => [local, ['nexa', 'test'].join('.')].join('@');
/** JWT-shaped (header.payload.signature, each segment base64url); assembled at run time. */
const jwt = () => [`eyJ${'hbGciOiJIUzI1NiJ9'}`, `eyJ${'zdWIiOiJ1MSIsInJvbGUiOiJhdXRoZW50aWNhdGVkIn0'}`, 'c2lnbmF0dXJlLWZha2U'].join('.');
const sbKey = (kind: 'publishable' | 'secret') => ['sb', kind, `Tq${'k'.repeat(20)}9Z`].join('_');
const hex16 = () => Array.from({ length: 16 }, (_, i) => '0123456789abcdef'[(i * 7 + 3) % 16]).join('');
const code6 = () => String(100000 + 23456 * 3); // 170368, a 6-digit number

const deepClone = <T>(v: T): T => JSON.parse(JSON.stringify(v)) as T;
const asText = (v: unknown) => JSON.stringify(v);

describe('scrubEvent: patterns in messages and exception values (AC-26)', () => {
  test.each([
    ['email', () => email('owner')],
    ['6-digit number', code6],
    ['JWT', jwt],
    ['sb_publishable key', () => sbKey('publishable')],
    ['sb_secret key', () => sbKey('secret')],
  ])('%s is redacted in message and exception value', (_n, make) => {
    const secret = make();
    const ev = {
      message: `sign-in failed for ${secret} (retry)`,
      exception: { values: [{ type: 'Error', value: `boom ${secret} end` }] },
    } as unknown as Ev;
    const out = scrubEvent(deepClone(ev));
    expect(out).not.toBeNull();
    const text = asText(out);
    expect(text).not.toContain(secret);
    expect(out?.message).toBe(`sign-in failed for ${R} (retry)`);
    expect(out?.exception?.values?.[0]?.value).toBe(`boom ${R} end`);
  });

  test('a JWT payload segment does not survive on its own', () => {
    const token = jwt();
    const out = scrubEvent({ message: `t=${token}` } as unknown as Ev);
    expect(asText(out)).not.toContain(token.split('.')[1]);
  });

  test('non-PII text survives unchanged', () => {
    const out = scrubEvent({
      message: 'TypeError: x is undefined',
      exception: { values: [{ type: 'TypeError', value: 'x is undefined' }] },
    } as unknown as Ev);
    expect(out?.message).toBe('TypeError: x is undefined');
    expect(out?.exception?.values?.[0]?.value).toBe('x is undefined');
  });
});

describe('scrubEvent: sensitive keys at any depth (AC-26)', () => {
  const KEYS = [
    'email',
    'e-mail',
    'userEmail',
    'otp',
    'code',
    'token',
    'access_token',
    'refresh_token',
    'apikey',
    'Authorization',
    'password',
    'cookie',
    'session',
  ];

  test.each(KEYS)('key "%s" is redacted in request, extra, contexts, tags and breadcrumbs[].data', (key) => {
    const v = `plain-value-${key.length}-zz`;
    const ev = {
      request: { headers: { [key]: v }, env: { deep: { [key]: v } } },
      extra: { a: { b: { c: { [key]: v } } } },
      contexts: { app: { nested: [{ [key]: v }] } },
      tags: { [key]: v },
      breadcrumbs: [{ category: 'fetch', data: { level1: { [key]: v } } }],
    } as unknown as Ev;
    const out = scrubEvent(ev) as unknown as {
      request: { headers: Record<string, string>; env: { deep: Record<string, string> } };
      extra: { a: { b: { c: Record<string, string> } } };
      contexts: { app: { nested: Record<string, string>[] } };
      tags: Record<string, string>;
      breadcrumbs: { data: { level1: Record<string, string> } }[];
    };
    expect(out).not.toBeNull();
    expect(asText(out)).not.toContain(v);
    expect(out.request.headers[key]).toBe(R);
    expect(out.request.env.deep[key]).toBe(R);
    expect(out.extra.a.b.c[key]).toBe(R);
    expect(out.contexts.app.nested[0][key]).toBe(R);
    expect(out.tags[key]).toBe(R);
    expect(out.breadcrumbs[0].data.level1[key]).toBe(R);
  });

  test('non-sensitive keys keep their non-PII values', () => {
    const out = scrubEvent({ extra: { screen: 'Today', count: 3 }, tags: { route: 'today' } } as unknown as Ev) as unknown as {
      extra: Record<string, unknown>;
      tags: Record<string, string>;
    };
    expect(out.extra).toEqual({ screen: 'Today', count: 3 });
    expect(out.tags.route).toBe('today');
  });
});

describe('scrubEvent: user, request body and cookies (AC-26)', () => {
  test('event.user is deleted entirely; request.data and request.cookies are dropped', () => {
    const ev = {
      user: { id: 'u1', email: email('owner'), ip_address: '{{auto}}' },
      request: { url: 'https://app.example.invalid/today', data: { email: email('owner') }, cookies: { sb: 'x' } },
    } as unknown as Ev;
    const out = scrubEvent(ev) as unknown as Record<string, Record<string, unknown> | undefined>;
    expect(out).not.toBeNull();
    expect('user' in out).toBe(false);
    expect(out.request && 'data' in out.request).toBe(false);
    expect(out.request && 'cookies' in out.request).toBe(false);
    expect(asText(out)).not.toContain(email('owner'));
  });
});

describe('URL query strings (AC-26)', () => {
  test('request.url loses its query string', () => {
    const url = `https://app.example.invalid/sign-in?email=${encodeURIComponent(email('owner'))}&step=otp&n=1`;
    const out = scrubEvent({ request: { url } } as unknown as Ev);
    const u = out?.request?.url ?? '';
    expect(u.startsWith('https://app.example.invalid/sign-in')).toBe(true);
    expect(u).not.toContain('step=otp');
    expect(u).not.toContain('owner');
  });

  test('request.url keeps only the sentry_canary nonce', () => {
    const nonce = hex16();
    const payload = encodeURIComponent(`${email('canary')} ${code6()} ${jwt()}`);
    const url = `https://app.example.invalid/?sentry_canary=${nonce}&sentry_payload=${payload}&x=1`;
    const out = scrubEvent({ request: { url } } as unknown as Ev);
    const u = out?.request?.url ?? '';
    expect(u).toContain(`sentry_canary=${nonce}`);
    expect(u).not.toContain('sentry_payload');
    expect(u).not.toContain('x=1');
  });

  test('canary tag survives', () => {
    const nonce = hex16();
    const out = scrubEvent({ tags: { canary: nonce } } as unknown as Ev);
    expect(out?.tags?.canary).toBe(nonce);
  });

  test('breadcrumb data.url, data.to and data.from lose their query strings (inside an event)', () => {
    const q = `?email=${encodeURIComponent(email('owner'))}&k=v`;
    const out = scrubEvent({
      breadcrumbs: [
        { category: 'fetch', data: { url: `https://api.example.invalid/auth/v1/otp${q}`, method: 'POST' } },
        { category: 'navigation', data: { from: `/sign-in${q}`, to: `/otp${q}` } },
      ],
    } as unknown as Ev) as unknown as { breadcrumbs: { data: Record<string, string> }[] };
    expect(out.breadcrumbs[0].data.url.startsWith('https://api.example.invalid/auth/v1/otp')).toBe(true);
    expect(out.breadcrumbs[1].data.from.startsWith('/sign-in')).toBe(true);
    expect(out.breadcrumbs[1].data.to.startsWith('/otp')).toBe(true);
    const text = asText(out);
    expect(text).not.toContain('k=v');
    expect(text).not.toContain('owner');
    expect(out.breadcrumbs[0].data.method).toBe('POST');
  });
});

describe('scrubBreadcrumb (AC-26)', () => {
  test('message patterns, sensitive data keys and URL queries are scrubbed', () => {
    const token = jwt();
    const b = {
      category: 'console',
      message: `sent code ${code6()} to ${email('owner')} with ${token}`,
      data: { url: `https://api.example.invalid/x?token=${token}`, nested: { refresh_token: 'rt-plain', note: 'ok' } },
    } as unknown as Bc;
    const out = scrubBreadcrumb(b) as unknown as { message: string; data: { url: string; nested: Record<string, string> } };
    expect(out).not.toBeNull();
    expect(out.message).toBe(`sent code ${R} to ${R} with ${R}`);
    expect(out.data.url.startsWith('https://api.example.invalid/x')).toBe(true);
    expect(out.data.nested.refresh_token).toBe(R);
    expect(out.data.nested.note).toBe('ok');
    expect(asText(out)).not.toContain(token);
  });

  test('navigation to/from keep the path only', () => {
    const out = scrubBreadcrumb({
      category: 'navigation',
      data: { from: '/?from=smoke&e=1', to: '/today?x=2' },
    } as unknown as Bc) as unknown as { data: Record<string, string> };
    expect(out.data.from.startsWith('/')).toBe(true);
    expect(out.data.to.startsWith('/today')).toBe(true);
    expect(asText(out)).not.toMatch(/e=1|x=2|from=smoke/);
  });

  test('non-PII breadcrumb text survives', () => {
    const out = scrubBreadcrumb({ category: 'ui', message: 'TypeError: x is undefined' } as unknown as Bc);
    expect(out?.message).toBe('TypeError: x is undefined');
  });
});

/**
 * 06b AC-18, reviewer I1 (settled change 1): click and touch trails quote the text of what was tapped (a card's
 * customer name, an amount), so `scrubBreadcrumb` drops every breadcrumb whose category starts with `ui.` or is
 * exactly `touch`; Sentry then never stores them, so no error report carries them. Other categories are kept.
 * (Tester's reading: `ui.*` = the prefix `ui.`; a bare `ui` category is kept, as pinned by the test above.)
 */
describe('scrubBreadcrumb: click and touch trails are dropped (06b AC-18)', () => {
  const tapped = 'Largest: Sharma Traders (test) ₹18.2L';
  test.each([
    ['ui.click', { message: `div > button "${tapped}"` }],
    ['ui.input', { message: 'input[name="search"]' }],
    ['ui.keypress', { message: 'body' }],
    ['touch', { message: 'Touch event within element: Pressable', data: { path: [{ name: 'Pressable', label: tapped }] } }],
    ['touch', {}],
  ])('%s → null', (category, rest) => {
    expect(scrubBreadcrumb({ category, ...rest } as unknown as Bc)).toBeNull();
  });

  test.each(['console', 'fetch', 'xhr', 'navigation', 'sentry.event', 'ui'])('%s is kept', (category) => {
    const out = scrubBreadcrumb({ category, message: 'TypeError: x is undefined' } as unknown as Bc);
    expect(out).not.toBeNull();
    expect(out?.message).toBe('TypeError: x is undefined');
  });

  test('a breadcrumb with no category is kept', () => {
    expect(scrubBreadcrumb({ message: 'TypeError: x is undefined' } as unknown as Bc)?.message).toBe('TypeError: x is undefined');
  });
});

describe('internal error → null, never throws (AC-26)', () => {
  const throwing = (field: string) => {
    const o: Record<string, unknown> = {};
    Object.defineProperty(o, field, {
      enumerable: true,
      get() {
        throw new Error('synthetic getter failure');
      },
    });
    return o;
  };

  test('scrubEvent returns null when reading the event throws', () => {
    let out: unknown = 'unset';
    expect(() => {
      out = scrubEvent(throwing('message') as unknown as Ev);
    }).not.toThrow();
    expect(out).toBeNull();
  });

  test('scrubBreadcrumb returns null when reading the breadcrumb throws', () => {
    let out: unknown = 'unset';
    expect(() => {
      out = scrubBreadcrumb(throwing('message') as unknown as Bc);
    }).not.toThrow();
    expect(out).toBeNull();
  });
});

/**
 * AC-26 amendment A4: the patterns (email, `\b\d{6}\b`, JWT, `sb_publishable_…`/`sb_secret_…`) apply to
 * every string value at any depth (objects and arrays) under `request`, `extra`, `contexts`, `tags` and
 * `breadcrumbs[].data`, whatever the key. Only the matched substring is replaced; keys are never
 * rewritten; numbers and booleans under non-sensitive keys are kept.
 */
describe('scrubEvent: free text under any key (AC-26, A4)', () => {
  type Loose = Record<string, any>;

  test('extra.note: email replaced, surrounding text kept', () => {
    const e = email('owner');
    const out = scrubEvent({ extra: { note: `failed for ${e} today` } } as unknown as Ev) as unknown as Loose;
    expect(out).not.toBeNull();
    expect(out.extra.note).toBe(`failed for ${R} today`);
  });

  test('tags.t holding a JWT is redacted', () => {
    const token = jwt();
    const out = scrubEvent({ tags: { t: token } } as unknown as Ev) as unknown as Loose;
    expect(out.tags.t).toBe(R);
    expect(asText(out)).not.toContain(token.split('.')[1]);
  });

  test('nested contexts.app.detail with a 6-digit number is redacted', () => {
    const c = code6();
    const out = scrubEvent({ contexts: { app: { detail: `entered ${c} twice` } } } as unknown as Ev) as unknown as Loose;
    expect(out.contexts.app.detail).toBe(`entered ${R} twice`);
  });

  test('breadcrumbs[0].data.note with an sb_secret key is redacted', () => {
    const k = sbKey('secret');
    const out = scrubEvent({
      breadcrumbs: [{ category: 'console', data: { note: `key=${k};` } }],
    } as unknown as Ev) as unknown as Loose;
    expect(out.breadcrumbs[0].data.note).toBe(`key=${R};`);
  });

  test('sb_publishable key under request free text is redacted', () => {
    const k = sbKey('publishable');
    const out = scrubEvent({
      request: { url: 'https://app.example.invalid/today', env: { hint: `using ${k}` } },
    } as unknown as Ev) as unknown as Loose;
    expect(out.request.env.hint).toBe(`using ${R}`);
  });

  test('array element string under extra.list[1] with an email is redacted; neighbours kept', () => {
    const e = email('acct');
    const out = scrubEvent({ extra: { list: ['first', `to ${e}`, 'third'] } } as unknown as Ev) as unknown as Loose;
    expect(out.extra.list).toEqual(['first', `to ${R}`, 'third']);
  });

  test('scrubBreadcrumb also scrubs free text in data at depth', () => {
    const e = email('owner');
    const out = scrubBreadcrumb({
      category: 'console',
      data: { level1: { items: [{ text: `hi ${e}` }] } },
    } as unknown as Bc) as unknown as Loose;
    expect(out.data.level1.items[0].text).toBe(`hi ${R}`);
  });

  test('numbers, booleans and non-PII strings under non-sensitive keys are kept; keys untouched', () => {
    const out = scrubEvent({
      extra: { count: 123456, ok: true, label: 'screen=today' },
      tags: { route: 'today' },
    } as unknown as Ev) as unknown as Loose;
    expect(out.extra).toEqual({ count: 123456, ok: true, label: 'screen=today' });
    expect(out.tags).toEqual({ route: 'today' });
  });
});

/**
 * AC-26 amendment A6: event-level text, stack-frame vars and request.query_string.
 * 1. `message` (string), `logentry.message`, `logentry.formatted`, `exception.values[].value` are
 *    pattern-scrubbed in place; an object `message` gets the logentry treatment; a `logentry`/`message`
 *    of any other type (number, array, …) is deleted.
 * 2. `logentry.params` are deep-scrubbed; an integer param of exactly 6 digits becomes "[redacted]";
 *    other numbers, booleans and null are kept; a non-array `params` is deleted.
 * 3. `vars` is deleted from every frame in exception and thread stacktraces; other frame fields kept.
 * 4. `request.query_string` is deleted in any form; `request.url` keeps only the canary nonce.
 * Every value built at run time.
 */
describe('scrub: 01b A6', () => {
  type Loose = Record<string, any>;
  const run = (ev: unknown): Loose => {
    const out = scrubEvent(ev as Ev) as unknown as Loose;
    // (k) the event survives in every case (a)–(j)
    expect(out).not.toBeNull();
    return out;
  };

  test('(a) message string: only the email is replaced', () => {
    const e = email('owner');
    const out = run({ message: `sign-in failed for ${e} at step 2` });
    expect(out.message).toBe(`sign-in failed for ${R} at step 2`);
  });

  test('(b) logentry message scrubbed; params deep-scrubbed, 6-digit integer redacted, others kept', () => {
    const e = email('owner');
    const token = jwt();
    const out = run({
      logentry: {
        message: `sign-in failed for ${e}`,
        params: [e, 123456, 42, true, null, { token: 'x', note: token }],
      },
    });
    expect(out.logentry.message).toBe(`sign-in failed for ${R}`);
    expect(out.logentry.params).toEqual([R, R, 42, true, null, { token: R, note: R }]);
    expect(asText(out)).not.toContain(e);
    expect(asText(out)).not.toContain(token.split('.')[1]);
  });

  test('(c) logentry.formatted with a 6-digit code is scrubbed', () => {
    const c = code6();
    const out = run({ logentry: { message: 'code %s rejected', formatted: `code ${c} rejected` } });
    expect(out.logentry.formatted).toBe(`code ${R} rejected`);
    expect(out.logentry.message).toBe('code %s rejected');
  });

  test('(d) logentry with a non-array params: params deleted, message kept', () => {
    const out = run({ logentry: { message: 'plain text', params: 'not-an-array' } });
    expect(out.logentry).toBeDefined();
    expect('params' in out.logentry).toBe(false);
    expect(out.logentry.message).toBe('plain text');
  });

  test('(e) logentry of type number and message of type array are deleted', () => {
    const out = run({ logentry: 7, message: ['x'], tags: { route: 'today' } });
    expect('logentry' in out).toBe(false);
    expect('message' in out).toBe(false);
    expect(out.tags).toEqual({ route: 'today' });
  });

  test('(f) object message is treated like logentry', () => {
    const e = email('acct');
    const out = run({ message: { message: `failed for ${e}`, params: [e, 654321, 7] } });
    expect(out.message).toEqual({ message: `failed for ${R}`, params: [R, R, 7] });
    expect(asText(out)).not.toContain(e);
  });

  test('(g) exception value with an sb_secret key: key redacted, "TypeError: " prefix kept', () => {
    const k = sbKey('secret');
    const out = run({ exception: { values: [{ type: 'TypeError', value: `TypeError: bad ${k}` }] } });
    expect(out.exception.values[0].value).toBe(`TypeError: bad ${R}`);
  });

  test('(h) exception stack frame vars deleted; other frame fields kept; frame without vars unchanged', () => {
    const e = email('owner');
    const out = run({
      exception: {
        values: [
          {
            type: 'Error',
            value: 'x',
            stacktrace: { frames: [{ function: 'f', lineno: 3, vars: { email: e, n: 1 } }, { function: 'g' }] },
          },
        ],
      },
    });
    const frames = out.exception.values[0].stacktrace.frames;
    expect(frames[0]).toEqual({ function: 'f', lineno: 3 });
    expect('vars' in frames[0]).toBe(false);
    expect(frames[1]).toEqual({ function: 'g' });
  });

  test('(i) thread stack frame vars deleted', () => {
    const e = email('owner');
    const out = run({
      threads: {
        values: [{ id: 1, stacktrace: { frames: [{ function: 'h', colno: 9, vars: { note: `to ${e}`, n: 2 } }] } }],
      },
    });
    const frame = out.threads.values[0].stacktrace.frames[0];
    expect(frame).toEqual({ function: 'h', colno: 9 });
    expect(asText(out)).not.toContain(e);
  });

  test.each([
    ['string', () => `code=${code6()}&q=a`],
    ['object', () => ({ code: code6(), q: 'a' })],
    ['array', () => [['code', code6()]]],
    ['number', () => 42],
  ])('(j) request.query_string as %s is deleted; request.url keeps only the canary nonce', (_n, make) => {
    const nonce = hex16();
    const out = run({
      request: { url: `https://app.example.invalid/today?sentry_canary=${nonce}&x=1`, query_string: make() },
    });
    expect('query_string' in out.request).toBe(false);
    expect(out.request.url).toBe(`https://app.example.invalid/today?sentry_canary=${nonce}`);
  });

  test('(k) a getter on logentry that throws → null, never throws', () => {
    const ev: Record<string, unknown> = {};
    Object.defineProperty(ev, 'logentry', {
      enumerable: true,
      get() {
        throw new Error('synthetic getter failure');
      },
    });
    let out: unknown = 'unset';
    expect(() => {
      out = scrubEvent(ev as unknown as Ev);
    }).not.toThrow();
    expect(out).toBeNull();
  });
});
