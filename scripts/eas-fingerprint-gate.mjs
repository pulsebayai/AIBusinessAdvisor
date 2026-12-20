#!/usr/bin/env node
// 01b AC-6: should deploy-dev start a new EAS dev build?
// Compares the current Android fingerprint (`npx expo-updates fingerprint:generate --platform android`,
// JSON `hash`) with the fingerprint of the newest finished EAS build on profile `dev`
// (`eas build:list … --json`, field `fingerprintHash`). Equal → build=false. Different, no build yet,
// or anything unreadable → build=true (fail-safe towards a fresh build, never towards a skipped one).
// CLI (run from apps/mobile): writes `build=<true|false>` to $GITHUB_OUTPUT and prints a one-line reason.
// Importing the module has no side effects.
import { appendFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';

/** @returns {{ build: boolean, reason: string }} */
export function decide(current, listJson) {
  const cur = typeof current === 'string' ? current.trim() : '';
  if (cur === '') return { build: true, reason: 'current fingerprint unavailable; building' };
  let list;
  try {
    list = JSON.parse(listJson);
  } catch {
    return { build: true, reason: 'EAS build list unreadable; building' };
  }
  if (!Array.isArray(list)) return { build: true, reason: 'EAS build list is not an array; building' };
  if (list.length === 0) return { build: true, reason: 'no finished dev build yet; building' };
  const last = list[0];
  const prev = last && typeof last === 'object' ? last.fingerprintHash : undefined;
  if (typeof prev !== 'string' || prev.trim() === '') {
    return { build: true, reason: 'latest dev build has no fingerprint; building' };
  }
  if (prev === cur) return { build: false, reason: 'fingerprint unchanged since the latest dev build; no build' };
  return { build: true, reason: 'fingerprint changed since the latest dev build; building' };
}

function run(cmd, args) {
  const r = spawnSync(cmd, args, { encoding: 'utf8', maxBuffer: 256 * 1024 * 1024, timeout: 600_000 });
  return r.status === 0 ? r.stdout : '';
}

function currentFingerprint() {
  const out = run('npx', ['expo-updates', 'fingerprint:generate', '--platform', 'android']);
  try {
    const j = JSON.parse(out);
    return typeof j?.hash === 'string' ? j.hash : '';
  } catch {
    return '';
  }
}

function main() {
  const current = currentFingerprint();
  const list = run('eas', [
    'build:list', '--profile', 'dev', '--platform', 'android', '--status', 'finished',
    '--limit', '1', '--json', '--non-interactive',
  ]);
  const d = decide(current, list);
  process.stdout.write(`eas-fingerprint-gate: ${d.reason}\n`);
  if (!process.env.GITHUB_OUTPUT) {
    process.stderr.write('eas-fingerprint-gate: GITHUB_OUTPUT is not set\n');
    return 1;
  }
  appendFileSync(process.env.GITHUB_OUTPUT, `build=${d.build}\n`);
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = main();
}
