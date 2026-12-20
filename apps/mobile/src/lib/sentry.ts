/**
 * Sentry init (01b AC-25). Enabled only with a DSN and EXPO_PUBLIC_APP_ENV ∈ {dev, staging,
 * production}; local dev, PR CI and Jest send nothing. No PII, no tracing, no replay, no
 * screenshots; every event and breadcrumb passes the scrubber.
 */
import * as Sentry from '@sentry/react-native';

import { scrubBreadcrumb, scrubEvent } from './scrub';

type SentryEnv = { EXPO_PUBLIC_SENTRY_DSN?: string; EXPO_PUBLIC_APP_ENV?: string };

const ENABLED_ENVS = new Set(['dev', 'staging', 'production']);
let initialised = false;

/**
 * Expo inlines only literal `process.env.EXPO_PUBLIC_*` member reads at bundle time, so the default
 * is built from literal reads (a whole `process.env` object is empty in a release bundle).
 */
function bundleEnv(): SentryEnv {
  return {
    EXPO_PUBLIC_SENTRY_DSN: process.env.EXPO_PUBLIC_SENTRY_DSN,
    EXPO_PUBLIC_APP_ENV: process.env.EXPO_PUBLIC_APP_ENV,
  };
}

export function initSentry(env: SentryEnv = bundleEnv()): void {
  if (initialised) return;
  initialised = true;
  const dsn = (env.EXPO_PUBLIC_SENTRY_DSN ?? '').trim();
  const appEnv = env.EXPO_PUBLIC_APP_ENV;
  Sentry.init({
    dsn: dsn || undefined,
    enabled: dsn !== '' && appEnv !== undefined && ENABLED_ENVS.has(appEnv),
    environment: appEnv,
    sendDefaultPii: false,
    tracesSampleRate: 0,
    replaysSessionSampleRate: 0,
    replaysOnErrorSampleRate: 0,
    attachScreenshot: false,
    attachViewHierarchy: false,
    beforeSend: scrubEvent,
    beforeBreadcrumb: scrubBreadcrumb,
  });
}
