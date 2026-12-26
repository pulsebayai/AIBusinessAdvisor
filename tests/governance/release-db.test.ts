/**
 * 01c AC-28: `.github/workflows/release-db.yml`, the production database release (Raja, 2026-12-26: from GitHub, not
 * from a Mac). The password lives in the GitHub Environment `prod-db` only; every job in it waits for Raja's approval.
 */
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

import { parse } from 'yaml';

const WF = path.resolve(__dirname, '..', '..', '.github', 'workflows');
type Step = { name?: string; id?: string; uses?: string; run?: string; if?: unknown; with?: Record<string, unknown>; env?: Record<string, unknown> };
type Job = { needs?: string | string[]; if?: unknown; environment?: unknown; permissions?: unknown; outputs?: Record<string, unknown>; env?: unknown; steps?: Step[]; 'timeout-minutes'?: number };
type Workflow = { on: Record<string, { inputs?: Record<string, Record<string, unknown>> }>; permissions?: unknown; concurrency?: Record<string, unknown>; env?: unknown; jobs: Record<string, Job> };
const text = () => readFileSync(path.join(WF, 'release-db.yml'), 'utf8');
const wf = () => parse(text()) as Workflow;
const steps = (j: string) => wf().jobs[j].steps ?? [];
const allSteps = () => Object.keys(wf().jobs).flatMap(steps);
const stepOf = (job: string) => steps(job).find((s) => new RegExp(`release-db\\.mjs --step ${job}$`).test(s.run ?? ''));

test('started by hand only, with the full commit id as its one input', () => {
  expect(Object.keys(wf().on)).toEqual(['workflow_dispatch']);
  expect(Object.keys(wf().on.workflow_dispatch.inputs ?? {})).toEqual(['commit']);
  expect(wf().on.workflow_dispatch.inputs?.commit).toMatchObject({ type: 'string', required: true });
});

test('jobs check → plan → apply; plan and apply wait for approval in prod-db, check has no environment', () => {
  const j = wf().jobs;
  expect(Object.keys(j)).toEqual(['check', 'plan', 'apply']);
  expect(j.check.environment).toBeUndefined();
  expect([j.plan.needs, j.plan.environment]).toEqual(['check', 'prod-db']);
  expect([j.apply.needs, j.apply.environment]).toEqual(['plan', 'prod-db']);
  expect(j.plan.if).toBeUndefined();
  expect(j.apply.if).toBe("needs.plan.outputs.count != '0'");
});

test('apply gets the digest of the approved plan', () => {
  expect(wf().jobs.plan.outputs).toEqual({ count: '${{ steps.plan.outputs.count }}', digest: '${{ steps.plan.outputs.digest }}' });
  expect(stepOf('plan')?.id).toBe('plan');
  expect(stepOf('apply')?.env?.PLAN_DIGEST).toBe('${{ needs.plan.outputs.digest }}');
});

test('secrets: only the URL and the ref, only in the step that runs the script, never in the check job', () => {
  expect([...new Set(text().match(/secrets\.\w+/g))].sort()).toEqual(['secrets.SUPABASE_DB_URL', 'secrets.SUPABASE_REF']);
  const holders = Object.keys(wf().jobs).flatMap((j) => steps(j).filter((s) => /secrets\./.test(JSON.stringify(s))).map((s) => `${j}:${s.run}`));
  expect(holders).toEqual(['plan:node scripts/release/release-db.mjs --step plan', 'apply:node scripts/release/release-db.mjs --step apply']);
  // a ref read from vars would be printed in the public log
  expect(text()).not.toMatch(/vars\.SUPABASE/);
});

test('the script comes from main; the named commit supplies files only', () => {
  for (const j of ['plan', 'apply']) {
    const outs = steps(j).filter((s) => /^actions\/checkout@/.test(s.uses ?? ''));
    expect(outs.map((s) => s.with?.ref)).toEqual([undefined, '${{ inputs.commit }}']);
    expect(outs[1].with).toMatchObject({ path: 'release', 'persist-credentials': false });
    expect(stepOf(j)?.env).toMatchObject({ RELEASE_COMMIT: '${{ inputs.commit }}', RELEASE_DIR: 'release' });
    expect(steps(j).some((s) => /npm (ci|install)|npx /.test(s.run ?? ''))).toBe(false);
  }
});

test('every action is pinned to a full commit id, because these jobs can write to production', () => {
  const uses = allSteps().flatMap((s) => (s.uses ? [s.uses] : []));
  expect(uses.length).toBeGreaterThan(0);
  expect(uses.filter((u) => !/@[0-9a-f]{40}$/.test(u))).toEqual([]);
});

test('same Supabase CLI version as the dev deploy', () => {
  const cli = steps('apply').find((s) => /^supabase\/setup-cli@/.test(s.uses ?? ''))?.with?.version;
  expect(cli).toBe('3.7.0');
  expect(readFileSync(path.join(WF, 'deploy-dev.yml'), 'utf8')).toContain(`version: ${cli}`);
});

test('least privilege, no overlap with the production check, no inputs in a shell line', () => {
  const w = wf();
  expect(w.permissions).toEqual({ contents: 'read' });
  expect(w.jobs.check.permissions).toEqual({ contents: 'read', actions: 'read' });
  expect(w.jobs.plan.permissions).toBeUndefined();
  expect(w.jobs.apply.permissions).toBeUndefined();
  expect(w.concurrency).toEqual({ group: 'hosted-prod', 'cancel-in-progress': false });
  expect(Object.values(w.jobs).every((j) => Number(j['timeout-minutes']) <= 20)).toBe(true);
  expect(allSteps().filter((s) => /\$\{\{/.test(s.run ?? ''))).toEqual([]);
});

test('no checkout leaves its token behind', () => {
  const outs = allSteps().filter((s) => /^actions\/checkout@/.test(s.uses ?? ''));
  expect(outs.map((s) => s.with?.['persist-credentials'])).toEqual(outs.map(() => false));
});

test('a cancelled or timed-out apply warns that changes may have been applied', () => {
  const last = steps('apply').at(-1);
  expect(last?.if).toBe('cancelled()');
  expect(last?.run).toMatch(/some migrations may have been applied/i);
});

test('no other workflow uses prod-db or this script', () => {
  const others = readdirSync(WF).filter((f) => /\.ya?ml$/.test(f) && f !== 'release-db.yml');
  expect(others.filter((f) => /prod-db|release-db\.mjs/.test(readFileSync(path.join(WF, f), 'utf8')))).toEqual([]);
});
