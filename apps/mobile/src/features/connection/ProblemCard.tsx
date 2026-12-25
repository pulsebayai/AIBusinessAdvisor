import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Card, Chip, Text, space, type ChipVariant } from '../../ui';
import type { ProblemCardData, ProblemOwner } from './problems';

const CHIP: Record<ProblemOwner, ChipVariant> = { owner: 'watch', ask: 'info', us: 'neutral', wait: 'neutral' };

/** One thing to fix: who acts, what is wrong, why it matters, the next step, and the names. */
export function ProblemCard({ card }: { card: ProblemCardData }) {
  return (
    <Card style={styles.card}>
      <Chip variant={CHIP[card.who]} label={copy.connection.who[card.who]} />
      <Text variant="cardTitle" accessibilityRole="header">
        {card.title}
      </Text>
      <Text>{card.body}</Text>
      <Text>{card.step}</Text>
      {card.names.length > 0 ? (
        <View style={styles.names}>
          {card.names.map((name, i) => (
            <Text key={`${i}-${name}`} variant="secondary">
              {name}
            </Text>
          ))}
          {card.more > 0 ? (
            <Text variant="secondary" color="muted">
              {copy.connection.more(card.more)}
            </Text>
          ) : null}
        </View>
      ) : null}
    </Card>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.sm },
  names: { gap: space.xs, paddingLeft: space.md },
});
