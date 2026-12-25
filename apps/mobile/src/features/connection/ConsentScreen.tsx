import type { ConsentText } from '@aiba/shared';
import { router } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { withTimeout } from '../../lib/net';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { authErrorView, classifyAuthError, unwrapAuth } from '../auth/authErrors';
import { EmailCodeForm, RESEND_SECONDS } from '../auth/EmailCodeForm';
import { giveConsent, loadBusiness, loadConsentText, RpcError, supportContact, type Business } from './api';

const c = copy.connection;
const OLD_VERSION = 'AIB53';
const NOT_REVIEWED = 'AIB54';
const FRESH_CODE_NEEDED = 'AIB56';

type Loaded = { business: Business; text: ConsentText };
type State =
  | { name: 'loading' | 'error' | 'preparing' }
  | ({ name: 'ready'; notice: 'updated' | 'failed' | null; sendError?: string } & Loaded)
  | ({ name: 'code'; email: string } & Loaded);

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
  const email = useSession().session?.user.email;
  const titleRef = useRef<TextInstance>(null);
  const [state, setState] = useState<State>({ name: 'loading' });
  const [saving, setSaving] = useState(false);
  const alive = useRef(true);
  const sending = useRef(false);
  const codeSentAt = useRef(-Infinity);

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

  // The page changes under the reader here, so a screen reader is taken to the new title.
  const askingCode = state.name === 'code';
  useEffect(() => {
    if (askingCode) titleRef.current?.focus();
  }, [askingCode]);

  /** The server wants a code entered in the last 10 minutes: email one and ask for it (spec A2). */
  const sendCode = async ({ business, text }: Loaded, address: string) => {
    let next: State = { name: 'code', email: address, business, text };
    try {
      // After "Go back" the last code still works, and the server sends no second one within a minute.
      if (Date.now() - codeSentAt.current >= RESEND_SECONDS * 1000) {
        await withTimeout(
          unwrapAuth(supabase.auth.signInWithOtp({ email: address, options: { shouldCreateUser: false } })),
        );
        codeSentAt.current = Date.now();
      }
    } catch (e) {
      const sendError = authErrorView(classifyAuthError(e), 'send').message;
      next = { name: 'ready', notice: null, sendError, business, text };
    }
    if (alive.current) setState(next);
  };

  const agree = async (loaded: Loaded, afterCode = false) => {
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
      else if (code === FRESH_CODE_NEEDED && email && !afterCode) await sendCode(loaded, email);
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
        title={state.name === 'ready' ? state.text.title : state.name === 'code' ? c.codeTitle : c.giveTitle}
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
          {state.sendError ? <InlineAlert variant="error" message={state.sendError} /> : null}
          <Button variant="primary" label={c.buttons.agree} loading={saving} onPress={() => void agree(state)} />
          <Button variant="ghost" label={c.buttons.notNow} onPress={goToday} disabled={saving} />
        </>
      ) : null}
      {state.name === 'code' ? (
        <>
          <Text>{c.codeSent(state.email)}</Text>
          <EmailCodeForm
            email={state.email}
            submitLabel={c.buttons.confirmAgree}
            autoSubmit={false}
            createUser={false}
            onVerified={() => agree(state, true)}
            saving={saving}
          />
          <Button
            variant="ghost"
            label={c.buttons.goBack}
            disabled={saving}
            onPress={() => setState({ name: 'ready', notice: null, business: state.business, text: state.text })}
          />
        </>
      ) : null}
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  text: { gap: space.lg },
  section: { gap: space.xs },
});
