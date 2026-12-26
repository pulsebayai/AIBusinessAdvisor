import { Modal, StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, Text, colors, radii, space } from '../../ui';
import type { DismissReason } from './useActions';

const text = copy.actions;
const REASONS: DismissReason[] = ['already_handled', 'not_relevant', 'figure_looks_wrong'];

export type DismissSheetProps = {
  /** The card's title; null when closed. */
  title: string | null;
  onChoose: (reason: DismissReason) => void;
  onCancel: () => void;
  /** Called once the sheet has gone (web; iOS also calls it). */
  onClosed?: () => void;
};

/** Dismiss a card: three reasons, none chosen beforehand, and Cancel. One tap on a reason saves it (AC-8). */
export function DismissSheet({ title, onChoose, onCancel, onClosed }: DismissSheetProps) {
  return (
    <Modal visible={title !== null} transparent animationType="none" onRequestClose={onCancel} onDismiss={onClosed}>
      <View style={styles.backdrop} />
      <View accessibilityViewIsModal style={styles.sheet}>
        <Text variant="cardTitle" accessibilityRole="header">
          {title}
        </Text>
        {REASONS.map((r) => (
          <Button key={r} variant="ghost" label={text.reasons[r]} onPress={() => onChoose(r)} />
        ))}
        <Button variant="primary" label={text.cancel} onPress={onCancel} />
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
    gap: space.md,
  },
});
