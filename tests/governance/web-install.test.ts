/**
 * 01b A20: the dev web address can be installed (manifest, icons, standalone) and keeps nothing for
 * offline use: no service worker and no Cache Storage, so an old figure can never be shown as current.
 */
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

const mobile = path.resolve(__dirname, '..', '..', 'apps', 'mobile');
const pub = path.join(mobile, 'public');

type Icon = { src: string; sizes: string; type: string; purpose: string };
const manifest = () =>
  JSON.parse(readFileSync(path.join(pub, 'manifest.json'), 'utf8')) as Record<string, unknown> & { icons: Icon[] };

/** Width and height from a PNG's IHDR chunk. */
function pngSize(file: string): string {
  const b = readFileSync(file);
  expect(b.subarray(1, 4).toString('latin1')).toBe('PNG');
  return `${b.readUInt32BE(16)}x${b.readUInt32BE(20)}`;
}

function* files(dir: string): Generator<string> {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, e.name);
    if (e.isDirectory()) yield* files(full);
    else yield full;
  }
}

describe('A20: installable web app', () => {
  test('manifest: standalone, starts at /, and says it is the dev app', () => {
    const m = manifest();
    expect(m).toMatchObject({ id: '/', start_url: '/', scope: '/', display: 'standalone' });
    expect(String(m.name)).toMatch(/\(dev\)$/);
    expect(String(m.short_name)).toMatch(/dev$/);
  });

  test('icons: 192 and 512 plus a maskable one; every file exists at its stated size', () => {
    const { icons } = manifest();
    expect(icons.filter((i) => i.purpose === 'any').map((i) => i.sizes)).toEqual(expect.arrayContaining(['192x192', '512x512']));
    expect(icons.some((i) => i.purpose === 'maskable')).toBe(true);
    for (const i of icons) expect(pngSize(path.join(pub, i.src))).toBe(i.sizes);
  });

  // 08 W4: the page comes from app/+html.tsx (static output); a public/index.html would win over it.
  test('the web page links the manifest and the iPhone icon, and keeps the app and Expo’s own tags', () => {
    expect(existsSync(path.join(pub, 'index.html'))).toBe(false);
    const html = readFileSync(path.join(mobile, 'app', '+html.tsx'), 'utf8');
    expect(html).toContain('<link rel="manifest" href="/manifest.json" />');
    expect(html).toContain('<link rel="apple-touch-icon" href="/icons/apple-touch-icon.png" />');
    expect(html).toContain('<title>AI Business Advisor</title>');
    for (const part of ['{children}', '{headNodes}', '{bodyNodes}']) expect(html).toContain(part);
    expect(existsSync(path.join(pub, 'icons', 'apple-touch-icon.png'))).toBe(true);
  });

  test('08 W4: the web app refuses to be shown inside another site (response header, static output)', () => {
    const { expo } = JSON.parse(readFileSync(path.join(mobile, 'app.json'), 'utf8')) as {
      expo: { web: { output: string }; plugins: (string | [string, { headers?: Record<string, string> }])[] };
    };
    expect(expo.web.output).toBe('static'); // `single` writes no headers
    const router = expo.plugins.find((p) => Array.isArray(p) && p[0] === 'expo-router');
    expect(router?.[1]).toMatchObject({
      headers: { 'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' },
    });
  });

  // Expo's host sends X-Frame-Options: DENY as `frame-ancestors 'none'` (seen live on dev, 2027-01-01).
  test('08 W4: the dev deploy accepts either header that refuses embedding, and nothing weaker', () => {
    const deploy = readFileSync(path.join(mobile, '..', '..', '.github', 'workflows', 'deploy-dev.yml'), 'utf8');
    const pattern = /grep -qiE "(\^x-frame-options[^"]+)"/.exec(deploy)?.[1];
    expect(pattern).toBeDefined();
    const refuses = new RegExp(pattern!, 'im');
    for (const h of ['X-Frame-Options: DENY', "content-security-policy: frame-ancestors 'none'", "Content-Security-Policy: default-src 'self'; frame-ancestors 'none'"]) expect(h).toMatch(refuses);
    for (const h of ['x-frame-options: SAMEORIGIN', "content-security-policy: frame-ancestors 'self'", "content-security-policy: default-src 'none'", 'content-type: text/html']) expect(h).not.toMatch(refuses);
  });

  test('nothing is kept for offline use: no service worker and no Cache Storage', () => {
    const sources = ['public', 'src', 'app'].flatMap((d) => [...files(path.join(mobile, d))]).concat(path.join(mobile, 'index.ts'));
    const hits = sources
      .filter((f) => /\.(tsx?|jsx?|mjs|html)$/.test(f) && !/\.test\.tsx?$/.test(f))
      .filter((f) => /serviceWorker|workbox|\bcaches\.(open|match)\b/.test(readFileSync(f, 'utf8')));
    expect(hits).toEqual([]);
    const pkg = JSON.parse(readFileSync(path.join(mobile, 'package.json'), 'utf8')) as Record<string, object>;
    expect(Object.keys({ ...pkg.dependencies, ...pkg.devDependencies }).filter((d) => /workbox|service-?worker|pwa/.test(d))).toEqual([]);
  });
});
