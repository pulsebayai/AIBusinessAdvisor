import { StyleSheet, View } from 'react-native';

import { Text } from './Text';
import { space, type ColorToken } from './tokens';

export type FreshnessLineProps = {
  state: 'synced' | 'stale' | 'never';
  text: string;
};

const look: Record<FreshnessLineProps['state'], { icon: string; color: ColorToken }> = {
  synced: { icon: '✓', color: 'greenInk' },
  stale: { icon: '◷', color: 'amber' },
  never: { icon: '○', color: 'muted' },
};

/** Icon + text, never a coloured dot alone. Read as "Data status: {text}". */
export function FreshnessLine({ state, text }: FreshnessLineProps) {
  const { icon, color } = look[state];
  return (
    <View accessible accessibilityLabel={`Data status: ${text}`} style={styles.row}>
      <Text variant="secondary" color={color} aria-hidden importantForAccessibility="no">
        {icon}
      </Text>
      <Text variant="secondary" color={color} style={styles.text}>
        {text}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'flex-start', gap: space.xs },
  text: { flex: 1 },
});
