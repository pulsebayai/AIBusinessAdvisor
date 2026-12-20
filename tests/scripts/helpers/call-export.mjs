#!/usr/bin/env node
// Test helper (tester-owned): call a named export of an ESM script in a child process, so the
// CJS Jest project needs no ESM mode. Usage:
//   node tests/scripts/helpers/call-export.mjs <module path> <export name> '<JSON array of args>'
// Prints one JSON line: { ok: true, value } or { ok: false, error }. Awaits promises.
// The module must not run its CLI on import (guard with `import.meta.url === pathToFileURL(argv[1])`).
import { pathToFileURL } from 'node:url';
import path from 'node:path';

const [modPath, exportName, argsJson = '[]'] = process.argv.slice(2);
try {
  const mod = await import(pathToFileURL(path.resolve(modPath)).href);
  if (typeof mod[exportName] !== 'function') throw new Error(`export "${exportName}" is not a function`);
  const value = await mod[exportName](...JSON.parse(argsJson));
  process.stdout.write(`${JSON.stringify({ ok: true, value })}\n`);
} catch (e) {
  process.stdout.write(`${JSON.stringify({ ok: false, error: String(e?.message ?? e).split('\n')[0] })}\n`);
}
