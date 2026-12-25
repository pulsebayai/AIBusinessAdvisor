import { formatFigureDate, formatRupees, type Action, type ActionComparison } from '@aiba/shared';

import { copy } from '../../copy';

const text = copy.actions;
const MINUS = '\u2212';
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

const parse = (date: string) => {
  const ms = Date.parse(`${date}T00:00:00Z`);
  return Number.isFinite(ms) ? new Date(ms) : null;
};

/** A calendar day as "Thu 24 Dec"; '' for a date that cannot be read. */
export function dayText(date: string): string {
  const d = parse(date);
  return d ? `${WEEKDAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}` : '';
}

/** The weekday of a calendar day: "Thu". */
export function weekdayText(date: string): string {
  const d = parse(date);
  return d ? WEEKDAYS[d.getUTCDay()] : '';
}

export const titleOf = (a: Pick<Action, 'type'>) => text.titles[a.type];

const rupees = (value: number) => formatRupees(value).short;
const percent1 = (value: number) => `${value.toFixed(1).replace('-', MINUS)}%`;

/** The card's one comparison sentence; null when there is none. */
export function comparisonText(c: ActionComparison | null): string | null {
  if (!c) return null;
  switch (c.code) {
    case 'cash':
      return text.cash(rupees(c.cash));
    case 'overdue_share':
      return text.overdueShare(Math.round(c.percent));
    case 'unsold_share':
      return text.unsoldShare(Math.round(c.percent));
    case 'margin':
      return text.margin(percent1(c.now), percent1(c.before), text.basis[c.basis]);
    case 'sales':
      return text.sales(rupees(c.now), rupees(c.before), text.basis[c.basis]);
    default:
      return null;
  }
}

/** Lines of a shown amount: what is shown, and the same read out with exact rupees. */
export type AmountLines = { big: { shown: string; spoken: string } | null; lines: { shown: string; spoken: string }[]; note: string };

export function amountLines(a: Action): AmountLines | null {
  if (a.status !== 'ok' || a.amount === null) return null;
  const r = formatRupees(a.amount);
  if (a.estimate) {
    return { big: null, lines: [{ shown: text.perMonth(r.short), spoken: text.perMonth(r.exact) }], note: text.estimate };
  }
  const lines: { shown: string; spoken: string }[] = [];
  const under = a.type in text.under ? text.under[a.type as keyof typeof text.under] : null;
  if (under) lines.push({ shown: under, spoken: under });
  if (a.amountSoon !== null && a.amountSoon > 0) {
    const s = formatRupees(a.amountSoon);
    lines.push({ shown: text.dueSoon(s.short), spoken: text.dueSoon(s.exact) });
  }
  return { big: { shown: r.short, spoken: r.exact }, lines, note: text.fromBooks };
}

/** "Due Thu 24 Dec" or "Overdue, was due Tue 22 Dec"; null without a due day. */
export function dueText(a: Action): string | null {
  if (!a.due) return null;
  return a.overdue ? text.overdue(dayText(a.due)) : text.due(dayText(a.due));
}

/** "On your list since Mon 14 Dec", only on an overdue card (AC-6). */
export const sinceText = (a: Action) => (a.overdue && a.since ? text.since(dayText(a.since)) : null);

export function figuresToText(a: Action): string | null {
  const day = a.asOf ? formatFigureDate(a.asOf)?.day : null;
  return day ? text.figuresTo(day) : null;
}

/** "Largest: A ₹18.2L, B ₹17.1L"; on an estimate card without amounts, "Largest: A, B"; null without names. */
export function largestText(names: { name: string; amount: number }[] | undefined, estimate = false): string | null {
  if (!names || names.length === 0) return null;
  return text.largest(names.map((n) => (estimate ? n.name : `${n.name} ${rupees(n.amount)}`)).join(', '));
}

/** The one line of a card answered this week or closed in the last 7 days. */
export function resultText(a: Action): string | null {
  if (a.closed) return text.closed[a.closed.how] ?? text.closed.cleared;
  const answer = a.answer;
  if (!answer) return null;
  switch (answer.how) {
    case 'figure_looks_wrong':
      return text.answered.figure_looks_wrong;
    case 'done':
    case 'already_handled':
    case 'not_relevant':
      return answer.returnsOn ? text.answered[answer.how](dayText(answer.returnsOn)) : text.answeredNoDate[answer.how];
    default:
      return text.answered.other;
  }
}

/** Why a card's figure is not shown: the health section's text for the same cause. */
export function hiddenText(a: Action): string | null {
  if (a.status === 'ok') return null;
  if (a.status === 'updating') return copy.health.why.updating;
  const reason = a.reason;
  return reason && reason !== 'other' ? (copy.health.why[reason] ?? copy.health.why.not_enough) : copy.health.why.not_enough;
}
