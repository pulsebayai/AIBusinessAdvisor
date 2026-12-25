#!/usr/bin/env node
// Web channel, fix 1: write a content policy into the exported web page, so the browser runs only this
// app's own scripts and talks only to this app's own servers (Supabase, Sentry). Runs at the end of
// the root `build:web`, so every web e2e test runs under the policy. (Root, not apps/mobile: Expo's native
// fingerprint covers apps/mobile's scripts, so a change there forces a new Android build.)
// Usage: node scripts/web/web-csp.mjs <export dir>   (reads EXPO_PUBLIC_SUPABASE_URL, EXPO_PUBLIC_SENTRY_DSN)
// The policy names the exact Supabase host, never *.supabase.co: anyone can own a Supabase project.
// `frame-ancestors` is ignored in a <meta> policy; embedding is refused by a response header instead.
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const ANCHOR = '<meta charset="utf-8" />';

/** Origin of an https URL (http only for a loopback host, for local tests). Throws without echoing the value. */
function origin(name, value) {
  let u;
  try {
    u = new URL(value ?? '');
  } catch {
    throw new Error(`${name} is missing or not a URL`);
  }
  const local = u.protocol === 'http:' && (u.hostname === '127.0.0.1' || u.hostname === 'localhost');
  if (u.protocol !== 'https:' && !local) throw new Error(`${name} is not https`);
  return u.origin;
}

export function buildPolicy(env) {
  const connect = ["'self'", origin('EXPO_PUBLIC_SUPABASE_URL', env.EXPO_PUBLIC_SUPABASE_URL)];
  if (env.EXPO_PUBLIC_SENTRY_DSN) connect.push(origin('EXPO_PUBLIC_SENTRY_DSN', env.EXPO_PUBLIC_SENTRY_DSN));
  return [
    "default-src 'none'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'", // react-native-web writes its styles into the page
    "img-src 'self' data:",
    "font-src 'self'",
    "manifest-src 'self'",
    `connect-src ${connect.join(' ')}`,
    "base-uri 'none'",
    "form-action 'none'",
  ].join('; ');
}

/** The page with the policy as its first tag after the charset, before any script. */
export function addPolicy(html, policy) {
  if (html.includes('http-equiv="Content-Security-Policy"')) throw new Error('the page already has a policy');
  if (html.split(ANCHOR).length !== 2) throw new Error('charset tag not found exactly once');
  return html.replace(ANCHOR, `${ANCHOR}\n    <meta http-equiv="Content-Security-Policy" content="${policy}" />`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    if (process.argv.length !== 3) throw new Error('usage: web-csp.mjs <export dir>');
    const file = path.join(process.argv[2], 'index.html');
    writeFileSync(file, addPolicy(readFileSync(file, 'utf8'), buildPolicy(process.env)));
    console.log('web-csp: policy written');
  } catch (err) {
    console.error(`web-csp: ${err.code === 'ENOENT' ? 'no index.html in the export' : err.message}`);
    process.exitCode = 1;
  }
}
