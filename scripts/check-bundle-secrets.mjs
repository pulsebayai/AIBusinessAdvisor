#!/usr/bin/env node
// AC-25 (NFR-Sec): fail the build if the app bundle holds a server-side key marker.
// Usage: node scripts/check-bundle-secrets.mjs <dir>
// Exit 0: no match. Exit 1: a match (stderr names each offending file + marker type, value
// redacted to 10 chars) or a bad/missing dir.
import { Buffer } from 'node:buffer';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';

// Marker types (spec "Bundle secrets check (A7)"). A matched value is never printed beyond its
// first 10 characters, so a leaked key does not land in CI logs.
// `sb_secret_` counts only when followed by >= 16 key characters (A6: real secret keys carry
// ~30 base64url chars). supabase-js ships the bare prefix as a literal
// (`e.startsWith("sb_secret_")`), and Hermes packs it next to other strings in the .hbc
// string table (e.g. "sb_secret_storedError …"); neither is key material.
const MARKERS = [
  { type: 'literal', re: /service_role|SERVICE_ROLE/ },
  { type: 'sb_secret', re: /sb_secret_[A-Za-z0-9_-]{16,}/ },
  // 01b AC-29: Sentry org (`sntrys_`) and user (`sntryu_`) auth tokens. The DSN is public by design.
  { type: 'sentry_token', re: /sntry[su]_[A-Za-z0-9_+/=-]{20,}/ },
];
// A JWT counts only when its payload decodes to JSON with role === "service_role"; the public
// anon JWT is expected in the bundle.
const JWT = /eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g;

function isServiceRoleJwt(token) {
  try {
    const payload = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));
    return payload !== null && typeof payload === 'object' && payload.role === 'service_role';
  } catch {
    return false; // not JSON: not a finding; the error text (which may echo input) is dropped
  }
}

const redact = (value) => `${value.slice(0, 10)}…`;

/** One finding per marker type: { type, preview } with the value redacted. */
function findMarkers(text) {
  const found = [];
  for (const { type, re } of MARKERS) {
    const m = re.exec(text);
    if (m) found.push({ type, preview: redact(m[0]) });
  }
  for (const m of text.matchAll(JWT)) {
    if (isServiceRoleJwt(m[0])) {
      found.push({ type: 'service_role_jwt', preview: redact(m[0]) });
      break;
    }
  }
  return found;
}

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
  for (const f of findMarkers(text)) offenders.push({ file: path.relative(dir, file), ...f });
}

if (offenders.length > 0) {
  for (const o of offenders) {
    console.error(`check-bundle-secrets: ${o.file}: ${o.type} marker "${o.preview}"`);
  }
  const files = new Set(offenders.map((o) => o.file)).size;
  console.error(`check-bundle-secrets: ${files} file(s) hold a server-side key marker; the bundle may hold only the publishable key.`);
  process.exit(1);
}
console.log(`check-bundle-secrets: OK (${dir})`);
