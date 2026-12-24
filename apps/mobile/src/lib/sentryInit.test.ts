/**
 * Spec 01b A17 F2 (R4, A17-T3): `sentryInit.ts` is a side-effect module imported first by
 * `apps/mobile/index.ts`. On import it calls `initSentry()` exactly once with no arguments and
 * loads nothing that pulls in the Supabase client (a module-load throw such as `createClient` on
 * a bad URL must happen after Sentry's handlers exist). `./supabase` and `./session` are mocked
 * to throw if anything requires them.
 */
jest.mock('./sentry', () => ({ initSentry: jest.fn() }));
jest.mock('./supabase', () => {
  throw new Error('supabase must not load');
});
jest.mock('./session', () => {
  throw new Error('session must not load');
});

type SentryMock = { initSentry: jest.Mock };

describe('sentryInit (A17 R4)', () => {
  it('calls initSentry once with no arguments on import and never loads supabase/session', () => {
    let sentry: SentryMock | undefined;
    expect(() =>
      jest.isolateModules(() => {
        /* eslint-disable @typescript-eslint/no-require-imports */
        require('./sentryInit');
        sentry = require('./sentry') as SentryMock;
        /* eslint-enable @typescript-eslint/no-require-imports */
      }),
    ).not.toThrow();
    expect(sentry?.initSentry).toHaveBeenCalledTimes(1);
    expect(sentry?.initSentry).toHaveBeenCalledWith();
  });

  it('requiring it twice in one registry still calls initSentry once', () => {
    let sentry: SentryMock | undefined;
    jest.isolateModules(() => {
      /* eslint-disable @typescript-eslint/no-require-imports */
      require('./sentryInit');
      require('./sentryInit');
      sentry = require('./sentry') as SentryMock;
      /* eslint-enable @typescript-eslint/no-require-imports */
    });
    expect(sentry?.initSentry).toHaveBeenCalledTimes(1);
  });

  it('exports nothing (side effect only)', () => {
    let mod: Record<string, unknown> = {};
    jest.isolateModules(() => {
      // eslint-disable-next-line @typescript-eslint/no-require-imports
      mod = require('./sentryInit') as Record<string, unknown>;
    });
    expect(Object.keys(mod).filter((k) => k !== '__esModule')).toEqual([]);
  });
});
