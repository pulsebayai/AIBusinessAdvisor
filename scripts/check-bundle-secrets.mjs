#!/usr/bin/env node
// AC-25 (NFR-Sec): fail the build if the app bundle holds a server-side key marker.
// Usage: node scripts/check-bundle-secrets.mjs <dir>
// Exit 0: no match. Exit 1: a match (stderr names each offending file) or a bad/missing dir.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';

// `sb_secret_` counts only when followed by >= 16 key characters (real secret keys carry
// ~30 base64url chars). supabase-js ships the bare prefix as a literal
// (`e.startsWith("sb_secret_")`), and Hermes packs it next to other strings in the .hbc
// string table (e.g. "sb_secret_storedError …"); neither is key material.
const PATTERN = /service_role|SERVICE_ROLE|sb_secret_[A-Za-z0-9_-]{16,}/;

function* walk(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) yield* walk(full);
    else if (entry.isFile()) yield full;
  }
}

const dir = process.argv[2];
if (!dir) {
  console.error('check-bundle-secrets: usage: node scripts/check-bundle-secrets.mjs <dir>');
  process.exit(1);
}
let isDir = false;
try {
  isDir = statSync(dir).isDirectory();
} catch {
  isDir = false;
}
if (!isDir) {
  console.error(`check-bundle-secrets: not a directory: ${dir}`);
  process.exit(1);
}

const offenders = [];
for (const file of walk(dir)) {
  // latin1 keeps every byte, so binary bundles (e.g. Hermes .hbc) are scanned too.
  const text = readFileSync(file).toString('latin1');
  const m = PATTERN.exec(text);
  if (m) offenders.push({ file: path.relative(dir, file), marker: m[0] });
}

if (offenders.length > 0) {
  for (const o of offenders) {
    console.error(`check-bundle-secrets: "${o.marker}" found in ${o.file}`);
  }
  console.error(`check-bundle-secrets: ${offenders.length} file(s) hold a server-side key marker; the bundle may hold only the publishable key.`);
  process.exit(1);
}
console.log(`check-bundle-secrets: OK (${dir})`);
