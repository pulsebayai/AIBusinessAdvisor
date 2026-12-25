/**
 * The action cards' logic (06b): rows of `metrics.actions` (06a) → what Today shows. Pure, no texts. The server
 * decides every card, its order and whether its figure may be shown; anything unexpected here hides the cards (null),
 * leaves a card out (an unknown rule or state) or reads a safe general reason, never a code or a 0.
 */
import type { HealthBasis, NotRatedCode, VitalKey, VitalRating } from './health';

export const ACTION_TYPES = ['supplier_bills', 'overdue_collections', 'unsold_stock', 'margin_fall', 'sales_fall'] as const;
export type ActionType = (typeof ACTION_TYPES)[number];

export type ActionKind = 'to_pay' | 'to_collect' | 'in_stock' | 'profit_month';
export type ActionStatus = 'ok' | 'hidden' | 'updating';
export type ActionReason = NotRatedCode | 'other';
export type AnswerHow = 'done' | 'already_handled' | 'not_relevant' | 'figure_looks_wrong' | 'other';

/** The one comparison a card shows; the numbers its sentence needs. */
export type ActionComparison =
  | { code: 'cash'; cash: number }
  | { code: 'overdue_share'; percent: number }
  | { code: 'unsold_share'; percent: number }
  | { code: 'margin'; now: number; before: number; basis: Exclude<HealthBasis, 'none'> }
  | { code: 'sales'; now: number; before: number; basis: Exclude<HealthBasis, 'none'> };

export type Action = {
  id: string;
  type: ActionType;
  vital: VitalKey | null;
  status: ActionStatus;
  /** Why the figure is hidden (the health section's code for the same cause); null unless `status` is `hidden`. */
  reason: ActionReason | null;
  rating: VitalRating | null;
  amount: number | null;
  /** Supplier bills due in the next 7 days: beside the amount, never added to it. */
  amountSoon: number | null;
  kind: ActionKind;
  /** A monthly profit worked out from the figures, not added up from the books. */
  estimate: boolean;
  /** YYYY-MM-DD; null for a card that holds no place on Today. */
  due: string | null;
  overdue: boolean;
  /** The day it was first found, when that was before this week's Monday. */
  since: string | null;
  comparison: ActionComparison | null;
  /** `on`: the India day of the answer (YYYY-MM-DD); `canUndo` only for an answer of this week. */
  answer: { how: AnswerHow; returnsOn: string | null; canUndo: boolean; on: string } | null;
  closed: { on: string; how: 'confirmed' | 'cleared' } | null;
  /** The Tally date of the shown figures, YYYY-MM-DD. */
  asOf: string | null;
};

/**
 * `held`: the cards waiting for a place, in the server's order (06c); `waiting` is their number. `earlier`: cards
 * answered before this week's Monday that are still live, in the server's order (All tasks only; Today ignores it).
 */
export type Actions = { open: Action[]; answered: Action[]; closed: Action[]; held: Action[]; earlier: Action[]; waiting: number };

/** One row of `metrics.actions()`. */
export type ActionRow = {
  id: string;
  rule: string;
  vital: string | null;
  state: string;
  figure_status: string;
  hidden_reason: string | null;
  rating: string | null;
  amount: number | null;
  amount_soon: number | null;
  kind: string;
  confidence: string;
  due_on: string | null;
  overdue: boolean;
  first_on: string;
  cycle: number;
  acted_at: string | null;
  acted_amount: number | null;
  dismiss_reason: string | null;
  returns_on: string | null;
  closed_on: string | null;
  close_reason: string | null;
  rank: number;
  figures: unknown;
  method_version: number;
  as_of_date: string | null;
  source_as_of: string | null;
};

const KIND: Record<ActionType, ActionKind> = {
  supplier_bills: 'to_pay',
  overdue_collections: 'to_collect',
  unsold_stock: 'in_stock',
  margin_fall: 'profit_month',
  sales_fall: 'profit_month',
};
const KINDS: readonly string[] = ['to_pay', 'to_collect', 'in_stock', 'profit_month'];
const VITAL_KEYS: readonly string[] = ['cash', 'margin', 'collections', 'stock'];
const RATINGS: readonly string[] = ['healthy', 'watch', 'act_now'];
const DISMISS: readonly string[] = ['already_handled', 'not_relevant', 'figure_looks_wrong'];

/** Raw hidden reasons (06a passes on 04a's, 03's and 05a's codes) → the health section's code for the same cause. */
const HIDDEN = new Map<string, NotRatedCode>([
  ['too_old', 'waiting_for_tally'],
  ['pending', 'updating'],
  ...(['being_checked', 'replica_disconnected', 'replica_untrusted', 'not_built', 'check_failed', 'unknown_area'] as const).map(
    (r) => [r, 'being_checked'] as [string, NotRatedCode],
  ),
  ...(
    [
      'not_certified', 'hidden', 'off', 'no_value', 'no_data', 'not_enough_data', 'supplier_bills_unknown',
      'no_link', 'no_consent', 'not_yet_pulled', 'not_yet_mapped', 'no_tally_sync',
    ] as const
  ).map((r) => [r, 'not_enough'] as [string, NotRatedCode]),
  ['not_applicable', 'cash_only'],
  ['G1_no_credit_sales', 'cash_only'],
  ['no_comparison', 'no_comparison'],
  ['supplier_due_dates', 'supplier_due_dates'],
  ['untracked_suppliers', 'untracked_suppliers'],
]);

function hiddenReason(raw: unknown): ActionReason {
  if (typeof raw !== 'string') return 'other';
  const known = HIDDEN.get(raw);
  if (known) return known;
  if (/^G1_/.test(raw)) return 'customer_bills';
  if (/^G[34]_/.test(raw)) return 'item_costs';
  return 'other';
}

const isNumber = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const isDate = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
const isType = (v: unknown): v is ActionType => typeof v === 'string' && (ACTION_TYPES as readonly string[]).includes(v);

const DAY_MS = 86_400_000;
const dayMs = (date: string) => Date.parse(`${date}T00:00:00Z`);
const dayOf = (ms: number) => new Date(ms).toISOString().slice(0, 10);
const IST_MS = 330 * 60_000;

/** The dates Monday to Saturday of `today`'s week (YYYY-MM-DD); a Sunday belongs to the week before. */
export function weekDays(today: string): string[] {
  const ms = dayMs(today);
  const monday = ms - ((new Date(ms).getUTCDay() + 6) % 7) * DAY_MS;
  return Array.from({ length: 6 }, (_, i) => dayOf(monday + i * DAY_MS));
}

function comparisonOf(type: ActionType, figures: unknown): ActionComparison | null {
  if (!isObject(figures)) return null;
  const fig = (code: string) => {
    const f = figures[code];
    return isObject(f) ? f : null;
  };
  const value = (code: string) => {
    const v = fig(code)?.value;
    return isNumber(v) ? v : null;
  };
  const share = (part: string, whole: string) => {
    const [a, b] = [value(part), value(whole)];
    return a === null || b === null || b <= 0 ? null : (a / b) * 100;
  };
  const change = (code: string, c: 'margin' | 'sales'): ActionComparison | null => {
    const f = fig(code);
    const [now, before, basis] = [f?.value, f?.cmp, f?.basis];
    if (!isNumber(now) || !isNumber(before) || (basis !== 'last_year' && basis !== 'prev_3m')) return null;
    return { code: c, now, before, basis };
  };
  switch (type) {
    case 'supplier_bills': {
      const cash = value('cash_bank_balance');
      return cash === null ? null : { code: 'cash', cash };
    }
    case 'overdue_collections': {
      const percent = share('overdue_receivables', 'receivables_ageing');
      return percent === null ? null : { code: 'overdue_share', percent };
    }
    case 'unsold_stock': {
      const percent = share('stock_unsold_90d', 'stock_value');
      return percent === null ? null : { code: 'unsold_share', percent };
    }
    case 'margin_fall':
      return change('gross_margin_pct_90d', 'margin');
    case 'sales_fall':
      return change('net_sales_90d', 'sales');
  }
}

type Place = 'open' | 'answered' | 'closed' | 'waiting' | 'earlier' | 'none';

/** One row: its place and card; null when malformed. */
function toAction(row: unknown, monday: string): { place: Place; action: Action | null } | null {
  if (!isObject(row) || typeof row.id !== 'string' || row.id === '' || typeof row.state !== 'string') return null;
  const state = row.state;
  if (row.figure_status === 'ok' && !isNumber(row.amount)) return null;
  if (state === 'open' && !isDate(row.due_on)) return null;
  if (state === 'closed' && !isDate(row.closed_on)) return null;
  if (!isType(row.rule)) return { place: 'none', action: null };

  let place: Place;
  let answeredOn: string | null = null;
  switch (state) {
    case 'open':
      place = 'open';
      break;
    case 'held':
      place = 'waiting';
      break;
    case 'done':
    case 'dismissed': {
      const at = typeof row.acted_at === 'string' ? Date.parse(row.acted_at) : NaN;
      // The IST week starts Monday 00:00 IST.
      if (!Number.isFinite(at)) place = 'none';
      else {
        place = at >= Date.parse(`${monday}T00:00:00+05:30`) ? 'answered' : 'earlier';
        answeredOn = dayOf(at + IST_MS);
      }
      break;
    }
    case 'closed':
      place = 'closed';
      break;
    default:
      place = 'none';
  }

  const type = row.rule;
  const shown = row.figure_status === 'ok' && state !== 'closed';
  const status: ActionStatus = shown ? 'ok' : row.figure_status === 'updating' ? 'updating' : 'hidden';
  const reason: ActionReason | null =
    state === 'closed' || status !== 'hidden' ? null : row.figure_status === 'hidden' ? hiddenReason(row.hidden_reason) : 'other';
  const firstOn = isDate(row.first_on) ? row.first_on : null;

  const action: Action = {
    id: row.id,
    type,
    vital: typeof row.vital === 'string' && VITAL_KEYS.includes(row.vital) ? (row.vital as VitalKey) : null,
    status,
    reason,
    rating: shown && typeof row.rating === 'string' && RATINGS.includes(row.rating) ? (row.rating as VitalRating) : null,
    amount: shown ? (row.amount as number) : null,
    amountSoon: shown && isNumber(row.amount_soon) ? row.amount_soon : null,
    kind: typeof row.kind === 'string' && KINDS.includes(row.kind) ? (row.kind as ActionKind) : KIND[type],
    estimate: (typeof row.kind === 'string' && KINDS.includes(row.kind) ? row.kind : KIND[type]) === 'profit_month',
    due: isDate(row.due_on) ? row.due_on : null,
    overdue: row.overdue === true,
    since: firstOn !== null && firstOn < monday ? firstOn : null,
    comparison: shown ? comparisonOf(type, row.figures) : null,
    answer:
      (place === 'answered' || place === 'earlier') && answeredOn !== null
        ? {
            how:
              state === 'done'
                ? 'done'
                : typeof row.dismiss_reason === 'string' && DISMISS.includes(row.dismiss_reason)
                  ? (row.dismiss_reason as AnswerHow)
                  : 'other',
            returnsOn: isDate(row.returns_on) ? row.returns_on : null,
            canUndo: place === 'answered',
            on: answeredOn,
          }
        : null,
    closed: state === 'closed' ? { on: row.closed_on as string, how: row.close_reason === 'confirmed' ? 'confirmed' : 'cleared' } : null,
    asOf: shown && isDate(row.as_of_date) ? row.as_of_date : null,
  };
  return { place, action };
}

/**
 * The cards of one answer of `metrics.actions`, each list in the server's order. `today` is the IST day (YYYY-MM-DD).
 * Null when the answer is not a list or a row is malformed. Amounts of different cards are never added.
 */
export function toActions(rows: ActionRow[] | null, today: string): Actions | null {
  if (!Array.isArray(rows)) return null;
  const monday = weekDays(today)[0];
  const out: Actions = { open: [], answered: [], closed: [], held: [], earlier: [], waiting: 0 };
  for (const row of rows as unknown[]) {
    const one = toAction(row, monday);
    if (!one) return null;
    if (one.place === 'waiting') {
      if (one.action) out.held.push(one.action);
      out.waiting += 1;
    } else if (one.place !== 'none' && one.action) out[one.place].push(one.action);
  }
  return out;
}

// ---------------------------------------------------------------- "Why?" (06b PR-D)

/** One listed row of `metrics.action_why`: a party or an item, largest first. */
export type WhyRow = { kind: 'party' | 'item'; id: string; name: string | null; amount: number; details: Record<string, unknown> };
/** The rows behind a card's amount; `addsUp` is false when they do not equal it to the paisa (or none came). */
export type WhyRows = { rows: WhyRow[]; other: { amount: number; count: number } | null; addsUp: boolean };

const NO_WHY: WhyRows = { rows: [], other: null, addsUp: false };
const paisa = (rupees: number) => Math.round(rupees * 100);
const dueSoonOf = (details: unknown) => {
  const v = isObject(details) ? details.due_soon : undefined;
  return isNumber(v) ? v : 0;
};

/**
 * Rows of `metrics.action_why` → the listed rows and the rest, and whether they add up to the card's `amount` (and,
 * for supplier bills, their `due_soon` parts to `amountSoon`), each compared in paisa. Anything malformed gives no
 * rows and does not add up.
 */
export function toWhy(rows: unknown, amount: number | null, amountSoon: number | null): WhyRows {
  if (!Array.isArray(rows)) return NO_WHY;
  const listed: WhyRow[] = [];
  let other: { amount: number; count: number; dueSoon: number } | null = null;
  for (const row of rows as unknown[]) {
    if (!isObject(row) || !isNumber(row.amount)) return NO_WHY;
    const details = isObject(row.details) ? row.details : {};
    if (row.subject_kind === 'other') {
      if (other) return NO_WHY;
      const count = details.count;
      other = { amount: row.amount, count: isNumber(count) ? count : 0, dueSoon: dueSoonOf(details) };
    } else if (row.subject_kind === 'party' || row.subject_kind === 'item') {
      if (typeof row.subject_id !== 'string' || row.subject_id === '') return NO_WHY;
      listed.push({
        kind: row.subject_kind,
        id: row.subject_id,
        name: typeof row.name === 'string' ? row.name : null,
        amount: row.amount,
        details,
      });
    } else return NO_WHY;
  }
  if (listed.length === 0 && !other) return NO_WHY;
  const sum = listed.reduce((s, r) => s + paisa(r.amount), 0) + (other ? paisa(other.amount) : 0);
  let addsUp = isNumber(amount) && sum === paisa(amount);
  if (addsUp && amountSoon !== null) {
    const soon = listed.reduce((s, r) => s + paisa(dueSoonOf(r.details)), 0) + (other ? paisa(other.dueSoon) : 0);
    addsUp = isNumber(amountSoon) && soon === paisa(amountSoon);
  }
  return { rows: listed, other: other ? { amount: other.amount, count: other.count } : null, addsUp };
}

/** One Tally entry behind a row of "Why?". `voucher` null = an opening bill; `number` null = no number in Tally. */
export type Entry = {
  date: string;
  voucher: { type: string; number: string | null } | null;
  bill: string | null;
  due: string | null;
  quantity: number | null;
  amount: number;
};

/** Rows of `metrics.action_entries` → the entries in the server's order and the whole list's length; null if malformed. */
export function toEntries(rows: unknown): { entries: Entry[]; total: number } | null {
  if (!Array.isArray(rows)) return null;
  const entries: Entry[] = [];
  let total = 0;
  for (const row of rows as unknown[]) {
    if (!isObject(row) || !isDate(row.entry_date) || !isNumber(row.amount)) return null;
    const type = typeof row.voucher_type === 'string' && row.voucher_type.trim() !== '' ? row.voucher_type : null;
    const number = typeof row.voucher_number === 'string' && row.voucher_number.trim() !== '' ? row.voucher_number : null;
    entries.push({
      date: row.entry_date,
      voucher: type ? { type, number } : null,
      bill: typeof row.bill_name === 'string' && row.bill_name !== '' ? row.bill_name : null,
      due: isDate(row.due_date) ? row.due_date : null,
      quantity: isNumber(row.quantity) ? row.quantity : null,
      amount: row.amount,
    });
    if (isNumber(row.total)) total = row.total;
  }
  return { entries, total };
}
