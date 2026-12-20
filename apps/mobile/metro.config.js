// Metro config with Sentry (01b step 4): debug ids for source maps. Uploads happen only in
// deploy-dev.yml (`sentry-expo-upload-sourcemaps`), never during `expo export`.
const { getSentryExpoConfig } = require('@sentry/react-native/metro');

module.exports = getSentryExpoConfig(__dirname);
