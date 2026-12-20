/**
 * 01b AC-32: `sdlc/releases/README.md` and `_template.md`.
 * README sections (headings): Record layout, How to copy evidence, Retention, Environments (GitHub
 * configuration, names only), Prod smoke, Purge, What stays manual. `_template.md` gains a
 * hosted-checks table, a link field for `summary.md`, the Maestro (Android) row with environment
 * "not run (01c)" (plan Decisions: Maestro moved to 01c), and keeps the manual list from the intent
 * "Still manual after 01b". Each file is checked with existsSync before it is read.
 */
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const readme = path.join(repoRoot, 'sdlc', 'releases', 'README.md');
const template = path.join(repoRoot, 'sdlc', 'releases', '_template.md');

const headings = (md: string) =>
  md
    .split('\n')
    .filter((l) => /^#{1,6}\s/.test(l))
    .map((l) => l.replace(/^#+\s*/, '').toLowerCase());

describe('sdlc/releases/README.md (AC-32)', () => {
  test('README.md exists', () => {
    expect(existsSync(readme)).toBe(true);
  });

  const text = () => (existsSync(readme) ? readFileSync(readme, 'utf8') : '');

  test.each([
    'record layout',
    'how to copy evidence',
    'retention',
    'environments',
    'prod smoke',
    'purge',
    'what stays manual',
  ])('has a heading containing "%s"', (h) => {
    expect(headings(text()).some((x) => x.includes(h))).toBe(true);
  });

  test('record layout and copy command per AC-32', () => {
    const t = text();
    expect(t).toContain('<Rn>.md');
    expect(t).toContain('<Rn>/evidence/');
    expect(t).toMatch(/gh run download <id> -n regression-summary -D sdlc\/releases\/<Rn>\/evidence\/<yyyy-mm-dd>-<target>-<mode>\//);
  });

  test('retention: Actions 90 days, repo 1 year', () => {
    const t = text();
    expect(t).toMatch(/90 days/);
    expect(t).toMatch(/1 year/);
  });

  test('environments list GitHub configuration names', () => {
    const t = text();
    for (const n of ['SUPABASE_REF', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY', 'SUPABASE_DB_URL', 'SUPABASE_SECRET_KEY']) {
      expect(t).toContain(n);
    }
  });

  test('names only: no key, token or connection-string values', () => {
    const t = text();
    expect(t).not.toMatch(/sb_(publishable|secret)_[A-Za-z0-9_-]{8,}/);
    expect(t).not.toMatch(/eyJ[A-Za-z0-9_-]{10,}\.eyJ/);
    expect(t).not.toMatch(/postgres(ql)?:\/\/[^\s:@/]+:[^\s@<>]+@/);
    expect(t).not.toMatch(/sntry[su]_[A-Za-z0-9_+/=-]{20,}/);
  });
});

// 01b A8 N8: one pending run per concurrency group; a nightly queued behind a deploy on `hosted-dev`
// can be dropped, so "What stays manual" says to check the last nightly and re-dispatch.
describe('sdlc/releases/README.md "What stays manual" (A8 N8)', () => {
  test('mentions hosted-dev and a dropped "pending" run', () => {
    const t = existsSync(readme) ? readFileSync(readme, 'utf8') : '';
    const lines = t.split('\n');
    const start = lines.findIndex((l) => /^#{1,6}\s.*what stays manual/i.test(l));
    expect(start).toBeGreaterThanOrEqual(0);
    const level = (/^#+/.exec(lines[start]) ?? [''])[0].length;
    const endRel = lines.slice(start + 1).findIndex((l) => new RegExp(`^#{1,${level}}\\s`).test(l));
    const section = lines.slice(start + 1, endRel < 0 ? undefined : start + 1 + endRel).join('\n');
    expect(section).toContain('hosted-dev');
    expect(section).toMatch(/pending/i);
  });
});

describe('sdlc/releases/_template.md (AC-32)', () => {
  test('_template.md exists', () => {
    expect(existsSync(template)).toBe(true);
  });

  const text = () => (existsSync(template) ? readFileSync(template, 'utf8') : '');

  test('has a hosted-checks table', () => {
    const t = text();
    const idx = t.split('\n').findIndex((l) => /^#{1,6}\s.*hosted checks/i.test(l));
    expect(idx).toBeGreaterThanOrEqual(0);
    const after = t.split('\n').slice(idx + 1, idx + 8);
    expect(after.some((l) => l.trim().startsWith('|'))).toBe(true);
  });

  test('has a link field for summary.md', () => {
    expect(text()).toContain('summary.md');
  });

  test('Maestro (Android) row says "not run (01c)"', () => {
    const row = text()
      .split('\n')
      .find((l) => /^\|\s*Maestro \(Android\)/.test(l));
    expect(row).toBeDefined();
    expect(row).toContain('not run (01c)');
  });

  test.each([
    /focus ring/i,
    /TalkBack/,
    /VoiceOver/,
    /OTP autofill/i,
    /warm start/i,
    /native back after sign-out/i,
    /iOS/,
  ])('manual checklist keeps %s (intent "Still manual after 01b")', (re) => {
    expect(text()).toMatch(re);
  });
});
