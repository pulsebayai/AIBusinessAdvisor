/**
 * AC-4, AC-5, AC-7, AC-8 — `classifyAuthError` maps what supabase-js gives the screens to
 * one UI path. Shapes are the ones recorded by the step-3 C5 spike (CLI 3.7.0 /
 * gotrue v2.199.0 / supabase-js 2.120.1): a wrong code and an expired code both come back
 * as `AuthApiError { code: 'otp_expired', status: 403 }`, so C5's merged path applies
 * (`wrong_or_expired`). Errors are built by shape (supabase-js is not imported here).
 */
import { copy } from '../../copy';
import { NetworkError } from '../../lib/net';
import { authErrorView, classifyAuthError, type AuthErrorKind } from './authErrors';

/** An error shaped like supabase-js's AuthApiError / AuthRetryableFetchError. */
function authError(name: string, message: string, status: number, code?: string): Error {
  const e = new Error(message) as Error & { status: number; code?: string; __isAuthError: true };
  e.name = name;
  e.status = status;
  if (code !== undefined) e.code = code;
  e.__isAuthError = true;
  return e;
}

describe('classifyAuthError', () => {
  describe('AC-4 / AC-5 (C5 merged path): wrong or expired OTP', () => {
    it('spike shape: wrong code → wrong_or_expired', () => {
      const wrong = authError('AuthApiError', 'Token has expired or is invalid', 403, 'otp_expired');
      expect(classifyAuthError(wrong)).toBe('wrong_or_expired');
    });

    it('spike shape: expired code (identical error) → wrong_or_expired', () => {
      const expired = authError('AuthApiError', 'Token has expired or is invalid', 403, 'otp_expired');
      expect(classifyAuthError(expired)).toBe('wrong_or_expired');
    });

    it('decides by code, not by the human-readable message', () => {
      const reworded = authError('AuthApiError', 'Some other wording', 403, 'otp_expired');
      expect(classifyAuthError(reworded)).toBe('wrong_or_expired');
    });

    it('never returns the split wrong/expired paths for the spike shape (C5)', () => {
      const e = authError('AuthApiError', 'Token has expired or is invalid', 403, 'otp_expired');
      expect(['wrong', 'expired']).not.toContain(classifyAuthError(e));
    });
  });

  describe('AC-7: rate limited', () => {
    it.each([
      ['over_email_send_rate_limit', 'email rate limit exceeded'],
      ['over_request_rate_limit', 'Request rate limit reached'],
    ])('429 %s → rate_limited', (code, message) => {
      expect(classifyAuthError(authError('AuthApiError', message, 429, code))).toBe('rate_limited');
    });

    it('a 429 without a code → rate_limited', () => {
      expect(classifyAuthError(authError('AuthApiError', 'Too Many Requests', 429))).toBe(
        'rate_limited',
      );
    });
  });

  describe('AC-8: offline / timeout', () => {
    it('NetworkError from withTimeout → network', () => {
      expect(classifyAuthError(new NetworkError())).toBe('network');
    });

    it.each(['Network request failed', 'Failed to fetch'])(
      'a fetch TypeError (%s) → network',
      (message) => {
        expect(classifyAuthError(new TypeError(message))).toBe('network');
      },
    );

    it('supabase-js AuthRetryableFetchError (status 0, fetch failed) → network', () => {
      const e = authError('AuthRetryableFetchError', 'Failed to fetch', 0);
      expect(classifyAuthError(e)).toBe('network');
    });
  });

  describe('anything else → unknown', () => {
    it.each<[string, unknown]>([
      ['a plain Error', new Error('boom')],
      ['a 500 AuthApiError', authError('AuthApiError', 'Internal error', 500, 'unexpected_failure')],
      ['a 400 validation error', authError('AuthApiError', 'invalid email', 400, 'validation_failed')],
      ['a TypeError that is not a fetch failure', new TypeError('x is not a function')],
      ['a string', 'oops'],
      ['null', null],
      ['undefined', undefined],
      ['a plain object', { message: 'no status' }],
    ])('%s → unknown', (_label, value) => {
      expect(classifyAuthError(value)).toBe('unknown');
    });
  });
});

/**
 * Spec 01b A17 (F1): auth-js 2.120.1 throws `AuthRetryableFetchError` with `status` = the HTTP
 * status for 500–504/520–530 and status 0 when no response arrived. A response means the device
 * is online, so 5xx → `unknown` (E9 on send/resend, E10 on verify); only no-response → `network`
 * (E2). `authErrorView(kind, action)` takes the action (A17 R1.2).
 */
describe('A17', () => {
  const E9 = "We couldn't send the code right now. Try again in a minute.";
  const E10 = "We couldn't check the code right now. Try again in a minute.";

  describe('(i) classifyAuthError: AuthRetryableFetchError split on status', () => {
    it.each([500, 502, 503, 504, 520])('status %i → unknown (a response arrived)', (status) => {
      const e = authError('AuthRetryableFetchError', 'Internal Server Error', status);
      expect(classifyAuthError(e)).toBe('unknown');
    });

    it('status 0 (no response) → network', () => {
      expect(classifyAuthError(authError('AuthRetryableFetchError', 'Failed to fetch', 0))).toBe(
        'network',
      );
    });

    it('name set and no status → network', () => {
      const e = new Error('Failed to fetch');
      e.name = 'AuthRetryableFetchError';
      expect(classifyAuthError(e)).toBe('network');
    });
  });

  describe('(ii) authErrorView: unknown depends on the action', () => {
    it("unknown + send → E9 (copy.errors.sendFailed), polite, retry", () => {
      expect(authErrorView('unknown', 'send')).toEqual({
        message: copy.errors.sendFailed,
        live: 'polite',
        retry: true,
      });
      expect(authErrorView('unknown', 'send').message).toBe(E9);
    });

    it("unknown + verify → E10 (copy.errors.verifyFailed), polite, retry", () => {
      expect(authErrorView('unknown', 'verify')).toEqual({
        message: copy.errors.verifyFailed,
        live: 'polite',
        retry: true,
      });
      expect(authErrorView('unknown', 'verify').message).toBe(E10);
    });
  });

  describe('(iii) every other kind is independent of the action', () => {
    const OTHER: AuthErrorKind[] = ['wrong', 'expired', 'wrong_or_expired', 'rate_limited', 'network'];

    it.each(OTHER)('%s: send view deep-equals verify view', (kind) => {
      expect(authErrorView(kind, 'send')).toEqual(authErrorView(kind, 'verify'));
    });

    it.each(['send', 'verify'] as const)('network + %s → E2 (copy.errors.network), polite, retry', (action) => {
      expect(authErrorView('network', action)).toEqual({
        message: copy.errors.network,
        live: 'polite',
        retry: true,
      });
    });
  });

  describe('(iv) exact A17 copy', () => {
    it('E9 sendFailed', () => {
      expect(copy.errors.sendFailed).toBe(E9);
    });

    it('E10 verifyFailed', () => {
      expect(copy.errors.verifyFailed).toBe(E10);
    });
  });
});
