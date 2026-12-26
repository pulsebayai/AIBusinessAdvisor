#!/usr/bin/env node
// 06c (plan-06c step 3, AC-9): turns the reviewed insight rules (packages/metrics/r1-insights.yaml) into the
// M2 seed migration: the metrics.insight_method row and its `provisional` certification.
//
//   node scripts/metrics/build-insights.mjs                 # print the SQL
//   node scripts/metrics/build-insights.mjs --check <file>  # exit 1 if <file> differs from the SQL
//   node scripts/metrics/build-insights.mjs --lock          # add a new version to insights.lock.json
//
// definition = `method` without version, provisional_ref and provisional_on; definition_sha = sha256 of it
// as compact JSON with keys sorted at every level (same helpers as build-definitions.mjs). The lock file
// ({ version: sha }) makes "changed without a new version" fail before any migration exists.
// The nine items, their kinds and figure lists are fixed by spec-insights.md (the SQL judges exactly these);
// health_limits values must be limit names of packages/metrics/r1-health.yaml, which this script reads.
// Errors: one line on stderr, exit 1. The CLI runs only when this file is executed directly.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import YAML from 'yaml';

import { canonicalJson, sha256 } from './build-definitions.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
export const YAML_PATH = path.join(ROOT, 'packages', 'metrics', 'r1-insights.yaml');
export const LOCK_PATH = path.join(ROOT, 'packages', 'metrics', 'insights.lock.json');
export const HEALTH_PATH = path.join(ROOT, 'packages', 'metrics', 'r1-health.yaml');

const TEXTS = ['summary', 'watch', 'good_news', 'order'];
// spec-insights.md "Semantics", in rank order: [code, kind, figures].
const ITEMS = [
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
const ITEM_TEXTS = ['limit', 'rule', 'why'];
const LIMITS = ['share_pct', 'share_up_points', 'ahead_points', 'expenses_up_pct', 'expenses_from_day', 'sales_up_pct'];
const HEALTH_LIMITS = ['buying_ahead', 'margin_up', 'collections_faster', 'stock_faster'];
const METHOD = ['version', 'provisional_ref', 'provisional_on', ...TEXTS, 'items', 'limits', 'health_limits'];
const MAX_FROM_DAY = 28; // the database's check: a day every month has
const REF_RE = /^[A-Z]{2,10}-[0-9]{1,4}$/;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function fail(where, message) {
  throw new Error(where ? `${where}: ${message}` : message);
}
const isObject = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const isText = (v) => typeof v === 'string' && v.trim() !== '';
const isPositive = (v) => typeof v === 'number' && Number.isFinite(v) && v > 0;
const isPositiveInt = (v) => Number.isInteger(v) && v > 0;

/** Exactly these keys: unknown first, then missing. */
function keys(where, obj, allowed) {
  if (!isObject(obj)) fail(where, 'must be a mapping');
  for (const k of Object.keys(obj)) if (!allowed.includes(k)) fail(where, `unknown key "${k}"`);
  for (const k of allowed) if (!(k in obj)) fail(where, `missing key "${k}"`);
}

/** The limit names of the health rules (method.limits in r1-health.yaml). */
function healthLimitNames() {
  const doc = YAML.parse(readFileSync(HEALTH_PATH, 'utf8'));
  const limits = doc?.method?.limits;
  if (!isObject(limits)) fail('', `${path.relative(ROOT, HEALTH_PATH)} has no method.limits`);
  return Object.keys(limits);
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
  for (const k of TEXTS) if (!isText(m[k])) fail('method', `${k} must be non-empty text`);
  keys('method.items', m.items, CODES);
  if (Object.keys(m.items).join(',') !== CODES.join(',')) fail('method.items', `must be in the order ${CODES.join(', ')}`);
  for (const [code, kind, figures] of ITEMS) {
    const where = `method.items.${code}`;
    const item = m.items[code];
    keys(where, item, ITEM_KEYS);
    if (item.kind !== kind) fail(where, `kind must be ${kind}`);
    if (!Array.isArray(item.figures) || item.figures.join(',') !== figures.join(',')) {
      fail(where, `figures must be [${figures.join(', ')}]`);
    }
    for (const k of ITEM_TEXTS) if (!isText(item[k])) fail(where, `${k} must be non-empty text`);
  }
  keys('method.limits', m.limits, LIMITS);
  for (const k of LIMITS) if (!isPositive(m.limits[k])) fail('method.limits', `${k} must be a positive number`);
  if (!isPositiveInt(m.limits.expenses_from_day) || m.limits.expenses_from_day > MAX_FROM_DAY) {
    fail('method.limits', `expenses_from_day must be a whole number from 1 to ${MAX_FROM_DAY}`);
  }
  keys('method.health_limits', m.health_limits, HEALTH_LIMITS);
  const names = healthLimitNames();
  for (const k of HEALTH_LIMITS) {
    const v = m.health_limits[k];
    if (!isText(v) || !names.includes(v)) fail('method.health_limits', `${k} must name a limit of r1-health.yaml`);
  }
}

/** { version, definition, definition_sha, provisionalRef, provisionalOn }; throws on any invalid rule. */
export function parseInsights(yamlText) {
  let doc;
  try {
    doc = YAML.parse(yamlText);
  } catch (e) {
    fail('', `YAML does not parse: ${String(e?.message ?? e).split('\n')[0]}`);
  }
  keys('top level', doc, ['method']);
  checkMethod(doc.method);
  const { version, provisional_ref: provisionalRef, provisional_on: provisionalOn, ...definition } = doc.method;
  return { version, definition, definition_sha: sha256(canonicalJson(definition)), provisionalRef, provisionalOn };
}

/** Throws unless the version is in the lock with the same sha. */
export function checkLock(insights, lock) {
  const sha = lock?.[String(insights.version)];
  if (sha === undefined) fail('', `version ${insights.version} is not in the lock file (run with --lock)`);
  if (sha !== insights.definition_sha) fail('', `version ${insights.version} changed without a new version`);
}

/** A new lock with the version added; throws if a locked version would change. Keys sorted. */
export function updateLock(insights, lock) {
  const v = String(insights.version);
  if (lock?.[v] !== undefined && lock[v] !== insights.definition_sha) fail('', `version ${v} changed without a new version`);
  return JSON.parse(canonicalJson({ ...(lock ?? {}), [v]: insights.definition_sha }));
}

const lit = (s) => `'${String(s).replace(/'/g, "''")}'`;

/** The M2 seed migration text; deterministic, and safe on an empty or an already seeded database. */
export function renderSql(yamlText, lock) {
  const a = parseInsights(yamlText);
  checkLock(a, lock);
  return [
    '-- M2 insight seed (06c): generated by scripts/metrics/build-insights.mjs from',
    '-- packages/metrics/r1-insights.yaml. Do not edit by hand; regenerate and check with --check.',
    `-- Method version ${a.version} with one provisional certification (${a.provisionalRef}).`,
    '',
    `update metrics.insight_method set is_current = false where is_current and version <> ${a.version};`,
    '',
    'insert into metrics.insight_method (version, definition, definition_sha, is_current)',
    `values (${a.version}, ${lit(canonicalJson(a.definition))}::jsonb, ${lit(a.definition_sha)}, true)`,
    'on conflict do nothing;',
    '',
    'insert into metrics.insight_certification (version, level, approved_by_ref, approved_on)',
    `values (${a.version}, 'provisional', ${lit(a.provisionalRef)}, ${lit(a.provisionalOn)})`,
    'on conflict do nothing;',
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
    writeFileSync(LOCK_PATH, `${JSON.stringify(updateLock(parseInsights(yamlText), lock), null, 2)}\n`);
    return 0;
  }
  if (argv[0] === '--check' && argv.length === 2) {
    if (readFileSync(argv[1], 'utf8') !== renderSql(yamlText, lock)) {
      process.stderr.write(`build-insights: ${argv[1]} differs from the generated SQL\n`);
      return 1;
    }
    return 0;
  }
  if (argv.length === 0) {
    process.stdout.write(renderSql(yamlText, lock));
    return 0;
  }
  process.stderr.write('usage: build-insights.mjs [--check <file> | --lock]\n');
  return 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`build-insights: ${String(e?.message ?? e).split('\n')[0]}\n`);
    process.exitCode = 1;
  }
}
