#!/usr/bin/env node
/**
 * 01b A10 R2: filter raw pgTAP output for the public Actions log of `regression.yml` `db`.
 * The repo is public, so the job log carries names and results only; diagnostics (have/want,
 * Extra/Missing records, DETAIL/HINT/CONTEXT) stay in the `db-junit` artifact.
 *
 * Usage: node scripts/hosted/tap-log.mjs < file.tap   (reads stdin, prints, exit 0; 1 on read error)
 */
import { readFileSync, realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const KEEP = [
  /^1\.\.\d+$/,
  /^(not )?ok \d+\b.*$/,
  /^# Looks like you .*$/,
  /^psql:[^:]+:\d+: (ERROR|FATAL|WARNING): .*$/,
];
const EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;
const MAX = 200;

function redact(line) {
  return line.replace(EMAIL, (m) => (m.toLowerCase().endsWith('.test') ? m : '<email>'));
}

/** @param {string} text raw TAP (psql stdout + stderr) @returns {string[]} lines for the log */
export function tapLog(text) {
  const lines = String(text ?? '')
    .split('\n')
    .map((l) => l.replace(/\r$/, ''))
    .filter((l) => l.trim() !== '');
  if (lines.length === 0) return ['tap-log: no TAP output'];
  const out = [];
  let withheld = 0;
  for (const l of lines) {
    if (KEEP.some((re) => re.test(l))) out.push(redact(l).slice(0, MAX));
    else withheld += 1;
  }
  out.push(`tap-log: ${out.length} line(s) shown, ${withheld} diagnostic line(s) withheld`);
  return out;
}

// CLI guard by real path: works when the folder is copied elsewhere and when tmp dirs are symlinks.
function isMain() {
  if (!process.argv[1]) return false;
  try {
    return realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return false;
  }
}

if (isMain()) {
  let text;
  try {
    text = readFileSync(0, 'utf8');
  } catch {
    process.stderr.write('tap-log: could not read stdin\n');
    process.exit(1);
  }
  process.stdout.write(`${tapLog(text).join('\n')}\n`);
}
