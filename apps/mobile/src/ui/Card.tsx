import type { ReactNode } from 'react';
import { StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native';

import { cardShadow, colors, radii, space } from './tokens';

export type CardProps = {
  children: ReactNode;
  style?: StyleProp<ViewStyle>;
};

/** Surface, 1px line, radius 16, padding 16. */
export function Card({ children, style }: CardProps) {
  return <View style={[styles.card, style]}>{children}</View>;
}

const styles = StyleSheet.create({
  card: {
    backgroundColor: colors.surface,
    borderWidth: 1,
    borderColor: colors.line,
    borderRadius: radii.card,
    padding: space.lg,
    ...cardShadow,
  },
});
