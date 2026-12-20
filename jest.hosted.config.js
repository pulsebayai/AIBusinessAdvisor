/**
 * 01b step 6: hosted-only Jest tests (AC-15–AC-18). Run only through `npm run test:hosted` in
 * regression.yml `hosted-checks` against dev; never part of `npm run test`.
 */
/** @type {import('jest').Config} */
module.exports = {
  testEnvironment: 'node',
  testMatch: ['<rootDir>/tests/hosted/**/*.hosted.ts'],
  transform: {
    '^.+\\.tsx?$': ['ts-jest', { tsconfig: '<rootDir>/tsconfig.tests.json' }],
  },
  reporters: [
    'default',
    ['jest-junit', { outputDirectory: 'reports/junit', outputName: 'hosted.xml' }],
  ],
};
