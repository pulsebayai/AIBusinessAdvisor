/**
 * 01b AC-6 (unit): `scripts/eas-fingerprint-gate.mjs`.
 * Contract (plan step 8): `export function decide(current: string, listJson: string): { build: boolean, reason: string }`
 * - `current` = the current Android fingerprint hash (`npx expo-updates fingerprint:generate --platform android`);
 * - `listJson` = raw stdout of `eas build:list --profile dev --platform android --status finished --limit 1 --json --non-interactive`
 *   (an array, newest first; the build's fingerprint is `fingerprintHash` [Likely field name, confirmed on the first deploy]).
 * Equal → `build: false`. Different, no build yet, unreadable JSON, not an array, a build without a
 * fingerprint, or an empty current hash → `build: true` (fail-safe towards a fresh build, never towards a skipped one).
 * The CLI (writes `build=<true|false>` to `$GITHUB_OUTPUT`) runs only when executed directly; importing does nothing.
 * Fixtures `fixtures/eas/*` are synthetic (hashes, ids, URLs).
 */
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'eas-fingerprint-gate.mjs');
const fixture = (name: string) => readFileSync(path.join(repoRoot, 'fixtures', 'eas', name), 'utf8');
const CURRENT = fixture('current-fingerprint.txt').trim();

type Decision = { build: boolean; reason: string };

function decide(current: string, listJson: string): Decision {
  const res = callExport(script, 'decide', [current, listJson]);
  if (!res.ok) throw new Error(`decide failed: ${res.error}`);
  return res.value as Decision;
}

const oneLine = (d: Decision) => {
  expect(typeof d.reason).toBe('string');
  expect(d.reason.trim()).not.toBe('');
  expect(d.reason).not.toMatch(/\n/);
};

describe('decide(current, listJson) (AC-6)', () => {
  test('equal fingerprint → build: false', () => {
    const d = decide(CURRENT, fixture('build-list-match.json'));
    expect(d.build).toBe(false);
    oneLine(d);
  });

  test('different fingerprint → build: true', () => {
    const d = decide(CURRENT, fixture('build-list-differ.json'));
    expect(d.build).toBe(true);
    oneLine(d);
  });

  test('no finished dev build yet (empty list) → build: true', () => {
    const d = decide(CURRENT, fixture('build-list-empty.json'));
    expect(d.build).toBe(true);
    oneLine(d);
  });

  test('unreadable JSON → build: true (even though the text holds the current hash)', () => {
    const broken = fixture('build-list-broken.txt');
    expect(broken).toContain(CURRENT); // precondition: a text search would wrongly say "equal"
    const d = decide(CURRENT, broken);
    expect(d.build).toBe(true);
    oneLine(d);
  });

  test.each([
    ['empty output', ''],
    ['an object instead of an array', JSON.stringify({ fingerprintHash: CURRENT })],
    ['null', 'null'],
    ['a build without a fingerprint', JSON.stringify([{ id: '44444444-4444-4444-8444-444444444444', status: 'FINISHED' }])],
    ['a non-string fingerprint', JSON.stringify([{ fingerprintHash: 42 }])],
  ])('%s → build: true', (_n, list) => {
    expect(decide(CURRENT, list).build).toBe(true);
  });

  test('empty or blank current fingerprint → build: true, even against a build with an empty hash', () => {
    expect(decide('', fixture('build-list-match.json')).build).toBe(true);
    expect(decide('   ', JSON.stringify([{ fingerprintHash: '   ' }])).build).toBe(true);
    expect(decide('', JSON.stringify([{ fingerprintHash: '' }])).build).toBe(true);
  });

  test('comparison is exact (a prefix or different case is not equal)', () => {
    expect(decide(CURRENT.slice(0, 20), fixture('build-list-match.json')).build).toBe(true);
    expect(decide(CURRENT.toUpperCase(), fixture('build-list-match.json')).build).toBe(true);
  });

  test('surrounding whitespace on the current hash is ignored (CLI output ends with a newline)', () => {
    expect(decide(`${CURRENT}\n`, fixture('build-list-match.json')).build).toBe(false);
  });
});

describe('module import has no side effects (AC-6)', () => {
  test('importing the script writes nothing to $GITHUB_OUTPUT and runs no CLI', () => {
    const dir = mkdtempSync(path.join(tmpdir(), 'fp-gate-'));
    const out = path.join(dir, 'out.txt');
    writeFileSync(out, '');
    try {
      const res = spawnSync(
        process.execPath,
        ['--input-type=module', '-e', `await import(${JSON.stringify(new URL(`file://${script}`).href)}); console.log('imported');`],
        { encoding: 'utf8', timeout: 20_000, env: { PATH: process.env.PATH ?? '', GITHUB_OUTPUT: out } },
      );
      expect(res.stdout.trim()).toBe('imported');
      expect(res.status).toBe(0);
      expect(readFileSync(out, 'utf8')).toBe('');
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

// ================================================================== 01b A18 (follow-up F5): the real EAS field
// `eas build:list --json` prints the GraphQL BuildFragment: the fingerprint is `fingerprint { id hash }`;
// there is no top-level `fingerprintHash`. Legacy `fingerprintHash` stays a fallback only when
// `fingerprint.hash` is absent (AC-6 fixtures above keep their meaning). Values are synthetic.
describe('A18: decide() reads fingerprint.hash (BuildFragment shape)', () => {
  const ID = '55555555-5555-4555-8555-555555555555';
  const OTHER = '0123456789abcdef0123456789abcdef01234567';
  const build = (extra: Record<string, unknown>) => JSON.stringify([{ id: ID, status: 'FINISHED', ...extra }]);

  test('(i) fingerprint.hash equal to the current hash → build: false', () => {
    expect(OTHER).not.toBe(CURRENT); // precondition
    const d = decide(CURRENT, build({ fingerprint: { id: 'fp-1', hash: CURRENT } }));
    expect(d.build).toBe(false);
    oneLine(d);
  });

  test('(ii) fingerprint.hash different → build: true', () => {
    const d = decide(CURRENT, build({ fingerprint: { id: 'fp-1', hash: OTHER } }));
    expect(d.build).toBe(true);
    oneLine(d);
  });

  test.each([
    ['fingerprint: null', { fingerprint: null }],
    ['fingerprint: {}', { fingerprint: {} }],
    ['blank fingerprint.hash', { fingerprint: { id: 'fp-1', hash: '   ' } }],
    ['empty fingerprint.hash', { fingerprint: { id: 'fp-1', hash: '' } }],
    ['non-string fingerprint.hash (number)', { fingerprint: { id: 'fp-1', hash: 42 } }],
    ['non-string fingerprint.hash (object)', { fingerprint: { id: 'fp-1', hash: { value: CURRENT } } }],
  ])('(iii) %s → build: true', (_n, extra) => {
    const d = decide(CURRENT, build(extra));
    expect(d.build).toBe(true);
    oneLine(d);
  });

  test('(iv) fingerprint.hash wins over a different top-level fingerprintHash', () => {
    const d = decide(CURRENT, build({ fingerprint: { id: 'fp-1', hash: CURRENT }, fingerprintHash: OTHER }));
    expect(d.build).toBe(false);
    oneLine(d);
  });
});
