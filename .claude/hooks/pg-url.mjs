// 01b A8 R2: one Postgres URL classifier, shared by the production gate (`--db-url`, `--remote=`),
// scripts/hosted/preflight.mjs and scripts/hosted/db-guard.mjs.
//
//   classifyPgUrl(url) → { kind: 'local' } | { kind: 'hosted', ref } | { kind: 'unreadable', reason }
//
// Pure, never throws. `reason` is a fixed phrase and never holds text from the input.
// Rules in order (spec A8 R2):
//   (1) scheme postgres:// or postgresql:// (case-insensitive);
//   (2) more than one `@` in the authority → ambiguous (libpq splits at the first, Go at the last);
//   (3) the WHATWG URL parser must accept it;
//   (4) no target in the query (host, hostaddr, port, user, service);
//   (5) exactly one non-empty hostname;
//   (6) localhost | 127.0.0.1 | ::1 | host.docker.internal → local;
//   (7) db.<ref>.supabase.co, or user postgres.<ref> on *.pooler.supabase.com → hosted (user/host
//       must agree); anything else → unreadable.

const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '::1', 'host.docker.internal']);
const QUERY_TARGET_KEYS = new Set(['host', 'hostaddr', 'port', 'user', 'service']);

const unreadable = (reason) => ({ kind: 'unreadable', reason });

export function classifyPgUrl(url) {
  try {
    if (typeof url !== 'string') return unreadable('not a string');
    const scheme = /^postgres(?:ql)?:\/\//i.exec(url);
    if (!scheme) return unreadable('not a Postgres URL (scheme)');

    const afterScheme = url.slice(scheme[0].length);
    const end = afterScheme.search(/[/?#]/);
    const authority = end === -1 ? afterScheme : afterScheme.slice(0, end);
    if ((authority.match(/@/g) ?? []).length > 1) return unreadable('ambiguous userinfo (more than one @)');

    let u;
    try {
      u = new URL(url);
    } catch {
      return unreadable('URL cannot be parsed');
    }

    for (const key of u.searchParams.keys()) {
      if (QUERY_TARGET_KEYS.has(key.toLowerCase())) return unreadable('target in query (host, hostaddr, port, user or service)');
    }

    const host = u.hostname.toLowerCase().replace(/^\[|\]$/g, '');
    if (host === '' || host.includes(',')) return unreadable('no single host');

    if (LOCAL_HOSTS.has(host)) return { kind: 'local' };

    let user;
    try {
      user = decodeURIComponent(u.username);
    } catch {
      return unreadable('user name cannot be decoded');
    }
    const fromHost = /^db\.([a-z]{20})\.supabase\.co$/.exec(host)?.[1];
    const fromUser = /^postgres\.([a-z]{20})$/.exec(user)?.[1];
    if (fromHost !== undefined) {
      if (fromUser !== undefined && fromUser !== fromHost) return unreadable('user and host name different projects');
      return { kind: 'hosted', ref: fromHost };
    }
    if (fromUser !== undefined && /^[a-z0-9-]+\.pooler\.supabase\.com$/.test(host)) return { kind: 'hosted', ref: fromUser };
    return unreadable('not a local or Supabase-hosted database host');
  } catch {
    return unreadable('could not be classified');
  }
}
