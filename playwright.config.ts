// Type-only import from @playwright/test plus `devices` from playwright-core: the config never loads
// @playwright/test at run time, so governance tests can load it more than once in one process
// (@playwright/test throws on a second require).
import type { PlaywrightTestConfig, Project } from '@playwright/test';
import { devices } from 'playwright-core';

import { isHostedTarget } from './e2e/helpers/target';

// Step 10 (plan): api, setup, web and smoke projects (01b: + local-selftest); the web build is exported with the
// local stack's EXPO_PUBLIC_* values and served as a static SPA. Export the env first:
//   set -a; eval "$(npx supabase status -o env)"; set +a
const baseURL = process.env.E2E_BASE_URL ?? 'http://127.0.0.1:8081';
const supabaseUrl =
  process.env.EXPO_PUBLIC_SUPABASE_URL ?? process.env.API_URL ?? 'http://127.0.0.1:54321';
const publishableKey =
  process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.PUBLISHABLE_KEY ?? '';

// 01b AC-20: E2E_TARGET ≠ local (dev/staging/prod) = hosted mode: no traces or videos (they could hold
// codes or tokens), `@local-only` tests (Mailpit, real sends) excluded, `e2e/hosted/**` included.
// Local: `@hosted-only` tests excluded. An unknown E2E_TARGET throws (fail closed).
const hosted = isHostedTarget();

// Optional browser override for sandboxed sessions (set in the shell, never a path in this file).
const executablePath = process.env.PW_CHROMIUM_EXECUTABLE;

const localSelftest: Project = {
  name: 'local-selftest',
  testDir: './e2e/smoke',
  testMatch: /write-guard\.selftest\.spec\.ts/,
  use: { ...devices['Desktop Chrome'] },
};

const config: PlaywrightTestConfig = {
  testDir: './e2e',
  outputDir: 'test-results',
  globalSetup: './e2e/global-setup.ts',
  retries: process.env.CI ? 1 : 0,
  // A7: on CI a test that passes only on retry fails the run; the retry stays for diagnosis.
  failOnFlakyTests: !!process.env.CI,
  fullyParallel: false,
  grepInvert: hosted ? /@local-only/ : /@hosted-only/,
  reporter: [
    ['list'],
    ['junit', { outputFile: 'reports/junit/e2e.xml' }],
    ['html', { outputFolder: 'reports/playwright-html', open: 'never' }],
  ],
  use: {
    baseURL,
    ...(hosted ? { trace: 'off' as const, video: 'off' as const } : {}),
    ...(executablePath ? { launchOptions: { executablePath } } : {}),
  },
  projects: [
    {
      name: 'api',
      testDir: './e2e/api',
      use: { baseURL: supabaseUrl },
    },
    {
      name: 'setup',
      testMatch: /auth\.setup\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
    {
      name: 'web',
      testDir: './e2e',
      testIgnore: hosted
        ? ['**/api/**', '**/smoke/**', '**/*.setup.ts']
        : ['**/api/**', '**/smoke/**', '**/hosted/**', '**/*.setup.ts'],
      dependencies: ['setup'],
      use: { ...devices['Desktop Chrome'] },
    },
    // 01b AC-21: read-only smoke suite for any target; no `setup` dependency (no admin key,
    // no Mailpit). Every spec runs under the AC-22 write guard.
    {
      name: 'smoke',
      testDir: './e2e',
      testMatch: [/smoke\/.*\.spec\.ts/, /api\/exposure\.spec\.ts/],
      testIgnore: /selftest/,
      use: { ...devices['Desktop Chrome'] },
    },
    // 01b AC-22: the write guard's self-test; local only (it sends writes), never part of `smoke`.
    ...(hosted ? [] : [localSelftest]),
  ],
  webServer: {
    command: 'npm run build:web && npx serve -s apps/mobile/dist -l 8081',
    url: baseURL,
    reuseExistingServer: !process.env.CI,
    timeout: 180_000,
    env: {
      EXPO_PUBLIC_SUPABASE_URL: supabaseUrl,
      EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY: publishableKey,
      // 04b: without a contact address nobody can agree (spec A1-5).
      EXPO_PUBLIC_SUPPORT_CONTACT: 'support@nexa.test',
      // 01b: Sentry only when the run provides it (hosted e2e on dev); unset locally and in PR CI.
      ...(process.env.EXPO_PUBLIC_APP_ENV ? { EXPO_PUBLIC_APP_ENV: process.env.EXPO_PUBLIC_APP_ENV } : {}),
      ...(process.env.EXPO_PUBLIC_SENTRY_DSN ? { EXPO_PUBLIC_SENTRY_DSN: process.env.EXPO_PUBLIC_SENTRY_DSN } : {}),
    },
  },
};

export default config;
