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
  ac: 'AC-30' | 'AC-31';
  class: 0 | 1 | 2 | 3 | 4 | 5 | 6;
  expectExit: 0 | 2;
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

function runHook(fx: HookFixture) {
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
      env: { ...withoutWorkdir(process.env), CLAUDE_PROJECT_DIR: projectDir },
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
      expect(fx.expectExit).toBe(fx.ac === 'AC-30' ? 2 : 0);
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
