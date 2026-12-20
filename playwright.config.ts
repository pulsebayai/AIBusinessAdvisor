import { defineConfig, devices } from '@playwright/test';

// Step 10 (plan): api, setup, web and smoke projects (01b: + local-selftest); the web build is exported with the
// local stack's EXPO_PUBLIC_* values and served as a static SPA. Export the env first:
//   set -a; eval "$(npx supabase status -o env)"; set +a
const baseURL = process.env.E2E_BASE_URL ?? 'http://127.0.0.1:8081';
const supabaseUrl =
  process.env.EXPO_PUBLIC_SUPABASE_URL ?? process.env.API_URL ?? 'http://127.0.0.1:54321';
const publishableKey =
  process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.PUBLISHABLE_KEY ?? '';

// Optional browser override for sandboxed sessions (set in the shell, never a path in this file).
const executablePath = process.env.PW_CHROMIUM_EXECUTABLE;

export default defineConfig({
  testDir: './e2e',
  outputDir: 'test-results',
  globalSetup: './e2e/global-setup.ts',
  retries: process.env.CI ? 1 : 0,
  // A7: on CI a test that passes only on retry fails the run; the retry stays for diagnosis.
  failOnFlakyTests: !!process.env.CI,
  fullyParallel: false,
  reporter: [
    ['list'],
    ['junit', { outputFile: 'reports/junit/e2e.xml' }],
    ['html', { outputFolder: 'reports/playwright-html', open: 'never' }],
  ],
  use: {
    baseURL,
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
      testIgnore: ['**/api/**', '**/smoke/**', '**/hosted/**', '**/*.setup.ts'],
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
    // 01b AC-22: the write guard's self-test; local only, never part of `smoke`.
    {
      name: 'local-selftest',
      testDir: './e2e/smoke',
      testMatch: /write-guard\.selftest\.spec\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
  ],
  webServer: {
    command: 'npm run build:web && npx serve -s apps/mobile/dist -l 8081',
    url: baseURL,
    reuseExistingServer: !process.env.CI,
    timeout: 180_000,
    env: {
      EXPO_PUBLIC_SUPABASE_URL: supabaseUrl,
      EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY: publishableKey,
    },
  },
});
