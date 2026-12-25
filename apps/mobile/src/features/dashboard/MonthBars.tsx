import { formatRupees, type Dashboard } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Text, colors, space } from '../../ui';

/**
 * Sales per month, one bar per row from a common zero, each with its amount, so it reads as a list too. The month that
 * is not over is outlined and named "so far"; it is never projected. No bar for a month at or below zero.
 */
export function MonthBars({ months }: { months: Dashboard['months'] }) {
  const largest = Math.max(0, ...months.map((m) => m.value));
  return (
    <View style={styles.list}>
      {months.map(({ month, label, value, soFar }) => {
        const { short, exact } = formatRupees(value);
        const name = soFar ? copy.dashboard.soFar(label) : label;
        return (
          <View key={month} accessible accessibilityLabel={`${name}: ${exact}`} style={styles.item}>
            <View style={styles.words}>
              <Text variant="secondary">{name}</Text>
              <Text variant="secondary" style={styles.amount}>
                {short}
              </Text>
            </View>
            {value > 0 ? (
              <View
                testID={`bar-${month}`}
                style={[styles.bar, soFar && styles.barSoFar, { width: `${(value / largest) * 100}%` }]}
              />
            ) : null}
          </View>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  list: { gap: space.md },
  item: { gap: space.xs },
  words: { flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between', columnGap: space.md },
  amount: { fontVariant: ['tabular-nums'] },
  bar: {
    height: 12,
    minWidth: 2,
    backgroundColor: colors.blue,
    borderTopRightRadius: 4,
    borderBottomRightRadius: 4,
  },
  barSoFar: { backgroundColor: colors.bluePale, borderWidth: 1, borderColor: colors.blue },
});
