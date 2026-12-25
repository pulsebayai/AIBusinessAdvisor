/**
 * 01b hosted-test guards (tests/hosted/lib/hosted-env.ts): `dbUrlRef` reads the project ref from a
 * pooler user or a direct host; `hostedEnv` refuses missing variables (names only) and anything
 * that is not the dev project in refs.json, before any request. Synthetic foreign refs only.
 */
import { dbUrlRef, devRefs, hostedEnv } from './hosted-env';

const DEV = devRefs()[0];
const FOREIGN = 'r'.repeat(20);
const pooler = (ref: string) => `postgresql://postgres.${ref}:pw-PLANTED@aws-0-ap-south-1.pooler.supabase.com:5432/postgres`;
const direct = (ref: string) => `postgresql://postgres:pw-PLANTED@db.${ref}.supabase.co:5432/postgres`;

describe('dbUrlRef', () => {
  test('pooler user and direct host give the ref', () => {
    expect(dbUrlRef(pooler(DEV))).toBe(DEV);
    expect(dbUrlRef(direct(DEV))).toBe(DEV);
  });

  test.each([
    ['loopback', 'postgresql://postgres:postgres@127.0.0.1:54322/postgres'],
    ['pooler user on a non-pooler host', `postgresql://postgres.${DEV}:x@evil.example.invalid:5432/postgres`],
    ['user and host disagree', `postgresql://postgres.${FOREIGN}:x@db.${DEV}.supabase.co:5432/postgres`],
    ['not postgres', `https://${DEV}.supabase.co`],
    ['not a URL', 'nope'],
  ])('%s → null', (_n, url) => {
    expect(dbUrlRef(url)).toBeNull();
  });
});

// 01b A8 R2: dbUrlRef delegates to the gate's classifyPgUrl, so ambiguous URLs read as no ref.
describe('dbUrlRef (A8: one classifier)', () => {
  test.each([
    ['two @ in the authority', `postgresql://u:p@localhost:1@db.${DEV}.supabase.co/postgres`],
    ['host= in the query', `postgresql://postgres@127.0.0.1:54322/postgres?host=db.${DEV}.supabase.co`],
    ['multi-host', `postgresql://postgres@localhost,db.${DEV}.supabase.co/postgres`],
    ['pooler URL with a host= override', `${pooler(DEV)}?host=db.${FOREIGN}.supabase.co`],
  ])('%s → null', (_n, url) => {
    expect(dbUrlRef(url)).toBeNull();
  });
});

describe('hostedEnv', () => {
  const good = {
    SUPABASE_REF: DEV,
    SUPABASE_URL: `https://${DEV}.supabase.co`,
    SUPABASE_DB_URL: pooler(DEV),
    SUPABASE_ACCESS_TOKEN: 'sbp_PLANTEDTOKEN',
  };

  test('dev values pass', () => {
    expect(hostedEnv(['url', 'dbUrl', 'accessToken'], good).ref).toBe(DEV);
  });

  test('missing variables are named, values never printed', () => {
    let msg = '';
    try {
      hostedEnv(['url', 'dbUrl', 'accessToken'], { ...good, SUPABASE_DB_URL: '', SUPABASE_ACCESS_TOKEN: '' });
    } catch (e) {
      msg = (e as Error).message;
    }
    expect(msg).toContain('SUPABASE_DB_URL');
    expect(msg).toContain('SUPABASE_ACCESS_TOKEN');
    expect(msg).not.toMatch(/PLANTED/);
  });

  test.each([
    ['foreign SUPABASE_REF', { SUPABASE_REF: FOREIGN, SUPABASE_URL: `https://${FOREIGN}.supabase.co`, SUPABASE_DB_URL: pooler(FOREIGN) }],
    ['URL of another project', { SUPABASE_URL: `https://${FOREIGN}.supabase.co` }],
    ['DB URL of another project', { SUPABASE_DB_URL: pooler(FOREIGN) }],
    ['loopback DB URL', { SUPABASE_DB_URL: 'postgresql://postgres:postgres@127.0.0.1:54322/postgres' }],
  ])('%s → throws without printing values', (_n, override) => {
    let msg = '';
    try {
      hostedEnv(['url', 'dbUrl', 'accessToken'], { ...good, ...override });
    } catch (e) {
      msg = (e as Error).message;
    }
    expect(msg).not.toBe('');
    expect(msg).not.toMatch(/PLANTED/);
    expect(msg).not.toContain(FOREIGN);
  });
});

// 01c AC-11: with E2E_TARGET=staging, hostedEnv accepts a ref that is not a dev ref when SUPABASE_URL and
// SUPABASE_DB_URL name that same ref; it refuses the dev ref and any mismatch. Other targets are unchanged.
describe('01c AC-11: hostedEnv on staging', () => {
  const STG = 's'.repeat(20);
  const stg = (over: Record<string, string> = {}): NodeJS.ProcessEnv => ({
    E2E_TARGET: 'staging',
    SUPABASE_REF: STG,
    SUPABASE_URL: `https://${STG}.supabase.co`,
    SUPABASE_DB_URL: pooler(STG),
    SUPABASE_ACCESS_TOKEN: 'sbp_PLANTEDTOKEN',
    ...over,
  });
  const message = (f: () => unknown) => {
    try {
      f();
    } catch (e) {
      return (e as Error).message;
    }
    return '';
  };

  test('staging values pass', () => {
    const h = hostedEnv(['url', 'dbUrl', 'accessToken'], stg());
    expect(h.ref).toBe(STG);
    expect(h.url).toBe(`https://${STG}.supabase.co`);
  });

  test.each([
    ['the dev ref', { SUPABASE_REF: DEV, SUPABASE_URL: `https://${DEV}.supabase.co`, SUPABASE_DB_URL: pooler(DEV) }],
    ['URL of another project', { SUPABASE_URL: `https://${FOREIGN}.supabase.co` }],
    ['DB URL of another project', { SUPABASE_DB_URL: pooler(FOREIGN) }],
    ['DB URL of the dev project', { SUPABASE_DB_URL: direct(DEV) }],
    ['loopback DB URL', { SUPABASE_DB_URL: 'postgresql://postgres:postgres@127.0.0.1:54322/postgres' }],
    ['not a ref', { SUPABASE_REF: 'staging', SUPABASE_URL: 'https://staging.supabase.co' }],
  ])('%s → throws without printing values', (_n, over) => {
    const msg = message(() => hostedEnv(['url', 'dbUrl', 'accessToken'], stg(over)));
    expect(msg).not.toBe('');
    expect(msg).not.toMatch(/PLANTED/);
    for (const v of [STG, FOREIGN, DEV]) expect(msg).not.toContain(v);
  });

  test.each([[undefined], ['dev'], ['prod'], ['local']])('E2E_TARGET=%s: a non-dev ref is still refused (unchanged)', (t) => {
    const env = stg();
    if (t === undefined) delete env.E2E_TARGET;
    else env.E2E_TARGET = t;
    expect(message(() => hostedEnv(['url', 'dbUrl'], env))).not.toBe('');
  });

  test('E2E_TARGET=dev: dev values still pass (unchanged)', () => {
    const env = { E2E_TARGET: 'dev', SUPABASE_REF: DEV, SUPABASE_URL: `https://${DEV}.supabase.co`, SUPABASE_DB_URL: pooler(DEV) };
    expect(hostedEnv(['url', 'dbUrl'], env).ref).toBe(DEV);
  });
});
