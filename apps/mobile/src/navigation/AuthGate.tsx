import { router, useRootNavigationState, useSegments } from 'expo-router';
import { useEffect, type ReactNode } from 'react';
import { StyleSheet, View } from 'react-native';

import { copy } from '../copy';
import { BrandMark, Text, colors, space } from '../ui';
import { useSession } from '../lib/session';

const SIGN_IN = '/sign-in';
const TODAY = '/';

/**
 * Route guard (FR-2, AC-9/15/16). Signed out outside `(auth)` → Sign-in; signed in on
 * `(auth)` → Today. Always `router.replace`, never `push`, so Back cannot return to a
 * screen of the other state.
 */
export function AuthGate({ children }: { children: ReactNode }) {
  const { status } = useSession();
  const segments = useSegments();
  const navReady = !!useRootNavigationState()?.key;
  const inAuth = segments[0] === '(auth)';

  useEffect(() => {
    if (!navReady) return;
    if (status === 'signedOut' && !inAuth) router.replace(SIGN_IN);
    else if (status === 'signedIn' && inAuth) router.replace(TODAY);
  }, [status, inAuth, navReady]);

  if (status === 'loading') return <LaunchLoading />;
  return <>{children}</>;
}

/** Full-screen brand mark + static "Loading" (shown once per launch). */
function LaunchLoading() {
  return (
    <View
      accessible
      accessibilityLabel={copy.loading.generic}
      accessibilityState={{ busy: true }}
      style={styles.loading}
    >
      <BrandMark size={48} />
      <Text variant="body" color="muted">
        {copy.loading.generic}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  loading: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    gap: space.md,
    backgroundColor: colors.bg,
  },
});
