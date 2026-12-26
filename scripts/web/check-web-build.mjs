#!/usr/bin/env node
// Web channel: refuse to publish a web build to the wrong environment.
// Usage: node scripts/web/check-web-build.mjs --target dev|staging|prod --expected-ref <ref> --dist <dir>
// Fails unless every page's policy and scripts name exactly the target's Supabase project, and the ref is a
// dev ref (refs.json) for `dev` and not one for staging or prod. Every argument is required.
// Exit 0 OK · 1 wrong build · 2 bad arguments. Never prints a ref found in the build.
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const REFS = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '.claude', 'hooks', 'refs.json');
const stop = (code, message) => {
  console.error(`check-web-build: ${message}`);
  process.exit(code);
};

let args;
try {
  const string = { type: 'string' };
  args = parseArgs({ options: { target: string, 'expected-ref': string, dist: string } }).values;
} catch {
  args = {};
}
const { target, 'expected-ref': ref, dist } = args;
if (!['dev', 'staging', 'prod'].includes(target) || !/^[a-z]{20}$/.test(ref ?? '') || !dist) {
  stop(2, 'usage: check-web-build.mjs --target dev|staging|prod --expected-ref <ref> --dist <dir>');
}
const isDevRef = JSON.parse(readFileSync(REFS, 'utf8')).dev.includes(ref);
if (isDevRef !== (target === 'dev')) stop(1, `--expected-ref does not belong to target ${target}`);

const refsIn = (text) => new Set([...text.matchAll(/([a-z0-9]+)\.supabase\.co\b/g)].map((m) => m[1]));
const only = (found) => found.size === 1 && found.has(ref);
let pages;
let scripts;
try {
  const names = readdirSync(dist, { recursive: true }).filter((f) => f.endsWith('.html'));
  if (!names.includes('index.html')) throw new Error('no start page');
  pages = names.map((f) => readFileSync(path.join(dist, f), 'utf8'));
  const js = path.join(dist, '_expo', 'static', 'js', 'web');
  scripts = readdirSync(js).filter((f) => f.endsWith('.js')).map((f) => readFileSync(path.join(js, f), 'utf8')).join('\n');
} catch {
  stop(1, 'the web export is missing or incomplete');
}
const policyOf = (page) => /<meta http-equiv="Content-Security-Policy" content="([^"]+)"/.exec(page)?.[1] ?? '';
if (!pages.every((p) => only(refsIn(policyOf(p))))) stop(1, `a page's policy does not name exactly the ${target} project`);
if (!only(refsIn(scripts))) stop(1, `the scripts do not name exactly the ${target} project`);
console.log(`check-web-build: OK for ${target}`);
