import type { RefObject } from 'react';
import { Pressable, StyleSheet, View, type TextInstance } from 'react-native';

import { titleFocusProps } from './a11y';

import { Chip } from './Chip';
import { FreshnessLine, type FreshnessLineProps } from './FreshnessLine';
import { Text } from './Text';
import { colors, radii, space, TOUCH_TARGET } from './tokens';

export const APP_NAME = 'AI Business Advisor';

/** Brand mark: ₹ in a blue square. Spoken as the app name. */
export function BrandMark({ size = 32 }: { size?: number }) {
  return (
    <View
      accessible
      accessibilityRole="image"
      accessibilityLabel={APP_NAME}
      style={[styles.mark, { width: size, height: size }]}
    >
      <Text variant="cardTitle" color="surface" aria-hidden importantForAccessibility="no">
        ₹
      </Text>
    </View>
  );
}

export type AppHeaderProps = {
  /** Omitted while loading or on error: the header shows only the brand. */
  businessName?: string;
  sectorLabel?: string;
  freshness?: FreshnessLineProps;
  onMenu: () => void;
  /** The header title (business name or brand); ScreenContainer focuses it on open (A4). */
  titleRef?: RefObject<TextInstance | null>;
};

/** Row 1: brand + business name + ☰. Row 2: sector chip. Row 3: freshness line. */
export function AppHeader({
  businessName,
  sectorLabel,
  freshness,
  onMenu,
  titleRef,
}: AppHeaderProps) {
  return (
    <View style={styles.header}>
      <View style={styles.row}>
        <BrandMark />
        <Text
          ref={titleRef}
          variant="cardTitle"
          accessibilityRole="header"
          style={styles.name}
          {...titleFocusProps}
        >
          {businessName ?? APP_NAME}
        </Text>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel="Menu"
          onPress={onMenu}
          style={styles.menu}
        >
          <Text variant="screenTitle" aria-hidden importantForAccessibility="no">
            ☰
          </Text>
        </Pressable>
      </View>
      {sectorLabel ? <Chip variant="neutral" label={sectorLabel} /> : null}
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
  mark: {
    backgroundColor: colors.blue,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  name: { flex: 1 },
  menu: {
    width: TOUCH_TARGET,
    height: TOUCH_TARGET,
    borderRadius: radii.control,
    alignItems: 'center',
    justifyContent: 'center',
  },
});
