/**
 * 06b PR-C step 2 — the action cards on Today and their texts (AC-1, 3 to 6, 8, 11, 14, 15; AC-17 unit part). Copy is
 * written out here from spec-06b "Today", never imported. The cards are built from rows of `metrics.actions` (06a,
 * merged) through `toActions`, so this file depends only on the rows, the props below and what is on screen.
 *
 * Contract (plan-06b "Interfaces"; the props are the tester's choice C1):
 *   ActionsSection({ actions, largest, today, canAct, onTap, saving, failed })
 *     actions: Actions (toActions(rows, today)); largest: card id → up to 2 { name, amount } from `action_why`;
 *     today: IST day YYYY-MM-DD; canAct: the owner (Done, Dismiss, Undo); onTap(id, 'done'|'dismiss'|'undo', reason?);
 *     saving: id of the card being saved, or null; failed: { id, why: 'failed'|'too_late' } | null.
 *   "Why?" opens /action/<type> (expo-router `router.push`, a string, `_` → `-`); the page itself is PR-D.
 * Choices (tester, 2026-12-25), where the spec leaves the builder to decide:
 *  C1 the props above; `largest` and `failed` are also what `useActions` returns beside the plan's fields.
 *  C2 order inside the section: heading "To do this week" (a header), the week row, the open cards, the answered and
 *     closed lines, then the waiting line. The heading and row show whenever a card is open, answered or closed.
 *  C3 the no-action line shows when no card is open or answered (closed lines may stand beside it); it has no heading.
 *  C4 {date} in every card sentence reads "Tue 5 Jan" (weekday, day, month; as the week row's spoken "Wed 30 Dec");
 *     "Figures to {date}" uses the dashboard's day, "Figures to 24 Dec 2026".
 *  C5 due day: "Due Thu 24 Dec"; overdue: "Overdue, was due Tue 22 Dec"; since: "On your list since Mon 14 Dec".
 *  C6 amounts use formatRupees' short form (so ₹1.20Cr, not the spec's ₹1.2Cr); a monthly estimate reads as one
 *     line, "about ₹70,000 less profit a month" (the spec's "about … less profit a month"), with "Estimate" beside it;
 *     bills and stock show the amount, the line under it, and "Added up from your Tally books".
 *  C7 the largest names: "Largest: A ₹18.2L, B ₹17.1L"; one name: "Largest: A ₹18.2L"; none: no line.
 *  C8 a margin or sales comparison with no earlier figure gives no comparison line.
 *  C9 a hidden card offers neither "Why?" nor "Done" (AC-4) but keeps "Dismiss" for the owner; an "updating" card
 *     reads the health section's "Updating. This takes about a minute".
 *  C10 Dismiss opens three buttons, "Already handled", "Not relevant", "Figure looks wrong", and "Cancel"; none is
 *     selected; one tap on a reason saves it.
 *  C11 an answered or closed card is one line: its title and its result text (separate texts).
 *  C12 a dismissal with an unknown reason reads "Dismissed."; held cards: "1 more is waiting for a place" /
 *     "2 more are waiting for a place".
 *  C13 the week row: one item per day Mon to Sat, read as "Mon 21 Dec", "Thu 24 Dec, today, 1 due", "Sat 26 Dec, 1 due"
 *     (today marked in words, not only by colour); only open cards count as due.
 *  C14 each open card has one element whose spoken label starts with its title and holds every line shown on the card
 *     (amounts exact, "₹47,09,245"; due or overdue day; comparison; "Estimate"); buttons are named "Why?", "Done",
 *     "Dismiss", "Undo" (a longer label may follow the word).
 * Settled after review (plan-06b "reviewer · PR-C", changes 2, 3, 6, 7; tester, 2026-12-25):
 *  C15 an estimate card (margin, sales) lists its largest names without amounts: "Largest: A, B" (AC-5); bills and
 *     stock keep C7. Names with an amount of 0 or less are dropped by `useActions` (TodayActions.test.tsx), not here.
 *  C16 "On your list since {date}" only on an overdue card (AC-6), on screen and in the spoken label.
 *  C17 after Cancel, or after a dismiss that failed (`failed.id` = that card, `why: 'failed'`), focus returns to that
 *     card's Dismiss button: `AccessibilityInfo.sendAccessibilityEvent(<the button's host element>, 'focus')` on
 *     native (Platform.OS in Jest is ios); the element is told by its spoken label, "Dismiss: {title}".
 *  C18 an answer without a return day reads "Marked done. We will check Tally.", "Noted. We will check Tally.",
 *     "Hidden for a while. It can return if the problem remains."
 * 06c PR-E step 2 (plan-06c decision 5, tester 2026-12-25):
 *  W1 the waiting line keeps its words and becomes a button (accessible name starting with those words) that pushes
 *     '/tasks' (All tasks lists the held cards). No other button appears when nothing is held.
 */
import { toActions, type Actions } from '@aiba/shared';
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';
import { AccessibilityInfo, Modal, Text, TextInput } from 'react-native';

import { ActionsSection } from './ActionsSection';

jest.mock('expo-router', () => ({ router: { replace: jest.fn(), push: jest.fn() } }));
const push = router.push as unknown as jest.Mock;

const TODAY = '2026-12-24'; // Thursday
const AS_OF = '2026-12-24';
type Row = Record<string, unknown>;
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });

const row = (rule: string, over: Row = {}): Row => ({
  id: `a-${rule}`, rule, vital: null, state: 'open', figure_status: 'ok', hidden_reason: null, rating: 'act_now',
  amount: 0, amount_soon: null, kind: 'to_pay', confidence: 'high', due_on: TODAY, overdue: false, first_on: TODAY, cycle: 1,
  acted_at: null, acted_amount: null, dismiss_reason: null, returns_on: null, closed_on: null, close_reason: null, rank: 1,
  figures: {}, method_version: 1, as_of_date: AS_OF, source_as_of: '2026-12-24T12:00:00+00:00', ...over,
});
const SUPPLIER = row('supplier_bills', {
  vital: 'cash', amount: 4709245, amount_soon: 790396, kind: 'to_pay', rank: 1,
  figures: { payables_overdue: f(4709245), payables_due_7d: f(790396), payables_unmatched: f(630000), cash_bank_balance: f(4773349.71), net_sales_90d: f(14000000), rating_method: 1 },
});
const COLLECT = row('overdue_collections', {
  vital: 'collections', amount: 4370000, kind: 'to_collect', rating: 'watch', due_on: '2026-12-26', rank: 2,
  figures: { overdue_receivables: f(4370000), receivables_ageing: f(11806536), debtor_days: f(65, 60, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
const MARGIN = row('margin_fall', {
  vital: 'margin', amount: 70000, kind: 'profit_month', confidence: 'medium', rating: 'watch', due_on: '2026-12-22', overdue: true,
  first_on: '2026-12-14', rank: 3,
  figures: { gross_margin_pct_90d: f(9.2, 11, 'last_year'), net_sales_90d: f(14000000, 15000000, 'last_year'), rating_method: 1 },
});
const SALES = row('sales_fall', {
  amount: 26000, kind: 'profit_month', confidence: 'medium', rating: 'watch', rank: 4,
  figures: { net_sales_90d: f(12000000, 14000000, 'last_year'), gross_margin_pct_90d: f(9.2, 11, 'last_year'), rating_method: 1 },
});
const STOCK = row('unsold_stock', {
  vital: 'stock', amount: 330000, kind: 'in_stock', rating: 'watch', rank: 5,
  figures: { stock_unsold_90d: f(330000), stock_value: f(2750000), stock_days: f(72, 80, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 },
});
const hidden = (base: Row, reason: string | null, status = 'hidden'): Row => ({
  ...base, figure_status: status, hidden_reason: status === 'hidden' ? reason : null, rating: null, amount: null, amount_soon: null,
  figures: null, as_of_date: null, source_as_of: null,
});
const done = (base: Row, over: Row = {}): Row => ({
  ...base, state: 'done', acted_at: '2026-12-22T05:00:00+00:00', acted_amount: base.amount, returns_on: '2027-01-05', ...over,
});
const dismissed = (base: Row, reason: string, returnsOn: string | null): Row =>
  done(base, { state: 'dismissed', dismiss_reason: reason, returns_on: returnsOn });
const closed = (base: Row, how: string): Row => ({
  ...hidden(base, null, 'none'), state: 'closed', closed_on: '2026-12-23', close_reason: how, rank: 9,
  acted_at: how === 'confirmed' ? '2026-12-21T05:00:00+00:00' : null,
});
const held = (base: Row): Row => ({ ...base, state: 'held', due_on: null, rank: 8 });

const TITLE = {
  supplier_bills: 'Decide which supplier bills to pay first',
  overdue_collections: 'Collect overdue customer bills',
  unsold_stock: "Decide what to do with stock that isn't selling",
  margin_fall: 'Find out why your margin fell',
  sales_fall: 'Find out who is buying less',
};
const NO_ACTION = 'No action this week from the figures we could check.';

const LARGEST = {
  'a-supplier_bills': [{ name: 'Sharma Traders (test)', amount: 1820000 }, { name: 'Gupta Distributors (test)', amount: 1710000 }],
  'a-overdue_collections': [{ name: 'Mehta Retail (test)', amount: 2050000 }],
};

const actionsOf = (rows: Row[]): Actions => {
  const a = toActions(rows as unknown as Parameters<typeof toActions>[0], TODAY);
  if (!a) throw new Error('fixture rows are malformed');
  return a;
};

type Props = Partial<{
  largest: Record<string, { name: string; amount: number }[]>;
  canAct: boolean;
  onTap: jest.Mock;
  saving: string | null;
  failed: { id: string; why: 'failed' | 'too_late' } | null;
}>;
async function show(rows: Row[], p: Props = {}) {
  const onTap = p.onTap ?? jest.fn();
  await render(
    <ActionsSection
      actions={actionsOf(rows)}
      largest={p.largest ?? LARGEST}
      today={TODAY}
      canAct={p.canAct ?? true}
      onTap={onTap}
      saving={p.saving ?? null}
      failed={p.failed ?? null}
    />,
  );
  return onTap;
}
const text = (s: string) => screen.getByText(s);
const none = (s: string | RegExp) => expect(screen.queryAllByText(s)).toHaveLength(0);
const buttons = (name: RegExp) => screen.queryAllByRole('button', { name });
const press = async (el: Parameters<typeof fireEvent.press>[0]) => {
  await fireEvent.press(el);
};
/** All visible text in tree order, for "comes before" checks. */
const order = () => JSON.stringify(screen.toJSON());

const a11yEvent = AccessibilityInfo.sendAccessibilityEvent as unknown as jest.Mock;
/** Spoken labels of the elements focus was sent to, in order. */
const focused = () =>
  a11yEvent.mock.calls
    .filter((c) => c[1] === 'focus')
    .map((c) => (c[0] as { props?: { accessibilityLabel?: string } } | null)?.props?.accessibilityLabel ?? null);

/** Cold-start warm-up, as in TodayScreen.test.tsx: RN's lazy modules load outside any test, on this hook's own budget. */
beforeAll(async () => {
  await render(
    <Modal visible={false}>
      <Text>warm-up</Text>
      <TextInput />
    </Modal>,
  );
  await act(async () => {
    screen.unmount();
  });
}, 60_000);

beforeEach(() => {
  push.mockReset();
  a11yEvent.mockClear();
});

// ---------------------------------------------------------------- AC-1: each card

describe('AC-1: each card has its title, amount, kind of money, one comparison, the largest names, due day and date', () => {
  it('supplier bills', async () => {
    await show([SUPPLIER]);
    expect(text(TITLE.supplier_bills)).toBeOnTheScreen();
    expect(text('₹47.1L')).toBeOnTheScreen();
    expect(text('overdue to suppliers')).toBeOnTheScreen();
    expect(text('₹7.9L more is due in 7 days')).toBeOnTheScreen();
    expect(text('Your books show ₹47.7L in cash and bank.')).toBeOnTheScreen();
    expect(text('Added up from your Tally books')).toBeOnTheScreen();
    expect(text('Largest: Sharma Traders (test) ₹18.2L, Gupta Distributors (test) ₹17.1L')).toBeOnTheScreen();
    expect(text('Due Thu 24 Dec')).toBeOnTheScreen();
    expect(text('Figures to 24 Dec 2026')).toBeOnTheScreen();
    none('Estimate');
  });

  it('collections, with one name', async () => {
    await show([COLLECT]);
    expect(text(TITLE.overdue_collections)).toBeOnTheScreen();
    expect(text('₹43.7L')).toBeOnTheScreen();
    expect(text('owed to you past the due date')).toBeOnTheScreen();
    expect(text('That is 37% of open customer bills.')).toBeOnTheScreen(); // 43,70,000 / 1,18,06,536 = 37.0%
    expect(text('Largest: Mehta Retail (test) ₹20.5L')).toBeOnTheScreen();
    expect(text('Due Sat 26 Dec')).toBeOnTheScreen();
    expect(text('Added up from your Tally books')).toBeOnTheScreen();
  });

  it('unsold stock, without names', async () => {
    await show([STOCK]);
    expect(text(TITLE.unsold_stock)).toBeOnTheScreen();
    expect(text('₹3.3L')).toBeOnTheScreen();
    expect(text('of stock, at cost, had no sale in 90 days')).toBeOnTheScreen();
    expect(text('That is 12% of your stock value.')).toBeOnTheScreen(); // 3,30,000 / 27,50,000
    expect(text('Added up from your Tally books')).toBeOnTheScreen();
    none(/^Largest:/);
  });

  it('margin fall', async () => {
    await show([MARGIN]);
    expect(text(TITLE.margin_fall)).toBeOnTheScreen();
    expect(text('about ₹70,000 less profit a month')).toBeOnTheScreen();
    expect(text('Estimate')).toBeOnTheScreen();
    expect(text('9.2% now, 11.0% the same time last year.')).toBeOnTheScreen();
  });

  it('sales fall', async () => {
    await show([SALES]);
    expect(text(TITLE.sales_fall)).toBeOnTheScreen();
    expect(text('about ₹26,000 less profit a month')).toBeOnTheScreen();
    expect(text('Estimate')).toBeOnTheScreen();
    expect(text('Sales over 90 days: ₹1.20Cr, against ₹1.40Cr the same time last year.')).toBeOnTheScreen();
  });

  it('a comparison on the last 3 months reads "on average over your last 3 months"', async () => {
    await show([{ ...MARGIN, figures: { gross_margin_pct_90d: f(9.2, 11, 'prev_3m'), net_sales_90d: f(14000000), rating_method: 1 } }]);
    expect(text('9.2% now, 11.0% on average over your last 3 months.')).toBeOnTheScreen();
  });

  it('a margin with no earlier figure has no comparison line (C8)', async () => {
    await show([{ ...MARGIN, figures: { gross_margin_pct_90d: f(-1), net_sales_90d: f(14000000), rating_method: 1 } }]);
    expect(text(TITLE.margin_fall)).toBeOnTheScreen();
    none(/ now, /);
  });

  it('the cards keep 06a order', async () => {
    await show([SUPPLIER, COLLECT, MARGIN, SALES, STOCK]);
    const json = order();
    const at = Object.values({ a: TITLE.supplier_bills, b: TITLE.overdue_collections, c: TITLE.margin_fall, d: TITLE.sales_fall, e: TITLE.unsold_stock })
      .map((t) => json.indexOf(JSON.stringify(t)));
    expect(at.every((i) => i >= 0)).toBe(true);
    expect([...at].sort((x, y) => x - y)).toEqual(at);
  });

  it('heading and week row: today and the due days are in words (C13)', async () => {
    await show([SUPPLIER, COLLECT]);
    expect(screen.getByRole('header', { name: 'To do this week' })).toBeOnTheScreen();
    for (const label of ['Mon 21 Dec', 'Tue 22 Dec', 'Wed 23 Dec', 'Thu 24 Dec, today, 1 due', 'Fri 25 Dec', 'Sat 26 Dec, 1 due']) {
      expect(screen.getByLabelText(label)).toBeOnTheScreen();
    }
    expect(screen.queryByLabelText(/^Sun /)).toBeNull();
  });

  it('a card is read out whole, with the exact amount (C14)', async () => {
    await show([SUPPLIER]);
    const card = screen.getByLabelText(new RegExp(`^${TITLE.supplier_bills}`));
    const label = card.props.accessibilityLabel as string;
    expect(label).toContain('₹47,09,245');
    expect(label).toContain('Due Thu 24 Dec');
    expect(label).toContain('Your books show ₹47.7L in cash and bank.');
  });

  it('held cards are counted under the cards (C12)', async () => {
    await show([SUPPLIER, held(COLLECT)]);
    expect(text('1 more is waiting for a place')).toBeOnTheScreen();
    expect(screen.queryByText(TITLE.overdue_collections)).toBeNull();
  });

  it('two held cards', async () => {
    await show([SUPPLIER, held(COLLECT), held(STOCK)]);
    expect(text('2 more are waiting for a place')).toBeOnTheScreen();
  });

  it('06c: the waiting line opens All tasks (/tasks); its words are unchanged (W1)', async () => {
    await show([SUPPLIER, held(COLLECT)]);
    const line = screen.getByRole('button', { name: /^1 more is waiting for a place/ });
    await press(line);
    expect(push.mock.calls).toEqual([['/tasks']]);
  });

  it('06c: the waiting line opens All tasks also when no card is open (W1)', async () => {
    await show([held(COLLECT), held(STOCK)]);
    await press(screen.getByRole('button', { name: /^2 more are waiting for a place/ }));
    expect(push.mock.calls).toEqual([['/tasks']]);
  });
});

// ---------------------------------------------------------------- AC-3: no cards

describe('AC-3: no action open or answered this week', () => {
  it('one line, never "all is well"', async () => {
    await show([]);
    expect(text(NO_ACTION)).toBeOnTheScreen();
    none(/all is well|all good|nothing to worry/i);
    expect(screen.queryByRole('button')).toBeNull();
  });

  it('a card closed this week stays beside the line (C3)', async () => {
    await show([closed(COLLECT, 'cleared')]);
    expect(text(NO_ACTION)).toBeOnTheScreen();
    expect(text('No longer needed')).toBeOnTheScreen();
  });

  it('an answered card means no such line', async () => {
    await show([done(SUPPLIER)]);
    none(NO_ACTION);
  });
});

// ---------------------------------------------------------------- AC-4: hidden

describe('AC-4: a hidden figure: title and due day, no amount, comparison or name, and why', () => {
  it.each([
    ['too_old', 'Waiting for Tally to sync again'],
    ['check_failed', 'Being checked against Tally'],
    ['G3_negative_stock', 'Some stock items have no usable cost in Tally'],
    ['G1_too_few_due_dates', 'Too many customer bills have no due date or are not matched in Tally'],
    ['supplier_due_dates', 'Too many supplier bills have no due date in Tally'],
    ['pending', 'Updating. This takes about a minute'],
  ])('%s → "%s"', async (reason, why) => {
    await show([hidden(COLLECT, reason)]);
    expect(text(TITLE.overdue_collections)).toBeOnTheScreen();
    expect(text('Due Sat 26 Dec')).toBeOnTheScreen();
    expect(text(why)).toBeOnTheScreen();
    none(/₹/);
    none(/^That is /);
    none(/^Largest:/);
    none(/^Figures to /);
    expect(buttons(/^Why\?/)).toHaveLength(0);
    expect(buttons(/^Done/)).toHaveLength(0);
    expect(buttons(/^Dismiss/)).toHaveLength(1); // C9
  });

  it('an open card whose rule went quiet reads "Updating" (C9)', async () => {
    await show([hidden(COLLECT, null, 'updating')]);
    expect(text('Updating. This takes about a minute')).toBeOnTheScreen();
    none(/₹/);
    expect(buttons(/^Done/)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- AC-5: estimates

describe('AC-5: estimates, money to pay, and no sums', () => {
  it('money to pay is never called a gain, and the two supplier amounts are never added', async () => {
    await show([SUPPLIER, COLLECT, MARGIN]);
    none(/gain|free up|recover|save/i);
    none(/₹55\.0L/); // 47,09,245 + 7,90,396
    none(/₹90\.8L|₹91\.5L/); // supplier + customer amounts
    expect(screen.getAllByText('Added up from your Tally books')).toHaveLength(2);
    expect(screen.getAllByText('Estimate')).toHaveLength(1);
  });
});

// ---------------------------------------------------------------- AC-6: overdue

describe('AC-6: overdue in words, and since an earlier week', () => {
  it('overdue card', async () => {
    await show([MARGIN]);
    expect(text('Overdue, was due Tue 22 Dec')).toBeOnTheScreen();
    expect(text('On your list since Mon 14 Dec')).toBeOnTheScreen();
    none('Due Tue 22 Dec');
  });

  it('a card found this week has no "since"', async () => {
    await show([SUPPLIER]);
    none(/^On your list since/);
    none(/^Overdue/);
  });
});

// ---------------------------------------------------------------- AC-7, 8, 9: the taps

describe('AC-7 to 9: Done, Dismiss and Undo hand the tap to Today', () => {
  it('Done is one tap', async () => {
    const onTap = await show([SUPPLIER]);
    await press(buttons(/^Done/)[0]);
    expect(onTap).toHaveBeenCalledTimes(1);
    expect(onTap.mock.calls[0].slice(0, 2)).toEqual(['a-supplier_bills', 'done']);
    expect(onTap.mock.calls[0][2] ?? null).toBeNull();
  });

  it('Dismiss: three reasons, none chosen, and Cancel; Cancel saves nothing (C10)', async () => {
    const onTap = await show([SUPPLIER]);
    await press(buttons(/^Dismiss/)[0]);
    const reasons = ['Already handled', 'Not relevant', 'Figure looks wrong'].map((name) => screen.getByRole('button', { name }));
    for (const r of reasons) {
      expect(r.props.accessibilityState?.selected ?? false).toBe(false);
      expect(r.props.accessibilityState?.checked ?? false).toBe(false);
    }
    await press(screen.getByRole('button', { name: 'Cancel' }));
    expect(screen.queryByRole('button', { name: 'Not relevant' })).toBeNull();
    expect(onTap).not.toHaveBeenCalled();
    expect(text(TITLE.supplier_bills)).toBeOnTheScreen();
  });

  it.each([
    ['Already handled', 'already_handled'],
    ['Not relevant', 'not_relevant'],
    ['Figure looks wrong', 'figure_looks_wrong'],
  ])('Dismiss → %s saves %s', async (name, reason) => {
    const onTap = await show([SUPPLIER, COLLECT]);
    await press(buttons(/^Dismiss/)[1]);
    await press(screen.getByRole('button', { name }));
    expect(onTap.mock.calls).toEqual([['a-overdue_collections', 'dismiss', reason]]);
  });

  it('Undo on an answered card', async () => {
    const onTap = await show([done(SUPPLIER)]);
    await press(buttons(/^Undo/)[0]);
    expect(onTap.mock.calls[0].slice(0, 2)).toEqual(['a-supplier_bills', 'undo']);
  });

  it('"Why?" opens the card type\'s page, nothing else', async () => {
    const onTap = await show([SUPPLIER, COLLECT]);
    await press(buttons(/^Why\?/)[1]);
    expect(push).toHaveBeenCalledWith('/action/overdue-collections');
    expect(onTap).not.toHaveBeenCalled();
  });

  it('a failed save says so under its card and keeps the choice (AC-10)', async () => {
    await show([SUPPLIER, COLLECT], { failed: { id: 'a-overdue_collections', why: 'failed' } });
    expect(screen.getAllByText("We couldn't save that. Try again.")).toHaveLength(1);
    expect(buttons(/^Done/)).toHaveLength(2);
  });

  it('too late to undo (AC-9)', async () => {
    await show([done(SUPPLIER)], { failed: { id: 'a-supplier_bills', why: 'too_late' } });
    expect(text('It is too late to undo. The card returns by itself if the problem remains.')).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- answered this week (AC-7 to 9 texts)

describe('answered this week: one line each, with its own text', () => {
  it.each<[string, Row, string]>([
    ['done', done(SUPPLIER), 'Marked done. We will check Tally until Tue 5 Jan.'],
    ['already handled', dismissed(SUPPLIER, 'already_handled', '2027-01-05'), 'Noted. We will check Tally until Tue 5 Jan.'],
    ['not relevant', dismissed(SUPPLIER, 'not_relevant', '2027-01-21'), 'Hidden until Thu 21 Jan.'],
    ['figure looks wrong', dismissed(SUPPLIER, 'figure_looks_wrong', null), 'Thank you. We will check this figure. The card stays away until then.'],
    ['unknown reason (C12)', dismissed(SUPPLIER, 'too_busy', null), 'Dismissed.'],
  ])('%s', async (_name, r, line) => {
    await show([r]);
    expect(text(TITLE.supplier_bills)).toBeOnTheScreen();
    expect(text(line)).toBeOnTheScreen();
    none('₹47.1L');
    expect(buttons(/^Undo/)).toHaveLength(1);
    expect(buttons(/^Done|^Dismiss|^Why\?/)).toHaveLength(0);
  });

  it('answered cards come after the open ones (C2)', async () => {
    await show([COLLECT, done(SUPPLIER)]);
    const json = order();
    expect(json.indexOf(TITLE.overdue_collections)).toBeLessThan(json.indexOf(TITLE.supplier_bills));
  });
});

// ---------------------------------------------------------------- AC-11: role

describe('AC-11: the accountant sees the cards and "Why?" but cannot act', () => {
  it('no Done, Dismiss or Undo', async () => {
    await show([SUPPLIER, hidden(COLLECT, 'too_old'), done(STOCK)], { canAct: false });
    expect(text(TITLE.supplier_bills)).toBeOnTheScreen();
    expect(text('₹47.1L')).toBeOnTheScreen();
    expect(buttons(/^Why\?/)).toHaveLength(1);
    expect(buttons(/^Done|^Dismiss|^Undo/)).toHaveLength(0);
    expect(text('Marked done. We will check Tally until Tue 5 Jan.')).toBeOnTheScreen();
  });
});

// ---------------------------------------------------------------- AC-14: cleared

describe('AC-14: closed in the last 7 days', () => {
  it.each([
    ['confirmed', 'Confirmed by Tally'],
    ['cleared', 'No longer needed'],
    ['some_new_reason', 'No longer needed'],
  ])('%s → "%s", no amount claimed', async (how, line) => {
    await show([SUPPLIER, closed(COLLECT, how)]);
    expect(text(TITLE.overdue_collections)).toBeOnTheScreen();
    expect(text(line)).toBeOnTheScreen();
    none('₹43.7L');
    none(/recovered|collected/i);
    expect(buttons(/^Undo/)).toHaveLength(0);
  });
});

// ---------------------------------------------------------------- AC-15: never a code

describe('AC-15: an unknown code gives a safe text, never a blank or the code', () => {
  it('unknown hidden reason → "Not enough data yet"', async () => {
    await show([hidden(COLLECT, 'some_new_reason')]);
    expect(text('Not enough data yet')).toBeOnTheScreen();
    none(/some_new_reason/);
  });

  it('no code of any kind is on screen', async () => {
    await show([SUPPLIER, hidden(COLLECT, 'G4_cost_coverage_low'), done(STOCK), dismissed(MARGIN, 'too_busy', null), closed(SALES, 'gone')]);
    none(/[a-z]+_[a-z_]+/);
  });
});

// ---------------------------------------------------------------- review changes (plan-06b "reviewer · PR-C")

describe('AC-5 (change 2): an estimate card names its largest without amounts (C15)', () => {
  const ITEMS = {
    'a-margin_fall': [{ name: 'LED TV 43in (test)', amount: 40000 }, { name: 'Soundbar 2.1 (test)', amount: 30000 }],
    'a-sales_fall': [{ name: 'Mehta Retail (test)', amount: 18000 }],
  };

  it('margin fall: "Largest: A, B", no rupee in the line or in its spoken part', async () => {
    await show([MARGIN], { largest: ITEMS });
    expect(text('Largest: LED TV 43in (test), Soundbar 2.1 (test)')).toBeOnTheScreen();
    none(/₹40,000|₹30,000/);
    const label = screen.getByLabelText(new RegExp(`^${TITLE.margin_fall}`)).props.accessibilityLabel as string;
    expect(label).toContain('Largest: LED TV 43in (test), Soundbar 2.1 (test)');
    expect(label).not.toMatch(/40,000|30,000/);
  });

  it('sales fall with one name', async () => {
    await show([SALES], { largest: ITEMS });
    expect(text('Largest: Mehta Retail (test)')).toBeOnTheScreen();
    none(/₹18,000/);
  });

  it('a bills card keeps the amounts beside the names (C7)', async () => {
    await show([SUPPLIER, MARGIN], { largest: { ...LARGEST, ...ITEMS } });
    expect(text('Largest: Sharma Traders (test) ₹18.2L, Gupta Distributors (test) ₹17.1L')).toBeOnTheScreen();
    expect(text('Largest: LED TV 43in (test), Soundbar 2.1 (test)')).toBeOnTheScreen();
  });
});

describe('AC-6 (change 3): "On your list since" only on an overdue card (C16)', () => {
  it('a card from an earlier week that is not overdue has no "since", on screen or spoken', async () => {
    await show([{ ...SUPPLIER, first_on: '2026-12-14', due_on: '2026-12-26', overdue: false }]);
    expect(text('Due Sat 26 Dec')).toBeOnTheScreen();
    none(/^On your list since/);
    const label = screen.getByLabelText(new RegExp(`^${TITLE.supplier_bills}`)).props.accessibilityLabel as string;
    expect(label).not.toContain('On your list since');
  });

  it('the overdue card from an earlier week keeps it', async () => {
    await show([MARGIN]);
    expect(text('On your list since Mon 14 Dec')).toBeOnTheScreen();
  });
});

describe('AC-17 (change 6): focus returns to the card\'s Dismiss button (C17)', () => {
  const DISMISS_COLLECT = `Dismiss: ${TITLE.overdue_collections}`;
  const section = (p: { saving?: string | null; failed?: { id: string; why: 'failed' | 'too_late' } | null }, onTap: jest.Mock) => (
    <ActionsSection
      actions={actionsOf([SUPPLIER, COLLECT])}
      largest={LARGEST}
      today={TODAY}
      canAct
      onTap={onTap}
      saving={p.saving ?? null}
      failed={p.failed ?? null}
    />
  );

  it('after Cancel', async () => {
    const onTap = await show([SUPPLIER, COLLECT]);
    await press(buttons(/^Dismiss/)[1]);
    await press(screen.getByRole('button', { name: 'Cancel' }));
    expect(onTap).not.toHaveBeenCalled();
    expect(focused().at(-1)).toBe(DISMISS_COLLECT);
  });

  it('after a dismiss that failed', async () => {
    const onTap = jest.fn();
    const r = await render(section({}, onTap));
    await press(buttons(/^Dismiss/)[1]);
    await press(screen.getByRole('button', { name: 'Not relevant' }));
    expect(onTap.mock.calls).toEqual([['a-overdue_collections', 'dismiss', 'not_relevant']]);
    await act(async () => {
      await r.rerender(section({ saving: 'a-overdue_collections' }, onTap));
    });
    await act(async () => {
      await r.rerender(section({ failed: { id: 'a-overdue_collections', why: 'failed' } }, onTap));
    });
    expect(text("We couldn't save that. Try again.")).toBeOnTheScreen();
    expect(focused().at(-1)).toBe(DISMISS_COLLECT);
  });
});

describe('AC-8 (change 7): an answer without a return day (C18)', () => {
  it.each<[string, Row, string]>([
    ['done', done(SUPPLIER, { returns_on: null }), 'Marked done. We will check Tally.'],
    ['already handled', dismissed(SUPPLIER, 'already_handled', null), 'Noted. We will check Tally.'],
    ['not relevant', dismissed(SUPPLIER, 'not_relevant', null), 'Hidden for a while. It can return if the problem remains.'],
  ])('%s', async (_name, r, line) => {
    await show([r]);
    expect(text(line)).toBeOnTheScreen();
  });
});
