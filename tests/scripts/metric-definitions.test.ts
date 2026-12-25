/**
 * 04a plan steps 1-2 (PR-A, AC-1): the certified metric definitions and their generator.
 * Interface: plan.md "Definitions file and generator (PR-A)"; codes, units, areas and gates:
 * spec.md §Formulas as amended by A1 (cogs_*, gross_profit_*, gross_margin_pct_*, stock_days need
 * G3 and G4).
 * - `packages/metrics/r1-metrics.yaml`: valid Ossie 0.1.1; one semantic_model `r1_metrics`, one
 *   dataset `metric_snapshot`, 35 metrics; our fields in one COMMON custom_extensions entry whose
 *   `data` is a JSON string {version, label, unit, formula, areas, gates}.
 * - `packages/metrics/definitions.lock.json`: { code: { version: sha } }.
 * - `scripts/metrics/build-definitions.mjs`: parseDefinitions, checkLock, updateLock, renderSql
 *   (called through tests/scripts/helpers/call-export.mjs) and the `--check <file>` CLI.
 * `definition_sha` is recomputed here independently: sha256 of {code, description, expression,
 * rules, ...data} (expression = the ANSI_SQL expression string; rules = the semantic model's
 * `description`, the shared rules) as compact JSON, keys sorted at every level.
 *
 * `tests/fixtures/metrics/ossie-0.1.1.schema.json` is an unchanged copy of the official schema:
 * apache/ossie, branch release/0.1.1, core-spec/osi-schema.json. Root ajv is 6.x (draft-07), so
 * `$schema`/`$id` are dropped in memory; its JSON-pointer refs into `$defs` resolve.
 */
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import Ajv from 'ajv';
import YAML from 'yaml';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'metrics', 'build-definitions.mjs');
const yamlPath = path.join(repoRoot, 'packages', 'metrics', 'r1-metrics.yaml');
const lockPath = path.join(repoRoot, 'packages', 'metrics', 'definitions.lock.json');
const fixtureDir = path.join(repoRoot, 'tests', 'fixtures', 'metrics');
const FIXTURE = readFileSync(path.join(fixtureDir, 'two-metrics.yaml'), 'utf8');

type Unit = 'inr' | 'days' | 'percent' | 'count';
type Lock = Record<string, Record<string, string>>;
type Entry = { code: string; definition_sha: string };
type OssieMetric = {
  name: string;
  description: string;
  expression: { dialects: { dialect: string; expression: string }[] };
  custom_extensions: { vendor_name: string; data: string }[];
};
type OssieDoc = {
  version: string;
  semantic_model: {
    name: string;
    description: string;
    custom_extensions: { vendor_name: string; data: string }[];
    datasets: { name: string; source: string }[];
    metrics: OssieMetric[];
  }[];
};

// ---- Expected table (spec §Formulas, A1) --------------------------------------------------
const SA = ['sales'];
const PU = ['purchases'];
const CB = ['cash_bank'];
const PB = ['party_balances'];
const BI = ['bills'];
const ST = ['stock'];
const COGS = ['purchases', 'other', 'stock'];
const GP = ['sales', 'purchases', 'other', 'stock'];
const G34 = ['G3', 'G4'];
const EXPECTED: Record<string, [Unit, string[], string[]]> = {
  net_sales_mtd: ['inr', SA, []],
  net_sales_90d: ['inr', SA, []],
  net_purchases_mtd: ['inr', PU, []],
  net_purchases_90d: ['inr', PU, []],
  money_in_mtd: ['inr', CB, []],
  money_in_30d: ['inr', CB, []],
  money_out_mtd: ['inr', CB, []],
  money_out_30d: ['inr', CB, []],
  cash_bank_balance: ['inr', CB, []],
  receivables: ['inr', PB, []],
  customer_advances: ['inr', PB, []],
  payables: ['inr', PB, []],
  supplier_advances: ['inr', PB, []],
  overdue_receivables: ['inr', BI, ['G1']],
  receivables_ageing: ['inr', BI, ['G1']],
  payables_overdue: ['inr', BI, []],
  payables_due_7d: ['inr', BI, []],
  payables_no_due_date: ['inr', BI, []],
  payables_unmatched: ['inr', BI, []],
  debtor_days: ['days', ['sales', 'party_balances'], []],
  days_to_pay: ['days', BI, ['G1']],
  stock_value: ['inr', ST, ['G3']],
  cogs_90d: ['inr', COGS, G34],
  cogs_mtd: ['inr', COGS, G34],
  gross_profit_90d: ['inr', GP, G34],
  gross_profit_mtd: ['inr', GP, G34],
  gross_margin_pct_90d: ['percent', GP, G34],
  gross_margin_pct_mtd: ['percent', GP, G34],
  stock_days: ['days', COGS, G34],
  stock_over_90d: ['inr', ST, ['G3']],
  stock_unsold_90d: ['inr', ST, ['G3']],
  top3_customer_share_pct: ['percent', SA, []],
  top_supplier_share_pct: ['percent', PU, []],
  expenses_mtd: ['inr', ['other'], []],
  possible_duplicates: ['count', [], []],
};
const CODES = Object.keys(EXPECTED).sort();

// ---- Independent helpers ------------------------------------------------------------------
const sorted = (a: string[]) => [...a].sort();
const expressionFor = (code: string) =>
  `SUM(CASE WHEN metric_snapshot.code = '${code}' THEN metric_snapshot.value END)`;

function canonical(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(canonical);
  if (v && typeof v === 'object') {
    return Object.fromEntries(
      Object.keys(v as object)
        .sort()
        .map((k) => [k, canonical((v as Record<string, unknown>)[k])]),
    );
  }
  return v;
}
const dataOf = (m: OssieMetric) => JSON.parse(m.custom_extensions[0].data) as Record<string, unknown>;
const definitionOf = (m: OssieMetric, rules: string) => ({
  code: m.name,
  description: m.description,
  expression: m.expression.dialects[0].expression,
  rules,
  ...dataOf(m),
});
const shaOf = (m: OssieMetric, rules: string) =>
  createHash('sha256').update(JSON.stringify(canonical(definitionOf(m, rules))), 'utf8').digest('hex');
const metricsOf = (doc: OssieDoc) => doc.semantic_model[0].metrics;
const rulesOf = (doc: OssieDoc) => doc.semantic_model[0].description;
const lockFrom = (doc: OssieDoc): Lock =>
  Object.fromEntries(metricsOf(doc).map((m) => [m.name, { [String(dataOf(m).version)]: shaOf(m, rulesOf(doc)) }]));

/** Fixture variant: edit one metric's `data` (or the metric list) and re-serialise. */
function variant(edit: (doc: OssieDoc) => void): string {
  const doc = YAML.parse(FIXTURE) as OssieDoc;
  edit(doc);
  return YAML.stringify(doc);
}
function editData(doc: OssieDoc, code: string, fn: (d: Record<string, unknown>) => void) {
  const m = metricsOf(doc).find((x) => x.name === code)!;
  const d = dataOf(m);
  fn(d);
  m.custom_extensions[0].data = JSON.stringify(d);
}

function call(name: string, args: unknown[]): unknown {
  const res = callExport(script, name, args);
  if (!res.ok) throw new Error(`${name} failed: ${res.error}`);
  return res.value;
}
function callError(name: string, args: unknown[]): string {
  const res = callExport(script, name, args);
  if (res.ok) throw new Error(`${name} was expected to throw`);
  return res.error;
}
const norm = (sql: string) => sql.replace(/\s+/g, ' ').toLowerCase();

const schema = JSON.parse(readFileSync(path.join(fixtureDir, 'ossie-0.1.1.schema.json'), 'utf8'));
delete schema.$schema;
delete schema.$id;
const validate = new Ajv({ allErrors: true }).compile(schema);

// ---- Step 1: the definitions file ---------------------------------------------------------
// Harness control (green before code by design): the validator accepts the fixture and rejects
// a non-string `data`, so a pass on the real file is not vacuous.
it('schema validator accepts the fixture and rejects an object in data', () => {
  expect(validate(YAML.parse(FIXTURE))).toBe(true);
  const bad = YAML.parse(FIXTURE) as OssieDoc;
  (bad.semantic_model[0].metrics[0].custom_extensions[0] as { data: unknown }).data = {};
  expect(validate(bad)).toBe(false);
});

describe('r1-metrics.yaml (step 1)', () => {
  let text: string;
  let doc: OssieDoc;
  let lock: Lock;
  beforeAll(() => {
    text = readFileSync(yamlPath, 'utf8');
    doc = YAML.parse(text) as OssieDoc;
    lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
  });

  it('validates against the Ossie 0.1.1 schema', () => {
    const ok = validate(doc);
    expect(validate.errors ?? []).toEqual([]);
    expect(ok).toBe(true);
  });

  it('has one model r1_metrics, one dataset metric_snapshot and the provisional model data', () => {
    expect(doc.semantic_model).toHaveLength(1);
    const model = doc.semantic_model[0];
    expect(model.name).toBe('r1_metrics');
    expect(model.datasets).toHaveLength(1);
    expect(model.datasets[0]).toMatchObject({ name: 'metric_snapshot', source: 'metrics.metric_snapshot' });
    expect(model.custom_extensions).toHaveLength(1);
    expect(model.custom_extensions[0].vendor_name).toBe('COMMON');
    expect(JSON.parse(model.custom_extensions[0].data)).toEqual({
      provisional_ref: 'OWNER-1',
      provisional_on: '2026-12-24',
    });
  });

  it('holds exactly the 35 spec codes, each once', () => {
    const names = metricsOf(doc).map((m) => m.name);
    expect(CODES).toHaveLength(35);
    expect(new Set(names).size).toBe(names.length);
    expect(sorted(names)).toEqual(CODES);
  });

  it('gives every metric the required data keys, unit, areas, gates, version 1 and expression', () => {
    for (const m of metricsOf(doc)) {
      const [unit, areas, gates] = EXPECTED[m.name];
      expect(m.custom_extensions).toHaveLength(1);
      expect(m.custom_extensions[0].vendor_name).toBe('COMMON');
      const d = dataOf(m);
      expect({ code: m.name, version: d.version, unit: d.unit }).toEqual({ code: m.name, version: 1, unit });
      expect({ code: m.name, areas: sorted(d.areas as string[]), gates: sorted(d.gates as string[]) }).toEqual({
        code: m.name,
        areas: sorted(areas),
        gates: sorted(gates),
      });
      for (const key of ['label', 'formula'] as const) {
        expect([m.name, key, typeof d[key]]).toEqual([m.name, key, 'string']);
        expect((d[key] as string).trim().length).toBeGreaterThan(3);
      }
      expect(d.formula).not.toMatch(/metric_snapshot|\bselect\b/i); // plain language, not SQL
      expect(m.description.trim().length).toBeGreaterThan(10);
      expect(m.expression.dialects).toEqual([{ dialect: 'ANSI_SQL', expression: expressionFor(m.name) }]);
    }
  });

  it('stock_over_90d and stock_unsold_90d formulas say they are null before the start of the books', () => {
    for (const code of ['stock_over_90d', 'stock_unsold_90d']) {
      const m = metricsOf(doc).find((x) => x.name === code)!;
      expect([code, dataOf(m).formula]).toEqual([code, expect.stringMatching(/start of the books/i)]);
    }
  });

  it('formula text agrees with the gates, windows and stock-cost rule of each metric', () => {
    const windowed = /_(mtd|30d|90d)$|^(debtor_days|days_to_pay|top3_customer_share_pct|top_supplier_share_pct)$/;
    const derived = /^gross_(profit|margin_pct)_/; // null when either part is null, so the parts carry the rule
    const costed = /^(stock_value|cogs_(mtd|90d)|stock_over_90d|stock_unsold_90d)$/;
    for (const m of metricsOf(doc)) {
      const f = dataOf(m).formula as string;
      const named = sorted([...f.matchAll(/\((G[1-4])\)/g)].map((x) => x[1]));
      expect([m.name, named]).toEqual([m.name, sorted(EXPECTED[m.name][2])]);
      if (windowed.test(m.name) && !derived.test(m.name)) {
        expect([m.name, f]).toEqual([m.name, expect.stringMatching(/start of the books/i)]);
      }
      if (costed.test(m.name)) expect([m.name, f]).toEqual([m.name, expect.stringMatching(/no cost basis/i)]);
    }
  });

  it('lock file holds each code at its version with the independently computed sha', () => {
    expect(sorted(Object.keys(lock))).toEqual(CODES);
    for (const m of metricsOf(doc)) {
      expect([m.name, lock[m.name][String(dataOf(m).version)]]).toEqual([m.name, shaOf(m, rulesOf(doc))]);
    }
  });

  it('parseDefinitions returns entries sorted by code with the same sha, and checkLock passes', () => {
    const entries = call('parseDefinitions', [text]) as Entry[];
    expect(entries.map((e) => e.code)).toEqual(CODES);
    const want = Object.fromEntries(metricsOf(doc).map((m) => [m.name, shaOf(m, rulesOf(doc))]));
    for (const e of entries) expect([e.code, e.definition_sha]).toEqual([e.code, want[e.code]]);
    expect(() => call('checkLock', [entries, lock])).not.toThrow();
  });

  it('renderSql is byte-identical across runs and carries every sha', () => {
    const a = call('renderSql', [text, lock]) as string;
    const b = call('renderSql', [text, lock]) as string;
    expect(a).toBe(b);
    for (const m of metricsOf(doc)) expect(a).toContain(shaOf(m, rulesOf(doc)));
  });

  it('CLI --check exits 0 on the same SQL and 1 on a different file', () => {
    const sql = call('renderSql', [text, lock]) as string;
    const dir = mkdtempSync(path.join(tmpdir(), 'metric-defs-'));
    try {
      const same = path.join(dir, 'same.sql');
      const diff = path.join(dir, 'diff.sql');
      writeFileSync(same, sql);
      writeFileSync(diff, `${sql}\n-- edited\n`);
      const run = (f: string) =>
        spawnSync(process.execPath, [script, '--check', f], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000 });
      expect(run(same).status).toBe(0);
      expect(run(diff).status).toBe(1);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

// ---- Step 2: the generator, on the two-metric fixture ---------------------------------------
describe('build-definitions.mjs (step 2)', () => {
  const doc = YAML.parse(FIXTURE) as OssieDoc;
  const lock = lockFrom(doc);
  const changed = variant((d) => editData(d, 'net_sales_mtd', (x) => (x.formula = 'A different formula text')));
  const bumped = variant((d) =>
    editData(d, 'net_sales_mtd', (x) => {
      x.formula = 'A different formula text';
      x.version = 2;
    }),
  );

  it('renderSql inserts definitions and one provisional OWNER-1 certification per metric, quotes escaped', () => {
    const sql = call('renderSql', [FIXTURE, lock]) as string;
    const n = norm(sql);
    expect(n).toContain(
      'insert into metrics.metric_definition (code, version, label, unit, definition, definition_sha, areas, gates, is_current)',
    );
    expect(n).toContain('insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on)');
    for (const m of metricsOf(doc)) {
      const d = dataOf(m);
      const label = (d.label as string).replace(/'/g, "''");
      expect(n).toContain(norm(`('${m.name}', 1, '${label}', '${d.unit as string}',`));
      expect(sql).toContain(shaOf(m, rulesOf(doc)));
      expect(sql).toMatch(new RegExp(`\\(\\s*'${m.name}',\\s*1,\\s*'provisional',\\s*'OWNER-1',\\s*'2026-12-24'`));
    }
    expect(sql).toContain("Owner''s net sales");
    expect(sql).not.toContain("Owner's");
  });

  it.each([
    ['unknown area "x"', 'cogs_90d', variant((d) => editData(d, 'cogs_90d', (x) => (x.areas = ['stock', 'x'])))],
    ['unknown gate "x"', 'cogs_90d', variant((d) => editData(d, 'cogs_90d', (x) => (x.gates = ['G3', 'x'])))],
    ['unknown unit "x"', 'cogs_90d', variant((d) => editData(d, 'cogs_90d', (x) => (x.unit = 'x')))],
    ['unknown data key "x"', 'cogs_90d', variant((d) => editData(d, 'cogs_90d', (x) => (x.x = 1)))],
    ['version must be a positive integer', 'cogs_90d', variant((d) => editData(d, 'cogs_90d', (x) => (x.version = 0)))],
    ['missing label', 'cogs_90d', variant((d) => editData(d, 'cogs_90d', (x) => delete x.label))],
    ['duplicate code "cogs_90d"', 'cogs_90d', variant((d) => metricsOf(d).push(structuredClone(metricsOf(d)[1])))],
  ])('parseDefinitions fails with %s, naming the code', (message, code, yamlText) => {
    const err = callError('parseDefinitions', [yamlText]);
    expect(err).toContain(message);
    expect(err).toContain(code);
  });

  it('a changed formula at the same version fails checkLock and updateLock refuses to alter the sha', () => {
    const entries = call('parseDefinitions', [changed]) as Entry[];
    const err = callError('checkLock', [entries, lock]);
    expect(err).toContain('changed without a new version');
    expect(err).toContain('net_sales_mtd');
    expect(callError('updateLock', [entries, lock])).toContain('changed without a new version');
  });

  it('a changed shared-rules text (model description) at the same versions fails checkLock', () => {
    const rulesChanged = variant((d) => (d.semantic_model[0].description = 'Different shared rules text.'));
    // Control: the unchanged fixture passes against the same lock, so the failure below is the rules edit.
    expect(() => call('checkLock', [call('parseDefinitions', [FIXTURE]), lock])).not.toThrow();
    const entries = call('parseDefinitions', [rulesChanged]) as Entry[];
    const err = callError('checkLock', [entries, lock]);
    expect(err).toContain('changed without a new version');
    expect(err).toMatch(/cogs_90d|net_sales_mtd/); // both metrics changed; either may be named first
  });

  it('a bumped version is not in the lock until updateLock adds it, keeping the old sha', () => {
    const entries = call('parseDefinitions', [bumped]) as Entry[];
    expect(callError('checkLock', [entries, lock])).toContain('not in the lock file');
    const next = call('updateLock', [entries, lock]) as Lock;
    const bumpedDoc = YAML.parse(bumped) as OssieDoc;
    const m = metricsOf(bumpedDoc).find((x) => x.name === 'net_sales_mtd')!;
    const sha2 = shaOf(m, rulesOf(bumpedDoc));
    expect(next).toEqual({ ...lock, net_sales_mtd: { '1': lock.net_sales_mtd['1'], '2': sha2 } });
    expect(() => call('checkLock', [entries, next])).not.toThrow();
  });
});

// ---- Step 5: the M3 seed migration equals the generator output --------------------------------
describe('M3 seed migration (step 5)', () => {
  it('exactly one supabase/migrations/*_metrics_seed.sql exists and --check finds it equal to the generated SQL', () => {
    const migrations = path.join(repoRoot, 'supabase', 'migrations');
    const seeds = readdirSync(migrations).filter((f) => /^\d{14}_metrics_seed\.sql$/.test(f));
    expect(seeds).toHaveLength(1);
    const run = spawnSync(process.execPath, [script, '--check', path.join(migrations, seeds[0])], {
      cwd: repoRoot,
      encoding: 'utf8',
      timeout: 20_000,
    });
    expect({ status: run.status, stderr: run.stderr }).toEqual({ status: 0, stderr: '' });
  });
});
