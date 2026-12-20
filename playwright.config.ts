import { defineConfig } from '@playwright/test';

// Skeleton (plan step 1, approved fix 2): `api` project only. Step 10 adds the
// web projects, the setup project and `webServer`.
export default defineConfig({
  testDir: './e2e',
  outputDir: 'test-results',
  reporter: [
    ['list'],
    ['junit', { outputFile: 'reports/junit/e2e.xml' }],
    ['html', { outputFolder: 'reports/playwright-html', open: 'never' }],
  ],
  projects: [
    {
      name: 'api',
      testDir: './e2e/api',
      use: {
        baseURL: process.env.EXPO_PUBLIC_SUPABASE_URL ?? 'http://127.0.0.1:54321',
      },
    },
  ],
});
