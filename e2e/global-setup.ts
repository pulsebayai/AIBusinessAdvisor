import { expect } from '@playwright/test';

import { deleteAllMessages, newMessage, OTP_SUBJECT, seenIds } from './helpers/mailpit';
import { isLocalSupabase, requestOtpApi, supabaseUrl, uniqueEmail } from './helpers/users';

/**
 * Runs once per `playwright test` (and per CI shard).
 * - Local stack only: clears Mailpit, then waits until auth sends OTP emails with our
 *   template. Right after `supabase start`, auth sends a few seconds of its default
 *   "Your sign-in link" email (no code) until its template reloader fetches ours.
 * - Any non-local target (01b prod smoke): does nothing; smoke specs are read-only.
 */
export default async function globalSetup(): Promise<void> {
  supabaseUrl(); // fail fast with a clear message when the env is not exported
  if (!isLocalSupabase()) return;

  await deleteAllMessages();
  await expect
    .poll(
      async () => {
        const email = uniqueEmail('warmup');
        const seen = await seenIds(email);
        await requestOtpApi(email);
        let subject: string | null = null;
        await expect
          .poll(async () => (subject = (await newMessage(email, seen))?.Subject ?? null), {
            message: 'warm-up email arrives in Mailpit',
            timeout: 15_000,
          })
          .not.toBeNull();
        return subject;
      },
      {
        message: 'auth sends OTP emails with the AI Business Advisor template',
        timeout: 90_000,
        intervals: [2_000, 3_000, 5_000],
      },
    )
    .toBe(OTP_SUBJECT);
  await deleteAllMessages();
}
