import { StyleSheet, View } from 'react-native';

import { Text } from './Text';
import { colors, radii, space, type ColorToken } from './tokens';

export type ChipVariant = 'neutral' | 'info' | 'good' | 'watch' | 'act';

export type ChipProps = {
  /** Always carries the meaning; colour only repeats it. */
  label: string;
  variant: ChipVariant;
};

const palette: Record<ChipVariant, { bg: ColorToken; fg: ColorToken }> = {
  neutral: { bg: 'chipGrey', fg: 'muted' },
  info: { bg: 'bluePale', fg: 'blue' },
  good: { bg: 'greenPale', fg: 'greenInk' },
  watch: { bg: 'amberPale', fg: 'amber' },
  act: { bg: 'redPale', fg: 'red' },
};

export function Chip({ label, variant }: ChipProps) {
  const { bg, fg } = palette[variant];
  return (
    <View style={[styles.chip, { backgroundColor: colors[bg] }]}>
      <Text variant="chip" color={fg}>
        {label}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  chip: {
    alignSelf: 'flex-start',
    borderRadius: radii.chip,
    paddingHorizontal: space.md,
    paddingVertical: space.xs,
  },
});
