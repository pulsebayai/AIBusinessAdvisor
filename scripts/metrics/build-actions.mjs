#!/usr/bin/env node
// 06a (plan step 1, AC-21): turns the reviewed action card rules (packages/metrics/r1-actions.yaml) into the
// M2 seed migration: the metrics.action_method row and its `provisional` certification.
//
//   node scripts/metrics/build-actions.mjs                 # print the SQL
//   node scripts/metrics/build-actions.mjs --check <file>  # exit 1 if <file> differs from the SQL
//   node scripts/metrics/build-actions.mjs --lock          # add a new version to actions.lock.json
//
// definition = `method` without version, provisional_ref and provisional_on; definition_sha = sha256 of it
// as compact JSON with keys sorted at every level (same helpers as build-definitions.mjs). The lock file
// ({ version: sha }) makes "changed without a new version" fail before any migration exists.
// Errors: one line on stderr, exit 1. The CLI runs only when this file is executed directly.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import YAML from 'yaml';

import { canonicalJson, sha256 } from './build-definitions.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
export const YAML_PATH = path.join(ROOT, 'packages', 'metrics', 'r1-actions.yaml');
export const LOCK_PATH = path.join(ROOT, 'packages', 'metrics', 'actions.lock.json');

const TEXTS = ['summary', 'amounts', 'confidence', 'order', 'week', 'after'];
const RULES = ['supplier_bills', 'overdue_collections', 'unsold_stock', 'margin_fall', 'sales_fall'];
const WEIGHTS = ['high', 'medium'];
const WHOLE = ['max_per_week', 'day_gap', 'wait_days', 'not_relevant_days', 'reopen_days'];
const LIMITS = ['min_amount_pct', 'sales_fall_pct', ...WHOLE];
const METHOD = ['version', 'provisional_ref', 'provisional_on', ...TEXTS, 'rules', 'weights', 'holidays', 'limits'];
const MAX_PER_WEEK = 6; // one new card a day, Monday to Saturday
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

/** MM-DD that exists in a leap year. */
function isMonthDay(v) {
  if (typeof v !== 'string' || !/^\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`2028-${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(5, 10) === v;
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
  keys('method.rules', m.rules, RULES);
  for (const k of RULES) if (!isText(m.rules[k])) fail('method.rules', `${k} must be non-empty text`);
  keys('method.weights', m.weights, WEIGHTS);
  for (const k of WEIGHTS) if (!isPositive(m.weights[k])) fail('method.weights', `${k} must be a positive number`);
  if (m.weights.medium > m.weights.high) fail('method.weights', 'medium must not be above high');
  if (!Array.isArray(m.holidays)) fail('method', 'holidays must be a list');
  m.holidays.forEach((h, i) => {
    if (!isMonthDay(h)) fail(`method.holidays[${i}]`, `invalid holiday: "${h}" is not a MM-DD date`);
    if (m.holidays.indexOf(h) !== i) fail(`method.holidays[${i}]`, `invalid holiday: duplicate "${h}"`);
  });
  keys('method.limits', m.limits, LIMITS);
  for (const k of LIMITS) if (!isPositive(m.limits[k])) fail('method.limits', `${k} must be a positive number`);
  for (const k of WHOLE) if (!isPositiveInt(m.limits[k])) fail('method.limits', `${k} must be a whole number`);
  if (m.limits.max_per_week > MAX_PER_WEEK) fail('method.limits', `max_per_week must be at most ${MAX_PER_WEEK}`);
}

/** { version, definition, definition_sha, provisionalRef, provisionalOn }; throws on any invalid rule. */
export function parseActions(yamlText) {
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
export function checkLock(actions, lock) {
  const sha = lock?.[String(actions.version)];
  if (sha === undefined) fail('', `version ${actions.version} is not in the lock file (run with --lock)`);
  if (sha !== actions.definition_sha) fail('', `version ${actions.version} changed without a new version`);
}

/** A new lock with the version added; throws if a locked version would change. Keys sorted. */
export function updateLock(actions, lock) {
  const v = String(actions.version);
  if (lock?.[v] !== undefined && lock[v] !== actions.definition_sha) fail('', `version ${v} changed without a new version`);
  return JSON.parse(canonicalJson({ ...(lock ?? {}), [v]: actions.definition_sha }));
}

const lit = (s) => `'${String(s).replace(/'/g, "''")}'`;

/** The M2 seed migration text; deterministic, and safe on an empty or an already seeded database. */
export function renderSql(yamlText, lock) {
  const a = parseActions(yamlText);
  checkLock(a, lock);
  return [
    '-- M2 action seed (06a): generated by scripts/metrics/build-actions.mjs from',
    '-- packages/metrics/r1-actions.yaml. Do not edit by hand; regenerate and check with --check.',
    `-- Method version ${a.version} with one provisional certification (${a.provisionalRef}).`,
    '',
    `update metrics.action_method set is_current = false where is_current and version <> ${a.version};`,
    '',
    'insert into metrics.action_method (version, definition, definition_sha, is_current)',
    `values (${a.version}, ${lit(canonicalJson(a.definition))}::jsonb, ${lit(a.definition_sha)}, true)`,
    'on conflict do nothing;',
    '',
    'insert into metrics.action_certification (version, level, approved_by_ref, approved_on)',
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
    writeFileSync(LOCK_PATH, `${JSON.stringify(updateLock(parseActions(yamlText), lock), null, 2)}\n`);
    return 0;
  }
  if (argv[0] === '--check' && argv.length === 2) {
    if (readFileSync(argv[1], 'utf8') !== renderSql(yamlText, lock)) {
      process.stderr.write(`build-actions: ${argv[1]} differs from the generated SQL\n`);
      return 1;
    }
    return 0;
  }
  if (argv.length === 0) {
    process.stdout.write(renderSql(yamlText, lock));
    return 0;
  }
  process.stderr.write('usage: build-actions.mjs [--check <file> | --lock]\n');
  return 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`build-actions: ${String(e?.message ?? e).split('\n')[0]}\n`);
    process.exitCode = 1;
  }
}
