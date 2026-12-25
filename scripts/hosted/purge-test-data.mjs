#!/usr/bin/env node
// 01b AC-33/34: purge `.test` users from the dev project; 01c AC-10: or from the staging project.
//
//   node scripts/hosted/purge-test-data.mjs --target <dev|staging> [--include-fixture] [--dry-run]
//
// Env: SUPABASE_URL, SUPABASE_SECRET_KEY; for staging also E2E_TARGET, SUPABASE_REF. Refuses (exit 2)
// before any network call unless the key is set and
//   - dev: the URL host is `<ref>.supabase.co` with ref in .claude/hooks/refs.json `dev`, or
//   - staging: E2E_TARGET=staging and the URL host is `<SUPABASE_REF>.supabase.co` with a ref that is
//     not a dev ref.
// prod (and anything else) is always refused. Selects only `.test` emails matching ^e2e-[a-z0-9]+- (per-run users) plus, with
// --include-fixture, the 4 fixture emails. Prints counts only (never an email, id or key).
// Exit 1 if any delete failed. `run(argv, env, fetchImpl)` is exported for tests; the CLI runs only
// when this file is executed directly.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REFS_FILE = path.join(HERE, '..', '..', '.claude', 'hooks', 'refs.json');
const PER_PAGE = 1000;
const MAX_PAGES = 1000;
const PER_RUN = /^e2e-[a-z0-9]+-[^@]*@[^@]+\.test$/;
const FIXTURE_EMAILS = new Set(['owner@nexa.test', 'multi@nexa.test', 'nomember@nexa.test', 'other@nexa.test']);

class Refusal extends Error {}

function parseArgs(argv) {
  const o = { target: undefined, includeFixture: false, dryRun: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--target') o.target = argv[++i];
    else if (a.startsWith('--target=')) o.target = a.slice('--target='.length);
    else if (a === '--include-fixture') o.includeFixture = true;
    else if (a === '--dry-run') o.dryRun = true;
    else throw new Refusal(`unknown argument "${a}"`);
  }
  return o;
}

function guard(o, env) {
  if (o.target !== 'dev' && o.target !== 'staging') {
    throw new Refusal('only --target dev or staging is allowed (purge never runs against prod or local)');
  }
  const refs = JSON.parse(readFileSync(REFS_FILE, 'utf8'));
  const dev = new Set(Array.isArray(refs.dev) ? refs.dev : []);
  let url;
  try {
    url = new URL((env.SUPABASE_URL ?? '').trim());
  } catch {
    throw new Refusal('SUPABASE_URL is missing or not a URL');
  }
  const m = /^([a-z]{20})\.supabase\.co$/.exec(url.hostname);
  const hostOk = url.protocol === 'https:' && url.port === '' && !!m;
  if (o.target === 'dev') {
    if (!hostOk || !dev.has(m[1])) {
      throw new Refusal('SUPABASE_URL host is not <ref>.supabase.co with a dev ref from .claude/hooks/refs.json');
    }
  } else {
    // By hand, production's values in the environment would look like staging's: only the guarded workflow may run it.
    if (env.GITHUB_ACTIONS !== 'true') throw new Refusal('--target staging runs only in GitHub Actions (regression.yml)');
    if ((env.E2E_TARGET ?? '').trim() !== 'staging') throw new Refusal('--target staging needs E2E_TARGET=staging');
    const ref = (env.SUPABASE_REF ?? '').trim();
    if (!ref) throw new Refusal('SUPABASE_REF is empty');
    if (!hostOk || m[1] !== ref || dev.has(ref)) {
      throw new Refusal('SUPABASE_URL host is not <SUPABASE_REF>.supabase.co with a ref that is not a dev ref');
    }
  }
  const key = (env.SUPABASE_SECRET_KEY ?? '').trim();
  if (!key) throw new Refusal('SUPABASE_SECRET_KEY is empty');
  return { base: `https://${url.hostname}`, key };
}

export function isSelected(email, includeFixture) {
  if (typeof email !== 'string') return false;
  const e = email.toLowerCase();
  if (!e.endsWith('.test')) return false;
  if (PER_RUN.test(e)) return true;
  return includeFixture && FIXTURE_EMAILS.has(e);
}

async function listAll(base, headers, fetchImpl) {
  const users = [];
  for (let page = 1; page <= MAX_PAGES; page++) {
    const res = await fetchImpl(`${base}/auth/v1/admin/users?page=${page}&per_page=${PER_PAGE}`, { method: 'GET', headers });
    if (!res.ok) throw new Error(`listing users failed (HTTP ${res.status})`);
    const body = await res.json();
    const batch = Array.isArray(body?.users) ? body.users : [];
    users.push(...batch);
    if (batch.length < PER_PAGE) return users;
  }
  throw new Error('listing users did not end within the page limit');
}

export async function run(argv, env, fetchImpl) {
  let o;
  let target;
  try {
    o = parseArgs(argv);
    target = guard(o, env);
  } catch (e) {
    process.stderr.write(`purge: refused: ${e instanceof Refusal ? e.message : 'could not evaluate the target; failing closed'}\n`);
    return 2;
  }
  const headers = { apikey: target.key, Authorization: `Bearer ${target.key}` };
  try {
    const users = await listAll(target.base, headers, fetchImpl);
    const selected = users.filter((u) => isSelected(u?.email, o.includeFixture));
    let deleted = 0;
    let failed = 0;
    if (!o.dryRun) {
      for (const u of selected) {
        const res = await fetchImpl(`${target.base}/auth/v1/admin/users/${encodeURIComponent(u.id)}`, { method: 'DELETE', headers });
        if (res.ok) deleted++;
        else failed++;
      }
    }
    const after = await listAll(target.base, headers, fetchImpl);
    const remaining = after.filter((u) => isSelected(u?.email, o.includeFixture)).length;
    process.stdout.write(
      `listed=${users.length}\nselected=${selected.length}\ndeleted=${deleted}\nfailed=${failed}\nremaining_test_users=${remaining}\n` +
        (o.dryRun ? 'dry_run=1\n' : ''),
    );
    return failed > 0 ? 1 : 0;
  } catch (e) {
    process.stderr.write(`purge: ${String(e?.message ?? e).split('\n')[0]}\n`);
    return 1;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  run(process.argv.slice(2), process.env, globalThis.fetch).then((code) => {
    process.exitCode = code;
  });
}
