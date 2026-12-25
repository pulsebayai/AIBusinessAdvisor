import { formatFigureDate, formatRupees, type Health, type HealthBasis, type Vital, type VitalKey, type Why } from '@aiba/shared';

import { copy } from '../../copy';

const text = copy.health;
const MINUS = '\u2212';

const rupees = (value: number) => formatRupees(value).short;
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
    case 'short_of_bills': {
      // Two amounts that read the same short form would look like enough cash: then both are written exactly.
      const [cash, due] = [formatRupees(why.cash), formatRupees(why.due)];
      return cash.short === due.short
        ? text.why.shortOfBills(cash.exact, due.exact)
        : text.why.shortOfBills(cash.short, due.short);
    }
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
