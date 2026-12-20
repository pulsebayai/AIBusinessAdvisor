import { Slot } from 'expo-router';

import { SessionProvider } from '../src/lib/session';
import { AuthGate } from '../src/navigation/AuthGate';

/** Root: session + route guard around every route (ExpoRoot already adds SafeAreaProvider). */
export default function RootLayout() {
  return (
    <SessionProvider>
      <AuthGate>
        <Slot />
      </AuthGate>
    </SessionProvider>
  );
}
