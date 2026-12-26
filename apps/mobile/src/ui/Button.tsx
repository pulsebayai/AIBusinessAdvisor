import { useState, type Ref } from 'react';
import { ActivityIndicator, Platform, Pressable, StyleSheet, View, type HostInstance } from 'react-native';

import { useReducedMotion } from './a11y';
import { Text } from './Text';
import { colors, focusRing, radii, space, TOUCH_TARGET } from './tokens';

export type ButtonProps = {
  label: string;
  onPress: () => void;
  variant: 'primary' | 'ghost';
  /** Spinner (static label only under reduce motion) + label kept + disabled. */
  loading?: boolean;
  disabled?: boolean;
  /** Spoken name when it differs from the visible label. */
  accessibilityLabel?: string;
  /** A choice among buttons: the current one (selected; `aria-pressed` on the web). */
  selected?: boolean;
  /** Opens or closes something below it (`aria-expanded` on the web). */
  expanded?: boolean;
  /** The pressable's host element, e.g. to move focus back to it. */
  ref?: Ref<HostInstance>;
};

/** Full-width button, height ≥ 48 (ui-reference "Buttons"). */
export function Button({
  label,
  onPress,
  variant,
  loading = false,
  disabled = false,
  accessibilityLabel,
  selected,
  expanded,
  ref,
}: ButtonProps) {
  const [focused, setFocused] = useState(false);
  // A11Y-8: with reduce motion on, the label alone (e.g. "Sending…") shows progress; no spinner.
  const reducedMotion = useReducedMotion();
  const inactive = disabled || loading;
  const primary = variant === 'primary';
  // react-native-web ignores accessibilityState, so the web gets the ARIA attributes too.
  const web: object =
    Platform.OS === 'web'
      ? {
          ...(selected === undefined ? {} : { 'aria-pressed': selected }),
          ...(expanded === undefined ? {} : { 'aria-expanded': expanded }),
        }
      : {};
  return (
    <Pressable
      ref={ref}
      accessibilityRole="button"
      accessibilityLabel={accessibilityLabel ?? label}
      accessibilityState={{ disabled: inactive, busy: loading, selected, expanded }}
      {...web}
      disabled={inactive}
      onPress={() => {
        if (!inactive) onPress();
      }}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
      style={({ pressed }) => [
        styles.base,
        primary ? styles.primary : styles.ghost,
        inactive && styles.inactive,
        pressed && !inactive && styles.pressed,
        focused && focusRing,
      ]}
    >
      <View style={styles.row}>
        {loading && !reducedMotion ? (
          <ActivityIndicator
            size="small"
            color={primary ? colors.surface : colors.blue}
            accessibilityElementsHidden
            importantForAccessibility="no-hide-descendants"
          />
        ) : null}
        <Text variant="cardTitle" color={primary ? 'surface' : 'blue'} style={styles.label}>
          {label}
        </Text>
      </View>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  base: {
    minHeight: 48,
    minWidth: TOUCH_TARGET,
    alignSelf: 'stretch',
    borderRadius: radii.control,
    paddingHorizontal: space.lg,
    paddingVertical: space.md,
    justifyContent: 'center',
    alignItems: 'center',
  },
  primary: { backgroundColor: colors.blue },
  ghost: { backgroundColor: colors.surface, borderWidth: 1, borderColor: colors.lineStrong },
  inactive: { opacity: 0.6 },
  pressed: { opacity: 0.85 },
  row: { flexDirection: 'row', alignItems: 'center', gap: space.sm, flexShrink: 1 },
  label: { textAlign: 'center', flexShrink: 1 },
});
