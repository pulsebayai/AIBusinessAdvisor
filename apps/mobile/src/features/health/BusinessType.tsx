import { BUSINESS_TYPES, type BusinessType as Type, type VitalDetail } from '@aiba/shared';
import { useEffect, useRef, useState } from 'react';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, InlineAlert, Text, space } from '../../ui';
import { vitalRpc } from './useVital';

const page = copy.health.page;

export type BusinessTypeProps = { detail: VitalDetail; businessId: string; onChanged: () => Promise<void> };

/**
 * Which businesses the range compares with (spec D1, AC-14). Only the owner may change it; a choice is saved at once
 * and the page loads again, so the new range shows. It only chooses the range: no rating reads it.
 */
export function BusinessType({ detail, businessId, onChanged }: BusinessTypeProps) {
  const [open, setOpen] = useState(false);
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  const sending = useRef(false);
  const alive = useRef(true);
  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
    };
  }, []);

  const choose = async (type: Type) => {
    if (sending.current) return;
    if (type === detail.businessType) {
      setOpen(false);
      return;
    }
    sending.current = true;
    setSaving(true);
    let ok = false;
    try {
      ok = (await vitalRpc('set_business_type', { p_business_id: businessId, p_type: type })).code === null;
      if (ok) await onChanged();
    } catch {
      ok = false;
    } finally {
      sending.current = false;
      if (alive.current) {
        setSaving(false);
        setFailed(!ok);
        if (ok) setOpen(false);
      }
    }
  };

  return (
    <View style={styles.block}>
      <Text>{page.compared[detail.businessType]}</Text>
      {detail.mayChangeType ? (
        <Button variant="ghost" label={page.change} onPress={() => setOpen((o) => !o)} disabled={saving} />
      ) : null}
      {detail.mayChangeType && open ? (
        <View style={styles.block}>
          <Text variant="secondary">{page.chooseType}</Text>
          {BUSINESS_TYPES.map((type) => (
            <Button
              key={type}
              variant={type === detail.businessType ? 'primary' : 'ghost'}
              label={page.types[type]}
              onPress={() => void choose(type)}
              disabled={saving}
            />
          ))}
        </View>
      ) : null}
      {failed ? <InlineAlert variant="error" message={page.saveFailed} /> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  block: { gap: space.sm },
});
