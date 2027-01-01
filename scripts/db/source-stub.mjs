#!/usr/bin/env node
// 02 step 6 (spec §Job design "Test source"): build the local Tally source stub for pgTAP.
//
//   node scripts/db/source-stub.mjs          # DB_URL from `supabase status -o json` (local stack)
//   export async function run({ dbUrl })     # same, for a given URL
//
// LOCAL ONLY: classifyPgUrl(dbUrl) must be `local`, else it refuses before any SQL runs.
// Steps (all SQL through `psql`, connection via PG* env, never the URL as an argument):
//   1. as the URL's user (postgres): role `tally_stub_admin` (login, createrole, createdb) with the
//      fixed local password (plan Decisions O5);
//   2. as the stub admin: drop + create database `tally_source_stub`, drop the old reader role;
//   3. as the stub admin in the stub: load fixtures/source/tally-sync-schema.sql + stub-data.sql, apply
//      the real scripts/source/tally-reader.sql for the allow-listed companies, set the reader password,
//      store both reader scripts verbatim in stub_admin.reader_script, plus (01c, 08_release_scripts_test) the
//      production reader scripts and the release scripts link-business.sql, mark-staging.sql, setup-production-sample.sql
//      and project-kind.sql, and (09, 13_company_access_test) company-access.sql with its rollback;
//   4. as the URL's user: Vault secrets tally_source_dsn_ci (reader), tally_source_admin_dsn_ci (stub
//      admin), tally_advisor_dsn_ci (second session on the advisor DB, AC-10); delete by name, then create.
// DSN host = the server's own address (`inet_server_addr()`): dblink runs inside the container, where
// loopback is `trust`, and dblink needs password authentication for a non-superuser.
// Never prints a password: SQL holding one goes through stdin, psql runs with VERBOSITY terse, and any
// captured output is redacted before it is shown.
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { classifyPgUrl } from '../../.claude/hooks/pg-url.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.join(HERE, '..', '..');
const STUB_DB = 'tally_source_stub';
const STUB_ADMIN = 'tally_stub_admin';
const READER = 'aiba_tally_reader';
const STUB_PASSWORD = 'local-stub-only'; // plan Decisions O5: local cluster only, not secret-shaped
const FILES = {
  schema: path.join(REPO, 'fixtures', 'source', 'tally-sync-schema.sql'),
  data: path.join(REPO, 'fixtures', 'source', 'stub-data.sql'),
  readerUp: path.join(REPO, 'scripts', 'source', 'tally-reader.sql'),
  readerDown: path.join(REPO, 'scripts', 'source', 'tally-reader.down.sql'),
};
// 01c: stored verbatim beside the reader scripts (pgTAP cannot read repo files); this script never runs them.
const STORED = {
  'tally-reader-prod.sql': path.join(REPO, 'scripts', 'source', 'tally-reader-prod.sql'),
  'tally-reader-prod.down.sql': path.join(REPO, 'scripts', 'source', 'tally-reader-prod.down.sql'),
  'company-access.sql': path.join(REPO, 'scripts', 'source', 'company-access.sql'),
  'company-access.down.sql': path.join(REPO, 'scripts', 'source', 'company-access.down.sql'),
  'link-business.sql': path.join(REPO, 'scripts', 'admin', 'link-business.sql'),
  'mark-staging.sql': path.join(REPO, 'scripts', 'admin', 'mark-staging.sql'),
  'setup-production-sample.sql': path.join(REPO, 'scripts', 'admin', 'setup-production-sample.sql'),
  'project-kind.sql': path.join(REPO, 'scripts', 'release', 'project-kind.sql'),
};

const sqlLiteral = (s) => `'${String(s).replace(/'/g, "''")}'`;
const conninfoValue = (s) => `'${String(s).replace(/\\/g, '\\\\').replace(/'/g, "\\'")}'`;

function dollarQuote(body) {
  for (let i = 0; ; i++) {
    const tag = `$aiba_stub${i}$`;
    if (!body.includes(tag)) return `${tag}${body}${tag}`;
  }
}

/** Connection parts of a local Postgres URL (already classified as local). */
function parts(dbUrl) {
  const u = new URL(dbUrl);
  return {
    host: u.hostname.replace(/^\[|\]$/g, ''),
    port: u.port || '5432',
    user: decodeURIComponent(u.username) || 'postgres',
    password: decodeURIComponent(u.password),
    database: decodeURIComponent(u.pathname.replace(/^\//, '')) || 'postgres',
  };
}

function makeRedactor(secrets) {
  const list = [...new Set(secrets.flatMap((s) => (s ? [s, encodeURIComponent(s)] : [])))];
  return (text) => list.reduce((t, s) => t.split(s).join('***'), String(text ?? ''));
}

/**
 * Runs psql with the connection in PG* env. `input` (optional) is SQL on stdin.
 * Returns trimmed stdout; throws with redacted output on failure.
 */
function psql(conn, args, { input, redact, step }) {
  const env = {
    ...process.env,
    PGHOST: conn.host,
    PGPORT: conn.port,
    PGUSER: conn.user,
    PGPASSWORD: conn.password,
    PGDATABASE: conn.database,
    PGCONNECT_TIMEOUT: '10',
    PGAPPNAME: 'source-stub',
  };
  const res = spawnSync('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=terse', ...args], {
    encoding: 'utf8',
    env,
    input: input ?? '',
    maxBuffer: 64 * 1024 * 1024,
  });
  if (res.error || res.status !== 0) {
    const why = res.error ? res.error.code ?? 'spawn failed' : `exit ${res.status ?? res.signal}`;
    const detail = redact(`${res.stderr ?? ''}`).trim().split('\n').slice(-3).join(' | ');
    throw new Error(`source-stub: ${step} failed (psql ${why})${detail ? `: ${detail}` : ''}`);
  }
  return (res.stdout ?? '').trim();
}

/** Builds the local source stub. Rejects (never prints a password) on a non-local URL or any failure. */
export async function run({ dbUrl } = {}) {
  const kind = classifyPgUrl(dbUrl).kind;
  if (kind !== 'local') {
    throw new Error(`source-stub: refused, the database URL is not a local Supabase database (${kind})`);
  }
  const advisor = parts(dbUrl);
  const redact = makeRedactor([advisor.password, STUB_PASSWORD]);
  const admin = { ...advisor, user: STUB_ADMIN, password: STUB_PASSWORD };
  const adminOnPostgres = { ...admin, database: 'postgres' };
  const adminOnStub = { ...admin, database: STUB_DB };

  // 1. stub admin role (cluster-wide, so it outlives the advisor database)
  psql(advisor, ['-f', '-'], {
    step: 'stub admin role',
    redact,
    input: `\\set VERBOSITY terse
do $$ begin
  if not exists (select from pg_roles where rolname = '${STUB_ADMIN}') then
    create role ${STUB_ADMIN} login createrole createdb;
  end if;
end $$;
alter role ${STUB_ADMIN} login createrole createdb password ${sqlLiteral(STUB_PASSWORD)};
`,
  });

  // 2. fresh stub database; the reader role is re-created by the real reader script
  psql(adminOnPostgres, ['-f', '-'], {
    step: 'stub database',
    redact,
    input: `drop database if exists ${STUB_DB} with (force);
drop role if exists ${READER};
drop role if exists aiba_tally_reader_prod;  -- 09: only left behind when 13_access_admin_test was interrupted
drop role if exists aiba_company_access;
create database ${STUB_DB};
`,
  });

  // 3. source schema + synthetic data, then the real reader script for the allow-listed companies
  psql(adminOnStub, ['-f', FILES.schema, '-f', FILES.data], { step: 'stub fixtures', redact });
  const ids = psql(adminOnStub, ['-c', "select string_agg(id::text, ',' order by code) from stub_admin.stub_company where allow_listed"], {
    step: 'allow-list',
    redact,
  });
  if (!/^[0-9a-f-]{36}(,[0-9a-f-]{36})*$/.test(ids)) throw new Error('source-stub: allow-list is empty or unreadable');
  const up = readFileSync(FILES.readerUp, 'utf8');
  const down = readFileSync(FILES.readerDown, 'utf8');
  if (!up.includes('__COMPANY_IDS__')) throw new Error('source-stub: tally-reader.sql has no __COMPANY_IDS__ placeholder');
  psql(adminOnStub, ['-f', '-'], {
    step: 'reader script',
    redact,
    input: `\\set VERBOSITY terse
${up.split('__COMPANY_IDS__').join(ids)}
alter role ${READER} password ${sqlLiteral(STUB_PASSWORD)};
delete from stub_admin.reader_script;
insert into stub_admin.reader_script (name, body) values
  ('tally-reader.sql', ${dollarQuote(up)}),
  ('tally-reader.down.sql', ${dollarQuote(down)})${Object.entries(STORED)
    .map(([name, file]) => `,\n  (${sqlLiteral(name)}, ${dollarQuote(readFileSync(file, 'utf8'))})`)
    .join('')};
`,
  });

  // 4. Vault secrets on the advisor DB (idempotent: delete by name, then create)
  const dsn = (user, password, database) =>
    `format('host=%s port=%s dbname=%s user=%s password=%s', host(inet_server_addr()), inet_server_port(), ` +
    `${sqlLiteral(conninfoValue(database))}, ${sqlLiteral(conninfoValue(user))}, ${sqlLiteral(conninfoValue(password))})`;
  psql(advisor, ['-o', '/dev/null', '-f', '-'], {
    step: 'Vault secrets',
    redact,
    input: `\\set VERBOSITY terse
begin;
delete from vault.secrets where name in ('tally_source_dsn_ci', 'tally_source_admin_dsn_ci', 'tally_advisor_dsn_ci');
select vault.create_secret(${dsn(READER, STUB_PASSWORD, STUB_DB)}, 'tally_source_dsn_ci');
select vault.create_secret(${dsn(STUB_ADMIN, STUB_PASSWORD, STUB_DB)}, 'tally_source_admin_dsn_ci');
select vault.create_secret(${dsn(advisor.user, advisor.password, advisor.database)}, 'tally_advisor_dsn_ci');
commit;
`,
  });
}

function dbUrlFromStatus() {
  const opts = { encoding: 'utf8', cwd: REPO, maxBuffer: 16 * 1024 * 1024 };
  let res = spawnSync('supabase', ['status', '-o', 'json'], opts);
  if (res.error?.code === 'ENOENT') res = spawnSync('npx', ['supabase', 'status', '-o', 'json'], opts);
  if (res.error || res.status !== 0) throw new Error('source-stub: `supabase status -o json` failed (is the local stack running?)');
  const start = res.stdout.indexOf('{');
  let url;
  try {
    url = JSON.parse(res.stdout.slice(start)).DB_URL;
  } catch {
    throw new Error('source-stub: `supabase status -o json` gave no readable JSON');
  }
  if (typeof url !== 'string' || url === '') throw new Error('source-stub: `supabase status` reported no DB_URL');
  return url;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    await run({ dbUrl: dbUrlFromStatus() });
    console.log('source-stub: ok (tally_source_stub, reader role, 3 Vault secrets)');
  } catch (e) {
    console.error(String(e?.message ?? e).split('\n')[0]);
    process.exit(1);
  }
}
