/**
 * 01b AC-15 unit: `checkAuthConfig(json, expected)` (tests/hosted/lib/auth-config.ts, pure).
 * Expected dev config → no findings; each wrong field → exactly one finding naming it; numbers and
 * booleans report the value, strings only "differs" (never the string); the template compares
 * after whitespace normalisation of `supabase/templates/otp.html`.
 * Synthetic values only (`.test` / `example.invalid`); nothing here touches a network.
 */
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { checkAuthConfig, expectationsFromRepo, OTP_SUBJECT, type AuthExpectations } from './auth-config';

const repoRoot = path.resolve(__dirname, '..', '..', '..');
const template = readFileSync(path.join(repoRoot, 'supabase', 'templates', 'otp.html'), 'utf8');
const EXPECTED: AuthExpectations = { templateHtml: template, rateMax: 100, subject: OTP_SUBJECT };

const good = (): Record<string, unknown> => ({
  disable_signup: false,
  external_email_enabled: true,
  external_phone_enabled: false,
  mailer_otp_length: 6,
  mailer_otp_exp: 600,
  smtp_host: 'email-smtp.ap-south-1.amazonaws.com',
  smtp_admin_email: ['no-reply', 'mail.example.test'].join('@'),
  smtp_user: 'SYNTHETICSMTPUSER',
  rate_limit_email_sent: 30,
  mailer_subjects_magic_link: OTP_SUBJECT,
  // same HTML, different whitespace (dashboard editors reflow it)
  mailer_templates_magic_link_content: `\n  ${template.replace(/\n/g, '\n\n   ')}  \n`,
  site_url: 'aiba://',
  unrelated_field: 'kept out of the check',
});

const fields = (cfg: unknown) => checkAuthConfig(cfg, EXPECTED).map((f) => f.field);

describe('checkAuthConfig: expected dev config (AC-15)', () => {
  test('no findings', () => {
    expect(checkAuthConfig(good(), EXPECTED)).toEqual([]);
  });

  test('rate limit exactly at the maximum and below it pass', () => {
    expect(fields({ ...good(), rate_limit_email_sent: 100 })).toEqual([]);
    expect(fields({ ...good(), rate_limit_email_sent: 1 })).toEqual([]);
  });

  test('expectationsFromRepo reads otp.html and defaults HOSTED_EMAIL_RATE_MAX to 100', () => {
    const e = expectationsFromRepo({});
    expect(e.rateMax).toBe(100);
    expect(e.templateHtml).toBe(template);
    expect(e.subject).toBe('Your AI Business Advisor sign-in code');
    expect(expectationsFromRepo({ HOSTED_EMAIL_RATE_MAX: '40' }).rateMax).toBe(40);
  });
});

describe('checkAuthConfig: one finding per wrong field (AC-15)', () => {
  const cases: [string, unknown, RegExp][] = [
    ['disable_signup', true, /expected false, got true/],
    ['external_email_enabled', false, /expected true, got false/],
    ['external_phone_enabled', true, /expected false, got true/],
    ['mailer_otp_length', 8, /expected 6, got 8/],
    ['mailer_otp_exp', 3600, /expected 600, got 3600/],
    ['smtp_host', 'smtp.mailprovider.example.invalid', /^smtp_host: differs$/],
    ['smtp_admin_email', '', /^smtp_admin_email: differs$/],
    ['rate_limit_email_sent', 1000, /expected <= 100, got 1000/],
    ['mailer_subjects_magic_link', 'Your sign-in link', /^mailer_subjects_magic_link: differs$/],
    ['mailer_templates_magic_link_content', '<p>{{ .ConfirmationURL }}</p>', /^mailer_templates_magic_link_content: differs$/],
    ['site_url', 'http://127.0.0.1:8081', /^site_url: differs$/],
  ];

  test.each(cases)('%s wrong → exactly that one finding', (field, value, detail) => {
    const out = checkAuthConfig({ ...good(), [field]: value }, EXPECTED);
    expect(out).toHaveLength(1);
    expect(out[0].field).toBe(field);
    expect(out[0].detail).toMatch(detail);
  });

  test.each([
    'disable_signup',
    'external_email_enabled',
    'external_phone_enabled',
    'mailer_otp_length',
    'mailer_otp_exp',
    'smtp_host',
    'smtp_admin_email',
    'rate_limit_email_sent',
    'mailer_subjects_magic_link',
    'mailer_templates_magic_link_content',
    'site_url',
  ])('%s missing (or null) → one finding', (field) => {
    const cfg = good();
    delete cfg[field];
    expect(fields(cfg)).toEqual([field]);
    expect(fields({ ...good(), [field]: null })).toEqual([field]);
  });

  test('SES host lookalikes are findings', () => {
    for (const host of [
      'email-smtp.ap-south-1.amazonaws.com.example.invalid',
      'xemail-smtp.ap-south-1.amazonaws.com',
      'email-smtp..amazonaws.com',
      'EMAIL-SMTP.ap-south-1.amazonaws.com',
    ]) {
      expect(fields({ ...good(), smtp_host: host })).toEqual(['smtp_host']);
    }
  });

  test('loopback site URLs are findings; a non-loopback one passes', () => {
    for (const url of ['http://localhost:8081', 'http://[::1]:8081', 'http://0.0.0.0:3000']) {
      expect(fields({ ...good(), site_url: url })).toEqual(['site_url']);
    }
    expect(fields({ ...good(), site_url: 'https://app.example.invalid' })).toEqual([]);
  });

  test('wrong types are findings: boolean as string, number as string', () => {
    expect(fields({ ...good(), disable_signup: 'false' })).toEqual(['disable_signup']);
    expect(fields({ ...good(), mailer_otp_length: '6' })).toEqual(['mailer_otp_length']);
  });

  test('template text change (not only whitespace) is a finding', () => {
    expect(fields({ ...good(), mailer_templates_magic_link_content: template.replace('10 minutes', '1 hour') })).toEqual([
      'mailer_templates_magic_link_content',
    ]);
  });

  test('all fields wrong → 11 findings, one per field', () => {
    const out = fields({
      disable_signup: true,
      external_email_enabled: false,
      external_phone_enabled: true,
      mailer_otp_length: 4,
      mailer_otp_exp: 60,
      smtp_host: 'x',
      smtp_admin_email: ' ',
      rate_limit_email_sent: 101,
      mailer_subjects_magic_link: 'x',
      mailer_templates_magic_link_content: 'x',
      site_url: 'http://127.0.0.1',
    });
    expect(out).toHaveLength(11);
    expect(new Set(out).size).toBe(11);
  });

  test('not an object → every field reported missing (11 findings)', () => {
    for (const bad of [null, undefined, 'text', 42, []]) expect(fields(bad)).toHaveLength(11);
  });

  test('custom rate maximum is honoured', () => {
    expect(checkAuthConfig({ ...good(), rate_limit_email_sent: 50 }, { ...EXPECTED, rateMax: 40 }).map((f) => f.field)).toEqual([
      'rate_limit_email_sent',
    ]);
  });
});

describe('checkAuthConfig: findings never echo strings (AC-15 privacy)', () => {
  test('planted string values do not appear in any finding', () => {
    const planted = {
      smtp_host: 'PLANTED-HOST-smtp.example.invalid',
      smtp_admin_email: '',
      mailer_subjects_magic_link: 'PLANTED-SUBJECT',
      mailer_templates_magic_link_content: '<p>PLANTED-TEMPLATE</p>',
      site_url: 'http://127.0.0.1/PLANTED-SITE',
    };
    const out = checkAuthConfig({ ...good(), ...planted }, EXPECTED);
    expect(out).toHaveLength(5);
    const text = JSON.stringify(out);
    expect(text).not.toMatch(/PLANTED/);
    expect(text).not.toContain('SYNTHETICSMTPUSER');
    expect(text).not.toContain('mail.example.test');
  });
});
