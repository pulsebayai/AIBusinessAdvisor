/**
 * 01b AC-20 guard: `assertAdminTarget(url, env, devRefs)` from `e2e/helpers/target.ts` (tester-owned).
 * Admin helpers (secret key) run only when the Supabase URL is loopback, or when `E2E_TARGET=dev`
 * and the URL is exactly `https://<ref>.supabase.co` with `<ref>` in refs.json `dev`.
 * Any other host throws (before a request); the error never names the URL, host or ref.
 * Refs: the dev ref is read from `.claude/hooks/refs.json`; foreign refs are synthetic placeholders.
 */
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { assertAdminTarget, devRefs, e2eTarget, isHostedTarget } from '../../../e2e/helpers/target';

const repoRoot = path.resolve(__dirname, '..', '..', '..');
const DEV = (JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as { dev: string[] }).dev[0];
const FOREIGN = 'q'.repeat(20);
const REFS = [DEV];
const devUrl = `https://${DEV}.supabase.co`;

const env = (target?: string): NodeJS.ProcessEnv => (target === undefined ? {} : { E2E_TARGET: target });

describe('assertAdminTarget: allowed (AC-20)', () => {
  test.each([
    'http://127.0.0.1:54321',
    'http://localhost:54321',
    'http://[::1]:54321',
    'http://127.0.0.1:54321/',
  ])('loopback %s is allowed with E2E_TARGET unset', (url) => {
    expect(() => assertAdminTarget(url, env(), REFS)).not.toThrow();
  });

  test('loopback is allowed whatever E2E_TARGET says (local dry-run of hosted mode)', () => {
    expect(() => assertAdminTarget('http://127.0.0.1:54321', env('dev'), REFS)).not.toThrow();
  });

  test('E2E_TARGET=dev + the dev ref host is allowed (with or without trailing slash)', () => {
    expect(() => assertAdminTarget(devUrl, env('dev'), REFS)).not.toThrow();
    expect(() => assertAdminTarget(`${devUrl}/`, env('dev'), REFS)).not.toThrow();
  });

  test('devRefs() reads refs.json dev', () => {
    expect(devRefs()).toEqual([DEV]);
  });
});

describe('assertAdminTarget: refused (AC-20)', () => {
  const cases: [string, string, NodeJS.ProcessEnv, string[]][] = [
    ['dev URL with E2E_TARGET unset', devUrl, env(), REFS],
    ['dev URL with E2E_TARGET=local', devUrl, env('local'), REFS],
    ['dev URL with E2E_TARGET=staging', devUrl, env('staging'), REFS],
    ['dev URL with E2E_TARGET=prod', devUrl, env('prod'), REFS],
    ['dev URL with an unknown E2E_TARGET', devUrl, env('production'), REFS],
    ['foreign ref with E2E_TARGET=dev', `https://${FOREIGN}.supabase.co`, env('dev'), REFS],
    ['dev URL but refs.json dev is empty', devUrl, env('dev'), []],
    ['dev ref over http', `http://${DEV}.supabase.co`, env('dev'), REFS],
    ['dev ref with a port', `https://${DEV}.supabase.co:8443`, env('dev'), REFS],
    ['dev ref as a subdomain of another host', `https://${DEV}.supabase.co.example.invalid`, env('dev'), REFS],
    ['dev ref with a prefix', `https://x${DEV}.supabase.co`, env('dev'), REFS],
    ['dev ref under db.', `https://db.${DEV}.supabase.co`, env('dev'), REFS],
    ['userinfo trick', `https://${DEV}.supabase.co@evil.example.invalid`, env('dev'), REFS],
    ['credentials on the dev host', `https://u:p@${DEV}.supabase.co`, env('dev'), REFS],
    ['other domain', 'https://example.invalid', env('dev'), REFS],
    ['loopback lookalike host', 'http://127.0.0.1.example.invalid:54321', env(), REFS],
    ['loopback with credentials', 'http://u:p@127.0.0.1:54321', env(), REFS],
    ['not a URL', 'not a url', env('dev'), REFS],
    ['empty URL', '', env('dev'), REFS],
  ];

  test.each(cases)('%s → throws', (_name, url, e, refs) => {
    expect(() => assertAdminTarget(url, e, refs)).toThrow();
  });

  test('the error names no URL, host or ref', () => {
    let message = '';
    try {
      assertAdminTarget(`https://${FOREIGN}.supabase.co`, env('dev'), REFS);
    } catch (err) {
      message = (err as Error).message;
    }
    expect(message).not.toBe('');
    expect(message).not.toContain(FOREIGN);
    expect(message).not.toContain('supabase.co');
  });
});

describe('e2eTarget / isHostedTarget', () => {
  test('default is local; dev/staging/prod are hosted', () => {
    expect(e2eTarget({})).toBe('local');
    expect(e2eTarget({ E2E_TARGET: '' })).toBe('local');
    expect(isHostedTarget({})).toBe(false);
    for (const t of ['dev', 'staging', 'prod']) expect(isHostedTarget({ E2E_TARGET: t })).toBe(true);
  });

  test('an unknown E2E_TARGET throws (fail closed)', () => {
    expect(() => e2eTarget({ E2E_TARGET: 'production' })).toThrow();
  });
});
