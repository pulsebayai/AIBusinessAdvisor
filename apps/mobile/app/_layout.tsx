import * as Sentry from '@sentry/react-native';
import { Slot } from 'expo-router';

import { SessionProvider } from '../src/lib/session';
import { useSentryCanary } from '../src/lib/sentryCanary';
import { AuthGate } from '../src/navigation/AuthGate';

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
