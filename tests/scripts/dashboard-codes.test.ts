/**
 * 07 AC-10 — every status and reason the database can return has words. The codes are read from the migrations and the
 * dashboard's own SQL, so a new code without a text fails here.
 */
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';

import { DASHBOARD_CODES, reasonText } from '../../packages/shared/src/dashboard';

const root = path.resolve(__dirname, '../..');
const dir = path.join(root, 'supabase/migrations');
const sql = readdirSync(dir)
  .filter((f) => f.endsWith('.sql'))
  .sort()
  .map((f) => readFileSync(path.join(dir, f), 'utf8'))
  .join('\n');
const design = readFileSync(path.join(root, 'sdlc/features/07-classic-dashboard/design/m1-classic_dashboard.sql'), 'utf8');

/** Body of the last definition of a function. */
function body(source: string, name: string): string {
  const at = Math.max(source.lastIndexOf(`create function ${name}(`), source.lastIndexOf(`create or replace function ${name}(`));
  if (at < 0) throw new Error(`${name} not found`);
  const rest = source.slice(at);
  const tag = /\$\w*\$/.exec(rest)![0];
  const from = rest.indexOf(tag) + tag.length;
  return rest.slice(from, rest.indexOf(tag, from));
}
const matches = (text: string, re: RegExp) => [...new Set([...text.matchAll(re)].map((m) => m[1]))];

const UNKNOWN = 'Not available right now';

describe('07 dashboard codes', () => {
  it('has words for every area reason, under both statuses an area can give', () => {
    const reasons = matches(body(sql, 'app.area_status'), /\(\s*\d+, '([a-z_]+)',/g).filter((r) => r !== 'ok');
    expect(reasons.length).toBeGreaterThanOrEqual(10);
    for (const r of reasons) {
      expect([r, reasonText('being_checked', r)]).not.toEqual([r, UNKNOWN]);
      expect([r, reasonText('no_data', r)]).not.toEqual([r, UNKNOWN]);
    }
  });

  it('has words for every reason a check can hide a figure with', () => {
    const gates = body(sql, 'metrics.calc_gates');
    const definitions = readFileSync(path.join(root, 'packages/metrics/r1-metrics.yaml'), 'utf8');
    const used = [...new Set([...definitions.matchAll(/"gates": \[(.*?)\]/g)].flatMap((m) => matches(m[1], /"G(\d)"/g)))];
    expect(used).toEqual(expect.arrayContaining(['1', '3', '4']));
    const found: string[] = [];
    for (const n of used) {
      const re = new RegExp(`s${n} := '(\\w+)'; r${n} := '(\\w+)'`, 'g');
      for (const m of gates.matchAll(re)) if (!['pass', 'partial'].includes(m[1])) found.push(`G${n}_${m[2]}`);
      found.push(`G${n}_not_checked`);
    }
    expect(found.length).toBeGreaterThanOrEqual(11);
    for (const r of found) expect([r, reasonText('off', r)]).not.toEqual([r, UNKNOWN]);
  });

  it('has words for every status, and for the supplier reasons of the dashboard function', () => {
    const statuses = matches(body(sql, 'metrics.metric_answer'), /then '([a-z_]+)'/g).filter((s) => s !== 'off');
    expect(statuses).toEqual(expect.arrayContaining(['not_certified', 'pending', 'no_value']));
    for (const s of statuses) expect([s, reasonText(s, null)]).not.toEqual([s, UNKNOWN]);
    const supplier = matches(body(design, 'metrics.classic_dashboard'), /then '([a-z]+_[a-z_]+)'/g);
    expect(supplier.sort()).toEqual(['supplier_bills_unknown', 'supplier_due_dates', 'untracked_suppliers']);
    for (const r of supplier) expect([r, reasonText('off', r)]).not.toEqual([r, UNKNOWN]);
  });

  it('asks for exactly the figures the function returns', () => {
    const need = /need\(code, is_split\) as \(values([\s\S]*?)\)\),\n/.exec(design)![1];
    expect(matches(need, /\('([a-z0-9_]+)'/g).sort()).toEqual([...DASHBOARD_CODES].sort());
  });
});
