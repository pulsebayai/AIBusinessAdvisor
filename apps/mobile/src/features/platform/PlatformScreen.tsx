import { router } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, EmptyState, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { AccessLists } from './AccessLists';
import { authenticatorId, loadAccess, loadAdminState, type Access } from './api';
import { Cancelled, isNotAdmin, needsCode, type Guard } from './guard';
import { InviteFlow } from './InviteFlow';
import { StepTitle } from './StepTitle';
import { TotpForm } from './TotpForm';

const c = copy.platform;

type State = { name: 'loading' | 'error' | 'notAdmin' | 'noAuthenticator' | 'ready' } | { name: 'code'; factorId: string };
/** An action that waits for a newer code. */
type Asking = { factorId: string; done: () => void; cancel: () => void };

async function load(): Promise<State> {
  try {
    const { isAdmin, hasCode } = await loadAdminState();
    if (!isAdmin) return { name: 'notAdmin' };
    if (hasCode) return { name: 'ready' };
    const factorId = await authenticatorId();
    return factorId ? { name: 'code', factorId } : { name: 'noAuthenticator' };
  } catch {
    return { name: 'error' };
  }
}

/** The platform admins' page (09, AC-21). The server decides on every call who is an admin and how old the code is. */
export function PlatformScreen() {
  const goToday = useBackToToday();
  const titleRef = useRef<TextInstance>(null);
  const [state, setState] = useState<State>({ name: 'loading' });
  const [access, setAccess] = useState<Access | null>(null);
  const [accessFailed, setAccessFailed] = useState(false);
  const [asking, setAsking] = useState<Asking | null>(null);
  const alive = useRef(true);

  const reload = useCallback(async () => {
    try {
      const next = await loadAccess();
      if (!alive.current) return;
      setAccess(next);
      setAccessFailed(false);
    } catch (e) {
      if (!alive.current) return;
      if (isNotAdmin(e)) setState({ name: 'notAdmin' });
      else setAccessFailed(true);
    }
  }, []);
  const show = useCallback(
    (next: State) => {
      if (!alive.current) return;
      setState(next);
      if (next.name === 'ready') void reload();
    },
    [reload],
  );
  const open = () => void load().then(show);
  useEffect(() => {
    alive.current = true;
    void load().then(show);
    return () => {
      alive.current = false;
    };
  }, [show]);

  const ready = state.name === 'ready';

  const guard = useCallback<Guard>(async (run) => {
    try {
      return await run();
    } catch (e) {
      if (isNotAdmin(e) && alive.current) setState({ name: 'notAdmin' });
      if (!needsCode(e)) throw e;
      const factorId = await authenticatorId();
      if (!factorId) throw e;
      await new Promise<void>((resolve, reject) => setAsking({ factorId, done: resolve, cancel: () => reject(new Cancelled()) }));
      return await run();
    }
  }, []);

  if (state.name === 'notAdmin') {
    return (
      <ScreenContainer>
        <EmptyState title={c.notAvailableTitle} body={c.notAvailableBody} action={{ label: copy.buttons.backToToday, onPress: goToday }} />
      </ScreenContainer>
    );
  }
  const answer = (how: 'done' | 'cancel') => {
    asking?.[how]();
    setAsking(null);
  };
  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader title={c.title} titleRef={titleRef} onBack={goToday} />
      {state.name === 'loading' ? <Text color="muted">{copy.loading.generic}</Text> : null}
      {state.name === 'error' ? (
        <>
          <InlineAlert variant="error" message={c.loadFailed} />
          <Button variant="primary" label={copy.buttons.tryAgain} onPress={open} />
        </>
      ) : null}
      {state.name === 'noAuthenticator' ? (
        <>
          <Text>{c.needsAuthenticator}</Text>
          <Button variant="primary" label={c.setUpAuthenticator} onPress={() => router.push('/authenticator')} />
        </>
      ) : null}
      {state.name === 'code' ? (
        <>
          <StepTitle focus>{c.codeTitle}</StepTitle>
          <Text>{c.codeBody}</Text>
          <TotpForm factorId={state.factorId} onVerified={open} />
        </>
      ) : null}
      {ready && asking ? (
        <>
          <StepTitle focus>{c.codeTitle}</StepTitle>
          <Text>{c.freshBody}</Text>
          <TotpForm factorId={asking.factorId} onVerified={() => answer('done')} />
          <Button variant="ghost" label={c.cancel} onPress={() => answer('cancel')} />
        </>
      ) : null}
      {ready ? (
        // Kept while the code is asked for, so nothing typed is lost.
        <View style={asking ? styles.hidden : styles.page}>
          <InviteFlow guard={guard} onChanged={() => void reload()} />
          {accessFailed ? (
            <>
              <InlineAlert variant="error" message={c.loadFailed} />
              <Button variant="ghost" label={copy.buttons.tryAgain} onPress={() => void reload()} />
            </>
          ) : null}
          {access ? <AccessLists access={access} guard={guard} onChanged={reload} /> : null}
        </View>
      ) : null}
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  page: { gap: space.lg },
  hidden: { display: 'none' },
});
