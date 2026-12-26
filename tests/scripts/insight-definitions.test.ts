/**
 * 06c plan step 3 (PR-F, AC-9; AC-7 for the rules text): the insight rules file and its generator.
 * Interface: spec-insights.md "Interfaces" (generator `build-insights.mjs` as `build-actions.mjs`) and "Semantics"
 * (the items table: kinds and figure lists); plan-06c.md decisions 1-3; numbers: the spec's limits.
 * - `packages/metrics/r1-insights.yaml`: the rules text (the architect's draft; no copy under design/).
 * - `packages/metrics/insights.lock.json`: { "<version>": "<sha>" }.
 * - `scripts/metrics/build-insights.mjs`: parseInsights, checkLock, updateLock, renderSql (called through
 *   tests/scripts/helpers/call-export.mjs) and the CLI (no argument / `--check <file>` / `--lock`), as build-actions.mjs.
 * - The generated seed migration `supabase/migrations/<ts>_insight_seed.sql` equals the generator's output.
 * `definition_sha` is recomputed here independently: sha256 of `method` without `version`, `provisional_ref` and
 * `provisional_on`, as compact JSON with keys sorted at every level.
 * Choices the builder must match (tester's reading of the spec):
 * - I1 Item order in the file is the rank order of spec-insights.md (watch 1-5, then good 6-9).
 * - I2 The generator refuses an item whose kind or figure list differs from the spec table, a health_limits value that
 *   is not a limit name of packages/metrics/r1-health.yaml (it reads that file itself), and expenses_from_day outside
 *   whole numbers 1-28 (the database's check).
 * - I3 No text in the file says free, save, gain or worth (plan decision 3, AC-7). The only exception is the summary's
 *   statement of that rule, "never gives a rupee gain, saving or loss".
 * The rules text is read lazily, so before code each test fails on its own missing file or script.
 */
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import YAML from 'yaml';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'metrics', 'build-insights.mjs');
const yamlPath = path.join(repoRoot, 'packages', 'metrics', 'r1-insights.yaml');
const lockPath = path.join(repoRoot, 'packages', 'metrics', 'insights.lock.json');
const healthPath = path.join(repoRoot, 'packages', 'metrics', 'r1-health.yaml');
const metricsPath = path.join(repoRoot, 'packages', 'metrics', 'r1-metrics.yaml');
const migrations = path.join(repoRoot, 'supabase', 'migrations');
const rollbacks = path.join(repoRoot, 'supabase', 'rollbacks');

type Item = { kind: string; figures: string[]; limit: string; rule: string; why: string };
type Method = {
  version: number;
  provisional_ref: string;
  provisional_on: string;
  summary: string;
  watch: string;
  good_news: string;
  order: string;
  items: Record<string, Item>;
  limits: Record<string, number>;
  health_limits: Record<string, string>;
};
type Doc = { method: Method };
type Insights = {
  version: number;
  definition: Record<string, unknown>;
  definition_sha: string;
  provisionalRef: string;
  provisionalOn: string;
};
type Lock = Record<string, string>;

// ---- Pinned values (literal, from spec-insights.md; never read from the file) ------------------
const LIMITS = {
  share_pct: 60, // supplier_share, customer_share: v > 60
  share_up_points: 10, // ... or v - c > 10
  ahead_points: 10, // buying_ahead: purchases growth - sales growth > 10 points
  expenses_up_pct: 20, // expenses_up: v x 100 > c x 120
  expenses_from_day: 10, // expenses_up: day of its as-of date >= 10
  sales_up_pct: 10, // sales_up: v x 100 > c x 110
};
const HEALTH_LIMITS = {
  buying_ahead: 'stock_days_watch_pct',
  margin_up: 'margin_watch_points',
  collections_faster: 'debtor_days_watch_pct',
  stock_faster: 'stock_days_watch_pct',
};
// The Semantics table, in rank order (I1).
const ITEMS: [string, 'watch' | 'good', string[]][] = [
  ['supplier_share', 'watch', ['top_supplier_share_pct']],
  ['customer_share', 'watch', ['top3_customer_share_pct']],
  ['buying_ahead', 'watch', ['net_purchases_90d', 'net_sales_90d', 'stock_days']],
  ['expenses_up', 'watch', ['expenses_mtd']],
  ['unsold_stock', 'watch', ['stock_unsold_90d']],
  ['sales_up', 'good', ['net_sales_90d']],
  ['margin_up', 'good', ['gross_margin_pct_90d']],
  ['collections_faster', 'good', ['debtor_days']],
  ['stock_faster', 'good', ['stock_days']],
];
const CODES = ITEMS.map((i) => i[0]);
const ITEM_KEYS = ['kind', 'figures', 'limit', 'rule', 'why'];
const TEXTS = ['summary', 'watch', 'good_news', 'order'] as const;
const METHOD_KEYS = ['version', 'provisional_ref', 'provisional_on', ...TEXTS, 'items', 'limits', 'health_limits'];

// ---- Independent helpers ---------------------------------------------------------------------
const sorted = (a: string[]) => [...a].sort();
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
const canonicalJson = (v: unknown) => JSON.stringify(canonical(v));
function definitionOf(doc: Doc): Record<string, unknown> {
  const { version: _v, provisional_ref: _r, provisional_on: _o, ...rest } = doc.method;
  return rest;
}
const shaOf = (doc: Doc) => createHash('sha256').update(canonicalJson(definitionOf(doc)), 'utf8').digest('hex');
const lockFrom = (doc: Doc): Lock => ({ [String(doc.method.version)]: shaOf(doc) });
const loose = (x: object) => x as unknown as Record<string, unknown>;

const healthLimitNames = () =>
  Object.keys((YAML.parse(readFileSync(healthPath, 'utf8')) as { method: { limits: Record<string, number> } }).method.limits);
const metricNames = () =>
  (YAML.parse(readFileSync(metricsPath, 'utf8')) as { semantic_model: { metrics: { name: string }[] }[] }).semantic_model[0].metrics.map(
    (m) => m.name,
  );

let fileText: string | undefined;
/** The rules text, read on first use (a missing file fails the test that needs it, not the whole suite). */
const TEXT = () => (fileText ??= readFileSync(yamlPath, 'utf8'));
const DOC = () => YAML.parse(TEXT()) as Doc;
/** The rules text with one edit, re-serialised. */
function variant(edit: (doc: Doc) => void): string {
  const doc = DOC();
  edit(doc);
  return YAML.stringify(doc);
}

// I3: wording that promises money. Word forms of free, save, gain and worth.
const PROMISE = /\b(free|frees|freed|freeing|save|saves|saved|saving|savings|gain|gains|gained|worth)\b/i;
const SUMMARY_RULE = 'never gives a rupee gain, saving or loss';
/** Every text of the method with its place; the summary without its statement of the rule. */
function textsOf(m: Method): [string, string][] {
  const out: [string, string][] = TEXTS.map((k) => [k, String(m[k])]);
  out[0] = ['summary', String(m.summary).replace(SUMMARY_RULE, '')];
  for (const [code, item] of Object.entries(m.items ?? {})) {
    for (const k of ['limit', 'rule', 'why'] as const) out.push([`items.${code}.${k}`, String(item[k])]);
  }
  return out;
}
const promiseProblems = (m: Method) => textsOf(m).filter(([, t]) => PROMISE.test(t)).map(([w, t]) => `${w}: "${PROMISE.exec(t)?.[0]}"`);

/**
 * Every number in each text, in order, against the numbers it must state. Fixed wording that is not an insight limit:
 * the 90-day windows, the 3 previous months and the 3 biggest customers (the metrics' own definitions), and the sales
 * fall card's 10% in sales_up.why (r1-actions.yaml sales_fall_pct, pinned literally here). "10th" counts as 10.
 */
function textNumberProblems(m: Method): string[] {
  const L = m.limits;
  const I = m.items;
  const want: Record<string, [string, number[]]> = {
    summary: [m.summary, [3]],
    watch: [m.watch, []],
    good_news: [m.good_news, []],
    order: [m.order, []],
    'supplier_share.limit': [I.supplier_share.limit, [L.share_pct, L.share_up_points]],
    'supplier_share.rule': [I.supplier_share.rule, [90, L.share_pct, L.share_up_points]],
    'customer_share.limit': [I.customer_share.limit, [L.share_pct, L.share_up_points]],
    'customer_share.rule': [I.customer_share.rule, [3, 90, L.share_pct, L.share_up_points]],
    'buying_ahead.limit': [I.buying_ahead.limit, [L.ahead_points]],
    'buying_ahead.rule': [I.buying_ahead.rule, [90, L.ahead_points]],
    'expenses_up.limit': [I.expenses_up.limit, [L.expenses_up_pct, L.expenses_from_day]],
    'expenses_up.rule': [I.expenses_up.rule, [L.expenses_up_pct, L.expenses_from_day]],
    'unsold_stock.limit': [I.unsold_stock.limit, []],
    'unsold_stock.rule': [I.unsold_stock.rule, [90]],
    'sales_up.limit': [I.sales_up.limit, [L.sales_up_pct]],
    'sales_up.rule': [I.sales_up.rule, [90, L.sales_up_pct]],
    'sales_up.why': [I.sales_up.why, [10]],
    'margin_up.limit': [I.margin_up.limit, []],
    'margin_up.rule': [I.margin_up.rule, [90]],
  };
  for (const c of CODES) {
    for (const k of ['limit', 'rule', 'why'] as const) {
      const key = `${c}.${k}`;
      if (!(key in want)) want[key] = [I[c][k], []];
    }
  }
  const problems: string[] = [];
  for (const [where, [text, numbers]] of Object.entries(want)) {
    const stated = [...String(text).matchAll(/\d+(?:\.\d+)?/g)].map((x) => Number(x[0]));
    if (JSON.stringify(stated) !== JSON.stringify(numbers)) {
      problems.push(`${where}: text states ${JSON.stringify(stated)}, rules give ${JSON.stringify(numbers)}`);
    }
  }
  return problems;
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

// SQL text helpers: split into statements outside quotes and `--` comments, normalised.
function statements(sql: string): string[] {
  const out: string[] = [];
  let cur = '';
  let inStr = false;
  for (let i = 0; i < sql.length; i++) {
    const c = sql[i];
    if (!inStr && c === '-' && sql[i + 1] === '-') {
      while (i < sql.length && sql[i] !== '\n') i++;
      cur += ' ';
      continue;
    }
    if (c === "'") inStr = !inStr;
    if (!inStr && c === ';') {
      out.push(cur);
      cur = '';
      continue;
    }
    cur += c;
  }
  if (cur.trim() !== '') out.push(cur);
  return out.map((s) => s.replace(/\s+/g, ' ').trim()).filter((s) => s !== '');
}
const lower = (s: string) => s.toLowerCase();
const reEsc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const lit = (s: string) => `'${s.replace(/'/g, "''")}'`;
function columnsOf(stmt: string): string[] {
  const m = /^insert into [a-z_.]+ \(([^)]*)\)/i.exec(stmt);
  return m ? m[1].split(',').map((c) => c.trim().toLowerCase()) : [];
}
function tupleCount(stmt: string): number {
  const at = lower(stmt).indexOf(' values ');
  let depth = 0;
  let inStr = false;
  let n = 0;
  for (const c of stmt.slice(at)) {
    if (c === "'") inStr = !inStr;
    if (inStr) continue;
    if (c === '(') {
      if (depth === 0) n++;
      depth++;
    } else if (c === ')') depth--;
  }
  return n;
}
function tupleRe(values: (string | number)[]): RegExp {
  const cast = '(?:::[a-z_.]+)?';
  const parts = values.map((v) => (typeof v === 'number' ? `'?${reEsc(String(v))}'?${cast}` : `${reEsc(lit(v))}${cast}`));
  return new RegExp(`\\(\\s*${parts.join('\\s*,\\s*')}\\s*\\)`, 'g');
}

// ---- Harness controls (green before code by design) -------------------------------------------
describe('controls (pure, no file needed)', () => {
  const base: Method = {
    version: 1,
    provisional_ref: 'OWNER-1',
    provisional_on: '2026-12-25',
    summary: `It ${SUMMARY_RULE} of its own. Compared with the average of the 3 previous months.`,
    watch: 'Watch items never repeat a card.',
    good_news: 'Good news only while the rating is Healthy.',
    order: 'Watch items first.',
    items: Object.fromEntries(
      ITEMS.map(([c, kind, figures]) => [c, { kind, figures, limit: 'x', rule: 'Shows when it does.', why: 'Because.' }]),
    ),
    limits: { ...LIMITS },
    health_limits: { ...HEALTH_LIMITS },
  };
  const m = () => JSON.parse(JSON.stringify(base)) as Method;

  it('the promise scan passes clean text and the summary rule, and catches each word form anywhere', () => {
    expect(promiseProblems(m())).toEqual([]);
    for (const [where, set] of [
      ['items.collections_faster.why', (x: Method) => (x.items.collections_faster.why = 'Customers paying sooner frees cash.')],
      ['items.sales_up.rule', (x: Method) => (x.items.sales_up.rule = 'Shows a saving.')],
      ['summary', (x: Method) => (x.summary = `${x.summary} You could gain more.`)],
      ['good_news', (x: Method) => (x.good_news = 'It is worth it.')],
      ['items.margin_up.limit', (x: Method) => (x.items.margin_up.limit = 'Save time.')],
    ] as [string, (x: Method) => void][]) {
      const x = m();
      set(x);
      expect(promiseProblems(x)).toEqual([expect.stringContaining(where)]);
    }
    // Whole words only: "freely" is not a promise.
    const y = m();
    y.watch = 'Look at it freely.';
    expect(promiseProblems(y)).toEqual([]);
  });

  it('the text-number check catches a limit changed without its text', () => {
    const x = m();
    x.items.supplier_share.limit = 'more than 60%, or up more than 10 points';
    x.items.supplier_share.rule = 'over the last 90 days more than 60%, or more than 10 points';
    const before = textNumberProblems(x).filter((p) => p.startsWith('supplier_share'));
    expect(before).toEqual([]);
    x.limits.share_pct = 65;
    expect(textNumberProblems(x).filter((p) => p.startsWith('supplier_share'))).toEqual([
      expect.stringContaining('supplier_share.limit'),
      expect.stringContaining('supplier_share.rule'),
    ]);
  });
});

// ---- The rules file ---------------------------------------------------------------------------
describe('packages/metrics/r1-insights.yaml (step 3)', () => {
  it('has exactly the top-level key method and the method keys of the interface', () => {
    const doc = DOC();
    expect(Object.keys(doc)).toEqual(['method']);
    expect(sorted(Object.keys(doc.method))).toEqual(sorted(METHOD_KEYS));
  });

  it('is version 1, provisional OWNER-1 on 2026-12-25', () => {
    const m = DOC().method;
    expect({ version: m.version, ref: m.provisional_ref, on: m.provisional_on }).toEqual({
      version: 1,
      ref: 'OWNER-1',
      on: '2026-12-25',
    });
  });

  it('lists the nine items of the spec table in rank order (I1), each with exactly kind, figures, limit, rule, why', () => {
    const items = DOC().method.items;
    expect(Object.keys(items)).toEqual(CODES);
    for (const c of CODES) expect([c, sorted(Object.keys(items[c]))]).toEqual([c, sorted(ITEM_KEYS)]);
  });

  it.each(ITEMS)('%s is %s and reads exactly %j', (code, kind, figures) => {
    const item = DOC().method.items[code];
    expect({ kind: item.kind, figures: item.figures }).toEqual({ kind, figures });
  });

  it('every figure an item reads is a metric of packages/metrics/r1-metrics.yaml', () => {
    const names = metricNames();
    const all = [...new Set(Object.values(DOC().method.items).flatMap((i) => i.figures))];
    expect(all.filter((f) => !names.includes(f))).toEqual([]);
  });

  it('holds the limits of the spec, as literal values', () => {
    expect(DOC().method.limits).toEqual(LIMITS);
  });

  it('health_limits names the health rules limits of the spec, and every one is a limit of r1-health.yaml', () => {
    const hl = DOC().method.health_limits;
    expect(hl).toEqual(HEALTH_LIMITS);
    const names = healthLimitNames();
    expect(Object.values(hl).filter((n) => !names.includes(n))).toEqual([]);
  });

  it('every text is non-empty', () => {
    for (const [where, t] of textsOf(DOC().method)) expect([where, t.trim().length > 0]).toEqual([where, true]);
  });

  it('states in its text exactly the numbers under limits (and the fixed 90 days, 3 months, 3 customers, 10% fall)', () => {
    expect(textNumberProblems(DOC().method)).toEqual([]);
  });

  it(`the summary keeps the rule "${SUMMARY_RULE}"`, () => {
    expect(DOC().method.summary).toContain(SUMMARY_RULE);
  });

  it('no text says free, save, gain or worth (I3, plan decision 3, AC-7)', () => {
    expect(promiseProblems(DOC().method)).toEqual([]);
  });

  it('lock file is { "1": <independently computed sha> }', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    expect(lock).toEqual({ '1': shaOf(DOC()) });
  });

  it('parseInsights returns the interface fields with the same sha, and checkLock passes', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    const a = call('parseInsights', [TEXT()]) as Insights;
    expect(sorted(Object.keys(a))).toEqual(sorted(['version', 'definition', 'definition_sha', 'provisionalRef', 'provisionalOn']));
    expect(a.version).toBe(1);
    expect(a.definition).toEqual(definitionOf(DOC()));
    expect(a.definition).not.toHaveProperty('version');
    expect(a.definition).not.toHaveProperty('provisional_ref');
    expect(a.definition).not.toHaveProperty('provisional_on');
    expect(a.definition_sha).toBe(shaOf(DOC()));
    expect([a.provisionalRef, a.provisionalOn]).toEqual(['OWNER-1', '2026-12-25']);
    expect(() => call('checkLock', [a, lock])).not.toThrow();
  });

  it('CLI with no argument prints renderSql of the file and lock; --check exits 0 on it and 1 on a different file', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    const sql = call('renderSql', [TEXT(), lock]) as string;
    const run = (args: string[]) =>
      spawnSync(process.execPath, [script, ...args], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000 });
    const printed = run([]);
    expect({ status: printed.status, same: printed.stdout === sql }).toEqual({ status: 0, same: true });
    const dir = mkdtempSync(path.join(tmpdir(), 'insight-defs-'));
    try {
      const same = path.join(dir, 'same.sql');
      const diff = path.join(dir, 'diff.sql');
      writeFileSync(same, sql);
      writeFileSync(diff, `${sql}\n-- edited\n`);
      expect(run(['--check', same]).status).toBe(0);
      expect(run(['--check', diff]).status).toBe(1);
      expect(run(['--check']).status).toBe(1);
      expect(run(['--bogus']).status).toBe(1);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

// ---- The generator, on the file and its one-edit variants -------------------------------------
describe('build-insights.mjs (step 3)', () => {
  let baseParses: boolean | undefined;
  const expectBaseParses = () => {
    if (baseParses === undefined) baseParses = callExport(script, 'parseInsights', [TEXT()]).ok;
    expect(baseParses).toBe(true);
  };
  const rejects = (yamlText: string, contains?: string) => {
    expectBaseParses();
    const err = callError('parseInsights', [yamlText]);
    if (contains) expect(err).toContain(contains);
  };

  describe('rejections', () => {
    it.each([
      ['top level', (d: Doc) => (loose(d).x = 1)],
      ['method', (d: Doc) => (loose(d.method).x = 1)],
      ['items', (d: Doc) => (d.method.items.x = { ...d.method.items.sales_up })],
      ['an item', (d: Doc) => (loose(d.method.items.margin_up).x = 'more')],
      ['limits', (d: Doc) => (d.method.limits.x = 1)],
      ['health_limits', (d: Doc) => (d.method.health_limits.x = 'margin_watch_points')],
    ])('unknown key in %s: unknown key "x"', (_where, edit) => {
      rejects(variant(edit), 'unknown key "x"');
    });

    it.each([
      ...METHOD_KEYS.map((k): [string, (d: Doc) => void] => [k, (d) => delete loose(d.method)[k]]),
      ...CODES.map((k): [string, (d: Doc) => void] => [k, (d) => delete d.method.items[k]]),
      ...ITEM_KEYS.map((k): [string, (d: Doc) => void] => [k, (d) => delete loose(d.method.items.buying_ahead)[k]]),
      ...Object.keys(LIMITS).map((k): [string, (d: Doc) => void] => [k, (d) => delete d.method.limits[k]]),
      ...Object.keys(HEALTH_LIMITS).map((k): [string, (d: Doc) => void] => [k, (d) => delete d.method.health_limits[k]]),
    ])('missing key "%s"', (key, edit) => {
      rejects(variant(edit), `missing key "${key}"`);
    });
    it('missing method', () => rejects(variant((d) => delete loose(d).method), 'missing key "method"'));

    it.each([
      ['the whole file empty', () => ''],
      ['the whole file blank', () => '  \n\n'],
      ...TEXTS.map((k): [string, () => string] => [`${k} empty`, () => variant((d) => (d.method[k] = ''))]),
      ['summary blank', () => variant((d) => (d.method.summary = '   '))],
      ['order null', () => variant((d) => (loose(d.method).order = null))],
      ...(['limit', 'rule', 'why'] as const).map((k): [string, () => string] => [
        `items.expenses_up.${k} empty`,
        () => variant((d) => (d.method.items.expenses_up[k] = '')),
      ]),
      ['items.stock_faster.why blank', () => variant((d) => (d.method.items.stock_faster.why = ' '))],
    ])('empty text throws (%s)', (_c, make) => {
      rejects(make());
    });

    it.each([
      ['supplier_share kind good', (d: Doc) => (d.method.items.supplier_share.kind = 'good')],
      ['sales_up kind watch', (d: Doc) => (d.method.items.sales_up.kind = 'watch')],
      ['a kind that is neither', (d: Doc) => (d.method.items.margin_up.kind = 'news')],
      ['a figure added', (d: Doc) => d.method.items.sales_up.figures.push('gross_margin_pct_90d')],
      ['a figure removed', (d: Doc) => d.method.items.buying_ahead.figures.pop()],
      ['a figure replaced', (d: Doc) => (d.method.items.supplier_share.figures = ['top3_customer_share_pct'])],
      ['figures not a list', (d: Doc) => (loose(d.method.items.expenses_up).figures = 'expenses_mtd')],
      ['figures empty', (d: Doc) => (d.method.items.unsold_stock.figures = [])],
      ['items reordered', (d: Doc) => {
        const { supplier_share: s, ...rest } = d.method.items;
        d.method.items = { ...rest, supplier_share: s };
      }],
    ])('an item that differs from the spec table throws (I1, I2: %s)', (_c, edit) => {
      rejects(variant(edit));
    });

    it.each([
      ['a name r1-health.yaml lacks', (d: Doc) => (d.method.health_limits.margin_up = 'margin_watch_pts')],
      ['an empty name', (d: Doc) => (d.method.health_limits.stock_faster = '')],
      ['a number instead of a name', (d: Doc) => (loose(d.method.health_limits).buying_ahead = 20)],
      ['a health method key that is not a limit', (d: Doc) => (d.method.health_limits.collections_faster = 'min_rated')],
    ])('a health_limits value that is not a limit name of r1-health.yaml throws (I2: %s)', (_c, edit) => {
      rejects(variant(edit));
    });

    it.each([
      ...Object.keys(LIMITS).map((k): [string, (d: Doc) => void] => [`${k} = 0`, (d) => (d.method.limits[k] = 0)]),
      ['share_pct = -60', (d: Doc) => (d.method.limits.share_pct = -60)],
      ['sales_up_pct = "10"', (d: Doc) => (loose(d.method.limits).sales_up_pct = '10')],
      ['ahead_points = null', (d: Doc) => (loose(d.method.limits).ahead_points = null)],
      ['expenses_from_day = 29', (d: Doc) => (d.method.limits.expenses_from_day = 29)],
      ['expenses_from_day = 31', (d: Doc) => (d.method.limits.expenses_from_day = 31)],
      ['expenses_from_day = 10.5', (d: Doc) => (d.method.limits.expenses_from_day = 10.5)],
    ])('a limit that is not a positive number, or a day outside whole 1-28, throws (%s)', (_c, edit) => {
      rejects(variant(edit));
    });
  });

  it.each([
    ['expenses_from_day 1', (d: Doc) => (d.method.limits.expenses_from_day = 1)],
    ['expenses_from_day 28', (d: Doc) => (d.method.limits.expenses_from_day = 28)],
    ['a fractional share_up_points', (d: Doc) => (d.method.limits.share_up_points = 7.5)],
    ['a fractional sales_up_pct', (d: Doc) => (d.method.limits.sales_up_pct = 12.5)],
    ['another health limit name', (d: Doc) => (d.method.health_limits.stock_faster = 'stock_days_act_pct')],
  ])('accepts %s', (_c, edit) => {
    expect(() => call('parseInsights', [variant(edit)])).not.toThrow();
  });

  describe('lock', () => {
    it.each([
      ['a limit', (d: Doc) => (d.method.limits.share_pct = 65)],
      ['a health limit name', (d: Doc) => (d.method.health_limits.stock_faster = 'stock_days_act_pct')],
      ['a rule sentence', (d: Doc) => (d.method.items.sales_up.rule = `${d.method.items.sales_up.rule} Really.`)],
      ['a why sentence', (d: Doc) => (d.method.items.margin_up.why = `${d.method.items.margin_up.why} Indeed.`)],
      ['the summary', (d: Doc) => (d.method.summary = `${d.method.summary} One more sentence.`)],
    ])('a changed %s at the same version fails checkLock, updateLock and renderSql', (_c, edit) => {
      const lock = lockFrom(DOC());
      expect(() => call('checkLock', [call('parseInsights', [TEXT()]), lock])).not.toThrow();
      const yamlText = variant(edit);
      const a = call('parseInsights', [yamlText]) as Insights;
      expect(a.definition_sha).not.toBe(shaOf(DOC()));
      expect(callError('checkLock', [a, lock])).toContain('changed without a new version');
      expect(callError('updateLock', [a, lock])).toContain('changed without a new version');
      expect(callError('renderSql', [yamlText, lock])).toContain('changed without a new version');
    });

    it('a changed provisional reference or date needs no new version', () => {
      const lock = lockFrom(DOC());
      const changedRef = variant((d) => {
        d.method.provisional_ref = 'CA-7';
        d.method.provisional_on = '2027-01-05';
      });
      const a = call('parseInsights', [changedRef]) as Insights;
      expect(a.definition_sha).toBe(shaOf(DOC()));
      expect(() => call('checkLock', [a, lock])).not.toThrow();
      const sql = call('renderSql', [changedRef, lock]) as string;
      expect(sql).toContain("'CA-7'");
      expect(sql).toContain("'2027-01-05'");
    });

    it('a bumped version is not in the lock until updateLock adds it, keeping the old sha', () => {
      const lock = lockFrom(DOC());
      const bumped = variant((d) => {
        d.method.version = 2;
        d.method.limits.share_pct = 65;
      });
      const a = call('parseInsights', [bumped]) as Insights;
      expect(callError('checkLock', [a, lock])).toContain('not in the lock file');
      expect(callError('renderSql', [bumped, lock])).toContain('not in the lock file');
      const next = call('updateLock', [a, lock]) as Lock;
      expect(next).toEqual({ '1': lock['1'], '2': shaOf(YAML.parse(bumped) as Doc) });
      expect(() => call('checkLock', [a, next])).not.toThrow();
      const sql2 = call('renderSql', [bumped, next]) as string;
      expect(lower(statements(sql2)[0])).toMatch(/\bversion (<>|!=) 2\b/);
    });
  });

  describe('renderSql', () => {
    let sql: string;
    let stmts: string[];
    const findAll = (prefix: string) => stmts.filter((s) => lower(s).startsWith(prefix));
    beforeAll(() => {
      try {
        sql = call('renderSql', [TEXT(), lockFrom(DOC())]) as string;
      } catch {
        sql = '';
      }
      stmts = statements(sql);
    });

    it('is byte-identical across runs', () => {
      expect(sql).not.toBe('');
      expect(call('renderSql', [TEXT(), lockFrom(DOC())]) as string).toBe(sql);
    });

    it('first clears is_current on other versions, then inserts the method with on conflict do nothing', () => {
      const clears = findAll('update metrics.insight_method set is_current = false where');
      expect(clears).toHaveLength(1);
      expect(lower(clears[0])).toMatch(/\bversion (<>|!=) 1\b/);
      const methods = findAll('insert into metrics.insight_method ');
      expect(methods).toHaveLength(1);
      expect(stmts.indexOf(clears[0])).toBeLessThan(stmts.indexOf(methods[0]));
      const m = methods[0];
      const cols = columnsOf(m);
      expect(cols).toEqual(expect.arrayContaining(['version', 'definition', 'definition_sha']));
      expect(cols.every((c) => ['version', 'definition', 'definition_sha', 'is_current'].includes(c))).toBe(true);
      expect(lower(m)).toMatch(/ on conflict do nothing$/);
      expect(tupleCount(m)).toBe(1);
      // The seeded definition equals the file: its canonical JSON, quotes escaped, and its sha.
      expect(m).toContain(lit(canonicalJson(definitionOf(DOC()))));
      expect(m).toContain(lit(shaOf(DOC())));
    });

    it('inserts one provisional OWNER-1 certification dated 2026-12-25, on conflict do nothing', () => {
      const certs = findAll('insert into metrics.insight_certification ');
      expect(certs).toHaveLength(1);
      const c = certs[0];
      const cols = columnsOf(c);
      expect(sorted(cols)).toEqual(sorted(['version', 'level', 'approved_by_ref', 'approved_on']));
      const values: Record<string, string | number> = {
        version: 1,
        level: 'provisional',
        approved_by_ref: 'OWNER-1',
        approved_on: '2026-12-25',
      };
      expect(c).toMatch(tupleRe(cols.map((k) => values[k])));
      expect(tupleCount(c)).toBe(1);
      expect(lower(c)).toMatch(/ on conflict do nothing$/);
      expect(stmts.indexOf(c)).toBeGreaterThan(stmts.indexOf(findAll('insert into metrics.insight_method ')[0]));
    });

    it('writes nothing else: only the update and the two inserts above', () => {
      expect(stmts).toHaveLength(3);
      for (const s of stmts) {
        expect([s.slice(0, 60), /^(update|insert into) metrics\.(insight_method|insight_certification)\b/.test(lower(s))]).toEqual([
          s.slice(0, 60),
          true,
        ]);
      }
    });

    it('escapes quotes in every text it writes', () => {
      const quoted = variant((d) => {
        d.method.items.unsold_stock.why = `${d.method.items.unsold_stock.why} The owner's call; a shop's (own) books.`;
        d.method.order = `${d.method.order} It's the owner's page.`;
      });
      const out = call('renderSql', [quoted, lockFrom(YAML.parse(quoted) as Doc)]) as string;
      expect(out).toContain("The owner''s call; a shop''s (own) books.");
      expect(out).toContain("It''s the owner''s page.");
      expect(statements(out).join(' ')).not.toMatch(/[^']'s /);
      expect(statements(out).map((s) => lower(s).slice(0, 40))).toEqual(stmts.map((s) => lower(s).slice(0, 40)));
    });
  });
});

// ---- Step 4 (PR-F database): the seed migration equals the generator output --------------------
describe('insight migrations (step 4)', () => {
  const files = () => readdirSync(migrations);
  const ts = (f: string) => f.slice(0, 14);

  it('exactly one *_insight_rules.sql and one *_insight_seed.sql, after 05b\'s health_screens, rules before seed, with rollbacks', () => {
    const rules = files().filter((f) => /^\d{14}_insight_rules\.sql$/.test(f));
    const seeds = files().filter((f) => /^\d{14}_insight_seed\.sql$/.test(f));
    expect([rules.length, seeds.length]).toEqual([1, 1]);
    const last05b = files().filter((f) => /^\d{14}_health_screens\.sql$/.test(f));
    expect(last05b).toHaveLength(1);
    expect(ts(rules[0]) > ts(last05b[0])).toBe(true);
    expect(ts(seeds[0]) > ts(rules[0])).toBe(true);
    for (const f of [...rules, ...seeds]) {
      expect([f, existsSync(path.join(rollbacks, f.replace(/\.sql$/, '.down.sql')))]).toEqual([f, true]);
    }
  });

  it('--check finds the seed migration equal to the generated SQL', () => {
    const seeds = files().filter((f) => /^\d{14}_insight_seed\.sql$/.test(f));
    expect(seeds).toHaveLength(1);
    const run = spawnSync(process.execPath, [script, '--check', path.join(migrations, seeds[0])], {
      cwd: repoRoot,
      encoding: 'utf8',
      timeout: 20_000,
    });
    expect({ status: run.status, stderr: run.stderr }).toEqual({ status: 0, stderr: '' });
  });
});
