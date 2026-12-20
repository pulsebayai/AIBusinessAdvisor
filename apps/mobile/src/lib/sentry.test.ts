/**
 * 01b AC-25: `initSentry(env)` (`./sentry`) calls `Sentry.init` exactly once (later calls are no-ops)
 * with: dsn = EXPO_PUBLIC_SENTRY_DSN; enabled = DSN non-empty AND EXPO_PUBLIC_APP_ENV ∈
 * {dev, staging, production}; environment = EXPO_PUBLIC_APP_ENV; sendDefaultPii false;
 * tracesSampleRate 0; replaysSessionSampleRate 0; replaysOnErrorSampleRate 0; attachScreenshot false;
 * attachViewHierarchy false; beforeSend = scrubEvent; beforeBreadcrumb = scrubBreadcrumb.
 * No DSN, or APP_ENV unset / `local` / anything else → `enabled: false` (sends nothing).
 * `@sentry/react-native` is mocked (virtual, so the test does not depend on the native module).
 * The env is passed in; the DSN is a synthetic, non-routable value.
 */
jest.mock('@sentry/react-native', () => ({ init: jest.fn(), wrap: jest.fn((c: unknown) => c) }), { virtual: true });

type InitOptions = Record<string, unknown>;
type Loaded = {
  initSentry: (env?: Record<string, string | undefined>) => void;
  init: jest.Mock;
  scrubEvent: unknown;
  scrubBreadcrumb: unknown;
};

const DSN = 'https://0123456789abcdef0123456789abcdef@o0.ingest.de.sentry.example.invalid/0';

/** Fresh module registry per test, so the "once" state and the mock start clean. */
function load(): Loaded {
  let loaded!: Loaded;
  jest.isolateModules(() => {
    /* eslint-disable @typescript-eslint/no-require-imports */
    const sentry = require('@sentry/react-native') as { init: jest.Mock };
    const mod = require('./sentry') as { initSentry: Loaded['initSentry'] };
    const scrub = require('./scrub') as { scrubEvent: unknown; scrubBreadcrumb: unknown };
    /* eslint-enable @typescript-eslint/no-require-imports */
    loaded = { initSentry: mod.initSentry, init: sentry.init, scrubEvent: scrub.scrubEvent, scrubBreadcrumb: scrub.scrubBreadcrumb };
  });
  return loaded;
}

describe('initSentry (AC-25)', () => {
  test.each(['dev', 'staging', 'production'])('APP_ENV=%s with a DSN → enabled with the exact options', (appEnv) => {
    const { initSentry, init, scrubEvent, scrubBreadcrumb } = load();
    initSentry({ EXPO_PUBLIC_SENTRY_DSN: DSN, EXPO_PUBLIC_APP_ENV: appEnv });
    expect(init).toHaveBeenCalledTimes(1);
    const opts = init.mock.calls[0][0] as InitOptions;
    expect(opts).toEqual(
      expect.objectContaining({
        dsn: DSN,
        enabled: true,
        environment: appEnv,
        sendDefaultPii: false,
        tracesSampleRate: 0,
        replaysSessionSampleRate: 0,
        replaysOnErrorSampleRate: 0,
        attachScreenshot: false,
        attachViewHierarchy: false,
      }),
    );
    expect(opts.beforeSend).toBe(scrubEvent);
    expect(opts.beforeBreadcrumb).toBe(scrubBreadcrumb);
  });

  test.each([
    ['no DSN, APP_ENV dev', { EXPO_PUBLIC_APP_ENV: 'dev' }],
    ['empty DSN, APP_ENV dev', { EXPO_PUBLIC_SENTRY_DSN: '', EXPO_PUBLIC_APP_ENV: 'dev' }],
    ['DSN, APP_ENV unset', { EXPO_PUBLIC_SENTRY_DSN: DSN }],
    ['DSN, APP_ENV local', { EXPO_PUBLIC_SENTRY_DSN: DSN, EXPO_PUBLIC_APP_ENV: 'local' }],
    ['DSN, APP_ENV test', { EXPO_PUBLIC_SENTRY_DSN: DSN, EXPO_PUBLIC_APP_ENV: 'test' }],
    ['DSN, APP_ENV prod (not "production")', { EXPO_PUBLIC_SENTRY_DSN: DSN, EXPO_PUBLIC_APP_ENV: 'prod' }],
    ['nothing set (Jest / PR CI)', {}],
  ])('%s → init once with enabled: false and no PII options relaxed', (_n, env) => {
    const { initSentry, init } = load();
    initSentry(env as Record<string, string>);
    expect(init).toHaveBeenCalledTimes(1);
    const opts = init.mock.calls[0][0] as InitOptions;
    expect(opts.enabled).toBe(false);
    expect(opts.sendDefaultPii).toBe(false);
  });

  test('a second call does not init again', () => {
    const { initSentry, init } = load();
    const env = { EXPO_PUBLIC_SENTRY_DSN: DSN, EXPO_PUBLIC_APP_ENV: 'dev' };
    initSentry(env);
    initSentry(env);
    expect(init).toHaveBeenCalledTimes(1);
  });
});
