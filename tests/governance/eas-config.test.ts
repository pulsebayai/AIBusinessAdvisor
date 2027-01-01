/**
 * 01b AC-7: EAS config and app.json for the dev build (step 8).
 * - `apps/mobile/eas.json`: build profile `dev` (`distribution: internal`, `channel: dev`,
 *   `environment: development`, `android.buildType: apk`); 01c AC-18 adds `staging` and `production`, Android only.
 * - `apps/mobile/app.json`: `runtimeVersion.policy = "fingerprint"`; `extra.eas.projectId` (UUID, created
 *   by Raja on expo.dev; public); `updates.url = https://u.expo.dev/<projectId>`;
 *   `android.package = "ai.business.advisor"` (D4); plugins include `expo-router` and
 *   `@sentry/react-native/expo` (no literal Sentry org/project/url: they come from env).
 * - `expo-updates` and `@sentry/react-native` are exact pins inside SDK 58's ranges from
 *   `expo/bundledNativeModules.json` (`~58.0.24`, `~8.28.1`).
 * - `.gitignore` keeps prebuild output out: `apps/mobile/android/`, `apps/mobile/ios/`.
 * Each file is checked with existsSync before it is parsed.
 */
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const mobile = path.join(repoRoot, 'apps', 'mobile');

function readJson<T>(file: string): T {
  expect(existsSync(file)).toBe(true);
  return JSON.parse(readFileSync(file, 'utf8')) as T;
}

type EasJson = { build?: Record<string, Record<string, unknown>> } & Record<string, unknown>;
type AppJson = {
  expo?: {
    runtimeVersion?: { policy?: string } | string;
    updates?: { url?: string };
    extra?: { eas?: { projectId?: string } };
    android?: { package?: string };
    plugins?: (string | [string, Record<string, unknown>?])[];
  };
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

/** `~x.y.z` → same major.minor, patch ≥ z. */
function satisfiesTilde(version: string, range: string): boolean {
  const v = /^(\d+)\.(\d+)\.(\d+)$/.exec(version);
  const r = /^~(\d+)\.(\d+)\.(\d+)$/.exec(range);
  if (!v || !r) return false;
  return v[1] === r[1] && v[2] === r[2] && Number(v[3]) >= Number(r[3]);
}

describe('apps/mobile/eas.json (AC-7)', () => {
  const eas = () => readJson<EasJson>(path.join(mobile, 'eas.json'));

  test('exactly the profiles dev, staging and production (01c AC-18)', () => {
    expect(Object.keys(eas().build ?? {})).toEqual(['dev', 'staging', 'production']);
  });

  test('dev: internal distribution, channel dev, environment development, Android APK', () => {
    const dev = eas().build?.dev ?? {};
    expect(dev.distribution).toBe('internal');
    expect(dev.channel).toBe('dev');
    expect(dev.environment).toBe('development');
    expect((dev.android as { buildType?: string } | undefined)?.buildType).toBe('apk');
    expect(dev.extends).toBeUndefined();
  });

  test('01c AC-18: staging is an installable APK on its own channel; production is a Play bundle on its own channel', () => {
    const env = { SENTRY_DISABLE_AUTO_UPLOAD: 'true' };
    expect(eas().build?.staging).toEqual({ distribution: 'internal', channel: 'staging', environment: 'preview', env, android: { buildType: 'apk' } });
    expect(eas().build?.production).toEqual({
      distribution: 'store',
      channel: 'production',
      environment: 'production',
      autoIncrement: true,
      env,
      android: { buildType: 'app-bundle' },
    });
  });

  test('01c: Android only, nothing is submitted to a store from here, no value of a hosted project in the file', () => {
    const text = JSON.stringify(eas());
    expect(text).not.toMatch(/"(ios|submit|preview)"\s*:/);
    expect(text).not.toMatch(/supabase|EXPO_PUBLIC_/);
  });
});

describe('apps/mobile/app.json (AC-7)', () => {
  const app = () => readJson<AppJson>(path.join(mobile, 'app.json')).expo ?? {};

  test('runtimeVersion policy is fingerprint', () => {
    const rv = app().runtimeVersion;
    expect(typeof rv === 'object' ? rv?.policy : rv).toBe('fingerprint');
  });

  test('extra.eas.projectId is a UUID and updates.url is https://u.expo.dev/<projectId>', () => {
    const id = app().extra?.eas?.projectId ?? '';
    expect(id).toMatch(UUID);
    expect(app().updates?.url).toBe(`https://u.expo.dev/${id}`);
  });

  test('android.package is ai.business.advisor (D4)', () => {
    expect(app().android?.package).toBe('ai.business.advisor');
  });

  test('plugins include expo-router and @sentry/react-native/expo; no literal Sentry org/project/url', () => {
    const plugins = app().plugins ?? [];
    const names = plugins.map((p) => (Array.isArray(p) ? p[0] : p));
    expect(names).toEqual(expect.arrayContaining(['expo-router', '@sentry/react-native/expo']));
    const sentry = plugins.find((p) => (Array.isArray(p) ? p[0] : p) === '@sentry/react-native/expo');
    const opts = Array.isArray(sentry) ? (sentry[1] ?? {}) : {};
    expect(Object.keys(opts).filter((k) => ['organization', 'project', 'url', 'authToken'].includes(k))).toEqual([]);
  });
});

describe('SDK 58 native module pins (AC-7)', () => {
  const bundled = () =>
    readJson<Record<string, string>>(path.join(repoRoot, 'node_modules', 'expo', 'bundledNativeModules.json'));
  const deps = () =>
    readJson<{ dependencies?: Record<string, string> }>(path.join(mobile, 'package.json')).dependencies ?? {};

  test.each(['expo-updates', '@sentry/react-native'])('%s is an exact pin inside the SDK 58 range', (name) => {
    const range = bundled()[name];
    expect(range).toMatch(/^~\d+\.\d+\.\d+$/);
    const pin = deps()[name];
    expect(pin).toMatch(/^\d+\.\d+\.\d+$/);
    expect({ name, pin, range, ok: satisfiesTilde(pin, range) }).toEqual({ name, pin, range, ok: true });
  });

  test('the SDK 58 ranges are the ones the spec names', () => {
    expect(bundled()['expo-updates']).toBe('~58.0.24');
    expect(bundled()['@sentry/react-native']).toBe('~8.28.1');
  });
});

describe('.gitignore keeps prebuild output out (step 8)', () => {
  test('apps/mobile/android/ and apps/mobile/ios/ are ignored', () => {
    const lines = readFileSync(path.join(repoRoot, '.gitignore'), 'utf8').split('\n').map((l) => l.trim());
    expect(lines).toEqual(expect.arrayContaining(['apps/mobile/android/', 'apps/mobile/ios/']));
  });
});

/**
 * 01b A15 (step 15a): the EAS dev build must not upload source maps. `@sentry/react-native`'s
 * `sentry.gradle.kts` skips the `SentryUpload` task when the build env has
 * `SENTRY_DISABLE_AUTO_UPLOAD == "true"` (exact string). No Sentry token lives in EAS config (option a).
 */
describe('apps/mobile/eas.json: no Sentry upload in EAS (A15)', () => {
  const eas = () => readJson<EasJson>(path.join(mobile, 'eas.json'));

  test('build.dev.env.SENTRY_DISABLE_AUTO_UPLOAD is exactly the string "true"', () => {
    const env = eas().build?.dev?.env as Record<string, unknown> | undefined;
    expect(env?.SENTRY_DISABLE_AUTO_UPLOAD).toBe('true');
  });

  test('no Sentry-token or secret-like key, and no sntr*_ token value, anywhere in eas.json', () => {
    const badKey = /SENTRY_(AUTH_)?TOKEN|AUTH_TOKEN|SECRET|PASSWORD|_KEY$/i;
    const badValue = /^sntr[ysu]_/;
    const keys: string[] = [];
    const tokenLike: string[] = [];
    const walk = (node: unknown, at: string): void => {
      if (Array.isArray(node)) {
        node.forEach((v, i) => walk(v, `${at}[${i}]`));
      } else if (node !== null && typeof node === 'object') {
        for (const [k, v] of Object.entries(node as Record<string, unknown>)) {
          if (badKey.test(k)) keys.push(`${at}.${k}`);
          walk(v, `${at}.${k}`);
        }
      } else if (typeof node === 'string' && badValue.test(node)) {
        // Report the path only, never the value.
        tokenLike.push(at);
      }
    };
    walk(eas(), '$');
    expect({ keys, tokenLike }).toEqual({ keys: [], tokenLike: [] });
  });
});
