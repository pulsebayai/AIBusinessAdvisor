#!/usr/bin/env node
// 01c AC-24 to AC-27: release the production database from GitHub (.github/workflows/release-db.yml).
//
//   node scripts/release/release-db.mjs --step <check|plan|apply>
//
// Runs only in GitHub Actions on main. Env: RELEASE_COMMIT (all steps); SUPABASE_DB_URL, SUPABASE_REF and
// RELEASE_DIR (a checkout of that commit: only its supabase/ files are used) for plan and apply; PLAN_DIGEST for apply.
//   check  the commit is on main and has a green full test run on a hosted environment (regression.yml), and the
//          GitHub environment prod-db asks for an approval and is limited to main. No secrets.
//   plan   shows which migrations production would get, and hands on their digest. Reads only.
//   apply  works the plan out again and goes on only if its digest is the approved one; then pushes and checks that
//          every migration file is in production's history.
// plan and apply first prove the project: the URL's ref is SUPABASE_REF and not dev, no staging marker, and the
// project is new and empty or an advisor database (project-kind.sql).
// Actions logs are public: the password is masked first, and the URL, password and ref are cut from all output.
// "Nothing was applied" is said only before the push. `run({ argv, env, io, exec })` resolves to the exit code.
// The same release can be run from a terminal instead: migrate.mjs.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { classifyPgUrl } from '../../.claude/hooks/pg-url.mjs';
import { markerQuery, pgEnv } from '../hosted/staging-marker.mjs';
import { makeRedactor, passwords, readDevRefs } from './migrate.mjs';

const KIND_FILE = path.join(path.dirname(fileURLToPath(import.meta.url)), 'project-kind.sql');
const HISTORY_TABLE_SQL = "select to_regclass('supabase_migrations.schema_migrations') is not null";
const HISTORY_SQL = 'select version from supabase_migrations.schema_migrations order by version';
const STEPS = ['check', 'plan', 'apply'];
// Both ran in a full test run; a smoke run skips them.
const FULL_RUN_JOBS = ['db (pgTAP on the target)', 'e2e (hosted, the target)'];

class Refusal extends Error {}

const lines = (text) => String(text ?? '').split('\n').map((l) => l.trim()).filter(Boolean);
const versionOf = (file) => file.split('_')[0];

function checkCommit({ env, commit, exec }) {
  if (exec('git', ['merge-base', '--is-ancestor', commit, 'HEAD'])?.status !== 0) throw new Refusal('that commit is not on main');
  const get = (url, otherwise = 'GitHub did not answer; run the workflow again') => {
    const res = exec('gh', ['api', url]);
    if (res?.status !== 0) throw new Refusal(otherwise);
    return JSON.parse(res.stdout);
  };
  const repo = `repos/${env.GITHUB_REPOSITORY}`;
  // GitHub creates a missing environment, without protection, when a job names it: the approvals would be skipped.
  const settings = get(`${repo}/environments/prod-db`, 'the GitHub environment prod-db cannot be read; create it first (Settings, Environments)');
  if (!settings.protection_rules?.some((r) => r.type === 'required_reviewers' && r.reviewers?.length)) {
    throw new Refusal('the GitHub environment prod-db has no required reviewer');
  }
  const limited = settings.deployment_branch_policy?.custom_branch_policies === true;
  const branches = limited
    ? get(`${repo}/environments/prod-db/deployment-branch-policies`, 'the branch rules of the GitHub environment prod-db cannot be read').branch_policies
    : [];
  if (branches?.length !== 1 || branches[0].name !== 'main' || (branches[0].type ?? 'branch') !== 'branch') {
    throw new Refusal('the GitHub environment prod-db must be limited to the branch main only (Deployment branches: Selected branches, main)');
  }
  const actions = `${repo}/actions`;
  const { workflow_runs: runs } = get(`${actions}/workflows/regression.yml/runs?head_sha=${commit}&status=success&per_page=100`);
  const full = runs.find((r) => {
    const { jobs } = get(`${actions}/runs/${r.id}/jobs?per_page=100`);
    return FULL_RUN_JOBS.every((name) => jobs.some((j) => j.name === name && j.conclusion === 'success'));
  });
  if (!full) throw new Refusal('that commit has no green full test run (Actions, Regression, mode full)');
  return full.html_url;
}

/** The checked connection string. Every refusal here comes before any database call. */
function readTarget(env) {
  const url = (env.SUPABASE_DB_URL ?? '').trim();
  const ref = (env.SUPABASE_REF ?? '').trim();
  if (!url) throw new Refusal('the secret SUPABASE_DB_URL is missing in the environment prod-db');
  if (!ref) throw new Refusal('the secret SUPABASE_REF is missing in the environment prod-db');
  const c = classifyPgUrl(url);
  if (c.kind !== 'hosted' || !pgEnv(url)) {
    throw new Refusal('SUPABASE_DB_URL is not a readable Supabase connection string (symbols in the password must be percent-encoded)');
  }
  if (c.ref !== ref) throw new Refusal('SUPABASE_DB_URL and SUPABASE_REF name different projects');
  if (readDevRefs().has(c.ref)) throw new Refusal('SUPABASE_DB_URL is the dev project');
  const { PGHOST, PGPORT } = pgEnv(url);
  if (!PGHOST.endsWith('.pooler.supabase.com') || PGPORT !== '5432') {
    throw new Refusal('SUPABASE_DB_URL is not the session pooler address (Connect, Session pooler, port 5432)');
  }
  return url;
}

function query(exec, url, sql) {
  const res = exec('psql', ['-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', sql], { env: pgEnv(url) });
  return res?.status === 0 ? lines(res.stdout) : null;
}

/** Proves the project, then works out what it does not have yet. Reads only. */
function makePlan({ url, ref, commit, dir, exec, show }) {
  const marker = markerQuery(url, exec);
  if (marker === 't') throw new Refusal('this database carries the staging marker; it is not production');
  if (marker !== 'f') throw new Refusal('could not read whether this is staging (the marker); check the connection string and its password');

  const kind = query(exec, url, readFileSync(KIND_FILE, 'utf8'))?.[0];
  if (kind === 'other') {
    throw new Refusal('this project is neither new and empty nor an advisor database (it holds other tables or accounts)');
  }
  if (kind !== 'fresh' && kind !== 'advisor') throw new Refusal('could not read what this project holds');

  const hasHistory = query(exec, url, HISTORY_TABLE_SQL)?.[0];
  const applied = hasHistory === 'f' ? [] : hasHistory === 't' ? query(exec, url, HISTORY_SQL) : null;
  if (!applied) throw new Refusal('could not read the migration history');

  const migrations = path.join(dir, 'supabase', 'migrations');
  const files = readdirSync(migrations).filter((f) => /^\d+_.*\.sql$/.test(f)).sort();
  if (!files.length) throw new Refusal('the commit has no migration files');
  const versions = files.map(versionOf);
  const unknown = applied.filter((v) => !versions.includes(v));
  if (unknown.length) throw new Refusal(`production already has ${unknown.length} change(s) that are not in this commit; choose a later commit`);
  const pending = files.filter((f) => !applied.includes(versionOf(f)));

  const dry = exec('supabase', ['db', 'push', `--remote=${url}`, '--skip-vault', '--dry-run', '--workdir', dir]);
  show(dry);
  if (dry?.status !== 0) throw new Refusal('the dry run failed');
  const listed = `${dry.stdout}\n${dry.stderr}`.match(/\b\d{8,}_[\w-]+\.sql\b/g) ?? [];
  if ([...new Set(listed)].sort().join() !== pending.join()) throw new Refusal('the dry run lists other files than the ones production is missing');

  const digest = createHash('sha256').update(JSON.stringify([ref, commit, kind, applied]));
  for (const f of files) digest.update(`\0${f}\0`).update(readFileSync(path.join(migrations, f)));
  return { kind, versions, pending, digest: digest.digest('hex') };
}

function describe({ kind, pending }, commit) {
  const what = kind === 'fresh' ? 'a new, empty project' : 'an existing advisor database';
  const head = `Commit: \`${commit}\`\n\nProduction is ${what}.\n\n`;
  if (!pending.length) return `## Production database: nothing to apply\n\n${head}It already has every change in this commit.\n`;
  const list = pending.map((f, i) => `${i + 1}. \`${f}\``).join('\n');
  return `## ${pending.length} database change${pending.length === 1 ? '' : 's'} for production\n\n${head}Nothing has been applied yet. Approve the job \`apply\` to apply exactly this list, or reject it.\n\n${list}\n`;
}

export async function run({ argv = [], env = {}, io, exec } = {}) {
  let redact = (t) => String(t ?? '');
  let pushing = false;
  const say = (text) => io.print(redact(text));
  const summary = (text) => env.GITHUB_STEP_SUMMARY && appendFileSync(env.GITHUB_STEP_SUMMARY, `${redact(text)}\n`);
  const show = (res) => {
    const out = [res?.stdout, res?.stderr].filter(Boolean).join('\n').trim();
    if (out) say(out);
  };
  const failed = (msg) => {
    say(`::error::release-db: ${msg}`);
    return 1;
  };

  try {
    const step = argv[0] === '--step' && argv.length === 2 ? argv[1] : '';
    if (!STEPS.includes(step)) throw new Refusal('usage: release-db.mjs --step <check|plan|apply>');
    if (env.GITHUB_ACTIONS !== 'true') throw new Refusal('this script runs only in GitHub Actions; from a terminal, use migrate.mjs');
    if (env.GITHUB_REF !== 'refs/heads/main') throw new Refusal('run this workflow on main');
    const commit = env.RELEASE_COMMIT ?? '';
    if (!/^[0-9a-f]{40}$/.test(commit)) throw new Refusal('the commit must be the full 40-character id');

    if (step === 'check') {
      const runUrl = checkCommit({ env, commit, exec });
      summary(`Commit \`${commit}\` is on main. A full test run on it is green (dev or staging; open it to see which): ${runUrl}`);
      say('release-db: the commit is on main and its full test run is green.');
      return 0;
    }

    const typed = (env.SUPABASE_DB_URL ?? '').trim();
    for (const p of new Set(passwords(typed))) io.print(`::add-mask::${p}`);
    const cut = makeRedactor(typed);
    const refs = [classifyPgUrl(typed).ref, (env.SUPABASE_REF ?? '').trim()].filter(Boolean);
    redact = (t) => refs.reduce((s, r) => s.split(r).join('***'), cut(t));
    const url = readTarget(env);
    const dir = env.RELEASE_DIR ?? '';
    if (!dir) throw new Refusal('RELEASE_DIR is missing');
    const plan = makePlan({ url, ref: classifyPgUrl(url).ref, commit, dir, exec, show });

    if (step === 'plan') {
      const text = describe(plan, commit);
      summary(text);
      say(text);
      appendFileSync(env.GITHUB_OUTPUT, `count=${plan.pending.length}\ndigest=${plan.digest}\n`);
      return 0;
    }

    if (env.PLAN_DIGEST !== plan.digest) {
      throw new Refusal('production or the files are not what you approved; start the workflow again to see the new list');
    }
    pushing = true;
    const pushed = exec('supabase', ['db', 'push', `--remote=${url}`, '--skip-vault', '--yes', '--workdir', dir]);
    show(pushed);
    if (pushed?.status !== 0) {
      return failed('the push failed. Some migrations may have been applied; check the migration history before running it again');
    }
    const history = query(exec, url, HISTORY_SQL);
    if (!history) return failed('the push finished, but the migration history could not be read; check it before going on');
    const missing = plan.versions.filter((v) => !history.includes(v));
    if (missing.length) return failed(`the push finished, but these are not in the production history: ${missing.join(', ')}`);
    summary(`## Production database released\n\nCommit: \`${commit}\`\n\nApplied: ${plan.pending.length}. Every migration file is in the production history.`);
    say('release-db: done. Every migration file is in the production history.');
    return 0;
  } catch (e) {
    if (pushing) return failed('an unexpected error stopped it after the push started. Some migrations may have been applied; check the migration history');
    return failed(`refused: ${e instanceof Refusal ? e.message : 'an unexpected error stopped it before the push'}. Nothing was applied.`);
  }
}

/** Inherited PG* variables are dropped (only ours reach psql); output is captured. */
function realExec(cmd, args, opts = {}) {
  const base = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^PG/.test(k)));
  const res = spawnSync(cmd, args, {
    encoding: 'utf8',
    env: { ...base, ...(opts.env ?? {}) },
    stdio: ['ignore', 'pipe', 'pipe'],
    maxBuffer: 64 * 1024 * 1024,
  });
  return { status: res.status, stdout: res.stdout ?? '', stderr: res.stderr ?? '', error: res.error };
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const io = { print: (text) => process.stdout.write(`${text}\n`) };
  process.exitCode = await run({ argv: process.argv.slice(2), env: process.env, io, exec: realExec });
}
