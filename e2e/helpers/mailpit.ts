import { expect } from '@playwright/test';

/**
 * Reads OTP emails from the local Mailpit (spec "Test strategy": OTP in e2e).
 * Codes and addresses are returned to the caller and never logged (AC-27): failure
 * messages name neither.
 */
export const MAILPIT_URL = (process.env.E2E_MAILPIT_URL ?? process.env.MAILPIT_URL ?? 'http://127.0.0.1:54324').replace(
  /\/$/,
  '',
);

/** Subject of `supabase/templates/otp.html` (config.jsonc `template.magic_link.subject`). */
export const OTP_SUBJECT = 'Your AI Business Advisor sign-in code';

type Summary = { ID: string; Subject: string };

async function mailpit(pathname: string, init?: RequestInit): Promise<unknown> {
  const res = await fetch(`${MAILPIT_URL}${pathname}`, init);
  if (!res.ok) throw new Error(`Mailpit ${init?.method ?? 'GET'} ${pathname.split('?')[0]} → ${res.status}`);
  return res.status === 200 ? res.json().catch(() => undefined) : undefined;
}

async function messagesTo(email: string): Promise<Summary[]> {
  const query = encodeURIComponent(`to:"${email}"`);
  const body = (await mailpit(`/api/v1/search?query=${query}&limit=50`)) as { messages?: Summary[] };
  return body.messages ?? [];
}

export async function deleteAllMessages(): Promise<void> {
  await mailpit('/api/v1/messages', { method: 'DELETE' });
}

/** Ids of messages already in the inbox for `email`; call before triggering a send. */
export async function seenIds(email: string): Promise<Set<string>> {
  return new Set((await messagesTo(email)).map((m) => m.ID));
}

/** The newest message for `email` not in `seen` (any subject), or null. */
export async function newMessage(email: string, seen: Set<string>): Promise<Summary | null> {
  return (await messagesTo(email)).find((m) => !seen.has(m.ID)) ?? null;
}

/**
 * Waits for a new OTP email (our template's subject) for `email` and returns its 6-digit code.
 * Default-template emails (auth's first seconds after `supabase start`) are ignored.
 */
export async function waitForOtp(email: string, seen: Set<string>, timeout = 30_000): Promise<string> {
  let id: string | null = null;
  await expect
    .poll(
      async () => {
        const fresh = (await messagesTo(email)).find((m) => !seen.has(m.ID) && m.Subject === OTP_SUBJECT);
        id = fresh?.ID ?? null;
        return id !== null;
      },
      { message: 'an OTP email for the test user arrives in Mailpit', timeout },
    )
    .toBe(true);
  const message = (await mailpit(`/api/v1/message/${id}`)) as { Text?: string; HTML?: string };
  const match = /\b(\d{6})\b/.exec(`${message.Text ?? ''}\n${message.HTML ?? ''}`);
  if (!match) throw new Error('OTP email has no 6-digit code');
  return match[1];
}
