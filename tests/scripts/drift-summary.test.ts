/**
 * 01b A9 R2 (plan step 10a): `scripts/hosted/drift-summary.mjs` summarises `supabase db diff
 * --output-format json` for `check-drift.sh`. Contract (spec A9 R2):
 * - pure export `summarize(sql: string): string[]` (lines without the `check-drift: ` prefix);
 * - thin CLI reads the JSON (`{ "diff": "<sql>" }`) on **stdin**, prints each line prefixed
 *   `check-drift: `; exit 1 when the diff is non-empty, 0 when empty ("db diff: no differences"),
 *   1 on unparsable JSON or a non-string `diff` ("db diff: unexpected output");
 * - statements split on `;` at line end, outside dollar quotes (`$$`, `$tag$`) and single-quoted
 *   strings; blank and `--` comment lines skipped;
 * - per statement: its first line, cut at the first of `(`, `'`, `=`, `$`, ` AS `, ` USING `,
 *   ` WITH `, ` DEFAULT `, ` TO `, ` FROM ` (case-insensitive), double quotes removed, spaces
 *   collapsed, at most 160 chars → `drift: <that>`; so no literal, default, policy expression,
 *   grantee or function body is ever printed;
 * - non-empty: first line `db diff: DROP = in migration files, missing on target; CREATE = on
 *   target only`, last line `db diff: <n> statement(s) differ`.
 * The fixture `fixtures/drift/first-deploy.sql` is synthetic (16 statements, the first deploy-dev
 * run's shape: SET header, policy drop, two constraint drops, function/table/type drops, four
 * schema drops). Planted markers are built at run time.
 */
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'hosted', 'drift-summary.mjs');
const FIXTURE = readFileSync(path.join(repoRoot, 'fixtures', 'drift', 'first-deploy.sql'), 'utf8');

const DIRECTION = 'db diff: DROP = in migration files, missing on target; CREATE = on target only';
const MARK = (n: string) => ['planted', n, 'marker'].join('-');

const FIRST_DEPLOY_DRIFT = [
  'drift: SET check_function_bodies',
  'drift: DROP POLICY business_select_member ON app.business',
  'drift: ALTER TABLE app.membership DROP CONSTRAINT membership_business_id_fkey',
  'drift: ALTER TABLE app.membership DROP CONSTRAINT membership_user_id_fkey',
  'drift: DROP FUNCTION IF EXISTS app.is_member',
  'drift: DROP FUNCTION IF EXISTS app.set_updated_at',
  'drift: DROP FUNCTION IF EXISTS metrics.today_header',
  'drift: DROP TABLE app.membership',
  'drift: DROP TABLE app.business',
  'drift: DROP TYPE app.member_role',
  'drift: DROP TYPE app.business_type',
  'drift: DROP TYPE app.sector',
  'drift: DROP SCHEMA app',
  'drift: DROP SCHEMA metrics',
  'drift: DROP SCHEMA cdm',
  'drift: DROP SCHEMA src_tally',
];

function summarize(sql: string): string[] {
  const res = callExport(script, 'summarize', [sql]);
  if (!res.ok) throw new Error(`summarize failed: ${res.error}`);
  return res.value as string[];
}
const driftLines = (sql: string) => summarize(sql).filter((l) => l.startsWith('drift: '));

function cli(stdin: string) {
  const res = spawnSync(process.execPath, [script], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000, input: stdin });
  return { status: res.status, stdout: res.stdout, out: `${res.stdout}${res.stderr}` };
}
const json = (sql: string) => JSON.stringify({ diff: sql });

describe('drift-summary: summarize() on the first-deploy fixture', () => {
  test('16 drift lines, names kept (schemas, policy, constraint sub-action, SET parameter)', () => {
    expect(driftLines(FIXTURE)).toEqual(FIRST_DEPLOY_DRIFT);
  });

  test('every summary line is at most "drift: " + 160 chars and has no double quote', () => {
    for (const l of summarize(FIXTURE)) {
      expect(l).not.toContain('"');
      expect(l.length).toBeLessThanOrEqual('drift: '.length + 160);
    }
  });
});

describe('drift-summary: statement splitting', () => {
  test('a $$ function body with ";" at line ends is one statement; the body is never printed', () => {
    const sql = [
      'CREATE FUNCTION "app"."g"() RETURNS integer LANGUAGE sql AS $$',
      `  select 1; -- ${MARK('body1')}`,
      '  select 2;',
      '$$;',
      '',
      'DROP SCHEMA "cdm";',
    ].join('\n');
    expect(driftLines(sql)).toEqual(['drift: CREATE FUNCTION app.g', 'drift: DROP SCHEMA cdm']);
    expect(summarize(sql).join('\n')).not.toContain(MARK('body1'));
  });

  test('a $tag$ body (pg_dump style, ";" alone on the closing line) is one statement', () => {
    const sql = [
      'CREATE OR REPLACE FUNCTION "app"."f"()',
      ' RETURNS void',
      ' LANGUAGE plpgsql',
      'AS $function$',
      'begin;',
      `  perform '${MARK('body2')}';`,
      'end;',
      '$function$',
      ';',
      'DROP TYPE "app"."sector";',
    ].join('\n');
    expect(driftLines(sql)).toEqual(['drift: CREATE OR REPLACE FUNCTION app.f', 'drift: DROP TYPE app.sector']);
    expect(summarize(sql).join('\n')).not.toContain(MARK('body2'));
  });

  test('a single-quoted string spanning ";\\n" is one statement; the literal is never printed', () => {
    const sql = [`COMMENT ON TABLE "app"."business" IS 'first;`, `${MARK('str')}';`, 'DROP SCHEMA "metrics";'].join('\n');
    expect(driftLines(sql)).toEqual(['drift: COMMENT ON TABLE app.business IS', 'drift: DROP SCHEMA metrics']);
    expect(summarize(sql).join('\n')).not.toContain(MARK('str'));
  });

  test('blank and "--" comment lines are skipped (the first code line names the statement)', () => {
    const sql = ['', `-- ${MARK('comment')}`, '', '-- another comment', 'DROP TABLE "app"."membership";', ''].join('\n');
    expect(driftLines(sql)).toEqual(['drift: DROP TABLE app.membership']);
    expect(summarize(sql).join('\n')).not.toContain(MARK('comment'));
  });
});

describe('drift-summary: the first line is cut before any literal, expression, grantee or default', () => {
  test.each([
    [`CREATE POLICY "p_planted" ON "app"."business" AS PERMISSIVE FOR SELECT TO authenticated USING ((x = '${MARK('lit')}'));`, 'drift: CREATE POLICY p_planted ON app.business'],
    [`create policy "p2" on "app"."membership" for select using ((role = '${MARK('lit')}'));`, 'drift: create policy p2 on app.membership for select'],
    [`ALTER TABLE "app"."business" ALTER COLUMN "name" SET DEFAULT '${MARK('lit')}'::text;`, 'drift: ALTER TABLE app.business ALTER COLUMN name SET'],
    ['GRANT SELECT ON TABLE "app"."business" TO "planted_grantee";', 'drift: GRANT SELECT ON TABLE app.business'],
    ['REVOKE ALL ON TABLE "app"."business" FROM "planted_grantee";', 'drift: REVOKE ALL ON TABLE app.business'],
    ['ALTER TABLE "app"."membership" ADD CONSTRAINT "m_chk" CHECK ((char_length(x) > 0));', 'drift: ALTER TABLE app.membership ADD CONSTRAINT m_chk CHECK'],
    ['CREATE VIEW "metrics"."v" WITH (security_invoker = true) AS SELECT 1;', 'drift: CREATE VIEW metrics.v'],
    ['SET statement_timeout = 0;', 'drift: SET statement_timeout'],
    ['DROP   SCHEMA    "app" ;', 'drift: DROP SCHEMA app'],
  ])('%s', (stmt, want) => {
    const lines = driftLines(stmt);
    expect(lines).toEqual([want]);
    const all = summarize(stmt).join('\n');
    expect(all).not.toContain(MARK('lit'));
    expect(all).not.toContain('planted_grantee');
  });

  test('a long first line is capped at 160 chars after "drift: "', () => {
    const long = `DROP TABLE IF EXISTS "app"."${'t'.repeat(300)}";`;
    const [line] = driftLines(long);
    expect(line.startsWith('drift: DROP TABLE IF EXISTS app.ttt')).toBe(true);
    expect(line.length).toBe('drift: '.length + 160);
  });
});

describe('drift-summary CLI (stdin JSON)', () => {
  test('first-deploy fixture → exit 1; direction line, 16 drift lines, count line, all prefixed', () => {
    const r = cli(json(FIXTURE));
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.stdout.trim().split('\n')).toEqual([
      `check-drift: ${DIRECTION}`,
      ...FIRST_DEPLOY_DRIFT.map((l) => `check-drift: ${l}`),
      'check-drift: db diff: 16 statement(s) differ',
    ]);
  });

  test('planted literals and bodies never reach the output', () => {
    const sql = [
      `CREATE POLICY "p" ON "app"."business" AS PERMISSIVE FOR SELECT TO authenticated USING ((x = '${MARK('cli-lit')}'));`,
      'CREATE FUNCTION "app"."g"() RETURNS integer LANGUAGE sql AS $$',
      `  select '${MARK('cli-body')}';`,
      '$$;',
    ].join('\n');
    const r = cli(json(sql));
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.out).not.toContain(MARK('cli-lit'));
    expect(r.out).not.toContain(MARK('cli-body'));
    expect(r.stdout).toContain('check-drift: db diff: 2 statement(s) differ');
  });

  test.each([[''], ['   \n\n']])('empty diff %p → exit 0, "no differences" only', (sql) => {
    const r = cli(json(sql));
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(0);
    expect(r.stdout.trim()).toBe('check-drift: db diff: no differences');
  });

  test.each([['not json at all'], ['{"diff": 5}'], ['{}'], ['']])('unparsable or unexpected input %p → exit 1, "unexpected output"', (stdin) => {
    const r = cli(stdin);
    expect(r.out).not.toMatch(/Cannot find module/);
    expect(r.status).toBe(1);
    expect(r.stdout.trim()).toBe('check-drift: db diff: unexpected output');
  });

  test('reads stdin, not argv: the same JSON as an argument with empty stdin is not a diff', () => {
    const res = spawnSync(process.execPath, [script, json('DROP SCHEMA "app";')], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000, input: '' });
    expect(`${res.stdout}${res.stderr}`).not.toMatch(/Cannot find module/);
    expect(res.stdout).not.toContain('DROP SCHEMA app');
    expect(res.status).toBe(1);
  });
});
