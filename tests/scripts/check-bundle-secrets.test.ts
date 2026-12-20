/**
 * AC-25 (NFR-Sec): the bundle secret check fails a build whose output holds a
 * server-side key marker. Script under test: `node scripts/check-bundle-secrets.mjs <dir>`.
 * Contract (plan step 1): exit 0 on a clean dir; exit 1 on any
 * `service_role` | `SERVICE_ROLE` | `sb_secret_` match, with stderr naming the offending file.
 * Wiring into `npm run build` is proved by the step-12b build canary, not here.
 * A6: `sb_secret_` counts only with ≥ 16 key chars after it (the bare prefix is a library literal).
 * A7: a JWT whose decoded payload role is `service_role` fails, `anon` passes; stderr never holds
 * a matched value beyond its first 10 chars + "…". JWTs are built here at run time, never
 * committed as literals (public repo, push protection); the signature is fake.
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

const b64url = (v: unknown): string => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');

/** header.payload.fake-signature, built at test run time. */
function buildJwt(payload: Record<string, unknown>): string {
  return `${b64url({ alg: 'HS256', typ: 'JWT' })}.${b64url(payload)}.c2lnbmF0dXJl`;
}

const JWT_FILE = '_expo/static/js/web/entry-jwt-k1l2m3.js';

describe('check-bundle-secrets: A6 sb_secret threshold', () => {
  test('bare "sb_secret_" prefix (library literal) → exit 0', () => {
    writeCleanBundle();
    writeDistFile(JWT_FILE, 'if(k.startsWith("sb_secret_")){throw new Error("x")}');
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
  });

  test('sb_secret_ + 16 key chars → exit 1', () => {
    writeCleanBundle();
    writeDistFile(JWT_FILE, `var k="sb_secret_${'Q'.repeat(16)}";`);
    const res = runCheck(distDir);
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(JWT_FILE));
  });
});

describe('check-bundle-secrets: A7 service-role JWT and redacted output', () => {
  test('service-role JWT → exit 1, names file + type, prints only the first 10 chars', () => {
    const token = buildJwt({ iss: 'supabase-demo', role: 'service_role', exp: 1983812996 });
    const payloadSeg = token.split('.')[1];
    writeCleanBundle();
    writeDistFile(JWT_FILE, `var k="${token}";`);
    const res = runCheck(distDir);
    const out = res.stdout + res.stderr;
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(JWT_FILE));
    expect(res.stderr).toContain('service_role_jwt');
    expect(res.stderr).toContain(`"${token.slice(0, 10)}…"`);
    expect(out).not.toContain(token);
    expect(out).not.toContain(payloadSeg);
    expect(out).not.toContain(token.slice(0, 11));
    expect(out.replace(/service_role_jwt/g, '')).not.toContain('service_role');
  });

  test('anon JWT (public key, expected in the bundle) → exit 0', () => {
    writeCleanBundle();
    writeDistFile(JWT_FILE, `var k="${buildJwt({ iss: 'supabase-demo', role: 'anon', exp: 1983812996 })}";`);
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
  });

  test('JWT-shaped string whose payload is not JSON → exit 0', () => {
    writeCleanBundle();
    writeDistFile(JWT_FILE, 'var k="eyJabc.eyJabc.def";');
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
  });

  test('31-char sb_secret key → exit 1, key chars after the prefix never printed', () => {
    const keyBody = 'Zx9Kq2Wm7Pv4Tn8Rb5Hc1Jd6Lf3Gs0Y'; // synthetic, 31 chars
    writeCleanBundle();
    writeDistFile(JWT_FILE, `var k="sb_secret_${keyBody}";`);
    const res = runCheck(distDir);
    const out = res.stdout + res.stderr;
    expect(res.status).toBe(1);
    expect(res.stderr).toContain('sb_secret marker "sb_secret_…"');
    expect(out).not.toContain(keyBody.slice(0, 4));
  });

  test('literal service_role → prints "service_ro…" only', () => {
    writeCleanBundle();
    writeDistFile(JWT_FILE, 'var cfg={k:"service_role_PLACEHOLDER"};');
    const res = runCheck(distDir);
    const out = res.stdout + res.stderr;
    expect(res.status).toBe(1);
    expect(res.stderr).toContain('literal marker "service_ro…"');
    expect(out).not.toContain('service_role');
    expect(out).not.toContain('PLACEHOLDER');
  });
});

/**
 * 01b AC-29: marker type `sentry_token` = /sntry[su]_[A-Za-z0-9_+/=-]{20,}/ (org `sntrys_` and user
 * `sntryu_` tokens), same redacted output as A7 (type + first 10 chars + "…"). The DSN is public by
 * design and stays allowed. Tokens are built here at run time, never committed as literals.
 */
describe('check-bundle-secrets: 01b AC-29 sentry_token', () => {
  const SENTRY_FILE = '_expo/static/js/web/entry-sentry-n4o5p6.js';
  const token = (kind: 's' | 'u') => `${['sntry', kind].join('')}_${'eyJpYXQiOjE3'}${'Ab9_+/='.repeat(5)}Xy`;

  test.each(['s', 'u'] as const)('sntry%s_ token → exit 1, names file + type, never the token', (kind) => {
    const t = token(kind);
    writeCleanBundle();
    writeDistFile(SENTRY_FILE, `var cfg={authToken:"${t}"};`);
    const res = runCheck(distDir);
    const out = res.stdout + res.stderr;
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(SENTRY_FILE));
    expect(res.stderr).toContain('sentry_token');
    expect(out).not.toContain(t);
    expect(out).not.toContain(t.slice(0, 11));
  });

  test('short sntrys_ prefix (< 20 chars after it) → exit 0', () => {
    writeCleanBundle();
    writeDistFile(SENTRY_FILE, `var p="${['sntry', 's'].join('')}_";var q="${['sntry', 's'].join('')}_abc";`);
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
  });

  test('a Sentry DSN (public by design) → exit 0', () => {
    writeCleanBundle();
    writeDistFile(
      SENTRY_FILE,
      'var dsn="https://0123456789abcdef0123456789abcdef@o0.ingest.de.sentry.example.invalid/0";',
    );
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
  });
});

/**
 * 01b A5 (spec Amendments A5): Hermes bytecode (`.hbc`, detected by the 8-byte Hermes magic, not by
 * name) is scanned per string-table entry from `hermesc -b -dump-bytecode`, not on the packed raw
 * bytes, because Hermes stores strings back to back (`"sb_secret_"` + `INTERNAL_…` reads as a key).
 * Fixtures are compiled here at run time with the project's pinned hermesc, resolved the same way
 * the script must (apps/mobile → react-native → hermes-compiler). Keys are built at run time and are
 * synthetic (real shape: 22 base64url + `_` + 8). If hermesc cannot be resolved the suite fails.
 */
describe('check-bundle-secrets: 01b A5 Hermes', () => {
  /* eslint-disable @typescript-eslint/no-require-imports */
  const { createRequire } = require('node:module') as typeof import('node:module');
  const { randomBytes } = require('node:crypto') as typeof import('node:crypto');
  const { readFileSync } = require('node:fs') as typeof import('node:fs');
  /* eslint-enable @typescript-eslint/no-require-imports */

  const HERMES_MAGIC = Buffer.from([0xc6, 0x1f, 0xbc, 0x03, 0xc1, 0x03, 0x19, 0x1f]);
  const HBC_FILE = '_expo/static/js/android/entry-a5hermes0001.hbc';
  const SB = ['sb', 'secret', ''].join('_'); // "sb_secret_"

  function resolveHermesc(): string {
    const fromMobile = createRequire(path.join(repoRoot, 'apps', 'mobile', 'package.json'));
    const rnPkg = fromMobile.resolve('react-native/package.json');
    const hcPkg = createRequire(rnPkg).resolve('hermes-compiler/package.json');
    const bin =
      process.platform === 'darwin'
        ? 'osx-bin/hermesc'
        : process.platform === 'win32'
          ? 'win64-bin/hermesc.exe'
          : 'linux64-bin/hermesc';
    return path.join(path.dirname(hcPkg), 'hermesc', bin);
  }

  let srcDir: string;
  beforeEach(() => {
    srcDir = mkdtempSync(path.join(tmpdir(), 'aiba-hermes-src-'));
  });
  afterEach(() => {
    rmSync(srcDir, { recursive: true, force: true });
  });

  /** Compiles JS (written outside dist) to `<dist>/<HBC_FILE>`; returns the raw bytes. */
  function compileHbc(js: string): Buffer {
    const src = path.join(srcDir, 'entry.js');
    writeFileSync(src, js, 'utf8');
    const out = path.join(distDir, HBC_FILE);
    mkdirSync(path.dirname(out), { recursive: true });
    const res = spawnSync(resolveHermesc(), ['-emit-binary', '-O', '-out', out, src], {
      encoding: 'utf8',
      timeout: 60_000,
    });
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(0);
    const bytes = readFileSync(out);
    // Fixture sanity: the compiled file really is Hermes bytecode.
    expect(bytes.subarray(0, 8).equals(HERMES_MAGIC)).toBe(true);
    return bytes;
  }

  /** Synthetic key body, real shape: 22 base64url + "_" + 8 base64url; fixed 4-char head. */
  function keyBody(): string {
    const rnd = (n: number) => randomBytes(n).toString('base64url').replace(/-/g, 'x').slice(0, n);
    return `Zq7X${rnd(18)}_${rnd(8)}`;
  }

  const OTHER_CODE =
    'var t=globalThis.t||"";var ok=t.startsWith("https://");var cfg={INTERNAL_instrumentRequestInterface:1,retries:3};';

  test('(1) packing false positive: "sb_secret_" literal next to INTERNAL_… identifier → exit 0', () => {
    const raw = compileHbc(
      `var k=globalThis.k||"";var a=k.startsWith("${SB}");var b={INTERNAL_instrumentRequestInterface:1};print(a,b);`,
    );
    // Precondition (not vacuous): the packed raw bytes do look like a key to the A6 regex.
    expect(raw.toString('latin1')).toMatch(/sb_secret_[A-Za-z0-9_-]{16,}/);
    writeCleanBundle();
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.stderr).toBe('');
    expect(res.status).toBe(0);
  });

  test('(2) real-shaped key in its own string among other strings → exit 1, redacted', () => {
    const body = keyBody();
    compileHbc(`${OTHER_CODE}var k="${SB}${body}";var m="hello world";print(ok,cfg,k,m);`);
    writeCleanBundle();
    const res = runCheck(distDir);
    const out = res.stdout + res.stderr;
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('sb_secret marker "sb_secret_…"');
    expect(out).not.toContain(body.slice(0, 4));
    expect(out).not.toContain(body);
  });

  test('(3) key mid-string → exit 1', () => {
    const body = keyBody();
    compileHbc(`${OTHER_CODE}var k="auth ${SB}${body} end";print(ok,cfg,k);`);
    writeCleanBundle();
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('sb_secret marker');
    expect(res.stdout + res.stderr).not.toContain(body.slice(0, 4));
  });

  test('(4) key inside a UTF-16 string → exit 1 (A5 new catch)', () => {
    const body = keyBody();
    const raw = compileHbc(`${OTHER_CODE}var k="\\u{1F511} ${SB}${body}";print(ok,cfg,k);`);
    // Precondition: the key is stored as UTF-16LE, so it is not visible as latin1 text.
    expect(raw.toString('latin1')).not.toContain(`${SB}${body}`);
    writeCleanBundle();
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('sb_secret marker');
    expect(res.stdout + res.stderr).not.toContain(body.slice(0, 4));
  });

  test('(5) sb_secret_ + 16 × "Q" in a Hermes string → exit 1 (A6 threshold kept)', () => {
    compileHbc(`${OTHER_CODE}var k="${SB}${'Q'.repeat(16)}";print(ok,cfg,k);`);
    writeCleanBundle();
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('sb_secret marker');
  });

  test('(6) key used as an object property name (identifier table) → exit 1', () => {
    const body = keyBody();
    compileHbc(`${OTHER_CODE}var o={};o.${SB}${body}=1;print(ok,cfg,o);`);
    writeCleanBundle();
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('sb_secret marker');
  });

  describe('(7) other marker types inside Hermes strings', () => {
    test('service_role literal → exit 1, literal type', () => {
      compileHbc(`${OTHER_CODE}var r="${['service', 'role'].join('_')}";print(ok,cfg,r);`);
      writeCleanBundle();
      const res = runCheck(distDir);
      expect(res.error).toBeUndefined();
      expect(res.status).toBe(1);
      expect(res.stderr).toContain(path.basename(HBC_FILE));
      expect(res.stderr).toContain('literal marker');
    });

    test('service-role JWT → exit 1, service_role_jwt type, token not printed', () => {
      const token = buildJwt({ iss: 'supabase-demo', role: ['service', 'role'].join('_'), exp: 1983812996 });
      compileHbc(`${OTHER_CODE}var j="${token}";print(ok,cfg,j);`);
      writeCleanBundle();
      const res = runCheck(distDir);
      const out = res.stdout + res.stderr;
      expect(res.error).toBeUndefined();
      expect(res.status).toBe(1);
      expect(res.stderr).toContain(path.basename(HBC_FILE));
      expect(res.stderr).toContain('service_role_jwt');
      expect(out).not.toContain(token);
      expect(out).not.toContain(token.slice(0, 11));
    });

    test('sntrys_ token → exit 1, sentry_token type, token not printed', () => {
      const t = `${['sntry', 's'].join('')}_eyJpYXQiOjE3${'Ab9_+/='.repeat(5)}Xy`;
      compileHbc(`${OTHER_CODE}var s="${t}";print(ok,cfg,s);`);
      writeCleanBundle();
      const res = runCheck(distDir);
      const out = res.stdout + res.stderr;
      expect(res.error).toBeUndefined();
      expect(res.status).toBe(1);
      expect(res.stderr).toContain(path.basename(HBC_FILE));
      expect(res.stderr).toContain('sentry_token');
      expect(out).not.toContain(t);
      expect(out).not.toContain(t.slice(0, 11));
    });

    test('anon JWT (public) → exit 0', () => {
      const token = buildJwt({ iss: 'supabase-demo', role: 'anon', exp: 1983812996 });
      compileHbc(`${OTHER_CODE}var j="${token}";print(ok,cfg,j);`);
      writeCleanBundle();
      const res = runCheck(distDir);
      expect(res.error).toBeUndefined();
      expect(res.stderr).toBe('');
      expect(res.status).toBe(0);
    });
  });

  test('(8) Hermes magic followed by garbage → exit 1, fails closed', () => {
    writeCleanBundle();
    const full = path.join(distDir, HBC_FILE);
    mkdirSync(path.dirname(full), { recursive: true });
    writeFileSync(full, Buffer.concat([HERMES_MAGIC, Buffer.from('not hermes bytecode at all '.repeat(8), 'latin1')]));
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('cannot read Hermes string table');
  });

  test('(9) .hbc-named text file without the magic → raw scan, 16-char key → exit 1', () => {
    writeCleanBundle();
    writeDistFile(HBC_FILE, `var k="${SB}${'Q'.repeat(16)}";`);
    const res = runCheck(distDir);
    expect(res.error).toBeUndefined();
    expect(res.status).toBe(1);
    expect(res.stderr).toContain(path.basename(HBC_FILE));
    expect(res.stderr).toContain('sb_secret marker');
  });
});
