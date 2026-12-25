import { BUSINESS_TYPES, type BusinessType as Type, type VitalDetail } from '@aiba/shared';
import { useEffect, useRef, useState } from 'react';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, InlineAlert, Text, space } from '../../ui';
import { supabase } from '../../lib/supabase';
import { settle } from './useVital';

const page = copy.health.page;

export type BusinessTypeProps = { detail: VitalDetail; businessId: string; onChanged: () => Promise<boolean> };

type Notice = 'failed' | 'notReloaded' | 'changed' | null;

/**
 * Which businesses the range compares with (spec D1, AC-14). Only the owner may change it; a choice is saved at once
 * and the page loads again, so the new range shows. The choices stay disabled until the new answer has arrived; if
 * the save went through but the page could not load again, it says so, with "Try again". A good change is announced
 * politely. It only chooses the range: no rating reads it.
 */
export function BusinessType({ detail, businessId, onChanged }: BusinessTypeProps) {
  const [open, setOpen] = useState(false);
  /** Saving, or saved and waiting for the new answer. */
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(false);
  const [notice, setNotice] = useState<Notice>(null);
  const sending = useRef(false);
  const alive = useRef(true);
  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
    };
  }, []);

  /** Loads the page again after a good save; the choices open again only once the new answer is there. */
  const loadNew = async () => {
    setLoading(true);
    const good = await onChanged();
    if (!alive.current) return;
    setLoading(false);
    if (good) {
      sending.current = false;
      setBusy(false);
      setOpen(false);
      setNotice('changed');
    } else {
      setNotice('notReloaded');
    }
  };

  const choose = async (type: Type) => {
    if (sending.current) return;
    if (type === detail.businessType) {
      setOpen(false);
      return;
    }
    sending.current = true;
    setBusy(true);
    setNotice(null);
    let ok = false;
    try {
      ok = (await settle(supabase.rpc('set_business_type', { p_business_id: businessId, p_type: type }))).code === null;
    } catch {
      ok = false;
    }
    if (!alive.current) return;
    if (ok) {
      await loadNew();
      return;
    }
    sending.current = false;
    setBusy(false);
    setNotice('failed');
  };

  return (
    <View style={styles.block}>
      <Text>{page.compared[detail.businessType]}</Text>
      {detail.mayChangeType ? (
        <Button
          variant="ghost"
          label={page.change}
          onPress={() => setOpen((o) => !o)}
          disabled={busy}
          expanded={open}
        />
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
              disabled={busy}
              selected={type === detail.businessType}
            />
          ))}
        </View>
      ) : null}
      {notice === 'failed' ? <InlineAlert variant="error" message={page.saveFailed} /> : null}
      {notice === 'notReloaded' ? <InlineAlert variant="error" message={page.savedNotReloaded} /> : null}
      <View accessibilityLiveRegion="polite" aria-live="polite">
        {notice === 'changed' ? <Text>{page.typeChanged}</Text> : null}
      </View>
      {notice === 'notReloaded' ? (
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={() => void loadNew()} loading={loading} />
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  block: { gap: space.sm },
});
