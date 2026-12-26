/**
 * 06a plan step 1 (PR-A, AC-21): the action card rules file and its generator.
 * Interface: plan.md "Interfaces" (Rules file, Generator `build-actions.mjs`); numbers: spec.md "Rules"
 * table, AC-1, AC-5, AC-8, AC-9, AC-13 and the approved design text; columns and the keys the rules
 * read: design/m1-action_rules.sql.
 * - `packages/metrics/r1-actions.yaml`: byte-identical copy of design/r1-actions.yaml.
 * - `packages/metrics/actions.lock.json`: { "<version>": "<sha>" }.
 * - `scripts/metrics/build-actions.mjs`: parseActions, checkLock, updateLock, renderSql (called through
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
const script = path.join(repoRoot, 'scripts', 'metrics', 'build-actions.mjs');
const yamlPath = path.join(repoRoot, 'packages', 'metrics', 'r1-actions.yaml');
const lockPath = path.join(repoRoot, 'packages', 'metrics', 'actions.lock.json');
const featureDir = path.join(repoRoot, 'sdlc', 'features', '06-action-cards', 'design');
const designPath = path.join(featureDir, 'r1-actions.yaml');
const DESIGN = readFileSync(designPath, 'utf8');
const M1 = readFileSync(path.join(featureDir, 'm1-action_rules.sql'), 'utf8');

type Method = {
  version: number;
  provisional_ref: string;
  provisional_on: string;
  summary: string;
  rules: Record<string, string>;
  amounts: string;
  confidence: string;
  order: string;
  week: string;
  after: string;
  weights: Record<string, number>;
  holidays: string[];
  limits: Record<string, number>;
};
type Doc = { method: Method };
type Actions = {
  version: number;
  definition: Record<string, unknown>;
  definition_sha: string;
  provisionalRef: string;
  provisionalOn: string;
};
type Lock = Record<string, string>;

// ---- Pinned numbers (literal, from spec.md and the approved design text; never read from the file) --
const LIMITS = {
  min_amount_pct: 1, // spec C1, AC-1: at least 1% of the last 90 days' sales (bills and stock only)
  sales_fall_pct: 10, // Rules table, AC-1: more than 10% below the comparison
  max_per_week: 3, // AC-8
  day_gap: 2, // AC-9: due that day, then 2 and 4 days later
  wait_days: 14, // AC-13: done or already handled returns after 14 days
  not_relevant_days: 30, // AC-13
  reopen_days: 14, // C5: closes and comes back within 14 days = same card
};
const WEIGHTS = { high: 1, medium: 0.6 }; // AC-5 confidence weights (design `order`)
const HOLIDAYS = ['01-26', '08-15', '10-02']; // AC-9: 26 January, 15 August, 2 October
const RULES = ['supplier_bills', 'overdue_collections', 'unsold_stock', 'margin_fall', 'sales_fall']; // Rules table
const TEXTS = ['summary', 'amounts', 'confidence', 'order', 'week', 'after'] as const;
const METHOD_KEYS = [
  'version',
  'provisional_ref',
  'provisional_on',
  'summary',
  'rules',
  'amounts',
  'confidence',
  'order',
  'week',
  'after',
  'weights',
  'holidays',
  'limits',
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

/** Design text with one edit, re-serialised. */
function variant(edit: (doc: Doc) => void): string {
  const doc = YAML.parse(DESIGN) as Doc;
  edit(doc);
  return YAML.stringify(doc);
}
const loose = (x: object) => x as unknown as Record<string, unknown>;

const MONTHS = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const DATE_PHRASE = new RegExp(`\\b(\\d{1,2}) (${MONTHS.join('|')})\\b`, 'g');
/** "26 January" -> "01-26", in the order the text states them. */
const datesIn = (text: string) =>
  [...text.matchAll(DATE_PHRASE)].map(
    (x) => `${String(MONTHS.indexOf(x[2]) + 1).padStart(2, '0')}-${x[1].padStart(2, '0')}`,
  );
const numbersIn = (text: string) =>
  [...text.replace(DATE_PHRASE, ' ').matchAll(/\d+(?:\.\d+)?/g)].map((x) => Number(x[0]));

/**
 * Every number in the plain-language text, in order, against the numbers it must state; every date
 * ("26 January") against `holidays`. Order matters, so swapping two numbers in the text is caught too.
 * Numbers that are not rules are fixed wording: the 7-day bill window, the 90-day windows, and the
 * second due day = 2 x day_gap ("2 and 4 days later"). "One third" and "Monday to Saturday" are pinned
 * as words in FIXED_WORDING.
 */
function textNumberProblems(m: Method): string[] {
  const L = m.limits;
  const W = m.weights;
  const want: Record<string, [string, number[], string[]]> = {
    summary: [m.summary, [], []],
    'rules.supplier_bills': [m.rules.supplier_bills, [7], []],
    'rules.overdue_collections': [m.rules.overdue_collections, [], []],
    'rules.unsold_stock': [m.rules.unsold_stock, [90, 90], []],
    'rules.margin_fall': [m.rules.margin_fall, [90, 90], []],
    'rules.sales_fall': [m.rules.sales_fall, [90, L.sales_fall_pct], []],
    amounts: [m.amounts, [L.min_amount_pct, 90], []],
    confidence: [m.confidence, [], []],
    order: [m.order, [W.high, W.medium], []],
    week: [m.week, [L.max_per_week, L.day_gap, 2 * L.day_gap], m.holidays],
    after: [m.after, [L.wait_days, L.not_relevant_days, L.reopen_days], []],
  };
  const problems: string[] = [];
  for (const [where, [text, numbers, dates]] of Object.entries(want)) {
    const stated = numbersIn(String(text));
    if (JSON.stringify(stated) !== JSON.stringify(numbers)) {
      problems.push(`${where}: text states ${JSON.stringify(stated)}, rules give ${JSON.stringify(numbers)}`);
    }
    const statedDates = datesIn(String(text));
    if (JSON.stringify(statedDates) !== JSON.stringify(dates)) {
      problems.push(`${where}: text names ${JSON.stringify(statedDates)}, holidays are ${JSON.stringify(dates)}`);
    }
  }
  return problems;
}
// Fixed wording that carries a rule but no limit (spec "Rules" table: ÷ 3; AC-8: Monday–Saturday week).
const FIXED_WORDING: [string, string, (m: Method) => string][] = [
  ['rules.supplier_bills', 'next 7 days', (m) => m.rules.supplier_bills],
  ['rules.unsold_stock', 'no sale in the last 90 days', (m) => m.rules.unsold_stock],
  ['rules.margin_fall', "times one third of the last 90 days' sales", (m) => m.rules.margin_fall],
  ['rules.sales_fall', 'one third of the missing sales, times the current gross margin', (m) => m.rules.sales_fall],
  ['rules.sales_fall', 'zero or below', (m) => m.rules.sales_fall],
  ['week', 'from Monday to Saturday', (m) => m.week],
  ['week', 'Sundays', (m) => m.week],
];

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
  const cast = '(?:::[a-z_.]+)?';
  const parts = values.map((v) =>
    typeof v === 'number' ? `'?${reEsc(String(v))}'?${cast}` : `${reEsc(lit(v))}${cast}`,
  );
  return new RegExp(`\\(\\s*${parts.join('\\s*,\\s*')}\\s*\\)`, 'g');
}

// ---- Harness control (green before code by design) --------------------------------------------
// The text-number check passes the design text and catches a limit changed without its text, a text
// changed without its limit, swapped numbers, a weight, a holiday list and a holiday phrase, so its
// pass on the real file is not vacuous.
it('control: the text-number check passes the design text and catches each kind of mismatch', () => {
  const doc = YAML.parse(DESIGN) as Doc;
  expect(textNumberProblems(doc.method)).toEqual([]);
  const edit = (f: (m: Method) => void) => {
    const d = YAML.parse(DESIGN) as Doc;
    f(d.method);
    return textNumberProblems(d.method);
  };
  expect(edit((m) => (m.limits.wait_days = 21))).toEqual([expect.stringContaining('after')]);
  expect(edit((m) => (m.limits.sales_fall_pct = 15))).toEqual([expect.stringContaining('rules.sales_fall')]);
  expect(edit((m) => (m.limits.min_amount_pct = 2))).toEqual([expect.stringContaining('amounts')]);
  expect(edit((m) => (m.limits.max_per_week = 4))).toEqual([expect.stringContaining('week')]);
  expect(edit((m) => (m.limits.day_gap = 3))).toEqual([expect.stringContaining('week')]);
  expect(edit((m) => (m.limits.not_relevant_days = 28))).toEqual([expect.stringContaining('after')]);
  expect(edit((m) => (m.limits.reopen_days = 7))).toEqual([expect.stringContaining('after')]);
  expect(edit((m) => (m.weights.medium = 0.5))).toEqual([expect.stringContaining('order')]);
  expect(edit((m) => (m.holidays = ['01-26', '08-15']))).toEqual([expect.stringContaining('week')]);
  expect(edit((m) => (m.rules.sales_fall = m.rules.sales_fall.replace('10%', '15%')))).toEqual([
    expect.stringContaining('rules.sales_fall'),
  ]);
  expect(edit((m) => (m.week = m.week.replace('2 October', '3 October')))).toEqual([
    expect.stringContaining('week'),
  ]);
  expect(edit((m) => (m.week = m.week.replace('2 and 4 days', '2 and 5 days')))).toEqual([
    expect.stringContaining('week'),
  ]);
  expect(
    edit(
      (m) =>
        (m.after = m.after
          .replace('for 14 days', 'for X days')
          .replace('for 30 days', 'for 14 days')
          .replace('for X days', 'for 30 days')),
    ),
  ).toEqual([expect.stringContaining('after')]);
  expect(edit((m) => (m.rules.unsold_stock = m.rules.unsold_stock.replace('last 90 days', 'last 60 days')))).toEqual(
    [expect.stringContaining('rules.unsold_stock')],
  );
  expect(edit((m) => (m.summary = `${m.summary} At most 3 a week.`))).toEqual([expect.stringContaining('summary')]);
});

// ---- The rules file ---------------------------------------------------------------------------
describe('packages/metrics/r1-actions.yaml (step 1)', () => {
  let text: string;
  let doc: Doc;
  beforeAll(() => {
    text = readFileSync(yamlPath, 'utf8');
    doc = YAML.parse(text) as Doc;
  });

  it('is byte-identical to the approved design text', () => {
    expect(readFileSync(yamlPath).equals(readFileSync(designPath))).toBe(true);
  });

  it('has exactly the top-level key method, the method keys of the interface and the five rule codes', () => {
    expect(Object.keys(doc)).toEqual(['method']);
    expect(sorted(Object.keys(doc.method))).toEqual(sorted(METHOD_KEYS));
    expect(sorted(Object.keys(doc.method.rules))).toEqual(sorted(RULES));
  });

  it('rule codes are exactly the labels of metrics.action_rule in M1', () => {
    const m = /create type metrics\.action_rule as enum \(([^)]*)\)/.exec(M1);
    expect(m).not.toBeNull();
    const labels = [...(m as RegExpExecArray)[1].matchAll(/'([a-z_]+)'/g)].map((x) => x[1]);
    expect(sorted(labels)).toEqual(sorted(RULES));
    expect(sorted(Object.keys(doc.method.rules))).toEqual(sorted(labels));
  });

  it('every limit and weight M1 reads is in the file, and every one in the file is read by M1', () => {
    const read = (group: string) =>
      sorted([...new Set([...M1.matchAll(new RegExp(`\\{${group},([a-z_]+)\\}`, 'g'))].map((x) => x[1]))]);
    expect(read('limits')).toEqual(sorted(Object.keys(doc.method.limits)));
    expect(read('weights')).toEqual(sorted(Object.keys(doc.method.weights)));
    expect(M1).toContain("p_def -> 'holidays'");
  });

  it('is version 1, provisional OWNER-1 on 2026-12-25', () => {
    expect({
      version: doc.method.version,
      ref: doc.method.provisional_ref,
      on: doc.method.provisional_on,
    }).toEqual({ version: 1, ref: 'OWNER-1', on: '2026-12-25' });
  });

  it('holds the limits, weights and holidays of the spec, as literal values', () => {
    expect(doc.method.limits).toEqual(LIMITS);
    expect(doc.method.weights).toEqual(WEIGHTS);
    expect(doc.method.holidays).toEqual(HOLIDAYS);
  });

  it('every plain-language text is non-empty', () => {
    for (const k of TEXTS) expect([k, String(doc.method[k]).trim().length > 0]).toEqual([k, true]);
    for (const r of RULES) expect([r, String(doc.method.rules[r]).trim().length > 0]).toEqual([r, true]);
  });

  it('states in its plain-language text exactly the numbers under limits, weights and holidays', () => {
    expect(textNumberProblems(doc.method)).toEqual([]);
  });

  it.each(FIXED_WORDING)('%s keeps the fixed wording "%s"', (where, words, pick) => {
    expect([where, pick(doc.method).includes(words)]).toEqual([where, true]);
  });

  it('lock file is { "1": <independently computed sha> }', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    expect(lock).toEqual({ '1': shaOf(doc) });
  });

  it('parseActions returns the interface fields with the same sha, and checkLock passes', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    const a = call('parseActions', [text]) as Actions;
    expect(sorted(Object.keys(a))).toEqual(
      sorted(['version', 'definition', 'definition_sha', 'provisionalRef', 'provisionalOn']),
    );
    expect(a.version).toBe(1);
    expect(a.definition).toEqual(definitionOf(doc));
    expect(a.definition_sha).toBe(shaOf(doc));
    expect([a.provisionalRef, a.provisionalOn]).toEqual(['OWNER-1', '2026-12-25']);
    expect(() => call('checkLock', [a, lock])).not.toThrow();
  });

  it('CLI with no argument prints renderSql of the file and lock; --check exits 0 on it and 1 on a different file', () => {
    const lock = JSON.parse(readFileSync(lockPath, 'utf8')) as Lock;
    const sql = call('renderSql', [text, lock]) as string;
    const run = (args: string[]) =>
      spawnSync(process.execPath, [script, ...args], { cwd: repoRoot, encoding: 'utf8', timeout: 20_000 });
    const printed = run([]);
    expect({ status: printed.status, same: printed.stdout === sql }).toEqual({ status: 0, same: true });
    const dir = mkdtempSync(path.join(tmpdir(), 'action-defs-'));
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

// ---- The generator, on the design text and its one-edit variants ------------------------------
describe('build-actions.mjs (step 1)', () => {
  const doc = YAML.parse(DESIGN) as Doc;
  const lock = lockFrom(doc);
  // Each rejection test first needs the unedited text to parse, so a missing script cannot pass it.
  let baseParses: boolean | undefined;
  const expectBaseParses = () => {
    if (baseParses === undefined) baseParses = callExport(script, 'parseActions', [DESIGN]).ok;
    expect(baseParses).toBe(true);
  };

  it('parseActions of the design text matches the independent definition and sha', () => {
    const a = call('parseActions', [DESIGN]) as Actions;
    expect(a.definition).toEqual(definitionOf(doc));
    expect(a.definition).not.toHaveProperty('version');
    expect(a.definition).not.toHaveProperty('provisional_ref');
    expect(a.definition).not.toHaveProperty('provisional_on');
    expect(a.definition_sha).toBe(shaOf(doc));
  });

  describe('rejections', () => {
    const unknown: [string, string][] = [
      ['top level', variant((d) => (loose(d).x = 1))],
      ['method', variant((d) => (loose(d.method).x = 1))],
      ['rules', variant((d) => (d.method.rules.x = 'Appears when it rains.'))],
      ['weights', variant((d) => (d.method.weights.x = 1))],
      ['limits', variant((d) => (d.method.limits.x = 1))],
    ];
    it.each(unknown)('unknown key in %s: unknown key "x"', (_where, yamlText) => {
      expectBaseParses();
      expect(callError('parseActions', [yamlText])).toContain('unknown key "x"');
    });

    const missing: [string, string][] = [
      ['method', variant((d) => delete loose(d).method)],
      ...METHOD_KEYS.map((k): [string, string] => [k, variant((d) => delete loose(d.method)[k])]),
      ...RULES.map((k): [string, string] => [k, variant((d) => delete d.method.rules[k])]),
      ...Object.keys(LIMITS).map((k): [string, string] => [k, variant((d) => delete d.method.limits[k])]),
      ...Object.keys(WEIGHTS).map((k): [string, string] => [k, variant((d) => delete d.method.weights[k])]),
    ];
    it.each(missing)('missing key "%s"', (key, yamlText) => {
      expectBaseParses();
      expect(callError('parseActions', [yamlText])).toContain(`missing key "${key}"`);
    });

    const emptyText: [string, string][] = [
      ['the whole file empty', ''],
      ['the whole file blank', '  \n\n'],
      ['summary empty', variant((d) => (d.method.summary = ''))],
      ['amounts blank', variant((d) => (d.method.amounts = '   '))],
      ['confidence empty', variant((d) => (d.method.confidence = ''))],
      ['order empty', variant((d) => (d.method.order = ''))],
      ['week blank', variant((d) => (d.method.week = ' '))],
      ['after empty', variant((d) => (d.method.after = ''))],
      ['after null', variant((d) => (loose(d.method).after = null))],
      ...RULES.map((r): [string, string] => [`rules.${r} empty`, variant((d) => (d.method.rules[r] = ''))]),
      ['rules.margin_fall blank', variant((d) => (d.method.rules.margin_fall = '  '))],
    ];
    it.each(emptyText)('empty text throws (%s)', (_c, yamlText) => {
      expectBaseParses();
      callError('parseActions', [yamlText]);
    });

    const notPositive: [string, string][] = [
      ...Object.keys(LIMITS).map((k): [string, string] => [`${k} = 0`, variant((d) => (d.method.limits[k] = 0))]),
      ['min_amount_pct = -1', variant((d) => (d.method.limits.min_amount_pct = -1))],
      ['sales_fall_pct = "10"', variant((d) => (loose(d.method.limits).sales_fall_pct = '10'))],
      ['reopen_days = null', variant((d) => (loose(d.method.limits).reopen_days = null))],
      ['weights.high = 0', variant((d) => (d.method.weights.high = 0))],
      ['weights.medium = -0.6', variant((d) => (d.method.weights.medium = -0.6))],
      ['weights.medium = "0.6"', variant((d) => (loose(d.method.weights).medium = '0.6'))],
      ['weights.high = null', variant((d) => (loose(d.method.weights).high = null))],
    ];
    it.each(notPositive)('a limit or weight that is not a positive number throws (%s)', (_c, yamlText) => {
      expectBaseParses();
      callError('parseActions', [yamlText]);
    });

    const notWhole: [string, string][] = [
      ['max_per_week = 2.5', variant((d) => (d.method.limits.max_per_week = 2.5))],
      ['day_gap = 1.5', variant((d) => (d.method.limits.day_gap = 1.5))],
      ['wait_days = 14.5', variant((d) => (d.method.limits.wait_days = 14.5))],
      ['not_relevant_days = 30.5', variant((d) => (d.method.limits.not_relevant_days = 30.5))],
      ['reopen_days = 13.9', variant((d) => (d.method.limits.reopen_days = 13.9))],
    ];
    it.each(notWhole)('a count of cards or days that is not whole throws (%s)', (_c, yamlText) => {
      expectBaseParses();
      callError('parseActions', [yamlText]);
    });

    it.each([
      ['max_per_week = 7', variant((d) => (d.method.limits.max_per_week = 7))],
      ['max_per_week = 12', variant((d) => (d.method.limits.max_per_week = 12))],
    ])('max_per_week above 6 throws (%s)', (_c, yamlText) => {
      expectBaseParses();
      callError('parseActions', [yamlText]);
    });

    it.each([
      ['medium 1.2 over high 1', variant((d) => (d.method.weights.medium = 1.2))],
      ['high lowered to 0.5 under medium 0.6', variant((d) => (d.method.weights.high = 0.5))],
    ])('medium weight above high throws (%s)', (_c, yamlText) => {
      expectBaseParses();
      callError('parseActions', [yamlText]);
    });

    const badHoliday: [string, string][] = [
      ['30 February', variant((d) => (d.method.holidays[0] = '02-30'))],
      ['31 April', variant((d) => (d.method.holidays[0] = '04-31'))],
      ['month 13', variant((d) => (d.method.holidays[1] = '13-01'))],
      ['month 00', variant((d) => (d.method.holidays[1] = '00-10'))],
      ['day 00', variant((d) => (d.method.holidays[2] = '10-00'))],
      ['no leading zero', variant((d) => (d.method.holidays[0] = '1-26'))],
      ['slash', variant((d) => (d.method.holidays[0] = '01/26'))],
      ['day first', variant((d) => (d.method.holidays[0] = '26-01'))],
      ['with a year', variant((d) => (d.method.holidays[0] = '2027-01-26'))],
      ['empty string', variant((d) => (d.method.holidays[2] = ''))],
      ['a number', variant((d) => (loose(d.method.holidays as unknown as object)[0] = 126))],
      ['repeated', variant((d) => d.method.holidays.push('08-15'))],
    ];
    it.each(badHoliday)('a holiday that is not a real MM-DD date, or repeated: invalid holiday (%s)', (_c, yamlText) => {
      expectBaseParses();
      expect(callError('parseActions', [yamlText])).toContain('invalid holiday');
    });

    it('holidays that are not a list throw', () => {
      expectBaseParses();
      callError('parseActions', [variant((d) => (loose(d.method).holidays = '01-26'))]);
      callError('parseActions', [variant((d) => (loose(d.method).holidays = { a: '01-26' }))]);
    });
  });

  // Boundaries next to the rejections: these differ from them in the one respect and are accepted.
  it.each([
    ['max_per_week 6', variant((d) => (d.method.limits.max_per_week = 6))],
    ['max_per_week 1', variant((d) => (d.method.limits.max_per_week = 1))],
    ['a fractional min_amount_pct', variant((d) => (d.method.limits.min_amount_pct = 0.5))],
    ['a fractional sales_fall_pct', variant((d) => (d.method.limits.sales_fall_pct = 12.5))],
    ['medium equal to high', variant((d) => (d.method.weights.medium = 1))],
    ['a high weight above 1', variant((d) => (d.method.weights.high = 2))],
    ['holiday 29 February', variant((d) => (d.method.holidays[0] = '02-29'))],
    ['holiday 31 December', variant((d) => (d.method.holidays[0] = '12-31'))],
    ['no holidays', variant((d) => (d.method.holidays = []))],
  ])('accepts %s', (_c, yamlText) => {
    expect(() => call('parseActions', [yamlText])).not.toThrow();
  });

  describe('lock', () => {
    const changed: [string, string][] = [
      ['a limit', variant((d) => (d.method.limits.wait_days = 21))],
      ['a weight', variant((d) => (d.method.weights.medium = 0.5))],
      ['the holidays', variant((d) => d.method.holidays.push('11-01'))],
      [
        'a rule sentence',
        variant((d) => (d.method.rules.overdue_collections = d.method.rules.overdue_collections.replace('in full', 'in total'))),
      ],
      ['the summary', variant((d) => (d.method.summary = `${d.method.summary} One more sentence.`))],
      ['the week text', variant((d) => (d.method.week = d.method.week.replace('marked overdue', 'shown as overdue')))],
    ];
    it.each(changed)('a changed %s at the same version fails checkLock, updateLock and renderSql', (_c, yamlText) => {
      // Control: the unedited text passes against the same lock, so the failure below is the edit.
      expect(() => call('checkLock', [call('parseActions', [DESIGN]), lock])).not.toThrow();
      const a = call('parseActions', [yamlText]) as Actions;
      expect(a.definition_sha).not.toBe(shaOf(doc));
      expect(callError('checkLock', [a, lock])).toContain('changed without a new version');
      expect(callError('updateLock', [a, lock])).toContain('changed without a new version');
      expect(callError('renderSql', [yamlText, lock])).toContain('changed without a new version');
    });

    it('a changed provisional reference or date needs no new version', () => {
      const changedRef = variant((d) => {
        d.method.provisional_ref = 'CA-7';
        d.method.provisional_on = '2027-01-05';
      });
      const a = call('parseActions', [changedRef]) as Actions;
      expect(a.definition_sha).toBe(shaOf(doc));
      expect(() => call('checkLock', [a, lock])).not.toThrow();
      const sql = call('renderSql', [changedRef, lock]) as string;
      expect(sql).toContain("'CA-7'");
      expect(sql).toContain("'2027-01-05'");
    });

    it('a bumped version is not in the lock until updateLock adds it, keeping the old sha', () => {
      const bumped = variant((d) => {
        d.method.version = 2;
        d.method.limits.wait_days = 21;
      });
      const a = call('parseActions', [bumped]) as Actions;
      expect(callError('checkLock', [a, lock])).toContain('not in the lock file');
      expect(callError('renderSql', [bumped, lock])).toContain('not in the lock file');
      const next = call('updateLock', [a, lock]) as Lock;
      const sha2 = shaOf(YAML.parse(bumped) as Doc);
      expect(next).toEqual({ '1': lock['1'], '2': sha2 });
      expect(() => call('checkLock', [a, next])).not.toThrow();
      const sql2 = call('renderSql', [bumped, next]) as string;
      expect(lower(statements(sql2)[0])).toMatch(/\bversion (<>|!=) 2\b/);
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
      const clears = findAll('update metrics.action_method set is_current = false where');
      expect(clears).toHaveLength(1);
      const clear = stmts.indexOf(clears[0]);
      expect(lower(stmts[clear])).toMatch(/\bversion (<>|!=) 1\b/);
      const methods = findAll('insert into metrics.action_method ');
      expect(methods).toHaveLength(1);
      const ins = stmts.indexOf(methods[0]);
      expect(clear).toBeLessThan(ins);
      const m = methods[0];
      const cols = columnsOf(m);
      expect(cols).toEqual(expect.arrayContaining(['version', 'definition', 'definition_sha']));
      expect(cols.every((c) => ['version', 'definition', 'definition_sha', 'is_current'].includes(c))).toBe(true);
      expect(lower(m)).toMatch(/ on conflict do nothing$/);
      expect(tupleCount(m)).toBe(1);
      // The seeded definition equals the file: its canonical JSON, quotes escaped, and its sha.
      expect(m).toContain(lit(canonicalJson(definitionOf(doc))));
      expect(m).toContain(lit(shaOf(doc)));
    });

    it('inserts one provisional OWNER-1 certification dated 2026-12-25, on conflict do nothing', () => {
      const certs = findAll('insert into metrics.action_certification ');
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
      expect(stmts.indexOf(c)).toBeGreaterThan(find('insert into metrics.action_method '));
    });

    it('writes nothing else: only the update and the two inserts above', () => {
      expect(stmts).toHaveLength(3);
      for (const s of stmts) {
        expect([
          s.slice(0, 60),
          /^(update|insert into) metrics\.(action_method|action_certification)\b/.test(lower(s)),
        ]).toEqual([s.slice(0, 60), true]);
      }
    });

    it('escapes quotes in every text it writes', () => {
      // The design text already holds "business's" (summary) and "days' sales" (margin_fall, amounts);
      // add more in a rule and in the week text (a new definition, so its own lock).
      const quoted = variant((d) => {
        d.method.rules.unsold_stock = `${d.method.rules.unsold_stock} The owner's call; a shop's (own) books.`;
        d.method.week = `${d.method.week} It's the owner's week.`;
      });
      const qLock = lockFrom(YAML.parse(quoted) as Doc);
      const out = call('renderSql', [quoted, qLock]) as string;
      expect(out).toContain("The owner''s call; a shop''s (own) books.");
      expect(out).toContain("It''s the owner''s week.");
      expect(out).toContain("business''s own Tally books");
      expect(out).toContain("last 90 days'' sales");
      expect(statements(out).join(' ')).not.toMatch(/[^']'s /); // no unescaped apostrophe-s in any statement
      // Quote-aware split still finds the same statements, so no literal ends early.
      expect(statements(out).map((s) => lower(s).slice(0, 40))).toEqual(stmts.map((s) => lower(s).slice(0, 40)));
    });
  });
});

// ---- Step 3 (PR-B): the M2 seed migration equals the generator output --------------------------
describe('M2 action seed migration (step 3)', () => {
  it('exactly one supabase/migrations/*_action_seed.sql exists and --check finds it equal to the generated SQL', () => {
    const migrations = path.join(repoRoot, 'supabase', 'migrations');
    const seeds = readdirSync(migrations).filter((f) => /^\d{14}_action_seed\.sql$/.test(f));
    expect(seeds).toHaveLength(1);
    const run = spawnSync(process.execPath, [script, '--check', path.join(migrations, seeds[0])], {
      cwd: repoRoot,
      encoding: 'utf8',
      timeout: 20_000,
    });
    expect({ status: run.status, stderr: run.stderr }).toEqual({ status: 0, stderr: '' });
  });
});
