import { Modal, StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, InlineAlert, Text, colors, radii, space } from '../../ui';

export type WithdrawSheetProps = {
  open: boolean;
  business: string;
  contact: string;
  saving: boolean;
  failed: boolean;
  onKeep: () => void;
  onWithdraw: () => void;
};

/** The one confirmation before consent is withdrawn. "Keep my data" comes first. */
export function WithdrawSheet({ open, business, contact, saving, failed, onKeep, onWithdraw }: WithdrawSheetProps) {
  return (
    <Modal visible={open} transparent animationType="none" onRequestClose={onKeep}>
      <View style={styles.backdrop} />
      <View accessibilityViewIsModal style={styles.sheet}>
        <Text variant="cardTitle" accessibilityRole="header">
          {copy.connection.withdrawTitle(business)}
        </Text>
        <Text>{copy.connection.withdrawBody}</Text>
        <Text>{copy.connection.withdrawConnector(contact)}</Text>
        {failed ? <InlineAlert variant="error" message={copy.connection.saveFailed} /> : null}
        <Button variant="primary" label={copy.connection.buttons.keep} onPress={onKeep} disabled={saving} />
        <Button
          variant="ghost"
          label={copy.connection.buttons.confirmWithdraw}
          onPress={onWithdraw}
          loading={saving}
        />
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
