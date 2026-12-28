import { useRef, useState } from 'react';
import { StyleSheet } from 'react-native';

import { copy } from '../../copy';
import { withTimeout } from '../../lib/net';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { Button, Card, InlineAlert, Text, TextField, space } from '../../ui';
import { authErrorView, classifyAuthError, unwrapAuth } from '../auth/authErrors';
import { EmailCodeForm, RESEND_SECONDS } from '../auth/EmailCodeForm';
import { RpcError } from '../connection/api';
import { StepTitle } from '../platform/StepTitle';
import { addPerson, type People } from './api';

const c = copy.people;
const EMAIL = /^[^\s@<>"(),;:\\]+@[a-z0-9-]+(\.[a-z0-9-]+)+$/;
const FRESH_CODE_NEEDED = 'AIB83';

type Step = { name: 'form' } | { name: 'confirm'; myEmail: string } | { name: 'code'; code: string };

/** What to tell the person about a call that failed. */
export const problemText = (e: unknown): string => (e instanceof RpcError && c.problems[e.code ?? '']) || c.unconfirmed;

/** Email of the new person, the owner's or delegate's own emailed code when the last one is old, and the access code once. */
export function AddPerson({ people, onChanged }: { people: People; onChanged: () => Promise<void> }) {
  const myEmail = useSession().session?.user.email;
  const [step, setStep] = useState<Step>({ name: 'form' });
  const [email, setEmail] = useState('');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const working = useRef(false);
  const codeSentAt = useRef(-Infinity);
  const cleanEmail = email.trim().toLowerCase();

  const askCode = async (address: string) => {
    try {
      // After "Go back" the last code still works, and the server sends no second one within a minute.
      if (Date.now() - codeSentAt.current >= RESEND_SECONDS * 1000) {
        await withTimeout(unwrapAuth(supabase.auth.signInWithOtp({ email: address, options: { shouldCreateUser: false } })));
        codeSentAt.current = Date.now();
      }
      setStep({ name: 'confirm', myEmail: address });
    } catch (e) {
      setProblem(authErrorView(classifyAuthError(e), 'send').message);
    }
  };

  const submit = async (afterCode = false) => {
    if (working.current) return;
    if (!EMAIL.test(cleanEmail)) {
      setProblem(c.invalidEmail);
      return;
    }
    working.current = true;
    setBusy(true);
    setProblem(null);
    try {
      setStep({ name: 'code', code: await addPerson(people.businessId, cleanEmail) });
      await onChanged();
    } catch (e) {
      if (e instanceof RpcError && e.code === FRESH_CODE_NEEDED && myEmail && !afterCode) {
        await askCode(myEmail);
      } else {
        setProblem(problemText(e));
        setStep({ name: 'form' });
        await onChanged();
      }
    } finally {
      working.current = false;
      setBusy(false);
    }
  };

  const back = () => {
    setProblem(null);
    setStep({ name: 'form' });
  };

  return (
    <Card style={styles.card}>
      {step.name === 'form' ? (
        <>
          <StepTitle>{c.addTitle}</StepTitle>
          <Text>{c.addBody}</Text>
          {people.canAdd ? (
            <>
              {people.isOwner ? null : <Text>{c.addNotice}</Text>}
              <TextField
                label={c.emailLabel}
                helper={c.emailHelper}
                value={email}
                onChangeText={setEmail}
                keyboardType="email-address"
                inputMode="email"
                autoCapitalize="none"
                autoComplete="off"
                autoCorrect={false}
                returnKeyType="done"
                onSubmitEditing={() => void submit()}
              />
              {problem ? <InlineAlert variant="error" message={problem} /> : null}
              <Button variant="primary" label={c.add} loading={busy} onPress={() => void submit()} />
            </>
          ) : (
            <InlineAlert variant="info" message={c.addNeedsConsent} />
          )}
        </>
      ) : null}
      {step.name === 'confirm' ? (
        <>
          <StepTitle focus>{c.codeTitle}</StepTitle>
          <Text>{c.codeSent(step.myEmail)}</Text>
          <EmailCodeForm
            email={step.myEmail}
            submitLabel={c.codeSubmit}
            autoSubmit={false}
            createUser={false}
            onVerified={() => submit(true)}
            saving={busy}
          />
          <Button variant="ghost" label={c.keep} disabled={busy} onPress={back} />
        </>
      ) : null}
      {step.name === 'code' ? (
        <>
          <StepTitle focus>{c.accessCodeTitle}</StepTitle>
          <Text variant="hero" selectable accessibilityLabel={step.code.split('').join(' ')}>
            {step.code.replace(/(.{4})(?=.)/g, '$1 ')}
          </Text>
          <Text>{c.accessCodeOnce}</Text>
          <Text>{c.accessCodeNext(cleanEmail)}</Text>
          {people.isOwner ? null : <Text>{c.addNotice}</Text>}
          <Button
            variant="primary"
            label={c.accessCodeDone}
            onPress={() => {
              setEmail('');
              back();
            }}
          />
        </>
      ) : null}
    </Card>
  );
}

const styles = StyleSheet.create({ card: { gap: space.md } });
