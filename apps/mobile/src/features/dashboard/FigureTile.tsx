import { comparisonText, formatRupees, type Figure } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { Card, Text, space } from '../../ui';

export type FigureTileProps = {
  label: string;
  figure: Figure;
  /** A further line, e.g. the margin under gross profit. */
  detail?: string;
  note?: string;
};

/** One rupee figure: short and exact, with its comparison, or the reason it is hidden. Read out as one item. */
export function FigureTile({ label, figure, detail, note }: FigureTileProps) {
  if (figure.status === 'hidden') {
    return (
      <Card>
        <View accessible accessibilityLabel={`${label}: ${figure.text}`} style={styles.stack}>
          <Text variant="secondary" color="muted">
            {label}
          </Text>
          <Text>{figure.text}</Text>
        </View>
      </Card>
    );
  }
  const { short, exact } = formatRupees(figure.value);
  const change = comparisonText(figure.value, figure.comparison, 'inr');
  const spoken = [`${label}: ${exact}`, change, detail, note].filter(Boolean).join('. ');
  return (
    <Card>
      <View accessible accessibilityLabel={spoken} style={styles.stack}>
        <Text variant="secondary" color="muted">
          {label}
        </Text>
        <View style={styles.amounts}>
          <Text variant="hero">{short}</Text>
          {short === exact ? null : (
            <Text variant="secondary" color="muted">
              {exact}
            </Text>
          )}
        </View>
        <Text variant="secondary">{change}</Text>
        {detail ? <Text variant="secondary">{detail}</Text> : null}
        {note ? (
          <Text variant="secondary" color="muted">
            {note}
          </Text>
        ) : null}
      </View>
    </Card>
  );
}

const styles = StyleSheet.create({
  stack: { gap: space.xs },
  amounts: { flexDirection: 'row', flexWrap: 'wrap', alignItems: 'baseline', columnGap: space.sm },
});
