/** 09: the owner's access code and the authenticator key never reach Sentry, even inside an error's text. */
import { scrubText } from './scrub';

it('hides an 8-digit code and an authenticator address', () => {
  expect(scrubText('code 12345678 refused')).toBe('code [redacted] refused');
  expect(scrubText('No app for otpauth://totp/AI:a?secret=ABCDEFGH&issuer=AI')).toBe('No app for [redacted]');
});
