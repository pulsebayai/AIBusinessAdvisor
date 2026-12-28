import { useRef, useState } from 'react';

import { copy } from '../../copy';
import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { Button, InlineAlert, TextField } from '../../ui';
import { authErrorView, classifyAuthError, unwrapAuth } from '../auth/authErrors';

const LENGTH = 6;
const isWrongCode = (e: unknown) => e instanceof Error && (e as Error & { code?: unknown }).code === 'mfa_verification_failed';

/** The code from the authenticator app. After a correct one the session carries it. */
export function TotpForm({ factorId, onVerified }: { factorId: string; onVerified: () => void }) {
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const sending = useRef(false);

  const verify = async () => {
    if (code.length !== LENGTH || sending.current) return;
    sending.current = true;
    setBusy(true);
    setProblem(null);
    try {
      await withTimeout(unwrapAuth(supabase.auth.mfa.challengeAndVerify({ factorId, code })));
      onVerified();
    } catch (e) {
      setProblem(isWrongCode(e) ? copy.errors.wrongCode : authErrorView(classifyAuthError(e), 'verify').message);
      setCode('');
    } finally {
      sending.current = false;
      setBusy(false);
    }
  };

  return (
    <>
      <TextField
        label={copy.platform.codeLabel}
        value={code}
        onChangeText={(t) => setCode(t.replace(/\D/g, '').slice(0, LENGTH))}
        keyboardType="number-pad"
        inputMode="numeric"
        autoComplete="one-time-code"
        autoCorrect={false}
        returnKeyType="done"
        onSubmitEditing={() => void verify()}
      />
      {problem ? <InlineAlert variant="error" message={problem} live="assertive" /> : null}
      <Button variant="primary" label={copy.platform.codeSubmit} loading={busy} onPress={() => void verify()} />
    </>
  );
}
