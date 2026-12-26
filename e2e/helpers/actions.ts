import { spawnSync } from 'node:child_process';
import path from 'node:path';

import type { Page } from '@playwright/test';

import { AS_OF, routeHealth, scoreRow, vitalRows } from './health';
import { HEADER_RPC, NEXA_ID } from './today-checks';
import { BUSINESS, createUser, isLocalSupabase } from './users';

/**
 * 06b PR-C: `actions`, `action_why` and `tap_action` fulfilled by page.route, beside Today's two calls and the health
 * section's two (helpers/health.ts), so the specs run the same locally and on hosted dev and write nothing. Rows are
 * the shape of 06a's functions (supabase/migrations/20261226000301_action_rules.sql) for made-up cards of the
 * synthetic sample company; names end in "(test)". 06a's functions have their own pgTAP tests.
 * Clock: 18:30 IST Thu 24 Dec 2026 (helpers/health.ts NOW); this week is Mon 21 to Sat 26 Dec.
 */
export const ACTIONS_RPC = '**/rest/v1/rpc/actions';
export const WHY_RPC = '**/rest/v1/rpc/action_why';
export const TAP_RPC = '**/rest/v1/rpc/tap_action';
export const ENTRIES_RPC = '**/rest/v1/rpc/action_entries';
const CORS = { 'access-control-allow-origin': '*' };

export type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });

const row = (rule: string, over: Row = {}): Row => ({
  id: '00000000-0000-4000-8000-0000000000a0', rule, vital: null, state: 'open',
  figure_status: 'ok', hidden_reason: null, rating: 'act_now', amount: 0, amount_soon: null, kind: 'to_pay', confidence: 'high',
  due_on: '2026-12-24', overdue: false, first_on: '2026-12-24', cycle: 1, acted_at: null, acted_amount: null, dismiss_reason: null,
  returns_on: null, closed_on: null, close_reason: null, rank: 1, figures: {}, method_version: 1, as_of_date: '2026-12-24',
  source_as_of: AS_OF, ...over,
});

export const SUPPLIER = row('supplier_bills', {
  id: '00000000-0000-4000-8000-0000000000a1', vital: 'cash', amount: 4709245, amount_soon: 790396, rank: 1,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), payables_unmatched: f(630000), cash_bank_balance: f(4773349.71), net_sales_90d: f(14000000), rating_method: 1 },
});
export const COLLECT = row('overdue_collections', {
  id: '00000000-0000-4000-8000-0000000000a2', vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch',
  due_on: '2026-12-26', rank: 2,
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), debtor_days: f(65, 60, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
export const MARGIN = row('margin_fall', {
  id: '00000000-0000-4000-8000-0000000000a3', vital: 'margin', amount: 70000, kind: 'profit_month', confidence: 'medium',
  rating: 'watch', due_on: '2026-12-22', overdue: true, first_on: '2026-12-14', rank: 3,
  figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), net_sales_90d: f(14000000, 15000000, 'last_year'), rating_method: 1 },
});

export const hidden = (base: Row, reason: string): Row => ({
  ...base, figure_status: 'hidden', hidden_reason: reason, rating: null, amount: null, amount_soon: null, figures: null,
  as_of_date: null, source_as_of: null,
});
export const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', acted_at: '2026-12-24T12:30:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
export const dismissed = (base: Row, reason: string, returnsOn: string | null): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: returnsOn });
export const closed = (base: Row, how: string): Row => ({
  ...hidden(base, 'x'), hidden_reason: null, figure_status: 'none', state: 'closed', closed_on: '2026-12-23', close_reason: how, rank: 9,
});

/**
 * `action_why` rows per card id (the server's order: largest first, the rest last); made-up names only. They add up to
 * the card's amount and, for supplier bills, to its amount due soon (06b PR-D: the page checks both).
 */
export const WHY: Record<string, Row[]> = {
  [SUPPLIER.id as string]: [
    { subject_kind: 'party', subject_id: '00000000-0000-4000-8000-0000000000b1', name: 'Sharma Traders (test)', amount: 1820000, details: { bills: 3, oldest_due: '2026-11-02', due_soon: 300000 } },
    { subject_kind: 'party', subject_id: '00000000-0000-4000-8000-0000000000b2', name: 'Gupta Distributors (test)', amount: 1710000, details: { bills: 2, oldest_due: '2026-11-20', due_soon: 200000 } },
    { subject_kind: 'other', subject_id: null, name: null, amount: 1179245, details: { count: 9, due_soon: 290396 } },
  ],
  [COLLECT.id as string]: [
    { subject_kind: 'party', subject_id: '00000000-0000-4000-8000-0000000000b3', name: 'Mehta Retail (test)', amount: 2050000, details: {} },
    { subject_kind: 'other', subject_id: null, name: null, amount: 2320000, details: { count: 6 } },
  ],
  [MARGIN.id as string]: [
    { subject_kind: 'item', subject_id: '00000000-0000-4000-8000-0000000000c1', name: 'LED TV 43in (test)', amount: 40000, details: {} },
    { subject_kind: 'item', subject_id: '00000000-0000-4000-8000-0000000000c2', name: 'Soundbar 2.1 (test)', amount: 33000, details: {} },
    { subject_kind: 'item', subject_id: '00000000-0000-4000-8000-0000000000c3', name: 'Wall Fridge (test)', amount: -3000, details: {} },
  ],
};

/** One `action_entries` row; `n` makes the voucher and bill numbers (P-001, B-001). */
export const entryRow = (n: number, over: Row = {}): Row => ({
  entry_date: '2026-10-24', voucher_type: 'Purchase', voucher_number: `P-${String(n).padStart(3, '0')}`,
  bill_name: `B-${String(n).padStart(3, '0')}`, due_date: '2026-11-23', quantity: null, amount: 10000 + n, total: 0, ...over,
});
/** `count` entries for one row, P-001 onwards. */
export const entryRows = (count: number): Row[] => Array.from({ length: count }, (_, i) => entryRow(i + 1));
/** Key of `ActionRoutes.entries`. */
export const entriesKey = (actionId: unknown, subjectId: unknown) => `${String(actionId)}|${String(subjectId)}`;

/** One answer of `tap_action`: the new state, or a Postgres error code. */
export type Tap = { state: string } | { code: string };

export type ActionRoutes = {
  /** The next `actions` answer. */
  rows: Row[] | 'server-error';
  /** Answers for the next taps, in order; when empty, `{ code: 'XX000' }`. `then` replaces `rows` when that tap is answered. */
  taps: (Tap & { then?: Row[] })[];
  /** JSON bodies sent, in order. */
  actionBodies: unknown[];
  whyBodies: unknown[];
  tapBodies: unknown[];
  /** `action_why` answers per card id: rows, or a function of the request body (e.g. to change between requests). */
  why: Record<string, Row[] | ((body: { p_action_id: string; p_limit?: number }) => Row[])>;
  /** The whole list of entries per `entriesKey(card, subject)`; each request gets its page and `total`. */
  entries: Record<string, Row[]>;
  /** While true, `action_entries` answers 500. */
  entriesFail: boolean;
  entryBodies: unknown[];
};

/**
 * Fixes the clock, answers Today (fresh, passed, role `role`), the health section (helpers/health.ts) and the three
 * action calls; change `ctl` between steps.
 */
export async function routeActions(page: Page, rows: ActionRoutes['rows'], role = 'owner'): Promise<ActionRoutes> {
  await routeHealth(page, vitalRows(), [scoreRow()]);
  if (role !== 'owner') {
    await page.route(HEADER_RPC, (route) =>
      route.request().method() !== 'POST'
        ? route.fallback()
        : route.fulfill({
            status: 200,
            headers: CORS,
            json: [{ business_id: NEXA_ID, business_name: BUSINESS.nexa, sector: 'electronics', role, as_of: AS_OF, freshness_status: 'fresh' }],
          }),
    );
  }
  const ctl: ActionRoutes = {
    rows, taps: [], actionBodies: [], whyBodies: [], tapBodies: [], why: { ...WHY }, entries: {}, entriesFail: false, entryBodies: [],
  };
  await page.route(ACTIONS_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.actionBodies.push(route.request().postDataJSON());
    return ctl.rows === 'server-error'
      ? route.fulfill({ status: 500, headers: CORS, json: { code: 'XX000', message: 'e2e: server error', details: null, hint: null } })
      : route.fulfill({ status: 200, headers: CORS, json: ctl.rows });
  });
  await page.route(WHY_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const body = route.request().postDataJSON() as { p_action_id: string; p_limit?: number };
    ctl.whyBodies.push(body);
    const why = ctl.why[body.p_action_id] ?? [];
    return route.fulfill({ status: 200, headers: CORS, json: typeof why === 'function' ? why(body) : why });
  });
  await page.route(ENTRIES_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    const body = route.request().postDataJSON() as { p_action_id: string; p_subject_id: string; p_limit?: number; p_offset?: number };
    ctl.entryBodies.push(body);
    if (ctl.entriesFail) {
      return route.fulfill({ status: 500, headers: CORS, json: { code: 'XX000', message: 'e2e: server error', details: null, hint: null } });
    }
    const all = ctl.entries[entriesKey(body.p_action_id, body.p_subject_id)] ?? [];
    const offset = body.p_offset ?? 0;
    const rows = all.slice(offset, offset + (body.p_limit ?? 50)).map((r) => ({ ...r, total: all.length }));
    return route.fulfill({ status: 200, headers: CORS, json: rows });
  });
  await page.route(TAP_RPC, (route) => {
    if (route.request().method() !== 'POST') return route.fallback();
    ctl.tapBodies.push(route.request().postDataJSON());
    const next: Tap & { then?: Row[] } = ctl.taps.shift() ?? { code: 'XX000' };
    if (next.then) ctl.rows = next.then;
    if ('code' in next) {
      const status = next.code === '42501' ? 403 : next.code === '55P03' ? 409 : 400;
      return route.fulfill({ status, headers: CORS, json: { code: next.code, message: 'e2e: tap refused', details: null, hint: null } });
    }
    return route.fulfill({ status: 200, headers: CORS, json: next.state });
  });
  return ctl;
}

export { NEXA_ID };

// ---------------------------------------------------------------- local database only (06b PR-D, real taps)

function localDb(): NodeJS.ProcessEnv {
  const db = process.env.DB_URL ?? '';
  if (!isLocalSupabase() || !['127.0.0.1', 'localhost'].includes(db && new URL(db).hostname)) {
    throw new Error('the real-tap test needs the local stack: export `supabase status -o env` (DB_URL).');
  }
  const { hostname, port, username, password, pathname } = new URL(db);
  return { ...process.env, PGHOST: hostname, PGPORT: port, PGUSER: username, PGPASSWORD: password, PGDATABASE: pathname.slice(1) };
}

/** Runs SQL on the local database (psql, ON_ERROR_STOP) and returns its unaligned output. Never logs the output. */
export function localSql(sql: string, vars: Record<string, string> = {}): string {
  const args = ['-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1', ...Object.entries(vars).flatMap(([k, v]) => ['-v', `${k}=${v}`]), '-f', '-'];
  const res = spawnSync('psql', args, { encoding: 'utf8', env: localDb(), input: sql });
  if (res.status !== 0) throw new Error(`localSql: psql failed (${res.status ?? res.error?.name})`);
  return res.stdout.trim();
}

const PLAN_SEED = path.resolve(__dirname, '..', '..', 'supabase', 'tests', 'fixtures', 'actions', 'plan_seed.psql');

/**
 * A separate test business with one real open card, supplier bills (8,00,000 overdue, 2,00,000 due in 7 days), for a
 * new owner `email`. Local stack only; the shared sample company and its users are not touched.
 *
 * The figures are 06a's pgTAP fixture (supabase/tests/fixtures/actions/plan_seed.psql: published mapping, 04a run,
 * snapshots and gates as metrics.refresh_link leaves them, so all five rules fire), committed instead of rolled back,
 * plus what keeps the background jobs from changing it while the test runs:
 * - every other current metric gets an empty snapshot of the same run, so `aiba-metrics-refresh` finds nothing to do
 *   (it would recalculate from an empty cdm and close the card);
 * - the card itself is written as the weekly plan leaves it (open, due today, this IST week, with its record for the
 *   current run) and the plan state is set for today, so `aiba-action-plan` does not plan this business again today;
 *   this also makes the test independent of the day (on a Sunday or holiday the plan opens no card);
 * - the mapping state is published and seen, so `aiba-cdm-map` is idle.
 * The business is `is_sample` (provisional rules show only for a sample) and is named "Action Case <n> (test)".
 * Returns the card's id (never logged).
 */
export async function localActionBusiness(email: string): Promise<{ actionId: string; businessName: string }> {
  localDb();
  const owner = await createUser(email);
  const n = 100000 + Math.floor(Math.random() * 899999999);
  const out = localSql(
    `begin;
\\i '${PLAN_SEED.replace(/'/g, "''")}'
select pg_temp.act_seed(:n) as run \\gset
update app.membership set user_id = :'owner' where business_id = pg_temp.ab(:n);
insert into metrics.metric_snapshot (business_id, code, version, as_of_date, value, comparison_value, comparison_basis, inputs, sources, source_as_of, run_id)
  select r.business_id, d.code, d.version, r.as_of_date, null, null, 'none', '{}'::jsonb, d.areas, r.source_as_of, r.id
    from metrics.metric_run r cross join metrics.metric_definition d
   where r.id = :run and d.is_current
     and not exists (select from metrics.metric_snapshot s where s.business_id = r.business_id and s.code = d.code and s.version = d.version
                        and s.as_of_date = r.as_of_date and s.subject_kind = 'business');
with t as (select (now() at time zone 'Asia/Kolkata')::date as today),
a as (insert into metrics.action (business_id, link_id, rule, state, method_version, first_on, week_start, due_on, cycle)
        select pg_temp.ab(:n), pg_temp.al(:n), 'supplier_bills', 'open', m.version, t.today, date_trunc('week', t.today)::date, t.today, 1
          from t cross join metrics.action_method m where m.is_current returning *)
insert into metrics.action_event (action_id, kind, on_day, cycle, due_on, amount)
  select a.id, 'shown', a.first_on, 1, a.due_on, 1000000 from a;
insert into metrics.action_record (action_id, as_of_date, method_version, rating, amount, amount_soon, figures, run_id)
  select a.id, r.as_of_date, a.method_version, 'act_now', 800000, 200000, '{}'::jsonb, r.id
    from metrics.action a join metrics.metric_run r on r.id = :run where a.link_id = pg_temp.al(:n);
insert into metrics.action_plan_state (link_id, run_id, planned_on, method_version, week_planned, some_hidden, seen, planned_at)
  select pg_temp.al(:n), :run, (now() at time zone 'Asia/Kolkata')::date, m.version,
         date_trunc('week', (now() at time zone 'Asia/Kolkata')::date)::date, false,
         coalesce((select metrics.states_seen(array_agg(x.rule || ':' || x.state)) from metrics.action_answer(pg_temp.ab(:n)) x), ''), clock_timestamp()
    from metrics.action_method m where m.is_current;
select a.id || '|' || b.name from metrics.action a join app.business b on b.id = a.business_id where a.link_id = pg_temp.al(:n);
commit;`,
    { n: String(n), owner },
  );
  const [actionId, businessName] = out.split('\n').filter(Boolean).at(-1)!.split('|');
  return { actionId, businessName };
}

/** The kinds of the card's events, in order (e.g. "shown,done,undone"). Local stack only. */
export function localActionEvents(actionId: string): string {
  return localSql(`select string_agg(kind, ',' order by id) from metrics.action_event where action_id = :'id';`, { id: actionId });
}
