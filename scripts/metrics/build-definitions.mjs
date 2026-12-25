#!/usr/bin/env node
// 04a (plan steps 1-2, AC-1): turns the reviewed metric definitions (packages/metrics/r1-metrics.yaml,
// Ossie 0.1.1) into the M3 seed migration: one metrics.metric_definition row per metric and one
// `provisional` metrics.metric_certification row (reference from the model's COMMON data).
//
//   node scripts/metrics/build-definitions.mjs                 # print the SQL
//   node scripts/metrics/build-definitions.mjs --check <file>  # exit 1 if <file> differs from the SQL
//   node scripts/metrics/build-definitions.mjs --lock          # add new versions to definitions.lock.json
//
// definition = {code, description, expression, rules, ...data} (expression = the ANSI_SQL expression
// string; rules = the semantic model's description, the shared rules, required, so a change to a shared
// rule also needs new versions). A data key may not collide with these (the unknown-key check rejects it).
// definition_sha = sha256 of it as compact JSON with keys sorted at every level. The lock file
// ({ code: { version: sha } }, every version ever published) makes "changed without a new version"
// fail before any migration exists. Errors: one line on stderr naming the metric code, exit 1.
// The CLI runs only when this file is executed directly (importing it has no side effects).
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import YAML from 'yaml';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
export const YAML_PATH = path.join(ROOT, 'packages', 'metrics', 'r1-metrics.yaml');
export const LOCK_PATH = path.join(ROOT, 'packages', 'metrics', 'definitions.lock.json');

export const AREAS = ['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'stock', 'other'];
export const GATES = ['G1', 'G2', 'G3', 'G4'];
export const UNITS = ['inr', 'days', 'percent', 'count'];
const DATA_KEYS = ['version', 'label', 'unit', 'formula', 'areas', 'gates'];
const CODE_RE = /^[a-z][a-z0-9_]{2,40}$/;
const REF_RE = /^[A-Z]{2,10}-[0-9]{1,4}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

/** Keys sorted at every level (arrays keep their order). */
function canonical(v) {
  if (Array.isArray(v)) return v.map(canonical);
  if (v && typeof v === 'object') {
    return Object.fromEntries(
      Object.keys(v)
        .sort()
        .map((k) => [k, canonical(v[k])]),
    );
  }
  return v;
}
export const canonicalJson = (v) => JSON.stringify(canonical(v));
export const sha256 = (s) => createHash('sha256').update(s, 'utf8').digest('hex');
export const expressionFor = (code) =>
  `SUM(CASE WHEN metric_snapshot.code = '${code}' THEN metric_snapshot.value END)`;

function fail(code, message) {
  throw new Error(code ? `${code}: ${message}` : message);
}

function commonData(owner, exts, code) {
  if (!Array.isArray(exts) || exts.length !== 1 || exts[0]?.vendor_name !== 'COMMON') {
    fail(code, `${owner} needs exactly one COMMON custom_extensions entry`);
  }
  if (typeof exts[0].data !== 'string') fail(code, `${owner} data must be a JSON string`);
  try {
    const d = JSON.parse(exts[0].data);
    if (!d || typeof d !== 'object' || Array.isArray(d)) throw new Error('not an object');
    return d;
  } catch {
    return fail(code, `${owner} data is not a JSON object`);
  }
}

function stringList(code, value, key, allowed, what) {
  if (!Array.isArray(value)) fail(code, `${key} must be an array`);
  const seen = new Set();
  for (const v of value) {
    if (!allowed.includes(v)) fail(code, `unknown ${what} "${v}"`);
    if (seen.has(v)) fail(code, `${what} "${v}" listed twice`);
    seen.add(v);
  }
  return [...value];
}

function parseModel(yamlText) {
  let doc;
  try {
    doc = YAML.parse(yamlText);
  } catch (e) {
    fail('', `YAML does not parse: ${String(e?.message ?? e).split('\n')[0]}`);
  }
  if (!doc || doc.version !== '0.1.1') fail('', 'version must be "0.1.1"');
  if (!Array.isArray(doc.semantic_model) || doc.semantic_model.length !== 1) {
    fail('', 'expected exactly one semantic_model');
  }
  const model = doc.semantic_model[0];
  if (model.name !== 'r1_metrics') fail('', 'semantic_model must be named r1_metrics');
  const md = commonData('semantic_model', model.custom_extensions, 'r1_metrics');
  if (typeof md.provisional_ref !== 'string' || !REF_RE.test(md.provisional_ref)) {
    fail('r1_metrics', 'provisional_ref must look like OWNER-1');
  }
  if (typeof md.provisional_on !== 'string' || !DATE_RE.test(md.provisional_on)) {
    fail('r1_metrics', 'provisional_on must be a YYYY-MM-DD date');
  }
  if (typeof model.description !== 'string' || model.description.trim() === '') {
    fail('r1_metrics', 'missing description (the shared rules)');
  }
  if (!Array.isArray(model.metrics) || model.metrics.length === 0) fail('', 'no metrics');
  return { model, provisionalRef: md.provisional_ref, provisionalOn: md.provisional_on };
}

function parseMetric(m, seen, rules) {
  const code = m?.name;
  if (typeof code !== 'string' || !CODE_RE.test(code)) fail(String(code ?? ''), 'invalid metric code');
  if (seen.has(code)) fail(code, `duplicate code "${code}"`);
  seen.add(code);
  if (typeof m.description !== 'string' || m.description.trim() === '') fail(code, 'missing description');
  const dialects = m.expression?.dialects;
  if (
    !Array.isArray(dialects) ||
    dialects.length !== 1 ||
    dialects[0].dialect !== 'ANSI_SQL' ||
    dialects[0].expression !== expressionFor(code)
  ) {
    fail(code, 'expression must be the one ANSI_SQL read of metric_snapshot for this code');
  }
  const d = commonData('metric', m.custom_extensions, code);
  for (const k of Object.keys(d)) if (!DATA_KEYS.includes(k)) fail(code, `unknown data key "${k}"`);
  if (typeof d.label !== 'string' || d.label.trim() === '') fail(code, 'missing label');
  if (typeof d.formula !== 'string' || d.formula.trim() === '') fail(code, 'missing formula');
  if (!Number.isInteger(d.version) || d.version < 1) fail(code, 'version must be a positive integer');
  if (!UNITS.includes(d.unit)) fail(code, `unknown unit "${d.unit}"`);
  const areas = stringList(code, d.areas, 'areas', AREAS, 'area');
  const gates = stringList(code, d.gates, 'gates', GATES, 'gate');
  const expression = dialects[0].expression;
  const definition = canonical({ code, description: m.description, expression, rules, ...d });
  return {
    code,
    version: d.version,
    label: d.label,
    unit: d.unit,
    areas,
    gates,
    definition,
    definition_sha: sha256(canonicalJson(definition)),
  };
}

/** Entries sorted by code, each with its definition and definition_sha; throws on any invalid metric. */
export function parseDefinitions(yamlText) {
  const { model } = parseModel(yamlText);
  const seen = new Set();
  return model.metrics.map((m) => parseMetric(m, seen, model.description)).sort((a, b) => (a.code < b.code ? -1 : 1));
}

/** Throws unless every entry's code and version is in the lock with the same sha. */
export function checkLock(entries, lock) {
  for (const e of entries) {
    const sha = lock?.[e.code]?.[String(e.version)];
    if (sha === undefined) fail(e.code, `version ${e.version} is not in the lock file (run with --lock)`);
    if (sha !== e.definition_sha) fail(e.code, `version ${e.version} changed without a new version`);
  }
}

/** A new lock with missing versions added; throws if a locked version would change. Keys sorted. */
export function updateLock(entries, lock) {
  const next = structuredClone(lock ?? {});
  for (const e of entries) {
    const v = String(e.version);
    const sha = next[e.code]?.[v];
    if (sha !== undefined && sha !== e.definition_sha) fail(e.code, `version ${v} changed without a new version`);
    next[e.code] = { ...(next[e.code] ?? {}), [v]: e.definition_sha };
  }
  return canonical(next);
}

const lit = (s) => `'${String(s).replace(/'/g, "''")}'`;
const arr = (xs, type) => (xs.length ? `array[${xs.map(lit).join(', ')}]::${type}[]` : `'{}'::${type}[]`);

/** The M3 seed migration text; deterministic for the same YAML and lock. */
export function renderSql(yamlText, lock) {
  const { provisionalRef, provisionalOn } = parseModel(yamlText);
  const entries = parseDefinitions(yamlText);
  checkLock(entries, lock);
  const defs = entries.map(
    (e) =>
      `  (${lit(e.code)}, ${e.version}, ${lit(e.label)}, ${lit(e.unit)},\n` +
      `   ${lit(canonicalJson(e.definition))}::jsonb,\n` +
      `   ${lit(e.definition_sha)}, ${arr(e.areas, 'text')}, ${arr(e.gates, 'metrics.gate')}, true)`,
  );
  const certs = entries.map(
    (e) => `  (${lit(e.code)}, ${e.version}, 'provisional', ${lit(provisionalRef)}, ${lit(provisionalOn)})`,
  );
  return [
    '-- M3 metrics seed (04a): generated by scripts/metrics/build-definitions.mjs from',
    '-- packages/metrics/r1-metrics.yaml. Do not edit by hand; regenerate and check with --check.',
    `-- ${entries.length} definitions, each with one provisional certification (${provisionalRef}).`,
    '',
    'insert into metrics.metric_definition (code, version, label, unit, definition, definition_sha, areas, gates, is_current)',
    'values',
    `${defs.join(',\n')};`,
    '',
    'insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on)',
    'values',
    `${certs.join(',\n')};`,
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
    const next = updateLock(parseDefinitions(yamlText), lock);
    writeFileSync(LOCK_PATH, `${JSON.stringify(next, null, 2)}\n`);
    return 0;
  }
  if (argv[0] === '--check' && argv.length === 2) {
    const sql = renderSql(yamlText, lock);
    if (readFileSync(argv[1], 'utf8') !== sql) {
      process.stderr.write(`build-definitions: ${argv[1]} differs from the generated SQL\n`);
      return 1;
    }
    return 0;
  }
  if (argv.length === 0) {
    process.stdout.write(renderSql(yamlText, lock));
    return 0;
  }
  process.stderr.write('usage: build-definitions.mjs [--check <file> | --lock]\n');
  return 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`build-definitions: ${String(e?.message ?? e).split('\n')[0]}\n`);
    process.exitCode = 1;
  }
}
