import { useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInputInstance } from 'react-native';

import { copy } from '../../copy';
import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import { Button, InlineAlert, TextField, space } from '../../ui';
import { authErrorView, classifyAuthError, unwrapAuth } from './authErrors';

export type EmailCodeFormProps = {
  /** The address a code was just sent to. */
  email: string;
  /** Label of the main button. */
  submitLabel: string;
  /** Check the code as soon as the last digit is typed. Off where the button itself means something. */
  autoSubmit: boolean;
  /** May a new code create an account? Only on sign-in. */
  createUser: boolean;
  /** After a correct code; the session is new by then. */
  onVerified?: () => Promise<void>;
  /** What follows a correct code is still running. */
  saving?: boolean;
};

/** Seconds before "Send a new code" is allowed (auth.email.max_frequency = 60s). */
export const RESEND_SECONDS = 60;
const CODE_LENGTH = 6;
/** Links the code field to its error for screen readers (A11Y-2, AC-34). */
const ERROR_ID = 'otp-code-error';

type Problem = { message: string; live: 'polite' | 'assertive'; retry: boolean };
type Action = 'verify' | 'resend';

/** The emailed code: field, errors, check and resend. Used by sign-in and by the consent page (04b A2). */
export function EmailCodeForm({
  email,
  submitLabel,
  autoSubmit,
  createUser,
  onVerified,
  saving = false,
}: EmailCodeFormProps) {
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState<Action | null>(null);
  const [problem, setProblem] = useState<Problem | null>(null);
  const [lastAction, setLastAction] = useState<Action>('verify');
  const [remaining, setRemaining] = useState(RESEND_SECONDS);
  const [countdown, setCountdown] = useState(0);
  const inputRef = useRef<TextInputInstance>(null);
  const busyRef = useRef(false);

  // Resend countdown: starts at mount (a code was just sent) and after each resend.
  useEffect(() => {
    const id = setInterval(() => {
      setRemaining((r) => {
        if (r <= 1) clearInterval(id);
        return Math.max(0, r - 1);
      });
    }, 1000);
    return () => clearInterval(id);
  }, [countdown]);

  async function run(action: Action, call: () => Promise<unknown>): Promise<boolean> {
    if (busyRef.current) return false;
    busyRef.current = true;
    setBusy(action);
    setLastAction(action);
    setProblem(null);
    try {
      await withTimeout(call());
      return true;
    } catch (e) {
      const kind = classifyAuthError(e);
      setProblem(authErrorView(kind, action === 'verify' ? 'verify' : 'send'));
      if (action === 'verify' && (kind === 'wrong' || kind === 'expired' || kind === 'wrong_or_expired')) {
        setCode('');
        inputRef.current?.focus();
      }
      return false;
    } finally {
      busyRef.current = false;
      setBusy(null);
    }
  }

  async function verify(token: string) {
    if (token.length !== CODE_LENGTH) {
      inputRef.current?.focus();
      return;
    }
    const verified = await run('verify', () =>
      unwrapAuth(supabase.auth.verifyOtp({ email, token, type: 'email' })),
    );
    if (verified) await onVerified?.();
  }

  async function resend() {
    if (remaining > 0) return;
    const sent = await run('resend', () =>
      unwrapAuth(supabase.auth.signInWithOtp({ email, options: { shouldCreateUser: createUser } })),
    );
    if (sent) {
      setRemaining(RESEND_SECONDS);
      setCountdown((c) => c + 1);
    }
  }

  function onChangeCode(text: string) {
    const digits = text.replace(/\D/g, '').slice(0, CODE_LENGTH);
    setCode(digits);
    if (autoSubmit && digits.length === CODE_LENGTH) {
      void verify(digits);
    } else if (problem) {
      setProblem(null);
    }
  }

  const retry = problem?.retry ?? false;
  const primaryLabel =
    busy === 'verify'
      ? copy.buttons.checking
      : retry
        ? copy.buttons.tryAgain
        : submitLabel;
  const counting = remaining > 0;

  return (
    <>
      <View style={styles.field}>
        <TextField
          ref={inputRef}
          label={copy.otp.codeLabel}
          value={code}
          onChangeText={onChangeCode}
          keyboardType="number-pad"
          inputMode="numeric"
          autoComplete="one-time-code"
          textContentType="oneTimeCode"
          maxLength={CODE_LENGTH}
          autoCorrect={false}
          returnKeyType="done"
          onSubmitEditing={() => void verify(code)}
          aria-describedby={problem ? ERROR_ID : undefined}
        />
        {problem ? (
          <View nativeID={ERROR_ID}>
            <InlineAlert variant="error" message={problem.message} live={problem.live} />
          </View>
        ) : null}
      </View>
      <Button
        variant="primary"
        label={primaryLabel}
        loading={busy === 'verify' || saving}
        disabled={busy === 'resend'}
        onPress={() => void (retry && lastAction === 'resend' ? resend() : verify(code))}
      />
      <Button
        variant="ghost"
        label={counting ? copy.buttons.resendIn(remaining) : copy.buttons.resend}
        disabled={counting || busy !== null || saving}
        loading={busy === 'resend'}
        onPress={() => void resend()}
      />
    </>
  );
}

const styles = StyleSheet.create({
  field: { gap: space.sm },
});
