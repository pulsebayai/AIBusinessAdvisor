/**
 * R1 certification (04a spec "Certification"): the migration certifies exactly the text the accountant reviewed.
 * - It names version 1 of each of the 35 figures and of the health, action and insight rules, with the hash that
 *   packages/metrics/*.lock.json published for it. A published hash never changes, so a later version does not touch this.
 * - Its reference is a code, never a name (public repository).
 * - The rows themselves and their effect: supabase/tests/12_certification_test.sql.
 */
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(__dirname, '..', '..');
const migrations = path.join(root, 'supabase', 'migrations');
const lock = (name: string) => JSON.parse(readFileSync(path.join(root, 'packages', 'metrics', `${name}.lock.json`), 'utf8'));
const read = () => {
  const files = readdirSync(migrations).filter((f) => /^\d{14}_r1_certification\.sql$/.test(f));
  expect(files).toHaveLength(1);
  return { name: files[0], sql: readFileSync(path.join(migrations, files[0]), 'utf8') };
};

it('names the 35 figures with the reviewed hash of version 1', () => {
  const rows = [...read().sql.matchAll(/\('([a-z0-9_]+)', (\d+), '([0-9a-f]{64})'\)/g)].map((m) => [m[1], m[2], m[3]]);
  const definitions = lock('definitions') as Record<string, Record<string, string>>;
  expect(rows).toHaveLength(35);
  expect(rows).toEqual(Object.keys(definitions).filter((c) => definitions[c]['1']).sort().map((c) => [c, '1', definitions[c]['1']]));
});

it.each([['health', 'health'], ['action', 'actions'], ['insight', 'insights']])('certifies version 1 of the %s rules by its reviewed hash', (table, file) => {
  const { sql } = read();
  const block = sql.slice(sql.indexOf(`insert into metrics.${table}_certification`));
  expect(block.startsWith('insert into')).toBe(true);
  expect(/m\.version = 1 and m\.is_current and m\.definition_sha = '([0-9a-f]{64})'/.exec(block)?.[1]).toBe(lock(file)['1']);
});

it('records the reference CA-1 and the sign-off date, and has a rollback', () => {
  const { name, sql } = read();
  expect(sql).toContain("v_ref constant text := 'CA-1'");
  expect(sql).toContain("v_on constant date := date '2026-12-28'");
  const down = readFileSync(path.join(root, 'supabase', 'rollbacks', name.replace(/\.sql$/, '.down.sql')), 'utf8');
  for (const t of ['metric', 'health', 'action', 'insight']) {
    expect(down).toContain(`delete from metrics.${t}_certification where level = 'certified' and approved_by_ref = 'CA-1' and version = 1;`);
  }
});
