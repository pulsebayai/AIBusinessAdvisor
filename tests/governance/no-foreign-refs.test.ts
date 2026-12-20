/**
 * 01b AC-38: the tracked tree (`git ls-files`, minus `node_modules`) holds no Supabase project ref
 * other than the dev ref. Refs are found with the production gate's own `REF_PATTERNS`, read
 * from `.claude/hooks/production-gate.mjs` source text (importing the hook would run it; the
 * hook exports nothing, and this test needs no new export).
 *
 * Allowed: the dev ref in `.claude/hooks/refs.json`, and the synthetic placeholders the repo
 * uses in fixtures (one letter × 20, e.g. `aaaaaaaaaaaaaaaaaaaa`; same rule as
 * `tests/hooks/production-gate.test.ts`). Anything else fails with file + ref.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const hookFile = path.join(repoRoot, '.claude', 'hooks', 'production-gate.mjs');
const refsFile = path.join(repoRoot, '.claude', 'hooks', 'refs.json');

/** Extracts `const REF_PATTERNS = [ ... ];` from the hook and evaluates the regex literals. */
function loadRefPatterns(): RegExp[] {
  const src = readFileSync(hookFile, 'utf8');
  const m = /const REF_PATTERNS = (\[[\s\S]*?\n\]);/.exec(src);
  if (!m) throw new Error('REF_PATTERNS not found in production-gate.mjs');
  // Source is the repo's own hook (trusted); it holds only regex literals and comments.
  const patterns = new Function(`return ${m[1]};`)() as unknown;
  if (!Array.isArray(patterns) || patterns.length === 0 || !patterns.every((p) => p instanceof RegExp)) {
    throw new Error('REF_PATTERNS is not a non-empty array of RegExp');
  }
  return patterns as RegExp[];
}

function trackedFiles(): string[] {
  const res = spawnSync('git', ['ls-files', '-z'], { cwd: repoRoot, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  if (res.status !== 0) throw new Error(`git ls-files failed: ${res.stderr}`);
  return res.stdout
    .split('\0')
    .filter((f) => f !== '' && !f.split('/').includes('node_modules'))
    .filter((f) => existsSync(path.join(repoRoot, f)) && statSync(path.join(repoRoot, f)).isFile());
}

const isSynthetic = (ref: string) => /^([a-z])\1{19}$/.test(ref);

describe('no foreign Supabase refs in the tracked tree (01b AC-38)', () => {
  const devRefs = new Set<string>((JSON.parse(readFileSync(refsFile, 'utf8')) as { dev: string[] }).dev);
  const patterns = loadRefPatterns();

  test('REF_PATTERNS is read from the hook (sanity: matches a pooler user and a project host)', () => {
    const hits = (text: string) =>
      patterns.flatMap((re) => [...text.matchAll(new RegExp(re.source, re.flags.includes('g') ? re.flags : `${re.flags}g`))].map((x) => x[1]));
    expect(hits('postgres.bbbbbbbbbbbbbbbbbbbb:x@host')).toContain('bbbbbbbbbbbbbbbbbbbb');
    expect(hits('https://cccccccccccccccccccc.supabase.co')).toContain('cccccccccccccccccccc');
  });

  test('every ref found is the dev ref or a synthetic placeholder', () => {
    const files = trackedFiles();
    expect(files.length).toBeGreaterThan(0);
    const foreign: { file: string; ref: string }[] = [];
    for (const f of files) {
      const text = readFileSync(path.join(repoRoot, f), 'utf8');
      for (const re of patterns) {
        const g = new RegExp(re.source, re.flags.includes('g') ? re.flags : `${re.flags}g`);
        for (const m of text.matchAll(g)) {
          const ref = m[1];
          if (ref && !devRefs.has(ref) && !isSynthetic(ref.toLowerCase())) foreign.push({ file: f, ref });
        }
      }
    }
    expect(foreign).toEqual([]);
  });
});
