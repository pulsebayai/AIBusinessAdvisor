#!/usr/bin/env node
// 05a (plan step 1, AC-15): turns the reviewed health rating rules (packages/metrics/r1-health.yaml) into the
// M2 seed migration: the metrics.health_method row, its `provisional` certification and the sector ranges.
//
//   node scripts/metrics/build-health.mjs                 # print the SQL
//   node scripts/metrics/build-health.mjs --check <file>  # exit 1 if <file> differs from the SQL
//   node scripts/metrics/build-health.mjs --lock          # add a new version to health.lock.json
//
// definition = `method` without version, provisional_ref and provisional_on; definition_sha = sha256 of it
// as compact JSON with keys sorted at every level (same helpers as build-definitions.mjs). The lock file
// ({ version: sha }) makes "changed without a new version" fail before any migration exists. Ranges are
// outside the version: they are deleted and re-inserted on every run. Errors: one line on stderr, exit 1.
// The CLI runs only when this file is executed directly (importing it has no side effects).
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import YAML from 'yaml';

import { canonicalJson, sha256 } from './build-definitions.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
export const YAML_PATH = path.join(ROOT, 'packages', 'metrics', 'r1-health.yaml');
export const LOCK_PATH = path.join(ROOT, 'packages', 'metrics', 'health.lock.json');

const VITALS = ['cash', 'margin', 'collections', 'stock'];
const POINTS = ['healthy', 'watch', 'act_now'];
const BANDS = ['healthy', 'fair'];
const PAIRS = [
  ['margin_watch_points', 'margin_act_points'],
  ['debtor_days_watch_pct', 'debtor_days_act_pct'],
  ['overdue_watch_pct', 'overdue_act_pct'],
  ['stock_days_watch_pct', 'stock_days_act_pct'],
  ['unsold_watch_pct', 'unsold_act_pct'],
];
const LIMITS = ['cash_watch_ratio', 'no_due_date_max_pct', 'untracked_suppliers_max_pct', ...PAIRS.flat()];
const METHOD = ['version', 'provisional_ref', 'provisional_on', 'summary', 'vitals', 'score', 'points', 'bands', 'min_rated', 'limits'];
const RANGE = ['vital', 'sector', 'business_type', 'low', 'high', 'unit', 'confidence', 'source', 'source_period', 'basis_note'];
// Allowed range values: app.sector, app.business_type without distributor_retailer, the M1 checks; no cash range.
const RANGE_ENUMS = {
  vital: ['margin', 'collections', 'stock'],
  sector: ['electronics', 'liquor', 'edible_oil'],
  business_type: ['distributor', 'retailer'],
  unit: ['days', 'percent'],
  confidence: ['likely', 'uncertain'],
};
const REF_RE = /^[A-Z]{2,10}-[0-9]{1,4}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function fail(where, message) {
  throw new Error(where ? `${where}: ${message}` : message);
}
const isObject = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const isText = (v) => typeof v === 'string' && v.trim() !== '';
const isPositiveInt = (v) => Number.isInteger(v) && v > 0;

/** Exactly these keys: unknown first, then missing. */
function keys(where, obj, allowed) {
  if (!isObject(obj)) fail(where, 'must be a mapping');
  for (const k of Object.keys(obj)) if (!allowed.includes(k)) fail(where, `unknown key "${k}"`);
  for (const k of allowed) if (!(k in obj)) fail(where, `missing key "${k}"`);
}

function checkMethod(m) {
  keys('method', m, METHOD);
  if (!isPositiveInt(m.version)) fail('method', 'version must be a positive integer');
  if (typeof m.provisional_ref !== 'string' || !REF_RE.test(m.provisional_ref)) {
    fail('method', 'provisional_ref must look like OWNER-1');
  }
  if (typeof m.provisional_on !== 'string' || !DATE_RE.test(m.provisional_on)) {
    fail('method', 'provisional_on must be a YYYY-MM-DD date');
  }
  for (const k of ['summary', 'score']) if (!isText(m[k])) fail('method', `${k} must be non-empty text`);
  keys('method.vitals', m.vitals, VITALS);
  for (const k of VITALS) if (!isText(m.vitals[k])) fail('method.vitals', `${k} must be non-empty text`);
  keys('method.points', m.points, POINTS);
  for (const k of POINTS) if (!isPositiveInt(m.points[k])) fail('method.points', `${k} must be a positive integer`);
  if (!(m.points.healthy > m.points.watch && m.points.watch > m.points.act_now)) {
    fail('method.points', 'must be in descending order (healthy > watch > act_now)');
  }
  keys('method.bands', m.bands, BANDS);
  for (const k of BANDS) if (!isPositiveInt(m.bands[k]) || m.bands[k] > 100) fail('method.bands', `${k} must be an integer 1 to 100`);
  if (m.bands.fair >= m.bands.healthy) fail('method.bands', 'fair must be below healthy');
  if (!Number.isInteger(m.min_rated) || m.min_rated < 1 || m.min_rated > VITALS.length) {
    fail('method', `min_rated must be an integer 1 to ${VITALS.length}`);
  }
  keys('method.limits', m.limits, LIMITS);
  for (const k of LIMITS) {
    const v = m.limits[k];
    if (typeof v !== 'number' || !Number.isFinite(v) || v <= 0) fail('method.limits', `${k} must be a positive number`);
  }
  for (const [w, a] of PAIRS) if (m.limits[w] >= m.limits[a]) fail('method.limits', `${w}: watch limit must be below act limit`);
}

function checkRanges(ranges) {
  if (!Array.isArray(ranges) || ranges.length === 0) fail('ranges', 'invalid range: at least one is needed');
  const seen = new Set();
  ranges.forEach((r, i) => {
    const where = `ranges[${i}]`;
    keys(where, r, RANGE);
    for (const [k, allowed] of Object.entries(RANGE_ENUMS)) {
      if (!allowed.includes(r[k])) fail(where, `invalid range: ${k} "${r[k]}" is not allowed`);
    }
    for (const k of ['low', 'high']) {
      if (typeof r[k] !== 'number' || !Number.isFinite(r[k])) fail(where, `invalid range: ${k} must be a number`);
    }
    if (r.low > r.high) fail(where, 'invalid range: low is above high');
    for (const k of ['source', 'source_period', 'basis_note']) {
      if (!isText(r[k])) fail(where, `invalid range: ${k} must be non-empty text`);
    }
    const key = `${r.vital}/${r.sector}/${r.business_type}`;
    if (seen.has(key)) fail(where, `invalid range: duplicate ${key}`);
    seen.add(key);
  });
}

/** { version, definition, definition_sha, provisionalRef, provisionalOn, ranges }; throws on any invalid rule. */
export function parseHealth(yamlText) {
  let doc;
  try {
    doc = YAML.parse(yamlText);
  } catch (e) {
    fail('', `YAML does not parse: ${String(e?.message ?? e).split('\n')[0]}`);
  }
  keys('top level', doc, ['method', 'ranges']);
  checkMethod(doc.method);
  checkRanges(doc.ranges);
  const { version, provisional_ref: provisionalRef, provisional_on: provisionalOn, ...definition } = doc.method;
  return {
    version,
    definition,
    definition_sha: sha256(canonicalJson(definition)),
    provisionalRef,
    provisionalOn,
    ranges: doc.ranges.map((r) => ({ ...r })),
  };
}

/** Throws unless the version is in the lock with the same sha. */
export function checkLock(health, lock) {
  const sha = lock?.[String(health.version)];
  if (sha === undefined) fail('', `version ${health.version} is not in the lock file (run with --lock)`);
  if (sha !== health.definition_sha) fail('', `version ${health.version} changed without a new version`);
}

/** A new lock with the version added; throws if a locked version would change. Keys sorted. */
export function updateLock(health, lock) {
  const v = String(health.version);
  if (lock?.[v] !== undefined && lock[v] !== health.definition_sha) fail('', `version ${v} changed without a new version`);
  return JSON.parse(canonicalJson({ ...(lock ?? {}), [v]: health.definition_sha }));
}

const lit = (s) => `'${String(s).replace(/'/g, "''")}'`;

/** The M2 seed migration text; deterministic, and safe on an empty or an already seeded database. */
export function renderSql(yamlText, lock) {
  const h = parseHealth(yamlText);
  checkLock(h, lock);
  const rows = h.ranges.map((r) => `  (${RANGE.map((k) => (typeof r[k] === 'number' ? String(r[k]) : lit(r[k]))).join(', ')})`);
  return [
    '-- M2 health seed (05a): generated by scripts/metrics/build-health.mjs from',
    '-- packages/metrics/r1-health.yaml. Do not edit by hand; regenerate and check with --check.',
    `-- Method version ${h.version} with one provisional certification (${h.provisionalRef}), ${h.ranges.length} sector ranges.`,
    '',
    `update metrics.health_method set is_current = false where is_current and version <> ${h.version};`,
    '',
    'insert into metrics.health_method (version, definition, definition_sha, is_current)',
    `values (${h.version}, ${lit(canonicalJson(h.definition))}::jsonb, ${lit(h.definition_sha)}, true)`,
    'on conflict do nothing;',
    '',
    'insert into metrics.health_certification (version, level, approved_by_ref, approved_on)',
    `values (${h.version}, 'provisional', ${lit(h.provisionalRef)}, ${lit(h.provisionalOn)})`,
    'on conflict do nothing;',
    '',
    'delete from metrics.benchmark_range;',
    '',
    `insert into metrics.benchmark_range (${RANGE.join(', ')})`,
    'values',
    `${rows.join(',\n')};`,
    '',
  ].join('\n');
}

/** The lock file; a missing file is an empty lock only when adding to it (--lock). */
function readLock(creating) {
  try {
    return JSON.parse(readFileSync(LOCK_PATH, 'utf8'));
  } catch (e) {
    if (creating && e?.code === 'ENOENT') return {};
    throw e;
  }
}

export function main(argv) {
  const yamlText = readFileSync(YAML_PATH, 'utf8');
  const lock = readLock(argv[0] === '--lock');
  if (argv[0] === '--lock' && argv.length === 1) {
    writeFileSync(LOCK_PATH, `${JSON.stringify(updateLock(parseHealth(yamlText), lock), null, 2)}\n`);
    return 0;
  }
  if (argv[0] === '--check' && argv.length === 2) {
    if (readFileSync(argv[1], 'utf8') !== renderSql(yamlText, lock)) {
      process.stderr.write(`build-health: ${argv[1]} differs from the generated SQL\n`);
      return 1;
    }
    return 0;
  }
  if (argv.length === 0) {
    process.stdout.write(renderSql(yamlText, lock));
    return 0;
  }
  process.stderr.write('usage: build-health.mjs [--check <file> | --lock]\n');
  return 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`build-health: ${String(e?.message ?? e).split('\n')[0]}\n`);
    process.exitCode = 1;
  }
}
