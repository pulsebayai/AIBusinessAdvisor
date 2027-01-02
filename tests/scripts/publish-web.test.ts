/**
 * Web channel: `scripts/web/publish-web.mjs`, the publish step for staging and production. Run through the
 * CLI with a fake `eas` on PATH and a preloaded fake `fetch`: nothing here reaches the network.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const DEV = (JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as { dev: string[] }).dev[0];
const STAGING = 's'.repeat(20);
const PROD = 'p'.repeat(20);
const BUNDLE = `index-${'a'.repeat(32)}.js`;
const CI = { GITHUB_ACTIONS: 'true', GITHUB_REF: 'refs/heads/main' };

let tmp: string;
let dist: string;
const easLog = () => path.join(tmp, 'eas.log');

function build(ref: string) {
  const js = path.join(dist, '_expo/static/js/web');
  mkdirSync(js, { recursive: true });
  const page = `<meta http-equiv="Content-Security-Policy" content="connect-src https://${ref}.supabase.co" /><script src="/${BUNDLE}"></script>`;
  for (const f of ['index.html', 'sign-in.html']) writeFileSync(path.join(dist, f), page);
  writeFileSync(path.join(js, BUNDLE), `x("https://${ref}.supabase.co")`);
  writeFileSync(path.join(dist, 'manifest.json'), readFileSync(path.join(repoRoot, 'apps/mobile/public/manifest.json')));
}

beforeEach(() => {
  tmp = mkdtempSync(path.join(tmpdir(), 'publish-web-'));
  dist = path.join(tmp, 'dist');
  mkdirSync(path.join(tmp, 'bin'));
  writeFileSync(path.join(tmp, 'bin', 'eas'), `#!/bin/sh\necho "$@" >> "${easLog()}"\nexit \${EAS_EXIT:-0}\n`, { mode: 0o755 });
  // The live site: serves the build with or without the header; every wait is skipped.
  writeFileSync(
    path.join(tmp, 'site.cjs'),
    `globalThis.fetch = async (url) => { console.log('GET ' + url);
      return new Response(process.env.SITE_BODY, { headers: {
        ...(process.env.SITE_FRAME ? { 'x-frame-options': process.env.SITE_FRAME } : {}),
        ...(process.env.SITE_CSP ? { 'content-security-policy': process.env.SITE_CSP } : {}) } }); };
     require('node:timers/promises').setTimeout = async () => {}; require('node:module').syncBuiltinESMExports();`,
  );
  build(STAGING);
});
afterEach(() => rmSync(tmp, { recursive: true, force: true }));

function publish(args: string[], env: Record<string, string> = {}) {
  const r = spawnSync(process.execPath, ['--require', path.join(tmp, 'site.cjs'), path.join(repoRoot, 'scripts/web/publish-web.mjs'), ...args], {
    encoding: 'utf8',
    env: { PATH: `${path.join(tmp, 'bin')}:${process.env.PATH ?? ''}`, SITE_BODY: BUNDLE, SITE_FRAME: 'DENY', ...CI, ...env },
  });
  return { status: r.status, out: r.stdout + r.stderr };
}
const args = (target: string, ref: string) => ['--target', target, '--expected-ref', ref, '--dist', dist];
const deployed = () => existsSync(easLog());

test('staging: deploys to the staging alias only, names the app, and checks both pages', () => {
  const r = publish(args('staging', STAGING));
  expect({ status: r.status, out: r.out }).toMatchObject({ status: 0 });
  expect(readFileSync(easLog(), 'utf8').trim()).toBe(
    `deploy --dev-domain aibusinessadvisor --alias staging --export-dir ${path.relative(path.join(repoRoot, 'apps/mobile'), dist)} --non-interactive`,
  );
  const manifest = JSON.parse(readFileSync(path.join(dist, 'manifest.json'), 'utf8')) as { name: string; short_name: string };
  expect(manifest.name).toBe('AI Business Advisor (staging)');
  expect(manifest.short_name).toMatch(/ staging$/);
  expect(r.out).toContain('GET https://aibusinessadvisor--staging.expo.app/\n');
  expect(r.out).toContain('GET https://aibusinessadvisor--staging.expo.app/sign-in\n');
});

// Raja approved Expo's free address for the pilot (2026-12-25).
test('prod: deploys to the free production address, without an environment in the app name', () => {
  build(PROD);
  const r = publish(args('prod', PROD));
  expect({ status: r.status, out: r.out }).toMatchObject({ status: 0 });
  expect(readFileSync(easLog(), 'utf8').trim()).toBe(`deploy --dev-domain aibusinessadvisor --prod --export-dir ${path.relative(path.join(repoRoot, 'apps/mobile'), dist)} --non-interactive`);
  const manifest = JSON.parse(readFileSync(path.join(dist, 'manifest.json'), 'utf8')) as { name: string; short_name: string };
  expect(manifest.name).toBe('AI Business Advisor');
  expect(manifest.short_name).not.toMatch(/dev|staging/);
  expect(r.out).toContain('GET https://aibusinessadvisor.expo.app/\n');
});

test('a staging build is never published to prod', () => {
  expect(publish(args('prod', PROD)).status).toBe(1);
  expect(deployed()).toBe(false);
});

test.each([[[]], [['--target', 'staging']], [['--expected-ref', STAGING, '--dist', '.']], [['--target', 'dev', '--expected-ref', DEV, '--dist', '.']], [['--target', 'live', '--expected-ref', STAGING, '--dist', '.']]])(
  'missing or unknown arguments %j → exit 2, nothing published',
  (bad) => {
    expect(publish(bad).status).toBe(2);
    expect(deployed()).toBe(false);
  },
);

test.each([
  ['outside GitHub Actions', { GITHUB_ACTIONS: '' }],
  ['on a feature branch', { GITHUB_REF: 'refs/heads/feat/x' }],
])('refused %s', (_label, env) => {
  expect(publish(args('staging', STAGING), env).status).toBe(1);
  expect(deployed()).toBe(false);
});

test('a dev build or a server-side key is never published to staging', () => {
  build(DEV);
  expect(publish(args('staging', STAGING)).status).toBe(1);
  build(STAGING);
  writeFileSync(path.join(dist, '_expo/static/js/web/k.js'), `"sb_secret_${'x'.repeat(24)}"`);
  expect(publish(args('staging', STAGING)).status).toBe(1);
  expect(deployed()).toBe(false);
});

test.each([
  ['the deploy fails', { EAS_EXIT: '1' }, 'failed; stopped'],
  ['the address serves another build', { SITE_BODY: 'old' }, 'does not serve this build'],
  ['the address can be embedded', { SITE_FRAME: '' }, 'can be embedded in another site'],
  ['its policy lets some sites embed it', { SITE_FRAME: '', SITE_CSP: "frame-ancestors 'self'" }, 'can be embedded in another site'],
  ['its policy says nothing about embedding', { SITE_FRAME: '', SITE_CSP: "default-src 'none'" }, 'can be embedded in another site'],
])('fails when %s', (_label, env, message) => {
  const r = publish(args('staging', STAGING), env);
  expect(r.status).toBe(1);
  expect(r.out).toContain(message);
});

// Expo's host sends X-Frame-Options: DENY as the equivalent policy (seen live on dev, 2027-01-01).
test.each(["frame-ancestors 'none'", "default-src 'self'; frame-ancestors 'none'; base-uri 'self'"])('a page that refuses embedding by policy passes: %s', (csp) => {
  expect(publish(args('staging', STAGING), { SITE_FRAME: '', SITE_CSP: csp }).status).toBe(0);
});

test('only the manual release workflow calls it (01c AC-20)', () => {
  const dir = path.join(repoRoot, '.github', 'workflows');
  expect(readdirSync(dir).filter((f) => readFileSync(path.join(dir, f), 'utf8').includes('publish-web.mjs'))).toEqual(['release-app.yml']);
});

// eas-cli 28.5.0 joins --export-dir to the app folder even when it is absolute (first staging release, 2027-01-02).
test('the folder given to Expo is the web build when read from the app folder', () => {
  expect(publish(args('staging', STAGING)).status).toBe(0);
  const exportDir = /--export-dir (\S+)/.exec(readFileSync(easLog(), 'utf8'))?.[1] ?? '';
  expect(path.join(repoRoot, 'apps/mobile', exportDir)).toBe(dist);
});
