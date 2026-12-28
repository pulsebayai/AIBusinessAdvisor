/**
 * Sentry PII scrubbing (01b AC-26 + A4). Pure; never throws: on any internal error the event or
 * breadcrumb is dropped (`null`).
 * - Patterns replaced with "[redacted]" in messages, exception values, breadcrumb messages and every
 *   string at any depth under request, extra, contexts, tags and breadcrumbs[].data: email addresses,
 *   JWT-shaped strings, sb_publishable_/sb_secret_ keys, any 6-digit or 8-digit number, otpauth:// addresses.
 * - Values of sensitive keys (email, otp, code, token, apikey, authorization, password, cookie,
 *   session, …) are replaced whole, at any depth in the same places.
 * - URL query strings are removed (request.url, breadcrumb data.url/to/from), except the
 *   dev canary nonce `sentry_canary=<16 hex>`.
 * - Breadcrumbs of category `ui.*` or `touch` are dropped by `scrubBreadcrumb` (06b AC-18).
 * - event.user is deleted; request.data and request.cookies are dropped.
 * A6: `message` (string), `logentry.message`/`formatted` and exception values are pattern-scrubbed; an
 *   object `message` gets the logentry treatment; any other `message`/`logentry` type is deleted.
 *   `logentry.params` are deep-scrubbed and 6-digit integer params redacted (non-array params
 *   deleted). Stack-frame `vars` are deleted (exception and thread stacktraces).
 *   `request.query_string` is deleted in any form.
 */
import type { Breadcrumb, ErrorEvent } from '@sentry/react-native';

const R = '[redacted]';
const SENSITIVE_KEY = /(e-?mail|otp|code|token|access_token|refresh_token|apikey|authorization|password|cookie|session)/i;
// Order matters: JWTs and keys first (their segments may hold digits), then emails, then 6 digits.
const PATTERNS: RegExp[] = [
  /eyJ[A-Za-z0-9_-]*\.eyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]*/g,
  /sb_(?:publishable|secret)_[A-Za-z0-9_-]+/g,
  /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g,
  /\b\d{6}\b/g,
  // 09: an owner's access code, and the address that holds an authenticator key.
  /\b\d{8}\b/g,
  /otpauth:\/\/\S+/gi,
];
const CANARY = /^[a-f0-9]{16}$/;
const MAX_DEPTH = 20;

export function scrubText(s: string): string {
  let out = s;
  for (const re of PATTERNS) out = out.replace(re, R);
  return out;
}

/** Remove the query string (and fragment), keeping only a valid `sentry_canary` nonce. */
export function stripQuery(url: string): string {
  const q = url.indexOf('?');
  const h = url.indexOf('#');
  const cut = q >= 0 ? q : h;
  if (cut < 0) return scrubText(url);
  const base = url.slice(0, cut);
  let keep = '';
  if (q >= 0) {
    const query = url.slice(q + 1, h > q ? h : undefined);
    for (const part of query.split('&')) {
      const [k, v] = part.split('=');
      if (k === 'sentry_canary' && v !== undefined && CANARY.test(v)) {
        keep = `?sentry_canary=${v}`;
        break;
      }
    }
  }
  return scrubText(base) + keep;
}

/** Deep scrub: sensitive keys → [redacted]; strings → patterns; numbers/booleans kept. Mutates. */
function scrubDeep(value: unknown, depth = 0): unknown {
  if (typeof value === 'string') return scrubText(value);
  if (value === null || typeof value !== 'object') return value;
  if (depth > MAX_DEPTH) return R;
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) value[i] = scrubDeep(value[i], depth + 1);
    return value;
  }
  const obj = value as Record<string, unknown>;
  for (const key of Object.keys(obj)) {
    obj[key] = SENSITIVE_KEY.test(key) ? R : scrubDeep(obj[key], depth + 1);
  }
  return obj;
}

function scrubUrlFields(data: Record<string, unknown>): void {
  for (const k of ['url', 'to', 'from']) {
    if (typeof data[k] === 'string') data[k] = stripQuery(data[k] as string);
  }
}

function scrubBreadcrumbInPlace(b: Breadcrumb): Breadcrumb {
  if (typeof b.message === 'string') b.message = scrubText(b.message);
  if (b.data && typeof b.data === 'object') {
    scrubUrlFields(b.data as Record<string, unknown>);
    b.data = scrubDeep(b.data) as Breadcrumb['data'];
  }
  return b;
}

function isPlainObject(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function scrubParam(p: unknown): unknown {
  if (typeof p === 'number' && Number.isInteger(p) && p >= 100000 && p <= 999999) return R;
  return scrubDeep(p);
}

/** A6 logentry treatment (also used for an object-form `message`). Mutates. */
function scrubLogentry(entry: Record<string, unknown>): Record<string, unknown> {
  for (const key of Object.keys(entry)) {
    const v = entry[key];
    if (key === 'message' || key === 'formatted') {
      if (typeof v === 'string') entry[key] = scrubText(v);
      else delete entry[key];
    } else if (key === 'params') {
      if (Array.isArray(v)) entry.params = v.map(scrubParam);
      else delete entry.params;
    } else {
      entry[key] = SENSITIVE_KEY.test(key) ? R : scrubDeep(v);
    }
  }
  return entry;
}

function dropFrameVars(holder: unknown): void {
  const values = isPlainObject(holder) ? holder.values : undefined;
  if (!Array.isArray(values)) return;
  for (const v of values) {
    const frames = isPlainObject(v) && isPlainObject(v.stacktrace) ? v.stacktrace.frames : undefined;
    if (!Array.isArray(frames)) continue;
    for (const f of frames) if (isPlainObject(f)) delete f.vars;
  }
}

export function scrubEvent(event: ErrorEvent): ErrorEvent | null {
  try {
    const e = event as ErrorEvent & Record<string, unknown>;
    delete e.user;
    if ('message' in e) {
      const m: unknown = e.message;
      if (typeof m === 'string') e.message = scrubText(m);
      else if (isPlainObject(m)) (e as Record<string, unknown>).message = scrubLogentry(m);
      else delete e.message;
    }
    if ('logentry' in e) {
      const l: unknown = e.logentry;
      if (isPlainObject(l)) (e as Record<string, unknown>).logentry = scrubLogentry(l);
      else delete e.logentry;
    }
    for (const ex of e.exception?.values ?? []) {
      if (typeof ex.value === 'string') ex.value = scrubText(ex.value);
    }
    dropFrameVars(e.exception);
    dropFrameVars(e.threads);
    if (e.request && typeof e.request === 'object') {
      const req = e.request as Record<string, unknown>;
      delete req.data;
      delete req.cookies;
      if (typeof req.url === 'string') req.url = stripQuery(req.url);
      delete req.query_string;
      for (const k of Object.keys(req)) {
        if (k === 'url') continue;
        req[k] = SENSITIVE_KEY.test(k) ? R : scrubDeep(req[k]);
      }
    }
    if (e.extra) e.extra = scrubDeep(e.extra) as ErrorEvent['extra'];
    if (e.contexts) e.contexts = scrubDeep(e.contexts) as ErrorEvent['contexts'];
    if (e.tags) e.tags = scrubDeep(e.tags) as ErrorEvent['tags'];
    const crumbs = e.breadcrumbs as unknown;
    const list = Array.isArray(crumbs)
      ? crumbs
      : crumbs && typeof crumbs === 'object' && Array.isArray((crumbs as { values?: unknown }).values)
        ? (crumbs as { values: Breadcrumb[] }).values
        : [];
    for (const b of list as Breadcrumb[]) {
      if (b && typeof b === 'object') scrubBreadcrumbInPlace(b);
    }
    return e;
  } catch {
    return null;
  }
}

/** 06b AC-18: click and touch trails quote what was tapped (a name, an amount), so they are dropped whole. */
const isTapTrail = (category: unknown) =>
  typeof category === 'string' && (category.startsWith('ui.') || category === 'touch');

export function scrubBreadcrumb(breadcrumb: Breadcrumb): Breadcrumb | null {
  try {
    if (isTapTrail(breadcrumb.category)) return null;
    return scrubBreadcrumbInPlace(breadcrumb);
  } catch {
    return null;
  }
}
