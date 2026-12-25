import { formatFigureDate, formatRupees, type ActionType, type Entry } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, InlineAlert, Text, colors, space } from '../../ui';
import { useEntries } from './useEntries';

const text = copy.actions.why;
const day = (date: string) => formatFigureDate(date)?.day ?? date;

/**
 * The visible parts of one entry, in reading order: date, then the details, then the amount (null when not shown).
 * A stock entry reads "5 in" or "2 out" and its amount without a sign; on the unsold-stock page an "out" entry has no
 * amount (it is the sale value, while the card is at cost).
 */
function partsOf(e: Entry, type: ActionType): { date: string; details: string[]; amount: string | null } {
  const voucher = !e.voucher
    ? text.entry.opening
    : e.voucher.number
      ? text.entry.voucher(e.voucher.type, e.voucher.number)
      : text.entry.noNumber(e.voucher.type);
  const stock = e.quantity !== null;
  const out = stock && (e.quantity as number) < 0;
  const quantity = !stock
    ? null
    : out
      ? text.entry.quantityOut(Math.abs(e.quantity as number))
      : text.entry.quantityIn(Math.abs(e.quantity as number));
  const amount = !stock ? formatRupees(e.amount).exact : out && type === 'unsold_stock' ? null : formatRupees(Math.abs(e.amount)).exact;
  return {
    date: day(e.date),
    details: [voucher, e.bill ? text.entry.bill(e.bill) : null, e.due ? text.entry.due(day(e.due)) : null, quantity].filter(
      (p): p is string => p !== null,
    ),
    amount,
  };
}

/**
 * The Tally entries behind one row (06b AC-13): date, voucher, bill, due date and amount, one element each, 50 at a
 * time with "Show more"; a failed page reads so, with Try again.
 */
export function Entries({
  cardId,
  type,
  subjectId,
  refreshKey,
}: {
  cardId: string;
  type: ActionType;
  subjectId: string;
  /** Changes when the rows were asked for again: the entries are then dropped and asked for from the first page. */
  refreshKey: number;
}) {
  const { entries, state, more, loadMore, retry } = useEntries(cardId, subjectId, refreshKey);
  return (
    <View style={styles.list}>
      {entries.map((e, i) => {
        const parts = partsOf(e, type);
        const spoken = [parts.date, ...parts.details, parts.amount].filter((p): p is string => p !== null).join('. ');
        return (
          <View key={i} accessible accessibilityLabel={spoken} style={styles.entry}>
            <Text variant="secondary" color="muted">
              {parts.date}
            </Text>
            <Text>{parts.details.join(' · ')}</Text>
            {parts.amount ? <Text variant="cardTitle">{parts.amount}</Text> : null}
          </View>
        );
      })}
      {state === 'loading' ? (
        <View accessibilityLiveRegion="polite">
          <Text color="muted">{text.loading}</Text>
        </View>
      ) : null}
      {state === 'error' ? (
        <>
          <InlineAlert variant="error" message={text.entriesFailed} />
          <Button variant="ghost" label={copy.buttons.tryAgain} onPress={retry} />
        </>
      ) : null}
      {more ? <Button variant="ghost" label={text.showMore} onPress={loadMore} /> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  list: { gap: space.sm, paddingLeft: space.md },
  entry: { gap: space.xs, paddingVertical: space.sm, borderBottomWidth: 1, borderBottomColor: colors.line },
});
