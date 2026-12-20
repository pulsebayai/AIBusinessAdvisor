import type { Ref } from 'react';
import { Text as RNText, type TextInstance, type TextProps as RNTextProps } from 'react-native';

import { colors, type ColorToken, type TypeRole, type as typeScale } from './tokens';

export type TextProps = RNTextProps & {
  /** Type-scale role (ui-reference). Default `body`. */
  variant?: TypeRole;
  /** Colour token. Default `ink`. */
  color?: ColorToken;
  ref?: Ref<TextInstance>;
};

/** Text in the app's type scale. Font scaling stays on (never locked). */
export function Text({ variant = 'body', color = 'ink', style, ref, ...rest }: TextProps) {
  return (
    <RNText
      ref={ref}
      allowFontScaling
      style={[typeScale[variant], { color: colors[color] }, style]}
      {...rest}
    />
  );
}
