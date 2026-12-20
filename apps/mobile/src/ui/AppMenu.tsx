import { Modal, Pressable, StyleSheet, View } from 'react-native';

import { Text } from './Text';
import { colors, radii, space, TOUCH_TARGET } from './tokens';

export type AppMenuItem = {
  label: string;
  helper: string;
  onPress: () => void;
  disabled?: boolean;
};

export type AppMenuProps = {
  open: boolean;
  /** Called on backdrop tap, Android back and Esc (web). */
  onClose: () => void;
  items: AppMenuItem[];
};

/** Sheet of items, each with a label + one-line helper (ui-reference "Menu"). */
export function AppMenu({ open, onClose, items }: AppMenuProps) {
  return (
    <Modal visible={open} transparent animationType="none" onRequestClose={onClose}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel="Close menu"
        onPress={onClose}
        style={styles.backdrop}
      />
      <View accessibilityViewIsModal style={styles.sheet}>
        {items.map((item) => (
          <Pressable
            key={item.label}
            accessibilityRole="button"
            accessibilityLabel={item.label}
            accessibilityHint={item.helper}
            accessibilityState={{ disabled: !!item.disabled }}
            disabled={item.disabled}
            onPress={() => {
              if (!item.disabled) item.onPress();
            }}
            style={[styles.item, item.disabled && styles.disabled]}
          >
            <Text variant="cardTitle">{item.label}</Text>
            <Text variant="secondary" color="muted">
              {item.helper}
            </Text>
          </Pressable>
        ))}
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(20, 36, 58, 0.4)' },
  sheet: {
    backgroundColor: colors.surface,
    borderTopLeftRadius: radii.card,
    borderTopRightRadius: radii.card,
    padding: space.lg,
    gap: space.sm,
  },
  item: {
    minHeight: TOUCH_TARGET,
    paddingVertical: space.md,
    paddingHorizontal: space.sm,
    borderRadius: radii.control,
    gap: space.xs,
  },
  disabled: { opacity: 0.6 },
});
