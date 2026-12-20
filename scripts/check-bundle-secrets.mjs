#!/usr/bin/env node
// AC-25 (NFR-Sec): fail the build if the app bundle holds a server-side key marker.
// Usage: node scripts/check-bundle-secrets.mjs <dir>
// Exit 0: no match. Exit 1: a match (stderr names each offending file + marker type, value
// redacted to 10 chars) or a bad/missing dir.
import { Buffer } from 'node:buffer';
import { spawnSync } from 'node:child_process';
import { accessSync, constants, readdirSync, readFileSync, statSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// Marker types (spec "Bundle secrets check (A7)"). A matched value is never printed beyond its
// first 10 characters, so a leaked key does not land in CI logs.
// `sb_secret_` counts only when followed by >= 16 key characters (A6: real secret keys carry
// ~30 base64url chars). supabase-js ships the bare prefix as a literal
// (`e.startsWith("sb_secret_")`), which is not key material.
// 01b A5: Hermes bytecode stores strings back to back, so its raw bytes are not scanned for
// `sb_secret`; every marker runs on each string-table entry instead (see scanHermes).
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

// ---- 01b A5: Hermes bytecode, scanned per string-table entry -------------------------------
const HERMES_MAGIC = Buffer.from([0xc6, 0x1f, 0xbc, 0x03, 0xc1, 0x03, 0x19, 0x1f]);
const RAW_ONLY_FOR_HERMES = new Set(['literal', 'sentry_token', 'service_role_jwt']);

class HermesReadError extends Error {}

const isHermes = (buf) => buf.length >= HERMES_MAGIC.length && buf.subarray(0, 8).equals(HERMES_MAGIC);

let hermescPath; // resolved once; undefined = not yet, null = not found
function resolveHermesc() {
  if (hermescPath !== undefined) return hermescPath;
  hermescPath = null;
  try {
    const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
    const fromMobile = createRequire(path.join(repo, 'apps/mobile/package.json'));
    const rnDir = path.dirname(fromMobile.resolve('react-native/package.json'));
    const fromRn = createRequire(path.join(rnDir, 'package.json'));
    const pkgDir = path.dirname(fromRn.resolve('hermes-compiler/package.json'));
    const sub =
      process.platform === 'win32'
        ? 'win64-bin/hermesc.exe'
        : process.platform === 'darwin'
          ? 'osx-bin/hermesc'
          : 'linux64-bin/hermesc';
    const bin = path.join(pkgDir, 'hermesc', sub);
    accessSync(bin, constants.X_OK);
    hermescPath = bin;
  } catch {
    hermescPath = null;
  }
  return hermescPath;
}

const TABLE_LINE = /^([si])(\d+)\[(ASCII|UTF-16), (\d+)\.\.(-?\d+)\](?: #[0-9A-F]+)?: (.*)$/;
const decodeHexEscapes = (s) => s.replace(/\\x([0-9A-Fa-f]{2})/g, (_, h) => String.fromCharCode(parseInt(h, 16)));

/** The strings of a Hermes bytecode file, from hermesc's own dump. Throws HermesReadError (fixed phrases only). */
function hermesStrings(file) {
  const bin = resolveHermesc();
  if (!bin) throw new HermesReadError('hermesc not found');
  const res = spawnSync(bin, ['-b', '-dump-bytecode', file], {
    encoding: 'latin1',
    maxBuffer: 512 * 1024 * 1024,
    timeout: 120_000,
  });
  if (res.error) {
    throw new HermesReadError(res.error.code === 'ETIMEDOUT' ? 'hermesc timed out' : 'hermesc could not run');
  }
  if (res.status !== 0) throw new HermesReadError(`hermesc exited ${res.status ?? res.signal ?? 'abnormally'}`);
  const lines = res.stdout.split('\n');
  let count = null;
  for (const line of lines) {
    const m = /^\s*String count: (\d+)$/.exec(line);
    if (m) {
      count = Number(m[1]);
      break;
    }
  }
  if (count === null) throw new HermesReadError('no String count line');
  const start = lines.findIndex((l) => l === 'Global String Table:');
  if (start < 0) throw new HermesReadError('no Global String Table line');
  const strings = [];
  let entries = 0;
  for (let i = start + 1; i < lines.length && lines[i] !== ''; i++) {
    const m = TABLE_LINE.exec(lines[i]);
    if (!m) throw new HermesReadError(`unexpected dump line ${i + 1}`);
    entries++;
    const content = m[6];
    if (m[3] === 'ASCII') {
      strings.push(content);
      const decoded = decodeHexEscapes(content);
      if (decoded !== content) strings.push(decoded);
    } else {
      if (!/^(\\x[0-9A-F]{2})*$/.test(content)) throw new HermesReadError(`bad UTF-16 entry line ${i + 1}`);
      const bytes = Buffer.from(content.replaceAll('\\x', ''), 'hex');
      if (bytes.length % 2 !== 0) throw new HermesReadError(`odd UTF-16 length line ${i + 1}`);
      strings.push(bytes.toString('utf16le'));
    }
  }
  if (entries !== count) throw new HermesReadError(`count ${entries} != ${count}`);
  return strings;
}

/** Findings for a Hermes file: every marker per string; literal/sentry_token/JWT also on raw bytes. */
function scanHermes(file, buf) {
  const byType = new Map();
  const add = (f) => {
    if (!byType.has(f.type)) byType.set(f.type, f);
  };
  for (const s of hermesStrings(file)) for (const f of findMarkers(s)) add(f);
  for (const f of findMarkers(buf.toString('latin1'))) if (RAW_ONLY_FOR_HERMES.has(f.type)) add(f);
  return [...byType.values()];
}

const offenders = [];
const unreadable = [];
for (const file of walk(dir)) {
  const rel = path.relative(dir, file);
  const buf = readFileSync(file);
  let found;
  if (isHermes(buf)) {
    try {
      found = scanHermes(file, buf);
    } catch (err) {
      if (!(err instanceof HermesReadError)) throw err;
      unreadable.push({ file: rel, reason: err.message });
      continue;
    }
  } else {
    // latin1 keeps every byte, so any non-Hermes binary is scanned too.
    found = findMarkers(buf.toString('latin1'));
  }
  for (const f of found) offenders.push({ file: rel, ...f });
}

for (const u of unreadable) {
  console.error(`check-bundle-secrets: ${u.file}: cannot read Hermes string table (${u.reason})`);
}
if (offenders.length > 0 || unreadable.length > 0) {
  for (const o of offenders) {
    console.error(`check-bundle-secrets: ${o.file}: ${o.type} marker "${o.preview}"`);
  }
  const files = new Set(offenders.map((o) => o.file)).size;
  if (files > 0) console.error(`check-bundle-secrets: ${files} file(s) hold a server-side key marker; the bundle may hold only the publishable key.`);
  process.exit(1);
}
console.log(`check-bundle-secrets: OK (${dir})`);
