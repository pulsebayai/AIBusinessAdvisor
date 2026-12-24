/**
 * Spec 01b A17 F2 (R4–R6, A17-T3): Sentry is initialised before any other app module evaluates.
 * - `apps/mobile/package.json` `main` = `index.ts`.
 * - `apps/mobile/index.ts`: imports exactly `./src/lib/sentryInit` then `expo-router/entry`
 *   (comments ignored) and has no other statements.
 * - `apps/mobile/src/lib/sentryInit.ts`: imports exactly `./sentry` and calls `initSentry()`.
 * - `apps/mobile/app/_layout.tsx`: no `initSentry(` call; `Sentry.wrap(` kept.
 * - `sentry.ts` / `scrub.ts`: relative imports stay within `./scrub` (no path to supabase/session).
 * Static source checks; each file is checked with existsSync before it is read.
 */
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const mobile = path.join(repoRoot, 'apps', 'mobile');

function read(file: string): string {
  expect({ file: path.relative(repoRoot, file), exists: existsSync(file) }).toEqual({
    file: path.relative(repoRoot, file),
    exists: true,
  });
  return readFileSync(file, 'utf8');
}

/** Source with block and line comments removed (string contents in these files hold no `//`). */
function stripComments(src: string): string {
  return src.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:])\/\/.*$/gm, '$1');
}

/** Import specifiers in source order: `import x from 'a'`, `import 'a'`, `import type … from 'a'`. */
function importSpecifiers(src: string): string[] {
  const code = stripComments(src);
  const out: string[] = [];
  const re = /\bimport\s+(?:type\s+)?(?:[\s\S]*?\sfrom\s+)?['"]([^'"]+)['"]/g;
  for (let m = re.exec(code); m; m = re.exec(code)) out.push(m[1]);
  const req = /\brequire\(\s*['"]([^'"]+)['"]\s*\)/g;
  for (let m = req.exec(code); m; m = req.exec(code)) out.push(m[1]);
  return out;
}

describe('A17 R5: apps/mobile entry is index.ts', () => {
  test('package.json main is index.ts', () => {
    const pkg = JSON.parse(read(path.join(mobile, 'package.json'))) as { main?: string };
    expect(pkg.main).toBe('index.ts');
  });

  test('index.ts imports ./src/lib/sentryInit then expo-router/entry and nothing else', () => {
    const src = read(path.join(mobile, 'index.ts'));
    expect(importSpecifiers(src)).toEqual(['./src/lib/sentryInit', 'expo-router/entry']);
    const statements = stripComments(src)
      .split(/[;\n]/)
      .map((l) => l.trim())
      .filter((l) => l !== '');
    expect(statements).toEqual(["import './src/lib/sentryInit'", "import 'expo-router/entry'"]);
  });
});

describe('A17 R4: src/lib/sentryInit.ts', () => {
  const file = path.join(mobile, 'src', 'lib', 'sentryInit.ts');

  test('imports exactly ./sentry', () => {
    expect(importSpecifiers(read(file))).toEqual(['./sentry']);
  });

  test('calls initSentry() with no arguments and exports nothing', () => {
    const code = stripComments(read(file));
    expect(code).toMatch(/^\s*initSentry\(\);?\s*$/m);
    expect(code.match(/initSentry\(/g) ?? []).toHaveLength(1);
    expect(code).not.toMatch(/\bexport\b/);
  });
});

describe('A17 R6: app/_layout.tsx no longer initialises Sentry', () => {
  const file = path.join(mobile, 'app', '_layout.tsx');

  test('no initSentry( call or import; Sentry.wrap( kept', () => {
    const src = read(file);
    expect(stripComments(src)).not.toMatch(/initSentry\(/);
    expect(importSpecifiers(src)).not.toContain('../src/lib/sentry');
    expect(src).toMatch(/Sentry\.wrap\(/);
  });
});

describe('A17 R4: sentry.ts and scrub.ts never reach supabase/session', () => {
  test.each(['sentry.ts', 'scrub.ts'])('%s relative imports ⊆ {./scrub}', (name) => {
    const rel = importSpecifiers(read(path.join(mobile, 'src', 'lib', name))).filter((s) => s.startsWith('.'));
    expect(rel.filter((s) => s !== './scrub')).toEqual([]);
  });
});
