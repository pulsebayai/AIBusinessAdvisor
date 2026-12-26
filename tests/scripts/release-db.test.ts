/**
 * 01c AC-24 to AC-27: `scripts/release/release-db.mjs --step check|plan|apply`, the three steps of release-db.yml.
 * `run({ argv, env, io, exec })` resolves to the exit code; every psql and supabase call goes through `exec`. The fake
 * machine is tests/scripts/helpers/run-with-exec.mjs; its child output holds the URL and the password, so every case
 * also proves that neither they nor the project ref reach the log, the run summary or the job outputs.
 * Synthetic refs; the password (with an `@`) is built at run time.
 */
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import { runWithExec, type Recorded } from './helpers/exec-harness';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'release', 'release-db.mjs');
const DEV = (JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as { dev: string[] }).dev[0];
const REF = 'a'.repeat(20);
const OTHER = 'b'.repeat(20);
const COMMIT = 'c'.repeat(40);
const PW = ['pw', 'PLANTED', String(process.pid)].join('-') + '@x';
const POOLER = 'aws-0-ap-south-1.pooler.supabase.com';
const urlFor = (ref: string, port = 5432) => `postgresql://postgres.${ref}:${encodeURIComponent(PW)}@${POOLER}:${port}/postgres`;
const FILES = ['20990101000000_one.sql', '20990102000000_two.sql', '20990103000000_three.sql'];
const V = FILES.map((f) => f.split('_')[0]);
const listed = (files: string[]) => `Would push these migrations:\n${files.map((f) => ` • ${f}\n`).join('')}`;

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(path.join(tmpdir(), 'aiba-release-db-'));
  mkdirSync(path.join(dir, 'rel', 'supabase', 'migrations'), { recursive: true });
  for (const f of FILES) writeFileSync(path.join(dir, 'rel', 'supabase', 'migrations', f), `-- ${f}\n`);
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

type Opts = { step?: string; env?: Record<string, string>; url?: string; world?: Record<string, unknown> };
type Out = Recorded & { summary: string; outputs: Record<string, string>; masks: string[]; text: string };

function release(o: Opts = {}): Out {
  const out = path.join(dir, 'output');
  const sum = path.join(dir, 'summary');
  for (const f of [out, sum]) rmSync(f, { force: true });
  const url = o.url ?? urlFor(REF);
  const rec = runWithExec(script, {
    fn: 'run',
    argv: ['--step', o.step ?? 'plan'],
    env: {
      GITHUB_ACTIONS: 'true',
      GITHUB_REF: 'refs/heads/main',
      GITHUB_OUTPUT: out,
      GITHUB_STEP_SUMMARY: sum,
      SUPABASE_DB_URL: url,
      SUPABASE_REF: REF,
      RELEASE_COMMIT: COMMIT,
      RELEASE_DIR: path.join(dir, 'rel'),
      ...(o.env ?? {}),
    },
    isTTY: false,
    world: { marker: 'f', kind: 'fresh', historyTable: false, applied: [], versions: V, dryRunOut: listed(FILES), url, password: PW, ...(o.world ?? {}) },
  });
  const all = rec.prints.flatMap((p) => p.split('\n'));
  const outputs = Object.fromEntries((existsSync(out) ? readFileSync(out, 'utf8') : '').split('\n').filter(Boolean).map((l) => l.split(/=(.*)/s).slice(0, 2)));
  return {
    ...rec,
    summary: existsSync(sum) ? readFileSync(sum, 'utf8') : '',
    outputs,
    masks: all.filter((l) => l.startsWith('::add-mask::')).map((l) => l.slice('::add-mask::'.length)),
    text: all.filter((l) => !l.startsWith('::add-mask::')).join('\n') + rec.stray,
  };
}

const pushes = (r: Recorded) => r.calls.filter((c) => c.args.includes('push'));
const realPushes = (r: Recorded) => pushes(r).filter((c) => !c.args.includes('--dry-run'));

function expectNoSecrets(r: Out) {
  for (const where of [r.text, r.summary, JSON.stringify(r.outputs)]) {
    for (const v of [PW, encodeURIComponent(PW), 'PLANTED', '://postgres', REF, OTHER]) expect(where).not.toContain(v);
  }
}
function expectRefused(r: Out, why?: RegExp) {
  expect(r.result).toBe(1);
  expect(realPushes(r)).toEqual([]);
  expect(r.text).toMatch(/nothing was applied/i);
  if (why) expect(r.text).toMatch(why);
  expect(r.outputs).toEqual({});
  expectNoSecrets(r);
}

describe.each(['plan', 'apply'])('AC-24: step %s refuses the wrong place or project', (step) => {
  const go = (o: Opts) => release({ step, ...o, env: { PLAN_DIGEST: 'd'.repeat(64), ...(o.env ?? {}) } });

  test('outside GitHub Actions, or not on main: no database call', () => {
    for (const env of <Record<string, string>[]>[{ GITHUB_ACTIONS: '' }, { GITHUB_REF: 'refs/heads/feat/x' }]) {
      const r = go({ env });
      expectRefused(r);
      expect(r.calls).toEqual([]);
    }
  });

  test.each([
    ['no URL', { SUPABASE_DB_URL: '' }, /SUPABASE_DB_URL/],
    ['no ref', { SUPABASE_REF: '' }, /SUPABASE_REF/],
    ['short commit id', { RELEASE_COMMIT: 'abc1234' }, /commit/],
    ['a ref that is not the URL’s', { SUPABASE_REF: OTHER }, /SUPABASE_REF/],
    ['not a Supabase URL', { SUPABASE_DB_URL: 'postgresql://postgres:x@localhost:5432/postgres' }, /Supabase/],
    ['the dev project', { SUPABASE_DB_URL: urlFor(DEV), SUPABASE_REF: DEV }, /dev/],
    ['the transaction pooler', { SUPABASE_DB_URL: urlFor(REF, 6543) }, /session pooler/i],
    ['the direct address', { SUPABASE_DB_URL: `postgresql://postgres:${encodeURIComponent(PW)}@db.${REF}.supabase.co:5432/postgres` }, /session pooler/i],
  ])('%s: no database call', (_n, env, why) => {
    const r = go({ env });
    expectRefused(r, why);
    expect(r.calls).toEqual([]);
  });

  test.each([
    ['staging marker', { marker: 't' }, /staging/],
    ['unreadable marker', { marker: 'error' }, /marker/],
    ['another product’s project', { kind: 'other' }, /neither new and empty nor/],
    ['unreadable project', { kind: 'error' }, /could not read/],
    ['failed dry run', { dryRunStatus: 1 }, /dry run/],
    ['a dry run that lists other files', { dryRunOut: listed(FILES.slice(0, 2)) }, /dry run/],
    ['production ahead of this commit', { kind: 'advisor', historyTable: true, applied: [...V, '20990104000000'] }, /not in this commit/],
  ])('%s', (_n, world, why) => {
    expectRefused(go({ world }), why);
  });

  test('a commit without migration files', () => {
    rmSync(path.join(dir, 'rel', 'supabase', 'migrations'), { recursive: true });
    expectRefused(go({}));
  });

  test('a command that throws is a refusal without its message', () => {
    expectRefused(go({ world: { throwOn: 'psql' } }));
  });
});

describe('AC-25: the plan step shows what would change and applies nothing', () => {
  test('new project: every file, in order, in the summary; count and digest as outputs', () => {
    const r = release();
    expect(r.result).toBe(0);
    expect(realPushes(r)).toEqual([]);
    const at = FILES.map((f) => r.summary.indexOf(f));
    expect(at.every((i) => i >= 0)).toBe(true);
    expect([...at].sort((a, b) => a - b)).toEqual(at);
    expect(r.summary).toMatch(/3 database changes/);
    expect(r.summary).toMatch(/new, empty project/);
    expect(r.summary).toContain(COMMIT);
    expect(r.outputs.count).toBe('3');
    expect(r.outputs.digest).toMatch(/^[0-9a-f]{64}$/);
    expectNoSecrets(r);
  });

  test('later release: only the files production does not have', () => {
    const r = release({ world: { kind: 'advisor', historyTable: true, applied: V.slice(0, 2), dryRunOut: listed(FILES.slice(2)) } });
    expect(r.result).toBe(0);
    expect(r.outputs.count).toBe('1');
    expect(r.summary).toContain(FILES[2]);
    expect(r.summary).not.toContain(FILES[0]);
    expect(r.summary).toMatch(/existing advisor database/);
  });

  test('nothing to do: count 0', () => {
    const r = release({ world: { kind: 'advisor', historyTable: true, applied: V, dryRunOut: 'Remote database is up to date.\n' } });
    expect(r.result).toBe(0);
    expect(r.outputs.count).toBe('0');
    expect(r.summary).toMatch(/nothing to apply/i);
  });

  test('the password is masked before any command runs, decoded and as typed', () => {
    const r = release();
    expect(r.masks).toEqual(expect.arrayContaining([PW, encodeURIComponent(PW)]));
    expect(r.prints[0]).toMatch(/^::add-mask::/);
  });

  test('the dry run reads the named commit’s files and never the vault', () => {
    const [dry] = pushes(release());
    expect(dry.args).toEqual(expect.arrayContaining(['--skip-vault', '--dry-run', '--workdir', path.join(dir, 'rel')]));
  });
});

describe('AC-26: the apply step applies exactly what was approved', () => {
  const digest = () => release().outputs.digest;

  test('same digest: pushes once, checks the history, says so', () => {
    const r = release({ step: 'apply', env: { PLAN_DIGEST: digest() } });
    expect(r.result).toBe(0);
    expect(realPushes(r)).toHaveLength(1);
    expect(realPushes(r)[0].args).toEqual(expect.arrayContaining(['--skip-vault', '--yes', '--workdir', path.join(dir, 'rel')]));
    expect(r.summary).toMatch(/Every migration file is in the production history/);
    expectNoSecrets(r);
  });

  test.each([['missing', ''], ['malformed', 'x'], ['another plan’s', 'd'.repeat(64)]])('%s digest: refused', (_n, d) => {
    expectRefused(release({ step: 'apply', env: { PLAN_DIGEST: d } }), /approved/);
  });

  test('a changed file, another commit or a production that moved on: refused', () => {
    const d = digest();
    expectRefused(release({ step: 'apply', env: { PLAN_DIGEST: d, RELEASE_COMMIT: 'e'.repeat(40) } }), /approved/);
    expectRefused(
      release({ step: 'apply', env: { PLAN_DIGEST: d }, world: { kind: 'advisor', historyTable: true, applied: V.slice(0, 1), dryRunOut: listed(FILES.slice(1)) } }),
      /approved/,
    );
    writeFileSync(path.join(dir, 'rel', 'supabase', 'migrations', FILES[1]), '-- changed\n');
    expectRefused(release({ step: 'apply', env: { PLAN_DIGEST: d } }), /approved/);
  });

  test('the same files and history on another project: refused', () => {
    const d = digest();
    expectRefused(release({ step: 'apply', url: urlFor(OTHER), env: { PLAN_DIGEST: d, SUPABASE_REF: OTHER } }), /approved/);
  });

  test('a failed push never says that nothing was applied', () => {
    const r = release({ step: 'apply', env: { PLAN_DIGEST: digest() }, world: { pushStatus: 1 } });
    expect(r.result).toBe(1);
    expect(r.text + r.summary).not.toMatch(/nothing was applied/i);
    expect(r.text).toMatch(/some migrations may have been applied/i);
    expectNoSecrets(r);
  });

  test('a file missing from the history after the push: red, naming the version', () => {
    const r = release({ step: 'apply', env: { PLAN_DIGEST: digest() }, world: { missing: V[1] } });
    expect(r.result).toBe(1);
    expect(r.text).toContain(V[1]);
    expect(r.text).not.toMatch(/nothing was applied/i);
  });
});

describe('AC-27: the check step needs a commit on main with a green full test run', () => {
  const FULL = { 'db (pgTAP on the target)': 'success', 'e2e (hosted, the target)': 'success', 'smoke (read-only, no secrets)': 'success' };
  const REVIEWED = { protection_rules: [{ type: 'required_reviewers', reviewers: [{ type: 'User' }] }, { type: 'branch_policy' }], deployment_branch_policy: { protected_branches: false, custom_branch_policies: true } };
  const check = (world: Record<string, unknown> = {}, env: Record<string, string> = {}) =>
    release({ step: 'check', env: { SUPABASE_DB_URL: '', SUPABASE_REF: '', GITHUB_REPOSITORY: 'o/r', ...env }, world: { runs: [{ id: 7, jobs: FULL }], environment: REVIEWED, branches: [{ name: 'main', type: 'branch' }], ...world } });

  test('passes, names the run, touches no database', () => {
    const r = check();
    expect(r.result).toBe(0);
    expect(r.summary).toContain('/actions/runs/7');
    expect(r.calls.filter((c) => c.cmd === 'psql' || c.cmd === 'supabase')).toEqual([]);
    const asked = r.calls.find((c) => c.cmd === 'gh' && /\/runs\?/.test(c.args[1]))?.args.join(' ') ?? '';
    expect(asked).toContain(`head_sha=${COMMIT}`);
    expect(asked).toContain('regression.yml');
    expect(asked).toContain('status=success');
  });

  test.each([
    ['no run on this commit', { runs: [] }],
    ['only a smoke run', { runs: [{ id: 7, jobs: { ...FULL, 'db (pgTAP on the target)': 'skipped', 'e2e (hosted, the target)': 'skipped' } }] }],
    ['GitHub does not answer', { runs: 'error' }],
    ['the commit is not on main', { onMain: false }],
  ])('%s: refused', (_n, world) => expectRefused(check(world)));

  // GitHub creates a missing environment, without any protection, the first time a job names it.
  test.each([
    ['does not exist', undefined],
    ['has no required reviewer', { ...REVIEWED, protection_rules: [{ type: 'branch_policy' }] }],
    ['has an empty reviewer list', { ...REVIEWED, protection_rules: [{ type: 'required_reviewers', reviewers: [] }] }],
    ['allows every branch', { ...REVIEWED, deployment_branch_policy: null }],
    ['allows every protected branch', { ...REVIEWED, deployment_branch_policy: { protected_branches: true, custom_branch_policies: false } }],
  ])('the environment prod-db %s: refused', (_n, environment) => expectRefused(check({ environment }), /prod-db/));

  test.each([
    ['a pattern', [{ name: '*', type: 'branch' }]],
    ['main and another branch', [{ name: 'main', type: 'branch' }, { name: 'feat/*', type: 'branch' }]],
    ['a tag named main', [{ name: 'main', type: 'tag' }]],
    ['no branch', []],
    ['an unreadable answer', undefined],
  ])('prod-db limited to %s: refused', (_n, branches) => expectRefused(check({ branches }), /prod-db/));

  test('the summary says that a dev run also counts, so the reader checks which one it was', () => {
    expect(check().summary).toMatch(/dev or staging/);
  });

  test('not on main, or a short id: refused before any command', () => {
    for (const env of <Record<string, string>[]>[{ GITHUB_REF: 'refs/heads/x' }, { RELEASE_COMMIT: 'abc1234' }, { RELEASE_COMMIT: `${COMMIT} --x` }]) {
      const r = check({}, env);
      expectRefused(r);
      expect(r.calls).toEqual([]);
    }
  });

  test('the two job names are the ones regression.yml uses', () => {
    const yml = readFileSync(path.join(repoRoot, '.github', 'workflows', 'regression.yml'), 'utf8');
    const src = readFileSync(script, 'utf8');
    for (const name of Object.keys(FULL).slice(0, 2)) {
      expect(yml).toContain(`name: ${name}`);
      expect(src).toContain(name);
    }
  });
});

test('an unknown step is refused without a database call', () => {
  const r = release({ step: 'both' });
  expectRefused(r);
  expect(r.calls).toEqual([]);
});
