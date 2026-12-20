/**
 * 01b A8 R2: `.claude/hooks/pg-url.mjs` exports
 *   classifyPgUrl(url: string): { kind: 'local' } | { kind: 'hosted', ref: string } | { kind: 'unreadable', reason: string }
 * Pure, never throws. Rules in order (spec A8 R2):
 *   (1) starts with postgres:// or postgresql:// (case-insensitive), else unreadable;
 *   (2) authority (after `://` up to the first `/`, `?` or `#`) with more than one `@` → unreadable
 *       ("ambiguous userinfo": libpq splits at the first `@`, Go net/url at the last);
 *   (3) `new URL()` fails → unreadable;
 *   (4) a query key in {host, hostaddr, port, user, service} → unreadable ("target in query");
 *   (5) hostname (lower-case, `[ ]` stripped) empty or containing `,` → unreadable;
 *   (6) hostname exactly localhost | 127.0.0.1 | ::1 | host.docker.internal → local;
 *   (7) host `db.<ref>.supabase.co`, or user `postgres.<ref>` on `*.pooler.supabase.com` → hosted;
 *       user/host disagree → unreadable; anything else → unreadable.
 * `reason` is a fixed phrase, never text from the input.
 * Called in a child process (`tests/scripts/helpers/call-export.mjs`), so the CJS Jest project needs
 * no ESM mode. Synthetic refs only (one letter × 20) plus the dev ref; passwords planted at run time.
 */
import path from 'node:path';

import { callExport } from '../scripts/helpers/esm';

const repoRoot = path.resolve(__dirname, '..', '..');
const mod = path.join(repoRoot, '.claude', 'hooks', 'pg-url.mjs');
const DEV = 'yyzwkuhxkuodzpatpkfc';
const C = 'c'.repeat(20);
const A = 'a'.repeat(20);
const PW = ['pw', 'PLANTED', 'secret'].join('-');
const POOLER = 'aws-0-ap-south-1.pooler.supabase.com';

type Classified = { kind: 'local' } | { kind: 'hosted'; ref: string } | { kind: 'unreadable'; reason: string };

function classify(url: string): Classified {
  const res = callExport(mod, 'classifyPgUrl', [url]);
  if (!res.ok) throw new Error(`classifyPgUrl failed: ${res.error}`);
  return res.value as Classified;
}

/** An unreadable result: exactly { kind, reason }, reason a non-empty fixed phrase with no input text. */
function expectUnreadable(url: string, r: Classified, phrase?: string) {
  expect(r.kind).toBe('unreadable');
  expect(Object.keys(r).sort()).toEqual(['kind', 'reason']);
  const reason = (r as { reason: string }).reason;
  expect(typeof reason).toBe('string');
  expect(reason.trim()).not.toBe('');
  expect(reason).not.toMatch(/\n/);
  if (phrase) expect(reason).toContain(phrase);
  // never echoes the input: no URL, password, ref or host text
  expect(reason).not.toContain('://');
  expect(reason).not.toContain(PW);
  expect(reason).not.toContain('PLANTED');
  for (const ref of [DEV, C, A]) expect(reason).not.toContain(ref);
  expect(reason).not.toContain('supabase.co');
  // '' is a substring of every string, so the no-echo check only applies to a non-empty input
  if (url !== '') expect(reason).not.toContain(url);
}

describe('classifyPgUrl rule 1: scheme', () => {
  test.each([
    ['https URL', `https://${DEV}.supabase.co`],
    ['mysql URL', `mysql://root:${PW}@localhost:3306/db`],
    ['no scheme', `postgres:${PW}@localhost:5432/postgres`],
    ['empty string', ''],
    ['plain text', 'not a url at all'],
    ['jdbc prefix', `jdbc:postgresql://localhost:5432/postgres`],
  ])('%s → unreadable', (_n, url) => {
    expectUnreadable(url, classify(url));
  });

  test.each([
    ['postgres://', `postgres://postgres:${PW}@localhost:54322/postgres`],
    ['postgresql://', `postgresql://postgres:${PW}@localhost:54322/postgres`],
    ['upper case POSTGRESQL://', `POSTGRESQL://postgres:${PW}@localhost:54322/postgres`],
    ['mixed case Postgres://', `Postgres://postgres:${PW}@127.0.0.1:54322/postgres`],
  ])('%s is accepted (local)', (_n, url) => {
    expect(classify(url)).toEqual({ kind: 'local' });
  });
});

describe('classifyPgUrl rule 2: more than one @ in the authority', () => {
  test.each([
    ['local first, hosted last (libpq vs Go)', `postgresql://u:p@localhost:1@db.${C}.supabase.co/postgres`],
    ['hosted first, local last', `postgresql://u:p@db.${C}.supabase.co:5432@localhost/postgres`],
    ['unencoded @ in the password', `postgresql://postgres:${PW}@x@127.0.0.1:54322/postgres`],
    ['dev pooler with a second @', `postgresql://postgres.${DEV}:${PW}@x@${POOLER}:5432/postgres`],
  ])('%s → unreadable "ambiguous userinfo"', (_n, url) => {
    expectUnreadable(url, classify(url), 'ambiguous userinfo');
  });

  test('an @ after the authority (path) does not count', () => {
    expect(classify(`postgresql://postgres:${PW}@localhost:54322/db@x`)).toEqual({ kind: 'local' });
  });

  test('an @ after the authority (query value) does not count', () => {
    expect(classify(`postgresql://postgres:${PW}@db.${C}.supabase.co:5432/postgres?application_name=a@b`)).toEqual({
      kind: 'hosted',
      ref: C,
    });
  });
});

describe('classifyPgUrl rule 3: URL parser refuses', () => {
  test.each([
    ['bad IPv6 literal', `postgresql://postgres:${PW}@[zz]:5432/postgres`],
    ['non-numeric port', `postgresql://postgres:${PW}@localhost:port/postgres`],
    ['space in host', `postgresql://postgres:${PW}@local host:5432/postgres`],
  ])('%s → unreadable', (_n, url) => {
    expectUnreadable(url, classify(url));
  });
});

describe('classifyPgUrl rule 4: target in the query string', () => {
  test.each(['host', 'hostaddr', 'port', 'user', 'service'])('?%s=… → unreadable "target in query"', (key) => {
    const value = key === 'port' ? '5432' : key === 'hostaddr' ? '10.0.0.1' : `db.${C}.supabase.co`;
    const url = `postgresql://postgres@127.0.0.1:54322/postgres?${key}=${value}`;
    expectUnreadable(url, classify(url), 'target in query');
  });

  test('host= as a later query key → unreadable', () => {
    const url = `postgresql://postgres@localhost:54322/postgres?sslmode=disable&host=db.${C}.supabase.co`;
    expectUnreadable(url, classify(url), 'target in query');
  });

  test('a hosted URL with host= pointing elsewhere → unreadable (not hosted)', () => {
    const url = `postgresql://postgres.${DEV}:${PW}@${POOLER}:5432/postgres?host=db.${C}.supabase.co`;
    expectUnreadable(url, classify(url), 'target in query');
  });

  test('non-target query keys are fine (sslmode)', () => {
    expect(classify(`postgresql://postgres.${DEV}:${PW}@${POOLER}:5432/postgres?sslmode=require`)).toEqual({
      kind: 'hosted',
      ref: DEV,
    });
  });
});

describe('classifyPgUrl rule 5: empty or multi-host hostname', () => {
  test.each([
    ['no host (unix socket default)', 'postgresql:///postgres'],
    ['no host with user', `postgresql://postgres:${PW}@/postgres`],
    ['two hosts, no ports', `postgresql://postgres@localhost,db.${C}.supabase.co/postgres`],
    ['two hosts with ports', `postgresql://postgres@localhost:54322,db.${C}.supabase.co:5432/postgres`],
  ])('%s → unreadable', (_n, url) => {
    expectUnreadable(url, classify(url));
  });
});

describe('classifyPgUrl rule 6: local hosts (exact)', () => {
  test.each([
    ['localhost', `postgresql://postgres:${PW}@localhost:54322/postgres`],
    ['LOCALHOST (case-insensitive)', `postgresql://postgres:${PW}@LOCALHOST:54322/postgres`],
    ['127.0.0.1', `postgresql://postgres:${PW}@127.0.0.1:54322/postgres`],
    ['[::1]', `postgresql://postgres:${PW}@[::1]:54322/postgres`],
    ['host.docker.internal', `postgresql://postgres:${PW}@host.docker.internal:54322/postgres`],
    ['no port', `postgresql://postgres:${PW}@localhost/postgres`],
  ])('%s → local', (_n, url) => {
    expect(classify(url)).toEqual({ kind: 'local' });
  });

  test.each([
    ['localhost as a prefix', `postgresql://postgres:${PW}@localhost.evil.example:5432/postgres`],
    ['other loopback address', `postgresql://postgres:${PW}@127.0.0.2:5432/postgres`],
    ['localhost as a suffix', `postgresql://postgres:${PW}@notlocalhost:5432/postgres`],
  ])('%s → not local (unreadable)', (_n, url) => {
    expectUnreadable(url, classify(url));
  });
});

describe('classifyPgUrl rule 7: hosted Supabase refs', () => {
  test.each([
    ['direct host db.<ref>.supabase.co', `postgresql://postgres:${PW}@db.${DEV}.supabase.co:5432/postgres`, DEV],
    ['direct host, synthetic ref', `postgres://postgres:${PW}@db.${C}.supabase.co:5432/postgres`, C],
    ['pooler user postgres.<ref>', `postgresql://postgres.${DEV}:${PW}@${POOLER}:5432/postgres`, DEV],
    ['pooler user, transaction port', `postgresql://postgres.${A}:${PW}@aws-1-eu-west-2.pooler.supabase.com:6543/postgres`, A],
    ['pooler user + matching direct host', `postgresql://postgres.${C}:${PW}@db.${C}.supabase.co:5432/postgres`, C],
    ['upper-case host', `postgresql://postgres:${PW}@DB.${C.toUpperCase()}.SUPABASE.CO:5432/postgres`, C],
  ])('%s → hosted', (_n, url, ref) => {
    expect(classify(url)).toEqual({ kind: 'hosted', ref });
  });

  test.each([
    ['pooler user on a non-pooler host', `postgresql://postgres.${DEV}:${PW}@evil.example.invalid:5432/postgres`],
    ['user and host disagree', `postgresql://postgres.${C}:${PW}@db.${DEV}.supabase.co:5432/postgres`],
    ['supabase host as a prefix', `postgresql://postgres:${PW}@db.${DEV}.supabase.co.evil.example:5432/postgres`],
    ['pooler domain as a prefix', `postgresql://postgres.${DEV}:${PW}@${POOLER}.evil.example:5432/postgres`],
    ['ref of the wrong length', `postgresql://postgres:${PW}@db.${'c'.repeat(19)}.supabase.co:5432/postgres`],
    ['plain postgres user on the pooler', `postgresql://postgres:${PW}@${POOLER}:5432/postgres`],
    ['any other host', `postgresql://postgres:${PW}@example.invalid:5432/postgres`],
  ])('%s → unreadable', (_n, url) => {
    expectUnreadable(url, classify(url));
  });
});
