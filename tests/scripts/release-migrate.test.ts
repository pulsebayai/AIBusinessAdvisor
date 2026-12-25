/**
 * 01c AC-14 to AC-17: `scripts/release/migrate.mjs --target <staging|prod>`, run by Raja from a terminal.
 * Contract (plan Decisions): `run({ argv, env, io, exec })` resolves to the exit code; `io.isTTY`, `io.print(text)`,
 * `io.ask(question, { hidden })`; every git, psql and supabase call goes through `exec(cmd, args)`, the CLI as
 * `npx --no-install supabase …`; the marker query is `select to_regnamespace('aiba_env_staging') is not null`.
 * The fake machine (tests/scripts/helpers/run-with-exec.mjs) answers git (status, diff, fetch, merge-base or
 * branch --contains), psql (marker; schema_migrations) and supabase (db push [--dry-run], migration list); its child
 * output holds the URL and the password, so every case also proves redaction.
 * Settled here (spec silent): the confirmation question names "apply to"; the ref question is any other visible
 * question; refusals exit non-zero, success exits 0, a cancellation's exit code is not asserted.
 * Synthetic refs (a…a, b…b) plus the dev ref from refs.json; the password (with an `@`) is built at run time.
 */
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

import { runWithExec, type Recorded } from './helpers/exec-harness';

const repoRoot = path.resolve(__dirname, '..', '..');
const script = path.join(repoRoot, 'scripts', 'release', 'migrate.mjs');
const DEV = (JSON.parse(readFileSync(path.join(repoRoot, '.claude', 'hooks', 'refs.json'), 'utf8')) as { dev: string[] }).dev[0];
const REF = 'a'.repeat(20);
const OTHER = 'b'.repeat(20);
const PW = ['pw', 'PLANTED', String(process.pid)].join('-') + '@x';
const POOLER = 'aws-0-ap-south-1.pooler.supabase.com';
const urlFor = (ref: string) => `postgresql://postgres.${ref}:${encodeURIComponent(PW)}@${POOLER}:5432/postgres`;
const URL_ = urlFor(REF);
const VERSIONS = readdirSync(path.join(repoRoot, 'supabase', 'migrations'))
  .filter((f) => /^\d+_.*\.sql$/.test(f))
  .map((f) => f.split('_')[0])
  .sort();
const NOTHING = /nothing was applied/i;

type Opts = {
  target?: string;
  argv?: string[];
  env?: Record<string, string>;
  isTTY?: boolean;
  url?: string;
  ref?: string;
  confirm?: string;
  world?: Record<string, unknown>;
};

function migrate(o: Opts = {}): Recorded & { text: string } {
  const target = o.target ?? 'staging';
  const rec = runWithExec(script, {
    fn: 'run',
    argv: o.argv ?? ['--target', target],
    env: o.env ?? {},
    isTTY: o.isTTY ?? true,
    answers: { url: o.url ?? URL_, ref: o.ref ?? REF, confirm: o.confirm ?? `apply to ${target}` },
    world: { dirty: false, onMain: true, marker: target === 'prod' ? 'f' : 't', versions: VERSIONS, url: o.url ?? URL_, password: PW, ...(o.world ?? {}) },
  });
  return { ...rec, text: rec.prints.join('\n') + rec.stray };
}

const line = (c: { cmd: string; args: string[] }) => [c.cmd, ...c.args].join(' ');
const pushes = (r: Recorded) => r.calls.filter((c) => c.args.includes('push'));
const realPushes = (r: Recorded) => pushes(r).filter((c) => !c.args.includes('--dry-run'));
const dbCalls = (r: Recorded) => r.calls.filter((c) => c.cmd === 'psql' || (c.cmd === 'npx' && c.args.includes('supabase')));

function expectNoSecrets(r: ReturnType<typeof migrate>) {
  for (const v of [URL_, PW, encodeURIComponent(PW), 'PLANTED', '://']) expect(r.text).not.toContain(v);
}

function expectRefused(r: ReturnType<typeof migrate>, opts: { asked?: boolean } = {}) {
  expect(r.result).not.toHaveProperty('harnessError');
  expect(typeof r.result).toBe('number');
  expect(r.result).not.toBe(0);
  expect(realPushes(r)).toEqual([]);
  expect(r.text).toMatch(NOTHING);
  if (opts.asked === false) {
    expect(r.asks).toEqual([]);
    expect(dbCalls(r)).toEqual([]);
  }
  expectNoSecrets(r);
}

describe('AC-14: refusals before the URL is asked', () => {
  test.each([
    ['unknown target dev', ['--target', 'dev']],
    ['unknown target production', ['--target', 'production']],
    ['missing target', []],
  ])('%s → refused, no prompt, no command at all', (_n, argv) => {
    const r = migrate({ argv });
    expectRefused(r, { asked: false });
    expect(r.calls).toEqual([]);
  });

  test.each([['true'], ['1']])('CI=%s → refused, no prompt', (ci) => {
    expectRefused(migrate({ env: { CI: ci } }), { asked: false });
  });

  test('no terminal → refused, no prompt', () => {
    expectRefused(migrate({ isTTY: false }), { asked: false });
  });

  test('uncommitted changes → refused, no prompt', () => {
    expectRefused(migrate({ world: { dirty: true } }), { asked: false });
  });

  test('HEAD not on origin/main → refused after a fetch, no prompt', () => {
    const r = migrate({ world: { onMain: false } });
    expectRefused(r, { asked: false });
    const fetchAt = r.calls.findIndex((c) => c.cmd === 'git' && c.args.includes('fetch'));
    const ancestryAt = r.calls.findIndex((c) => c.cmd === 'git' && (c.args.includes('merge-base') || c.args.includes('--contains')));
    expect(fetchAt).toBeGreaterThanOrEqual(0);
    expect(ancestryAt).toBeGreaterThan(fetchAt);
    expect(r.calls[ancestryAt].args.join(' ')).toMatch(/origin\/main/);
  });

  test('git fetch fails → refused, no prompt', () => {
    expectRefused(migrate({ world: { fetchStatus: 128 } }), { asked: false });
  });
});

describe('AC-15: the URL comes from a hidden prompt only', () => {
  test('the URL is asked once, hidden; env and argv URLs are never used', () => {
    const other = urlFor(OTHER);
    const r = migrate({
      env: { SUPABASE_DB_URL: other, DATABASE_URL: other, PGHOST: `db.${OTHER}.supabase.co` },
      world: { marker: 't' },
    });
    expect(r.asks.filter((a) => a.hidden)).toHaveLength(1);
    expect(r.calls.map(line).filter((l) => l.includes(OTHER))).toEqual([]);
    expect(dbCalls(r).length).toBeGreaterThan(0);
  });

  test('a URL in argv is never used', () => {
    const r = migrate({ argv: ['--target', 'staging', '--db-url', urlFor(OTHER)] });
    expect(r.calls.map(line).filter((l) => l.includes(OTHER))).toEqual([]);
    expect(realPushes(r).every((c) => line(c).includes(REF))).toBe(true);
  });

  test.each([
    ['a local URL', `postgresql://postgres:${encodeURIComponent(PW)}@127.0.0.1:54322/postgres`, REF],
    ['an https URL', `https://${REF}.supabase.co`, REF],
    ['not a URL', 'nope', REF],
    ['two @ in the authority', `postgresql://u:${encodeURIComponent(PW)}@localhost:1@db.${REF}.supabase.co/postgres`, REF],
    ['the dev ref', urlFor(DEV), DEV],
    ['a ref other than the one typed', URL_, OTHER],
  ])('%s → refused before any database command', (_n, url, ref) => {
    const r = migrate({ url, ref });
    expectRefused(r);
    expect(r.asks.some((a) => a.hidden)).toBe(true);
    expect(dbCalls(r)).toEqual([]);
    expect(r.text).not.toContain(url);
  });
});

describe('AC-16: the staging marker decides', () => {
  test.each([
    ['prod on a marked database', 'prod', 't'],
    ['staging on an unmarked database', 'staging', 'f'],
    ['staging, marker unreadable (psql error)', 'staging', 'error'],
    ['prod, marker unreadable (psql error)', 'prod', 'error'],
    ['staging, marker output not t/f', 'staging', 'maybe'],
  ])('%s → refused, nothing pushed', (_n, target, marker) => {
    const r = migrate({ target, world: { marker } });
    expectRefused(r);
    expect(pushes(r)).toEqual([]);
    const m = r.calls.find((c) => c.cmd === 'psql' && c.args.join(' ').includes('aiba_env_staging'));
    expect(m).toBeDefined();
    expect(m?.args.join(' ')).toContain("to_regnamespace('aiba_env_staging') is not null");
  });
});

describe('AC-16: only a new, empty project or an existing advisor database', () => {
  const targets: [string, string][] = [
    ['staging', 't'],
    ['prod', 'f'],
  ];
  const isKind = (c: { cmd: string; args: string[] }) => c.cmd === 'psql' && c.args.join(' ').includes("'fresh'");

  test.each(targets.flatMap(([t, m]) => ['other', 'error', 'maybe', ''].map((k) => [t, m, k])))(
    '%s (marker %s), project kind %j → refused before the dry run',
    (target, marker, kind) => {
      const r = migrate({ target, world: { marker, kind } });
      expectRefused(r);
      expect(pushes(r)).toEqual([]);
      expect(r.calls.some(isKind)).toBe(true);
    },
  );

  test.each(targets.flatMap(([t, m]) => ['fresh', 'advisor'].map((k) => [t, m, k])))('%s (marker %s), project kind %s → goes on, and says which', (target, marker, kind) => {
    const r = migrate({ target, world: { marker, kind } });
    expect(r.result).toBe(0);
    expect(r.calls.findIndex(isKind)).toBeLessThan(r.calls.indexOf(pushes(r)[0]));
    expect(r.text).toMatch(kind === 'fresh' ? /new, empty project/ : /existing advisor database/);
  });

  test('mark-staging.sql decides with the same query as project-kind.sql', () => {
    const norm = (f: string) => readFileSync(path.join(repoRoot, 'scripts', f), 'utf8').replace(/^\s*--.*$/gm, '').replace(/\s+/g, ' ').trim();
    const query = norm('release/project-kind.sql').replace(/;$/, '').trim();
    expect(query).toMatch(/^select /);
    expect(norm('admin/mark-staging.sql')).toContain(query);
  });
});

describe('AC-17: dry run, exact confirmation, push, history check', () => {
  test.each([
    ['staging', 't'],
    ['prod', 'f'],
  ])('%s (marker %s): dry run shown, then "apply to <target>" applies with --skip-vault, then the history is checked', (target, marker) => {
    const r = migrate({ target, world: { marker } });
    expect(r.result).toBe(0);
    const all = pushes(r);
    expect(all.length).toBe(2);
    expect(all.every((c) => c.cmd === 'npx' && c.args[0] === '--no-install' && c.args[1] === 'supabase')).toBe(true);
    expect(all.every((c) => c.args.includes('--skip-vault'))).toBe(true);
    expect(all[0].args).toContain('--dry-run');
    expect(all[1].args).not.toContain('--dry-run');
    const dryAt = r.calls.indexOf(all[0]);
    const realAt = r.calls.indexOf(all[1]);
    expect(realAt).toBeGreaterThan(dryAt);
    expect(r.asks.some((a) => !a.hidden && a.question.includes(`apply to ${target}`))).toBe(true);
    expect(r.text).toMatch(/Would push these migrations/);
    const history = r.calls.slice(realAt + 1).some((c) => /schema_migrations/.test(line(c)) || (c.args.includes('migration') && c.args.includes('list')));
    expect(history).toBe(true);
    expect(r.text).not.toMatch(NOTHING);
    expectNoSecrets(r);
  });

  test.each([['yes'], ['apply to prod'], ['Apply to staging'], ['apply to staging please'], ['']])(
    'staging, confirmation %j → cancelled, nothing applied',
    (confirm) => {
      const r = migrate({ confirm });
      expect(r.result).not.toHaveProperty('harnessError');
      expect(pushes(r).some((c) => c.args.includes('--dry-run'))).toBe(true);
      expect(realPushes(r)).toEqual([]);
      expect(r.text).toMatch(NOTHING);
      expectNoSecrets(r);
    },
  );

  test('the dry run fails → refused, nothing applied', () => {
    const r = migrate({ world: { dryRunStatus: 1 } });
    expectRefused(r);
  });

  test('the push fails → non-zero, and never "nothing was applied"', () => {
    const r = migrate({ world: { pushStatus: 1 } });
    expect(typeof r.result).toBe('number');
    expect(r.result).not.toBe(0);
    expect(realPushes(r)).toHaveLength(1);
    expect(r.text).not.toMatch(NOTHING);
    expectNoSecrets(r);
  });

  test('a migration file missing from the history after the push → non-zero, never "nothing was applied"', () => {
    const r = migrate({ world: { missing: VERSIONS[VERSIONS.length - 1] } });
    expect(typeof r.result).toBe('number');
    expect(r.result).not.toBe(0);
    expect(realPushes(r)).toHaveLength(1);
    expect(r.text).not.toMatch(NOTHING);
    expectNoSecrets(r);
  });

  test('a command that throws (its message names the URL) → refused, no value printed', () => {
    const r = migrate({ world: { throwOn: 'psql' } });
    expect(r.result).not.toHaveProperty('harnessError');
    expect(r.result).not.toBe(0);
    expect(realPushes(r)).toEqual([]);
    expectNoSecrets(r);
  });
});
