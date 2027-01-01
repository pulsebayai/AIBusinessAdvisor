import { router } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import type { TextInstance } from 'react-native';

import { copy } from '../../copy';
import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { BrandMark, Button, EmptyState, InlineAlert, ScreenContainer, Text, TextField } from '../../ui';
import { call, loadBusiness, RpcError } from '../connection/api';
import { isAdmin } from '../platform/api';
import { focusTitle, StepTitle } from '../platform/StepTitle';
import { NoBusinessScreen } from '../today/NoBusinessScreen';

const c = copy.invitation;
const CODE_LENGTH = 8;
const LOOK_AGAIN_MS = 30_000;

/** The server's answer for this person's own email; it names no company. */
type Invitation = 'none' | 'waiting' | 'ready' | 'ended';
type State = Invitation | 'loading' | 'error';

export async function loadInvitation(): Promise<Invitation> {
  const answer = await call('my_invitation');
  // Anything but a word is "nothing waiting": the server answers with one of four.
  return answer === 'waiting' || answer === 'ready' || answer === 'ended' ? answer : 'none';
}

/** Signed in without a business: the owner's access code when an invitation waits (09, AC-13), else "No business linked yet". */
export function InvitationScreen({ onBusiness }: { onBusiness: () => void }) {
  const { session, signOut } = useSession();
  const [state, setState] = useState<State>('loading');
  const [admin, setAdmin] = useState(false);
  const alive = useRef(true);
  const titleRef = useRef<TextInstance>(null);

  const load = useCallback(async () => {
    const [invitation, mayInvite] = await Promise.all([loadInvitation().catch(() => 'error' as const), isAdmin()]);
    if (!alive.current) return;
    setAdmin(mayInvite);
    setState(invitation);
  }, []);
  useEffect(() => {
    alive.current = true;
    void load();
    return () => {
      alive.current = false;
    };
  }, [load]);
  // The page changes under the reader here, so a screen reader is taken to the new title.
  useEffect(() => focusTitle(titleRef), [state]);
  // The notice is sent by a job every minute; the owner need not press anything.
  useEffect(() => {
    if (state !== 'waiting') return;
    const timer = setInterval(() => void loadInvitation().then((now) => alive.current && setState(now), () => undefined), LOOK_AGAIN_MS);
    return () => clearInterval(timer);
  }, [state]);

  if (state === 'none' && !admin) return <NoBusinessScreen />;
  const out = { label: copy.buttons.signOut, onPress: () => void signOut() };
  return (
    <ScreenContainer>
      <BrandMark size={48} />
      {state === 'loading' ? <Text color="muted">{copy.loading.generic}</Text> : null}
      {state === 'error' ? (
        <>
          <InlineAlert variant="error" message={c.loadFailed} />
          <Button variant="primary" label={copy.buttons.tryAgain} onPress={() => void load()} />
          <Button variant="ghost" {...out} />
        </>
      ) : null}
      {state === 'none' ? (
        <>
          <EmptyState titleRef={titleRef} title={copy.noBusiness.title} body={copy.noBusiness.body(session?.user.email ?? '')} action={out} />
          <Button variant="primary" label={copy.platform.title} onPress={() => router.push('/platform')} />
        </>
      ) : null}
      {state === 'waiting' ? (
        <>
          <EmptyState titleRef={titleRef} title={c.waitingTitle} body={c.waitingBody} action={out} />
          <Button variant="primary" label={c.checkAgain} onPress={() => void load()} />
        </>
      ) : null}
      {state === 'ended' ? <EmptyState titleRef={titleRef} title={c.endedTitle} body={c.endedBody} action={out} /> : null}
      {state === 'ready' ? (
        <>
          <StepTitle focus>{c.title}</StepTitle>
          <Text>{c.body(session?.user.email ?? '')}</Text>
          <CodeForm userId={session?.user.id} onRefused={setState} onBusiness={onBusiness} />
          <Button variant="ghost" {...out} />
        </>
      ) : null}
    </ScreenContainer>
  );
}

type CodeFormProps = { userId: string | undefined; onRefused: (now: Invitation) => void; onBusiness: () => void };

function CodeForm({ userId, onRefused, onBusiness }: CodeFormProps) {
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const sending = useRef(false);

  const submit = async () => {
    if (code.length !== CODE_LENGTH || sending.current) return;
    sending.current = true;
    setBusy(true);
    setProblem(null);
    try {
      const businessId = await call('claim_invitation', { p_code: code });
      if (typeof businessId === 'string') {
        // The one Today expects from now on: a business lost earlier would read as "no access".
        if (userId) await lastBusiness.set(userId, businessId).catch(() => undefined);
        // Consent is the owner's; a delegate starts on Today.
        const role = await loadBusiness().then((b) => b?.role, () => undefined);
        if (role === 'delegate') onBusiness();
        else router.replace('/consent');
        return;
      }
      // Every refusal looks the same; whether the invitation still waits says what to show.
      const now = await loadInvitation();
      if (now === 'none') onBusiness();
      else if (now === 'ready') setProblem(c.wrong);
      else onRefused(now);
    } catch (e) {
      setProblem(e instanceof RpcError ? c.failed : copy.errors.network);
    } finally {
      sending.current = false;
      setBusy(false);
    }
  };

  return (
    <>
      <TextField
        label={c.codeLabel}
        value={code}
        onChangeText={(t) => setCode(t.replace(/\D/g, '').slice(0, CODE_LENGTH))}
        keyboardType="number-pad"
        inputMode="numeric"
        autoComplete="off"
        autoCorrect={false}
        returnKeyType="done"
        onSubmitEditing={() => void submit()}
      />
      {problem ? <InlineAlert variant="error" message={problem} live="assertive" /> : null}
      <Button variant="primary" label={c.submit} loading={busy} onPress={() => void submit()} />
    </>
  );
}
