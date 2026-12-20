import { useState, type Ref } from 'react';
import { StyleSheet, TextInput, View, type TextInputInstance, type TextInputProps } from 'react-native';

import { Text } from './Text';
import { colors, focusRing, radii, space, TOUCH_TARGET, type as typeScale } from './tokens';

export type TextFieldProps = TextInputProps & {
  /** Visible label above the field; also the field's accessible name. */
  label: string;
  value: string;
  onChangeText: (text: string) => void;
  /** Error text below the field (polite). Screens that need an assertive error use InlineAlert. */
  error?: string;
  helper?: string;
  ref?: Ref<TextInputInstance>;
};

/** Label above, helper/error below (ui-reference). */
export function TextField({
  label,
  value,
  onChangeText,
  error,
  helper,
  ref,
  style,
  onFocus,
  onBlur,
  ...inputProps
}: TextFieldProps) {
  const [focused, setFocused] = useState(false);
  return (
    <View style={styles.wrap}>
      <Text variant="secondary" color="ink" importantForAccessibility="no" aria-hidden>
        {label}
      </Text>
      <TextInput
        ref={ref}
        accessibilityLabel={label}
        value={value}
        onChangeText={onChangeText}
        allowFontScaling
        placeholderTextColor={colors.muted}
        onFocus={(e) => {
          setFocused(true);
          onFocus?.(e);
        }}
        onBlur={(e) => {
          setFocused(false);
          onBlur?.(e);
        }}
        style={[
          styles.input,
          error ? styles.inputError : null,
          focused ? focusRing : null,
          style,
        ]}
        {...inputProps}
      />
      {error ? (
        <View accessibilityLiveRegion="polite" aria-live="polite" style={styles.row}>
          <Text variant="secondary" color="redInk" aria-hidden importantForAccessibility="no">
            ⚠
          </Text>
          <Text variant="secondary" color="redInk" style={styles.flex}>
            {error}
          </Text>
        </View>
      ) : helper ? (
        <Text variant="secondary" color="muted">
          {helper}
        </Text>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { gap: space.xs, alignSelf: 'stretch' },
  input: {
    ...typeScale.body,
    color: colors.ink,
    minHeight: Math.max(48, TOUCH_TARGET),
    borderWidth: 1,
    borderColor: colors.lineStrong,
    borderRadius: radii.control,
    backgroundColor: colors.surface,
    paddingHorizontal: space.md,
    paddingVertical: space.sm,
  },
  inputError: { borderColor: colors.red },
  row: { flexDirection: 'row', gap: space.xs, alignItems: 'flex-start' },
  flex: { flex: 1 },
});
