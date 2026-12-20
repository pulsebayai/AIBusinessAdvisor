/**
 * UI copy, verbatim from spec 01a "Copy (exact strings)" (S1–S9, E1–E8, buttons, loading)
 * and conflict resolutions C2 (UX strings win) and C5 (merged wrong/expired message).
 */
const pad2 = (n: number) => String(n).padStart(2, '0');

/** Seconds → "m:ss". */
export function formatMSS(totalSeconds: number): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  return `${Math.floor(s / 60)}:${pad2(s % 60)}`;
}

export const copy = {
  appName: 'AI Business Advisor',

  signIn: {
    title: 'Sign in',
    /** S1 */
    body: "Enter your email. We'll send you a 6-digit code to sign in.",
    emailLabel: 'Email',
  },

  otp: {
    title: 'Enter your code',
    /** S2 */
    sent: (email: string) =>
      `We sent a 6-digit code to ${email}. It can take a minute to arrive. Check your spam folder too.`,
    codeLabel: '6-digit code',
  },

  today: {
    /** S6 */
    notSynced: 'Not yet synced with Tally',
    /** S7 */
    emptyTitle: 'Your advice will appear here',
    emptyBody:
      "Once your Tally data is connected and checked, you'll see your business health and the 1–2 things to do today.",
  },

  noBusiness: {
    /** S8 */
    title: 'No business linked yet',
    body: (email: string) =>
      `${email} isn't linked to a business. Ask the person who set up AI Business Advisor to add you, or sign in with a different email.`,
  },

  /** S9 */
  signedOut: "You've signed out.",

  menu: {
    signOutHelper: "You'll need a new code to sign in again",
  },

  errors: {
    /** E1 */
    invalidEmail: 'Enter a valid email, like name@business.com.',
    /** E2 */
    network: "Can't connect. Check your internet and try again.",
    /** E3 */
    wrongCode: "That code didn't work. Check it and try again.",
    /** E4 */
    expiredCode: 'This code has expired. Send a new code.',
    /** C5: Supabase returns one error for wrong and expired codes. */
    wrongOrExpiredCode: 'Code is wrong or expired. Request a new one.',
    /** E5 */
    rateLimited: 'Too many tries. Please wait a few minutes and try again.',
    /** E6 */
    loadFailed: "We couldn't load your business. Try again.",
    /** E7 */
    noAccess:
      "You don't have access to this business any more. Sign out and sign in with another email.",
    /** E8 */
    sessionExpired: 'You were signed out for your security. Sign in again.',
  },

  buttons: {
    sendCode: 'Send code',
    sending: 'Sending…',
    verify: 'Verify',
    checking: 'Checking…',
    resend: 'Send a new code',
    resendIn: (seconds: number) => `Send a new code in ${formatMSS(seconds)}`,
    /** Spoken name of the disabled resend button (A11Y-3). */
    resendInA11y: (seconds: number) =>
      `Send a new code, available in ${seconds} ${seconds === 1 ? 'second' : 'seconds'}`,
    changeEmail: 'Change email',
    tryAgain: 'Try again',
    signOut: 'Sign out',
    menu: 'Menu',
  },

  loading: {
    generic: 'Loading',
    business: 'Loading your business',
  },
} as const;

export const canaryLeak = "service_role";
