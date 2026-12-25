/**
 * 04b step 7 (AC-7, AC-8): every code the database can return has its place on the Data connection screen. The codes
 * are read from the SQL and the metric definitions, so a new one fails here until the screen knows it.
 */
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

import YAML from 'yaml';

import { AREA_REASONS, GATE_REASONS, PROBLEMS } from '../../apps/mobile/src/features/connection/problems';
import { ROW_OF_METRIC } from '../../apps/mobile/src/features/connection/rows';

const root = path.resolve(__dirname, '..', '..');
const dir = path.join(root, 'supabase', 'migrations');
const sources = readdirSync(dir)
  .filter((f) => f.endsWith('.sql'))
  .sort()
  .map((f) => readFileSync(path.join(dir, f), 'utf8'));
const design = readFileSync(path.join(root, 'sdlc/features/04b-data-connection/design/m1-data_connection.sql'), 'utf8');

/** The body of a function as last created in `texts`. */
function body(name: string, texts: string[]): string {
  const re = new RegExp(`create (?:or replace )?function ${name.replace('.', '\\.')}\\([\\s\\S]*?\\bas (\\$[a-z]*\\$)([\\s\\S]*?)\\1`);
  const found = texts.map((t) => t.match(re)?.[2]).filter((t): t is string => t !== undefined);
  if (found.length === 0) throw new Error(`${name} not found`);
  return found[found.length - 1];
}
const codes = (text: string, re: RegExp) => [...new Set([...text.matchAll(re)].map((m) => m[1]))].sort();

describe('codes the database returns', () => {
  it('area reasons', () => {
    const found = codes(body('app.area_status', sources), /\(\s*\d+, '([a-z_]+)'/g);
    expect(found).toHaveLength(11);
    expect(Object.keys(AREA_REASONS).sort()).toEqual(found);
  });

  it('gate reasons', () => {
    const text = body('metrics.calc_gates', sources);
    const found = [...text.matchAll(/r([1-4]) := '([a-z_]+)'/g)].map((m) => `G${m[1]}_${m[2]}`);
    expect(found.length).toBeGreaterThan(12);
    expect(Object.keys(GATE_REASONS).sort()).toEqual([...new Set(found)].sort());
  });

  it('problems', () => {
    const found = codes(body('metrics.data_problems', [design, ...sources]),
      /(?:select |'[A-Z]\d', )'([a-z_]{6,})'/g);
    expect(found).toHaveLength(4);
    expect(Object.keys(PROBLEMS).sort()).toEqual(found);
  });

  it('every metric has exactly one row, except the duplicates note', () => {
    const doc = YAML.parse(readFileSync(path.join(root, 'packages/metrics/r1-metrics.yaml'), 'utf8'));
    const names: string[] = doc.semantic_model[0].metrics.map((m: { name: string }) => m.name);
    expect(names).toHaveLength(35);
    expect(Object.keys(ROW_OF_METRIC).sort()).toEqual(names.filter((n) => n !== 'possible_duplicates').sort());
  });

  it('a row waits only on the areas and gates its metrics need', () => {
    const doc = YAML.parse(readFileSync(path.join(root, 'packages/metrics/r1-metrics.yaml'), 'utf8'));
    const need: Record<string, Set<string>> = {};
    for (const m of doc.semantic_model[0].metrics) {
      if (m.name === 'possible_duplicates') continue;
      const data = JSON.parse(m.custom_extensions[0].data);
      (need[ROW_OF_METRIC[m.name].key] ??= new Set());
      for (const x of [...data.areas, ...data.gates]) need[ROW_OF_METRIC[m.name].key].add(x);
    }
    const have = Object.fromEntries(Object.values(ROW_OF_METRIC).map((r) => [r.key, [...r.areas, ...r.gates].sort()]));
    expect(have).toEqual(Object.fromEntries(Object.entries(need).map(([k, v]) => [k, [...v].sort()])));
  });
});
