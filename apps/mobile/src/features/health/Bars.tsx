import { StyleSheet, View } from 'react-native';

import { Text, colors, space } from '../../ui';

export type BarItem = { key: string; label: string; value: number; shown: string; spoken: string; latest: boolean };

/**
 * One horizontal bar per row from a common zero, each with its label and value, so it reads as a list too (as the
 * Classic dashboard's MonthBars). The latest value is outlined. No bar for a value at or below zero.
 */
export function Bars({ items }: { items: BarItem[] }) {
  const largest = Math.max(0, ...items.map((i) => i.value));
  return (
    <View style={styles.list}>
      {items.map(({ key, label, value, shown, spoken, latest }) => (
        <View key={key} accessible accessibilityLabel={`${label}: ${spoken}`} style={styles.item}>
          <View style={styles.words}>
            <Text variant="secondary">{label}</Text>
            <Text variant="secondary" style={styles.amount}>
              {shown}
            </Text>
          </View>
          {value > 0 && largest > 0 ? (
            <View
              testID={`bar-${key}`}
              style={[styles.bar, latest && styles.barLatest, { width: `${(value / largest) * 100}%` }]}
            />
          ) : null}
        </View>
      ))}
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
  barLatest: { backgroundColor: colors.bluePale, borderWidth: 1, borderColor: colors.blue },
});
