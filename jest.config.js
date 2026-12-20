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
      transform: {
        '^.+\\.tsx?$': ['ts-jest', { tsconfig: '<rootDir>/tsconfig.tests.json' }],
      },
    },
  ],
};
