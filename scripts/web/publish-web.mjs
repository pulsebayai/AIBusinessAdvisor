#!/usr/bin/env node
// Web channel: publish an already built web export to staging or production. Called only by a release
// workflow, after Raja's approval in its GitHub Environment. `deploy-dev` has its own steps for dev.
// Usage: node scripts/web/publish-web.mjs --target staging|prod --expected-ref <ref> --dist <dir>
// Steps: right environment → no server-side key → app name for the target → eas deploy → live check.
// There is no default target. It runs only in GitHub Actions on main, so nobody publishes from a laptop.
// Exit 0 published and serving this build · 1 refused or failed · 2 bad arguments.
import { spawnSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const DOMAIN = 'aibusinessadvisor';
// `prod` uses Expo's free address for the pilot (Raja, 2026-12-25); an own domain comes before a wider launch.
const TARGETS = {
  staging: { deploy: ['--alias', 'staging'], origin: `https://${DOMAIN}--staging.expo.app`, suffix: ' (staging)', shortSuffix: ' staging' },
  prod: { deploy: ['--prod'], origin: `https://${DOMAIN}.expo.app`, suffix: '', shortSuffix: '' },
};
const here = path.dirname(fileURLToPath(import.meta.url));

class Refused extends Error {
  constructor(message, code = 1) {
    super(message);
    this.code = code;
  }
}

function run(command, args, cwd) {
  const r = spawnSync(command, args, { stdio: 'inherit', cwd });
  if (r.status !== 0) throw new Refused(`${path.basename(args[0] ?? command)} failed; stopped`);
}

/** The installed app is named after its environment, so a staging icon is never taken for the real app. */
function nameFor(manifest, { suffix, shortSuffix }) {
  return {
    ...manifest,
    name: manifest.name.replace(/ \(dev\)$/, '') + suffix,
    short_name: manifest.short_name.replace(/ dev$/, '') + shortSuffix,
  };
}

/** Expo's host sends our `X-Frame-Options: DENY` as the equivalent `frame-ancestors 'none'`, so either one counts. */
function refusesEmbedding(headers) {
  if (headers.get('x-frame-options')?.toUpperCase() === 'DENY') return true;
  return /(^|[;,])\s*frame-ancestors\s+'none'\s*($|[;,])/i.test(headers.get('content-security-policy') ?? '');
}

/** Why the live page is not acceptable, or null when it serves this build and refuses to be embedded. */
async function problemAt(url, bundle) {
  const res = await fetch(url, { signal: AbortSignal.timeout(20_000) });
  if (!res.ok || !(await res.text()).includes(bundle)) return 'does not serve this build';
  if (!refusesEmbedding(res.headers)) return 'can be embedded in another site';
  return null;
}

async function checkLive(origin, bundle) {
  for (const page of ['/', '/sign-in']) {
    let problem;
    // Up to 10 minutes: Expo took about 5 to move the address to a new deploy (2026-12-25).
    for (let attempt = 0; attempt < 60; attempt += 1) {
      if (attempt > 0) await sleep(10_000);
      problem = await problemAt(origin + page, bundle).catch(() => 'does not answer');
      if (!problem) break;
    }
    if (problem) throw new Refused(`${origin}${page} ${problem}`);
    console.log(`publish-web: ${origin}${page} serves this build`);
  }
}

function readArgs() {
  const string = { type: 'string' };
  try {
    const { target, 'expected-ref': ref, dist } = parseArgs({ options: { target: string, 'expected-ref': string, dist: string } }).values;
    if (Object.hasOwn(TARGETS, target ?? '') && ref && dist) return { target, ref, dist: path.resolve(dist) };
  } catch {
    // falls through to the usage message
  }
  throw new Refused('usage: publish-web.mjs --target staging|prod --expected-ref <ref> --dist <dir>', 2);
}

async function main() {
  const { target, ref, dist } = readArgs();
  if (process.env.GITHUB_ACTIONS !== 'true' || process.env.GITHUB_REF !== 'refs/heads/main') {
    throw new Refused('runs only in a GitHub Actions release workflow on main');
  }
  const settings = TARGETS[target];

  run(process.execPath, [path.join(here, 'check-web-build.mjs'), '--target', target, '--expected-ref', ref, '--dist', dist]);
  run(process.execPath, [path.join(here, '..', 'check-bundle-secrets.mjs'), dist]);
  // The app entry is the only index-<hash>.js that every page loads.
  const bundle = /index-[0-9a-f]{32}\.js/.exec(readFileSync(path.join(dist, 'sign-in.html'), 'utf8'))?.[0];
  if (!bundle) throw new Refused('no main bundle found in the web build');
  const manifest = path.join(dist, 'manifest.json');
  writeFileSync(manifest, JSON.stringify(nameFor(JSON.parse(readFileSync(manifest, 'utf8')), settings), null, 2));

  // eas joins --export-dir to the app folder, even an absolute path, so it gets the path from there.
  const app = path.join(here, '..', '..', 'apps', 'mobile');
  run('eas', ['deploy', '--dev-domain', DOMAIN, ...settings.deploy, '--export-dir', path.relative(app, dist), '--non-interactive'], app);
  await checkLive(settings.origin, bundle);
}

try {
  await main();
} catch (err) {
  console.error(`publish-web: ${err.message}`);
  process.exitCode = err.code === 2 ? 2 : 1;
}
