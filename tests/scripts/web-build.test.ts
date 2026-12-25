/**
 * Web channel: `scripts/web/web-csp.mjs` (content policy in the exported page) and
 * `scripts/web/check-web-build.mjs` (a build is published only to its own environment).
 * Run through the CLI on a small fake export; refs and keys are synthetic, except the public dev ref.
 */
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const DEV = (JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as { dev: string[] }).dev[0];
const PROD = 'p'.repeat(20);
const OTHER = 'o'.repeat(20);
const url = (ref: string) => `https://${ref}.supabase.co`;

let dist: string;
beforeEach(() => {
  dist = mkdtempSync(path.join(tmpdir(), 'web-build-'));
  mkdirSync(path.join(dist, '_expo/static/js/web'), { recursive: true });
  writeFileSync(path.join(dist, 'index.html'), '<!doctype html>\n<head>\n    <meta charset="utf-8" />\n</head><script src="/a.js"></script>');
});
afterEach(() => rmSync(dist, { recursive: true, force: true }));

function node(script: string, args: string[], env: Record<string, string> = {}) {
  const r = spawnSync(process.execPath, [path.join(repoRoot, 'scripts/web', script), ...args], {
    encoding: 'utf8',
    env: { PATH: process.env.PATH ?? '', ...env },
  });
  return { status: r.status, out: r.stdout + r.stderr };
}
const csp = (env: Record<string, string>) => node('web-csp.mjs', [dist], env);
const page = () => readFileSync(path.join(dist, 'index.html'), 'utf8');
const script = (text: string) => writeFileSync(path.join(dist, '_expo/static/js/web/index.js'), text);

describe('web-csp.mjs', () => {
  test('allows own scripts, the exact Supabase host and the Sentry host, and nothing else', () => {
    expect(csp({ EXPO_PUBLIC_SUPABASE_URL: url(DEV), EXPO_PUBLIC_SENTRY_DSN: 'https://k@o1.example.invalid/2' }).status).toBe(0);
    const policy = /http-equiv="Content-Security-Policy" content="([^"]+)"/.exec(page())?.[1] ?? '';
    expect(policy).toContain("default-src 'none'");
    expect(policy).toMatch(/(^|; )script-src 'self'(;|$)/);
    expect(policy).toContain(`connect-src 'self' ${url(DEV)} https://o1.example.invalid;`);
    expect(policy).not.toMatch(/\*|unsafe-eval/);
    expect(page().indexOf('Content-Security-Policy')).toBeLessThan(page().indexOf('<script'));
  });

  test.each([
    ['no URL', {}],
    ['not a URL', { EXPO_PUBLIC_SUPABASE_URL: 'planted' }],
    ['http on a real host', { EXPO_PUBLIC_SUPABASE_URL: 'http://planted.example.invalid' }],
  ])('%s: fails without printing the value and leaves the page alone', (_label, env) => {
    const before = page();
    const r = csp(env);
    expect(r.status).toBe(1);
    expect(r.out).not.toContain('planted');
    expect(page()).toBe(before);
  });

  test('every page gets a policy, and only its own inline scripts are allowed, by hash', () => {
    const inline = 'globalThis.x=true;';
    writeFileSync(
      path.join(dist, 'sign-in.html'),
      `<head><meta charSet="utf-8"/></head><script type="module">${inline}</script><script src="/a.js"></script>`,
    );
    expect(csp({ EXPO_PUBLIC_SUPABASE_URL: url(DEV) }).status).toBe(0);
    const hash = createHash('sha256').update(inline).digest('base64');
    expect(readFileSync(path.join(dist, 'sign-in.html'), 'utf8')).toContain(`script-src 'self' 'sha256-${hash}';`);
    expect(page()).toContain("script-src 'self';");
  });

  test('build:web always ends with it', () => {
    const pkg = JSON.parse(readFileSync(path.join(repoRoot, 'package.json'), 'utf8')) as { scripts: Record<string, string> };
    expect(pkg.scripts['build:web']).toMatch(/&& node scripts\/web\/web-csp\.mjs apps\/mobile\/dist$/);
  });
});

describe('check-web-build.mjs', () => {
  const build = (policyRef: string, scriptText: string) => {
    csp({ EXPO_PUBLIC_SUPABASE_URL: url(policyRef) });
    script(scriptText);
  };
  const check = (target: string, ref: string) => node('check-web-build.mjs', ['--target', target, '--expected-ref', ref, '--dist', dist]);

  test('a dev build passes for dev, a prod build for prod', () => {
    build(DEV, `x("${url(DEV)}")`);
    expect(check('dev', DEV).status).toBe(0);
    writeFileSync(path.join(dist, 'index.html'), '<meta charset="utf-8" />');
    build(PROD, `x("${url(PROD)}")`);
    expect(check('prod', PROD).status).toBe(0);
  });

  test('a dev build is refused for prod, and a prod ref for dev', () => {
    build(DEV, `x("${url(DEV)}")`);
    expect(check('prod', PROD).status).toBe(1);
    expect(check('prod', DEV).status).toBe(1);
    expect(check('dev', PROD).status).toBe(1);
  });

  test('a second project anywhere in the scripts, or none, is refused without naming it', () => {
    build(DEV, `x("${url(DEV)}","${url(OTHER)}")`);
    const r = check('dev', DEV);
    expect(r.status).toBe(1);
    expect(r.out).not.toContain(OTHER);
    script('nothing');
    expect(check('dev', DEV).status).toBe(1);
  });

  test('one page without a policy among others is refused', () => {
    build(DEV, `x("${url(DEV)}")`);
    writeFileSync(path.join(dist, 'sign-in.html'), '<meta charset="utf-8" />');
    expect(check('dev', DEV).status).toBe(1);
  });

  test('a page without a policy is refused', () => {
    script(`x("${url(DEV)}")`);
    expect(check('dev', DEV).status).toBe(1);
  });

  test.each([[[]], [['--target', 'dev']], [['--expected-ref', DEV, '--dist', '.']], [['--target', 'live', '--expected-ref', DEV, '--dist', '.']], [['--target', 'dev', '--expected-ref', 'short', '--dist', '.']]])(
    'missing or unknown arguments %j → exit 2, never a default target',
    (args) => expect(node('check-web-build.mjs', args).status).toBe(2),
  );
});
