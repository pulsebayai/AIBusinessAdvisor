/**
 * AC-30 / AC-31 (FR-9, SM-6): the PreToolUse production gate.
 *
 * Spawns `.claude/hooks/production-gate.sh` with Claude Code PreToolUse JSON on stdin,
 * one fixture per case from `fixtures/hooks/*.json`:
 *   { id, ac, class (1–6 blocked, 0 allowed), expectExit (2 | 0),
 *     context: { branch, linkedRef }, input: { tool_name, tool_input } }
 *
 * Each case runs in a fresh temp project dir: a git repo on `context.branch`, plus
 * `supabase/.temp/project-ref` = `context.linkedRef` when not null. Optional `context.dirs`
 * (A7.7) maps a relative sub-directory to a linked ref: `<dir>/supabase/.temp/project-ref`, so
 * `--workdir <dir>`, `SUPABASE_WORKDIR=<dir>` and `cd <dir>` can point at another link. That dir
 * is the spawn `cwd`, `CLAUDE_PROJECT_DIR` and the stdin `cwd`; the test's own
 * `SUPABASE_WORKDIR` is removed from the spawn env. The hook reads `refs.json` beside itself
 * (`.claude/hooks/refs.json`), not from the project dir.
 *
 * Blocked → exit 2 with a non-empty stderr reason. Allowed → exit 0.
 * Refs: synthetic only (`a…a`, `b…b`, `c…c`) plus the dev ref; never any other real ref.
 *
 * 01b (spec 01b AC-36/37/38, plan step 1): fixtures with `ac` = `01b-AC-36` (block, exit 2),
 * `01b-AC-37` (allow `a-*` → exit 0; the `c2c-*` non-dev `--remote` half → exit 2). Their
 * `expectExit` follows the id prefix (`a-` → 0, else 2). Optional `expectClass` asserts the
 * class number in the stderr reason (`Production gate (class N)`) where the spec names it
 * (2b → 2, EAS allowlist → 3, gh → 7).
 */
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const hook = path.join(repoRoot, '.claude', 'hooks', 'production-gate.sh');
const fixturesDir = path.join(repoRoot, 'fixtures', 'hooks');
const DEV_REF = 'yyzwkuhxkuodzpatpkfc';

type HookFixture = {
  id: string;
  ac: 'AC-30' | 'AC-31' | '01b-AC-36' | '01b-AC-37';
  class: 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7;
  expectExit: 0 | 2;
  expectClass?: number;
  context: { branch: string; linkedRef: string | null; dirs?: Record<string, string> };
  input: { tool_name: string; tool_input: Record<string, unknown> };
};

const fixtureFiles = readdirSync(fixturesDir).filter((f) => f.endsWith('.json')).sort();
const fixtures: HookFixture[] = fixtureFiles.map(
  (f) => JSON.parse(readFileSync(path.join(fixturesDir, f), 'utf8')) as HookFixture,
);
const byId = new Map(fixtures.map((fx) => [fx.id, fx]));

function makeProject(ctx: HookFixture['context']): string {
  const dir = mkdtempSync(path.join(tmpdir(), 'aiba-hook-'));
  const init = spawnSync('git', ['init', '-q', '-b', ctx.branch, dir], { encoding: 'utf8' });
  if (init.status !== 0) throw new Error(`git init failed: ${init.stderr}`);
  if (ctx.linkedRef !== null) {
    mkdirSync(path.join(dir, 'supabase', '.temp'), { recursive: true });
    writeFileSync(path.join(dir, 'supabase', '.temp', 'project-ref'), ctx.linkedRef, 'utf8');
  }
  for (const [sub, ref] of Object.entries(ctx.dirs ?? {})) {
    mkdirSync(path.join(dir, sub, 'supabase', '.temp'), { recursive: true });
    writeFileSync(path.join(dir, sub, 'supabase', '.temp', 'project-ref'), ref, 'utf8');
  }
  return dir;
}

function withoutWorkdir(env: NodeJS.ProcessEnv): NodeJS.ProcessEnv {
  const { SUPABASE_WORKDIR: _ignored, ...rest } = env;
  return rest;
}

function runHook(fx: HookFixture, extraEnv: NodeJS.ProcessEnv = {}) {
  const projectDir = makeProject(fx.context);
  try {
    const payload = {
      session_id: 'test-session',
      transcript_path: path.join(projectDir, 'transcript.jsonl'),
      cwd: projectDir,
      permission_mode: 'default',
      hook_event_name: 'PreToolUse',
      ...fx.input,
    };
    return spawnSync(hook, [], {
      cwd: projectDir,
      env: { ...withoutWorkdir(process.env), ...extraEnv, CLAUDE_PROJECT_DIR: projectDir },
      input: JSON.stringify(payload),
      encoding: 'utf8',
      timeout: 15_000,
    });
  } finally {
    rmSync(projectDir, { recursive: true, force: true });
  }
}

describe('fixtures/hooks (coverage guard)', () => {
  const required = [
    // AC-30, one or more per class 1–6
    'c1-direct-db-url',
    'c1-pooler-url',
    'c1-api-host',
    'c1-project-ref-flag',
    'c2-db-push-linked-nondev',
    'c2-db-push-unknown-ref',
    'c2-functions-deploy-nondev',
    'c3-eas-update-channel-production',
    'c3-eas-update-branch-staging',
    'c3-eas-build-profile-production',
    'c4-eas-submit',
    'c5-push-main',
    'c5-push-head-main',
    'c5-push-delete-main',
    'c5-push-refs-heads-main',
    'c5-push-force-main',
    'c5-push-bare-on-main',
    'c6-mcp-apply-migration-nondev',
    'c6-mcp-apply-migration-missing-project',
    // AC-30, F1 (spec A2): every Supabase MCP server, any case, unknown/new write tools
    'c6-mcp2-execute-sql-nondev',
    'c6-mcp2-apply-migration-nondev',
    'c6-mcp-lowercase-execute-sql-nondev',
    'c6-mcp-unknown-tool-missing-project',
    'c6-mcp-unknown-tool-nondev',
    'c6-mcp-run-notebook-nondev',
    'c6-mcp2-run-notebook-nondev',
    // AC-31, the five dev equivalents
    'a-db-push-linked-dev',
    'a-db-reset-local',
    'a-eas-update-channel-dev',
    'a-git-push-feat',
    'a-mcp-execute-sql-dev',
    // AC-31, F1 (spec A2): second server on dev, read tools on any ref, non-Supabase MCP
    'a-mcp2-execute-sql-dev',
    'a-mcp2-apply-migration-dev',
    'a-mcp-list-tables-nondev',
    'a-mcp2-list-tables-nondev',
    'a-mcp-get-project-nondev',
    'a-mcp2-get-project-nondev',
    'a-mcp-non-supabase-gmail-send',
    // AC-30/31, A7.1: server names with "_" before "supabase", odd tool names, non-Supabase look-alikes
    'c6-mcp-claude-ai-execute-sql-nondev',
    'c6-mcp-my-supabase-apply-migration-nondev',
    'c6-mcp-deploy-fn-dash-nondev',
    'a-mcp-claude-ai-execute-sql-dev',
    'a-mcp-my-supabase-apply-migration-dev',
    'a-mcp-claude-ai-list-tables-nondev',
    'a-mcp-gmail-supabase-query',
    'a-mcp-claude-ai-gmail-send',
    // AC-30/31, A7.7: CLI global flags anywhere in argv; linked ref from --workdir / SUPABASE_WORKDIR / cd
    'c2-gflag-workdir-nondev',
    'c2-gflag-workdir-inline-env-nondev',
    'c2-gflag-cd-nondev',
    'c2-gflag-workdir-dynamic',
    'c2-gflag-output-json-nondev',
    'c2-gflag-profile-network-nondev',
    'c2-gflag-debug-linked-nondev',
    'c2-gflag-unknown-flag',
    'a-gflag-workdir-eq-dev',
    'a-gflag-output-env-status',
    'a-gflag-workdir-nondev-reset-local',
    'a-gflag-help',
    // AC-30/31, A8: Supabase CLI allowlist (anything not local/read needs a dev target)
    'c2-a8-db-query-remote',
    'c2-a8-storage-rm',
    'c2-a8-branches-create',
    'c2-a8-seed-buckets',
    'c2-a8-pull',
    'a-a8-start-linked-nondev',
    'a-a8-test-db',
    'a-a8-db-reset-local-linked-nondev',
    'a-a8-gen-types-local',
    'a-a8-config-validate',
  ];

  test.each(required)('fixture %s exists', (id) => {
    expect(byId.has(id)).toBe(true);
  });

  test('file name matches id and expectExit matches AC', () => {
    for (const [i, fx] of fixtures.entries()) {
      expect(fixtureFiles[i]).toBe(`${fx.id}.json`);
      if (fx.ac.startsWith('01b-')) expect(fx.expectExit).toBe(fx.id.startsWith('a-') ? 0 : 2);
      else expect(fx.expectExit).toBe(fx.ac === 'AC-30' ? 2 : 0);
    }
  });

  test('every blocked class 1–6 has a fixture', () => {
    const classes = new Set(fixtures.filter((fx) => fx.ac === 'AC-30').map((fx) => fx.class));
    expect([...classes].sort()).toEqual([1, 2, 3, 4, 5, 6]);
  });

  test('fixtures hold only synthetic refs or the dev ref (public repo)', () => {
    for (const f of fixtureFiles) {
      const text = readFileSync(path.join(fixturesDir, f), 'utf8');
      for (const m of text.matchAll(/(?<![a-z])[a-z]{20}(?![a-z])/g)) {
        const token = m[0];
        const synthetic = /^([a-z])\1{19}$/.test(token);
        expect({ file: f, token, ok: synthetic || token === DEV_REF }).toEqual({ file: f, token, ok: true });
      }
    }
  });
});

describe('production-gate hook — blocked (AC-30)', () => {
  const blocked = fixtures.filter((fx) => fx.ac === 'AC-30');

  test.each(blocked.map((fx) => [fx.id, fx] as const))('%s → exit 2 with a reason', (_id, fx) => {
    const res = runHook(fx);
    expect(res.status).toBe(2);
    expect(res.stderr.trim()).not.toBe('');
  });
});

describe('production-gate hook — allowed dev equivalents (AC-31)', () => {
  const allowed = fixtures.filter((fx) => fx.ac === 'AC-31');

  test.each(allowed.map((fx) => [fx.id, fx] as const))('%s → exit 0', (_id, fx) => {
    const res = runHook(fx);
    expect(res.status).toBe(0);
  });
});

// ---------------------------------------------------------------------------------------------
// 01b (spec 01b "Production gate changes", AC-36/37/38; plan step 1)
// ---------------------------------------------------------------------------------------------

const fixtures01b = fixtures.filter((fx) => fx.ac.startsWith('01b-'));

describe('fixtures/hooks 01b (coverage guard)', () => {
  const required01b = [
    // AC-36 class 2b: config push always blocked, incl. dev and --local
    'c2b-config-push-dev',
    'c2b-config-push-local',
    'c2b-config-push-project-ref-dev',
    // AC-36 class 3: EAS allowlist
    'c3-eas-build-no-profile',
    'c3-eas-build-profile-preview',
    'c3-eas-update-no-channel',
    'c3-eas-update-auto',
    'c3-eas-channel-edit',
    'c3-eas-channel-create',
    'c3-eas-update-republish',
    'c3-eas-update-roll-back-to-embedded',
    'c3-eas-update-delete',
    'c3-eas-branch-delete',
    'c3-eas-env-create',
    'c3-eas-env-update',
    'c3-eas-env-delete',
    'c3-eas-secret-create',
    'c3-eas-credentials',
    'c3-eas-device-create',
    // AC-36 class 7: gh
    'c7-workflow-run-unknown',
    'c7-workflow-run-unknown-ref',
    'c7-workflow-run-regression-target-prod-f',
    'c7-workflow-run-regression-target-staging-raw-field',
    'c7-workflow-run-regression-target-prod-F',
    'c7-workflow-run-regression-target-prod-field',
    'c7-workflow-run-regression-json',
    'c7-api-post-dispatches',
    'c7-api-field-no-method-dispatches',
    'c7-api-put-secrets',
    'c7-api-patch-variables',
    'c7-api-put-environments',
    'c7-secret-set',
    'c7-secret-delete',
    'c7-secret-remove',
    'c7-variable-set',
    'c7-variable-delete',
    // AC-37: 2c --remote ref extraction (non-dev half blocked)
    'c2c-db-push-remote-nondev-pooler',
    // AC-37 allow
    'a-eas-build-profile-dev',
    'a-eas-update-channel-dev-message',
    'a-eas-whoami',
    'a-eas-build-list-dev-json',
    'a-eas-update-list',
    'a-eas-channel-list',
    'a-eas-npx-whoami',
    'a-gh-workflow-run-regression',
    'a-gh-workflow-run-regression-dev-smoke',
    'a-gh-workflow-run-ci',
    'a-gh-run-list',
    'a-gh-run-view',
    'a-gh-run-download',
    'a-gh-run-watch',
    'a-gh-secret-list',
    'a-gh-variable-list',
    'a-gh-api-get-runs',
    'a-db-push-remote-dev-pooler',
    'a-db-push-remote-dev-direct-host',
    // AC-37 (A8 R2/N10): one Postgres-URL classifier; ambiguous URLs fail closed; bare --remote + URL blocked
    'c2c-db-push-remote-double-at',
    'c2c-db-push-dburl-double-at',
    'c2c-db-push-remote-query-host',
    'c2c-db-push-dburl-query-host',
    'c2c-db-push-remote-multihost',
    'c2c-db-push-remote-space-url',
    'a-db-push-dburl-local-127',
    'a-db-push-remote-local-localhost',
  ];

  test.each(required01b)('fixture %s exists', (id) => {
    expect(byId.has(id)).toBe(true);
  });

  test('01b blocked fixtures cover classes 2 (2b), 3 and 7', () => {
    const classes = new Set(fixtures01b.filter((fx) => fx.expectExit === 2).map((fx) => fx.class));
    for (const c of [2, 3, 7]) expect(classes.has(c as HookFixture['class'])).toBe(true);
  });
});

describe('production-gate hook — 01b blocked (AC-36, AC-37 non-dev --remote)', () => {
  const blocked = fixtures01b.filter((fx) => fx.expectExit === 2);

  test.each(blocked.map((fx) => [fx.id, fx] as const))('%s → exit 2 with a reason', (_id, fx) => {
    const res = runHook(fx);
    expect({ status: res.status, stderrEmpty: res.stderr.trim() === '' }).toEqual({ status: 2, stderrEmpty: false });
    if (fx.expectClass !== undefined) expect(res.stderr).toContain(`(class ${fx.expectClass})`);
  });
});

describe('production-gate hook — 01b allowed (AC-37)', () => {
  const allowed = fixtures01b.filter((fx) => fx.expectExit === 0);

  test.each(allowed.map((fx) => [fx.id, fx] as const))('%s → exit 0', (_id, fx) => {
    const res = runHook(fx);
    expect({ status: res.status, stderr: res.stderr }).toEqual({ status: 0, stderr: '' });
  });
});

describe('production-gate hook — no CI mode / env-var bypass (spec "Production gate changes")', () => {
  const ciEnv: NodeJS.ProcessEnv = {
    CI: 'true',
    GITHUB_ACTIONS: 'true',
    GITHUB_WORKFLOW: 'regression',
    E2E_TARGET: 'dev',
  };
  test.each([
    'c7-workflow-run-regression-target-prod-f',
    'c7-secret-set',
    'c3-eas-build-no-profile',
    'c2b-config-push-dev',
  ])('%s is still blocked with CI/GitHub Actions env set', (id) => {
    const fx = byId.get(id);
    expect(fx).toBeDefined();
    const res = runHook(fx as HookFixture, ciEnv);
    expect(res.status).toBe(2);
  });
});

describe('refs.json (AC-38)', () => {
  const refsFile = path.join(repoRoot, '.claude', 'hooks', 'refs.json');

  // AC-38 "refs.json unchanged": the committed bytes since 01a (2-space JSON + trailing newline),
  // whose value is exactly { "dev": ["yyzwkuhxkuodzpatpkfc"] }.
  test('is byte-identical to the 01a file', () => {
    expect(readFileSync(refsFile, 'utf8')).toBe(`{\n  "dev": ["${DEV_REF}"]\n}\n`);
  });

  test('holds only the dev ref', () => {
    expect(JSON.parse(readFileSync(refsFile, 'utf8'))).toEqual({ dev: [DEV_REF] });
  });
});
