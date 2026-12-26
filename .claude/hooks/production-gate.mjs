#!/usr/bin/env node
// PreToolUse production gate (spec 01a "Repo & tooling layout", FR-9, AC-30/31).
// Reads the Claude Code hook JSON on stdin. Exit 0 = allow. Exit 2 + stderr reason = block.
// Allowed Supabase refs come from refs.json beside this file ({ "dev": [...] }); any other
// ref is treated as protected (fail closed), so no non-dev ref is ever written in this repo.
// This is a guard rail, not a security boundary: branch protection on main and keeping
// staging/prod credentials out of dev sessions are the real controls.
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { classifyPgUrl } from './pg-url.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));

class Block extends Error {
  constructor(cls, reason) {
    super(reason);
    this.cls = cls;
  }
}

function loadDevRefs() {
  const file = path.join(HERE, 'refs.json');
  const refs = JSON.parse(readFileSync(file, 'utf8'));
  if (!Array.isArray(refs.dev)) throw new Error('refs.json: "dev" must be an array');
  return new Set(refs.dev);
}

// ---------- shell parsing (good enough for a guard rail) ----------

/** Split a command line into segments (arrays of words) on unquoted ; & | && || newlines ( ). */
function parseSegments(cmd) {
  const segments = [];
  let words = [];
  let word = '';
  let inWord = false;
  let quote = null;
  const endWord = () => {
    if (inWord) words.push(word);
    word = '';
    inWord = false;
  };
  const endSegment = () => {
    endWord();
    if (words.length) segments.push(words);
    words = [];
  };
  for (let i = 0; i < cmd.length; i++) {
    const c = cmd[i];
    if (quote) {
      if (c === quote) quote = null;
      else if (c === '\\' && quote === '"' && i + 1 < cmd.length) word += cmd[++i];
      else word += c;
      continue;
    }
    if (c === "'" || c === '"') {
      quote = c;
      inWord = true;
    } else if (c === '\\' && i + 1 < cmd.length) {
      const n = cmd[++i];
      if (n !== '\n') {
        word += n;
        inWord = true;
      }
    } else if (c === ';' || c === '&' || c === '|' || c === '\n' || c === '(' || c === ')' || c === '`') {
      endSegment();
    } else if (c === '$' && cmd[i + 1] === '(') {
      endSegment();
      i++;
    } else if (/\s/.test(c)) {
      endWord();
    } else {
      word += c;
      inWord = true;
    }
  }
  endSegment();
  return segments;
}

const WRAPPERS = new Set(['sudo', 'env', 'time', 'exec', 'command', 'nohup', 'xargs']);

/**
 * Strip env assignments and wrappers (npx, npm exec, sudo, …); return [name, ...args].
 * Inline VAR=val assignments are handed back on `.env` (A7.7: SUPABASE_WORKDIR=<dir>).
 */
function normalize(words) {
  const env = {};
  const out = (arr) => Object.assign(arr, { env });
  let w = [...words];
  for (;;) {
    while (w.length && /^[A-Za-z_][A-Za-z0-9_]*=/.test(w[0])) {
      const a = w.shift();
      const eq = a.indexOf('=');
      env[a.slice(0, eq)] = a.slice(eq + 1);
    }
    if (!w.length) return out(w);
    const base = path.basename(w[0]);
    if (WRAPPERS.has(base)) {
      w.shift();
      while (w.length && w[0].startsWith('-')) w.shift();
      continue;
    }
    if (base === 'npx' || base === 'bunx' || base === 'pnpx') {
      w.shift();
      while (w.length && w[0].startsWith('-')) w.shift();
      continue;
    }
    if ((base === 'npm' || base === 'pnpm' || base === 'yarn') && (w[1] === 'exec' || w[1] === 'dlx')) {
      w = w.slice(2);
      while (w.length && w[0].startsWith('-')) w.shift();
      continue;
    }
    break;
  }
  // package specs like supabase@3.7.0 / eas-cli@latest
  let name = path.basename(w[0]).replace(/(.)@.*$/, '$1');
  if (name === 'eas-cli') name = 'eas';
  return out([name, ...w.slice(1)]);
}

/** Value of --flag X or --flag=X (also short aliases). */
function flagValue(args, names) {
  for (let i = 0; i < args.length; i++) {
    for (const n of names) {
      if (args[i] === n && i + 1 < args.length) return args[i + 1];
      if (args[i].startsWith(`${n}=`)) return args[i].slice(n.length + 1);
    }
  }
  return undefined;
}

const hasFlag = (args, name) => args.some((a) => a === name || a.startsWith(`${name}=`));

// ---------- class 1: any Supabase ref that is not dev ----------

const REF_PATTERNS = [
  /(?<![a-z0-9])([a-z]{20})\.supabase\.(?:co|in|com|net)\b/g, // <ref>.supabase.co, db.<ref>.supabase.co
  /(?<![a-z0-9])db\.([a-z]{20})\./g,
  /(?<![a-z0-9])postgres\.([a-z]{20})(?![a-z0-9])/g, // pooler user postgres.<ref>
  /supabase\.com\/(?:dashboard\/)?(?:v1\/)?projects?\/([a-z]{20})(?![a-z0-9])/g,
  /project[_-]?(?:id|ref)["']?\s*[:=]\s*["']?([a-z]{20})(?![a-z0-9])/gi,
];

function checkRefsInText(text, dev) {
  for (const re of REF_PATTERNS) {
    for (const m of text.matchAll(re)) {
      if (!dev.has(m[1])) {
        throw new Block(1, `references Supabase project ref "${m[1]}", which is not a dev ref in .claude/hooks/refs.json`);
      }
    }
  }
}

function checkProjectRefFlag(args, dev) {
  const ref = flagValue(args, ['--project-ref']);
  if (ref !== undefined && !dev.has(ref)) {
    throw new Block(1, `--project-ref "${ref}" is not a dev ref in .claude/hooks/refs.json`);
  }
}

// ---------- class 2: supabase CLI (A7.7 global flags + workdir, A8 allowlist) ----------

// CLI 3.7.0 GLOBAL FLAGS (`supabase --help`); cobra lets them sit anywhere in argv.
const GLOBAL_VALUE_FLAGS = new Set([
  '--workdir',
  '--profile',
  '--network-id',
  '--output',
  '-o',
  '--output-format',
  '--log-level',
  '--dns-resolver',
  '--agent',
  '--completions',
]);
const GLOBAL_BOOL_FLAGS = new Set(['--debug', '--experimental', '--yes', '--wizard', '--help', '-h', '--version', '-v']);
// Command groups whose subcommand is the second word.
const GROUPS = new Set(['db', 'migration', 'migrations', 'functions', 'secrets', 'config']);

/** Remove global flags anywhere in argv; keep the last --workdir value and whether help was asked. */
function stripGlobalFlags(args) {
  const rest = [];
  let workdir;
  let help = false;
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    const eq = a.indexOf('=');
    const name = a.startsWith('--') && eq > 0 ? a.slice(0, eq) : a;
    if (GLOBAL_VALUE_FLAGS.has(name)) {
      let value;
      if (name !== a) value = a.slice(eq + 1);
      else {
        value = args[i + 1];
        i++;
      }
      if (name === '--workdir') workdir = value ?? '';
      continue;
    }
    if (/^-o./.test(a)) continue; // attached form -ojson
    if (GLOBAL_BOOL_FLAGS.has(a)) {
      if (a === '--help') help = true;
      continue;
    }
    rest.push(a);
  }
  return { rest, workdir, help };
}

/** True when the command can only touch the local stack / local files (A8 allowlist). */
function isLocalSupabase(a, b, rest) {
  const dbUrl = flagValue(rest, ['--db-url']);
  const remoteish =
    hasFlag(rest, '--linked') ||
    hasFlag(rest, '--remote') ||
    hasFlag(rest, '--project-ref') ||
    (dbUrl !== undefined && classifyPgUrl(dbUrl).kind !== 'local');
  if (remoteish || a === 'link') return false;
  if (['start', 'stop', 'status', 'init', 'help', 'completion', 'services'].includes(a)) return true;
  const pair = `${a === 'migrations' ? 'migration' : a} ${b ?? ''}`;
  // Local by nature, or local by default in CLI 3.7.0 with no remote flag (test db, db query).
  if (['test db', 'test new', 'migration new', 'config validate', 'functions new', 'functions serve', 'db query'].includes(pair)) {
    return true;
  }
  // Explicit local target: --local (or --local=true) or a local --db-url.
  if (rest.some((x) => x === '--local' || x === '--local=true')) return true;
  if (dbUrl !== undefined && classifyPgUrl(dbUrl).kind === 'local') return true;
  return false;
}

const UNRESOLVABLE = /[$`*?[]/;

function expandHome(dir) {
  if (dir === '~') return os.homedir();
  if (dir.startsWith('~/')) return path.join(os.homedir(), dir.slice(2));
  return dir;
}

/** Resolve a dir word statically, or throw (fail closed). */
function resolveDir(dir, base, what) {
  if (dir === undefined || dir === '' || UNRESOLVABLE.test(dir) || (dir.startsWith('~') && !/^~(\/|$)/.test(dir))) {
    throw new Block(2, `${what} "${dir ?? ''}" cannot be resolved statically; failing closed`);
  }
  return path.resolve(base, expandHome(dir));
}

/** First ancestor (or self) holding a supabase/ folder, as the CLI does without --workdir. */
function searchUp(dir) {
  for (let d = dir; ; d = path.dirname(d)) {
    if (existsSync(path.join(d, 'supabase'))) return d;
    if (path.dirname(d) === d) return dir;
  }
}

function linkedRef(dir) {
  const file = path.join(dir, 'supabase', '.temp', 'project-ref');
  if (!existsSync(file)) return undefined;
  const ref = readFileSync(file, 'utf8').trim();
  return ref || undefined;
}

/** Value of --remote=<v> (A8 N10: a value binds only with `=`; bare --remote = the linked project). */
function remoteValue(rest) {
  for (const a of rest) {
    if (a.startsWith('--remote=')) return a.slice('--remote='.length);
  }
  return undefined;
}

/**
 * 01b 2c + A8 R2: a Postgres URL given to --db-url or --remote= is allowed only when
 * classifyPgUrl reads it as local, or as hosted with a dev ref; anything else blocks (fail closed).
 */
function checkPgUrlTarget(url, flag, kind, dev) {
  const c = classifyPgUrl(url);
  if (c.kind === 'local') return;
  if (c.kind === 'unreadable') throw new Block(2, `supabase ${kind} with a ${flag} URL that is not local or a readable dev project (${c.reason})`);
  if (!dev.has(c.ref)) throw new Block(2, `supabase ${kind} ${flag} targets "${c.ref}", which is not a dev ref`);
}

/**
 * Working dir whose supabase/.temp/project-ref is the target (A7.7), first match wins:
 * --workdir, inline SUPABASE_WORKDIR, earlier cd/pushd, env SUPABASE_WORKDIR, project dir.
 */
function supabaseWorkdir(workdir, envAssign, shell) {
  if (workdir !== undefined) return resolveDir(workdir, shell.base(), '--workdir');
  if (envAssign.SUPABASE_WORKDIR !== undefined) {
    return resolveDir(envAssign.SUPABASE_WORKDIR, shell.base(), 'SUPABASE_WORKDIR');
  }
  if (shell.cdUnresolvable) throw new Block(2, `a preceding cd/pushd to "${shell.cdUnresolvable}" cannot be resolved statically; failing closed`);
  if (shell.cd !== undefined) return searchUp(shell.cd);
  if (process.env.SUPABASE_WORKDIR) return resolveDir(process.env.SUPABASE_WORKDIR, shell.start, 'SUPABASE_WORKDIR');
  return searchUp(shell.projectDir);
}

function checkSupabase(args, dev, envAssign, shell) {
  checkProjectRefFlag(args, dev);
  const { rest, workdir, help } = stripGlobalFlags(args);
  if (rest.length === 0 || help) return; // `supabase`, `--help`, `--version`: no action
  const nonFlagAfter = (from) => rest.slice(from).some((x) => !x.startsWith('-'));
  if (rest[0].startsWith('-')) {
    if (nonFlagAfter(1)) throw new Block(2, `supabase: unrecognised flag "${rest[0].split('=')[0]}" before the subcommand; failing closed`);
    return;
  }
  if (GROUPS.has(rest[0]) && rest[1]?.startsWith('-') && nonFlagAfter(2)) {
    throw new Block(2, `supabase ${rest[0]}: unrecognised flag "${rest[1].split('=')[0]}" before the subcommand; failing closed`);
  }
  const [a, b] = rest;
  // 01b class 2b: hosted auth/API config is dashboard-managed; never pushed from a session.
  if (a === 'config' && b === 'push') {
    throw new Block(
      2,
      'supabase config push (hosted auth/API config is dashboard-managed; config.jsonc holds local-only values (C6 rate limit))',
    );
  }
  if (isLocalSupabase(a, b, rest)) return;

  // Everything else is a hosted write (A8): it needs a target ref in dev.
  const kind = b !== undefined && !b.startsWith('-') && GROUPS.has(a) ? `${a} ${b}` : a;
  const dbUrl = flagValue(rest, ['--db-url']);
  if (dbUrl !== undefined) checkPgUrlTarget(dbUrl, '--db-url', kind, dev);
  // A8 N10: `--remote <url>` acts on the linked project, not the URL; refuse the ambiguity.
  const bare = rest.indexOf('--remote');
  if (bare !== -1 && rest[bare + 1]?.includes('://')) {
    throw new Block(2, `supabase ${kind}: --remote takes a value only as --remote=<url>`);
  }
  const remote = remoteValue(rest);
  if (remote !== undefined && remote.includes('://')) {
    checkPgUrlTarget(remote, '--remote', kind, dev);
    return;
  }
  if (dbUrl !== undefined) return;
  let ref = flagValue(rest, ['--project-ref']) ?? (remote || undefined);
  if (ref === undefined && kind !== 'link') ref = linkedRef(supabaseWorkdir(workdir, envAssign, shell));
  if (ref === undefined) {
    throw new Block(2, `supabase ${kind}: target project is unknown (no --project-ref, no linked supabase/.temp/project-ref); failing closed`);
  }
  if (!dev.has(ref)) throw new Block(2, `supabase ${kind} targets "${ref}", which is not a dev ref`);
}

// ---------- classes 3 and 4: EAS (01b: allowlist) ----------

// Read-only subcommands (spec 01b "Production gate changes" class 3). Everything not listed,
// and every write other than `build --profile dev` / `update --channel|--branch dev`, is blocked.
const EAS_READ = new Set([
  'whoami',
  'login',
  'logout',
  'help',
  'diagnostics',
  'config',
  'project:info',
  'build:list',
  'build:view',
  'build:run',
  'update:list',
  'update:view',
  'channel:list',
  'channel:view',
  'branch:list',
  'branch:view',
  'fingerprint:compare',
]);
const EAS_DEV = 'dev';

/** All values given for a flag (`--f v`, `--f=v`). */
function flagValues(args, names) {
  const out = [];
  for (let i = 0; i < args.length; i++) {
    for (const n of names) {
      if (args[i] === n) out.push(args[i + 1] ?? '');
      else if (args[i].startsWith(`${n}=`)) out.push(args[i].slice(n.length + 1));
    }
  }
  return out;
}

function checkEas(args) {
  const sub = args.find((a) => !a.startsWith('-'));
  if (sub === 'submit' || sub?.startsWith('submit:')) {
    throw new Block(4, 'eas submit sends a build to the app stores (release only, Stage 5b)');
  }
  if (sub === undefined) {
    // `eas`, `eas --version`, `eas -v`, `eas --help`: no action
    if (args.every((a) => ['--version', '-v', '--help', '-h'].includes(a))) return;
    throw new Block(3, `eas ${args.join(' ')}: no subcommand recognised; failing closed`);
  }
  if (EAS_READ.has(sub)) return;
  if (sub === 'env:list') {
    const envs = flagValues(args, ['--environment', '-e']);
    if (envs.length > 0 && envs.every((v) => v === 'development')) return;
    throw new Block(3, 'eas env:list is allowed only with --environment development');
  }
  if (sub === 'build') {
    const profiles = flagValues(args, ['--profile', '-e']);
    if (profiles.length > 0 && profiles.every((v) => v === EAS_DEV)) return;
    throw new Block(
      3,
      profiles.length === 0
        ? 'eas build without --profile uses the production profile (release only, Stage 5b); use --profile dev'
        : `eas build --profile ${profiles.join(',')} (only the dev profile is allowed outside Stage 5b)`,
    );
  }
  if (sub === 'update') {
    const targets = flagValues(args, ['--channel', '--branch']);
    if (targets.length > 0 && targets.every((v) => v === EAS_DEV)) return;
    throw new Block(
      3,
      targets.length === 0
        ? 'eas update without --channel dev or --branch dev (incl. --auto) may ship to a protected channel'
        : `eas update to ${targets.join(',')} ships outside the dev channel (release only, Stage 5b)`,
    );
  }
  throw new Block(3, `eas ${sub} is not on the EAS allowlist (reads, build --profile dev, update --channel dev)`);
}

// ---------- class 7: gh (01b) ----------

const GH_WORKFLOWS = new Set(['ci.yml', 'regression.yml', 'deploy-dev.yml']);
const GH_FIELD_FLAGS = ['-f', '-F', '--field', '--raw-field'];
const GH_VALUE_FLAGS = new Set(['-R', '--repo', '-r', '--ref', '-X', '--method', '--input', '-H', '--header', '-q', '--jq', '-t', '--template', '--hostname', '--cache', '-p', '--preview', ...GH_FIELD_FLAGS]);
const GH_PROTECTED_API = ['/dispatches', '/actions/secrets', '/actions/variables', '/environments', '/pending_deployments', '/deployment_protection_rule'];

/** Split gh args into positionals and flag (name, value) pairs; handles `--f=v`, `-fv`, `-f v`. */
function parseGh(args) {
  const pos = [];
  const flags = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--') {
      pos.push(...args.slice(i + 1));
      break;
    }
    if (a.startsWith('--')) {
      const eq = a.indexOf('=');
      if (eq > 0) flags.push([a.slice(0, eq), a.slice(eq + 1)]);
      else if (GH_VALUE_FLAGS.has(a)) flags.push([a, args[++i] ?? '']);
      else flags.push([a, true]);
    } else if (a.startsWith('-') && a.length > 1) {
      const short = a.slice(0, 2);
      if (a.length > 2 && GH_VALUE_FLAGS.has(short)) flags.push([short, a.slice(2).replace(/^=/, '')]);
      else if (GH_VALUE_FLAGS.has(short)) flags.push([short, args[++i] ?? '']);
      else flags.push([a, true]);
    } else pos.push(a);
  }
  return { pos, flags };
}

function checkGh(args) {
  const { pos, flags } = parseGh(args);
  const [group, sub] = pos;
  const has = (names) => flags.some(([n]) => names.includes(n));
  if ((group === 'secret' || group === 'variable') && ['set', 'delete', 'remove'].includes(sub)) {
    throw new Block(7, `gh ${group} ${sub} changes GitHub Actions configuration (Raja only)`);
  }
  if (group === 'workflow' && sub === 'run') {
    const wf = pos[2];
    if (wf === undefined || !GH_WORKFLOWS.has(wf)) {
      throw new Block(7, `gh workflow run ${wf ?? '(none)'}: only ci.yml, regression.yml and deploy-dev.yml may be dispatched`);
    }
    if (wf === 'regression.yml') {
      if (has(['--json'])) throw new Block(7, 'gh workflow run regression.yml --json: inputs cannot be read; failing closed');
      for (const [n, v] of flags) {
        if (!GH_FIELD_FLAGS.includes(n) || typeof v !== 'string') continue;
        const eq = v.indexOf('=');
        const key = eq >= 0 ? v.slice(0, eq) : v;
        if (key === 'target' && v.slice(eq + 1) !== 'dev') {
          throw new Block(7, `gh workflow run regression.yml with ${v}: only target=dev may be dispatched from a session`);
        }
      }
    }
    return;
  }
  if (group === 'api') {
    const methods = flags.filter(([n]) => n === '-X' || n === '--method').map(([, v]) => String(v).toUpperCase());
    const writesBody = has([...GH_FIELD_FLAGS, '--input']);
    const method = methods.length ? methods[methods.length - 1] : writesBody ? 'POST' : 'GET';
    if (method === 'GET' || method === 'HEAD') return;
    const target = pos.slice(1).join(' ');
    // Approving a waiting deployment (release-db.yml) is Raja's alone; an unreadable query fails closed.
    if (pos[1] === 'graphql' && (has(['--input']) || flags.some(([, v]) => /(approve|reject)Deployments|=@/i.test(String(v))))) {
      throw new Block(7, 'gh api graphql: a deployment approval, or a query that cannot be read (Raja only)');
    }
    if (GH_PROTECTED_API.some((p) => target.includes(p))) {
      throw new Block(7, `gh api ${method} to a dispatch/secrets/variables/environments/deployment-approval path (Raja only)`);
    }
  }
}

// ---------- class 5: git push to main ----------

const PUSH_OPTS_WITH_VALUE = new Set(['-o', '--push-option', '--repo', '--receive-pack', '--exec']);
const MAIN_REFS = new Set(['main', 'refs/heads/main']);

function currentBranch(projectDir) {
  const r = spawnSync('git', ['-C', projectDir, 'branch', '--show-current'], { encoding: 'utf8' });
  if (r.status !== 0) return undefined;
  return r.stdout.trim();
}

/** Strip git global options (-C dir, -c k=v, --git-dir=…) and return the subcommand args. */
function gitSubcommand(args) {
  let i = 0;
  let dir;
  while (i < args.length && args[i].startsWith('-')) {
    if (args[i] === '-C') dir = args[i + 1];
    if (args[i] === '-C' || args[i] === '-c' || args[i] === '--git-dir' || args[i] === '--work-tree') i += 2;
    else i += 1;
  }
  return { sub: args[i], rest: args.slice(i + 1), dir };
}

function checkGit(args, projectDir) {
  const { sub, rest, dir } = gitSubcommand(args);
  if (sub !== 'push') return;
  const pos = [];
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i];
    if (PUSH_OPTS_WITH_VALUE.has(a)) {
      i++;
      continue;
    }
    if (a === '--all' || a === '--mirror') {
      throw new Block(5, `git push ${a} would push main`);
    }
    if (!a.startsWith('-')) pos.push(a);
  }
  const refspecs = pos.slice(1);
  const branch = currentBranch(dir ? path.resolve(projectDir, dir) : projectDir);
  for (const spec of refspecs) {
    const s = spec.replace(/^\+/, '');
    const dest = s.includes(':') ? s.slice(s.lastIndexOf(':') + 1) : s;
    if (MAIN_REFS.has(dest)) throw new Block(5, `git push to main ("${spec}"); main changes only through a reviewed PR`);
    if (dest === 'HEAD' && branch === 'main') throw new Block(5, 'git push HEAD while on main');
  }
  if (refspecs.length === 0) {
    if (branch === undefined) throw new Block(5, 'git push with no refspec and the current branch is unknown; failing closed');
    if (branch === 'main') throw new Block(5, 'git push with no refspec while on main');
  }
}

// ---------- Bash ----------

/** Shell working-dir state for one Bash command (A7.7: cd/pushd before a supabase call). */
function newShell(projectDir, start) {
  return {
    projectDir,
    start,
    cd: undefined, // dir after the last resolvable cd/pushd
    cdUnresolvable: undefined, // the word of the last cd/pushd that could not be resolved
    base() {
      return this.cd ?? this.start;
    },
  };
}

function trackCd(name, args, shell) {
  const target = args.find((x) => !x.startsWith('-') || x === '-');
  const dir = target === undefined ? '~' : target;
  if (name === 'popd' || dir === '-' || dir.startsWith('+')) {
    shell.cdUnresolvable = dir === '-' || name === 'popd' ? name + (target ? ' ' + target : '') : dir;
    return;
  }
  try {
    shell.cd = resolveDir(dir, shell.base(), name);
    shell.cdUnresolvable = undefined;
  } catch {
    shell.cdUnresolvable = dir;
  }
}

function checkBash(command, dev, shell, depth = 0) {
  if (typeof command !== 'string') return;
  // A8: the per-command checks run first, so a malformed Postgres URL (two @, target in query,
  // multi-host) is reported as the class 2 URL problem it is; the text scan for foreign refs
  // (class 1) still runs on the whole command afterwards.
  for (const seg of parseSegments(command)) {
    const words = normalize(seg);
    if (!words.length) continue;
    const [name, ...args] = words;
    if ((name === 'bash' || name === 'sh' || name === 'zsh') && depth < 3) {
      const c = flagValue(args, ['-c']) ?? (args[0] === '-lc' ? args[1] : undefined);
      if (c !== undefined) checkBash(c, dev, { ...shell }, depth + 1);
      continue;
    }
    if (name === 'cd' || name === 'pushd' || name === 'popd') trackCd(name, args, shell);
    else if (name === 'supabase') checkSupabase(args, dev, words.env, shell);
    else if (name === 'eas') checkEas(args);
    else if (name === 'gh') checkGh(args);
    else if (name === 'git') checkGit(args, shell.projectDir);
    else checkProjectRefFlag(args, dev);
  }
  checkRefsInText(command, dev);
}

// ---------- class 6: Supabase MCP writes ----------

// Spec A2/A7.1: any Supabase MCP server, whatever its name or case (mcp__Supabase__*, mcp__supabase__*,
// mcp__Supabase_ee297c89__*, mcp__claude_ai_Supabase__*). Group 1 = server: letters, digits, `-` and single
// `_` containing "supabase", so it never crosses the first `__`. Group 2 = tool: anything after.
const SUPABASE_TOOL = /^mcp__((?:[A-Za-z0-9-]|_(?!_))*supabase(?:[A-Za-z0-9-]|_(?!_))*)__(.+)$/i;
// Read-only tools. Every other Supabase tool is a write (fail closed for tools added later).
const SUPABASE_READ =
  /^(list_[a-z0-9_]+|get_[a-z0-9_]+|search_docs|generate_typescript_types|query_logs|submit_feedback|delete_feedback)$/i;

function checkMcp(toolName, input, dev) {
  const m = SUPABASE_TOOL.exec(toolName);
  if (!m) return; // not a Supabase MCP server
  const tool = m[2];
  if (SUPABASE_READ.test(tool)) return;
  const ref = input?.project_id;
  if (typeof ref !== 'string' || ref === '') {
    throw new Block(6, `${tool} with no project_id; failing closed`);
  }
  if (!dev.has(ref)) {
    throw new Block(6, `${tool} on project "${ref}", which is not a dev ref`);
  }
}

// ---------- main ----------

function readStdin() {
  try {
    return readFileSync(0, 'utf8');
  } catch {
    return '';
  }
}

function main() {
  const payload = JSON.parse(readStdin() || '{}');
  const dev = loadDevRefs();
  const projectDir = process.env.CLAUDE_PROJECT_DIR || payload.cwd || process.cwd();
  const tool = payload.tool_name ?? '';
  const input = payload.tool_input ?? {};
  const start = typeof payload.cwd === 'string' && payload.cwd ? payload.cwd : projectDir;
  if (tool === 'Bash') checkBash(input.command, dev, newShell(projectDir, start));
  else if (tool.startsWith('mcp__')) checkMcp(tool, input, dev);
}

try {
  main();
  process.exit(0);
} catch (e) {
  if (e instanceof Block) {
    process.stderr.write(
      `Production gate (class ${e.cls}): blocked — ${e.message}.\n` +
        'Protected targets (non-dev Supabase projects, EAS staging/production, app stores, main) are changed only ' +
        'through a reviewed PR or the Stage 5b release with Raja’s explicit approval. Ask Raja; do not work around this hook.\n',
    );
  } else {
    process.stderr.write(`Production gate: could not evaluate this tool call (${e?.message ?? e}); failing closed.\n`);
  }
  process.exit(2);
}
