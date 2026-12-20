#!/usr/bin/env node
// 01b AC-2: median wall time (run start → last job end) of the last N completed `ci.yml` runs on
// `pull_request` whose `changes` job said `code=true`. Exit 1 when fewer than N such runs exist
// (prints how many) or when the median exceeds 10 minutes.
//
//   node scripts/ci-timing.mjs --workflow ci.yml --last 10 [--json] [--from-file <runs.json>]
//
// `--from-file` reads `[{ databaseId, startedAt, completedAt, code }]` instead of calling `gh`
// (tests never call gh). Live mode uses `gh run list` + `gh api` with GITHUB_TOKEN/GH_TOKEN.
// The CLI runs only when this file is executed directly (importing it has no side effects).
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

export const LIMIT_MIN = 10;

/** Median wall time in minutes over runs with `code === true`. NaN when there are none. */
export function median(runs) {
  const mins = runs
    .filter((r) => r && r.code === true)
    .map((r) => (Date.parse(r.completedAt) - Date.parse(r.startedAt)) / 60000)
    .filter((m) => Number.isFinite(m))
    .sort((a, b) => a - b);
  if (mins.length === 0) return Number.NaN;
  const mid = Math.floor(mins.length / 2);
  const value = mins.length % 2 ? mins[mid] : (mins[mid - 1] + mins[mid]) / 2;
  return Math.round(value * 100) / 100;
}

/** The newest `last` code runs by startedAt. */
export function newestCodeRuns(runs, last) {
  return runs
    .filter((r) => r && r.code === true && r.startedAt && r.completedAt)
    .sort((a, b) => Date.parse(b.startedAt) - Date.parse(a.startedAt))
    .slice(0, last);
}

function parseArgs(argv) {
  const o = { workflow: 'ci.yml', last: 10, json: false, fromFile: undefined };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--workflow') o.workflow = argv[++i];
    else if (a === '--last') o.last = Number(argv[++i]);
    else if (a === '--json') o.json = true;
    else if (a === '--from-file') o.fromFile = argv[++i];
    else throw new Error(`unknown argument: ${a}`);
  }
  if (!Number.isInteger(o.last) || o.last < 1) throw new Error('--last must be a positive integer');
  if (!o.workflow) throw new Error('--workflow is required');
  return o;
}

function gh(args) {
  const r = spawnSync('gh', args, { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  if (r.status !== 0) throw new Error(`gh ${args.slice(0, 2).join(' ')} failed (exit ${r.status})`);
  return r.stdout;
}

/** Live mode: completed pull_request runs, with `code` read from the `changes` job's step log outcome. */
function loadLive(workflow, last) {
  const list = JSON.parse(
    gh([
      'run', 'list', '--workflow', workflow, '--event', 'pull_request', '--status', 'completed',
      '--limit', String(Math.max(last * 5, 50)), '--json', 'databaseId,startedAt,updatedAt,conclusion',
    ]),
  );
  const runs = [];
  for (const run of list) {
    if (runs.filter((r) => r.code).length >= last) break;
    const jobs = JSON.parse(gh(['api', `repos/{owner}/{repo}/actions/runs/${run.databaseId}/jobs?per_page=100`])).jobs ?? [];
    // `code=true` ⇔ the code-path jobs ran (docs-only runs skip them, ci.yml `changes`).
    const code = jobs.some((j) => j.name !== 'changes' && j.name !== 'docs-only' && j.name !== 'ci-gate' && j.conclusion !== 'skipped');
    const ends = jobs.map((j) => j.completed_at).filter(Boolean).sort();
    runs.push({ databaseId: run.databaseId, startedAt: run.startedAt, completedAt: ends.at(-1) ?? run.updatedAt, code });
  }
  return runs;
}

export function main(argv) {
  const o = parseArgs(argv);
  const all = o.fromFile ? JSON.parse(readFileSync(o.fromFile, 'utf8')) : loadLive(o.workflow, o.last);
  if (!Array.isArray(all)) throw new Error('runs input is not an array');
  const picked = newestCodeRuns(all, o.last);
  const n = picked.length;
  const m = n ? median(picked) : Number.NaN;
  if (o.json) process.stdout.write(`${JSON.stringify({ median_min: Number.isFinite(m) ? m : null, n })}\n`);
  if (n < o.last) {
    process.stderr.write(`ci-timing: found ${n} completed code runs of ${o.workflow}; need ${o.last}\n`);
    return 1;
  }
  if (!o.json) process.stdout.write(`ci-timing: median wall time of the last ${n} code runs of ${o.workflow}: ${m} min\n`);
  if (m > LIMIT_MIN) {
    process.stderr.write(`ci-timing: median ${m} min exceeds ${LIMIT_MIN} min\n`);
    return 1;
  }
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`ci-timing: ${e?.message ?? e}\n`);
    process.exitCode = 1;
  }
}
