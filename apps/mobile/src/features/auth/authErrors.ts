import { NetworkError } from '../../lib/net';
import { copy } from '../../copy';

export type AuthErrorKind =
  | 'wrong'
  | 'expired'
  | 'wrong_or_expired'
  | 'rate_limited'
  | 'network'
  | 'unknown';

const FETCH_FAILURE = /network request failed|failed to fetch|load failed|networkerror/i;

/**
 * Maps what supabase-js gives the auth screens (a returned `error` or a rejection) to one
 * UI path. Decided by `name`/`status`/`code`, never by the message text of API errors.
 * C5 (step-3 spike, gotrue v2.199.0): wrong and expired codes both return
 * `otp_expired` / 403, so they share one path.
 */
export function classifyAuthError(e: unknown): AuthErrorKind {
  if (e instanceof NetworkError) return 'network';
  if (e instanceof TypeError) return FETCH_FAILURE.test(e.message) ? 'network' : 'unknown';
  if (!(e instanceof Error)) return 'unknown';

  const { name, status, code } = e as Error & { status?: unknown; code?: unknown };
  if (name === 'NetworkError') return 'network';
  // A17: auth-js labels a fetch with no response (status 0) AND HTTP 500–504/520–530 as
  // AuthRetryableFetchError. A response means the device is online → server failure (E9/E10).
  if (name === 'AuthRetryableFetchError') {
    return typeof status === 'number' && status >= 500 ? 'unknown' : 'network';
  }
  if (status === 429) return 'rate_limited';
  if (code === 'otp_expired') return 'wrong_or_expired';
  return 'unknown';
}

/** Runs a supabase-js auth call and throws its `error` (both styles end up as a rejection). */
export async function unwrapAuth<T extends { error: unknown }>(call: Promise<T>): Promise<T> {
  const result = await call;
  if (result.error) throw result.error;
  return result;
}

export type AuthAction = 'send' | 'verify';

/**
 * What a screen shows for an error kind. `unknown` (incl. HTTP 5xx) shows E9 for send/resend
 * and E10 for verify; `network` (no response) shows E2 (A17).
 */
export function authErrorView(
  kind: AuthErrorKind,
  action: AuthAction,
): {
  message: string;
  live: 'polite' | 'assertive';
  retry: boolean;
} {
  switch (kind) {
    case 'wrong':
      return { message: copy.errors.wrongCode, live: 'assertive', retry: false };
    case 'expired':
      return { message: copy.errors.expiredCode, live: 'assertive', retry: false };
    case 'wrong_or_expired':
      return { message: copy.errors.wrongOrExpiredCode, live: 'assertive', retry: false };
    case 'rate_limited':
      return { message: copy.errors.rateLimited, live: 'polite', retry: false };
    case 'network':
      return { message: copy.errors.network, live: 'polite', retry: true };
    case 'unknown':
      return {
        message: action === 'verify' ? copy.errors.verifyFailed : copy.errors.sendFailed,
        live: 'polite',
        retry: true,
      };
  }
}
