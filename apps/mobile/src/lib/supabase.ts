import AsyncStorage from '@react-native-async-storage/async-storage';
import { createClient } from '@supabase/supabase-js';
import { AppState, Platform } from 'react-native';

import type { Database } from '@aiba/shared';

// Read at runtime from the EXPO_PUBLIC_* environment (inlined by Expo at bundle time).
// Only the publishable key may ever reach the bundle (scripts/check-bundle-secrets.mjs).
const url = process.env.EXPO_PUBLIC_SUPABASE_URL;
const publishableKey = process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY;

if (!url || !publishableKey) {
  throw new Error(
    'Missing EXPO_PUBLIC_SUPABASE_URL or EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY in the environment.',
  );
}

const isWeb = Platform.OS === 'web';

/** The app's only Supabase client. The Data API exposes `metrics` only (spec §API). */
export const supabase = createClient<Database, 'metrics'>(url, publishableKey, {
  db: { schema: 'metrics' },
  auth: {
    // Native: AsyncStorage. Web: supabase-js default (localStorage).
    ...(isWeb ? {} : { storage: AsyncStorage }),
    autoRefreshToken: true,
    persistSession: true,
    detectSessionInUrl: false,
  },
});

// Native only: refresh tokens while the app is in the foreground (Supabase Expo pattern).
if (!isWeb) {
  AppState.addEventListener('change', (state) => {
    if (state === 'active') {
      void supabase.auth.startAutoRefresh();
    } else {
      void supabase.auth.stopAutoRefresh();
    }
  });
}
