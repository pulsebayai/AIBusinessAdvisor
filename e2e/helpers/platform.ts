import { createHmac } from 'node:crypto';

import type { Page } from '@playwright/test';

import { localSql } from './connection';
import { FIXTURE } from './users';

/**
 * 09: helpers for the admin page and the owner's access code.
 * - `makeAdmin`, `passedCheck` and `markNotified` write to the local stack only: there is no Tally list and no email there.
 * - `routePlatform` answers the admin page's calls with fixed answers, on any target.
 */

/** The code an authenticator app shows now for this key (RFC 6238: SHA-1, 30 seconds, 6 digits). */
export function totp(secret: string, at = Date.now()): string {
  const bits = [...secret.replace(/[\s=]/g, '').toUpperCase()]
    .map((ch) => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(ch).toString(2).padStart(5, '0'))
    .join('');
  const key = Buffer.from((bits.match(/.{8}/g) ?? []).map((b) => parseInt(b, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(at / 30_000)));
  const mac = createHmac('sha1', key).update(counter).digest();
  const offset = mac[mac.length - 1] & 15;
  return String((mac.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, '0');
}

export function makeAdmin(email: string): void {
  localSql('makeAdmin', `insert into app.platform_admin (user_id) select id from auth.users where email = :'email';`, { email });
}

/** A check of a made-up company that the Tally side has already confirmed. */
export function passedCheck(admin: string, check: string, company: string, name: string): void {
  localSql(
    'passedCheck',
    `insert into app.company_check (id, admin_id, company_id, tally_name, started_at, passed_at)
       select :'check', id, :'company', :'name', now() - interval '1 minute', now() from auth.users where email = :'admin';`,
    { admin, check, company, name },
  );
}

/** As if the notice email had been accepted for sending. */
export function markNotified(email: string): void {
  localSql('markNotified', `update app.company_invite set notified_at = now() where email = :'email' and ended_at is null;`, { email });
}

const COMPANY = { company_id: 'c0000000-0000-4000-8000-000000000001', name: 'Asha Traders (test)', books_from: '2024-04-01', last_synced_at: '2026-12-27T05:00:00Z', twin: false, state: 'free' };

export function platformAnswers(): Record<string, unknown> {
  return {
    admin_state: { is_admin: true, has_code: true, code_fresh: true },
    admin_find: [
      { ...COMPANY, twin: true },
      { ...COMPANY, company_id: 'c0000000-0000-4000-8000-000000000002', state: 'linked' },
    ],
    admin_start_check: 'k1',
    admin_check: 'waiting',
    admin_invite: { invite_id: 'i1', code: '12345678' },
    admin_access: {
      invitations: [
        {
          id: 'i1', email: 'asha.with.a.long.address@nexa.test', tally_name: 'Asha Traders (test)', business_name: 'Asha Traders', invited_by: FIXTURE.owner,
          created_at: '2026-12-27T05:00:00Z', expires_at: '2027-01-10T05:00:00Z', notice_problem: 'not_set_up', state: 'waiting_notice',
        },
      ],
      businesses: [
        {
          id: 'b1', name: 'Bharat Stores (test)', is_sample: false, owners: [{ user_id: 'u9', email: 'bharat@nexa.test' }], linked: true, consent: 'given',
          tally_access: 'closed', tally_problem: 'check_needed:not_verified', rejected_at: null,
        },
      ],
      log: Array.from({ length: 12 }, () => ({ at: '2026-12-27T05:00:00Z', action: 'invited', by: FIXTURE.owner, about: 'Asha Traders' })),
    },
  };
}

export async function routePlatform(page: Page, answers: Record<string, unknown>): Promise<{ posts: { name: string; body: unknown }[] }> {
  const posts: { name: string; body: unknown }[] = [];
  await page.route('**/rest/v1/rpc/*', async (route) => {
    const name = new URL(route.request().url()).pathname.split('/').pop() ?? '';
    if (!(name in answers) || route.request().method() !== 'POST') return route.fallback();
    posts.push({ name, body: route.request().postDataJSON() as unknown });
    return route.fulfill({ status: 200, headers: { 'access-control-allow-origin': '*' }, json: answers[name] });
  });
  return { posts };
}
