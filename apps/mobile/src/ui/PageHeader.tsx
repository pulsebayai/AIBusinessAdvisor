import type { RefObject } from 'react';
import { Pressable, StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../copy';
import { titleFocusProps } from './a11y';
import { FreshnessLine, type FreshnessLineProps } from './FreshnessLine';
import { Text } from './Text';
import { colors, radii, space, TOUCH_TARGET } from './tokens';

export type PageHeaderProps = {
  title: string;
  /** Pass the same ref to ScreenContainer: the title gets focus on open. */
  titleRef?: RefObject<TextInstance | null>;
  freshness?: FreshnessLineProps;
  /** Use `useBackToToday()`. */
  onBack: () => void;
};

/** Header of every page other than Today: back, title, and an optional freshness line. */
export function PageHeader({ title, titleRef, freshness, onBack }: PageHeaderProps) {
  return (
    <View style={styles.header}>
      <View style={styles.row}>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel={copy.buttons.backToToday}
          onPress={onBack}
          style={styles.back}
        >
          <Text variant="screenTitle" aria-hidden importantForAccessibility="no">
            ←
          </Text>
        </Pressable>
        <Text
          ref={titleRef}
          variant="cardTitle"
          accessibilityRole="header"
          style={styles.title}
          {...titleFocusProps}
        >
          {title}
        </Text>
      </View>
      {freshness ? <FreshnessLine {...freshness} /> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  header: {
    backgroundColor: colors.surface,
    borderBottomWidth: 1,
    borderBottomColor: colors.line,
    padding: space.lg,
    gap: space.sm,
  },
  row: { flexDirection: 'row', alignItems: 'center', gap: space.md },
  back: {
    width: TOUCH_TARGET,
    height: TOUCH_TARGET,
    borderRadius: radii.control,
    alignItems: 'center',
    justifyContent: 'center',
  },
  title: { flex: 1 },
});
