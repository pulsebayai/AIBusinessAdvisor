/**
 * AC-32 (FR-9): governance config.
 * `.claude/settings.json` sets the model and wires the production gate for Bash and
 * all MCP tools (`mcp__.*`, spec A2); 7 role agents on claude-opus-5-5 with the agreed tool limits;
 * builder/tester prompts carry the test-path boundary; REVIEW.md and the release
 * template exist. Every file is asserted with existsSync before it is parsed, so a
 * missing file fails on that line, not on a parse error.
 */
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';

const repoRoot = path.resolve(__dirname, '..', '..');
const rel = (p: string) => path.join(repoRoot, p);
const MODEL = 'claude-opus-5-5';
const DEV_REF = 'yyzwkuhxkuodzpatpkfc';
const HOOK_CMD = '.claude/hooks/production-gate.sh';
const ROLES = ['planner', 'architect', 'designer', 'tester', 'builder', 'verifier', 'reviewer'] as const;
/** architecture.md "Test paths (tester ↔ builder boundary)". */
const TEST_PATHS = [
  '**/*.test.ts',
  '**/*.test.tsx',
  'tests/**',
  'e2e/**',
  '.maestro/**',
  'supabase/tests/**',
  'fixtures/**',
];

type HookEntry = { matcher: string; hooks: { type: string; command: string }[] };
type Settings = {
  model?: string;
  hooks?: { PreToolUse?: HookEntry[] };
  permissions?: { deny?: string[] };
};

function readExisting(p: string): string {
  expect(existsSync(rel(p))).toBe(true);
  return readFileSync(rel(p), 'utf8');
}

/** Minimal front-matter reader: `key: value` lines and `key:` + `- item` lists. */
function frontMatter(md: string): Record<string, string | string[]> {
  const m = /^---\r?\n([\s\S]*?)\r?\n---/.exec(md);
  expect(m).not.toBeNull();
  const out: Record<string, string | string[]> = {};
  let listKey: string | null = null;
  for (const line of m![1].split(/\r?\n/)) {
    const item = /^\s+-\s+(.+)$/.exec(line);
    if (item && listKey) {
      (out[listKey] as string[]).push(item[1].trim());
      continue;
    }
    const kv = /^([A-Za-z_-]+):\s*(.*)$/.exec(line);
    if (!kv) continue;
    const value = kv[2].trim();
    if (value === '') {
      listKey = kv[1];
      out[listKey] = [];
    } else {
      listKey = null;
      out[kv[1]] = value.replace(/^["']|["']$/g, '');
    }
  }
  return out;
}

function toolList(fm: Record<string, string | string[]>): string[] {
  const t = fm.tools;
  // No `tools` key means the agent inherits every tool, so it must be declared.
  expect(t).toBeDefined();
  const raw = Array.isArray(t) ? t : t!.replace(/^\[|\]$/g, '').split(',');
  return raw.map((s) => s.trim().replace(/^["']|["']$/g, '')).filter(Boolean);
}

describe('.claude/settings.json (AC-32)', () => {
  test('exists', () => {
    expect(existsSync(rel('.claude/settings.json'))).toBe(true);
  });

  test('sets model claude-opus-5-5', () => {
    const s = JSON.parse(readExisting('.claude/settings.json')) as Settings;
    expect(s.model).toBe(MODEL);
  });

  // Spec A2 (F1, Raja approved 2026-12-20): `mcp__.*` so every Supabase MCP server
  // (e.g. `mcp__Supabase_ee297c89__*`) reaches the gate; the hook filters by tool name.
  test.each(['Bash', 'mcp__.*'])('PreToolUse matcher %s runs the production gate', (matcher) => {
    const s = JSON.parse(readExisting('.claude/settings.json')) as Settings;
    const entry = (s.hooks?.PreToolUse ?? []).find((e) => e.matcher === matcher);
    expect(entry).toBeDefined();
    const cmds = entry!.hooks.filter((h) => h.type === 'command').map((h) => h.command);
    expect(cmds.some((c) => c.includes(HOOK_CMD))).toBe(true);
  });

  test('deny list holds eas submit and git push origin main', () => {
    const s = JSON.parse(readExisting('.claude/settings.json')) as Settings;
    expect(s.permissions?.deny).toEqual(
      expect.arrayContaining(['Bash(eas submit:*)', 'Bash(git push origin main:*)']),
    );
  });
});

describe('production gate files (AC-32 wiring)', () => {
  test('production-gate.sh exists and is executable', () => {
    expect(existsSync(rel(HOOK_CMD))).toBe(true);
    expect(statSync(rel(HOOK_CMD)).mode & 0o111).not.toBe(0);
  });

  test('refs.json lists only the dev ref, no protected list', () => {
    const refs = JSON.parse(readExisting('.claude/hooks/refs.json')) as Record<string, unknown>;
    expect(refs.dev).toEqual([DEV_REF]);
    expect(refs).not.toHaveProperty('protected');
  });
});

describe('.claude/agents (AC-32)', () => {
  test.each(ROLES)('sdlc-%s.md exists with model claude-opus-5-5', (role) => {
    const file = `.claude/agents/sdlc-${role}.md`;
    expect(existsSync(rel(file))).toBe(true);
    const fm = frontMatter(readFileSync(rel(file), 'utf8'));
    expect(fm.name).toBe(`sdlc-${role}`);
    expect(fm.model).toBe(MODEL);
  });

  test('verifier tools exclude Edit/Write', () => {
    const file = '.claude/agents/sdlc-verifier.md';
    expect(existsSync(rel(file))).toBe(true);
    const tools = toolList(frontMatter(readFileSync(rel(file), 'utf8')));
    for (const t of ['Edit', 'Write', 'MultiEdit', 'NotebookEdit']) expect(tools).not.toContain(t);
    expect(tools).toEqual(expect.arrayContaining(['Read', 'Grep', 'Glob', 'Bash']));
  });

  test('reviewer tools are exactly Read, Grep, Glob', () => {
    const file = '.claude/agents/sdlc-reviewer.md';
    expect(existsSync(rel(file))).toBe(true);
    const tools = toolList(frontMatter(readFileSync(rel(file), 'utf8')));
    expect([...tools].sort()).toEqual(['Glob', 'Grep', 'Read']);
  });

  test.each(['builder', 'tester'])('sdlc-%s prompt carries the test-path boundary', (role) => {
    const file = `.claude/agents/sdlc-${role}.md`;
    expect(existsSync(rel(file))).toBe(true);
    const body = readFileSync(rel(file), 'utf8');
    for (const p of TEST_PATHS) expect(body).toContain(p);
  });
});

describe('review and release docs (AC-32)', () => {
  test.each(['REVIEW.md', 'sdlc/releases/_template.md'])('%s exists', (p) => {
    expect(existsSync(rel(p))).toBe(true);
  });
});

/**
 * 01b A8 V1: `.gitignore` ignores the root `reports/` only (`/reports/`), so evidence fixtures under
 * `fixtures/<any>/reports/` are tracked. `git check-ignore --no-index` judges the patterns alone
 * (tracked or not): exit 0 = ignored, exit 1 = not ignored.
 */
describe('.gitignore anchors reports/ to the root (01b A8 V1)', () => {
  const checkIgnore = (p: string) =>
    spawnSync('git', ['check-ignore', '--no-index', '-q', p], { cwd: repoRoot, encoding: 'utf8' }).status;

  test('fixtures/junit/reports/hosted/perf.json is not ignored (exit 1)', () => {
    expect(checkIgnore('fixtures/junit/reports/hosted/perf.json')).toBe(1);
  });

  test('root reports/junit/x.xml is still ignored (exit 0)', () => {
    expect(checkIgnore('reports/junit/x.xml')).toBe(0);
  });

  test('fixtures/junit/reports/hosted/perf.json is tracked', () => {
    const res = spawnSync('git', ['ls-files', '--error-unmatch', 'fixtures/junit/reports/hosted/perf.json'], {
      cwd: repoRoot,
      encoding: 'utf8',
    });
    expect(res.status).toBe(0);
  });
});
