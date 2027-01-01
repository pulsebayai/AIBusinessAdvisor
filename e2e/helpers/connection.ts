import { spawnSync } from 'node:child_process';

import type { Page } from '@playwright/test';

import { NEXA_ID } from './today-checks';
import { BUSINESS, createUser, isLocalSupabase } from './users';

/**
 * 04b: helpers for the Data connection and consent specs.
 * - `localBusiness` writes a separate test company straight into the local database (never on a hosted
 *   target: a made-up company there would reach the replica job).
 * - `routeConnection` answers every call of the two screens for the fixture owner, for any target.
 */

/** Runs SQL on the local stack only; `vars` reach it as psql variables. */
export function localSql(what: string, input: string, vars: Record<string, string>): void {
  const db = process.env.DB_URL ?? '';
  if (!isLocalSupabase() || !['127.0.0.1', 'localhost'].includes(db && new URL(db).hostname)) {
    throw new Error(`${what} needs the local stack: export \`supabase status -o env\` (DB_URL).`);
  }
  const { hostname, port, username, password, pathname } = new URL(db);
  const args = Object.entries(vars).flatMap(([k, v]) => ['-v', `${k}=${v}`]);
  const res = spawnSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', ...args, '-f', '-'], {
    encoding: 'utf8',
    env: { ...process.env, PGHOST: hostname, PGPORT: port, PGUSER: username, PGPASSWORD: password, PGDATABASE: pathname.slice(1) },
    input,
  });
  if (res.status !== 0) throw new Error(`${what}: psql failed (${res.status ?? res.error?.name})`);
}

/** A linked sample business without consent for a new user. Local stack only. */
export async function localBusiness(email: string, name: string): Promise<void> {
  const owner = await createUser(email);
  localSql(
    'localBusiness',
    `begin;
      insert into app.business (name, sector, business_type, state_code, is_sample)
        values (:'name', 'electronics', 'retailer', 'KA', true) returning id as business \\gset
      insert into app.membership (business_id, user_id, role) values (:'business', :'owner', 'owner');
      insert into app.source_link (business_id, source_system, source_company_id, sector)
        values (:'business', 'tally', gen_random_uuid(), 'electronics');
      commit;`,
    { owner, name },
  );
}

/** Makes every sign-in and emailed code of this user an hour old (04b A2); the next token refresh carries that time. Local stack only. */
export function ageSignIns(email: string): void {
  localSql(
    'ageSignIns',
    `update auth.mfa_amr_claims c set created_at = c.created_at - interval '1 hour', updated_at = c.updated_at - interval '1 hour'
       from auth.sessions s join auth.users u on u.id = s.user_id where s.id = c.session_id and u.email = :'email';
     update auth.users set recovery_sent_at = recovery_sent_at - interval '1 hour' where email = :'email';`,
    { email },
  );
}

export type Answers = {
  connection: Record<string, unknown>;
  metrics: { code: string; status: string; reason: string | null; value: number | null }[];
  gates: Record<string, unknown>[];
  checks: Record<string, unknown>;
  problems: Record<string, unknown>[];
  /** RPC names that answer 500 while listed. */
  failing: string[];
};

// Codes of packages/metrics/r1-metrics.yaml, as `business_metrics` answers them.
const ON = [
  ...['net_sales_mtd', 'net_sales_90d', 'net_purchases_mtd', 'net_purchases_90d', 'top3_customer_share_pct'],
  ...['top_supplier_share_pct', 'money_in_mtd', 'money_in_30d', 'money_out_mtd', 'money_out_30d', 'cash_bank_balance'],
  ...['receivables', 'customer_advances', 'payables', 'supplier_advances', 'debtor_days', 'stock_value', 'stock_days'],
  ...['stock_over_90d', 'stock_unsold_90d', 'cogs_90d', 'cogs_mtd', 'gross_profit_90d', 'gross_profit_mtd'],
  ...['gross_margin_pct_90d', 'gross_margin_pct_mtd', 'expenses_mtd', 'possible_duplicates'],
];
const OVERDUE = [
  ...['overdue_receivables', 'receivables_ageing', 'payables_overdue', 'payables_due_7d', 'payables_no_due_date'],
  ...['payables_unmatched', 'days_to_pay'],
];

export const CUSTOMERS = ['Bharat Traders', 'Chandra Stores'];

/** Nexa, agreed, with an overdue problem the owner can fix. */
export function withProblem(): Answers {
  return {
    connection: {
      business_id: NEXA_ID,
      linked: true,
      consent_state: 'given',
      agreed_at: '2026-12-01T05:00:00Z',
      withdrawn_at: null,
      deleted_at: null,
      can_manage: true,
      can_give: false,
      last_tally_sync: new Date(Date.now() - 3_600_000).toISOString(),
    },
    metrics: [
      ...ON.map((code) => ({ code, status: 'ok', reason: null, value: 1 })),
      ...OVERDUE.map((code) => ({ code, status: 'off', reason: 'G1_too_few_due_dates', value: null })),
    ],
    gates: ['G1', 'G2', 'G3', 'G4'].map((gate) => ({
      gate,
      state: gate === 'G1' ? 'fail' : 'pass',
      reason: gate === 'G1' ? 'too_few_due_dates' : 'ok',
      measures: gate === 'G1' ? { pct_with_due_date: 40 } : {},
      as_of_date: '2026-12-24',
      is_current: true,
    })),
    checks: { business_id: NEXA_ID, checks_status: 'passed', reason: null, areas_checking: [], as_of: '2026-12-24T03:12:00Z' },
    problems: CUSTOMERS.map((subject_name, i) => ({ problem: 'no_credit_period', subject_name, affected: 9 - i, total: 12 })),
    failing: [],
  };
}

export const NO_CONSENT = {
  consent_state: 'not_given',
  agreed_at: null,
  can_give: true,
  last_tally_sync: null,
};

export async function routeConnection(page: Page, answers: Answers): Promise<{ posts: { name: string; body: unknown }[] }> {
  const posts: { name: string; body: unknown }[] = [];
  const text = {
    version: 'e2e-v1',
    reviewed: true,
    body: { title: 'E2E consent wording', sections: [{ heading: 'What we copy', text: 'Bills of {business}. Write to {contact}.' }] },
  };
  const byName: Record<string, () => unknown> = {
    today_header: () => [
      {
        business_id: NEXA_ID,
        business_name: BUSINESS.nexa,
        sector: 'electronics',
        role: 'owner',
        as_of: answers.connection.last_tally_sync,
        freshness_status: answers.connection.last_tally_sync ? 'fresh' : 'not_synced',
      },
    ],
    today_checks: () => [answers.checks],
    data_connection: () => [answers.connection],
    business_metrics: () => answers.metrics,
    data_checks: () => answers.gates,
    data_problems: () => answers.problems,
    consent_text: () => [text],
    give_consent: () => {
      answers.connection = { ...answers.connection, consent_state: 'given', agreed_at: '2026-12-25T05:00:00Z', can_give: false };
      return 'given';
    },
    withdraw_consent: () => {
      answers.connection = { ...answers.connection, consent_state: 'withdrawn_deleting', can_give: true };
      return 'withdrawn_deleting';
    },
  };
  await page.route('**/rest/v1/rpc/*', async (route) => {
    const name = new URL(route.request().url()).pathname.split('/').pop() ?? '';
    const answer = byName[name];
    // supabase-js posts every rpc; anything else (a preflight) goes on.
    if (!answer || route.request().method() !== 'POST') return route.fallback();
    posts.push({ name, body: route.request().postDataJSON() as unknown });
    const headers = { 'access-control-allow-origin': '*' };
    if (answers.failing.includes(name)) {
      return route.fulfill({ status: 500, headers, json: { code: 'XX000', message: 'e2e: server error' } });
    }
    return route.fulfill({ status: 200, headers, json: answer() });
  });
  return { posts };
}
