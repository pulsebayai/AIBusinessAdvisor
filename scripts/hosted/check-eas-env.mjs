#!/usr/bin/env node
// 01b A17 F3: validate the EAS `development` EXPO_PUBLIC_* values before `eas update` inlines them.
//
//   eas env:exec development "node ../../scripts/hosted/check-eas-env.mjs --expected-ref <dev ref>" --non-interactive
//
// The expected ref is a command-line argument (EAS variables override the runner env, so an env
// var could be shadowed). Rules per variable (first failing rule wins, all variables reported):
// EXPO_PUBLIC_SUPABASE_URL = https://<expected ref>.supabase.co (no path, port, query, credentials);
// EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY = sb_publishable_… without whitespace; EXPO_PUBLIC_APP_ENV
// = dev exactly; EXPO_PUBLIC_SENTRY_DSN = https://<key>@<host>/<project>.
// Exit 0 + OK line on stdout; exit 1 + one `::error` line per problem on stderr; exit 2 on bad
// arguments. The only value ever printed is the passing URL's host (the dev ref, public in
// refs.json); never a failing URL, the key, the DSN or any other variable.
//
// 01c AC-19, release builds (release-app.yml), on the variables pulled from the target's EAS environment:
//   node --env-file=<pulled file> scripts/hosted/check-eas-env.mjs --target <staging|prod> --expected-ref <ref>
// Same rules, except: the ref must not be a dev ref, EXPO_PUBLIC_APP_ENV is staging or production,
// EXPO_PUBLIC_SUPPORT_CONTACT must be set, and the host is not printed either. Without --target nothing changes.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REFS_FILE = path.join(HERE, '..', '..', '.claude', 'hooks', 'refs.json');

const URL_VAR = 'EXPO_PUBLIC_SUPABASE_URL';
const KEY_VAR = 'EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY';
const APP_ENV_VAR = 'EXPO_PUBLIC_APP_ENV';
const DSN_VAR = 'EXPO_PUBLIC_SENTRY_DSN';
const CONTACT_VAR = 'EXPO_PUBLIC_SUPPORT_CONTACT';
const TARGETS = {
  dev: { easEnv: 'development', appEnv: 'dev' },
  staging: { easEnv: 'preview', appEnv: 'staging' },
  prod: { easEnv: 'production', appEnv: 'production' },
};
const KEY_PREFIX = 'sb_publishable_';

const USAGE = 'check-eas-env: usage: check-eas-env.mjs --expected-ref <dev ref>';
const NOT_DEV = 'check-eas-env: --expected-ref is not a dev ref (refs.json)';
const RELEASE_USAGE = 'check-eas-env: usage: check-eas-env.mjs --target <staging|prod> --expected-ref <ref>';
const IS_DEV = 'check-eas-env: --expected-ref is a dev ref; a release build never uses the dev project';
const fixLine = (easEnv) =>
  `check-eas-env: fix the EAS environment '${easEnv}' variables (Expo dashboard); see sdlc/releases/README.md`;

function parseUrl(value) {
  try {
    return new URL(value);
  } catch {
    return null;
  }
}

function checkSupabaseUrl(value, expectedRef, target) {
  if (value === undefined || value === null || value === '') return { reason: 'missing' };
  if (value !== value.trim()) return { reason: 'has leading or trailing whitespace' };
  const u = parseUrl(value);
  if (!u) return { reason: 'is not a valid URL' };
  if (u.protocol !== 'https:') return { reason: 'is not https' };
  if (u.username || u.password || u.port || u.search || u.hash || u.pathname !== '/') {
    return { reason: 'must be https://<ref>.supabase.co with no path, port, query or credentials' };
  }
  if (u.hostname !== `${expectedRef}.supabase.co`) return { reason: `host is not the ${target} project (SUPABASE_REF)` };
  return { host: u.hostname };
}

function checkKey(value) {
  if (value === undefined || value === null || value === '') return 'missing';
  if (/\s/.test(value)) return 'contains whitespace';
  if (!value.startsWith(KEY_PREFIX) || value.length === KEY_PREFIX.length) {
    return 'is not a publishable key (sb_publishable_…)';
  }
  return null;
}

function checkAppEnv(value, expected) {
  return value === expected ? null : `must be ${expected}`;
}

function checkDsn(value) {
  if (value === undefined || value === null || value === '') return 'missing';
  const u = parseUrl(value);
  if (!u) return 'is not a valid URL';
  if (u.protocol !== 'https:') return 'is not https';
  if (!u.username || u.pathname === '/' || u.pathname === '') {
    return 'is not a Sentry DSN (https://<key>@<host>/<project>)';
  }
  return null;
}

/** Pure: returns { problems: [{ name, reason }], host } for the given env, expected ref and target. */
export function checkEasEnv(env, expectedRef, target = 'dev') {
  const problems = [];
  let host = null;

  const url = checkSupabaseUrl(env[URL_VAR], expectedRef, target);
  if (url.reason) problems.push({ name: URL_VAR, reason: url.reason });
  else host = url.host;

  const key = checkKey(env[KEY_VAR]);
  if (key) problems.push({ name: KEY_VAR, reason: key });

  const appEnv = checkAppEnv(env[APP_ENV_VAR], TARGETS[target].appEnv);
  if (appEnv) problems.push({ name: APP_ENV_VAR, reason: appEnv });

  const dsn = checkDsn(env[DSN_VAR]);
  if (dsn) problems.push({ name: DSN_VAR, reason: dsn });

  if (target !== 'dev' && !(env[CONTACT_VAR] ?? '').trim()) problems.push({ name: CONTACT_VAR, reason: 'missing' });

  return { problems, host };
}

/** { ref, target } ('dev' when --target is absent), or null on any unknown, repeated or malformed argument. */
function parseArgs(argv) {
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    const m = /^--(expected-ref|target)(?:=(.*))?$/.exec(argv[i]);
    if (!m || m[1] in o) return null;
    const value = m[2] ?? argv[++i];
    if (value === undefined) return null;
    o[m[1]] = value;
  }
  const { 'expected-ref': ref, target = 'dev' } = o;
  if (!/^[a-z]{20}$/.test(ref ?? '') || !Object.hasOwn(TARGETS, target)) return null;
  return { ref, target };
}

function devRefs() {
  const refs = JSON.parse(readFileSync(REFS_FILE, 'utf8'));
  return new Set(Array.isArray(refs.dev) ? refs.dev : []);
}

/** Returns { code, out, err } for the given argv and env. Pure apart from reading refs.json. */
export function run(argv, env) {
  const args = parseArgs(argv);
  if (!args) return { code: 2, out: '', err: argv.some((a) => a.startsWith('--target')) ? RELEASE_USAGE : USAGE };
  const { ref, target } = args;
  const { easEnv, appEnv } = TARGETS[target];
  let dev;
  try {
    dev = devRefs();
  } catch {
    dev = new Set();
  }
  if (target === 'dev' && !dev.has(ref)) return { code: 2, out: '', err: NOT_DEV };
  // An empty list means refs.json could not be read: a release then cannot rule out the dev project.
  if (target !== 'dev' && (dev.size === 0 || dev.has(ref))) return { code: 2, out: '', err: IS_DEV };

  const { problems, host } = checkEasEnv(env, ref, target);
  if (problems.length > 0) {
    const lines = problems.map((p) => `::error title=check-eas-env::EAS environment '${easEnv}': ${p.name} ${p.reason}`);
    lines.push(fixLine(easEnv));
    return { code: 1, out: '', err: lines.join('\n') };
  }
  const shown = target === 'dev' ? `Supabase host ${host}` : `the ${target} project`;
  return {
    code: 0,
    out: `check-eas-env: EAS environment '${easEnv}' OK (${shown}, APP_ENV ${appEnv}, publishable key and Sentry DSN present)`,
    err: '',
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = run(process.argv.slice(2), process.env);
  if (r.out) process.stdout.write(r.out + '\n');
  if (r.err) process.stderr.write(r.err + '\n');
  process.exitCode = r.code;
}
