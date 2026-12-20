import { StyleSheet, View } from 'react-native';

import { Button } from './Button';
import { Text } from './Text';
import { colors, radii, space } from './tokens';

export type EmptyStateProps = {
  title: string;
  body: string;
  /** Optional single action (ghost button). */
  action?: { label: string; onPress: () => void };
};

export function EmptyState({ title, body, action }: EmptyStateProps) {
  return (
    <View style={styles.box}>
      <Text
        variant="screenTitle"
        color="muted"
        aria-hidden
        importantForAccessibility="no"
        accessibilityElementsHidden
      >
        ○
      </Text>
      <Text variant="cardTitle" accessibilityRole="header" style={styles.center}>
        {title}
      </Text>
      <Text variant="body" color="muted" style={styles.center}>
        {body}
      </Text>
      {action ? <Button variant="ghost" label={action.label} onPress={action.onPress} /> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  box: {
    backgroundColor: colors.surface,
    borderWidth: 1,
    borderStyle: 'dashed',
    borderColor: colors.line,
    borderRadius: radii.card,
    padding: space.xl,
    alignItems: 'center',
    gap: space.sm,
  },
  center: { textAlign: 'center' },
});
