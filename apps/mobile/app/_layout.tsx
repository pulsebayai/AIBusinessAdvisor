import * as Sentry from '@sentry/react-native';
import { Slot } from 'expo-router';

import { SessionProvider } from '../src/lib/session';
import { initSentry } from '../src/lib/sentry';
import { useSentryCanary } from '../src/lib/sentryCanary';
import { AuthGate } from '../src/navigation/AuthGate';

// Sentry is off unless a DSN and APP_ENV dev|staging|production were set at build time (AC-25).
initSentry();

/** Root: session + route guard around every route (ExpoRoot already adds SafeAreaProvider). */
function RootLayout() {
  useSentryCanary();
  return (
    <SessionProvider>
      <AuthGate>
        <Slot />
      </AuthGate>
    </SessionProvider>
  );
}

export default Sentry.wrap(RootLayout);
