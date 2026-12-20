import { Slot } from 'expo-router';

import { useSession } from '../../src/lib/session';

/**
 * Signed-in area. Renders nothing unless signed in, so no app screen (or its data request)
 * mounts while signed out; `AuthGate` does the `router.replace` to Sign-in.
 */
export default function AppLayout() {
  const { status } = useSession();
  if (status !== 'signedIn') return null;
  return <Slot />;
}
