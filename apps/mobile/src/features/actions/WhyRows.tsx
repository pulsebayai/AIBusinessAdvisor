import { formatRupees, type Action, type ActionType, type WhyRow, type WhyRows as Rows } from '@aiba/shared';
import { useState, type ReactNode } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Text, colors, focusRing, radii, space, TOUCH_TARGET } from '../../ui';

const text = copy.actions.why;

const exact = (value: number) => formatRupees(value).exact;

/** A row's amount: exact rupees; on an estimate card per month, an improved item with "+" (never a minus). */
function amountText(amount: number, estimate: boolean): string {
  if (!estimate) return exact(amount);
  return amount < 0 ? text.improvedBy(exact(-amount)) : text.lessProfit(exact(amount));
}

/** Its whole-percent share of the card's amount; none for an improved item or a card without an amount. */
function shareText(amount: number, total: number | null): string | null {
  if (total === null || total <= 0 || amount < 0) return null;
  return text.share(Math.round((amount / total) * 100));
}

function restText(type: ActionType, count: number): string {
  if (count <= 0) return text.everythingElse;
  if (type === 'supplier_bills') return text.others.supplier(count);
  if (type === 'unsold_stock' || type === 'margin_fall') return text.others.item(count);
  return text.others.customer(count);
}

const dueSoonOf = (details: Record<string, unknown>) => {
  const v = details.due_soon;
  return typeof v === 'number' && Number.isFinite(v) && v > 0 ? copy.actions.dueSoon(exact(v)) : null;
};

/** Ends each part with a full stop, so a screen reader pauses between them. */
const spoken = (parts: (string | null)[]) =>
  parts
    .filter((p): p is string => !!p)
    .map((p) => (/[.!?]$/.test(p) ? p : `${p}.`))
    .join(' ');

export type WhyRowsProps = {
  action: Action;
  why: Rows;
  /** The row whose entries are open; one at a time. */
  openId: string | null;
  onToggle: (id: string) => void;
  /** The entries under the open row. */
  entries: ReactNode;
};

/**
 * "What makes up this amount" (06b AC-12): one item per row, largest first as the server sends them, each with its
 * exact amount and its share of the card's amount; a row opens its entries; the last item names what is not listed.
 */
export function WhyRows({ action, why, openId, onToggle, entries }: WhyRowsProps) {
  const improved = why.rows.some((r) => r.amount < 0);
  // On an estimate card an improved row makes shares meaningless, so no row shows one.
  const shares = !(improved && action.estimate);
  return (
    <View style={styles.list}>
      {improved ? <Text>{action.type === 'sales_fall' ? text.improvedCustomers : text.improved}</Text> : null}
      {why.rows.map((r) => (
        <View key={r.id} style={styles.item}>
          <Row row={r} action={action} shares={shares} open={openId === r.id} onPress={() => onToggle(r.id)} />
          {openId === r.id ? entries : null}
        </View>
      ))}
      {why.other ? <Rest action={action} shares={shares} amount={why.other.amount} count={why.other.count} /> : null}
    </View>
  );
}

function Row({ row, action, shares, open, onPress }: { row: WhyRow; action: Action; shares: boolean; open: boolean; onPress: () => void }) {
  const [focused, setFocused] = useState(false);
  const name = row.name ?? text.noName;
  const amount = amountText(row.amount, action.estimate);
  const soon = action.type === 'supplier_bills' ? dueSoonOf(row.details) : null;
  const share = shares ? shareText(row.amount, action.amount) : null;
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={spoken([name, amount, soon, share])}
      accessibilityState={{ expanded: open }}
      aria-expanded={open}
      onPress={onPress}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
      style={[styles.row, open && styles.rowOpen, focused && focusRing]}
    >
      {/* The spaces keep the lines apart as words on web, so the visible text and the spoken label agree. */}
      <View style={styles.texts}>
        <Text variant="cardTitle" color="blue">
          {name}{' '}
        </Text>
        <Text>{amount} </Text>
        {soon ? <Text variant="secondary">{soon} </Text> : null}
        {share ? (
          <Text variant="secondary" color="muted">
            {share}{' '}
          </Text>
        ) : null}
      </View>
      <Text variant="cardTitle" color="blue" aria-hidden importantForAccessibility="no">
        {open ? '−' : '+'}
      </Text>
    </Pressable>
  );
}

function Rest({ action, shares, amount, count }: { action: Action; shares: boolean; amount: number; count: number }) {
  const name = restText(action.type, count);
  const shown = amountText(amount, action.estimate);
  const share = shares ? shareText(amount, action.amount) : null;
  return (
    <View accessible accessibilityLabel={spoken([name, shown, share])} style={[styles.row, styles.rest]}>
      <View style={styles.texts}>
        <Text variant="cardTitle">{name}</Text>
        <Text>{shown}</Text>
        {share ? (
          <Text variant="secondary" color="muted">
            {share}
          </Text>
        ) : null}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  list: { gap: space.sm },
  item: { gap: space.sm },
  row: {
    minHeight: TOUCH_TARGET,
    flexDirection: 'row',
    alignItems: 'center',
    gap: space.md,
    padding: space.md,
    borderRadius: radii.control,
    borderWidth: 1,
    borderColor: colors.lineStrong,
    backgroundColor: colors.surface,
  },
  rowOpen: { borderColor: colors.blue },
  rest: { borderColor: colors.line },
  texts: { flex: 1, minWidth: 0, gap: space.xs },
});
