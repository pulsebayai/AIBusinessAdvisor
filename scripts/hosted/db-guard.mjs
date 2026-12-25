#!/usr/bin/env node
// 01b A8 R1 / N5 / N11: prove the hosted DB URL targets this job's dev project before any step uses it.
//
//   SUPABASE_DB_URL=… SUPABASE_REF=… node scripts/hosted/db-guard.mjs
//
// Reads env only (the URL is never a process argument). Refuses (exit 1, one line, names only:
// never the URL, password or a ref) unless classifyPgUrl(SUPABASE_DB_URL) is
//   - hosted, with ref === SUPABASE_REF and a dev ref in .claude/hooks/refs.json, or
//   - local, outside GitHub Actions (agents' local de-risk runs), or
//   - 01c AC-8: only with E2E_TARGET=staging, hosted with ref === SUPABASE_REF and NOT a dev ref (the
//     staging project; staging-marker.mjs then proves it is marked). Any other E2E_TARGET: rules above.
// On success in Actions it first registers the password with ::add-mask:: (decoded, then raw if
// different), so every later step of the job has it masked, then prints `db-guard: ok`.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { classifyPgUrl } from '../../.claude/hooks/pg-url.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REFS_FILE = path.join(HERE, '..', '..', '.claude', 'hooks', 'refs.json');

const refuse = (msg) => ({ code: 1, lines: [`db-guard: ${msg}`] });

function rawPassword(url) {
  // Text between the first ':' of the userinfo and its '@' (classifyPgUrl allows one '@').
  const afterScheme = url.slice(url.indexOf('://') + 3);
  const end = afterScheme.search(/[/?#]/);
  const authority = end === -1 ? afterScheme : afterScheme.slice(0, end);
  const at = authority.indexOf('@');
  if (at === -1) return '';
  const userinfo = authority.slice(0, at);
  const colon = userinfo.indexOf(':');
  return colon === -1 ? '' : userinfo.slice(colon + 1);
}

/** @returns {{ code: 0 | 1, lines: string[] }} */
export function guard(env, devRefs) {
  try {
    const url = (env.SUPABASE_DB_URL ?? '').trim();
    const ref = (env.SUPABASE_REF ?? '').trim();
    const missing = [];
    if (!url) missing.push('SUPABASE_DB_URL');
    if (!ref) missing.push('SUPABASE_REF');
    if (missing.length) return refuse(`${missing.join(', ')} missing`);

    const inActions = env.GITHUB_ACTIONS === 'true';
    const c = classifyPgUrl(url);
    if (c.kind === 'unreadable') return refuse(`SUPABASE_DB_URL refused: ${c.reason}`);
    if (c.kind === 'local') {
      if (inActions) return refuse('SUPABASE_DB_URL is a local database inside GitHub Actions; refusing');
    } else {
      if (c.ref !== ref) return refuse('SUPABASE_DB_URL project does not match SUPABASE_REF; refusing');
      if ((env.E2E_TARGET ?? '').trim() === 'staging') {
        if (new Set(devRefs).has(c.ref)) return refuse('E2E_TARGET is staging but SUPABASE_DB_URL project is a dev ref; refusing');
      } else if (!new Set(devRefs).has(c.ref)) {
        return refuse('SUPABASE_DB_URL project is not a dev ref in .claude/hooks/refs.json; refusing');
      }
    }

    const lines = [];
    if (inActions) {
      const raw = rawPassword(url);
      if (raw) {
        let decoded;
        try {
          decoded = decodeURIComponent(raw);
        } catch {
          decoded = raw;
        }
        lines.push(`::add-mask::${decoded}`);
        if (decoded !== raw) lines.push(`::add-mask::${raw}`);
      }
    }
    lines.push('db-guard: ok');
    return { code: 0, lines };
  } catch {
    return refuse('could not evaluate; failing closed');
  }
}

function readDevRefs() {
  const refs = JSON.parse(readFileSync(REFS_FILE, 'utf8'));
  if (!Array.isArray(refs.dev)) throw new Error('no dev array');
  return refs.dev;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  let res;
  try {
    res = guard(process.env, readDevRefs());
  } catch {
    res = refuse('.claude/hooks/refs.json is unreadable; failing closed');
  }
  const out = `${res.lines.join('\n')}\n`;
  if (res.code === 0) process.stdout.write(out);
  else process.stderr.write(out);
  process.exitCode = res.code;
}
