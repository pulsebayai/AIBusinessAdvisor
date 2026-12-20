/**
 * AC-4, AC-5, AC-7, AC-8 — `classifyAuthError` maps what supabase-js gives the screens to
 * one UI path. Shapes are the ones recorded by the step-3 C5 spike (CLI 3.7.0 /
 * gotrue v2.199.0 / supabase-js 2.120.1): a wrong code and an expired code both come back
 * as `AuthApiError { code: 'otp_expired', status: 403 }`, so C5's merged path applies
 * (`wrong_or_expired`). Errors are built by shape (supabase-js is not imported here).
 */
import { NetworkError } from '../../lib/net';
import { classifyAuthError } from './authErrors';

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
