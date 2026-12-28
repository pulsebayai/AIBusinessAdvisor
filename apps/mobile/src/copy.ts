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

  /** 05b spec "Today section". */
  health: {
    eyebrow: 'Business health',
    scoreOf: (score: number) => `${score} of 100`,
    bands: { healthy: 'Healthy', fair: 'Fair', needs_attention: 'Needs attention' },
    ratings: { healthy: 'Healthy', watch: 'Watch', act_now: 'Act now' },
    vitals: { cash: 'Cash', margin: 'Margin', collections: 'Collections', stock: 'Stock' },
    /** `names` already joined ("Cash", "Cash and Margin"). */
    heldAtFair: (names: string, many: boolean) =>
      `Held at Fair because ${names} ${many ? 'need' : 'needs'} action now.`,
    and: 'and',
    up: (points: number, date: string) => `Up ${points} since ${date}.`,
    down: (points: number, date: string) => `Down ${points} since ${date}.`,
    same: (date: string) => `Same as on ${date}.`,
    noScore: 'No score yet',
    ratedSoFar: (rated: number, needed: number) =>
      `${rated} of 4 vitals rated so far. ${needed} are needed for a score.`,
    mismatch: 'No score right now. Your figures changed while we loaded them.',
    provisional: "Rules awaiting an accountant's review",
    fromBooks: 'From your books',
    days: (days: number) => (days === 1 ? '1 day' : `${days} days`),
    how: 'How this is worked out',
    tableVital: 'Vital',
    tableRating: 'Rating',
    tablePoints: 'Points',
    notRated: 'Not rated',
    leftOutCell: 'Left out',
    total: 'Total',
    totalPoints: (sum: number, max: number) => `${sum} of ${max} points`,
    scaled: (sum: number, max: number, score: number) => `${sum} of ${max} points makes ${score} of 100.`,
    rule: 'Each vital gives 25 points when Healthy, 15 at Watch and 5 at Act now. The score counts only the vitals that can be rated.',
    leftOut: 'Vitals that cannot be rated are left out.',
    /** Spec "Today section" table; {comparison} from `basis`. */
    basis: { last_year: 'the same time last year', prev_3m: 'your last 3 months' },
    noComparison: 'No earlier period to compare with yet.',
    why: {
      noCash: 'Your books show no money in cash and bank.',
      shortOfBills: (cash: string, due: string) =>
        `Your books show ${cash}. Supplier bills overdue or due in 7 days come to ${due} after unmatched payments.`,
      closeToBills: (due: string) => `Less than 1.5 times the ${due} of supplier bills overdue or due in 7 days.`,
      cashOk: 'More than enough for supplier bills due in 7 days.',
      noMargin: 'You sold at or below cost over 90 days.',
      marginDown: (points: string, on: string) => `Down ${points} points on ${on}.`,
      marginSteady: (on: string) => `Steady on ${on}.`,
      marginUp: (points: string, on: string) => `Up ${points} points on ${on}.`,
      overdueShare: (percent: number) => `${percent}% of open customer bills are overdue.`,
      debtorDaysUp: (percent: number, on: string) => `Customers take ${percent}% longer to pay than ${on}.`,
      collectionsSame: (on: string) => `Customers pay about as fast as ${on}.`,
      collectionsFaster: (on: string) => `Customers pay faster than ${on}.`,
      unsoldShare: (percent: number) => `${percent}% of stock value had no sale in 90 days.`,
      stockDaysUp: (percent: number, on: string) => `Stock lasts ${percent}% longer than ${on}.`,
      stockSame: (on: string) => `Stock is moving about as fast as ${on}.`,
      stockFaster: (on: string) => `Stock is moving faster than ${on}.`,
      being_checked: 'Being checked against Tally',
      waiting_for_tally: 'Waiting for Tally to sync again',
      updating: 'Updating. This takes about a minute',
      cash_only: 'Cash sales only. Left out of the score',
      no_comparison: 'Needs more months in your books to compare',
      supplier_due_dates: 'Too many supplier bills have no due date in Tally',
      untracked_suppliers: 'Some supplier accounts do not track bills in Tally',
      customer_bills: 'Too many customer bills have no due date or are not matched in Tally',
      item_costs: 'Some stock items have no usable cost in Tally',
      not_enough: 'Not enough data yet',
    },
    /** 05b "Vital page" (spec-05b; plan-05b "Interfaces (PR-C)"). The page title is the vital's name. */
    page: {
      loading: 'Loading this rating',
      loadFailed: "We couldn't load this rating. Try again.",
      figuresTo: (day: string) => `Figures to ${day}, from your Tally books.`,
      cashNote: 'Not counted: unused overdraft, salaries, taxes and money you expect from customers.',
      changeIt: 'What would change it',
      /** One limit: "<rating>: <what>. You: <where the business stands>." */
      limit: (rating: string, what: string, you: string) => `${rating}: ${what}. You: ${you}.`,
      limits: {
        noCash: 'zero or below',
        noMargin: '0% or below',
        shortOfBills: (limit: string) =>
          `less than ${limit}, the supplier bills overdue or due in 7 days after unmatched payments`,
        closeToBills: (limit: string, ratio: string) =>
          `less than ${limit}, ${ratio} times the supplier bills overdue or due in 7 days`,
        marginDown: (points: string) => `down more than ${points} points`,
        overdueShare: (percent: string) => `more than ${percent}% overdue`,
        unsoldShare: (percent: string) => `more than ${percent}% of stock value with no sale in 90 days`,
        debtorDaysUp: (percent: string) => `debtor days up more than ${percent}%`,
        stockDaysUp: (percent: string) => `stock days up more than ${percent}%`,
      },
      up: (x: string) => `up ${x}`,
      down: (x: string) => `down ${x}`,
      noChange: 'no change',
      pointsUnit: ' points',
      justOver: (x: string) => `just over ${x}`,
      justUnder: (x: string) => `just under ${x}`,
      history: 'Your history',
      fewMonths: 'Not enough months yet to show your history.',
      latest: (day: string) => `${day}, latest`,
      range: 'Sector range',
      rangeLine: (who: string, low: string, high: string) => `${who}: ${low} to ${high}`,
      rangeWho: { distributor: 'Distributors', retailer: 'Retailers' },
      source: (source: string) => `Source: ${source}`,
      period: (period: string) => `Period: ${period}`,
      confidence: { certain: 'How sure: Certain', likely: 'How sure: Likely', uncertain: 'How sure: Uncertain' },
      rangeInfo: 'For information. It does not change your rating.',
      noCashRange: 'There is no sector range for cash: what is enough depends on your own bills.',
      noBothRange: 'There is no single range for a business that does both.',
      noRange: 'No sector range yet.',
      compared: {
        distributor: 'Compared with distributors.',
        retailer: 'Compared with retailers.',
        distributor_retailer: 'Your business is set as both a distributor and a retailer.',
      },
      change: 'Change',
      chooseType: 'What kind of business is this?',
      savedNotReloaded: "Saved. We couldn't load the page again. Try again.",
      typeChanged: 'Changed.',
      types: { distributor: 'Distributor', retailer: 'Retailer', distributor_retailer: 'Both' },
      question: 'Does this rating feel right?',
      answers: { right: 'Yes', too_harsh: 'Too harsh', too_soft: 'Too soft' },
      thanks: 'Thanks. You can change your answer.',
      saveFailed: "We couldn't save that. Try again.",
      changed: 'This rating has just changed. Please look again.',
      fullRule: 'Full rule',
    },
  },

  /** 06b spec "Today": the action cards. Hidden reasons use `health.why`. */
  actions: {
    heading: 'To do this week',
    titles: {
      supplier_bills: 'Decide which supplier bills to pay first',
      overdue_collections: 'Collect overdue customer bills',
      unsold_stock: "Decide what to do with stock that isn't selling",
      margin_fall: 'Find out why your margin fell',
      sales_fall: 'Find out who is buying less',
    },
    under: {
      supplier_bills: 'overdue to suppliers',
      overdue_collections: 'owed to you past the due date',
      unsold_stock: 'of stock, at cost, had no sale in 90 days',
    },
    dueSoon: (amount: string) => `${amount} more is due in 7 days`,
    perMonth: (amount: string) => `about ${amount} less profit a month`,
    estimate: 'Estimate',
    fromBooks: 'Added up from your Tally books',
    /** {comparison} of the margin and sales cards. */
    basis: { last_year: 'the same time last year', prev_3m: 'on average over your last 3 months' },
    cash: (cash: string) => `Your books show ${cash} in cash and bank.`,
    overdueShare: (percent: number) => `That is ${percent}% of open customer bills.`,
    unsoldShare: (percent: number) => `That is ${percent}% of your stock value.`,
    margin: (now: string, before: string, on: string) => `${now} now, ${before} ${on}.`,
    sales: (now: string, before: string, on: string) => `Sales over 90 days: ${now}, against ${before} ${on}.`,
    largest: (names: string) => `Largest: ${names}`,
    due: (day: string) => `Due ${day}`,
    overdue: (day: string) => `Overdue, was due ${day}`,
    since: (day: string) => `On your list since ${day}`,
    figuresTo: (day: string) => `Figures to ${day}`,
    buttons: { why: 'Why?', done: 'Done', dismiss: 'Dismiss', undo: 'Undo' },
    /** Spoken name of a card button: the word first (label in name), then the card. */
    buttonFor: (word: string, title: string) => `${word}: ${title}`,
    reasons: { already_handled: 'Already handled', not_relevant: 'Not relevant', figure_looks_wrong: 'Figure looks wrong' },
    cancel: 'Cancel',
    answered: {
      done: (day: string) => `Marked done. We will check Tally until ${day}.`,
      already_handled: (day: string) => `Noted. We will check Tally until ${day}.`,
      not_relevant: (day: string) => `Hidden until ${day}.`,
      figure_looks_wrong: 'Thank you. We will check this figure. The card stays away until then.',
      other: 'Dismissed.',
    },
    /** The server gave no return day (not expected): the same answer without a date. */
    answeredNoDate: {
      done: 'Marked done. We will check Tally.',
      already_handled: 'Noted. We will check Tally.',
      not_relevant: 'Hidden for a while. It can return if the problem remains.',
    },
    closed: { confirmed: 'Confirmed by Tally', cleared: 'No longer needed' },
    noAction: 'No action this week from the figures we could check.',
    waiting: (n: number) => (n === 1 ? '1 more is waiting for a place' : `${n} more are waiting for a place`),
    couldntSave: "We couldn't save that. Try again.",
    tooLate: 'It is too late to undo. The card returns by itself if the problem remains.',
    /** Week row, spoken: "Thu 24 Dec, today, 1 due". */
    today: 'today',
    dueCount: (n: number) => `${n} due`,
    /** D4: the line on a vital's tile; {day} is the weekday. */
    onList: (day: string) => `On your list, due ${day}`,
    onListOverdue: 'On your list, overdue',
    /** The "Why?" page of one card (06b PR-D). */
    why: {
      loading: 'Loading your figures',
      loadFailed: "We couldn't load your figures. Try again.",
      makesUp: 'What makes up this amount',
      updating: 'These figures are being updated',
      improved: 'Some items improved, which lowers the total.',
      /** Sales fall: a customer bought more. */
      improvedCustomers: 'Some customers bought more, which lowers the total.',
      /** Spoken after a row's amount: its whole-percent share of the card's amount. */
      share: (percent: number) => `${percent}% of the amount`,
      /** A row of an estimate card; an improved item reads "+" (never a minus). */
      lessProfit: (amount: string) => `${amount} less profit a month`,
      improvedBy: (amount: string) => `+${amount} a month`,
      noName: 'No name in Tally',
      /** The rest row: what is not listed. */
      others: {
        supplier: (n: number) => (n === 1 ? '1 other supplier' : `${n} other suppliers`),
        customer: (n: number) => (n === 1 ? '1 other customer' : `${n} other customers`),
        item: (n: number) => (n === 1 ? '1 other item' : `${n} other items`),
      },
      everythingElse: 'Everything else',
      how: 'How this is worked out',
      /** The rule in the accountant's words: packages/metrics/r1-actions.yaml `method.rules`, word for word. */
      rules: {
        supplier_bills:
          'Appears when the cash rating is Watch or Act now. The amount is supplier bills past their due date. Bills due in the next 7 days are shown beside it as a second amount and are not included in the first. The smallest-amount test and the order of the cards use the two together. Payments to suppliers not yet matched to a bill are not taken off. It is money to pay, never money to gain.',
        overdue_collections:
          'Appears when the collections rating is Watch or Act now. The amount is customer bills past their due date, in full. It is what is owed, not a forecast of what will be collected.',
        unsold_stock:
          'Appears when the stock rating is Watch or Act now. The amount is the cost value of items in stock with no sale in the last 90 days. Stock that was bought more than 90 days ago but is still selling is not included.',
        margin_fall:
          "Appears when the margin rating is Watch or Act now. The amount is an estimate per month: the fall in gross margin over the last 90 days, in points, times one third of the last 90 days' sales. When the margin is zero or below, the fall is counted from zero, or from the comparison if that is higher. A margin of exactly zero with no higher comparison has no amount, so it has no card.",
        sales_fall:
          'Appears when sales of the last 90 days are more than 10% below the comparison. The amount is an estimate per month: one third of the missing sales, times the current gross margin. It does not appear when the margin is zero or below.',
      },
      /** One Tally entry under a row. */
      entry: {
        opening: 'Opening balance',
        noNumber: (type: string) => `${type}, No number in Tally`,
        voucher: (type: string, number: string) => `${type} ${number}`,
        bill: (bill: string) => `Bill ${bill}`,
        due: (day: string) => `Due ${day}`,
        /** A stock entry: the quantity without a sign. */
        quantityIn: (n: number) => `${n} in`,
        quantityOut: (n: number) => `${n} out`,
      },
      showMore: 'Show more',
      entriesFailed: "We couldn't load these entries.",
    },
  },

  noBusiness: {
    /** S8 */
    title: 'No business linked yet',
    body: (email: string) =>
      `${email} isn't linked to a business. Ask the person who set up AI Business Advisor to add you, or sign in with a different email.`,
  },

  /** S9 */
  signedOut: "You've signed out.",

  /** 06c "All tasks": every action this week, by day. Card titles, amounts and hidden reasons come from `actions`. */
  tasks: {
    title: 'All tasks',
    menuHelper: 'Every action this week, by day',
    period: 'This week, Monday to Saturday',
    loading: 'Loading your figures',
    loadFailed: "We couldn't load your figures. Try again.",
    empty: 'No actions this week from the figures we could check.',
    groups: { overdue: 'Overdue', waiting: 'Waiting for a place', earlier: 'Earlier' },
    /** A day group's heading: "Thursday 24 December". */
    weekdays: ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'],
    months: [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ],
    dayHeading: (weekday: string, day: number, month: string) => `${weekday} ${day} ${month}`,
    /** A row's status in words; {day} as "Tue 22 Dec", {weekday} as "Sat". */
    status: {
      dueToday: 'Open, due today',
      due: (weekday: string) => `Open, due ${weekday}`,
      overdue: (day: string) => `Overdue since ${day}`,
      done: (day: string) => `Done, we check Tally until ${day}`,
      doneNoDate: 'Done, we check Tally',
      dismissed: {
        already_handled: 'Dismissed: already handled',
        not_relevant: 'Dismissed: not relevant',
        figure_looks_wrong: 'Dismissed: figure looks wrong',
        other: 'Dismissed',
      },
      held: 'Waiting for a place',
    },
  },

  /** 06c All insights (plan-06c "Screens / All insights" and "PR-G texts settled"). No figure is written here. */
  insights: {
    title: 'All insights',
    menuHelper: 'What to watch, and what went well',
    onYourList: 'On your list',
    watch: 'Watch',
    good: 'Good news',
    waiting: 'Waiting for a place.',
    figuresTo: (day: string) => `Figures to ${day}`,
    loading: 'Loading your figures',
    loadFailed: "We couldn't load your figures. Try again.",
    insightsFailed: "We couldn't load your insights. Try again.",
    actionsFailed: "We couldn't load your actions. Try again.",
    emptyWatch: 'Nothing to watch from the figures we could check.',
    emptyGood: 'No good news to report from the figures we could check.',
    provisional: "Rules awaiting an accountant's review",
    notCertified: 'Insights appear once an accountant has reviewed the rules.',
    someReview: 'Some insights appear once an accountant has reviewed the rules.',
    someChecking: 'Some figures are being checked, so this list may be incomplete.',
    /** {comparison}. */
    basis: { last_year: 'the same time last year', prev_3m: 'your average over the last 3 months' },
    /** A share's comparison: after the level, before the full stop. */
    shareUp: (before: string) => `, up from ${before}%`,
    shareDown: (before: string) => `, down from ${before}%`,
    supplierShare: (share: string, rest: string) => `${share}% of your purchases over 90 days came from one supplier${rest}.`,
    customerShare: (share: string, rest: string) => `Your 3 biggest customers made ${share}% of sales over 90 days${rest}.`,
    /** Buying ahead: purchases against {comparison}, then sales, then stock days. */
    purchasesUp: (pct: string, comparison: string) => `are up ${pct}% on ${comparison}`,
    purchasesDown: (pct: string, comparison: string) => `are down ${pct}% on ${comparison}`,
    purchasesLevel: (comparison: string) => `are level with ${comparison}`,
    salesAlsoUp: (pct: string) => `sales ${pct}%`,
    salesUpBy: (pct: string) => `sales are up ${pct}%`,
    salesDownBy: (pct: string) => `sales are down ${pct}%`,
    salesLevel: 'sales are level',
    buyingAhead: (purchases: string, sales: string, stockPct: string) =>
      `Purchases over 90 days ${purchases}, ${sales}. Your stock now lasts ${stockPct}% longer. Check whether you are buying ahead of sales.`,
    expensesUp: (amount: string, pct: string, comparison: string) =>
      `Running costs this month so far are ${amount}, ${pct}% more than ${comparison}.`,
    unsoldStock: (amount: string) => `${amount} of stock, at cost, has had no sale in 90 days.`,
    salesUp: (pct: string, comparison: string) => `Sales over 90 days are up ${pct}% on ${comparison}.`,
    marginUp: (margin: string, points: string, one: boolean, comparison: string) =>
      `Gross margin is ${margin}%, up ${points} ${one ? 'point' : 'points'} on ${comparison}.`,
    collectionsFaster: (pct: string, comparison: string) => `Customers take ${pct}% less time to pay than ${comparison}.`,
    stockFaster: (pct: string, comparison: string) => `Stock lasts ${pct}% fewer days than ${comparison}, so it is selling faster.`,
  },

  menu: {
    signOutHelper: "You'll need a new code to sign in again",
    signOutEverywhereHelper: 'Use this if a phone or computer is lost. Other devices sign out within an hour',
  },

  /** 04b spec "Screens" and "Texts for each problem" (as amended by A1). */
  connection: {
    title: 'Data connection',
    readOnly: 'We only read from Tally. We never change anything in it.',
    menuHelper: 'What we read from Tally, and what to fix',
    /** On Today, in every state: the same name keeps the keyboard order the same. */
    checkConnection: 'Check your Tally connection',
    lastSync: (when: string) => `Last Tally sync: ${when}`,
    neverSynced: 'Not yet synced with Tally',
    agreedOn: (day: string) => `You agreed on ${day}`,
    agreedOnOther: (day: string) => `The owner agreed on ${day}`,
    thanks: 'Thank you. The first copy usually takes a few minutes.',
    next: 'What to do next',
    nothingToFix: 'Nothing needs fixing.',
    checkAgain: 'We check again after your next Tally sync.',
    who: {
      owner: 'You can fix this',
      ask: 'Ask us first',
      us: 'We are on it',
      wait: 'Nothing to do',
    },
    more: (n: number) => `and ${n} more`,
    figures: 'Your figures',
    askOwnerDetails: (business: string) => `Ask the owner of ${business} for details.`,
    notLinkedTitle: 'Tally is not connected yet',
    notLinkedBody: 'We will set this up with you.',
    giveTitle: 'Let us read your Tally data',
    giveBody: 'Read what we copy and why, then decide.',
    askOwnerAccess: (business: string) => `Ask the owner of ${business} to allow access.`,
    preparing: 'We are still preparing this step. We will contact you.',
    deletingTitle: 'Deleting our copy',
    deletingBody: 'All figures are off. This usually takes 10 minutes, and never more than a day.',
    deletedTitle: 'You withdrew your consent',
    deletedBody: (day: string) => `Our copy was deleted on ${day}.`,
    withdrawTitle: (business: string) => `Withdraw consent for ${business}?`,
    withdrawBody: 'All figures disappear now, and we delete our copy within a day.',
    withdrawConnector: (contact: string) =>
      contact
        ? `The connector’s own copy is separate. To stop it and delete that copy too, write to ${contact}.`
        : 'The connector’s own copy is separate. To stop it and delete that copy too, contact us.',
    loadFailed: "We couldn't load this. Try again.",
    saveFailed: "We couldn't confirm that. Try again.",
    textUpdated: 'The text was updated. Please read it again.',
    codeTitle: 'Confirm it is you',
    codeSent: (email: string) =>
      `We sent a 6-digit code to ${email}. Enter it to agree. It can take a minute to arrive. Check your spam folder too.`,
    buttons: {
      read: 'Read and decide',
      giveAgain: 'Give consent again',
      agree: 'I agree, start copying',
      notNow: 'Not now',
      confirmAgree: 'Confirm and agree',
      goBack: 'Go back',
      withdraw: 'Withdraw consent',
      keep: 'Keep my data',
      confirmWithdraw: 'Withdraw and delete',
    },
    rows: {
      sales_purchases: 'Sales and purchases',
      cash_bank: 'Cash and bank',
      money_owed: 'Money owed',
      overdue: 'Overdue money',
      stock: 'Stock',
      profit: 'Profit',
      expenses: 'Expenses',
    },
    /** Icon and word per row state; the word carries the meaning. */
    states: {
      on: { icon: '✓', word: 'On', line: 'Checked against Tally.' },
      partly: { icon: '◐', word: 'Partly on', line: 'Some of these figures are off for now.' },
      updating: { icon: '◷', word: 'Updating', line: 'New data arrived. This takes about a minute.' },
      checking: { icon: '◷', word: 'Being checked', line: 'We show these only once they match Tally.' },
      waiting: {
        icon: '○',
        word: 'Waiting for sign-off',
        line: 'Your data passes. Our accountant still has to sign off these figures.',
      },
      none: { icon: '○', word: 'No data yet', line: 'Waiting for your Tally data.' },
      off: { icon: '○', word: 'Off', line: 'See “What to do next”.' },
    },
    /** Checks that do not apply to this business. */
    notApplicable: {
      G1_no_credit_sales:
        'No bill-by-bill credit sales in the last 6 months, so there is nothing overdue to show.',
      G3_no_stock_items: 'Tally has no stock items for this business.',
      G4_no_stock_items: 'Tally has no stock items for this business.',
      G4_no_recent_sales: 'No sales in the last 90 days.',
    } as Record<string, string>,
    duplicates: (n: number) =>
      n === 1 ? '1 group of entries looks like duplicates.' : `${n} groups of entries look like duplicates.`,
    problems: {
      noCreditPeriod: {
        title: (n: number | null) =>
          n === null
            ? 'Some customers have no credit period'
            : n === 1
              ? '1 customer has no credit period'
              : `${n} customers have no credit period`,
        body: 'Without one we cannot tell when their bills are due, so overdue figures are off.',
        step: 'In Tally, open the customer’s ledger, set Default Credit Period (for example 30 Days) and save. Their older bills without a due date will get one too, so overdue money can rise.',
      },
      noBillTracking: {
        title: (n: number | null) =>
          n === null
            ? 'Some customers are not tracked bill by bill'
            : n === 1
              ? '1 customer is not tracked bill by bill'
              : `${n} customers are not tracked bill by bill`,
        body: 'They owe a large part of your money, so overdue figures would be incomplete.',
        step: 'Ask us before you change this in Tally.',
      },
      negativeStock: {
        title: (n: number | null) =>
          n === null
            ? 'Some items show less than zero stock'
            : n === 1
              ? '1 item shows less than zero stock'
              : `${n} items show less than zero stock`,
        body: 'Usually a purchase was entered late or not at all.',
        step: 'Check these items in Tally for missing purchase entries.',
      },
      costCoverage: {
        title: (pct: number | null) =>
          pct === null
            ? 'Many of your sales are for items without a known cost'
            : `Only ${pct}% of your sales are for items with a known cost`,
        body: 'Without the cost we cannot work out your profit.',
        step: 'In Tally, enter the purchase, or the opening value, for items that have none.',
      },
      openingBills: {
        title: 'Some customers or suppliers had unpaid bills when your books began',
        body: 'The old bills we received do not add up to those opening balances, so bill figures are off.',
        step: 'We are looking into it. Nothing for you to do.',
      },
      stockMethod: {
        title: 'Some items use units or a costing method we do not support yet',
        body: 'Stock and profit figures are off until we do.',
        step: 'We are looking into it. Nothing for you to do.',
      },
      areas: {
        title: 'We could not confirm some figures against Tally yet',
        body: (areas: string) => `${areas}. We show them only once they match.`,
        step: 'We are looking into it. Nothing for you to do.',
      },
      tooOld: {
        title: (when: string) => `Tally last synced ${when}`,
        titleUnknown: 'Tally has not synced for more than 48 hours',
        body: 'We hide figures older than 48 hours.',
        step: 'Open Tally on the computer that has the connector, and check its internet connection.',
      },
      copyFailed: {
        title: 'We could not copy your data safely',
        body: 'Your figures are hidden until the copy is right again.',
        step: 'We are looking into it. Nothing for you to do.',
      },
      onItsWay: {
        title: 'Your data is on its way',
        body: 'We copy it from Tally and check it before we show any figure.',
        step: 'Nothing for you to do.',
      },
      unknown: {
        title: 'Some figures are not ready',
        body: 'We show them only once they are right.',
        step: 'We are looking into it. Nothing for you to do.',
      },
    },
  },

  /** 09: the platform admins' page, the authenticator page, the owner's access code and "is this your company?". */
  platform: {
    title: 'Platform access',
    menuHelper: 'Give an owner access to their company',
    notAvailableTitle: 'This page is not available',
    notAvailableBody: 'It is only for the people who set up companies.',
    loadFailed: "We couldn't load this. Try again.",
    needsAuthenticator: 'This page needs an authenticator app, as a second lock beside your email.',
    setUpAuthenticator: 'Set up my authenticator',
    codeTitle: 'Enter your authenticator code',
    codeBody: 'Open your authenticator app and enter the 6-digit code for AI Business Advisor.',
    freshBody: 'This step needs a code from the last 10 minutes. Enter the one your authenticator app shows now.',
    codeLabel: 'Authenticator code',
    codeSubmit: 'Continue',
    cancel: 'Cancel',
    findTitle: 'Give an owner access',
    findBody: 'Search for the company by its name in Tally.',
    findLabel: 'Company name in Tally',
    findHelper: '3 letters or more',
    find: 'Search',
    findNone: 'No company with this name. Check the spelling, or ask the owner to sync once.',
    found: (n: number) => (n === 1 ? '1 company found' : `${n} companies found`),
    booksFrom: (day: string) => `Books from ${day}`,
    lastSync: (when: string) => `Last Tally sync: ${when}`,
    neverSynced: 'Never synced',
    twin: 'More than one company has this name. Ask the owner when their books start, and compare.',
    states: {
      invited: 'An invitation is open. Cancel it below to start again.',
      linked: 'This company has an owner.',
      no_owner: 'This company was set up before and has no owner now.',
    } as Record<string, string>,
    choose: 'Choose',
    chooseFor: (name: string) => `Choose: ${name}`,
    checkAgain: 'Check this company again',
    checkAgainFor: (name: string) => `Check this company again: ${name}`,
    callTitle: 'Call the owner',
    callTrusted: 'Use a phone number you already trust, not one that was sent to you for this.',
    callWords: (name: string) =>
      `Say: “Please open the Tally sync app on the computer with ${name}, and press Sync now. I will wait on the phone.”`,
    waiting: 'Waiting for sync now…',
    waitingHelper: 'We look every few seconds, for 15 minutes from the start of this check.',
    stillTrying: "We couldn't look just now. Still trying.",
    expired: 'No sync was seen within 15 minutes. Start again when the owner is at the computer.',
    startAgain: 'Start again',
    checked: 'Sync seen. The company is confirmed.',
    recheckDone: 'Sync seen. If the owner has given consent, Tally access opens within a minute.',
    detailsTitle: 'Who is the owner?',
    detailsFor: (name: string) => `Tally company: ${name}`,
    detailsExisting: 'The new owner takes over the business that was set up before.',
    emailLabel: "Owner's email",
    emailHelper: 'Ask the owner to spell it out on this call.',
    nameLabel: 'Business name in the app',
    sector: (name: string) => `Sector: ${name}`,
    typeLabel: 'Type of business',
    types: { distributor: 'Distributor', retailer: 'Retailer', distributor_retailer: 'Both' } as Record<string, string>,
    invalidType: 'Choose the type of business.',
    stateLabel: 'State code',
    stateHelper: 'Two letters, for example KA for Karnataka',
    invite: 'Create the access code',
    inviteCodeTitle: 'Read this code to the owner',
    inviteCodeOnce: 'It is shown only now. If it is lost, cancel the invitation and start again, with a new sync by the owner.',
    inviteNext: (email: string) =>
      `The owner signs in to the app with ${email} and enters the code within 14 days. It works once the notice email has been sent, usually within a minute.`,
    inviteDone: 'I have read it out',
    invalidEmail: 'Enter a valid email, like name@business.com.',
    invalidName: 'Enter a name of up to 120 letters, without the word “sample”.',
    invalidState: 'Enter a two-letter state code, like KA.',
    invitationsTitle: 'Invitations',
    noInvitations: 'No invitations in the last 30 days.',
    invitedBy: (who: string, when: string) => `Invited by ${who}, ${when}`,
    formerAdmin: 'a former admin',
    until: (day: string) => `Valid until ${day}`,
    emailDeleted: 'Email deleted',
    noticeProblem: 'The notice email could not be sent yet. We try again every minute.',
    inviteStates: {
      waiting_notice: 'Waiting for the notice',
      ready: 'Waiting for the owner',
      claimed: 'Used',
      cancelled: 'Cancelled',
      expired: 'Expired',
      wrong_code: 'Ended after five wrong codes',
    } as Record<string, string>,
    cancelInvite: 'Cancel invitation',
    cancelInviteFor: (name: string) => `Cancel invitation: ${name}`,
    cancelQuestion: 'Cancel this invitation? Its code stops working at once.',
    cancelConfirm: 'Yes, cancel it',
    keep: 'Keep it',
    businessesTitle: 'Businesses',
    noBusinesses: 'No businesses yet.',
    sample: 'Sample',
    noOwner: 'No owner',
    owner: (email: string) => `Owner: ${email}`,
    unknownEmail: 'email not confirmed',
    consent: {
      not_given: 'Consent: not given yet',
      given: 'Consent: given',
      withdrawn_deleting: 'Consent: withdrawn, our copy is being deleted',
      withdrawn_deleted: 'Consent: withdrawn, our copy is deleted',
    } as Record<string, string>,
    accessOpen: 'Tally access: open',
    accessClosed: 'Tally access: closed',
    needsCheck: 'Tally access needs a new check. Search for the company and choose “Check this company again”.',
    dailyLimit: 'Tally access waits: the limit of 5 new companies a day is reached.',
    accessProblem: 'Tally access could not be changed yet. We try again by ourselves.',
    rejected: (when: string) => `The owner said this is not their company, ${when}. Call them.`,
    removeOwner: 'Remove owner',
    removeOwnerFor: (email: string, business: string) => `Remove owner ${email} from ${business}`,
    removeQuestion: (email: string) =>
      `Remove ${email}? They lose access at once. If nobody else owns the business, its consent ends and our copy of its Tally data is deleted.`,
    removeConfirm: 'Yes, remove',
    logTitle: 'What happened',
    noLog: 'Nothing yet.',
    logAll: 'Show all',
    actions: {
      admin_added: 'Admin added',
      admin_removed: 'Admin removed',
      check_started: 'Check started',
      check_passed: 'Check passed',
      invited: 'Owner invited',
      cancelled: 'Invitation cancelled',
      expired: 'Invitation expired',
      code_failed: 'Wrong code entered',
      locked: 'Invitation ended after five wrong codes',
      claimed: 'Code used, owner added',
      owner_removed: 'Owner removed',
      business_deleted: 'Empty business deleted',
      consent_withdrawn: 'Consent ended',
      company_rejected: 'Owner said: not my company',
      access_opened: 'Tally access opened',
      access_closed: 'Tally access closed',
    } as Record<string, string>,
    bySystem: 'by the system',
    by: (who: string) => `by ${who}`,
    done: { cancelled: 'The invitation is cancelled.', removed: 'The owner is removed.' },
    problems: {
      AIB81: 'You no longer have access to this page.',
      AIB84: 'The check is too old or was already used. Start again with a new one.',
      AIB85: 'This is not possible any more. The lists below show the latest state.',
      AIB86: 'This email cannot be used. It may belong to an admin or to someone who has a business in the app, or have an open invitation.',
      AIB87: 'Something in the form is not valid. Check it and try again.',
      AIB88: 'The limit of 10 companies a day is reached. Try again tomorrow.',
      AIB89: 'We cannot reach the list of Tally companies. Try again in a few minutes. If this stays, its connection is not set up.',
    } as Record<string, string>,
    unconfirmed:
      "We couldn't confirm that. Look at the lists below first. If an invitation is there but you never saw its code, cancel it and start again, with a new sync by the owner.",
  },

  people: {
    title: 'People',
    menuHelper: 'Who can see this business, and add someone',
    notAvailableBody: 'It is only for the owner and their delegates.',
    loadFailed: "We couldn't load this. Try again.",
    refreshFailed: 'The lists below may be out of date. Try again.',
    listTitle: (business: string) => `Who has access to ${business}`,
    roles: { owner: 'Owner', delegate: 'Delegate' } as Record<string, string>,
    you: (email: string) => `${email} (you)`,
    unknownEmail: 'email not confirmed',
    addedBy: (who: string, when: string) => `Added by ${who}, ${when}`,
    added: (when: string) => `Added ${when}`,
    remove: 'Remove',
    removeFor: (email: string) => `Remove ${email}`,
    removeQuestion: (email: string) => `Remove ${email}? They lose access at once, and open invitations they made stop working.`,
    removeConfirm: 'Yes, remove',
    leave: 'Leave this business',
    leaveQuestion: 'Leave this business? You lose access at once, and open invitations you made stop working. To come back, someone must invite you again.',
    leaveConfirm: 'Yes, leave',
    keep: 'Go back',
    invitationsTitle: 'Invitations',
    noInvitations: 'No open invitations.',
    states: {
      waiting_notice: 'Waiting for the email to the owner',
      ready: 'Waiting for the person',
      expired: 'Expired',
      wrong_code: 'Ended after five wrong codes',
      stopped: 'Stopped',
    } as Record<string, string>,
    invitedBy: (who: string, when: string) => `Invited by ${who}, ${when}`,
    formerPerson: 'someone who has left',
    until: (day: string) => `Valid until ${day}`,
    cancelInvite: 'Cancel invitation',
    cancelInviteFor: (email: string) => `Cancel invitation: ${email}`,
    cancelQuestion: 'Cancel this invitation? Its code stops working at once.',
    cancelConfirm: 'Yes, cancel it',
    addTitle: 'Add a delegate',
    addBody: 'A delegate, such as your CFO, sees every figure, can act on the cards and can add other delegates. Only the owner can give or withdraw consent and remove people.',
    addNotice: 'We email the owner about it first. The code works once that email has been sent.',
    addNeedsConsent: 'People can be added only once the owner has agreed to the use of the Tally data.',
    emailLabel: "The person's email",
    emailHelper: 'They sign in to the app with this email.',
    invalidEmail: 'Enter a valid email, like name@business.com.',
    add: 'Create the access code',
    codeTitle: 'Confirm with your email',
    codeSent: (email: string) => `This step needs a code from the last 10 minutes. We sent a 6-digit code to ${email}.`,
    codeSubmit: 'Continue',
    accessCodeTitle: 'Read this code to the person',
    accessCodeOnce: 'It is shown only now. If it is lost, cancel the invitation and add the person again.',
    accessCodeNext: (email: string) => `They sign in to the app with ${email} and enter the code within 14 days.`,
    accessCodeDone: 'I have read it out',
    done: { cancelled: 'The invitation is cancelled.', removed: 'The person is removed.' },
    problems: {
      AIB80: 'There are already 10 delegates and open invitations. Remove or cancel one first.',
      AIB81: 'You can no longer do this.',
      AIB83: 'This step needs a new code from your email. Try again.',
      AIB85: 'This is not possible any more. The lists show the latest state.',
      AIB86: 'This email cannot be used. Ask the person for another one, or contact us.',
      AIB87: 'Enter a valid email, like name@business.com.',
      AIB88: 'That is enough tries for one day. Try again tomorrow.',
    } as Record<string, string>,
    unconfirmed: "We couldn't confirm that. Look at the lists first. If an invitation is there but you never saw its code, cancel it and try again.",
  },

  authenticator: {
    title: 'Set up your authenticator',
    intro: 'An authenticator app on your phone shows a new 6-digit code every 30 seconds. We ask for it before anyone is given access to a company.',
    apps: 'Any authenticator app works, for example Google Authenticator or Microsoft Authenticator.',
    start: 'Start',
    scan: 'Scan this picture with your authenticator app.',
    qr: 'Picture to scan with your authenticator app',
    keyIntro: 'Or type this key into the app. Do not share it with anyone.',
    open: 'Open my authenticator app',
    openFailed: 'No authenticator app opened. Type the key below into it.',
    thenCode: 'Then enter the code the app shows.',
    done: 'Your authenticator is set up.',
    lost: 'If you lose the phone it is on, tell us before you need it again.',
    startFailed: "We couldn't start this. Try again.",
  },

  invitation: {
    title: 'Enter your access code',
    body: (email: string) => `An invitation is waiting for ${email}. Enter the 8-digit code you were given on the phone.`,
    codeLabel: '8-digit access code',
    submit: 'Open my business',
    wrong: 'That code did not work. Check it with the person who gave it to you. After five wrong codes the invitation ends.',
    waitingTitle: 'Your invitation is almost ready',
    waitingBody: 'This usually takes a few minutes. The page looks again by itself. Keep your access code at hand.',
    checkAgain: 'Check again',
    endedTitle: 'This invitation has ended',
    endedBody: 'Ask the person who invited you for a new one.',
    loadFailed: "We couldn't check for an invitation. Try again.",
    failed: "We couldn't check the code right now. Try again in a minute.",
  },

  company: {
    title: 'Is this your company?',
    label: 'Your Tally company',
    business: (name: string) => `In this app: ${name}`,
    body: 'Check the name before you decide anything. We copy nothing until you agree on the next page.',
    yes: 'This is my company',
    no: 'Not my company',
    rejectedTitle: 'Thank you for telling us',
    rejectedBody: 'We copy nothing from Tally unless you agree. We will contact you.',
    changed: 'It is my company after all',
    saveFailed: "We couldn't save that. Try again.",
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
