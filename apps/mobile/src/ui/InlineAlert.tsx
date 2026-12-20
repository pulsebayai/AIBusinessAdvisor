import { StyleSheet, View } from 'react-native';

import { Text } from './Text';
import { colors, radii, space, type ColorToken } from './tokens';

export type InlineAlertProps = {
  variant: 'error' | 'success' | 'info';
  message: string;
  /** Live-region politeness. Default `polite`; `assertive` for E3/E4/C5 (A11Y-2). */
  live?: 'polite' | 'assertive';
};

const palette: Record<InlineAlertProps['variant'], { bg: ColorToken; fg: ColorToken; icon: string }> =
  {
    error: { bg: 'redPale', fg: 'redInk', icon: '⚠' },
    success: { bg: 'greenPale', fg: 'greenInk', icon: '✓' },
    info: { bg: 'bluePale', fg: 'ink', icon: 'ⓘ' },
  };

/** Pale background + ink text + leading icon; announced as a live region. */
export function InlineAlert({ variant, message, live = 'polite' }: InlineAlertProps) {
  const { bg, fg, icon } = palette[variant];
  return (
    <View
      accessibilityLiveRegion={live}
      aria-live={live}
      role={variant === 'error' ? 'alert' : 'status'}
      style={[styles.box, { backgroundColor: colors[bg] }]}
    >
      <Text
        variant="body"
        color={fg}
        aria-hidden
        importantForAccessibility="no"
        accessibilityElementsHidden
      >
        {icon}
      </Text>
      <Text variant="body" color={fg} style={styles.message}>
        {message}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  box: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: space.sm,
    borderRadius: radii.control,
    paddingHorizontal: space.md,
    paddingVertical: space.sm,
    alignSelf: 'stretch',
  },
  message: { flex: 1 },
});
