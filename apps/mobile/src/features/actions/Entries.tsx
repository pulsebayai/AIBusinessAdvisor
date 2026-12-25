import { formatFigureDate, formatRupees, type Entry } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, InlineAlert, Text, colors, space } from '../../ui';
import { useEntries } from './useEntries';

const text = copy.actions.why;
const day = (date: string) => formatFigureDate(date)?.day ?? date;

/** The visible parts of one entry, in reading order. */
function partsOf(e: Entry): string[] {
  const voucher = !e.voucher
    ? text.entry.opening
    : e.voucher.number
      ? text.entry.voucher(e.voucher.type, e.voucher.number)
      : text.entry.noNumber(e.voucher.type);
  return [
    day(e.date),
    voucher,
    e.bill ? text.entry.bill(e.bill) : null,
    e.due ? text.entry.due(day(e.due)) : null,
    e.quantity !== null ? text.entry.quantity(e.quantity) : null,
    formatRupees(e.amount).exact,
  ].filter((p): p is string => p !== null);
}

/**
 * The Tally entries behind one row (06b AC-13): date, voucher, bill, due date and amount, one element each, 50 at a
 * time with "Show more"; a failed page reads so, with Try again.
 */
export function Entries({ cardId, subjectId }: { cardId: string; subjectId: string }) {
  const { entries, state, more, loadMore, retry } = useEntries(cardId, subjectId);
  return (
    <View style={styles.list}>
      {entries.map((e, i) => {
        const parts = partsOf(e);
        return (
          <View key={i} accessible accessibilityLabel={parts.join('. ')} style={styles.entry}>
            <Text variant="secondary" color="muted">
              {parts[0]}
            </Text>
            <Text>{parts.slice(1, -1).join(' · ')}</Text>
            <Text variant="cardTitle">{parts[parts.length - 1]}</Text>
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
