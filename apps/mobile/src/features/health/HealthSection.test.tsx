/**
 * 05b step 2 — the health section on Today and its texts (AC-1, 3 to 8, 17 unit part). Copy is written out here from
 * spec-05b "Today section", never imported. The Health objects are built by hand (the shape of plan-05b "Interfaces
 * (PR-A)"); toHealth has its own tests (packages/shared/src/health.test.ts).
 *
 * Contract (plan-05b, literal): `HealthSection({ health })`; `whyText(why)` in `healthText.ts` gives the spec's sentence;
 * amounts through formatRupees (short form), percentages whole, margin one decimal, days whole. From PR-C each tile is
 * a button with the same full label that opens /health/<vital> (also when not rated; plan-05b "Interfaces (PR-C)"),
 * beside "How this is worked out".
 * Choices where the spec is silent (tester, 2026-12-25):
 * - each tile is read out as one item whose label starts with the vital's name and holds its rating, figure and reason;
 * - a rating chip carries a glyph hidden from screen readers, a different one per rating (shape, not colour alone);
 * - "from your books" (AC-8) is on the Cash tile whatever its reason;
 * - a fall in the score reads "Down 8 since 30 Nov." (the spec gives only "Up 5 since 30 Nov.");
 * - "No score yet" sits beside a line naming the count rated and the 3 needed (wording not fixed by the spec);
 * - the points table toggles with the button's expanded state.
 */
import type { Health } from '@aiba/shared';
import { fireEvent, render, screen, within } from '@testing-library/react-native';
import { router } from 'expo-router';
import { Platform } from 'react-native';

import { HealthSection } from './HealthSection';
import { whyText } from './healthText';

jest.mock('expo-router', () => ({ router: { push: jest.fn(), navigate: jest.fn(), replace: jest.fn() } }));
const nav = router as unknown as { push: jest.Mock; navigate: jest.Mock; replace: jest.Mock };
/** The addresses opened by push or navigate (either is fine; replace would lose the way back). */
const opened = () => [...nav.push.mock.calls, ...nav.navigate.mock.calls].map((c) => c[0]);

const as = (x: unknown) => x as Health;
type V = Health['vitals'][number];
const vital = (key: string, rating: string | null, figure: V['figure'], why: Record<string, unknown>): V =>
  ({ key, rating, points: rating ? ({ healthy: 25, watch: 15, act_now: 5 } as Record<string, number>)[rating] : null, figure, why }) as unknown as V;

const CASH_SHORT = vital('cash', 'act_now', { kind: 'rupees', value: 4773349.71 }, { code: 'short_of_bills', cash: 4773349.71, due: 5369641 });
const CASH_OK = vital('cash', 'healthy', { kind: 'rupees', value: 4773349.71 }, { code: 'cash_ok' });
const MARGIN_STEADY = vital('margin', 'healthy', { kind: 'percent', value: 9.2 }, { code: 'margin_steady', basis: 'last_year' });
const COLL_WATCH = vital('collections', 'watch', { kind: 'days', value: 65 }, { code: 'overdue_share', basis: 'prev_3m', percent: 30 });
const COLL_OK = vital('collections', 'healthy', { kind: 'days', value: 65 }, { code: 'collections_ok', basis: 'prev_3m', pace: 'same' });
const STOCK_OK = vital('stock', 'healthy', { kind: 'days', value: 72 }, { code: 'stock_ok', basis: 'prev_3m', pace: 'same' });
const notRated = (key: string, code: string) => vital(key, null, null, { code });

/** 5 + 25 + 15 + 25 = 70 → Fair, up from 65 on 30 Nov; rules provisional. */
const FAIR = as({
  vitals: [CASH_SHORT, MARGIN_STEADY, COLL_WATCH, STOCK_OK],
  score: { value: 70, band: 'fair', previous: { value: 65, date: '2026-11-30' } },
  rated: 4,
  needed: 3,
  provisional: true,
  heldBy: [],
  mismatch: false,
  asOf: '2026-12-24',
});
const withScore = (over: Partial<Health>) => as({ ...FAIR, ...over });

const CASH_ACT = 'Your books show ₹47.7L. Supplier bills overdue or due in 7 days come to ₹53.7L after unmatched payments.';
const MARGIN_LINE = 'Steady on the same time last year.';
const COLL_LINE = '30% of open customer bills are overdue.';
const STOCK_LINE = 'Stock is moving about as fast as your last 3 months.';
const PROVISIONAL = "Rules awaiting an accountant's review";
const HOW = 'How this is worked out';
const LEFT_OUT = 'Vitals that cannot be rated are left out.';

const tile = (name: string) => screen.getByLabelText(new RegExp(`^${name}\\b`));
const label = (name: string) => tile(name).props.accessibilityLabel as string;
/** Texts inside `el` that screen readers do not get (the chip glyphs). */
function hiddenGlyphs(el: ReturnType<typeof tile>): string[] {
  const all = within(el).queryAllByText(/\S/, { includeHiddenElements: true }).map((n) => String(n.props.children));
  const shown = within(el).queryAllByText(/\S/).map((n) => String(n.props.children));
  const left = [...shown];
  return all.filter((t) => {
    const i = left.indexOf(t);
    if (i < 0) return true;
    left.splice(i, 1);
    return false;
  });
}

describe('HealthSection: the score (AC-1, 5, 6, 8)', () => {
  it('shows the eyebrow, "70 of 100", the band and the change since last month', async () => {
    await render(<HealthSection health={FAIR} />);
    expect(screen.getByText('Business health')).toBeOnTheScreen();
    expect(screen.getByText('70 of 100')).toBeOnTheScreen();
    expect(screen.getByText('Fair')).toBeOnTheScreen();
    expect(screen.getByText('Up 5 since 30 Nov.')).toBeOnTheScreen();
    expect(screen.getByText(PROVISIONAL)).toBeOnTheScreen();
  });

  it('says how a fall reads', async () => {
    await render(<HealthSection health={withScore({ score: { value: 70, band: 'fair', previous: { value: 78, date: '2026-11-30' } } })} />);
    expect(screen.getByText('Down 8 since 30 Nov.')).toBeOnTheScreen();
  });

  it('shows no change line without a previous score (AC-6)', async () => {
    await render(<HealthSection health={withScore({ score: { value: 70, band: 'fair', previous: null } })} />);
    expect(screen.queryByText(/since/)).toBeNull();
  });

  it('held at Fair names the vital, and comes before the change line (AC-5)', async () => {
    const held = as({
      ...FAIR,
      vitals: [CASH_SHORT, MARGIN_STEADY, COLL_OK, STOCK_OK],
      score: { value: 80, band: 'fair', previous: { value: 75, date: '2026-11-30' } },
      heldBy: ['cash'],
    });
    await render(<HealthSection health={held} />);
    expect(screen.getByText('80 of 100')).toBeOnTheScreen();
    expect(screen.getByText('Held at Fair because Cash needs action now.')).toBeOnTheScreen();
    expect(screen.queryByText(/since 30 Nov/)).toBeNull();
  });

  it.each([
    ['healthy', 100, 'Healthy'],
    ['needs_attention', 40, 'Needs attention'],
  ])('band %s reads "%s"', async (band, value, word) => {
    await render(<HealthSection health={withScore({ score: { value, band, previous: null } as Health['score'] })} />);
    expect(screen.getByText(`${value} of 100`)).toBeOnTheScreen();
    expect(screen.getAllByText(word).length).toBeGreaterThanOrEqual(1);
  });

  it('no score yet: how many are rated and that 3 are needed (AC-4)', async () => {
    const two = as({
      ...FAIR,
      vitals: [CASH_OK, notRated('margin', 'no_comparison'), COLL_OK, notRated('stock', 'updating')],
      score: null,
      rated: 2,
    });
    await render(<HealthSection health={two} />);
    expect(screen.getByText('No score yet')).toBeOnTheScreen();
    expect(screen.getByText(/\b2\b[^.]*\brated\b/)).toBeOnTheScreen();
    expect(screen.getByText(/\b3\b[^.]*\bneeded\b/)).toBeOnTheScreen();
    expect(screen.queryByText(/of 100/)).toBeNull();
    expect(screen.getByText('Needs more months in your books to compare')).toBeOnTheScreen();
    expect(screen.getByText('Updating. This takes about a minute')).toBeOnTheScreen();
  });

  it('a mismatch shows the vitals without a score (AC-3)', async () => {
    await render(<HealthSection health={withScore({ score: null, mismatch: true })} />);
    expect(screen.queryByText(/of 100/)).toBeNull();
    expect(screen.queryByText(/since/)).toBeNull();
    expect(screen.getByText(CASH_ACT)).toBeOnTheScreen();
    expect(screen.getByText(STOCK_LINE)).toBeOnTheScreen();
  });

  it('no provisional line once the rules are certified', async () => {
    await render(<HealthSection health={withScore({ provisional: false })} />);
    expect(screen.queryByText(PROVISIONAL)).toBeNull();
  });
});

describe('HealthSection: the tiles (AC-1, 8, 17)', () => {
  it('four tiles in the fixed order, each with name, rating in words, figure and reason', async () => {
    await render(<HealthSection health={FAIR} />);
    for (const [name, figure, reason] of [
      ['Cash', '₹47.7L', CASH_ACT],
      ['Margin', '9.2%', MARGIN_LINE],
      ['Collections', '65 days', COLL_LINE],
      ['Stock', '72 days', STOCK_LINE],
    ]) {
      const t = tile(name);
      expect(within(t).getByText(name)).toBeOnTheScreen();
      expect(within(t).getByText(figure)).toBeOnTheScreen();
      expect(within(t).getByText(reason)).toBeOnTheScreen();
    }
    expect(within(tile('Cash')).getByText('Act now')).toBeOnTheScreen();
    expect(within(tile('Margin')).getByText('Healthy')).toBeOnTheScreen();
    expect(within(tile('Collections')).getByText('Watch')).toBeOnTheScreen();
    expect(within(tile('Stock')).getByText('Healthy')).toBeOnTheScreen();
    const order = screen.getAllByLabelText(/^(Cash|Margin|Collections|Stock)\b/).map((n) => String(n.props.accessibilityLabel).split(/\W/)[0]);
    expect(order).toEqual(['Cash', 'Margin', 'Collections', 'Stock']);
  });

  it('each tile is read as one item: name, rating, figure and reason', async () => {
    await render(<HealthSection health={FAIR} />);
    expect(label('Cash')).toContain('Act now');
    expect(label('Cash')).toMatch(/₹47\.7L|₹47,73,350/);
    expect(label('Cash')).toContain(CASH_ACT);
    expect(label('Margin')).toContain('Healthy');
    expect(label('Margin')).toContain('9.2%');
    expect(label('Margin')).toContain(MARGIN_LINE);
    expect(label('Collections')).toContain('Watch');
    expect(label('Collections')).toContain('65 days');
    expect(label('Collections')).toContain(COLL_LINE);
    expect(label('Stock')).toContain('72 days');
    expect(label('Stock')).toContain(STOCK_LINE);
  });

  it('a rating is never colour alone: a glyph beside the words, different for each rating', async () => {
    await render(<HealthSection health={FAIR} />);
    const act = hiddenGlyphs(tile('Cash'));
    const healthy = hiddenGlyphs(tile('Margin'));
    const watch = hiddenGlyphs(tile('Collections'));
    for (const g of [act, healthy, watch]) expect(g).toHaveLength(1);
    expect(new Set([act[0], healthy[0], watch[0]]).size).toBe(3);
    expect(hiddenGlyphs(tile('Stock'))).toEqual(healthy);
  });

  it('a vital that is not rated shows its reason only: no rating, figure or points', async () => {
    const h = as({ ...FAIR, vitals: [CASH_OK, MARGIN_STEADY, COLL_OK, notRated('stock', 'being_checked')], score: { value: 100, band: 'healthy', previous: null }, rated: 3 });
    await render(<HealthSection health={h} />);
    const t = tile('Stock');
    expect(within(t).getByText('Being checked against Tally')).toBeOnTheScreen();
    expect(label('Stock')).toContain('Being checked against Tally');
    for (const word of ['Healthy', 'Watch', 'Act now']) expect(within(t).queryByText(word)).toBeNull();
    expect(within(t).queryByText(/days|%|₹/)).toBeNull();
  });

  it('cash says it is from the books (AC-8)', async () => {
    const h = as({ ...FAIR, vitals: [CASH_OK, MARGIN_STEADY, COLL_OK, STOCK_OK] });
    await render(<HealthSection health={h} />);
    expect(label('Cash')).toMatch(/from your books/i);
    expect(within(tile('Cash')).getByText(/from your books/i)).toBeOnTheScreen();
  });

  it('a steady margin never says "Good" (AC-8)', async () => {
    await render(<HealthSection health={FAIR} />);
    expect(screen.queryByText(/\bgood\b/i)).toBeNull();
  });

  it('tiles are buttons (PR-C): four tiles with their full label, and "How this is worked out"', async () => {
    await render(<HealthSection health={FAIR} />);
    expect(screen.getAllByRole('button')).toHaveLength(5);
    expect(screen.getByRole('button', { name: HOW })).toBeOnTheScreen();
    // The one item read out for each tile is the button itself.
    for (const name of ['Cash', 'Margin', 'Collections', 'Stock']) {
      expect(screen.getByRole('button', { name: new RegExp(`^${name}\\b`) })).toBe(tile(name));
    }
    const cash = screen.getByRole('button', { name: /^Cash\b/ });
    expect(cash.props.accessibilityLabel).toContain('Act now');
    expect(cash.props.accessibilityLabel).toContain('₹47.7L');
    expect(cash.props.accessibilityLabel).toContain(CASH_ACT);
    expect(screen.getByRole('button', { name: /^Collections\b/ }).props.accessibilityLabel).toContain(COLL_LINE);
  });

  it.each([
    ['Cash', '/health/cash'],
    ['Margin', '/health/margin'],
    ['Collections', '/health/collections'],
    ['Stock', '/health/stock'],
  ])('pressing the %s tile opens %s', async (name, href) => {
    jest.clearAllMocks();
    await render(<HealthSection health={FAIR} />);
    await fireEvent.press(screen.getByRole('button', { name: new RegExp(`^${name}\\b`) }));
    expect(opened()).toEqual([href]);
    expect(nav.replace).not.toHaveBeenCalled();
  });

  it('a tile whose vital has an open card shows "On your list" and reads it out last (06b D4)', async () => {
    await render(<HealthSection health={FAIR} listLines={{ cash: 'On your list, due Thu' }} />);
    expect(screen.getByText('On your list, due Thu')).toBeOnTheScreen();
    expect(label('Cash')).toMatch(/On your list, due Thu$/);
    expect(label('Stock')).not.toMatch(/On your list/);
  });

  it('a tile that is not rated is a button too, with its reason in the label, and opens its page', async () => {
    jest.clearAllMocks();
    const h = as({ ...FAIR, vitals: [CASH_OK, MARGIN_STEADY, COLL_OK, notRated('stock', 'being_checked')], score: { value: 100, band: 'healthy', previous: null }, rated: 3 });
    await render(<HealthSection health={h} />);
    const stock = screen.getByRole('button', { name: /^Stock\b/ });
    expect(stock.props.accessibilityLabel).toContain('Being checked against Tally');
    await fireEvent.press(stock);
    expect(opened()).toEqual(['/health/stock']);
  });
});

describe('HealthSection: the points table (AC-3)', () => {
  it('opens from "How this is worked out": each vital, its rating and points, the total and the note', async () => {
    await render(<HealthSection health={FAIR} />);
    const button = screen.getByRole('button', { name: HOW });
    expect(screen.queryByText(LEFT_OUT)).toBeNull();
    expect(button).toBeCollapsed();
    const seventy = screen.getAllByText(/\b70\b/).length;

    await fireEvent.press(button);
    expect(screen.getByRole('button', { name: HOW })).toBeExpanded();
    expect(screen.getByText(LEFT_OUT)).toBeOnTheScreen();
    for (const name of ['Cash', 'Margin', 'Collections', 'Stock']) expect(screen.getAllByText(name)).toHaveLength(2);
    expect(screen.getAllByText('Act now')).toHaveLength(2);
    expect(screen.getAllByText('Watch')).toHaveLength(2);
    expect(screen.getAllByText('Healthy')).toHaveLength(4);
    expect(screen.getAllByText(/^5( points)?$/)).toHaveLength(1);
    expect(screen.getAllByText(/^15( points)?$/)).toHaveLength(1);
    expect(screen.getAllByText(/^25( points)?$/)).toHaveLength(2);
    expect(screen.getAllByText(/\b70\b/).length).toBeGreaterThan(seventy); // 5 + 25 + 15 + 25 = 70

    await fireEvent.press(screen.getByRole('button', { name: HOW }));
    expect(screen.queryByText(LEFT_OUT)).toBeNull();
  });
});

describe('whyText (AC-7, 8): the spec sentence for every why', () => {
  it.each([
    [{ code: 'no_cash' }, 'Your books show no money in cash and bank.'],
    [{ code: 'short_of_bills', cash: 4773349.71, due: 5369641 }, CASH_ACT],
    [{ code: 'close_to_bills', due: 3500000 }, 'Less than 1.5 times the ₹35.0L of supplier bills overdue or due in 7 days.'],
    [{ code: 'cash_ok' }, 'More than enough for supplier bills due in 7 days.'],
    [{ code: 'no_margin', basis: 'none' }, 'You sold at or below cost over 90 days.'],
    [{ code: 'margin_down', basis: 'last_year', points: 1.8000000000000007 }, 'Down 1.8 points on the same time last year.'],
    [{ code: 'margin_down', basis: 'prev_3m', points: 0.8000000000000007 }, 'Down 0.8 points on your last 3 months.'],
    [{ code: 'margin_steady', basis: 'last_year' }, MARGIN_LINE],
    [{ code: 'margin_steady', basis: 'prev_3m' }, 'Steady on your last 3 months.'],
    [{ code: 'margin_up', basis: 'prev_3m', points: 0.8000000000000007 }, 'Up 0.8 points on your last 3 months.'],
    [{ code: 'overdue_share', basis: 'prev_3m', percent: 55.00000000000001 }, '55% of open customer bills are overdue.'],
    [{ code: 'overdue_share', basis: 'none', percent: 30 }, COLL_LINE],
    [{ code: 'debtor_days_up', basis: 'last_year', percent: 35.41666666666667 }, 'Customers take 35% longer to pay than the same time last year.'],
    [{ code: 'collections_ok', basis: 'prev_3m', pace: 'same' }, 'Customers pay about as fast as your last 3 months.'],
    [{ code: 'collections_ok', basis: 'last_year', pace: 'faster' }, 'Customers pay faster than the same time last year.'],
    [{ code: 'collections_ok', basis: 'none', pace: 'unknown' }, 'No earlier period to compare with yet.'],
    [{ code: 'unsold_share', basis: 'prev_3m', percent: 30 }, '30% of stock value had no sale in 90 days.'],
    [{ code: 'stock_days_up', basis: 'prev_3m', percent: 44.99999999999999 }, 'Stock lasts 45% longer than your last 3 months.'],
    [{ code: 'stock_ok', basis: 'last_year', pace: 'same' }, 'Stock is moving about as fast as the same time last year.'],
    [{ code: 'stock_ok', basis: 'prev_3m', pace: 'same' }, STOCK_LINE],
    [{ code: 'stock_ok', basis: 'prev_3m', pace: 'faster' }, 'Stock is moving faster than your last 3 months.'],
    [{ code: 'stock_ok', basis: 'none', pace: 'unknown' }, 'No earlier period to compare with yet.'],
    [{ code: 'being_checked' }, 'Being checked against Tally'],
    [{ code: 'waiting_for_tally' }, 'Waiting for Tally to sync again'],
    [{ code: 'updating' }, 'Updating. This takes about a minute'],
    [{ code: 'cash_only' }, 'Cash sales only. Left out of the score'],
    [{ code: 'no_comparison' }, 'Needs more months in your books to compare'],
    [{ code: 'supplier_due_dates' }, 'Too many supplier bills have no due date in Tally'],
    [{ code: 'untracked_suppliers' }, 'Some supplier accounts do not track bills in Tally'],
    [{ code: 'customer_bills' }, 'Too many customer bills have no due date or are not matched in Tally'],
    [{ code: 'item_costs' }, 'Some stock items have no usable cost in Tally'],
    [{ code: 'not_enough' }, 'Not enough data yet'],
    // An unknown code never shows as a code or a blank.
    [{ code: 'brand_new' }, 'Not enough data yet'],
    [{ code: 'toString' }, 'Not enough data yet'],
  ])('%j', (why, text) => {
    expect(whyText(why as V['why'])).toBe(text);
  });
});

// ---------------------------------------------------------------- review fixes (tester, 2026-12-25)

describe('cash short of bills (review): two amounts that read the same short form are written exactly', () => {
  // ₹53,65,000 and ₹53,69,641 both read "₹53.7L"; "Your books show ₹53.7L … come to ₹53.7L" would look like enough.
  const SAME_SHORT =
    'Your books show ₹53,65,000. Supplier bills overdue or due in 7 days come to ₹53,69,641 after unmatched payments.';

  it('whyText uses the exact rupee forms for both when the short forms are equal', () => {
    expect(whyText({ code: 'short_of_bills', cash: 5365000, due: 5369641 } as V['why'])).toBe(SAME_SHORT);
  });

  it('different short forms stay short', () => {
    expect(whyText({ code: 'short_of_bills', cash: 4773349.71, due: 5369641 } as V['why'])).toBe(CASH_ACT);
  });

  it('the Cash tile shows the exact sentence', async () => {
    const cash = vital('cash', 'act_now', { kind: 'rupees', value: 5365000 }, { code: 'short_of_bills', cash: 5365000, due: 5369641 });
    await render(<HealthSection health={withScore({ vitals: [cash, MARGIN_STEADY, COLL_WATCH, STOCK_OK] })} />);
    expect(within(tile('Cash')).getByText(SAME_SHORT)).toBeOnTheScreen();
    expect(label('Cash')).toContain(SAME_SHORT);
  });
});

// ---------------------------------------------------------------- review fix I (PR-C, tester, 2026-12-25)

describe('tile label on Android (review fix I)', () => {
  // On the web the tile's name becomes its visible words in visible order (axe label-content-name-mismatch; proved by
  // e2e/a11y-health.spec.ts). On Android the spoken label stays as it is: the exact rupee amount, in sentences.
  afterEach(() => {
    jest.restoreAllMocks();
  });

  it('keeps the exact rupee amount and the full sentences', async () => {
    jest.replaceProperty(Platform, 'OS', 'android');
    await render(<HealthSection health={FAIR} />);
    expect(label('Cash')).toBe(`Cash: Act now. ₹47,73,350. From your books. ${CASH_ACT}`);
    expect(label('Margin')).toBe(`Margin: Healthy. 9.2%. ${MARGIN_LINE}`);
  });
});
