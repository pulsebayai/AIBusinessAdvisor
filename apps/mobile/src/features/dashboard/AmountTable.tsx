import { formatRupees } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { Text, colors, space } from '../../ui';

export type AmountRow = { label: string; value: number; isTotal?: boolean };

/** Rows of a label and exact rupees; each row is read out as one item. */
export function AmountTable({ rows }: { rows: AmountRow[] }) {
  return (
    <View>
      {rows.map(({ label, value, isTotal }) => {
        const { exact } = formatRupees(value);
        const variant = isTotal ? 'cardTitle' : 'body';
        return (
          <View key={label} accessible accessibilityLabel={`${label}: ${exact}`} style={styles.row}>
            <Text variant={variant}>{label}</Text>
            <Text variant={variant} style={styles.amount}>
              {exact}
            </Text>
          </View>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  row: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    justifyContent: 'space-between',
    columnGap: space.md,
    paddingVertical: space.sm,
    borderBottomWidth: 1,
    borderBottomColor: colors.line,
  },
  amount: { fontVariant: ['tabular-nums'], marginLeft: 'auto' },
});
