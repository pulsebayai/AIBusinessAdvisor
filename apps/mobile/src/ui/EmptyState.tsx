import type { RefObject } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { titleFocusProps } from './a11y';

import { Button } from './Button';
import { Text } from './Text';
import { colors, radii, space } from './tokens';

export type EmptyStateProps = {
  title: string;
  body: string;
  /** Optional single action (ghost button). */
  action?: { label: string; onPress: () => void };
  /** The title; ScreenContainer focuses it on open (A4). */
  titleRef?: RefObject<TextInstance | null>;
};

export function EmptyState({ title, body, action, titleRef }: EmptyStateProps) {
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
      <Text
        ref={titleRef}
        variant="cardTitle"
        accessibilityRole="header"
        style={styles.center}
        {...titleFocusProps}
      >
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
