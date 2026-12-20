/** Root Jest config: one project per code area (plan step 1, C9). */
/** @type {import('jest').Config} */
module.exports = {
  reporters: [
    'default',
    ['jest-junit', { outputDirectory: 'reports/junit', outputName: 'jest.xml' }],
  ],
  projects: [
    {
      displayName: 'mobile',
      rootDir: '<rootDir>/apps/mobile',
      preset: 'jest-expo',
    },
    {
      displayName: 'shared',
      rootDir: '<rootDir>/packages/shared',
      preset: 'ts-jest',
      testEnvironment: 'node',
      transform: {
        '^.+\\.tsx?$': ['ts-jest', { tsconfig: '<rootDir>/tsconfig.json' }],
      },
    },
    {
      displayName: 'tests',
      rootDir: '<rootDir>',
      testEnvironment: 'node',
      testMatch: ['<rootDir>/tests/**/*.test.ts'],
      // 01b step 6: hosted tests run only via `npm run test:hosted`; pure helpers in tests/hosted/lib stay.
      testPathIgnorePatterns: ['/node_modules/', '/tests/hosted/(?!lib/)'],
      transform: {
        '^.+\\.tsx?$': ['ts-jest', { tsconfig: '<rootDir>/tsconfig.tests.json' }],
      },
    },
  ],
};
