/**
 * Dev-only Sentry canary (01b AC-27). Opening the dev web build at
 * `/?sentry_canary=<16 hex>&sentry_payload=<text>` sends one event tagged `canary=<nonce>` whose text
 * holds the payload; the hosted check then proves the scrubber removed the planted PII.
 * Acts only when EXPO_PUBLIC_APP_ENV === 'dev' (a literal, inlined at bundle time) and the nonce is
 * a single `^[a-f0-9]{16}$` string; otherwise it does nothing. No UI.
 */
import * as Sentry from '@sentry/react-native';
import { useEffect } from 'react';
import { Platform } from 'react-native';

type CanaryParams = { sentry_canary?: string | string[]; sentry_payload?: string | string[] };

const NONCE = /^[a-f0-9]{16}$/;

export function sendSentryCanary(params: CanaryParams, appEnv: string | undefined): boolean {
  if (appEnv !== 'dev') return false;
  const nonce = params.sentry_canary;
  if (typeof nonce !== 'string' || !NONCE.test(nonce)) return false;
  const payload = typeof params.sentry_payload === 'string' ? params.sentry_payload : '';
  Sentry.captureMessage(`sentry canary ${nonce}: ${payload}`, { tags: { canary: nonce } });
  return true;
}

/** Search params of the URL the app was opened with (captured at module load, before any redirect). */
const initialSearch: string =
  Platform.OS === 'web' && typeof window !== 'undefined' && window.location ? window.location.search : '';

function paramsOf(search: string): CanaryParams {
  const sp = new URLSearchParams(search);
  const pick = (k: string) => {
    const all = sp.getAll(k);
    return all.length === 0 ? undefined : all.length === 1 ? all[0] : all;
  };
  return { sentry_canary: pick('sentry_canary'), sentry_payload: pick('sentry_payload') };
}

let sent = false;

export function useSentryCanary(): void {
  useEffect(() => {
    if (sent || process.env.EXPO_PUBLIC_APP_ENV !== 'dev' || !initialSearch) return;
    sent = sendSentryCanary(paramsOf(initialSearch), process.env.EXPO_PUBLIC_APP_ENV);
  }, []);
}
