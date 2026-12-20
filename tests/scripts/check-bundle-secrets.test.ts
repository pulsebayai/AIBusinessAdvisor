/**
 * AC-25 (NFR-Sec): the bundle secret check fails a build whose output holds a
 * server-side key marker. Script under test: `node scripts/check-bundle-secrets.mjs <dir>`.
 * Contract (plan step 1): exit 0 on a clean dir; exit 1 on any
 * `service_role` | `SERVICE_ROLE` | `sb_secret_` match, with stderr naming the offending file.
 * Wiring into `npm run build` is proved by the step-12b build canary, not here.
 */
import { spawnSync, type SpawnSyncReturns } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'check-bundle-secrets.mjs');

let distDir: string;

function writeDistFile(relPath: string, content: string): string {
  const full = path.join(distDir, relPath);
  mkdirSync(path.dirname(full), { recursive: true });
  writeFileSync(full, content, 'utf8');
  return full;
}

function runCheck(dir: string): SpawnSyncReturns<string> {
  return spawnSync(process.execPath, [script, dir], {
    cwd: repoRoot,
    encoding: 'utf8',
    timeout: 20_000,
  });
}

/** A clean, bundle-shaped tree: nested JS, HTML and a source map. */
function writeCleanBundle(): void {
  writeDistFile('index.html', '<!doctype html><html><body><div id="root"></div></body></html>');
  writeDistFile(
    '_expo/static/js/web/entry-clean0001.js',
    'const url="http://127.0.0.1:54321";const key=process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY;export{url,key};',
  );
  writeDistFile('_expo/static/js/web/entry-clean0001.js.map', '{"version":3,"sources":["app.tsx"],"mappings":""}');
  writeDistFile('assets/notes.txt', 'role: owner; publishable key only');
}

beforeEach(() => {
  distDir = mkdtempSync(path.join(tmpdir(), 'aiba-dist-'));
});

afterEach(() => {
  rmSync(distDir, { recursive: true, force: true });
});

describe('check-bundle-secrets (AC-25)', () => {
  test('clean dist dir → exit 0', () => {
    writeCleanBundle();
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
  });

  const markers: { marker: string; file: string }[] = [
    { marker: 'service_role', file: '_expo/static/js/web/leak-lower-a1b2c3.js' },
    { marker: 'SERVICE_ROLE', file: '_expo/static/js/android/leak-upper-d4e5f6.hbc' },
    { marker: 'sb_secret_', file: 'assets/deep/nested/leak-sbsecret-g7h8i9.json' },
  ];

  test.each(markers)('file containing "$marker" → exit 1 and stderr names the file', ({ marker, file }) => {
    writeCleanBundle();
    // Synthetic marker only (public repo): no real key material.
    writeDistFile(file, `var cfg={k:"${marker}PLACEHOLDER_NOT_A_KEY"};`);
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    // A bare exit 1 (e.g. a missing script) must not count: stderr must name the offending file.
    expect(res.stderr).toContain(path.basename(file));
    // ...and must not blame the clean files.
    expect(res.stderr).not.toContain('entry-clean0001.js');
  });
});
