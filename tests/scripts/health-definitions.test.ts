/**
 * 05a plan step 1 (PR-A, AC-15): the health rating rules file and its generator.
 * Interface: plan.md "Interfaces" (Rules file, Generator `build-health.mjs`); numbers: spec.md "Rules"
 * table, AC-5 and AC-8; ranges: spec.md "Sector ranges"; columns: design/m1-health_rules.sql.
 * - `packages/metrics/r1-health.yaml`: byte-identical copy of design/r1-health.yaml.
 * - `packages/metrics/health.lock.json`: { "<version>": "<sha>" }.
 * - `scripts/metrics/build-health.mjs`: parseHealth, checkLock, updateLock, renderSql (called through
 *   tests/scripts/helpers/call-export.mjs) and the CLI (no argument / `--check <file>` / `--lock`).
 * `definition_sha` is recomputed here independently: sha256 of `method` without `version`,
 * `provisional_ref` and `provisional_on`, as compact JSON with keys sorted at every level.
 * The generator tests start from the design text (always present), so before code they fail only
 * because the script is missing.
 */
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import YAML from 'yaml';

import { callExport } from './helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'metrics', 'build-health.mjs');
const yamlPath = path.join(repoRoot, 'packages', 'metrics', 'r1-health.yaml');
const lockPath = path.join(repoRoot, 'packages', 'metrics', 'health.lock.json');
const designPath = path.join(repoRoot, 'sdlc', 'features', '05-health-score', 'design', 'r1-health.yaml');
const DESIGN = readFileSync(designPath, 'utf8');

type Range = {
  vital: string;
  sector: string;
  business_type: string;
  low: number;
  high: number;
  unit: string;
  confidence: string;
  source: string;
  source_period: string;
  basis_note: string;
};
type Method = {
  version: number;
  provisional_ref: string;
  provisional_on: string;
  summary: string;
  vitals: Record<string, string>;
  score: string;
  points: Record<string, number>;
  bands: Record<string, number>;
  min_rated: number;
  limits: Record<string, number>;
};
type Doc = { method: Method; ranges: Range[] };
type Health = {
  version: number;
  definition: Record<string, unknown>;
  definition_sha: string;
  provisionalRef: string;
  provisionalOn: string;
  ranges: Range[];
};
type Lock = Record<string, string>;

// ---- Pinned numbers (literal, from spec.md; never read from the file under test) -------------
const LIMITS = {
  cash_watch_ratio: 1.5, // Rules: cash < 1.5 x (overdue + due in 7 days)
  no_due_date_max_pct: 10, // AC-8
  untracked_suppliers_max_pct: 10, // AC-8
  margin_watch_points: 0.5,
  margin_act_points: 1.5,
  debtor_days_watch_pct: 15,
  debtor_days_act_pct: 30,
  overdue_watch_pct: 25,
  overdue_act_pct: 50,
  stock_days_watch_pct: 20,
  stock_days_act_pct: 40,
  unsold_watch_pct: 10,
  unsold_act_pct: 25,
};
const POINTS = { healthy: 25, watch: 15, act_now: 5 }; // AC-5
const BANDS = { healthy: 75, fair: 50 }; // Rules: Bands
const MIN_RATED = 3; // AC-5
// spec.md "Sector ranges (electronics)": [vital, business_type, low, high, unit]
const RANGES: [string, string, number, number, string][] = [
  ['margin', 'distributor', 3, 6, 'percent'],
  ['collections', 'distributor', 38, 53, 'days'],
  ['stock', 'distributor', 22, 62, 'days'],
  ['margin', 'retailer', 14, 17, 'percent'],
  ['collections', 'retailer', 0, 9, 'days'],
  ['stock', 'retailer', 65, 135, 'days'],
];
const METHOD_KEYS = [
  'version',
  'provisional_ref',
  'provisional_on',
  'summary',
  'vitals',
  'score',
  'points',
  'bands',
  'min_rated',
  'limits',
];
const RANGE_KEYS = [
  'vital',
  'sector',
  'business_type',
  'low',
  'high',
  'unit',
  'confidence',
  'source',
  'source_period',
  'basis_note',
];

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
const rangeKey = (r: { vital: string; business_type: string }) => `${r.vital}/${r.business_type}`;
const byKey = (rs: Range[]) => [...rs].sort((a, b) => (rangeKey(a) < rangeKey(b) ? -1 : 1));

/** Design text with one edit, re-serialised. */
function variant(edit: (doc: Doc) => void): string {
  const doc = YAML.parse(DESIGN) as Doc;
  edit(doc);
  return YAML.stringify(doc);
}
const loose = (x: object) => x as unknown as Record<string, unknown>;

/**
 * Every number in the plain-language text, in order, against the numbers it must state. Order
 * matters, so swapping a Watch and an Act now number in the text is caught too. Numbers that are
 * not rules (7 days, 90 days, 3 previous months, scaled to 100) are fixed.
 */
function textNumberProblems(m: Method): string[] {
  const L = m.limits;
  const P = m.points;
  const B = m.bands;
  const want: Record<string, [string, number[]]> = {
    summary: [m.summary, [3]],
    'vitals.cash': [m.vitals.cash, [7, L.cash_watch_ratio, L.no_due_date_max_pct, L.untracked_suppliers_max_pct]],
    'vitals.margin': [m.vitals.margin, [90, L.margin_act_points, L.margin_watch_points]],
    'vitals.collections': [
      m.vitals.collections,
      [L.overdue_act_pct, L.debtor_days_act_pct, L.overdue_watch_pct, L.debtor_days_watch_pct],
    ],
    'vitals.stock': [
      m.vitals.stock,
      [L.unsold_act_pct, 90, L.stock_days_act_pct, L.unsold_watch_pct, L.stock_days_watch_pct],
    ],
    score: [m.score, [P.healthy, P.watch, P.act_now, 100, m.min_rated, B.healthy, B.fair, B.healthy - 1, B.fair]],
  };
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
/** Column list of an `insert into <table> (cols) values` statement. */
function columnsOf(stmt: string): string[] {
  const m = /^insert into [a-z_.]+ \(([^)]*)\)/i.exec(stmt);
  return m ? m[1].split(',').map((c) => c.trim().toLowerCase()) : [];
}
/** Number of top-level value tuples after `values`. */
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
/** A tuple with these values in this order; optional casts, numbers optionally quoted. */
function tupleRe(values: (string | number)[]): RegExp {
  const cast = "(?:::[a-z_.]+)?";
  const parts = values.map((v) =>
    typeof v === 'number' ? `'?${reEsc(String(v))}'?${cast}` : `${reEsc(lit(v))}${cast}`,
  );
  return new RegExp(`\\(\\s*${parts.join('\\s*,\\s*')}\\s*\\)`, 'g');
}

// ---- Harness control (green before code by design) --------------------------------------------
// The text-number check passes the design text and catches a limit changed without its text, a text
// changed without its limit, and swapped Watch/Act numbers, so its pass on the real file is not vacuous.
it('control: the text-number check passes the design text and catches each kind of mismatch', () => {
  const doc = YAML.parse(DESIGN) as Doc;
  expect(textNumberProblems(doc.method)).toEqual([]);
  const limitOnly = YAML.parse(DESIGN) as Doc;
  limitOnly.method.limits.overdue_act_pct = 60;
  expect(textNumberProblems(limitOnly.method)).toEqual([expect.stringContaining('vitals.collections')]);
  const textOnly = YAML.parse(DESIGN) as Doc;
  textOnly.method.vitals.cash = textOnly.method.vitals.cash.replace('1.5 times', '2 times');
  expect(textNumberProblems(textOnly.method)).toEqual([expect.stringContaining('vitals.cash')]);
  const swapped = YAML.parse(DESIGN) as Doc;
  swapped.method.vitals.margin = swapped.method.vitals.margin
    .replace('more than 1.5 points', 'more than X points')
    .replace('more than 0.5 points', 'more than 1.5 points')
    .replace('more than X points', 'more than 0.5 points');
  expect(textNumberProblems(swapped.method)).toEqual([expect.stringContaining('vitals.margin')]);
  const pointsOnly = YAML.parse(DESIGN) as Doc;
  pointsOnly.method.points.watch = 10;
  expect(textNumberProblems(pointsOnly.method)).toEqual([expect.stringContaining('score')]);
  const bandsOnly = YAML.parse(DESIGN) as Doc;
  bandsOnly.method.bands.healthy = 80;
  expect(textNumberProblems(bandsOnly.method)).toEqual([expect.stringContaining('score')]);
  const minOnly = YAML.parse(DESIGN) as Doc;
  minOnly.method.min_rated = 2;
  expect(textNumberProblems(minOnly.method)).toEqual([expect.stringContaining('score')]);
});

// ---- The rules file ---------------------------------------------------------------------------
describe('packages/metrics/r1-health.yaml (step 1)', () => {
  let text: string;
  let doc: Doc;
  beforeAll(() => {
    text = readFileSync(yamlPath, 'utf8');
    doc = YAML.parse(text) as Doc;
  });

  it('is byte-identical to the approved design text', () => {
    expect(readFileSync(yamlPath).equals(readFileSync(designPath))).toBe(true);
  });

  it('has exactly the top-level keys method and ranges, and the method keys of the interface', () => {
    expect(sorted(Object.keys(doc))).toEqual(['method', 'ranges']);
    expect(sorted(Object.keys(doc.method))).toEqual(sorted(METHOD_KEYS));
    expect(sorted(Object.keys(doc.method.vitals))).toEqual(sorted(['cash', 'margin', 'collections', 'stock']));
  });

  it('is version 1, provisional OWNER-1 on 2026-12-25', () => {
    expect({
      version: doc.method.version,
      ref: doc.method.provisional_ref,
      on: doc.method.provisional_on,
    }).toEqual({ version: 1, ref: 'OWNER-1', on: '2026-12-25' });
  });

  it('holds the limits, points, bands and min_rated of the spec, as literal numbers', () => {
    expect(doc.method.limits).toEqual(LIMITS);
    expect(doc.method.points).toEqual(POINTS);
    expect(doc.method.bands).toEqual(BANDS);
    expect(doc.method.min_rated).toBe(MIN_RATED);
  });

  it('states in its plain-language text exactly the numbers under limits, points, bands and min_rated', () => {
    expect(textNumberProblems(doc.method)).toEqual([]);
  });

  it('holds the six electronics ranges of the spec, each complete, likely at best, none for cash', () => {
    expect(doc.ranges).toHaveLength(RANGES.length);
    const got = doc.ranges.map((r) => [r.vital, r.business_type, r.low, r.high, r.unit]);
    expect(got).toEqual(expect.arrayContaining(RANGES));
    for (const r of doc.ranges) {
      expect([rangeKey(r), sorted(Object.keys(r))]).toEqual([rangeKey(r), sorted(RANGE_KEYS)]);
      expect([rangeKey(r), r.sector, r.confidence]).toEqual([rangeKey(r), 'electronics', 'likely']);
      for (const k of ['source', 'source_period', 'basis_note'] as const) {
        expect([rangeKey(r), k, r[k].trim().length > 0]).toEqual([rangeKey(r), k, true]);
      }
    }
  });

  it('lock file is { "1": <independently computed sha> }', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    expect(lock).toEqual({ '1': shaOf(doc) });
  });

  it('parseHealth returns the interface fields with the same sha, and checkLock passes', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    const h = call('parseHealth', [text]) as Health;
    expect(sorted(Object.keys(h))).toEqual(
      sorted(['version', 'definition', 'definition_sha', 'provisionalRef', 'provisionalOn', 'ranges']),
    );
    expect(h.version).toBe(1);
    expect(h.definition).toEqual(definitionOf(doc));
    expect(h.definition_sha).toBe(shaOf(doc));
    expect([h.provisionalRef, h.provisionalOn]).toEqual(['OWNER-1', '2026-12-25']);
    expect(byKey(h.ranges)).toEqual(byKey(doc.ranges));
    expect(() => call('checkLock', [h, lock])).not.toThrow();
  });

  it('CLI with no argument prints renderSql of the file and lock; --check exits 0 on it and 1 on a different file', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    const sql = call('renderSql', [text, lock]) as string;
    const run = (args: string[]) =>
      spawnSync(process.execPath, [script, ...args], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000 });
    const printed = run([]);
    expect({ status: printed.status, same: printed.stdout === sql }).toEqual({ status: 0, same: true });
    const dir = mkdtempSync(path.join(tmpdir(), 'health-defs-'));
    try {
      const same = path.join(dir, 'same.sql');
      const diff = path.join(dir, 'diff.sql');
      writeFileSync(same, sql);
      writeFileSync(diff, `${sql}\n-- edited\n`);
      expect(run(['--check', same]).status).toBe(0);
      expect(run(['--check', diff]).status).toBe(1);
      expect(run(['--bogus']).status).toBe(1);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

// ---- The generator, on the design text and its one-edit variants ------------------------------
describe('build-health.mjs (step 1)', () => {
  const doc = YAML.parse(DESIGN) as Doc;
  const lock = lockFrom(doc);
  // Each rejection test first needs the unedited text to parse, so a missing script cannot pass it.
  let baseParses: boolean | undefined;
  const expectBaseParses = () => {
    if (baseParses === undefined) baseParses = callExport(script, 'parseHealth', [DESIGN]).ok;
    expect(baseParses).toBe(true);
  };

  it('parseHealth of the design text matches the independent definition and sha', () => {
    const h = call('parseHealth', [DESIGN]) as Health;
    expect(h.definition).toEqual(definitionOf(doc));
    expect(h.definition).not.toHaveProperty('version');
    expect(h.definition).not.toHaveProperty('provisional_ref');
    expect(h.definition).not.toHaveProperty('provisional_on');
    expect(h.definition_sha).toBe(shaOf(doc));
  });

  describe('rejections', () => {
    const unknown: [string, string][] = [
      ['top level', variant((d) => (loose(d).x = 1))],
      ['method', variant((d) => (loose(d.method).x = 1))],
      ['vitals', variant((d) => (d.method.vitals.x = 'Some text.'))],
      ['points', variant((d) => (d.method.points.x = 1))],
      ['bands', variant((d) => (d.method.bands.x = 1))],
      ['limits', variant((d) => (d.method.limits.x = 1))],
      ['a range', variant((d) => (loose(d.ranges[0]).x = 'y'))],
    ];
    it.each(unknown)('unknown key in %s: unknown key "x"', (_where, yamlText) => {
      expectBaseParses();
      expect(callError('parseHealth', [yamlText])).toContain('unknown key "x"');
    });

    const missing: [string, string][] = [
      ['method', variant((d) => delete loose(d).method)],
      ['ranges', variant((d) => delete loose(d).ranges)],
      ...METHOD_KEYS.map((k): [string, string] => [k, variant((d) => delete loose(d.method)[k])]),
      ['stock', variant((d) => delete d.method.vitals.stock)],
      ['act_now', variant((d) => delete d.method.points.act_now)],
      ['fair', variant((d) => delete d.method.bands.fair)],
      ['unsold_act_pct', variant((d) => delete d.method.limits.unsold_act_pct)],
      ['cash_watch_ratio', variant((d) => delete d.method.limits.cash_watch_ratio)],
      ...RANGE_KEYS.map((k): [string, string] => [k, variant((d) => delete loose(d.ranges[2])[k])]),
    ];
    it.each(missing)('missing key "%s"', (key, yamlText) => {
      expectBaseParses();
      expect(callError('parseHealth', [yamlText])).toContain(`missing key "${key}"`);
    });

    const notPositive: [string, string][] = [
      ['cash_watch_ratio = 0', variant((d) => (d.method.limits.cash_watch_ratio = 0))],
      ['no_due_date_max_pct = -5', variant((d) => (d.method.limits.no_due_date_max_pct = -5))],
      ['untracked_suppliers_max_pct = "10"', variant((d) => (loose(d.method.limits).untracked_suppliers_max_pct = '10'))],
      ['margin_watch_points = 0', variant((d) => (d.method.limits.margin_watch_points = 0))],
      ['unsold_watch_pct = null', variant((d) => (loose(d.method.limits).unsold_watch_pct = null))],
    ];
    it.each(notPositive)('a limit that is not a positive number throws (%s)', (_c, yamlText) => {
      expectBaseParses();
      callError('parseHealth', [yamlText]);
    });

    const watchNotBelow: [string, string][] = [
      ['margin equal', variant((d) => (d.method.limits.margin_watch_points = 1.5))],
      ['debtor days above', variant((d) => (d.method.limits.debtor_days_watch_pct = 31))],
      ['debtor days act lowered to watch', variant((d) => (d.method.limits.debtor_days_act_pct = 15))],
      ['overdue equal', variant((d) => (d.method.limits.overdue_watch_pct = 50))],
      ['stock days above', variant((d) => (d.method.limits.stock_days_watch_pct = 45))],
      ['unsold equal', variant((d) => (d.method.limits.unsold_watch_pct = 25))],
    ];
    it.each(watchNotBelow)('a Watch limit not below its Act now limit (%s)', (_c, yamlText) => {
      expectBaseParses();
      expect(callError('parseHealth', [yamlText])).toContain('watch limit must be below act limit');
    });

    const other: [string, string][] = [
      ['points: watch above healthy', variant((d) => (d.method.points.watch = 30))],
      ['points: act_now above watch', variant((d) => (d.method.points.act_now = 20))],
      ['bands: fair equal to healthy', variant((d) => (d.method.bands.fair = 75))],
      ['bands: fair above healthy', variant((d) => (d.method.bands.fair = 80))],
      ['min_rated 0', variant((d) => (d.method.min_rated = 0))],
      ['min_rated 5', variant((d) => (d.method.min_rated = 5))],
    ];
    it.each(other)('%s throws', (_c, yamlText) => {
      expectBaseParses();
      callError('parseHealth', [yamlText]);
    });

    const badRange: [string, string][] = [
      ['low > high', variant((d) => (d.ranges[0].low = 7))],
      ['duplicate vital and type', variant((d) => d.ranges.push(structuredClone(d.ranges[3])))],
      ['a cash range', variant((d) => d.ranges.push({ ...structuredClone(d.ranges[0]), vital: 'cash' }))],
      ['confidence certain', variant((d) => (d.ranges[1].confidence = 'certain'))],
      [
        'type distributor_retailer',
        variant((d) => d.ranges.push({ ...structuredClone(d.ranges[0]), business_type: 'distributor_retailer' })),
      ],
      ['empty source', variant((d) => (d.ranges[4].source = ''))],
      ['blank source', variant((d) => (d.ranges[4].source = '   '))],
      ['empty basis_note', variant((d) => (d.ranges[5].basis_note = ''))],
      ['blank basis_note', variant((d) => (d.ranges[5].basis_note = '  '))],
      ['no entries at all', variant((d) => (d.ranges = []))],
    ];
    it.each(badRange)('a range with %s: invalid range', (_c, yamlText) => {
      expectBaseParses();
      expect(callError('parseHealth', [yamlText])).toContain('invalid range');
    });
  });

  // Boundaries next to the rejections: these differ from them in the one respect and are accepted.
  it.each([
    ['min_rated 1', variant((d) => (d.method.min_rated = 1))],
    ['min_rated 4', variant((d) => (d.method.min_rated = 4))],
    ['a range with low equal to high', variant((d) => (d.ranges[0].low = 6))],
    ['a range with confidence uncertain', variant((d) => (d.ranges[1].confidence = 'uncertain'))],
  ])('accepts %s', (_c, yamlText) => {
    expect(() => call('parseHealth', [yamlText])).not.toThrow();
  });

  describe('lock', () => {
    const changedLimit = variant((d) => (d.method.limits.overdue_act_pct = 60));
    const changedSentence = variant(
      (d) => (d.method.vitals.margin = d.method.vitals.margin.replace('A steady', 'A stable')),
    );
    const changedSummary = variant((d) => (d.method.summary = `${d.method.summary} One more sentence.`));
    const changedPoints = variant((d) => (d.method.points.watch = 10));

    it.each([
      ['a limit', changedLimit],
      ['a vital sentence', changedSentence],
      ['the summary', changedSummary],
      ['points', changedPoints],
    ])('a changed %s at the same version fails checkLock, updateLock and renderSql', (_c, yamlText) => {
      // Control: the unedited text passes against the same lock, so the failure below is the edit.
      expect(() => call('checkLock', [call('parseHealth', [DESIGN]), lock])).not.toThrow();
      const h = call('parseHealth', [yamlText]) as Health;
      expect(h.definition_sha).not.toBe(shaOf(doc));
      expect(callError('checkLock', [h, lock])).toContain('changed without a new version');
      expect(callError('updateLock', [h, lock])).toContain('changed without a new version');
      expect(callError('renderSql', [yamlText, lock])).toContain('changed without a new version');
    });

    it('a changed range or provisional reference needs no new version', () => {
      const changedRange = variant((d) => {
        d.ranges[0].high = 7;
        d.ranges[0].basis_note = 'A different note.';
      });
      const changedRef = variant((d) => {
        d.method.provisional_ref = 'CA-7';
        d.method.provisional_on = '2027-01-05';
      });
      for (const yamlText of [changedRange, changedRef]) {
        const h = call('parseHealth', [yamlText]) as Health;
        expect(h.definition_sha).toBe(shaOf(doc));
        expect(() => call('checkLock', [h, lock])).not.toThrow();
      }
      const sql = call('renderSql', [changedRange, lock]) as string;
      expect(sql).toContain("'A different note.'");
      expect(sql).not.toContain(lit(doc.ranges[0].basis_note));
    });

    it('a bumped version is not in the lock until updateLock adds it, keeping the old sha', () => {
      const bumped = variant((d) => {
        d.method.version = 2;
        d.method.limits.overdue_act_pct = 60;
      });
      const h = call('parseHealth', [bumped]) as Health;
      expect(callError('checkLock', [h, lock])).toContain('not in the lock file');
      expect(callError('renderSql', [bumped, lock])).toContain('not in the lock file');
      const next = call('updateLock', [h, lock]) as Lock;
      const sha2 = shaOf(YAML.parse(bumped) as Doc);
      expect(next).toEqual({ '1': lock['1'], '2': sha2 });
      expect(() => call('checkLock', [h, next])).not.toThrow();
    });
  });

  describe('renderSql', () => {
    let sql: string;
    let stmts: string[];
    beforeAll(() => {
      sql = call('renderSql', [DESIGN, lock]) as string;
      stmts = statements(sql);
    });
    const find = (prefix: string) => stmts.findIndex((s) => lower(s).startsWith(prefix));
    const findAll = (prefix: string) => stmts.filter((s) => lower(s).startsWith(prefix));

    it('is byte-identical across runs', () => {
      expect(call('renderSql', [DESIGN, lock]) as string).toBe(sql);
    });

    it('first clears is_current on other versions, then inserts the method with on conflict do nothing', () => {
      const clear = find('update metrics.health_method set is_current = false where');
      expect(clear).toBeGreaterThanOrEqual(0);
      expect(lower(stmts[clear])).toMatch(/\bversion (<>|!=) 1\b/);
      const methods = findAll('insert into metrics.health_method ');
      expect(methods).toHaveLength(1);
      const ins = stmts.indexOf(methods[0]);
      expect(clear).toBeLessThan(ins);
      const m = methods[0];
      const cols = columnsOf(m);
      expect(cols).toEqual(expect.arrayContaining(['version', 'definition', 'definition_sha']));
      expect(sorted(cols).every((c) => ['version', 'definition', 'definition_sha', 'is_current'].includes(c))).toBe(true);
      expect(lower(m)).toMatch(/ on conflict do nothing$/);
      expect(tupleCount(m)).toBe(1);
      // The seeded definition equals the file: its canonical JSON, quotes escaped, and its sha.
      expect(m).toContain(lit(canonicalJson(definitionOf(doc))));
      expect(m).toContain(lit(shaOf(doc)));
    });

    it('inserts one provisional OWNER-1 certification dated 2026-12-25, on conflict do nothing', () => {
      const certs = findAll('insert into metrics.health_certification ');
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
      expect(stmts.indexOf(c)).toBeGreaterThan(find('insert into metrics.health_method '));
    });

    it('deletes all ranges, then inserts each range of the file exactly once', () => {
      const del = stmts.filter((s) => /^delete from metrics\.benchmark_range( where true)?$/.test(lower(s)));
      expect(del).toHaveLength(1);
      expect(stmts.filter((s) => lower(s).startsWith('delete from metrics.benchmark_range'))).toHaveLength(1);
      const inserts = findAll('insert into metrics.benchmark_range ');
      expect(inserts.length).toBeGreaterThan(0);
      const at = stmts.indexOf(del[0]);
      let rows = 0;
      for (const ins of inserts) {
        expect(stmts.indexOf(ins)).toBeGreaterThan(at);
        expect(sorted(columnsOf(ins))).toEqual(sorted(RANGE_KEYS));
        rows += tupleCount(ins);
      }
      expect(rows).toBe(doc.ranges.length);
      for (const r of doc.ranges) {
        const hits = inserts.reduce((n, ins) => {
          const cols = columnsOf(ins);
          const values = cols.map((k) => (r as unknown as Record<string, string | number>)[k]);
          return n + (ins.match(tupleRe(values)) ?? []).length;
        }, 0);
        expect([rangeKey(r), hits]).toEqual([rangeKey(r), 1]);
      }
    });

    it('writes nothing else: only the update, the delete and the inserts above', () => {
      for (const s of stmts) {
        expect([s.slice(0, 60), /^(update|delete from|insert into) metrics\.(health_method|health_certification|benchmark_range)\b/.test(lower(s))]).toEqual([
          s.slice(0, 60),
          true,
        ]);
      }
    });

    it('escapes quotes in every text it writes', () => {
      // The design summary already holds "business's"; add one in a range note and in a source.
      const quoted = variant((d) => {
        d.ranges[0].basis_note = "Owner's note; from a shop's books.";
        d.ranges[1].source = "Dealer's (survey)";
      });
      const out = call('renderSql', [quoted, lock]) as string;
      expect(out).toContain("Owner''s note; from a shop''s books.");
      expect(out).toContain("Dealer''s (survey)");
      expect(out).toContain("business''s own Tally books");
      expect(statements(out).join(' ')).not.toMatch(/[^']'s /); // no unescaped apostrophe-s in any statement
      // Quote-aware split still finds the same statements, so no literal ends early.
      expect(statements(out).map((s) => lower(s).slice(0, 40))).toEqual(stmts.map((s) => lower(s).slice(0, 40)));
    });
  });
});

// ---- Step 3 (PR-B): the M2 seed migration equals the generator output --------------------------
describe('M2 health seed migration (step 3)', () => {
  it('exactly one supabase/migrations/*_health_seed.sql exists and --check finds it equal to the generated SQL', () => {
    const migrations = path.join(repoRoot, 'supabase', 'migrations');
    const seeds = readdirSync(migrations).filter((f) => /^\d{14}_health_seed\.sql$/.test(f));
    expect(seeds).toHaveLength(1);
    const run = spawnSync(process.execPath, [script, '--check', path.join(migrations, seeds[0])], {
      cwd: repoRoot,
      encoding: 'utf8',
      timeout: 20_000,
    });
    expect({ status: run.status, stderr: run.stderr }).toEqual({ status: 0, stderr: '' });
  });
});
