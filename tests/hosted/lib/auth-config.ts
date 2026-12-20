import { readFileSync } from 'node:fs';
import path from 'node:path';

/**
 * 01b AC-15: pure check of the hosted dev auth config (Management API
 * `GET /v1/projects/{ref}/config/auth`). Returns one finding per field that differs from the
 * expected dev settings; none when all match.
 * A finding names the field; for number/boolean fields it adds the actual value, for string
 * fields it says only "differs" (the body holds SMTP user names and template HTML).
 * Tester-owned (tests/**). Field names [Likely]; confirmed on the first hosted run (plan step 12).
 */
export type Finding = { field: string; detail: string };

export type AuthExpectations = {
  /** `supabase/templates/otp.html` content; compared after whitespace normalisation. */
  templateHtml: string;
  /** D6: alarm if the hosted `email_sent` rate limit is above this (default 100). */
  rateMax: number;
  subject: string;
};

export const OTP_SUBJECT = 'Your AI Business Advisor sign-in code';
export const SES_SMTP_HOST = /^email-smtp\.[a-z0-9-]+\.amazonaws\.com$/;
const LOOPBACK = new Set(['127.0.0.1', 'localhost', '[::1]', '::1', '0.0.0.0']);

/** Collapse every whitespace run to one space and trim. */
export const normaliseWhitespace = (s: string): string => s.replace(/\s+/g, ' ').trim();

export function expectationsFromRepo(env: NodeJS.ProcessEnv = process.env): AuthExpectations {
  const root = path.resolve(__dirname, '..', '..', '..');
  const raw = env.HOSTED_EMAIL_RATE_MAX;
  const rateMax = raw === undefined || raw === '' ? 100 : Number(raw);
  if (!Number.isFinite(rateMax)) throw new Error('HOSTED_EMAIL_RATE_MAX is not a number');
  return {
    templateHtml: readFileSync(path.join(root, 'supabase', 'templates', 'otp.html'), 'utf8'),
    rateMax,
    subject: OTP_SUBJECT,
  };
}

function isLoopbackUrl(value: string): boolean {
  try {
    return LOOPBACK.has(new URL(value).hostname);
  } catch {
    return false;
  }
}

export function checkAuthConfig(json: unknown, expected: AuthExpectations): Finding[] {
  const cfg: Record<string, unknown> =
    json !== null && typeof json === 'object' && !Array.isArray(json) ? (json as Record<string, unknown>) : {};
  const findings: Finding[] = [];
  const has = (k: string) => Object.prototype.hasOwnProperty.call(cfg, k) && cfg[k] !== undefined && cfg[k] !== null;

  const bool = (k: string, want: boolean) => {
    if (!has(k)) return findings.push({ field: k, detail: `${k}: missing` });
    const v = cfg[k];
    if (typeof v !== 'boolean') return findings.push({ field: k, detail: `${k}: differs (not a boolean)` });
    if (v !== want) findings.push({ field: k, detail: `${k}: expected ${want}, got ${v}` });
  };
  const num = (k: string, ok: (n: number) => boolean, want: string) => {
    if (!has(k)) return findings.push({ field: k, detail: `${k}: missing` });
    const v = cfg[k];
    if (typeof v !== 'number' || !Number.isFinite(v)) {
      return findings.push({ field: k, detail: `${k}: differs (not a number)` });
    }
    if (!ok(v)) findings.push({ field: k, detail: `${k}: expected ${want}, got ${v}` });
  };
  const str = (k: string, ok: (s: string) => boolean) => {
    if (!has(k)) return findings.push({ field: k, detail: `${k}: missing` });
    const v = cfg[k];
    if (typeof v !== 'string' || !ok(v)) findings.push({ field: k, detail: `${k}: differs` });
  };

  bool('disable_signup', false);
  bool('external_email_enabled', true);
  bool('external_phone_enabled', false);
  num('mailer_otp_length', (n) => n === 6, '6');
  num('mailer_otp_exp', (n) => n === 600, '600');
  str('smtp_host', (s) => SES_SMTP_HOST.test(s));
  str('smtp_admin_email', (s) => s.trim() !== '');
  num('rate_limit_email_sent', (n) => n <= expected.rateMax, `<= ${expected.rateMax}`);
  str('mailer_subjects_magic_link', (s) => s === expected.subject);
  str(
    'mailer_templates_magic_link_content',
    (s) => normaliseWhitespace(s) === normaliseWhitespace(expected.templateHtml),
  );
  str('site_url', (s) => s.trim() !== '' && !isLoopbackUrl(s));
  return findings;
}
