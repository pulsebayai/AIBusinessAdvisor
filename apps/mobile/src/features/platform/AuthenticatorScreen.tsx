import { useCallback, useEffect, useRef, useState } from 'react';
import { Image, Linking, Platform, StyleSheet, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { authenticatorId, startAuthenticator, type Enrolment } from './api';
import { TotpForm } from './TotpForm';

const c = copy.authenticator;
const inGroups = (key: string) => key.replace(/(.{4})(?=.)/g, '$1 ');

type State = { name: 'loading' | 'error' | 'intro' | 'done' } | { name: 'enrol'; enrolment: Enrolment };

/**
 * Setting up an authenticator app (09). Open to everyone signed in and not in the menu: a new admin sets it up before
 * being made one (`scripts/admin/platform-admin.sql`). By itself it gives no right to anything.
 */
export function AuthenticatorScreen() {
  const goToday = useBackToToday();
  const titleRef = useRef<TextInstance>(null);
  const [state, setState] = useState<State>({ name: 'loading' });
  const [starting, setStarting] = useState(false);
  const [failed, setFailed] = useState<string | null>(null);
  const alive = useRef(true);

  const load = useCallback(async () => {
    let next: State;
    try {
      next = { name: (await authenticatorId()) ? 'done' : 'intro' };
    } catch {
      next = { name: 'error' };
    }
    if (alive.current) setState(next);
  }, []);
  useEffect(() => {
    alive.current = true;
    void load();
    return () => {
      alive.current = false;
    };
  }, [load]);

  const start = async () => {
    setStarting(true);
    setFailed(null);
    try {
      const enrolment = await startAuthenticator();
      if (alive.current) setState({ name: 'enrol', enrolment });
    } catch {
      if (alive.current) setFailed(c.startFailed);
    } finally {
      if (alive.current) setStarting(false);
    }
  };

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader title={c.title} titleRef={titleRef} onBack={goToday} />
      {state.name === 'loading' ? <Text color="muted">{copy.loading.generic}</Text> : null}
      {state.name === 'error' ? (
        <>
          <InlineAlert variant="error" message={copy.platform.loadFailed} />
          <Button variant="primary" label={copy.buttons.tryAgain} onPress={() => void load()} />
        </>
      ) : null}
      {failed ? <InlineAlert variant="error" message={failed} /> : null}
      {state.name === 'intro' ? (
        <>
          <Text>{c.intro}</Text>
          <Text>{c.apps}</Text>
          <Button variant="primary" label={c.start} loading={starting} onPress={() => void start()} />
        </>
      ) : null}
      {state.name === 'enrol' ? (
        <>
          <Card style={styles.card}>
            {Platform.OS === 'web' ? (
              <>
                <Text>{c.scan}</Text>
                <Image source={{ uri: state.enrolment.picture }} style={styles.picture} accessibilityLabel={c.qr} />
              </>
            ) : (
              <Button
                variant="ghost"
                label={c.open}
                onPress={() => void Linking.openURL(state.enrolment.uri).catch(() => setFailed(c.openFailed))}
              />
            )}
            <Text>{c.keyIntro}</Text>
            <Text variant="cardTitle" selectable>
              {inGroups(state.enrolment.secret)}
            </Text>
          </Card>
          <Text>{c.thenCode}</Text>
          <TotpForm
            factorId={state.enrolment.factorId}
            onVerified={() => {
              setFailed(null);
              setState({ name: 'done' });
            }}
          />
        </>
      ) : null}
      {state.name === 'done' ? (
        <>
          <InlineAlert variant="success" message={c.done} />
          <Text>{c.lost}</Text>
        </>
      ) : null}
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.md },
  picture: { width: 200, height: 200, alignSelf: 'center' },
});
