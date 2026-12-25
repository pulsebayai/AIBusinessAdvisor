import type { ConsentText } from '@aiba/shared';
import { router } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { giveConsent, loadBusiness, loadConsentText, RpcError, supportContact, type Business } from './api';

const c = copy.connection;
const OLD_VERSION = 'AIB53';
const NOT_REVIEWED = 'AIB54';

type Loaded = { business: Business; text: ConsentText };
type State =
  | { name: 'loading' | 'error' | 'preparing' }
  | ({ name: 'ready'; notice: 'updated' | 'failed' | null } & Loaded);

/** What to show, or where to go when there is nothing to decide here. */
async function load(notice: 'updated' | null): Promise<State | { goTo: '/' | '/data-connection' }> {
  try {
    const business = await loadBusiness();
    if (!business) return { goTo: '/' };
    const { linked, canManage, consentState, canGive } = business.connection;
    if (!linked || !canManage || consentState === 'given') return { goTo: '/data-connection' };
    if (!canGive || !supportContact()) return { name: 'preparing' };
    return { name: 'ready', notice, business, text: await loadConsentText() };
  } catch {
    return { name: 'error' };
  }
}

/** The consent wording, exactly as the server holds it, and the owner's decision. */
export function ConsentScreen() {
  const goToday = useBackToToday();
  const titleRef = useRef<TextInstance>(null);
  const [state, setState] = useState<State>({ name: 'loading' });
  const [saving, setSaving] = useState(false);
  const alive = useRef(true);
  const sending = useRef(false);

  const show = useCallback((next: Awaited<ReturnType<typeof load>>) => {
    if (!alive.current) return;
    if ('goTo' in next) router.replace(next.goTo);
    else setState(next);
  }, []);

  useEffect(() => {
    alive.current = true;
    void load(null).then(show);
    return () => {
      alive.current = false;
    };
  }, [show]);

  const agree = async (loaded: Loaded) => {
    if (sending.current) return; // two taps before the button is disabled
    sending.current = true;
    setSaving(true);
    try {
      await giveConsent(loaded.business.id, loaded.text.version);
      if (alive.current) router.replace({ pathname: '/data-connection', params: { agreed: '1' } });
    } catch (e) {
      const code = e instanceof RpcError ? e.code : undefined;
      if (!alive.current) return;
      if (code === OLD_VERSION) show(await load('updated'));
      else if (code === NOT_REVIEWED) setState({ name: 'preparing' });
      else setState({ name: 'ready', notice: 'failed', business: loaded.business, text: loaded.text });
    } finally {
      sending.current = false;
      if (alive.current) setSaving(false);
    }
  };

  const fill = (text: string, business: string) =>
    text.replaceAll('{business}', () => business).replaceAll('{contact}', () => supportContact());

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader
        title={state.name === 'ready' ? state.text.title : c.giveTitle}
        titleRef={titleRef}
        onBack={goToday}
      />
      {state.name === 'loading' ? (
        <View accessibilityState={{ busy: true }}>
          <Text color="muted">{copy.loading.generic}</Text>
        </View>
      ) : null}
      {state.name === 'error' ? (
        <>
          <InlineAlert variant="error" message={c.loadFailed} />
          <Button
            variant="primary"
            label={copy.buttons.tryAgain}
            onPress={() => {
              setState({ name: 'loading' });
              void load(null).then(show);
            }}
          />
        </>
      ) : null}
      {state.name === 'preparing' ? <Text>{c.preparing}</Text> : null}
      {state.name === 'ready' ? (
        <>
          {state.notice === 'updated' ? <InlineAlert variant="info" message={c.textUpdated} /> : null}
          <Card style={styles.text}>
            {state.text.sections.map((section) => (
              <View key={section.heading} style={styles.section}>
                <Text variant="cardTitle" accessibilityRole="header">
                  {section.heading}
                </Text>
                <Text>{fill(section.text, state.business.name)}</Text>
              </View>
            ))}
          </Card>
          {state.notice === 'failed' ? <InlineAlert variant="error" message={c.saveFailed} /> : null}
          <Button variant="primary" label={c.buttons.agree} loading={saving} onPress={() => void agree(state)} />
          <Button variant="ghost" label={c.buttons.notNow} onPress={goToday} disabled={saving} />
        </>
      ) : null}
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  text: { gap: space.lg },
  section: { gap: space.xs },
});
