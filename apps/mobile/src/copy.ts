/**
 * UI copy, verbatim from spec 01a "Copy (exact strings)" (S1–S9, E1–E8, buttons, loading),
 * spec 02 "Freshness line" (F1–F4) and "Body (empty state)" (S7b), spec 03 "One line per state"
 * (F1+, F5–F7, area names),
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
    /** S7b (02): body for any status but `not_synced`. */
    emptyBodyIncoming:
      "Your Tally data is coming in. We show a figure only after it matches Tally. Then you'll see your business health and the 1–2 things to do today.",
    /** F1 (02); `when` from formatAsOf. Visible text and spoken text. */
    synced: (when: string) => `Tally synced ${when}`,
    syncedSpoken: (whenSpoken: string) => `Tally synced ${whenSpoken}`,
    /** F2 (02) */
    stale: (when: string) => `Tally synced ${when} · Update delayed on our side`,
    staleSpoken: (whenSpoken: string) => `Tally synced ${whenSpoken}. Update delayed on our side.`,
    /** F3 (02) */
    beingChecked: 'Tally data being checked',
    /** F4 (02) */
    couldntRefresh: (when: string) => `Tally synced ${when} · Couldn't refresh`,
    couldntRefreshSpoken: (whenSpoken: string) => `Tally synced ${whenSpoken}. Couldn't refresh.`,
    /** F1+ (03): checks passed. */
    syncedChecked: (when: string) => `Tally synced ${when} · Figures match Tally`,
    syncedCheckedSpoken: (whenSpoken: string) => `Tally synced ${whenSpoken}. Figures match Tally.`,
    /** F5 (03): checks partial; `areas` from labels (an owner name, "X and y" or "Some"). */
    partial: (when: string, areas: string) => `Tally synced ${when} · ${areas} figures being checked`,
    partialSpoken: (whenSpoken: string, areas: string) =>
      `Tally synced ${whenSpoken}. ${areas} figures being checked.`,
    /** F6 (03): checks being checked, or not yet mapped. */
    checking: (when: string) => `Tally synced ${when} · Figures being checked`,
    checkingSpoken: (whenSpoken: string) => `Tally synced ${whenSpoken}. Figures being checked.`,
    /** F7 (03): past 48 h; nothing is being checked, we wait for Tally. */
    tooOld: (when: string) => `Tally synced ${when} · Waiting for Tally to sync again`,
    tooOldSpoken: (whenSpoken: string) => `Tally synced ${whenSpoken}. Waiting for Tally to sync again.`,
    /** {Areas} (03): F5 when fewer than 3 areas are named. */
    someAreas: 'Some',
    /** Owner names per area key, in the fixed area order (03 spec {Areas}). */
    areaNames: {
      sales: 'Sales',
      purchases: 'Purchase',
      party_balances: 'Customer and supplier',
      bills: 'Bill',
      cash_bank: 'Cash and bank',
      other: 'Expense and income',
      stock: 'Stock',
    } as Record<string, string>,
  },

  /** 07 spec "Screen". */
  dashboard: {
    title: 'Classic dashboard',
    menuHelper: 'Sales, balances and bills, as in your books',
    loading: 'Loading your figures',
    loadFailed: "We couldn't load your figures. Try again.",
    askOwner: 'Ask the owner for these figures.',
    figuresTo: (day: string) => `Figures to ${day}, from your Tally books.`,
    averageNote: '3-month average: figures up to the same day in each of the last 3 months.',
    soFar: (month: string) => `${month} so far`,
    thisMonth: 'This month',
    sales: 'Sales',
    purchases: 'Purchases',
    grossProfit: 'Gross profit',
    grossProfitNote: 'Sales less the cost of the goods you sold, not all purchases.',
    margin: 'Margin',
    gstNote: 'Without GST, after returns.',
    moneyIn: 'Money received',
    moneyOut: 'Money paid',
    transfersNote: 'Transfers between your own accounts are left out.',
    balances: 'Balances',
    cashBank: 'Cash and bank',
    cashNote: 'What your books show, after any overdraft. Your bank may differ.',
    receivables: 'Customers owe you',
    payables: 'You owe suppliers',
    monthlySales: 'Monthly sales',
    notEnough: 'Not enough data yet',
    unavailable: 'Not available right now',
    customerBills: 'Customer bills by age',
    ages: {
      not_due: 'Not due yet',
      d1_30: '1–30 days late',
      d31_60: '31–60 days late',
      d61_90: '61–90 days late',
      d90_plus: 'Over 90 days late',
      no_due_date: 'No due date',
    },
    totalBills: 'Total open bills',
    customerNote: "Bills only. Balances not linked to a bill are in 'Customers owe you' but not here.",
    supplierBills: 'Supplier bills due',
    overdue: 'Overdue',
    due7: 'Due in 7 days',
    noDueDate: 'No due date',
    supplierNote:
      "Bills due later, and payments not matched to a bill, are not shown. So this does not add up to 'You owe suppliers'.",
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
    signOutEverywhereHelper: 'Use this if a phone or computer is lost. Other devices sign out within an hour',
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
    /** E9 (A17) */
    sendFailed: "We couldn't send the code right now. Try again in a minute.",
    /** E10 (A17) */
    verifyFailed: "We couldn't check the code right now. Try again in a minute.",
    /** E6 */
    loadFailed: "We couldn't load your business. Try again.",
    /** E7 */
    noAccess:
      "You don't have access to this business any more. Sign out and sign in with another email.",
    /** E11 (web channel) */
    signOutEverywhereFailed:
      "We couldn't sign you out everywhere. You're still signed in. Check your internet and try again.",
    /** E8 */
    sessionExpired: 'You were signed out for your security. Sign in again.',
  },

  buttons: {
    sendCode: 'Send code',
    sending: 'Sending…',
    verify: 'Verify',
    checking: 'Checking…',
    resend: 'Send a new code',
    /** Visible text and accessible name of the counting resend button (A9, WCAG 2.5.3 Label in Name). */
    resendIn: (seconds: number) => `Send a new code in ${formatMSS(seconds)}`,
    changeEmail: 'Change email',
    tryAgain: 'Try again',
    signOut: 'Sign out',
    signOutEverywhere: 'Sign out everywhere',
    menu: 'Menu',
    /** 04b: back button of every page other than Today. */
    backToToday: 'Back to Today',
  },

  loading: {
    generic: 'Loading',
    business: 'Loading your business',
  },
} as const;
