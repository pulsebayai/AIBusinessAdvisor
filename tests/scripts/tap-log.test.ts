/**
 * 01b A10 R2 (plan step 12a): `scripts/hosted/tap-log.mjs` filters raw pgTAP output for the public
 * Actions log of `regression.yml` `db`. Contract (spec A10 R2):
 * - pure export `tapLog(text: string): string[]`; thin CLI reads **stdin**, prints each line, exit 0;
 * - keeps, in input order: `^1\.\.\d+$`; `^(not )?ok \d+\b.*$` (incl. `# SKIP`/`# TODO` reasons);
 *   `^# Looks like you .*$`; psql error lines `^psql:[^:]+:\d+: (ERROR|FATAL|WARNING): .*$`;
 * - drops and counts everything else (pgTAP `#` diagnostics: have/want/Extra records/Missing
 *   records; DETAIL/HINT/CONTEXT/LINE; notices);
 * - in every kept line an email-shaped token not ending in `.test` becomes `<email>`; lines capped
 *   at 200 chars;
 * - last line `tap-log: <k> line(s) shown, <d> diagnostic line(s) withheld`; empty input → the
 *   single line `tap-log: no TAP output`.
 * The fixture `fixtures/tap/hosted-fail.tap` is synthetic (Nexa names) and `.test`-only (AC-24): it holds
 * the placeholder `{{OUTSIDE_EMAIL}}` (3x), replaced at run time by a non-`.test` address built here.
 */
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'tap-log.mjs');
const RAW_FIXTURE = readFileSync(path.join(repoRoot, 'fixtures', 'tap', 'hosted-fail.tap'), 'utf8');
// built at run time so no non-.test address sits in fixtures/** or literally in this file (AC-24 hygiene)
const OUTSIDE = ['someone', '@', 'example', '.com'].join('');
const PLACEHOLDER = '{{OUTSIDE_EMAIL}}';
const FIXTURE = RAW_FIXTURE.split(PLACEHOLDER).join(OUTSIDE);

const KEPT = [
  '1..5',
  'ok 1 - auth.users holds the fixture users',
  'ok 2 # SKIP hosted: dev holds internal testers (D8) and the SES simulator address (D2), not only .test emails',
  'not ok 3 - every auth.users email ends in .test',
  'ok 4 - owner@nexa.test is an owner member of Nexa Electronics (sample)',
  'ok 5 - planted address <email> is not a member',
  'psql:supabase/tests/00_fixture_test.sql:120: ERROR:  duplicate key value violates unique constraint "membership_pkey"',
  '# Looks like you failed 1 test of 5',
];
const LAST = 'tap-log: 8 line(s) shown, 7 diagnostic line(s) withheld';

function tapLog(text: string): string[] {
  const res = callExport(script, 'tapLog', [text]);
  if (!res.ok) throw new Error(`tapLog failed: ${res.error}`);
  return res.value as string[];
}

function cli(stdin: string, args: string[] = []) {
  const res = spawnSync(process.execPath, [script, ...args], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000, input: stdin });
  return { status: res.status, stdout: res.stdout, out: `${res.stdout}${res.stderr}` };
}

describe('tap-log: tapLog() on the hosted-fail fixture', () => {
  test('the fixture carries the outside-address placeholder 3 times and it is injected', () => {
    expect(RAW_FIXTURE.split(PLACEHOLDER).length - 1).toBe(3);
    expect(FIXTURE.split(OUTSIDE).length - 1).toBe(3);
    expect(FIXTURE).not.toContain(PLACEHOLDER);
  });

  test('exact kept lines in input order, then the count line', () => {
    expect(tapLog(FIXTURE)).toEqual([...KEPT, LAST]);
  });

  test('the example.com address is never printed (diagnostics dropped; in a description → <email>)', () => {
    expect(tapLog(FIXTURE).join('\n')).not.toContain(OUTSIDE);
    expect(tapLog(FIXTURE).join('\n')).not.toMatch(/example\.com/);
  });

  test('a .test address is kept as is', () => {
    expect(tapLog(FIXTURE).join('\n')).toContain('owner@nexa.test');
  });

  test('no pgTAP diagnostic or DETAIL line survives', () => {
    const out = tapLog(FIXTURE).join('\n');
    for (const s of ['have:', 'want:', 'Extra records:', 'Missing records:', 'Failed test', 'DETAIL']) expect(out).not.toContain(s);
  });
});

describe('tap-log: line rules', () => {
  test('# TODO reason and "# Looks like you planned" are kept; HINT/CONTEXT/LINE/NOTICE are withheld', () => {
    const text = [
      '1..2',
      'not ok 1 - later # TODO wait for 03',
      'psql:supabase/tests/01_x_test.sql:3: NOTICE:  extension "pgtap" already exists, skipping',
      'HINT:  No function matches the given name.',
      'CONTEXT:  PL/pgSQL function pg_temp.q(text) line 4',
      'LINE 1: select x from y',
      '# Looks like you planned 2 tests but ran 1',
    ].join('\n');
    expect(tapLog(text)).toEqual([
      '1..2',
      'not ok 1 - later # TODO wait for 03',
      '# Looks like you planned 2 tests but ran 1',
      'tap-log: 3 line(s) shown, 4 diagnostic line(s) withheld',
    ]);
  });

  test('psql FATAL and WARNING lines are kept; their non-.test emails redacted', () => {
    const text = [
      `psql:supabase/tests/02_y_test.sql:9: FATAL:  role for ${OUTSIDE} refused`,
      'psql:supabase/tests/02_y_test.sql:10: WARNING:  owner@nexa.test seen',
    ].join('\n');
    expect(tapLog(text)).toEqual([
      'psql:supabase/tests/02_y_test.sql:9: FATAL:  role for <email> refused',
      'psql:supabase/tests/02_y_test.sql:10: WARNING:  owner@nexa.test seen',
      'tap-log: 2 line(s) shown, 0 diagnostic line(s) withheld',
    ]);
  });

  test('an address whose domain only contains ".test" but ends elsewhere is redacted', () => {
    expect(tapLog('ok 1 - a@b.test.example.org and c.d+e@x-y.co.in')).toEqual([
      'ok 1 - <email> and <email>',
      'tap-log: 1 line(s) shown, 0 diagnostic line(s) withheld',
    ]);
  });

  test('"ok" or "1..n" not at line start, or with trailing text after the plan, is withheld', () => {
    const text = ['#  ok 7 - inside a diagnostic', '  ok 8 - indented', '1..3 extra', 'okay 9'].join('\n');
    expect(tapLog(text)).toEqual(['tap-log: 0 line(s) shown, 4 diagnostic line(s) withheld']);
  });

  test('kept lines are capped at 200 chars', () => {
    const long = `ok 1 - ${'x'.repeat(400)}`;
    const out = tapLog(long);
    expect(out[0]).toHaveLength(200);
    expect(out[0]).toBe(long.slice(0, 200));
  });

  test('empty input → single line "tap-log: no TAP output"', () => {
    expect(tapLog('')).toEqual(['tap-log: no TAP output']);
  });
});

describe('tap-log: CLI', () => {
  test('reads stdin, prints the filtered lines, exit 0 (even when TAP has a failure)', () => {
    const r = cli(FIXTURE);
    expect(r.status).toBe(0);
    expect(r.stdout.trimEnd().split('\n')).toEqual([...KEPT, LAST]);
    expect(r.out).not.toContain(OUTSIDE);
  });

  test('empty stdin → "tap-log: no TAP output", exit 0', () => {
    const r = cli('');
    expect(r.status).toBe(0);
    expect(r.stdout.trim()).toBe('tap-log: no TAP output');
  });

  test('importing the module does not run the CLI (no stdin read on import)', () => {
    const res = callExport(script, 'tapLog', ['1..0']);
    expect(res).toEqual({ ok: true, value: ['1..0', 'tap-log: 1 line(s) shown, 0 diagnostic line(s) withheld'] });
  });
});
