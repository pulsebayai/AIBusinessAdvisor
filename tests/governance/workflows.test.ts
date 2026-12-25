/**
 * 01b step 7 (AC-5, AC-8, AC-10, AC-11 static parts; AC-3/AC-4/AC-14 wiring): the hosted workflows
 * `.github/workflows/deploy-dev.yml` and `.github/workflows/regression.yml`, plus
 * `scripts/hosted/check-drift.sh`. Parsed with `yaml` (YAML 1.2: `on` stays a string key).
 *
 * Which jobs run in which mode is decided by evaluating each job's `if:` with a small GitHub
 * expression evaluator (below) for every trigger scenario, and propagating `needs` (a job whose
 * needed job did not run is skipped unless its `if` uses `always()`). Nothing here runs a workflow.
 *
 * Maestro moved to 01c (Raja, 2026-12-20): 01b's regression.yml has no `maestro` job, no
 * `.maestro/` reference, no Android/Java/Gradle/emulator steps and no `maestro-reports` artifact.
 * 01c changes these assertions when it adds the job.
 */
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import { parse } from 'yaml';

const repoRoot = path.resolve(__dirname, '..', '..');
const WF = path.join(repoRoot, '.github', 'workflows');

type Step = { name?: string; id?: string; uses?: string; run?: string; if?: unknown; with?: Record<string, unknown>; env?: Record<string, unknown>; shell?: string };
type Job = {
  name?: string;
  needs?: string | string[];
  if?: unknown;
  'runs-on'?: unknown;
  'timeout-minutes'?: unknown;
  permissions?: Record<string, string> | string;
  environment?: unknown;
  env?: Record<string, unknown>;
  outputs?: Record<string, unknown>;
  steps?: Step[];
  strategy?: unknown;
};
type Workflow = {
  name?: string;
  on?: Record<string, unknown>;
  permissions?: Record<string, string> | string;
  concurrency?: { group?: unknown; 'cancel-in-progress'?: unknown };
  env?: Record<string, unknown>;
  jobs?: Record<string, Job>;
};

function readText(file: string): string {
  expect(existsSync(file)).toBe(true);
  return readFileSync(file, 'utf8');
}

function load(file: string): Workflow {
  return parse(readText(path.join(WF, file))) as Workflow;
}

const needsOf = (j: Job): string[] => (j.needs === undefined ? [] : Array.isArray(j.needs) ? j.needs : [j.needs]);
const stepsOf = (j: Job | undefined): Step[] => j?.steps ?? [];
const runText = (j: Job | undefined): string => stepsOf(j).map((s) => s.run ?? '').join('\n');
const usesOf = (j: Job | undefined): string[] => stepsOf(j).map((s) => s.uses ?? '').filter((u) => u !== '');

function filesUnder(dir: string): string[] {
  if (!existsSync(dir)) return [];
  return readdirSync(dir).flatMap((f) => {
    const p = path.join(dir, f);
    return statSync(p).isDirectory() ? filesUnder(p) : [p];
  });
}

// ------------------------------------------------------------------ GitHub expression evaluator
// Supports literals, context paths (`a.b-c.d`), `== != < <= > >= && || !`, parentheses, and the
// functions always/success/failure/cancelled/contains/startsWith/endsWith/format/toJSON/fromJSON.
// Unknown functions throw (the test then names them), so an unsupported construct is never guessed.
type Val = string | number | boolean | null | Record<string, unknown> | unknown[];
type Ctx = Record<string, unknown>;

function tokenize(src: string): string[] {
  const re = /\s*(?:(==|!=|<=|>=|&&|\|\||[!<>(),\[\]])|('(?:[^']|'')*')|(-?\d+(?:\.\d+)?)|([A-Za-z_][A-Za-z0-9_\-]*(?:\.[A-Za-z_*][A-Za-z0-9_\-]*)*))/y;
  const out: string[] = [];
  let i = 0;
  while (i < src.length) {
    if (/^\s+$/.test(src.slice(i))) break;
    re.lastIndex = i;
    const m = re.exec(src);
    if (!m) throw new Error(`cannot tokenize expression near: ${src.slice(i, i + 20)}`);
    out.push(m[1] ?? m[2] ?? m[3] ?? m[4]);
    i = re.lastIndex;
  }
  return out;
}

const truthy = (v: Val): boolean => !(v === null || v === false || v === 0 || v === '' || (typeof v === 'number' && Number.isNaN(v)));
const toNum = (v: Val): number => (v === null ? 0 : typeof v === 'boolean' ? (v ? 1 : 0) : typeof v === 'number' ? v : typeof v === 'string' ? (v.trim() === '' ? 0 : Number(v)) : NaN);
function looseEq(a: Val, b: Val): boolean {
  if (typeof a === 'string' && typeof b === 'string') return a.toLowerCase() === b.toLowerCase();
  if (typeof a === typeof b && typeof a !== 'object') return a === b;
  if (a === null && b === null) return true;
  if (typeof a === 'object' || typeof b === 'object') return a === b;
  return toNum(a) === toNum(b);
}

type JobResult = 'success' | 'failure' | 'skipped';
type EvalStatus = { always: boolean; deps?: JobResult[] };

function evaluate(expr: string, ctx: Ctx, status: EvalStatus): Val {
  const t = tokenize(expr);
  let p = 0;
  const peek = () => t[p];
  const eat = (x?: string) => {
    const v = t[p++];
    if (x !== undefined && v !== x) throw new Error(`expected ${x}, got ${v} in: ${expr}`);
    return v;
  };
  const lookup = (pathStr: string): Val => {
    let cur: unknown = ctx;
    for (const part of pathStr.split('.')) {
      if (cur === null || cur === undefined || typeof cur !== 'object') return null;
      cur = (cur as Record<string, unknown>)[part];
    }
    return (cur === undefined ? null : cur) as Val;
  };
  // Status functions (A8 helper extension): any of them replaces the implicit success() check.
  // success()/failure() read the results of the job's needs (`status.deps`; none → all succeeded);
  // nothing is ever cancelled in these scenarios.
  const deps = status.deps ?? [];
  const call = (name: string, args: Val[]): Val => {
    switch (name.toLowerCase()) {
      case 'always':
        status.always = true;
        return true;
      case 'success':
        status.always = true;
        return deps.every((r) => r === 'success');
      case 'failure':
        status.always = true;
        return deps.some((r) => r === 'failure');
      case 'cancelled':
        status.always = true;
        return false;
      case 'contains':
        if (Array.isArray(args[0])) return args[0].some((x) => looseEq(x as Val, args[1]));
        return String(args[0] ?? '').toLowerCase().includes(String(args[1] ?? '').toLowerCase());
      case 'startswith':
        return String(args[0] ?? '').toLowerCase().startsWith(String(args[1] ?? '').toLowerCase());
      case 'endswith':
        return String(args[0] ?? '').toLowerCase().endsWith(String(args[1] ?? '').toLowerCase());
      case 'format':
        return String(args[0]).replace(/\{(\d+)\}/g, (_m, i: string) => String(args[Number(i) + 1] ?? ''));
      case 'tojson':
        return JSON.stringify(args[0]);
      case 'fromjson':
        return JSON.parse(String(args[0])) as Val;
      default:
        throw new Error(`unsupported function ${name}() in: ${expr}`);
    }
  };
  const primary = (): Val => {
    const tok = eat();
    if (tok === undefined) throw new Error(`unexpected end of: ${expr}`);
    if (tok === '(') {
      const v = or();
      eat(')');
      return v;
    }
    if (tok === '!') return !truthy(primary());
    if (tok.startsWith("'")) return tok.slice(1, -1).replace(/''/g, "'");
    if (/^-?\d/.test(tok)) return Number(tok);
    if (tok === 'true') return true;
    if (tok === 'false') return false;
    if (tok === 'null') return null;
    if (peek() === '(') {
      eat('(');
      const args: Val[] = [];
      while (peek() !== ')') {
        args.push(or());
        if (peek() === ',') eat(',');
      }
      eat(')');
      return call(tok, args);
    }
    let v = lookup(tok);
    while (peek() === '[') {
      eat('[');
      const k = or();
      eat(']');
      v = v && typeof v === 'object' ? ((v as Record<string, unknown>)[String(k)] as Val) ?? null : null;
    }
    return v;
  };
  const cmp = (): Val => {
    let l = primary();
    while (['==', '!=', '<', '<=', '>', '>='].includes(peek() ?? '')) {
      const op = eat();
      const r = primary();
      if (op === '==') l = looseEq(l, r);
      else if (op === '!=') l = !looseEq(l, r);
      else {
        const a = toNum(l);
        const b = toNum(r);
        l = op === '<' ? a < b : op === '<=' ? a <= b : op === '>' ? a > b : a >= b;
      }
    }
    return l;
  };
  const and = (): Val => {
    let l = cmp();
    while (peek() === '&&') {
      eat();
      const r = cmp();
      l = truthy(l) ? r : l;
    }
    return l;
  };
  const or = (): Val => {
    let l = and();
    while (peek() === '||') {
      eat();
      const r = and();
      l = truthy(l) ? l : r;
    }
    return l;
  };
  const v = or();
  if (p !== t.length) throw new Error(`trailing tokens in: ${expr}`);
  return v;
}

const stripWrapper = (s: string) => {
  const m = /^\s*\$\{\{([\s\S]*)\}\}\s*$/.exec(s);
  return m ? m[1] : s;
};

/** Expands every `${{ … }}` in a string (or evaluates a bare `if:`-style expression). */
function expand(value: unknown, ctx: Ctx): string {
  const s = String(value ?? '');
  return s.replace(/\$\{\{([\s\S]*?)\}\}/g, (_m, e: string) => {
    const v = evaluate(e, ctx, { always: false });
    return v === null ? '' : typeof v === 'object' ? JSON.stringify(v) : String(v);
  });
}

/** A step's `run` with `${{ }}` expanded and `$VAR`/`${VAR}` replaced from step/job/workflow env. */
function resolvedRun(step: Step, job: Job, wf: Workflow, ctx: Ctx): string {
  const env: Record<string, string> = {};
  for (const scope of [wf.env, job.env, step.env]) {
    for (const [k, v] of Object.entries(scope ?? {})) env[k] = expand(v, ctx);
  }
  return expand(step.run ?? '', ctx).replace(/\$\{?([A-Z_][A-Z0-9_]*)\}?/g, (m, k: string) => (k in env ? env[k] : m));
}

/** True when an upload-artifact `path:` (multi-line, `!` excludes) covers `target`. */
function covers(pathField: string, target: string): boolean {
  return pathField
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l !== '' && !l.startsWith('!'))
    .some((l) => {
      const base = l.replace(/\/+$/, '');
      return target === base || target.startsWith(`${base}/`);
    });
}

type Scenario = {
  label: string;
  event: 'schedule' | 'workflow_dispatch' | 'push';
  inputs: Record<string, unknown>;
  resolved: { target: string; mode: string };
  extra?: Ctx;
};

/**
 * Jobs that run in a scenario. Every job that runs succeeds, except those in `failed` (A8 helper
 * extension), which run and end in `failure` with no outputs. A job whose `if:` has no status
 * function runs only when all its needs succeeded (GitHub's implicit success()).
 */
function runningJobs(
  wf: Workflow,
  sc: Scenario,
  outputsFor: (job: string) => Record<string, unknown>,
  failed: ReadonlySet<string> = new Set(),
): string[] {
  const jobs = wf.jobs ?? {};
  const results = new Map<string, JobResult>();
  const visit = (name: string, stack: string[] = []): JobResult => {
    if (results.has(name)) return results.get(name) as JobResult;
    if (stack.includes(name)) throw new Error(`needs cycle at ${name}`);
    const job = jobs[name];
    if (!job) throw new Error(`unknown job ${name}`);
    const deps = needsOf(job);
    const depResults = deps.map((d) => visit(d, [...stack, name]));
    const needsCtx: Record<string, unknown> = {};
    deps.forEach((d, i) => {
      needsCtx[d] = { result: depResults[i], outputs: depResults[i] === 'success' ? outputsFor(d) : {} };
    });
    const ctx: Ctx = {
      github: { event_name: sc.event, ref: 'refs/heads/main', ref_name: 'main', event: { inputs: sc.inputs } },
      inputs: sc.inputs,
      needs: needsCtx,
      vars: {},
      env: {},
      ...(sc.extra ?? {}),
    };
    const status: EvalStatus = { always: false, deps: depResults };
    const cond = job.if === undefined ? true : truthy(evaluate(stripWrapper(String(job.if)), ctx, status));
    const runs = cond && (status.always || depResults.every((r) => r === 'success'));
    const result: JobResult = !runs ? 'skipped' : failed.has(name) ? 'failure' : 'success';
    results.set(name, result);
    return result;
  };
  return Object.keys(jobs).filter((j) => visit(j) !== 'skipped').sort();
}

// ------------------------------------------------------------------ fixed expectations
const REGRESSION_JOBS = ['preflight', 'canary', 'static', 'prepare', 'hosted-checks', 'db', 'e2e', 'smoke', 'summary', 'notify'];
const SMOKE_JOBS = ['notify', 'preflight', 'smoke', 'summary'];
const FULL_JOBS = [...SMOKE_JOBS, 'static', 'prepare', 'hosted-checks', 'db', 'e2e'].sort();
const ARTIFACTS = ['static-junit', 'db-junit', 'e2e-reports', 'hosted-reports', 'smoke-reports', 'regression-summary'];
const DEPLOY_JOBS = ['changes', 'preflight', 'migrate', 'drift', 'app', 'web']; // web: 01b A19

const dispatch = (target: string, mode: string, canary: boolean): Scenario => ({
  label: `dispatch ${target}+${mode}${canary ? '+canary' : ''}`,
  event: 'workflow_dispatch',
  inputs: { target, mode, canary },
  resolved: { target, mode },
});
const schedule: Scenario = { label: 'schedule', event: 'schedule', inputs: {}, resolved: { target: 'dev', mode: 'full' } };
const regressionOutputs = (sc: Scenario) => (job: string) =>
  job === 'preflight' ? { target: sc.resolved.target, mode: sc.resolved.mode, ref: 'r'.repeat(20) } : {};

function ctxFor(sc: Scenario): Ctx {
  return {
    github: { event_name: sc.event, ref: 'refs/heads/main', event: { inputs: sc.inputs } },
    inputs: sc.inputs,
    vars: {},
    needs: { preflight: { result: 'success', outputs: { target: sc.resolved.target, mode: sc.resolved.mode } } },
  };
}

// ================================================================== AC-5: banned commands
describe('AC-5: no hosted-config pushes, seeding, link or non-local reset in workflows/scripts', () => {
  const files = [...filesUnder(WF), ...filesUnder(path.join(repoRoot, 'scripts'))];
  const rel = (f: string) => path.relative(repoRoot, f).split(path.sep).join('/');

  test('the scanned set includes both new workflows and check-drift.sh', () => {
    const names = files.map(rel);
    expect(names).toEqual(
      expect.arrayContaining(['.github/workflows/deploy-dev.yml', '.github/workflows/regression.yml', 'scripts/hosted/check-drift.sh']),
    );
  });

  test.each([
    ['config push', /config\s+push/],
    ['--include-seed', /--include-seed/],
    ['--include-all', /--include-all/],
    ['supabase link', /supabase\s+link/],
  ])('no file contains "%s"', (_label, re) => {
    expect(files.filter((f) => re.test(readFileSync(f, 'utf8'))).map(rel)).toEqual([]);
  });

  test('"db reset" appears only with --local on the same line', () => {
    const bad = files.flatMap((f) =>
      readFileSync(f, 'utf8')
        .split('\n')
        .map((line, i) => ({ line, i }))
        .filter(({ line }) => /db\s+reset/.test(line) && !/--local\b/.test(line))
        .map(({ i }) => `${rel(f)}:${i + 1}`),
    );
    expect(bad).toEqual([]);
  });

  test('every "db push" carries --skip-vault (same command line)', () => {
    const pushes: string[] = [];
    const bad: string[] = [];
    for (const f of files) {
      // join shell continuations so a flag on the next line counts
      const text = readFileSync(f, 'utf8').replace(/\\\n\s*/g, ' ');
      text.split('\n').forEach((line, i) => {
        if (!/db\s+push/.test(line)) return;
        pushes.push(`${rel(f)}:${i + 1}`);
        if (!/--skip-vault\b/.test(line)) bad.push(`${rel(f)}:${i + 1}`);
      });
    }
    expect(pushes.length).toBeGreaterThan(0); // deploy-dev migrate pushes
    expect(bad).toEqual([]);
  });

  test('deploy-dev.yml triggers only on push to main and workflow_dispatch without inputs', () => {
    const wf = load('deploy-dev.yml');
    expect(Object.keys(wf.on ?? {}).sort()).toEqual(['push', 'workflow_dispatch']);
    // 01c: a docs-only push starts no run at all. It used to queue one, which cancelled a waiting code deploy
    // (GitHub keeps one pending run per concurrency group) and then deployed nothing, on a green run.
    expect(wf.on?.push).toEqual({ branches: ['main'], paths: ['**', '!sdlc/**', '!**/*.md', '.claude/**', 'CLAUDE.md', 'REVIEW.md'] });
    const wd = wf.on?.workflow_dispatch as { inputs?: unknown } | null | undefined;
    expect(wd?.inputs ?? null).toBeNull();
  });

  test('01c: the push paths are the code filter, then the governance filter, of the changes job', () => {
    const wf = load('deploy-dev.yml');
    const list = (id: string, key: string) => {
      const st = stepsOf(wf.jobs?.changes).find((s) => (s as { id?: string }).id === id);
      const lines = String(st?.with?.filters ?? '').split('\n').map((l) => l.trim()).filter(Boolean);
      expect(lines[0]).toBe(`${key}:`);
      return lines.slice(1).map((l) => l.replace(/^- '(.*)'$/, '$1'));
    };
    // Order matters: the last matching pattern wins, so governance files must come after the exclusions.
    expect((wf.on?.push as { paths?: string[] }).paths).toEqual([...list('filter', 'code'), ...list('governance', 'governance')]);
  });

  test('no workflow uses pull_request_target', () => {
    expect(filesUnder(WF).filter((f) => /pull_request_target/.test(readFileSync(f, 'utf8'))).map(rel)).toEqual([]);
  });
});

// ================================================================== AC-8: regression triggers
describe('AC-8: regression.yml triggers and inputs', () => {
  test('schedule 30 21 * * * (03:00 IST) and workflow_dispatch only', () => {
    const wf = load('regression.yml');
    expect(Object.keys(wf.on ?? {}).sort()).toEqual(['schedule', 'workflow_dispatch']);
    expect(wf.on?.schedule).toEqual([{ cron: '30 21 * * *' }]);
  });

  test('inputs: target choice dev|staging|prod (dev), mode choice full|smoke (full), canary boolean (false)', () => {
    const inputs = ((load('regression.yml').on?.workflow_dispatch ?? {}) as { inputs?: Record<string, Record<string, unknown>> }).inputs ?? {};
    expect(Object.keys(inputs).sort()).toEqual(['canary', 'mode', 'target']);
    expect(inputs.target).toMatchObject({ type: 'choice', options: ['dev', 'staging', 'prod'], default: 'dev' });
    expect(inputs.mode).toMatchObject({ type: 'choice', options: ['full', 'smoke'], default: 'full' });
    expect(inputs.canary).toMatchObject({ type: 'boolean', default: false });
  });

  test('a scheduled run resolves to dev + full + no canary', () => {
    const wf = load('regression.yml');
    expect(runningJobs(wf, schedule, regressionOutputs(schedule))).toEqual(FULL_JOBS);
    expect(expand(wf.concurrency?.group, ctxFor(schedule))).toBe('hosted-dev');
    expect(expand(wf.env?.E2E_TARGET, ctxFor(schedule))).toBe('dev');
    const job = wf.jobs?.preflight ?? {};
    const step = stepsOf(job).find((st) => /preflight\.mjs/.test(st.run ?? ''));
    expect(step).toBeDefined();
    const args = resolvedRun(step ?? {}, job, wf, ctxFor(schedule));
    expect(args).toMatch(/--target[ =]["']?dev\b/);
    expect(args).toMatch(/--mode[ =]["']?full\b/);
  });

  test('every read of inputs.target / inputs.mode supplies the schedule default', () => {
    const text = readText(path.join(WF, 'regression.yml'));
    const reads = [...text.matchAll(/inputs\.(target|mode)\b([^}\n]*)/g)];
    expect(reads.length).toBeGreaterThan(0);
    const bad = reads
      .filter(([, k, rest]) => !new RegExp(`^\\s*\\|\\|\\s*'${k === 'target' ? 'dev' : 'full'}'`).test(rest))
      .map((m) => m[0].trim());
    expect(bad).toEqual([]);
  });
});

// ================================================================== AC-10: job graph
describe('AC-10: regression.yml job graph', () => {
  const wf = () => load('regression.yml');

  test('jobs are exactly preflight, canary, static, prepare, hosted-checks, db, e2e, smoke, summary, notify', () => {
    expect(Object.keys(wf().jobs ?? {}).sort()).toEqual([...REGRESSION_JOBS].sort());
  });

  test('no maestro job, no .maestro/ reference, no Android/Java/Gradle/emulator steps (Maestro → 01c)', () => {
    const w = wf();
    const text = readText(path.join(WF, 'regression.yml'));
    expect(Object.keys(w.jobs ?? {}).filter((j) => /maestro/i.test(j))).toEqual([]);
    expect(text).not.toMatch(/\.maestro\//);
    expect(text).not.toMatch(/maestro-reports/);
    const uses = Object.values(w.jobs ?? {}).flatMap((j) => usesOf(j));
    expect(uses.filter((u) => /android-emulator-runner|setup-java|setup-gradle/.test(u))).toEqual([]);
    expect(text).not.toMatch(/gradlew|expo prebuild|assembleRelease/);
  });

  test.each([
    [dispatch('dev', 'smoke', false), SMOKE_JOBS],
    [dispatch('staging', 'smoke', false), SMOKE_JOBS],
    [dispatch('prod', 'smoke', false), SMOKE_JOBS],
    [dispatch('dev', 'smoke', true), [...SMOKE_JOBS, 'canary'].sort()],
    [dispatch('dev', 'full', false), FULL_JOBS],
    [dispatch('dev', 'full', true), [...FULL_JOBS, 'canary'].sort()],
    [schedule, FULL_JOBS],
  ])('%#: jobs that run', (sc, expected) => {
    expect(runningJobs(wf(), sc, regressionOutputs(sc))).toEqual(expected);
  });

  test('canary job: only when inputs.canary is true; exits 1 with "deliberate canary failure"', () => {
    const job = wf().jobs?.canary;
    expect(String(job?.if ?? '')).toMatch(/inputs\.canary/);
    const run = runText(job);
    expect(run).toMatch(/deliberate canary failure/);
    expect(run).toMatch(/exit 1/);
  });

  test('the smoke job references no secrets', () => {
    expect(JSON.stringify(wf().jobs?.smoke ?? {})).not.toMatch(/secrets\./);
  });

  test('the smoke job builds without a Sentry DSN (smoke never emits Sentry events) and runs test:smoke', () => {
    const job = wf().jobs?.smoke;
    expect(JSON.stringify(job ?? {})).not.toMatch(/SENTRY_DSN/);
    expect(runText(job)).toMatch(/test:smoke/);
    expect(needsOf(job ?? {})).toContain('preflight');
  });

  test('permissions: workflow contents: read; only notify adds issues: write; only summary adds actions: read', () => {
    const w = wf();
    expect(w.permissions).toEqual({ contents: 'read' });
    for (const [name, job] of Object.entries(w.jobs ?? {})) {
      if (job.permissions === undefined) continue;
      expect(typeof job.permissions).toBe('object');
      const perms = job.permissions as Record<string, string>;
      for (const [scope, level] of Object.entries(perms)) {
        const ok =
          (scope === 'contents' && level === 'read') ||
          (scope === 'issues' && level === 'write' && name === 'notify') ||
          (scope === 'actions' && level === 'read' && name === 'summary');
        expect({ job: name, scope, level, ok }).toEqual({ job: name, scope, level, ok: true });
      }
    }
    expect((w.jobs?.notify?.permissions as Record<string, string> | undefined)?.issues).toBe('write');
    expect((w.jobs?.summary?.permissions as Record<string, string> | undefined)?.actions).toBe('read');
  });

  test('every job has timeout-minutes between 1 and 20', () => {
    const bad = Object.entries(wf().jobs ?? {})
      .filter(([, j]) => typeof j['timeout-minutes'] !== 'number' || (j['timeout-minutes'] as number) < 1 || (j['timeout-minutes'] as number) > 20)
      .map(([n, j]) => `${n}: ${String(j['timeout-minutes'])}`);
    expect(bad).toEqual([]);
  });

  test('concurrency hosted-<target>, cancel-in-progress false, for every target', () => {
    const w = wf();
    expect(w.concurrency?.['cancel-in-progress']).toBe(false);
    for (const t of ['dev', 'staging', 'prod']) {
      expect(expand(w.concurrency?.group, ctxFor(dispatch(t, 'smoke', false)))).toBe(`hosted-${t}`);
    }
  });

  // 01c AC-12 (spec "Existing tests changed"): full-mode jobs with secrets declared `dev`; they now declare the
  // run's target (dev and staging full runs; prod never runs full).
  test('preflight and smoke declare environment = the target; full-mode jobs with secrets declare the target (01c)', () => {
    const w = wf();
    const envName = (j: Job | undefined, sc: Scenario) => {
      const e = j?.environment;
      const raw = e && typeof e === 'object' ? (e as { name?: unknown }).name : e;
      return expand(raw, ctxFor(sc));
    };
    for (const t of ['dev', 'staging', 'prod']) {
      const sc = dispatch(t, 'smoke', false);
      expect({ job: 'preflight', env: envName(w.jobs?.preflight, sc) }).toEqual({ job: 'preflight', env: t });
      expect({ job: 'smoke', env: envName(w.jobs?.smoke, sc) }).toEqual({ job: 'smoke', env: t });
    }
    for (const t of ['dev', 'staging']) {
      const sc = dispatch(t, 'full', false);
      for (const [name, job] of Object.entries(w.jobs ?? {})) {
        const secrets = [...JSON.stringify(job).matchAll(/secrets\.([A-Za-z0-9_]+)/g)].map((m) => m[1]).filter((s) => s !== 'GITHUB_TOKEN');
        if (secrets.length === 0) continue;
        expect({ job: name, env: envName(job, sc) }).toEqual({ job: name, env: t });
      }
    }
    expect(envName(w.jobs?.prepare, schedule)).toBe('dev');
  });

  test('notify: always() on schedule/dispatch, GITHUB_TOKEN only, issue "Regression failing: <target>" labelled regression-failure, assigned to vars.REGRESSION_ASSIGNEE, closes on recovery', () => {
    const job = wf().jobs?.notify;
    expect(String(job?.if ?? '')).toMatch(/always\(\)/);
    const secrets = [...JSON.stringify(job ?? {}).matchAll(/secrets\.([A-Za-z0-9_]+)/g)].map((m) => m[1]);
    expect([...new Set(secrets)]).toEqual(['GITHUB_TOKEN']);
    const text = JSON.stringify(job ?? {});
    expect(text).toMatch(/Regression failing: /);
    expect(text).toMatch(/regression-failure/);
    expect(text).toMatch(/vars\.REGRESSION_ASSIGNEE/);
    expect(text).toMatch(/Recovered: /);
    expect(runText(job)).toMatch(/\bgh issue\b/);
    expect(runText(job)).toMatch(/\bclose\b/);
    expect(new Set(needsOf(job ?? {}))).toEqual(new Set(REGRESSION_JOBS.filter((j) => j !== 'notify')));
  });

  test('summary: always(); downloads all artifacts; runs regression-summary.mjs with --ci-median; appends to $GITHUB_STEP_SUMMARY', () => {
    const job = wf().jobs?.summary;
    expect(String(job?.if ?? '')).toMatch(/always\(\)/);
    expect(usesOf(job).some((u) => u.startsWith('actions/download-artifact@'))).toBe(true);
    const run = runText(job);
    expect(run).toMatch(/regression-summary\.mjs|regression:summary/);
    expect(run).toMatch(/--ci-median/);
    expect(run).toMatch(/ci-timing\.mjs/);
    expect(run).toMatch(/GITHUB_STEP_SUMMARY/);
  });

  test('summary (A7): always runs the script; no PREFLIGHT_RESULT/SMOKE_RESULT fallback; summary.md written only by --out', () => {
    const job = wf().jobs?.summary;
    const text = JSON.stringify(job ?? {});
    expect(text).not.toMatch(/SMOKE_RESULT/);
    expect(text).not.toMatch(/PREFLIGHT_RESULT/);
    const run = runText(job);
    expect(run).toMatch(/--out summary\.md/);
    // no other writer of summary.md (redirect or tee); reading it (cat summary.md >> …) is fine
    expect(run).not.toMatch(/(>>?|\btee(\s+-a)?)\s*["']?summary\.md/);
    // the script call is not behind a mode check
    expect(run).not.toMatch(/\$\{?MODE\}?"?\s*=+\s*"?smoke/);
    expect(run).not.toMatch(/inputs\.mode/);
  });

  // 01c AC-12: the purge's target is the run's (was `--target dev` literally); the resolved value per target is
  // asserted in '01c AC-12' below.
  test('prepare: purge (no flags) before loading fixtures/hosted/tenancy.sql with native_email', () => {
    const run = runText(wf().jobs?.prepare);
    const purge = run.search(/purge-test-data\.mjs --target\b|purge:/);
    const load = run.search(/fixtures\/hosted\/tenancy\.sql/);
    expect(purge).toBeGreaterThanOrEqual(0);
    expect(load).toBeGreaterThan(purge);
    expect(run).not.toMatch(/--include-fixture/);
    expect(run).toMatch(/native_email=/);
    expect(run).toMatch(/E2E_NATIVE_EMAIL/);
  });

  test('hosted-checks: needs prepare; check-drift.sh, then test:hosted; uploads hosted-reports', () => {
    const job = wf().jobs?.['hosted-checks'];
    expect(needsOf(job ?? {})).toContain('prepare');
    const run = runText(job);
    const drift = run.search(/check-drift\.sh/);
    expect(drift).toBeGreaterThanOrEqual(0);
    expect(run.search(/test:hosted/)).toBeGreaterThan(drift);
  });

  // A10 (2026-12-21): the former assertion `/app\.test_target=hosted/` checked the PGOPTIONS form,
  // which A10 bans (the session pooler drops `options`). Replaced, not weakened: the in-session
  // `set app.test_target = 'hosted'` and the fail-closed precheck are asserted in 'A10 R1' below.
  test('db: needs hosted-checks; sets app.test_target in the session (A10); pgTAP dropped in an always() step', () => {
    const job = wf().jobs?.db;
    expect(needsOf(job ?? {})).toContain('hosted-checks');
    expect(runText(job)).toMatch(/set app\.test_target = 'hosted'/);
    const drop = stepsOf(job).filter((s) => /drop extension if exists pgtap/.test(s.run ?? ''));
    expect(drop.length).toBeGreaterThan(0);
    expect(drop.every((s) => /always\(\)/.test(String(s.if ?? '')))).toBe(true);
  });

  test('e2e: needs prepare; writes reports/e2e/local-only.list.json before the run; runs with --grep-invert @local-only --workers=1; purges at the end with always()', () => {
    const job = wf().jobs?.e2e;
    expect(needsOf(job ?? {})).toContain('prepare');
    expect(job?.strategy).toBeUndefined(); // one job, no shards
    const steps = stepsOf(job);
    const listIdx = steps.findIndex((s) =>
      /playwright test --list --grep @local-only --reporter=json\s*>\s*reports\/e2e\/local-only\.list\.json/.test(s.run ?? ''),
    );
    const runIdx = steps.findIndex((s) => /test:e2e/.test(s.run ?? '') || /playwright test(?! --list)/.test(s.run ?? ''));
    expect(listIdx).toBeGreaterThanOrEqual(0);
    expect(runIdx).toBeGreaterThan(listIdx);
    const runCmd = steps[runIdx]?.run ?? '';
    expect(runCmd).toMatch(/--grep-invert @local-only/);
    expect(runCmd).toMatch(/--workers=1/);
    // 01c AC-12: purge target = the run's (resolved per target in '01c AC-12' below)
    const purgeSteps = steps.filter((s) => /purge-test-data\.mjs --target\b|purge:/.test(s.run ?? ''));
    expect(purgeSteps.length).toBeGreaterThan(0);
    expect(purgeSteps.every((s) => /always\(\)/.test(String(s.if ?? '')))).toBe(true);
    // the purge is after the test run (last step, or followed only by uploads/summaries)
    const purgeIdx = steps.indexOf(purgeSteps[purgeSteps.length - 1]);
    expect(purgeIdx).toBeGreaterThan(runIdx);
    const text = JSON.stringify(job ?? {});
    expect(text).toMatch(/EXPO_PUBLIC_APP_ENV/);
    expect(text).toMatch(/secrets\.SUPABASE_SECRET_KEY/);
  });
});

// ================================================================== AC-11 (static): artifacts
describe('AC-11 (static): regression.yml artifacts', () => {
  const uploads = () =>
    Object.entries(load('regression.yml').jobs ?? {}).flatMap(([job, j]) =>
      stepsOf(j)
        .filter((s) => (s.uses ?? '').startsWith('actions/upload-artifact@'))
        .map((s) => ({ job, name: String(s.with?.name ?? ''), path: String(s.with?.path ?? ''), retention: s.with?.['retention-days'] })),
    );

  test('upload names are exactly static-junit, db-junit, e2e-reports, hosted-reports, smoke-reports, regression-summary (no maestro-reports)', () => {
    expect(uploads().map((u) => u.name).sort()).toEqual([...ARTIFACTS].sort());
  });

  test('every upload keeps 90 days', () => {
    expect(uploads().filter((u) => u.retention !== 90).map((u) => u.name)).toEqual([]);
  });

  test('e2e-reports includes reports/e2e (local-only.list.json); hosted-reports includes the hosted JUnit and reports/hosted', () => {
    const by = Object.fromEntries(uploads().map((u) => [u.name, u]));
    expect(by['e2e-reports']?.job).toBe('e2e');
    expect(covers(by['e2e-reports']?.path ?? '', 'reports/e2e/local-only.list.json')).toBe(true);
    expect(covers(by['e2e-reports']?.path ?? '', 'reports/junit/e2e.xml')).toBe(true);
    expect(by['hosted-reports']?.job).toBe('hosted-checks');
    expect(covers(by['hosted-reports']?.path ?? '', 'reports/junit/hosted.xml')).toBe(true);
    expect(covers(by['hosted-reports']?.path ?? '', 'reports/hosted/perf.json')).toBe(true);
    expect(by['regression-summary']?.job).toBe('summary');
    expect(by['static-junit']?.job).toBe('static');
    expect(by['db-junit']?.job).toBe('db');
  });

  test('smoke-reports (A7): uploaded by smoke with if: always(), path reports/junit/e2e.xml only (no HTML report)', () => {
    const steps = stepsOf(load('regression.yml').jobs?.smoke).filter(
      (s) => (s.uses ?? '').startsWith('actions/upload-artifact@') && s.with?.name === 'smoke-reports',
    );
    expect(steps).toHaveLength(1);
    const step = steps[0];
    expect(String(step.if ?? '')).toMatch(/always\(\)/);
    const p = String(step.with?.path ?? '');
    expect(covers(p, 'reports/junit/e2e.xml')).toBe(true);
    expect(covers(p, 'reports/playwright-html/index.html')).toBe(false);
    expect(covers(p, 'test-results/trace.zip')).toBe(false);
    expect(step.with?.['retention-days']).toBe(90);
    expect(JSON.stringify(step)).not.toMatch(/secrets\./);
  });

  test.each([dispatch('dev', 'smoke', false), dispatch('staging', 'smoke', false), dispatch('prod', 'smoke', false)])(
    'A7: $label uploads exactly smoke-reports + regression-summary (running jobs only)',
    (sc) => {
      const w = load('regression.yml');
      const running = new Set(runningJobs(w, sc, regressionOutputs(sc)));
      const names = uploads()
        .filter((u) => running.has(u.job))
        .map((u) => u.name)
        .sort();
      expect(names).toEqual(['regression-summary', 'smoke-reports']);
    },
  );
});

// ================================================================== deploy-dev.yml (AC-3, AC-4, AC-6, AC-10 group)
describe('deploy-dev.yml (AC-3, AC-4)', () => {
  const wf = () => load('deploy-dev.yml');
  const push = (code: boolean): Scenario => ({ label: `push code=${code}`, event: 'push', inputs: {}, resolved: { target: 'dev', mode: 'deploy' } });
  const outputs = (code: boolean) => (job: string) => (job === 'changes' ? { code: code ? 'true' : 'false' } : job === 'preflight' ? { target: 'dev', mode: 'deploy' } : {});

  test('jobs are exactly changes, preflight, migrate, drift, then app and web (A19), in a needs chain', () => {
    const jobs = wf().jobs ?? {};
    expect(Object.keys(jobs).sort()).toEqual([...DEPLOY_JOBS].sort());
    expect(needsOf(jobs.preflight ?? {})).toContain('changes');
    expect(needsOf(jobs.migrate ?? {})).toContain('preflight');
    expect(needsOf(jobs.drift ?? {})).toContain('migrate');
    expect(needsOf(jobs.app ?? {})).toContain('drift');
    expect(needsOf(jobs.web ?? {})).toEqual(['drift']);
  });

  test('code change runs all six jobs; docs-only runs only changes (AC-4)', () => {
    expect(runningJobs(wf(), push(true), outputs(true))).toEqual([...DEPLOY_JOBS].sort());
    expect(runningJobs(wf(), push(false), outputs(false))).toEqual(['changes']);
  });

  test('changes job is the ci.yml two-filter job (same steps, same output)', () => {
    const ci = load('ci.yml').jobs?.changes;
    const dd = wf().jobs?.changes;
    expect(dd?.steps).toEqual(ci?.steps);
    expect(dd?.outputs).toEqual(ci?.outputs);
  });

  test('concurrency hosted-dev, cancel-in-progress false; permissions contents: read; every job ≤ 20 min', () => {
    const w = wf();
    expect(w.concurrency).toEqual({ group: 'hosted-dev', 'cancel-in-progress': false });
    expect(w.permissions).toEqual({ contents: 'read' });
    for (const [name, j] of Object.entries(w.jobs ?? {})) {
      expect(j.permissions).toBeUndefined();
      const t = j['timeout-minutes'];
      expect({ job: name, ok: typeof t === 'number' && t >= 1 && t <= 20 }).toEqual({ job: name, ok: true });
    }
  });

  test('preflight, migrate, drift, app and web declare environment dev', () => {
    for (const name of ['preflight', 'migrate', 'drift', 'app', 'web']) {
      const e = wf().jobs?.[name]?.environment;
      const val = e && typeof e === 'object' ? (e as { name?: unknown }).name : e;
      expect({ job: name, env: val }).toEqual({ job: name, env: 'dev' });
    }
  });

  test('preflight runs preflight.mjs --target dev --mode deploy', () => {
    expect(runText(wf().jobs?.preflight)).toMatch(/preflight\.mjs --target dev --mode deploy/);
  });

  test('migrate: migration list, then db push --remote="$SUPABASE_DB_URL" --skip-vault, --dry-run while vars.DEPLOY_DEV_DRY_RUN is true', () => {
    const job = wf().jobs?.migrate;
    const run = runText(job).replace(/\\\n\s*/g, ' ');
    const list = run.search(/migration list --remote="\$SUPABASE_DB_URL"/);
    const pushAt = run.search(/db push --remote="\$SUPABASE_DB_URL"/);
    expect(list).toBeGreaterThanOrEqual(0);
    expect(pushAt).toBeGreaterThan(list);
    expect(run).toMatch(/--dry-run/);
    expect(JSON.stringify(job ?? {})).toMatch(/vars\.DEPLOY_DEV_DRY_RUN/);
    expect(JSON.stringify(job ?? {})).toMatch(/secrets\.SUPABASE_DB_URL/);
    expect(usesOf(job).some((u) => u === 'supabase/setup-cli@v1')).toBe(true);
  });

  test('drift runs scripts/hosted/check-drift.sh', () => {
    expect(runText(wf().jobs?.drift)).toMatch(/scripts\/hosted\/check-drift\.sh/);
  });

  test('app: eas-cli 28.5.0, eas update --channel dev, fingerprint gate, eas build --profile dev --platform android only when build=true', () => {
    const job = wf().jobs?.app;
    const expo = stepsOf(job).find((s) => (s.uses ?? '').startsWith('expo/expo-github-action@'));
    expect(expo?.uses).toBe('expo/expo-github-action@v8');
    expect(String(expo?.with?.['eas-version'])).toBe('28.5.0');
    expect(String(expo?.with?.token)).toMatch(/secrets\.EXPO_TOKEN/);
    const run = runText(job).replace(/\\\n\s*/g, ' ');
    expect(run).toMatch(/eas update --channel dev\b/);
    expect(run).toMatch(/eas-fingerprint-gate\.mjs/);
    const builds = stepsOf(job).filter((s) => /eas build\b/.test(s.run ?? ''));
    expect(builds.length).toBe(1);
    expect(builds[0].run).toMatch(/eas build --profile dev --platform android --non-interactive --no-wait/);
    expect(`${String(builds[0].if ?? '')} ${builds[0].run ?? ''}`).toMatch(/build == 'true'|build=true|\$build" = "true"|build = 'true'/);
    expect(run).not.toMatch(/eas (build|update)(?![^\n]*(--profile dev|--channel dev))/);
  });
});

// ================================================================== A19: the dev app at a web address
describe('A19: deploy-dev web job publishes the web build of the dev app', () => {
  const URL_DEV = 'https://aibusinessadvisor--dev.expo.app';
  const web = () => load('deploy-dev.yml').jobs?.web;
  const at = (re: RegExp) => stepsOf(web()).findIndex((s) => re.test(s.run ?? ''));

  test('order: eas set up, build, bundle secrets check, deploy, then the address check', () => {
    const order = [at(/^npm run build:web$/), at(/check-bundle-secrets\.mjs apps\/mobile\/dist/), at(/\beas deploy\b/), at(/\bcurl\b/)];
    expect(order.every((i) => i >= 0)).toBe(true);
    expect([...order].sort((a, b) => a - b)).toEqual(order);
    const expo = stepsOf(web()).find((s) => s.uses === 'expo/expo-github-action@v8');
    expect(String(expo?.with?.['eas-version'])).toBe('28.5.0');
  });

  test('the wrong-environment check runs for dev, before the deploy', () => {
    const i = at(/check-web-build\.mjs --target dev --expected-ref "\$SUPABASE_REF" --dist apps\/mobile\/dist$/);
    expect(i).toBeGreaterThan(at(/^npm run build:web$/));
    expect(i).toBeLessThan(at(/\beas deploy\b/));
    expect(stepsOf(web())[i]?.env).toEqual({ SUPABASE_REF: '${{ vars.SUPABASE_REF }}' });
  });

  test('deploys only to the dev alias, never --prod, and is the only eas deploy in any workflow', () => {
    const run = String(stepsOf(web())[at(/\beas deploy\b/)]?.run ?? '').trim();
    expect(run).toBe('eas deploy --dev-domain aibusinessadvisor --alias dev --export-dir dist --non-interactive');
    const hits = readdirSync(WF)
      .filter((f) => /\.ya?ml$/.test(f))
      .flatMap((f) => Object.entries(load(f).jobs ?? {}).flatMap(([j, job]) => stepsOf(job).filter((s) => /\beas (deploy|worker:deploy)\b/.test(s.run ?? '')).map(() => `${f}:${j}`)));
    expect(hits).toEqual(['deploy-dev.yml:web']);
    expect(JSON.stringify(web()?.environment)).toContain(URL_DEV);
  });

  test('the bundle gets public variables only; the only secret in the job is EXPO_TOKEN', () => {
    const build = stepsOf(web())[at(/^npm run build:web$/)];
    expect(build?.env).toEqual({
      EXPO_PUBLIC_SUPABASE_URL: '${{ vars.SUPABASE_URL }}',
      EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY: '${{ vars.SUPABASE_PUBLISHABLE_KEY }}',
      EXPO_PUBLIC_APP_ENV: 'dev',
      EXPO_PUBLIC_SENTRY_DSN: '${{ vars.SENTRY_DSN }}',
      EXPO_PUBLIC_SUPPORT_CONTACT: '${{ vars.SUPPORT_CONTACT }}',
    });
    const secrets = [...JSON.stringify(web()).matchAll(/secrets\.([A-Z_]+)/g)].map((m) => m[1]);
    expect(secrets).toEqual(['EXPO_TOKEN']);
  });
});

// ================================================================== hygiene across both workflows
describe('hosted workflows: hygiene', () => {
  test.each(['deploy-dev.yml', 'regression.yml'])('%s: every uses: is pinned to a ref; no set -x; secrets only via env/with (never echoed)', (file) => {
    const w = load(file);
    const steps = Object.values(w.jobs ?? {}).flatMap((j) => stepsOf(j));
    expect(steps.filter((s) => s.uses && !/@[^@\s]+$/.test(s.uses)).map((s) => s.uses)).toEqual([]);
    expect(steps.filter((s) => /\bset -[a-z]*x/.test(s.run ?? '')).map((s) => s.name ?? s.run)).toEqual([]);
    // a secret is never interpolated straight into a shell line
    expect(steps.filter((s) => /\$\{\{\s*secrets\./.test(s.run ?? '')).map((s) => s.name ?? s.run)).toEqual([]);
  });
});

// ================================================================== check-drift.sh (AC-14 wiring)
describe('scripts/hosted/check-drift.sh (AC-14)', () => {
  const file = path.join(repoRoot, 'scripts', 'hosted', 'check-drift.sh');

  test('strict mode; migration list comparison; db diff over app,metrics,cdm,src_tally', () => {
    const text = readText(file);
    expect(text).toMatch(/^#!\/usr\/bin\/env bash|^#!\/bin\/bash/);
    expect(text).toMatch(/set -euo pipefail/);
    expect(text).toMatch(/migration list/);
    expect(text).toMatch(/db diff/);
    expect(text).toMatch(/--schema app,metrics,cdm,src_tally/);
  });

  test('never prints the DB URL and never traces', () => {
    const text = readText(file);
    const echoes = text.split('\n').filter((l) => /\b(echo|printf)\b/.test(l) && /SUPABASE_DB_URL/.test(l));
    expect(echoes).toEqual([]);
    expect(text).not.toMatch(/\bset -[a-z]*x/);
  });
});

// ================================================================== evaluator self-check
describe('expression evaluator (test helper sanity)', () => {
  const ctx: Ctx = { inputs: { target: 'prod', canary: true }, github: { event_name: 'schedule' }, needs: {} };
  test.each([
    ["inputs.target || 'dev'", 'prod'],
    ["inputs.mode || 'full'", 'full'],
    ["github.event_name == 'SCHEDULE'", true],
    ['!inputs.canary', false],
    ["(inputs.mode || 'full') == 'full' && inputs.canary", true],
    ["contains(fromJSON('[\"dev\",\"staging\"]'), inputs.target)", false],
    ["format('hosted-{0}', inputs.target)", 'hosted-prod'],
  ])('%s → %p', (expr, want) => {
    expect(evaluate(expr, ctx, { always: false })).toEqual(want);
  });

  test('unknown functions throw instead of guessing', () => {
    expect(() => evaluate('hashFiles(x)', ctx, { always: false })).toThrow(/unsupported function/);
  });
});

// ================================================================== 01b A8 (review fixes, plan step 8a)
const ALL_REGRESSION_SCENARIOS: Scenario[] = [
  dispatch('dev', 'smoke', false),
  dispatch('staging', 'smoke', false),
  dispatch('prod', 'smoke', false),
  dispatch('dev', 'smoke', true),
  dispatch('dev', 'full', false),
  dispatch('dev', 'full', true),
  dispatch('staging', 'full', false),
  dispatch('prod', 'full', false),
  schedule,
];
const SECRET_DB_URL = /^\$\{\{\s*secrets\.SUPABASE_DB_URL\s*\}\}$/;
const VARS_REF = /^\$\{\{\s*vars\.SUPABASE_REF\s*\}\}$/;
const envStr = (s: Step | undefined, k: string) => String(s?.env?.[k] ?? '');

describe('A8 V2: static runs the local suite (E2E_TARGET local)', () => {
  test('workflow-level E2E_TARGET is still inputs.target || dev', () => {
    expect(String(load('regression.yml').env?.E2E_TARGET ?? '')).toMatch(/inputs\.target \|\| 'dev'/);
  });

  test.each(ALL_REGRESSION_SCENARIOS)('$label: static resolves E2E_TARGET = local', (sc) => {
    const w = load('regression.yml');
    const job = w.jobs?.static;
    expect(expand(job?.env?.E2E_TARGET ?? w.env?.E2E_TARGET, ctxFor(sc))).toBe('local');
    // no step in static overrides it back
    for (const st of stepsOf(job)) {
      if (st.env && 'E2E_TARGET' in st.env) expect(expand(st.env.E2E_TARGET, ctxFor(sc))).toBe('local');
    }
  });
});

describe('A8 R1(c)/N5: every job using the DB URL proves its target first (db-guard.mjs)', () => {
  const GUARDED: Record<string, string[]> = {
    'deploy-dev.yml': ['migrate', 'drift'],
    'regression.yml': ['prepare', 'hosted-checks', 'db'],
  };
  const dbJobs = (w: Workflow) =>
    Object.entries(w.jobs ?? {}).filter(([n, j]) => n !== 'preflight' && /secrets\.SUPABASE_DB_URL/.test(JSON.stringify(j)));

  test.each(Object.entries(GUARDED))('%s: the DB-URL jobs include %p', (file, expected) => {
    expect(dbJobs(load(file)).map(([n]) => n)).toEqual(expect.arrayContaining(expected));
  });

  test.each(Object.keys(GUARDED))('%s: first step with SUPABASE_DB_URL runs db-guard.mjs with vars.SUPABASE_REF; only checkout/setup-node before it', (file) => {
    const w = load(file);
    for (const [name, job] of dbJobs(w)) {
      const steps = stepsOf(job);
      const idx = steps.findIndex((s) => s.env !== undefined && 'SUPABASE_DB_URL' in s.env);
      expect({ job: name, hasDbUrlStep: idx >= 0 }).toEqual({ job: name, hasDbUrlStep: true });
      const g = steps[idx];
      expect({ job: name, run: (g.run ?? '').trim() }).toEqual({ job: name, run: 'node scripts/hosted/db-guard.mjs' });
      expect({ job: name, url: SECRET_DB_URL.test(envStr(g, 'SUPABASE_DB_URL')) }).toEqual({ job: name, url: true });
      expect({ job: name, ref: VARS_REF.test(envStr(g, 'SUPABASE_REF')) }).toEqual({ job: name, ref: true });
      const before = steps.slice(0, idx);
      const bad = before.filter(
        (s) => s.run !== undefined || !/^actions\/(checkout|setup-node)@/.test(s.uses ?? '') || /SUPABASE_DB_URL/.test(JSON.stringify(s)),
      );
      expect({ job: name, before: bad.map((s) => s.name ?? s.uses ?? s.run) }).toEqual({ job: name, before: [] });
      expect({ job: name, setupNode: before.some((s) => /^actions\/setup-node@/.test(s.uses ?? '')) }).toEqual({ job: name, setupNode: true });
    }
  });

  test('deploy-dev migrate gains actions/setup-node with .nvmrc', () => {
    const st = stepsOf(load('deploy-dev.yml').jobs?.migrate).find((s) => /^actions\/setup-node@/.test(s.uses ?? ''));
    expect(st?.with?.['node-version-file']).toBe('.nvmrc');
  });

  test.each(['deploy-dev.yml', 'regression.yml'])('%s: the preflight step passes secrets.SUPABASE_DB_URL', (file) => {
    const st = stepsOf(load(file).jobs?.preflight).find((s) => /preflight\.mjs/.test(s.run ?? ''));
    expect(st).toBeDefined();
    expect(envStr(st, 'SUPABASE_DB_URL')).toMatch(SECRET_DB_URL);
  });

  test.each([
    ['deploy-dev.yml', 'drift'],
    ['regression.yml', 'hosted-checks'],
  ])('%s %s: the check-drift.sh step passes SUPABASE_REF from vars', (file, job) => {
    const st = stepsOf(load(file).jobs?.[job]).find((s) => /check-drift\.sh/.test(s.run ?? ''));
    expect(st).toBeDefined();
    expect(envStr(st, 'SUPABASE_REF')).toMatch(VARS_REF);
  });
});

describe('A8 R1(d)/N11: check-drift.sh runs the guard first and never hands the URL to node', () => {
  const text = () => readText(path.join(repoRoot, 'scripts', 'hosted', 'check-drift.sh'));
  const code = () =>
    text()
      .split('\n')
      .map((l, i) => ({ l, i }))
      .filter(({ l }) => !/^\s*#/.test(l));

  test('node scripts/hosted/db-guard.mjs runs after cd and before the first supabase call', () => {
    const lines = code();
    const cd = lines.find(({ l }) => /^\s*cd\b/.test(l))?.i ?? -1;
    const guard = lines.find(({ l }) => /^\s*node scripts\/hosted\/db-guard\.mjs\s*$/.test(l))?.i ?? -1;
    const firstSupabase = lines.find(({ l }) => /\bsupabase\s+[a-z]/.test(l))?.i ?? -1;
    expect(cd).toBeGreaterThanOrEqual(0);
    expect(guard).toBeGreaterThan(cd);
    expect(firstSupabase).toBeGreaterThan(guard);
  });

  test('no node invocation takes $SUPABASE_DB_URL as an argument', () => {
    // `node -e '<program>' <args>`: the program holds no single quote, so the args follow its closing quote.
    const bad = [...text().matchAll(/\bnode\b(?:\s+-e\s+'[^']*')?([^\n]*)/g)].map((m) => m[1]).filter((args) => /SUPABASE_DB_URL/.test(args));
    expect(bad).toEqual([]);
  });
});

describe('A8 N6: prepare drops a leftover pgTAP before purge and fixture', () => {
  test('guard → drop extension if exists pgtap → purge → tenancy.sql', () => {
    const steps = stepsOf(load('regression.yml').jobs?.prepare);
    const guard = steps.findIndex((s) => /db-guard\.mjs/.test(s.run ?? ''));
    const drop = steps.findIndex((s) => /drop extension if exists pgtap/.test(s.run ?? ''));
    const purge = steps.findIndex((s) => /purge-test-data\.mjs --target\b|purge:/.test(s.run ?? '')); // 01c: the run's target
    const fixture = steps.findIndex((s) => /fixtures\/hosted\/tenancy\.sql/.test(s.run ?? ''));
    expect(guard).toBeGreaterThanOrEqual(0);
    expect(drop).toBeGreaterThan(guard);
    expect(purge).toBeGreaterThan(drop);
    expect(fixture).toBeGreaterThan(drop);
    expect(steps[drop].run).toMatch(/psql "\$SUPABASE_DB_URL" -X -q -v ON_ERROR_STOP=1 -c 'drop extension if exists pgtap'/);
  });
});

describe('A8 R3: deploy-dev on workflow_dispatch always deploys', () => {
  const wf = () => load('deploy-dev.yml');
  const dispatchDeploy: Scenario = { label: 'dispatch', event: 'workflow_dispatch', inputs: {}, resolved: { target: 'dev', mode: 'deploy' } };
  const outputs = (code: string | undefined) => (job: string) =>
    job === 'changes' ? (code === undefined ? {} : { code }) : job === 'preflight' ? { target: 'dev', mode: 'deploy' } : {};

  test('dispatch with changes code=false → preflight, migrate, drift, app run', () => {
    expect(runningJobs(wf(), dispatchDeploy, outputs('false'))).toEqual([...DEPLOY_JOBS].sort());
  });

  test('dispatch with changes failed → preflight, migrate, drift, app still run', () => {
    expect(runningJobs(wf(), dispatchDeploy, outputs(undefined), new Set(['changes']))).toEqual([...DEPLOY_JOBS].sort());
  });

  test('dispatch with code=true → all five', () => {
    expect(runningJobs(wf(), dispatchDeploy, outputs('true'))).toEqual([...DEPLOY_JOBS].sort());
  });

  test('push with changes failed → nothing after changes', () => {
    const push: Scenario = { label: 'push', event: 'push', inputs: {}, resolved: { target: 'dev', mode: 'deploy' } };
    expect(runningJobs(wf(), push, outputs(undefined), new Set(['changes']))).toEqual(['changes']);
  });

  test('a failed preflight stops migrate, drift and app on a dispatch', () => {
    expect(runningJobs(wf(), dispatchDeploy, outputs('true'), new Set(['preflight']))).toEqual(['changes', 'preflight']);
  });
});

describe('A8 R4: hosted DB suites run serially prepare → hosted-checks → db → e2e', () => {
  const wf = () => load('regression.yml');
  const full = dispatch('dev', 'full', false);

  test('db needs prepare + hosted-checks; e2e needs prepare + db', () => {
    const jobs = wf().jobs ?? {};
    expect(needsOf(jobs.db ?? {})).toEqual(expect.arrayContaining(['preflight', 'prepare', 'hosted-checks']));
    expect(needsOf(jobs.e2e ?? {})).toEqual(expect.arrayContaining(['preflight', 'prepare', 'db']));
  });

  test('no two of hosted-checks, db, e2e are unordered (transitive needs)', () => {
    const jobs = wf().jobs ?? {};
    const reach = (from: string, to: string, seen = new Set<string>()): boolean =>
      needsOf(jobs[from] ?? {}).some((d) => d === to || (!seen.has(d) && (seen.add(d), reach(d, to, seen))));
    const trio = ['hosted-checks', 'db', 'e2e'];
    for (const a of trio)
      for (const b of trio) {
        if (a >= b) continue;
        expect({ pair: `${a}/${b}`, ordered: reach(a, b) || reach(b, a) }).toEqual({ pair: `${a}/${b}`, ordered: true });
      }
  });

  test('hosted-checks failed → db and e2e still run (independent evidence)', () => {
    const running = runningJobs(wf(), full, regressionOutputs(full), new Set(['hosted-checks']));
    expect(running).toEqual(expect.arrayContaining(['hosted-checks', 'db', 'e2e', 'summary', 'notify']));
  });

  test('db failed → e2e still runs', () => {
    const running = runningJobs(wf(), full, regressionOutputs(full), new Set(['db']));
    expect(running).toContain('e2e');
  });

  test('prepare failed → neither db nor e2e runs', () => {
    const running = runningJobs(wf(), full, regressionOutputs(full), new Set(['prepare']));
    expect(running).not.toContain('db');
    expect(running).not.toContain('e2e');
    expect(running).toEqual(expect.arrayContaining(['summary', 'notify']));
  });

  test.each(['db', 'e2e'])('%s if: !cancelled(), full mode, prepare succeeded', (job) => {
    const cond = String(wf().jobs?.[job]?.if ?? '');
    expect(cond).toMatch(/!cancelled\(\)/);
    expect(cond).toMatch(/needs\.preflight\.outputs\.mode == 'full'/);
    expect(cond).toMatch(/needs\.prepare\.result == 'success'/);
  });

  test.each([dispatch('dev', 'smoke', false), dispatch('prod', 'smoke', false)])('$label: db and e2e stay off', (sc) => {
    const running = runningJobs(wf(), sc, regressionOutputs(sc));
    expect(running).not.toContain('db');
    expect(running).not.toContain('e2e');
  });
});

describe('A8 N7: notify opens no issue for a refused non-dev dispatch', () => {
  const GUARD_LINE =
    'if [ "$EVENT" = "workflow_dispatch" ] && [ "$TARGET" != "dev" ] && [ "$PREFLIGHT" = "failure" ]; then echo "Preflight refused ${TARGET} on a dispatch; no issue opened or closed."; exit 0; fi';

  test('notify step env has EVENT = github.event_name and PREFLIGHT = needs.preflight.result', () => {
    const st = stepsOf(load('regression.yml').jobs?.notify).find((s) => /gh issue/.test(s.run ?? ''));
    expect(envStr(st, 'EVENT')).toMatch(/^\$\{\{\s*github\.event_name\s*\}\}$/);
    expect(envStr(st, 'PREFLIGHT')).toMatch(/^\$\{\{\s*needs\.preflight\.result\s*\}\}$/);
  });

  test('the script starts with the exact A8 guard line', () => {
    const st = stepsOf(load('regression.yml').jobs?.notify).find((s) => /gh issue/.test(s.run ?? ''));
    const first = (st?.run ?? '').split('\n').find((l) => l.trim() !== '');
    expect(first?.trim()).toBe(GUARD_LINE);
  });
});

// ================================================================== 01b A9 (first deploy fixes, plan step 10a)
// Variable scope model (A9 F1): a job-level `if:` is evaluated before the job binds to its
// `environment:`, so it sees repository variables only; steps of a job with `environment: dev`
// also see the environment's variables. The scenarios below give `runningJobs` the repository
// variables only (its `extra.vars`), and derive `migrate`'s outputs by running its `mode` step in
// bash with the step env the job would see, then expanding the job's `outputs:` from that step.
type VarScope = { repo: Record<string, string>; env: Record<string, string> };

function stepOutputs(step: Step, job: Job, wf: Workflow, vars: Record<string, string>): Record<string, string> {
  const ctx: Ctx = { vars, github: { event_name: 'push' } };
  const env: Record<string, string> = {};
  for (const scope of [wf.env, job.env, step.env]) for (const [k, v] of Object.entries(scope ?? {})) env[k] = expand(v, ctx);
  const dir = mkdtempSync(path.join(tmpdir(), 'a9-mode-'));
  const out = path.join(dir, 'out');
  writeFileSync(out, '');
  const res = spawnSync('bash', ['-e', '-c', expand(step.run ?? '', ctx)], {
    encoding: 'utf8',
    timeout: 10_000,
    env: { PATH: process.env.PATH ?? '', ...env, GITHUB_OUTPUT: out },
  });
  expect({ step: step.id, status: res.status }).toEqual({ step: step.id, status: 0 });
  const kv: Record<string, string> = {};
  for (const line of readFileSync(out, 'utf8').split('\n')) {
    const m = /^([A-Za-z_][A-Za-z0-9_-]*)=(.*)$/.exec(line);
    if (m) kv[m[1]] = m[2];
  }
  rmSync(dir, { recursive: true, force: true });
  return kv;
}

/** Outputs of a job: its `outputs:` expanded with the outputs of its steps that have an `id` and a `run`. */
function jobOutputs(wf: Workflow, name: string, scope: VarScope): Record<string, unknown> {
  const job = wf.jobs?.[name];
  if (!job) return {};
  const stepVars = job.environment ? { ...scope.repo, ...scope.env } : { ...scope.repo };
  const steps: Record<string, { outputs: Record<string, string> }> = {};
  for (const st of stepsOf(job)) if (st.id && st.run !== undefined && !/\bsupabase\b|\bnode\b|\bnpm\b|\beas\b|\bnpx\b/.test(st.run)) steps[st.id] = { outputs: stepOutputs(st, job, wf, stepVars) };
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(job.outputs ?? {})) out[k] = expand(v, { steps, vars: stepVars });
  return out;
}

const JOB_IF_BANNED = /\b(vars|secrets|env)\./;

describe('A9 R1(i): no job-level if: reads vars, secrets or env (they flow as job outputs)', () => {
  const files = () => readdirSync(WF).filter((f) => /\.ya?ml$/.test(f));

  test('the scan covers ci.yml, deploy-dev.yml and regression.yml', () => {
    expect(files()).toEqual(expect.arrayContaining(['ci.yml', 'deploy-dev.yml', 'regression.yml']));
  });

  test.each(['ci.yml', 'deploy-dev.yml', 'regression.yml'])('%s: no job-level if: references vars./secrets./env.', (file) => {
    const bad = Object.entries(load(file).jobs ?? {})
      .filter(([, j]) => j.if !== undefined && JOB_IF_BANNED.test(String(j.if)))
      .map(([n, j]) => `${n}: ${String(j.if)}`);
    expect(bad).toEqual([]);
  });

  test('every other workflow file obeys the same rule', () => {
    const bad = files()
      .flatMap((f) => Object.entries(load(f).jobs ?? {}).map(([n, j]) => ({ f, n, cond: j.if })))
      .filter(({ cond }) => cond !== undefined && JOB_IF_BANNED.test(String(cond)))
      .map(({ f, n }) => `${f}:${n}`);
    expect(bad).toEqual([]);
  });
});

describe('A9 R1(ii): deploy-dev dry-run flows as migrate.outputs.dry_run', () => {
  const wf = () => load('deploy-dev.yml');
  const push: Scenario = { label: 'push', event: 'push', inputs: {}, resolved: { target: 'dev', mode: 'deploy' } };
  const dispatchDeploy: Scenario = { label: 'dispatch', event: 'workflow_dispatch', inputs: {}, resolved: { target: 'dev', mode: 'deploy' } };
  const given = (migrate: Record<string, unknown>) => (job: string) =>
    job === 'changes' ? { code: 'true' } : job === 'preflight' ? { target: 'dev', mode: 'deploy' } : job === 'migrate' ? migrate : {};

  test.each([push, dispatchDeploy])("$label: migrate dry_run 'true' → only changes, migrate, preflight", (sc) => {
    expect(runningJobs(wf(), sc, given({ dry_run: 'true' }))).toEqual(['changes', 'migrate', 'preflight']);
  });

  test.each([push, dispatchDeploy])("$label: migrate dry_run 'false' → all five", (sc) => {
    expect(runningJobs(wf(), sc, given({ dry_run: 'false' }))).toEqual([...DEPLOY_JOBS].sort());
  });

  test.each([push, dispatchDeploy])('$label: migrate output missing ({}) → drift runs (never a silent skip)', (sc) => {
    expect(runningJobs(wf(), sc, given({}))).toEqual(expect.arrayContaining(['drift']));
  });

  // End to end through the variable scope: the switch may live in env `dev` (seen by migrate's
  // steps only) or in the repository; job-level ifs get repository variables only.
  const scoped = (scope: VarScope) => (job: string) =>
    job === 'changes' ? { code: 'true' } : job === 'preflight' ? { target: 'dev', mode: 'deploy' } : jobOutputs(wf(), job, scope);
  test.each<[string, VarScope, string[]]>([
    ['env dev DEPLOY_DEV_DRY_RUN=true', { repo: {}, env: { DEPLOY_DEV_DRY_RUN: 'true' } }, ['changes', 'migrate', 'preflight']],
    ['repo DEPLOY_DEV_DRY_RUN=true', { repo: { DEPLOY_DEV_DRY_RUN: 'true' }, env: {} }, ['changes', 'migrate', 'preflight']],
    ['env dev DEPLOY_DEV_DRY_RUN=false', { repo: {}, env: { DEPLOY_DEV_DRY_RUN: 'false' } }, [...DEPLOY_JOBS].sort()],
    ['DEPLOY_DEV_DRY_RUN unset (deleted after the first deploy)', { repo: {}, env: {} }, [...DEPLOY_JOBS].sort()],
  ])('push, %s', (_label, scope, want) => {
    expect(runningJobs(wf(), { ...push, extra: { vars: scope.repo } }, scoped(scope))).toEqual(want);
  });
});

describe('A9 R1(iii): migrate mode step wiring', () => {
  const wf = () => load('deploy-dev.yml');
  const migrate = () => wf().jobs?.migrate;
  const MODE_OUT = /^\$\{\{\s*steps\.mode\.outputs\.dry_run\s*\}\}$/;
  const pushIdx = (steps: Step[]) => steps.findIndex((s) => /\bdb push\b/.test(s.run ?? ''));

  test('migrate.outputs.dry_run is ${{ steps.mode.outputs.dry_run }}', () => {
    expect(String(migrate()?.outputs?.dry_run ?? '')).toMatch(MODE_OUT);
  });

  test('step id mode exists and precedes the db push step', () => {
    const steps = stepsOf(migrate());
    const mode = steps.findIndex((s) => s.id === 'mode');
    expect(mode).toBeGreaterThanOrEqual(0);
    expect(pushIdx(steps)).toBeGreaterThan(mode);
  });

  test('mode is the only step in deploy-dev.yml whose env references vars.DEPLOY_DEV_DRY_RUN', () => {
    const steps = Object.entries(wf().jobs ?? {}).flatMap(([n, j]) => stepsOf(j).map((s) => ({ n, s })));
    const readers = steps.filter(({ s }) => /vars\.DEPLOY_DEV_DRY_RUN/.test(JSON.stringify(s.env ?? {}))).map(({ n, s }) => `${n}:${s.id ?? s.name}`);
    expect(readers).toEqual(['migrate:mode']);
    expect(String(stepsOf(migrate()).find((s) => s.id === 'mode')?.env?.DRY_RUN ?? '')).toMatch(/^\$\{\{\s*vars\.DEPLOY_DEV_DRY_RUN\s*\}\}$/);
  });

  test("the db push step's DRY_RUN is ${{ steps.mode.outputs.dry_run }}", () => {
    const steps = stepsOf(migrate());
    expect(String(steps[pushIdx(steps)]?.env?.DRY_RUN ?? '')).toMatch(MODE_OUT);
  });

  test.each([
    ['true', 'true'],
    ['false', 'false'],
    ['', 'false'],
    ['TRUE', 'false'],
    ['yes', 'false'],
  ])("mode step with DEPLOY_DEV_DRY_RUN=%p writes dry_run=%s to $GITHUB_OUTPUT", (value, want) => {
    const w = wf();
    const job = w.jobs?.migrate as Job;
    const st = stepsOf(job).find((s) => s.id === 'mode');
    expect(st).toBeDefined();
    expect(stepOutputs(st as Step, job, w, value === '' ? {} : { DEPLOY_DEV_DRY_RUN: value })).toEqual({ dry_run: want });
  });
});

describe('A9 R2: check-drift.sh hands the diff JSON to drift-summary.mjs on stdin', () => {
  const text = () => readText(path.join(repoRoot, 'scripts', 'hosted', 'check-drift.sh'));
  const codeLines = () => text().split('\n').filter((l) => !/^\s*#/.test(l));

  test('one invocation of node scripts/hosted/drift-summary.mjs, fed by <<< "$var" or a pipe, no arguments', () => {
    const calls = codeLines().filter((l) => /scripts\/hosted\/drift-summary\.mjs/.test(l));
    expect(calls).toHaveLength(1);
    const line = calls[0];
    expect(line).toMatch(/\bnode scripts\/hosted\/drift-summary\.mjs\b/);
    const after = line.split(/drift-summary\.mjs/)[1] ?? '';
    const before = line.split(/\bnode scripts\/hosted\/drift-summary\.mjs/)[0] ?? '';
    const viaHereString = /^\s*<<<\s*"\$\{?[a-z_][a-z0-9_]*\}?"\s*(\|\|\s*rc=1\s*)?$/.test(after);
    const viaPipe = /\|\s*$/.test(before) && /^\s*(\|\|\s*rc=1\s*)?$/.test(after);
    expect({ line, stdin: viaHereString || viaPipe }).toEqual({ line, stdin: true });
  });

  test('the diff comes from db diff --output-format json and the old inline summarizer is gone', () => {
    const t = text();
    expect(t).toMatch(/db diff --remote="\$SUPABASE_DB_URL" --schema app,metrics,cdm,src_tally --output-format json/);
    expect(t).not.toMatch(/unnamed object/);
  });
});

// ================================================================== A10 R1: hosted pgTAP flag in the session
// Spec A10 (2026-12-21): the session pooler drops the libpq `options` startup parameter, so the
// `db` step sets `app.test_target` and `search_path` inside the psql session (`-c "set …"` before
// `-f`), fails closed if the flag is not visible in a session, keeps raw TAP under $RUNNER_TEMP
// and prints only the `tap-log.mjs` filter of it to the public job log.
const dbTapStep = (): Step | undefined =>
  stepsOf(load('regression.yml').jobs?.db).find((s) => /supabase\/tests\/\*_test\.sql/.test(s.run ?? ''));
const logicalLines = (run: string): string[] => run.replace(/\\\n\s*/g, ' ').split('\n');

describe('A10 R1 (static): regression.yml db step', () => {
  const run = () => dbTapStep()?.run ?? '';

  test('the db pgTAP step exists and runs in bash', () => {
    expect(dbTapStep()).toBeDefined();
    expect(dbTapStep()?.shell).toBe('bash');
  });

  test('no PGOPTIONS anywhere in the db job', () => {
    expect(JSON.stringify(load('regression.yml').jobs?.db ?? {})).not.toMatch(/PGOPTIONS/);
  });

  test("fail-closed precheck: current_setting('app.test_target', true) compared with hosted, exit 1, before the loop", () => {
    const r = run();
    const pre = r.search(/current_setting\('app\.test_target', true\)/);
    const loop = r.search(/\bfor f in supabase\/tests\/\*_test\.sql/);
    expect(pre).toBeGreaterThanOrEqual(0);
    expect(loop).toBeGreaterThan(pre);
    const between = r.slice(pre, loop);
    expect(between).toMatch(/!=\s*"hosted"/);
    expect(between).toMatch(/\bexit 1\b/);
    expect(r.slice(0, pre)).toMatch(/set app\.test_target = 'hosted'/);
  });

  test('every psql with -f "$f" sets app.test_target and search_path in the session before -f', () => {
    const calls = logicalLines(run()).filter((l) => /-f "\$f"/.test(l));
    expect(calls.length).toBeGreaterThan(0);
    for (const l of calls) {
      const f = l.indexOf('-f "$f"');
      const flag = l.indexOf(`-c "set app.test_target = 'hosted'"`);
      const sp = l.indexOf('-c "set search_path = public, extensions"');
      expect({ l, flag: flag >= 0 && flag < f, sp: sp >= 0 && sp < f }).toEqual({ l, flag: true, sp: true });
      expect(l).toMatch(/\bpsql "\$SUPABASE_DB_URL"/);
    }
  });

  test('raw TAP is teed to $RUNNER_TEMP/tap/$n.tap', () => {
    expect(run()).toMatch(/\|\s*tee "\$RUNNER_TEMP\/tap\/\$n\.tap"/);
  });

  test('tap-log.mjs is fed by < from that file, with no arguments', () => {
    const calls = logicalLines(run()).filter((l) => /scripts\/hosted\/tap-log\.mjs/.test(l));
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatch(/\bnode scripts\/hosted\/tap-log\.mjs\s*<\s*"\$RUNNER_TEMP\/tap\/\$n\.tap"\s*(\|\|\s*rc=1\s*)?$/);
  });

  test('no cat of a .tap file; no path under reports/ other than reports/junit', () => {
    const r = run();
    expect(r).not.toMatch(/\bcat\b[^\n]*\.tap\b/);
    const paths = r.match(/reports\/[^\s"';|)]*/g) ?? [];
    expect(paths.filter((p) => !/^reports\/junit\b/.test(p))).toEqual([]);
  });
});

describe('A10 R1 (behaviour): the db step in bash with fake psql/npx', () => {
  // the fixture is .test-only (AC-24); its {{OUTSIDE_EMAIL}} placeholder gets a non-.test address built here
  const OUTSIDE_EMAIL = ['someone', '@', 'example', '.com'].join('');
  const FAIL_TAP_RAW = readText(path.join(repoRoot, 'fixtures', 'tap', 'hosted-fail.tap'));
  const FAIL_TAP = FAIL_TAP_RAW.split('{{OUTSIDE_EMAIL}}').join(OUTSIDE_EMAIL);
  const FAKE_PSQL = [
    '#!/usr/bin/env bash',
    'printf "%s\\n" "$*" >> "$FAKE_LOG"',
    'f=""; prev=""',
    'for a in "$@"; do [ "$prev" = "-f" ] && f="$a"; prev="$a"; done',
    'if [ -n "$f" ]; then',
    '  case "$f" in *bad*) cat "$FAKE_BAD";; *) printf "1..1\\nok 1 - fine\\n";; esac',
    '  exit 0',
    'fi',
    'case "$*" in *"current_setting(\'app.test_target\'"*) printf "%s\\n" "$FAKE_FLAG";; esac',
    'exit 0',
  ].join('\n');
  // stands in for `npx --yes tap-junit@…`: consumes the TAP, fails on a `not ok` like tap-junit
  const FAKE_NPX = ['#!/usr/bin/env bash', 'input="$(cat)"', 'if grep -q "^not ok" <<<"$input"; then exit 1; fi', 'exit 0'].join('\n');

  function runStep(flag: string, files: string[]) {
    const root = mkdtempSync(path.join(tmpdir(), 'a10-db-'));
    const bin = path.join(root, 'bin');
    const work = path.join(root, 'work');
    const rt = path.join(root, 'rt');
    for (const d of [bin, path.join(work, 'supabase', 'tests'), rt]) spawnSync('mkdir', ['-p', d]);
    // a copy, not a symlink: Node resolves a symlinked main to its real path, so an
    // `import.meta.url === pathToFileURL(argv[1])` CLI guard would not fire through a link
    const hosted = path.join(repoRoot, 'scripts', 'hosted');
    if (existsSync(hosted)) cpSync(hosted, path.join(work, 'scripts', 'hosted'), { recursive: true });
    for (const f of files) writeFileSync(path.join(work, 'supabase', 'tests', f), '-- synthetic\n');
    writeFileSync(path.join(bin, 'psql'), FAKE_PSQL, { mode: 0o755 });
    writeFileSync(path.join(bin, 'npx'), FAKE_NPX, { mode: 0o755 });
    const bad = path.join(root, 'bad.tap');
    writeFileSync(bad, FAIL_TAP);
    const log = path.join(root, 'psql.log');
    writeFileSync(log, '');
    const res = spawnSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', '-c', dbTapStep()?.run ?? 'exit 99'], {
      cwd: work,
      encoding: 'utf8',
      timeout: 30_000,
      env: {
        PATH: `${bin}:${process.env.PATH ?? ''}`,
        HOME: process.env.HOME ?? root,
        RUNNER_TEMP: rt,
        SUPABASE_DB_URL: 'postgresql://postgres:synthetic@127.0.0.1:54322/postgres',
        FAKE_LOG: log,
        FAKE_BAD: bad,
        FAKE_FLAG: flag,
      },
    });
    const calls = readFileSync(log, 'utf8').split('\n').filter((l) => l !== '');
    const tapFiles = existsSync(path.join(rt, 'tap')) ? readdirSync(path.join(rt, 'tap')).sort() : [];
    const reports = existsSync(path.join(work, 'reports')) ? readdirSync(path.join(work, 'reports')).sort() : [];
    rmSync(root, { recursive: true, force: true });
    return { status: res.status, out: `${res.stdout}${res.stderr}`, calls, tapFiles, reports };
  }
  const fCalls = (calls: string[]) => calls.filter((c) => / -f /.test(c));

  test("precheck prints '' → exit 1 with the A10 message, no -f call", () => {
    const r = runStep('', ['00_a_test.sql', '01_bad_test.sql']);
    expect(r.status).toBe(1);
    expect(r.out).toContain('db: app.test_target not visible in the session; hosted skips would not fire');
    expect(fCalls(r.calls)).toEqual([]);
  });

  test('hosted + one file not ok → every file runs, exit 1, filtered lines only', () => {
    const r = runStep('hosted', ['00_a_test.sql', '01_bad_test.sql', '02_c_test.sql']);
    expect(r.status).toBe(1);
    const f = fCalls(r.calls);
    expect(f).toHaveLength(3);
    expect(f.map((c) => c.match(/-f (\S+)/)?.[1])).toEqual([
      'supabase/tests/00_a_test.sql',
      'supabase/tests/01_bad_test.sql',
      'supabase/tests/02_c_test.sql',
    ]);
    for (const c of f) {
      expect(c.indexOf("-c set app.test_target = 'hosted'")).toBeGreaterThanOrEqual(0);
      expect(c.indexOf('-c set search_path = public, extensions')).toBeGreaterThanOrEqual(0);
      expect(c.indexOf("-c set app.test_target = 'hosted'")).toBeLessThan(c.indexOf(' -f '));
    }
    // the precheck ran before the first file
    expect(r.calls.findIndex((c) => /current_setting\('app\.test_target', true\)/.test(c))).toBeLessThan(r.calls.indexOf(f[0]));
    expect(r.out).toContain('not ok 3 - every auth.users email ends in .test');
    expect(r.out).toContain('ok 5 - planted address <email> is not a member');
    expect(r.out).toMatch(/tap-log: 8 line\(s\) shown, 7 diagnostic line\(s\) withheld/);
    expect(FAIL_TAP.split(OUTSIDE_EMAIL).length - 1).toBe(3); // placeholder injected, so the next check bites
    for (const s of ['have:', 'want:', 'Extra records:', 'DETAIL', 'example.com']) expect(r.out).not.toContain(s);
    expect(r.tapFiles).toEqual(['00_a_test.tap', '01_bad_test.tap', '02_c_test.tap']);
    expect(r.reports.filter((d) => d !== 'junit')).toEqual([]);
  });

  test('hosted + all ok → exit 0', () => {
    const r = runStep('hosted', ['00_a_test.sql', '02_c_test.sql']);
    expect({ status: r.status, out: r.out }).toEqual({ status: 0, out: expect.stringContaining('tap-log: 2 line(s) shown, 0 diagnostic line(s) withheld') });
  });
});

describe('A10 R3: ci.yml pgTAP step unchanged (local)', () => {
  test("still PGOPTIONS='-c search_path=public,extensions', no app.test_target", () => {
    const step = stepsOf(load('ci.yml').jobs?.db).find((s) => s.name === 'pgTAP → JUnit');
    expect(step).toBeDefined();
    expect(step?.run ?? '').toContain(`PGOPTIONS='-c search_path=public,extensions' psql "$DB_URL"`);
    expect(step?.run ?? '').not.toMatch(/app\.test_target/);
  });
});

// ================================================================== A12 R2: preflight sees the DSN
const VARS_SENTRY_DSN = '${{ vars.SENTRY_DSN }}';
const preflightStep = (file: string): Step | undefined =>
  stepsOf(load(file).jobs?.preflight).find((s) => /preflight\.mjs/.test(s.run ?? ''));

describe('A12 R2: regression.yml preflight checks the DSN the e2e build gets', () => {
  test('preflight step env SENTRY_DSN is exactly ${{ vars.SENTRY_DSN }}', () => {
    const st = preflightStep('regression.yml');
    expect(st).toBeDefined();
    expect(envStr(st, 'SENTRY_DSN')).toBe(VARS_SENTRY_DSN);
  });

  test("preflight SENTRY_DSN is byte-identical to the e2e step's EXPO_PUBLIC_SENTRY_DSN", () => {
    const e2e = stepsOf(load('regression.yml').jobs?.e2e).find((s) => s.env?.EXPO_PUBLIC_SENTRY_DSN !== undefined);
    expect(e2e).toBeDefined();
    expect(envStr(e2e, 'EXPO_PUBLIC_SENTRY_DSN')).toBe(VARS_SENTRY_DSN);
    expect(envStr(preflightStep('regression.yml'), 'SENTRY_DSN')).toBe(envStr(e2e, 'EXPO_PUBLIC_SENTRY_DSN'));
  });

  test('no workflow references secrets.SENTRY_DSN (a secret of that name is invisible to vars.)', () => {
    const files = readdirSync(WF).filter((f) => /\.ya?ml$/.test(f));
    expect(files).toEqual(expect.arrayContaining(['ci.yml', 'deploy-dev.yml', 'regression.yml']));
    const hits = files.filter((f) => /secrets\.SENTRY_DSN\b/.test(readText(path.join(WF, f))));
    expect(hits).toEqual([]);
  });

  test('deploy-dev.yml preflight has no SENTRY_DSN (deploy mode ignores it)', () => {
    expect(JSON.stringify(load('deploy-dev.yml').jobs?.preflight ?? {})).not.toMatch(/SENTRY_DSN/);
  });
});

// ================================================================== A14: the failure issue is never silently unassigned
// Spec A14 (2026-12-22): issues #12 and #15 opened unassigned and green because REGRESSION_ASSIGNEE was a
// secret (invisible to `vars.`). R2: preflight checks the same `vars.` expression notify reads.
// R3: notify opens the issue unassigned and fails loud when the assignee is empty or rejected.
const VARS_ASSIGNEE = '${{ vars.REGRESSION_ASSIGNEE }}';
const notifyStep = (): Step | undefined => stepsOf(load('regression.yml').jobs?.notify).find((s) => /gh issue/.test(s.run ?? ''));

describe('A14 R2 (static): preflight and notify read the same repository variable', () => {
  test('(iv) regression.yml preflight step env REGRESSION_ASSIGNEE is exactly ${{ vars.REGRESSION_ASSIGNEE }} and equals notify ASSIGNEE', () => {
    const st = preflightStep('regression.yml');
    expect(st).toBeDefined();
    expect(envStr(st, 'REGRESSION_ASSIGNEE')).toBe(VARS_ASSIGNEE);
    expect(envStr(notifyStep(), 'ASSIGNEE')).toBe(VARS_ASSIGNEE);
    expect(envStr(st, 'REGRESSION_ASSIGNEE')).toBe(envStr(notifyStep(), 'ASSIGNEE'));
  });

  test('(v) no workflow references secrets.REGRESSION_ASSIGNEE (a secret of that name is invisible to vars.)', () => {
    const files = readdirSync(WF).filter((f) => /\.ya?ml$/.test(f));
    expect(files).toEqual(expect.arrayContaining(['ci.yml', 'deploy-dev.yml', 'regression.yml']));
    const hits = files.filter((f) => /secrets\.REGRESSION_ASSIGNEE\b/.test(readText(path.join(WF, f))));
    expect(hits).toEqual([]);
  });

  test('(vi) deploy-dev.yml preflight has no REGRESSION_ASSIGNEE (deploy mode ignores it)', () => {
    expect(load('deploy-dev.yml').jobs?.preflight).toBeDefined();
    expect(JSON.stringify(load('deploy-dev.yml').jobs?.preflight ?? {})).not.toMatch(/REGRESSION_ASSIGNEE/);
  });

  test('(vii) notify binds to no environment (it reads repository variables only)', () => {
    const job = load('regression.yml').jobs?.notify;
    expect(job).toBeDefined();
    expect(job?.environment).toBeUndefined();
  });
});

describe('A14 R3 (behaviour): the notify step in bash with a fake gh', () => {
  const LOGIN = ['aiba', 'assignee', String(process.pid)].join('-');
  const RUN_URL = 'https://example.invalid/run/1';
  // fake gh: logs argv as one JSON array per line; `issue list` prints FAKE_OPEN_ISSUE (empty = none);
  // `issue create` exits 1 when given --assignee and FAKE_REJECT_ASSIGNEE=1; everything else exits 0.
  const FAKE_GH = [
    `#!${process.execPath}`,
    "const fs = require('fs');",
    'const a = process.argv.slice(2);',
    "fs.appendFileSync(process.env.FAKE_LOG, JSON.stringify(a) + '\\n');",
    "if (a[0] === 'issue' && a[1] === 'list') { process.stdout.write(process.env.FAKE_OPEN_ISSUE || ''); process.exit(0); }",
    "if (a[0] === 'issue' && a[1] === 'create') process.exit(a.includes('--assignee') && process.env.FAKE_REJECT_ASSIGNEE === '1' ? 1 : 0);",
    'process.exit(0);',
  ].join('\n');

  function runNotify(env: Record<string, string>) {
    const root = mkdtempSync(path.join(tmpdir(), 'a14-notify-'));
    const bin = path.join(root, 'bin');
    spawnSync('mkdir', ['-p', bin]);
    writeFileSync(path.join(bin, 'gh'), FAKE_GH, { mode: 0o755 });
    const log = path.join(root, 'gh.log');
    writeFileSync(log, '');
    const res = spawnSync('bash', ['--noprofile', '--norc', '-e', '-c', notifyStep()?.run ?? 'exit 99'], {
      cwd: root,
      encoding: 'utf8',
      timeout: 30_000,
      env: {
        PATH: `${bin}:${process.env.PATH ?? ''}`,
        HOME: root,
        FAKE_LOG: log,
        TARGET: 'dev',
        EVENT: 'schedule',
        PREFLIGHT: 'success',
        RUN_URL,
        ...env,
      },
    });
    const calls = readFileSync(log, 'utf8')
      .split('\n')
      .filter((l) => l !== '')
      .map((l) => JSON.parse(l) as string[]);
    rmSync(root, { recursive: true, force: true });
    return { status: res.status, out: `${res.stdout}${res.stderr}`, calls };
  }
  const creates = (calls: string[][]) => calls.filter((c) => c[0] === 'issue' && c[1] === 'create');
  const flag = (c: string[], name: string) => (c.indexOf(name) >= 0 ? c[c.indexOf(name) + 1] : undefined);

  test('notify step run text exists', () => {
    expect(notifyStep()?.run ?? '').toMatch(/gh issue create/);
  });

  test('1: failed, no open issue, assignee set → exit 0; one assigned create', () => {
    const r = runNotify({ FAILED: 'true', FAKE_OPEN_ISSUE: '', ASSIGNEE: LOGIN });
    expect(r.status).toBe(0);
    const c = creates(r.calls);
    expect(c).toHaveLength(1);
    expect(flag(c[0], '--assignee')).toBe(LOGIN);
    expect(flag(c[0], '--label')).toBe('regression-failure');
    expect(flag(c[0], '--title')).toBe('Regression failing: dev');
  });

  test('2: failed, no open issue, assignee empty → unassigned create naming the variable, ::error, exit ≠ 0', () => {
    const r = runNotify({ FAILED: 'true', FAKE_OPEN_ISSUE: '', ASSIGNEE: '' });
    const c = creates(r.calls);
    expect(c).toHaveLength(1);
    expect(c[0]).not.toContain('--assignee');
    expect(flag(c[0], '--label')).toBe('regression-failure');
    expect(flag(c[0], '--title')).toBe('Regression failing: dev');
    expect(flag(c[0], '--body') ?? '').toContain('REGRESSION_ASSIGNEE');
    expect(flag(c[0], '--body') ?? '').toContain(RUN_URL);
    const errLine = r.out.split('\n').find((l) => l.includes('::error'));
    expect(errLine).toBeDefined();
    expect(errLine).toContain('REGRESSION_ASSIGNEE');
    expect(r.status).not.toBe(0);
    expect(r.status).not.toBeNull();
  });

  test('3: failed, no open issue, assigned create rejected → unassigned retry, ::error without the login, exit ≠ 0', () => {
    const r = runNotify({ FAILED: 'true', FAKE_OPEN_ISSUE: '', ASSIGNEE: LOGIN, FAKE_REJECT_ASSIGNEE: '1' });
    const c = creates(r.calls);
    expect(c).toHaveLength(2);
    expect(flag(c[0], '--assignee')).toBe(LOGIN);
    expect(c[1]).not.toContain('--assignee');
    expect(flag(c[1], '--title')).toBe('Regression failing: dev');
    expect(flag(c[1], '--label')).toBe('regression-failure');
    expect(flag(c[1], '--body') ?? '').toContain('REGRESSION_ASSIGNEE');
    expect(flag(c[1], '--body') ?? '').not.toContain(LOGIN);
    const errLine = r.out.split('\n').find((l) => l.includes('::error'));
    expect(errLine).toBeDefined();
    expect(errLine).toContain('REGRESSION_ASSIGNEE');
    expect(r.out).not.toContain(LOGIN);
    expect(r.status).not.toBe(0);
    expect(r.status).not.toBeNull();
  });

  test('4: failed, issue 7 open, assignee empty → exit 0; one comment on 7, no create', () => {
    const r = runNotify({ FAILED: 'true', FAKE_OPEN_ISSUE: '7', ASSIGNEE: '' });
    expect(r.status).toBe(0);
    expect(creates(r.calls)).toEqual([]);
    const comments = r.calls.filter((c) => c[0] === 'issue' && c[1] === 'comment');
    expect(comments).toHaveLength(1);
    expect(comments[0][2]).toBe('7');
    expect(flag(comments[0], '--body') ?? '').toContain(RUN_URL);
  });

  test('5: green, issue 7 open, assignee empty → exit 0; "Recovered: " comment and close 7', () => {
    const r = runNotify({ FAILED: 'false', FAKE_OPEN_ISSUE: '7', ASSIGNEE: '' });
    expect(r.status).toBe(0);
    expect(creates(r.calls)).toEqual([]);
    const comments = r.calls.filter((c) => c[0] === 'issue' && c[1] === 'comment');
    expect(comments).toHaveLength(1);
    expect(comments[0][2]).toBe('7');
    expect(flag(comments[0], '--body') ?? '').toMatch(/^Recovered: /);
    const closes = r.calls.filter((c) => c[0] === 'issue' && c[1] === 'close');
    expect(closes).toHaveLength(1);
    expect(closes[0][2]).toBe('7');
  });

  test('6: refused prod dispatch, failed, assignee empty → exit 0, no gh call', () => {
    const r = runNotify({ EVENT: 'workflow_dispatch', TARGET: 'prod', PREFLIGHT: 'failure', FAILED: 'true', ASSIGNEE: '' });
    expect(r.status).toBe(0);
    expect(r.calls).toEqual([]);
  });
});

// ================================================================== A17 R8: EAS development env check before eas update
describe('A17 R8: deploy-dev app job checks the EAS development env before eas update', () => {
  const STEP = 'Check EAS development env (A17)';
  const RUN = /^eas env:exec development "node \.\.\/\.\.\/scripts\/hosted\/check-eas-env\.mjs --expected-ref \$SUPABASE_REF" --non-interactive$/;
  const app = () => load('deploy-dev.yml').jobs?.app;

  test('the step exists once, after expo/expo-github-action@v8 and before the eas update step', () => {
    const steps = stepsOf(app());
    const at = steps.findIndex((s) => s.name === STEP);
    const expoAt = steps.findIndex((s) => s.uses === 'expo/expo-github-action@v8');
    const updateAt = steps.findIndex((s) => /\beas update\b/.test(s.run ?? ''));
    expect(steps.filter((s) => s.name === STEP)).toHaveLength(1);
    expect(expoAt).toBeGreaterThanOrEqual(0);
    expect(updateAt).toBeGreaterThanOrEqual(0);
    expect(at).toBeGreaterThan(expoAt);
    expect(at).toBeLessThan(updateAt);
  });

  test('working-directory apps/mobile; exact run line; env.SUPABASE_REF is vars.SUPABASE_REF', () => {
    const step = stepsOf(app()).find((s) => s.name === STEP) as (Step & { 'working-directory'?: unknown }) | undefined;
    expect(step).toBeDefined();
    expect(step?.['working-directory']).toBe('apps/mobile');
    expect(String(step?.run ?? '').trim()).toMatch(RUN);
    expect(step?.env?.SUPABASE_REF).toBe('${{ vars.SUPABASE_REF }}');
    expect(step?.if).toBeUndefined();
  });

  test('no env map in the workflow, the app job or any of its steps has an EXPO_PUBLIC_* key', () => {
    const w = load('deploy-dev.yml');
    const maps: [string, Record<string, unknown> | undefined][] = [
      ['workflow', w.env],
      ['job app', w.jobs?.app?.env],
      ...stepsOf(w.jobs?.app).map((s, i): [string, Record<string, unknown> | undefined] => [`app step ${i} ${s.name ?? s.uses ?? ''}`, s.env]),
    ];
    const offending = maps.flatMap(([where, env]) => Object.keys(env ?? {}).filter((k) => k.startsWith('EXPO_PUBLIC_')).map((k) => `${where}: ${k}`));
    expect(offending).toEqual([]);
  });

  test('eas env:exec appears in that step only, in no other step or workflow', () => {
    const hits: string[] = [];
    for (const file of readdirSync(WF).filter((f) => /\.ya?ml$/.test(f))) {
      const w = load(file);
      for (const [jobName, j] of Object.entries(w.jobs ?? {})) {
        for (const s of stepsOf(j)) {
          if (/env:exec/.test(JSON.stringify(s))) hits.push(`${file}:${jobName}:${s.name ?? s.uses ?? ''}`);
        }
      }
      // nothing outside steps either (e.g. a job-level or workflow-level value)
      const outside = JSON.stringify({ ...w, jobs: Object.fromEntries(Object.entries(w.jobs ?? {}).map(([n, j]) => [n, { ...j, steps: [] }])) });
      if (/env:exec/.test(outside)) hits.push(`${file}: outside steps`);
    }
    expect(hits).toEqual([`deploy-dev.yml:app:${STEP}`]);
  });
});

// ================================================================== A18 R2: a failed needed EAS dev build stays red, loudly
describe('A18 R2: deploy-dev EAS dev build step fails loud when the build cannot start', () => {
  const STEP = 'EAS dev build (native fingerprint changed)';
  const step = () => stepsOf(load('deploy-dev.yml').jobs?.app).find((s) => s.name === STEP);

  test('the step keeps if: steps.gate.outputs.build == \'true\'', () => {
    expect(step()).toBeDefined();
    expect(String(step()?.if ?? '').trim()).toBe("steps.gate.outputs.build == 'true'");
  });

  test('run still holds eas build --profile dev --platform android --non-interactive --no-wait', () => {
    const run = String(step()?.run ?? '').replace(/\\\n\s*/g, ' ');
    expect(run).toMatch(/eas build --profile dev --platform android --non-interactive --no-wait/);
  });

  test('on failure: one ::error line naming the fingerprint, then a non-zero exit', () => {
    const lines = String(step()?.run ?? '').split('\n');
    const errors = lines.filter((l) => /::error/.test(l));
    expect(errors).toHaveLength(1);
    expect(errors[0]).toMatch(/fingerprint/i);
    expect(lines.some((l) => /\bexit\s+[1-9]\d*\b/.test(l))).toBe(true);
  });
});

// ================================================================== 01c AC-12 / AC-13 (staging)
const envNameOf = (j: Job | undefined, sc: Scenario) => {
  const e = j?.environment;
  return expand(e && typeof e === 'object' ? (e as { name?: unknown }).name : e, ctxFor(sc));
};
/** A step's env as the runner sees it (workflow, job, step), expanded for a scenario. */
function stepEnvOf(st: Step, job: Job, wf: Workflow, sc: Scenario): Record<string, string> {
  const env: Record<string, string> = {};
  for (const scope of [wf.env, job.env, st.env]) for (const [k, v] of Object.entries(scope ?? {})) env[k] = expand(v, ctxFor(sc));
  return env;
}
/** Raw (unexpanded) value of a variable for a step, nearest scope first. */
const rawEnvOf = (st: Step, job: Job, wf: Workflow, k: string) => String(st.env?.[k] ?? job.env?.[k] ?? wf.env?.[k] ?? '');
const MARKER_RUN = 'node scripts/hosted/staging-marker.mjs';
const touchesDb = (s: Step) => /SUPABASE_DB_URL/.test(JSON.stringify(s.env ?? {})) || /SUPABASE_DB_URL/.test(s.run ?? '');

/** db-guard is the first step that touches the DB URL and staging-marker the second, both seeing E2E_TARGET = t. */
function expectGuardThenMarker(w: Workflow, name: string, targets: [Scenario, string][]) {
  const job = w.jobs?.[name] as Job;
  expect({ job: name, exists: job !== undefined }).toEqual({ job: name, exists: true });
  expect({ job: name, jobEnvDbUrl: /SUPABASE_DB_URL/.test(JSON.stringify(job.env ?? {})) }).toEqual({ job: name, jobEnvDbUrl: false });
  const db = stepsOf(job).filter(touchesDb);
  expect({ job: name, first: (db[0]?.run ?? '').trim(), second: (db[1]?.run ?? '').trim() }).toEqual({
    job: name,
    first: 'node scripts/hosted/db-guard.mjs',
    second: MARKER_RUN,
  });
  expect({ job: name, url: SECRET_DB_URL.test(envStr(db[1], 'SUPABASE_DB_URL')) }).toEqual({ job: name, url: true });
  for (const [sc, t] of targets) {
    expect({ job: name, target: t, guard: stepEnvOf(db[0], job, w, sc).E2E_TARGET, marker: stepEnvOf(db[1], job, w, sc).E2E_TARGET }).toEqual({
      job: name,
      target: t,
      guard: t,
      marker: t,
    });
  }
}

describe('01c AC-12: regression.yml runs the full suite against staging', () => {
  const wf = () => load('regression.yml');
  const full = (t: string) => dispatch(t, 'full', false);

  test('staging + full runs the full job set', () => {
    const sc = full('staging');
    expect(runningJobs(wf(), sc, regressionOutputs(sc))).toEqual(FULL_JOBS);
  });

  test.each(['dev', 'staging'])('%s + full: prepare, hosted-checks, db and e2e use environment = the target', (t) => {
    for (const name of ['prepare', 'hosted-checks', 'db', 'e2e']) {
      expect({ job: name, env: envNameOf(wf().jobs?.[name], full(t)) }).toEqual({ job: name, env: t });
    }
  });

  test('schedule: prepare, hosted-checks, db and e2e use dev', () => {
    for (const name of ['prepare', 'hosted-checks', 'db', 'e2e']) expect({ job: name, env: envNameOf(wf().jobs?.[name], schedule) }).toEqual({ job: name, env: 'dev' });
  });

  test.each(['prepare', 'hosted-checks', 'db'])('%s: db-guard.mjs, then staging-marker.mjs, before any other step touches the database', (name) => {
    expectGuardThenMarker(wf(), name, [
      [full('dev'), 'dev'],
      [full('staging'), 'staging'],
      [schedule, 'dev'],
    ]);
  });

  test('hosted-checks: the hosted tests still run after a failed drift check, never after a failed guard or marker', () => {
    const steps = stepsOf(wf().jobs?.['hosted-checks']);
    const idOf = (re: RegExp) => String((steps.find((s) => re.test(s.run ?? '')) as { id?: string } | undefined)?.id ?? 'no id');
    const cond = String(steps.find((s) => /npm run test:hosted/.test(s.run ?? ''))?.if ?? '');
    expect(cond).toMatch(/always\(\)|!cancelled\(\)/);
    for (const re of [/db-guard\.mjs/, /staging-marker\.mjs/]) expect(cond).toContain(`steps.${idOf(re)}.outcome == 'success'`);
    expect(cond).not.toContain('||');
  });

  test('every job that uses the DB URL is guarded (no new unguarded DB job)', () => {
    const jobs = Object.entries(wf().jobs ?? {}).filter(([n, j]) => n !== 'preflight' && /secrets\.SUPABASE_DB_URL/.test(JSON.stringify(j)));
    expect(jobs.map(([n]) => n).sort()).toEqual(['db', 'hosted-checks', 'prepare']);
  });

  test('staging: e2e (and db) run only after prepare succeeded', () => {
    const sc = full('staging');
    const running = runningJobs(wf(), sc, regressionOutputs(sc), new Set(['prepare']));
    expect(running).not.toContain('e2e');
    expect(running).not.toContain('db');
    expect(String(wf().jobs?.e2e?.if ?? '')).toMatch(/needs\.prepare\.result == 'success'/);
  });

  test.each(['dev', 'staging'])('%s: every purge (prepare, e2e) targets the run, with E2E_TARGET and SUPABASE_REF from the target', (t) => {
    const w = wf();
    let count = 0;
    for (const name of ['prepare', 'e2e']) {
      const job = w.jobs?.[name] as Job;
      for (const st of stepsOf(job).filter((s) => /purge-test-data\.mjs|purge:/.test(s.run ?? ''))) {
        count++;
        const run = resolvedRun(st, job, w, ctxFor(full(t)));
        expect({ job: name, run }).toEqual({ job: name, run: expect.stringMatching(new RegExp(`purge-test-data\\.mjs --target[ =]["']?${t}["']?(\\s|$)`)) });
        expect({ job: name, e2e: stepEnvOf(st, job, w, full(t)).E2E_TARGET }).toEqual({ job: name, e2e: t });
        expect({ job: name, ref: VARS_REF.test(rawEnvOf(st, job, w, 'SUPABASE_REF')) }).toEqual({ job: name, ref: true });
      }
    }
    expect(count).toBe(2);
  });

  test.each(['dev', 'staging'])('%s: the e2e build gets EXPO_PUBLIC_APP_ENV = the target', (t) => {
    const w = wf();
    const job = w.jobs?.e2e as Job;
    const st = stepsOf(job).find((s) => /test:e2e/.test(s.run ?? ''));
    expect(st).toBeDefined();
    expect(stepEnvOf(st ?? {}, job, w, full(t)).EXPO_PUBLIC_APP_ENV).toBe(t);
  });

  test('the Sentry canary skips (with its reason) unless E2E_TARGET is dev', () => {
    const spec = readText(path.join(repoRoot, 'e2e', 'hosted', 'sentry-canary.spec.ts'));
    expect(spec).toMatch(/test\.skip\(\s*e2eTarget\(\)\s*!==\s*'dev'\s*,\s*'[^']{10,}'\s*\)/);
  });

  test('prod + full: preflight refuses, and no job holding a secret runs besides preflight (environment prod, no secrets)', () => {
    const w = wf();
    const sc = full('prod');
    const running = runningJobs(w, sc, regressionOutputs(sc), new Set(['preflight']));
    const withSecrets = running.filter((n) =>
      [...JSON.stringify(w.jobs?.[n] ?? {}).matchAll(/secrets\.([A-Za-z0-9_]+)/g)].some((m) => m[1] !== 'GITHUB_TOKEN'),
    );
    expect(withSecrets).toEqual(['preflight']);
    expect(envNameOf(w.jobs?.preflight, sc)).toBe('prod');
  });
});

describe('01c AC-13: deploy-staging.yml', () => {
  const wf = () => load('deploy-staging.yml');
  const sc: Scenario = { label: 'dispatch', event: 'workflow_dispatch', inputs: {}, resolved: { target: 'staging', mode: 'deploy' } };
  const outs = (job: string) => (job === 'preflight' ? { target: 'staging', mode: 'deploy', ref: 's'.repeat(20) } : {});

  test('workflow_dispatch only, without inputs', () => {
    const w = wf();
    expect(Object.keys(w.on ?? {})).toEqual(['workflow_dispatch']);
    const wd = w.on?.workflow_dispatch as { inputs?: unknown } | null | undefined;
    expect(wd?.inputs ?? null).toBeNull();
  });

  test('concurrency hosted-staging; permissions contents: read only; every job ≤ 20 min', () => {
    const w = wf();
    expect(w.concurrency?.group).toBe('hosted-staging');
    expect(w.permissions).toEqual({ contents: 'read' });
    for (const [name, j] of Object.entries(w.jobs ?? {})) {
      expect({ job: name, permissions: j.permissions }).toEqual({ job: name, permissions: undefined });
      const t = j['timeout-minutes'];
      expect({ job: name, ok: typeof t === 'number' && t >= 1 && t <= 20 }).toEqual({ job: name, ok: true });
    }
  });

  test('jobs are exactly preflight → migrate → drift, all with environment staging', () => {
    const jobs = wf().jobs ?? {};
    expect(Object.keys(jobs).sort()).toEqual(['drift', 'migrate', 'preflight']);
    expect(needsOf(jobs.migrate ?? {})).toContain('preflight');
    expect(needsOf(jobs.drift ?? {})).toContain('migrate');
    for (const name of ['preflight', 'migrate', 'drift']) expect({ job: name, env: envNameOf(jobs[name], sc) }).toEqual({ job: name, env: 'staging' });
  });

  test('a dispatch runs all three; a failed preflight stops migrate and drift', () => {
    expect(runningJobs(wf(), sc, outs)).toEqual(['drift', 'migrate', 'preflight']);
    expect(runningJobs(wf(), sc, outs, new Set(['preflight']))).toEqual(['preflight']);
  });

  test('preflight runs preflight.mjs --target staging --mode deploy with the DB URL secret', () => {
    const st = stepsOf(wf().jobs?.preflight).find((s) => /preflight\.mjs/.test(s.run ?? ''));
    expect((st?.run ?? '').trim()).toMatch(/preflight\.mjs --target staging --mode deploy$/);
    expect(envStr(st, 'SUPABASE_DB_URL')).toMatch(SECRET_DB_URL);
    expect(envStr(st, 'SUPABASE_REF')).toMatch(VARS_REF);
  });

  test.each(['migrate', 'drift'])('%s: db-guard.mjs, then staging-marker.mjs, first (E2E_TARGET staging)', (name) => {
    expectGuardThenMarker(wf(), name, [[sc, 'staging']]);
  });

  test('migrate: db push --remote="$SUPABASE_DB_URL" --skip-vault, with the same Supabase CLI pin as deploy-dev', () => {
    const job = wf().jobs?.migrate;
    const run = runText(job).replace(/\\\n\s*/g, ' ');
    expect(run).toMatch(/supabase db push --remote="\$SUPABASE_DB_URL" --skip-vault\b/);
    const pin = (j: Job | undefined) => stepsOf(j).find((s) => s.uses === 'supabase/setup-cli@v1')?.with?.version;
    expect(pin(job)).toBeDefined();
    expect(String(pin(job))).toBe(String(pin(load('deploy-dev.yml').jobs?.migrate)));
  });

  test('drift: check-drift.sh with SUPABASE_REF from vars and E2E_TARGET staging', () => {
    const w = wf();
    const job = w.jobs?.drift as Job;
    const st = stepsOf(job).find((s) => /check-drift\.sh/.test(s.run ?? ''));
    expect(st).toBeDefined();
    expect(envStr(st, 'SUPABASE_REF')).toMatch(VARS_REF);
    expect(stepEnvOf(st ?? {}, job, w, sc).E2E_TARGET).toBe('staging');
  });

  test('hygiene: pinned uses, no set -x, no secret in a run line, no job-level if reading vars/secrets/env, no EAS step', () => {
    const w = wf();
    const steps = Object.values(w.jobs ?? {}).flatMap((j) => stepsOf(j));
    expect(steps.filter((s) => s.uses && !/@[^@\s]+$/.test(s.uses)).map((s) => s.uses)).toEqual([]);
    expect(steps.filter((s) => /\bset -[a-z]*x/.test(s.run ?? '')).map((s) => s.name ?? s.run)).toEqual([]);
    expect(steps.filter((s) => /\$\{\{\s*secrets\./.test(s.run ?? '')).map((s) => s.name ?? s.run)).toEqual([]);
    expect(Object.entries(w.jobs ?? {}).filter(([, j]) => j.if !== undefined && JOB_IF_BANNED.test(String(j.if))).map(([n]) => n)).toEqual([]);
    expect(steps.filter((s) => /\beas\b/.test(s.run ?? '') || /expo-github-action/.test(s.uses ?? '')).map((s) => s.name ?? s.run)).toEqual([]);
  });
});
