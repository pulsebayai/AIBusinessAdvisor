/**
 * AC-24 (FR-7, NFR-Privacy): fixtures/** hold no GSTIN-, PAN- or Indian-mobile-shaped
 * strings, and every email in them ends in `.test`.
 *
 * Green before code by design (it checks tester-owned data; flagged in plan.md).
 * The positive controls below prove the scanner is not vacuous. Their sample values are
 * built at runtime so this repo never holds a literal ID-shaped string.
 */
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const ROOT = join(__dirname, '..', '..');
const FIXTURES = join(ROOT, 'fixtures');

const PATTERNS: Record<string, RegExp> = {
  gstin: /\d{2}[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z]/g,
  pan: /[A-Z]{5}\d{4}[A-Z]/g,
  // Digit boundaries: a 10-digit run inside a longer number (e.g. a migration
  // timestamp 20261220000100) is not a phone number. Prefixes: `+91`, bare `91`
  // (with or without a space/hyphen) and the domestic trunk `0` (verifier, steps 4–5).
  indianMobile: /(?<!\d)(?:\+?91[\s-]?|0)?[6-9]\d{9}(?!\d)/g,
};

// An address: local part not preceded by ':' or '/' (so URL userinfo such as
// `postgres://user:pw@host` is not read as an email) unless the ':' ends a `mailto:`
// prefix (verifier, steps 4–5), then a dotted domain.
const EMAIL =
  /(?:(?<=mailto:)|(?<![:/\w.%+-]))[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/gi;

type Finding = { kind: string; match: string };

function scanText(text: string): Finding[] {
  const findings: Finding[] = [];
  for (const [kind, re] of Object.entries(PATTERNS)) {
    for (const m of text.matchAll(re)) findings.push({ kind, match: m[0] });
  }
  for (const m of text.matchAll(EMAIL)) {
    if (!m[0].toLowerCase().endsWith('.test')) findings.push({ kind: 'nonTestEmail', match: m[0] });
  }
  return findings;
}

function listFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const p = join(dir, name);
    return statSync(p).isDirectory() ? listFiles(p) : [p];
  });
}

describe('AC-24 scanner positive controls (non-vacuity)', () => {
  const gstin = ['29', 'ABCDE', '1234', 'F', '1Z5'].join('');
  const pan = ['ABCDE', '1234', 'F'].join('');
  const mobile = ['98', '765', '43210'].join('');
  const mobileIntl = ['+91 ', '98', '765', '43210'].join('');
  const realEmail = ['someone', '@', 'example', '.com'].join('');
  const mobile91 = ['91', '98', '765', '43210'].join('');
  const mobile91Spaced = ['91 ', '98', '765', '43210'].join('');
  const mobilePlus91NoSpace = ['+91', '98', '765', '43210'].join('');
  const mobileTrunk0 = ['0', '98', '765', '43210'].join('');

  it.each([
    ['gstin', `gstin: '${gstin}'`],
    ['pan', `pan = "${pan}";`],
    ['indianMobile', `phone ${mobile} here`],
    ['indianMobile', `phone ${mobileIntl}`],
    ['nonTestEmail', `email '${realEmail}'`],
    ['indianMobile', `phone ${mobile91}`],
    ['indianMobile', `phone ${mobile91Spaced}`],
    ['indianMobile', `tel:${mobilePlus91NoSpace}`],
    ['indianMobile', `phone ${mobileTrunk0}`],
    ['nonTestEmail', `<a href="mailto:${realEmail}">`],
    ['nonTestEmail', `MAILTO:${realEmail}`],
  ])('flags a %s-shaped string', (kind, text) => {
    expect(scanText(text).map((f) => f.kind)).toContain(kind);
  });

  it('does not flag synthetic fixture shapes', () => {
    const ok = [
      "'owner@nexa.test'",
      'e2e-123-1@nexa.test',
      "'b0000000-0000-4000-8000-000000000001'",
      "'2026-02-10 10:00:00+05:30'",
      'supabase/migrations/20261220000100_schemas.sql',
      'postgresql://postgres.aaaaaaaaaaaaaaaaaaaa:pw@aws-0-ap-south-1.pooler.supabase.com:6543/postgres',
      'mailto:owner@nexa.test',
      "'a0000000-0000-4000-8000-000000000004'",
    ].join('\n');
    expect(scanText(ok)).toEqual([]);
  });
});

describe('AC-24 fixtures/** scan', () => {
  const files = listFiles(FIXTURES);

  it('scans the Nexa seed and at least one other fixture', () => {
    const rel = files.map((f) => relative(ROOT, f).split('\\').join('/'));
    expect(rel).toContain('fixtures/nexa/seed.sql');
    expect(rel.length).toBeGreaterThan(1);
  });

  it('finds no GSTIN, PAN, Indian mobile or non-.test email in fixtures/**', () => {
    const hits = files.flatMap((f) =>
      scanText(readFileSync(f, 'utf8')).map((h) => `${relative(ROOT, f)}: ${h.kind} ${h.match}`),
    );
    expect(hits).toEqual([]);
  });

  it('the Nexa seed uses only .test emails and names all four fixture users', () => {
    const seed = readFileSync(join(FIXTURES, 'nexa', 'seed.sql'), 'utf8');
    const emails = [...seed.matchAll(EMAIL)].map((m) => m[0]);
    expect(new Set(emails)).toEqual(
      new Set(['owner@nexa.test', 'other@nexa.test', 'multi@nexa.test', 'nomember@nexa.test']),
    );
  });
});
