#!/usr/bin/env node
// Test helper (tester-owned): run `export async function run(argv, env, fetchImpl)` of a script with a
// fake Supabase admin API, in a child process (the CJS Jest project needs no ESM mode).
// Usage: node tests/scripts/helpers/run-with-fetch.mjs <module path> <scenario.json>
// scenario: { argv: string[], env: {}, users: [{ id, email }], failDeleteIds?: string[], callsOut: path }
// - GET  <any>/auth/v1/admin/users?page=<n>&per_page=<k> → 200 { users: <page n of the current store> }
// - DELETE <any>/auth/v1/admin/users/<id> → 200 {} and removes the user, or 500 when id ∈ failDeleteIds
// - anything else → 404
// Every call is recorded as { method, url } and written to `callsOut` (never to stdout).
// The script's own stdout/stderr pass through; the process exits with run()'s return value.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [modPath, scenarioPath] = process.argv.slice(2);
const sc = JSON.parse(readFileSync(scenarioPath, 'utf8'));
let store = [...sc.users];
const fail = new Set(sc.failDeleteIds ?? []);
const calls = [];
const json = (status, body) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

async function fakeFetch(input, init = {}) {
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
  const method = (init.method ?? (typeof input === 'object' && 'method' in input ? input.method : 'GET')).toUpperCase();
  calls.push({ method, url });
  writeFileSync(sc.callsOut, JSON.stringify(calls));
  const u = new URL(url);
  if (method === 'GET' && u.pathname === '/auth/v1/admin/users') {
    const page = Number(u.searchParams.get('page') ?? '1');
    const per = Number(u.searchParams.get('per_page') ?? '50');
    return json(200, { aud: 'authenticated', users: store.slice((page - 1) * per, page * per) });
  }
  const m = /^\/auth\/v1\/admin\/users\/([^/]+)$/.exec(u.pathname);
  if (method === 'DELETE' && m) {
    const id = decodeURIComponent(m[1]);
    if (fail.has(id)) return json(500, { msg: 'synthetic failure' });
    store = store.filter((x) => x.id !== id);
    return json(200, {});
  }
  return json(404, { msg: 'not found' });
}

writeFileSync(sc.callsOut, '[]');
let code;
try {
  const mod = await import(pathToFileURL(path.resolve(modPath)).href);
  if (typeof mod.run !== 'function') throw new Error('export "run" is not a function');
  code = await mod.run(sc.argv, sc.env, fakeFetch);
} catch (e) {
  process.stderr.write(`HARNESS: ${String(e?.message ?? e).split('\n')[0]}\n`);
  code = 99;
}
process.exitCode = typeof code === 'number' ? code : 98;
