import {
  formatFigureDate,
  formatRupees,
  type Health,
  type HealthBasis,
  type Limit,
  type SectorRange,
  type Vital,
  type VitalDetail,
  type VitalKey,
  type Why,
} from '@aiba/shared';

import { copy } from '../../copy';

const text = copy.health;
const MINUS = '\u2212';

const rupees = (value: number) => formatRupees(value).short;
/** Two amounts that read the same short form would look equal (e.g. enough cash): then both are written exactly. */
function twoRupees(a: number, b: number): [string, string] {
  const [x, y] = [formatRupees(a), formatRupees(b)];
  return x.short === y.short ? [x.exact, y.exact] : [x.short, y.short];
}

const whole = (percent: number) => Math.round(percent);
const oneDecimal = (points: number) => points.toFixed(1).replace('-', MINUS);
const on = (basis: HealthBasis) => (basis === 'none' ? null : text.basis[basis]);

const NOT_RATED = new Map<string, string>(
  (
    [
      'being_checked',
      'waiting_for_tally',
      'updating',
      'cash_only',
      'no_comparison',
      'supplier_due_dates',
      'untracked_suppliers',
      'customer_bills',
      'item_costs',
      'not_enough',
    ] as const
  ).map((code) => [code, text.why[code]]),
);

/** The spec's sentence for a vital's `why`. An unknown code reads "Not enough data yet", never the code. */
export function whyText(why: Why): string {
  const w = why as Why & Record<string, unknown>;
  const cmp = typeof w.basis === 'string' ? on(w.basis as HealthBasis) : null;
  switch (why.code) {
    case 'no_cash':
      return text.why.noCash;
    case 'short_of_bills':
      return text.why.shortOfBills(...twoRupees(why.cash, why.due));
    case 'close_to_bills':
      return text.why.closeToBills(rupees(why.due));
    case 'cash_ok':
      return text.why.cashOk;
    case 'no_margin':
      return text.why.noMargin;
    case 'margin_down':
      return cmp ? text.why.marginDown(oneDecimal(why.points), cmp) : text.noComparison;
    case 'margin_steady':
      return cmp ? text.why.marginSteady(cmp) : text.noComparison;
    case 'margin_up':
      return cmp ? text.why.marginUp(oneDecimal(why.points), cmp) : text.noComparison;
    case 'overdue_share':
      return text.why.overdueShare(whole(why.percent));
    case 'debtor_days_up':
      return cmp ? text.why.debtorDaysUp(whole(why.percent), cmp) : text.noComparison;
    case 'collections_ok':
      if (!cmp || why.pace === 'unknown') return text.noComparison;
      return why.pace === 'faster' ? text.why.collectionsFaster(cmp) : text.why.collectionsSame(cmp);
    case 'unsold_share':
      return text.why.unsoldShare(whole(why.percent));
    case 'stock_days_up':
      return cmp ? text.why.stockDaysUp(whole(why.percent), cmp) : text.noComparison;
    case 'stock_ok':
      if (!cmp || why.pace === 'unknown') return text.noComparison;
      return why.pace === 'faster' ? text.why.stockFaster(cmp) : text.why.stockSame(cmp);
    default:
      return NOT_RATED.get(why.code) ?? text.why.not_enough;
  }
}

/** A vital's figure as shown, and as read out (rupees exact). Null when not rated. */
export function figureText(figure: Vital['figure']): { shown: string; spoken: string } | null {
  if (!figure) return null;
  switch (figure.kind) {
    case 'rupees': {
      const { short, exact } = formatRupees(figure.value);
      return { shown: short, spoken: exact };
    }
    case 'percent': {
      const shown = `${oneDecimal(figure.value)}%`;
      return { shown, spoken: shown };
    }
    default: {
      const shown = text.days(Math.round(figure.value));
      return { shown, spoken: shown };
    }
  }
}

export const vitalName = (key: VitalKey) => text.vitals[key];

/** "Cash", "Cash and Margin", "Cash, Margin and Stock". */
function joinNames(keys: VitalKey[]): string {
  const names = keys.map(vitalName);
  return names.length <= 1 ? names.join('') : `${names.slice(0, -1).join(', ')} ${text.and} ${names.at(-1)}`;
}

/** A calendar date as "30 Nov". */
function shortDate(date: string): string | null {
  const day = formatFigureDate(date)?.day;
  return day ? day.replace(/ \d{4}$/, '') : null;
}

/** The one line under the score, the first that applies: held at Fair, or the change since last month. */
export function scoreLine(health: Health): string | null {
  const { score, heldBy } = health;
  if (!score) return null;
  if (heldBy.length > 0) return text.heldAtFair(joinNames(heldBy), heldBy.length > 1);
  const previous = score.previous;
  const date = previous ? shortDate(previous.date) : null;
  if (!previous || !date) return null;
  const change = score.value - previous.value;
  if (change > 0) return text.up(change, date);
  if (change < 0) return text.down(-change, date);
  return text.same(date);
}

// ------------------------------------------------------------------ vital page (PR-C)

const page = text.page;

/** A number as written in a sentence: at most 2 places, no trailing zeros. */
const plain = (x: number) => String(Math.round(x * 100) / 100).replace('-', MINUS);

/** `x` to `places` decimals, with a real minus sign. */
const fixed = (x: number, places: number) => x.toFixed(places).replace('-', MINUS);

/**
 * Where the business stands against a limit, to `places` decimals, with its unit; one more decimal when rounding
 * would show the limit itself (30.3% is never written as the 30% limit it is above). When even that still reads as
 * the limit: "just over 25%" / "just under 25%", never "25.00%"; exactly on the limit it is the limit (fix E).
 */
function near(you: number, limit: number, places: number, unit: string, limitShown: string): string {
  if (you === limit) return `${limitShown}${unit}`;
  const shown = fixed(you, places);
  if (Number(you.toFixed(places)) !== limit) return `${shown}${unit}`;
  if (Number(you.toFixed(places + 1)) !== limit) return `${fixed(you, places + 1)}${unit}`;
  return you > limit ? page.justOver(`${limitShown}${unit}`) : page.justUnder(`${limitShown}${unit}`);
}

/**
 * "up 8%", "down 10%", "no change"; `rise` = +1 when a positive `you` is a rise, −1 a fall (the margin's fall in
 * points), so the word always follows the direction (fix J).
 */
function change(you: number, limit: number, places: number, unit: string, limitShown: string, rise: 1 | -1): string {
  const size = Math.abs(you);
  if (Number(size.toFixed(places)) === 0) return page.noChange;
  const shown = near(size, limit, places, unit, limitShown);
  return you * rise > 0 ? page.up(shown) : page.down(shown);
}

/** One "What would change it" line, e.g. "Watch: more than 25% overdue. You: 30%." */
export function limitText(l: Limit): string {
  const rating = text.ratings[l.rating];
  const w = page.limits;
  switch (l.test) {
    case 'no_cash':
      return page.limit(rating, w.noCash, rupees(l.you));
    case 'no_margin':
      return page.limit(rating, w.noMargin, near(l.you, l.limit, 1, '%', plain(l.limit)));
    case 'short_of_bills': {
      const [limit, you] = twoRupees(l.limit, l.you);
      return page.limit(rating, w.shortOfBills(limit), you);
    }
    case 'close_to_bills': {
      const [limit, you] = twoRupees(l.limit, l.you);
      return page.limit(rating, w.closeToBills(limit, plain(l.ratio ?? 0)), you);
    }
    case 'margin_down': {
      const points = oneDecimal(l.limit);
      return page.limit(rating, w.marginDown(points), change(l.you, l.limit, 1, page.pointsUnit, points, -1));
    }
    case 'overdue_share':
      return page.limit(rating, w.overdueShare(plain(l.limit)), near(l.you, l.limit, 0, '%', plain(l.limit)));
    case 'unsold_share':
      return page.limit(rating, w.unsoldShare(plain(l.limit)), near(l.you, l.limit, 0, '%', plain(l.limit)));
    case 'debtor_days_up':
      return page.limit(rating, w.debtorDaysUp(plain(l.limit)), change(l.you, l.limit, 0, '%', plain(l.limit), 1));
    default:
      return page.limit(rating, w.stockDaysUp(plain(l.limit)), change(l.you, l.limit, 0, '%', plain(l.limit), 1));
  }
}

/** "Distributors: 38 to 53 days", "Retailers: 14 to 17%". */
export function rangeText(range: SectorRange, type: 'distributor' | 'retailer'): string {
  const high = range.unit === 'days' ? text.days(range.high) : `${plain(range.high)}%`;
  return page.rangeLine(page.rangeWho[type], plain(range.low), high);
}

export type HistoryItem = { key: string; label: string; value: number; shown: string; spoken: string; latest: boolean };

/** One item per history value, labelled by its date; the as-of date reads "latest". */
export function historyItems(detail: VitalDetail): HistoryItem[] {
  const kind = detail.vital.figure?.kind ?? 'days';
  return detail.history.flatMap(({ date, value }) => {
    const day = formatFigureDate(date)?.day;
    const figure = figureText({ kind, value });
    if (!day || !figure) return [];
    const latest = date === detail.asOf;
    return [{ key: date, label: latest ? page.latest(day) : day, value, shown: figure.shown, spoken: figure.spoken, latest }];
  });
}
