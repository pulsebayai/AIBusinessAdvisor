/**
 * 01b AC-18 (hosted, dev only): the hosted fixture loads idempotently. Loads
 * `fixtures/hosted/tenancy.sql` twice (as the `prepare` job does once per run) and then checks that
 * the 4 Nexa users, 2 businesses and 4 memberships exist exactly once each with the fixed UUIDs of
 * `fixtures/nexa/seed.sql`, and that the native test user (E2E_NATIVE_EMAIL, D2) is an owner member
 * of "Nexa Electronics (sample)". DML only; no DDL. Never prints a value.
 */
import { hostedEnv, psql, psqlQuery } from './lib/hosted-env';

jest.setTimeout(5 * 60_000);

const USERS = {
  'a0000000-0000-4000-8000-000000000001': 'owner@nexa.test',
  'a0000000-0000-4000-8000-000000000002': 'other@nexa.test',
  'a0000000-0000-4000-8000-000000000003': 'multi@nexa.test',
  'a0000000-0000-4000-8000-000000000004': 'nomember@nexa.test',
} as const;
const BUSINESSES = {
  'b0000000-0000-4000-8000-000000000001': 'Nexa Electronics (sample)',
  'b0000000-0000-4000-8000-000000000002': 'Other Traders (test)',
} as const;
const MEMBERSHIPS = [
  'b0000000-0000-4000-8000-000000000001|a0000000-0000-4000-8000-000000000001|owner',
  'b0000000-0000-4000-8000-000000000001|a0000000-0000-4000-8000-000000000003|accountant',
  'b0000000-0000-4000-8000-000000000002|a0000000-0000-4000-8000-000000000002|owner',
  'b0000000-0000-4000-8000-000000000002|a0000000-0000-4000-8000-000000000003|owner',
];

function nativeEmail(): string {
  const v = process.env.E2E_NATIVE_EMAIL;
  if (!v) throw new Error('hosted tests: missing E2E_NATIVE_EMAIL');
  return v;
}

const lines = (out: string) => out.split('\n').map((l) => l.trim()).filter((l) => l !== '');

function snapshot(dbUrl: string, native: string) {
  const ids = Object.keys(USERS).map((id) => `'${id}'`).join(',');
  const emails = Object.values(USERS).map((e) => `'${e}'`).join(',');
  const bids = Object.keys(BUSINESSES).map((id) => `'${id}'`).join(',');
  const q = (sql: string, vars?: Record<string, string>) => lines(psqlQuery(dbUrl, `${sql};\n`, vars));
  return {
    users: q(`select id || '|' || email from auth.users where id in (${ids}) order by 1`),
    emailCounts: q(
      `select lower(email) || '|' || count(*) from auth.users where lower(email) in (${emails}) group by lower(email) order by 1`,
    ),
    businesses: q(`select id || '|' || name from app.business where id in (${bids}) order by 1`),
    nameCounts: q(
      `select name || '|' || count(*) from app.business where name in ('Nexa Electronics (sample)', 'Other Traders (test)') group by name order by 1`,
    ),
    memberships: q(
      `select business_id || '|' || user_id || '|' || role from app.membership where user_id in (${ids}) order by 1`,
    ),
    // The address is a psql variable compared in SQL; it is never printed.
    native: q(
      `select count(distinct u.id) || '|' || coalesce(string_agg(m.role::text, ','), '') from auth.users u
         left join app.membership m on m.user_id = u.id and m.business_id = 'b0000000-0000-4000-8000-000000000001'
        where lower(u.email) = lower(:'native_email')`,
      { native_email: native },
    ),
  };
}

describe('hosted fixture (AC-18)', () => {
  test('two loads leave every fixture row exactly once, with the fixed UUIDs', () => {
    const env = hostedEnv(['dbUrl']);
    const native = nativeEmail();
    for (let i = 0; i < 2; i++) {
      psql(env.dbUrl, ['-v', `native_email=${native}`, '-f', 'fixtures/hosted/tenancy.sql']);
    }
    const s = snapshot(env.dbUrl, native);
    expect(s.users).toEqual(Object.entries(USERS).map(([id, e]) => `${id}|${e}`));
    expect(s.emailCounts).toEqual(Object.values(USERS).sort().map((e) => `${e}|1`));
    expect(s.businesses).toEqual(Object.entries(BUSINESSES).map(([id, n]) => `${id}|${n}`));
    expect(s.nameCounts).toEqual(['Nexa Electronics (sample)|1', 'Other Traders (test)|1']);
    expect(s.memberships).toEqual(MEMBERSHIPS);
    expect(s.native).toEqual(['1|owner']);
  });
});
