#!/usr/bin/env node
// 01b AC-9 (+ A3): fail-closed preflight for hosted workflows.
//
//   node scripts/hosted/preflight.mjs --target <dev|staging|prod> --mode <full|smoke|deploy>
//
// Env: SUPABASE_REF, SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY (the target environment's variables),
// GITHUB_OUTPUT; in modes full and deploy also SUPABASE_DB_URL (A8), whose classified ref must be
// SUPABASE_REF; in mode full also SENTRY_DSN (A12: the DSN the e2e build gets; listed by name only);
// in modes full and smoke also REGRESSION_ASSIGNEE (A14: notify assigns the failure issue to it).
// Order: arguments → missing variables → URL/ref → DB URL. On any refusal: exit 1, one-line
// reason on stderr (names only, never values or refs), nothing written to $GITHUB_OUTPUT.
// Otherwise exit 0 and append target=, mode=, ref= to $GITHUB_OUTPUT.
// 01c AC-7: staging + full and staging + deploy need the same names as dev; prod accepts smoke only.
import { appendFileSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { classifyPgUrl } from '../../.claude/hooks/pg-url.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REFS_FILE = path.join(HERE, '..', '..', '.claude', 'hooks', 'refs.json');
const TARGETS = ['dev', 'staging', 'prod'];
const MODES = ['full', 'smoke', 'deploy'];
const VARS = ['SUPABASE_REF', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY'];

class Refusal extends Error {}

export function devRefs() {
  const refs = JSON.parse(readFileSync(REFS_FILE, 'utf8'));
  if (!Array.isArray(refs.dev)) throw new Refusal('.claude/hooks/refs.json has no "dev" array; failing closed');
  return new Set(refs.dev);
}

function parseArgs(argv) {
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const eq = a.indexOf('=');
    const name = a.startsWith('--') && eq > 0 ? a.slice(0, eq) : a;
    const value = name !== a ? a.slice(eq + 1) : argv[++i];
    if (name === '--target') o.target = value;
    else if (name === '--mode') o.mode = value;
    else throw new Refusal(`unknown argument "${name}"; usage: preflight.mjs --target <dev|staging|prod> --mode <full|smoke|deploy>`);
  }
  return o;
}

/** Returns { target, mode, ref } or throws Refusal. Pure apart from reading refs.json. */
export function check(argv, env) {
  const { target, mode } = parseArgs(argv);
  if (!TARGETS.includes(target)) throw new Refusal('--target must be one of dev|staging|prod');
  if (!MODES.includes(mode)) throw new Refusal('--mode must be one of full|smoke|deploy');
  if (target === 'prod' && mode === 'full') throw new Refusal('prod accepts smoke only');
  // 01c AC-7: staging takes full and deploy like dev; prod stays smoke only (no secrets there, ever).
  if (mode === 'deploy' && target === 'prod') throw new Refusal('deploy mode targets dev or staging only');

  // A12 R1 / A14: full needs SENTRY_DSN; full and smoke need REGRESSION_ASSIGNEE (notify).
  const required =
    mode === 'smoke'
      ? [...VARS, 'REGRESSION_ASSIGNEE']
      : mode === 'deploy'
        ? [...VARS, 'SUPABASE_DB_URL']
        : [...VARS, 'SUPABASE_DB_URL', 'SENTRY_DSN', 'REGRESSION_ASSIGNEE'];
  const missing = required.filter((n) => !(env[n] ?? '').trim());
  if (missing.length) {
    throw new Refusal(`environment '${target}' is not configured: ${missing.join(', ')} missing; see sdlc/releases/README.md`);
  }

  const ref = env.SUPABASE_REF.trim();
  let url;
  try {
    url = new URL(env.SUPABASE_URL.trim());
  } catch {
    throw new Refusal(`environment '${target}': SUPABASE_URL is not a URL`);
  }
  if (url.protocol !== 'https:' || url.hostname !== `${ref}.supabase.co` || url.port !== '') {
    throw new Refusal(`environment '${target}': SUPABASE_URL host is not <SUPABASE_REF>.supabase.co`);
  }
  const dev = devRefs();
  if (target === 'dev' && !dev.has(ref)) {
    throw new Refusal("environment 'dev': SUPABASE_REF is not a dev ref in .claude/hooks/refs.json");
  }
  if (target !== 'dev' && dev.has(ref)) {
    throw new Refusal(`environment '${target}': SUPABASE_REF is the dev ref; refusing to treat dev as ${target}`);
  }
  if (mode !== 'smoke') {
    // A8 R1: the DB URL the jobs will use must point at this same project (names only on refusal).
    const db = classifyPgUrl(env.SUPABASE_DB_URL.trim());
    if (db.kind !== 'hosted' || db.ref !== ref) {
      throw new Refusal(`environment '${target}': SUPABASE_DB_URL is not a hosted URL of SUPABASE_REF`);
    }
  }
  return { target, mode, ref };
}

export function run(argv, env) {
  let res;
  try {
    res = check(argv, env);
  } catch (e) {
    const msg = e instanceof Refusal ? e.message : `could not evaluate (${String(e?.message ?? e).split('\n')[0]}); failing closed`;
    process.stderr.write(`preflight: ${msg}\n`);
    return 1;
  }
  if (!env.GITHUB_OUTPUT) {
    process.stderr.write('preflight: GITHUB_OUTPUT is not set; failing closed\n');
    return 1;
  }
  appendFileSync(env.GITHUB_OUTPUT, `target=${res.target}\nmode=${res.mode}\nref=${res.ref}\n`);
  process.stdout.write(`preflight: ok (target ${res.target}, mode ${res.mode})\n`);
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = run(process.argv.slice(2), process.env);
}
