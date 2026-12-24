import { useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { withTimeout } from '../../lib/net';
import { supabase } from '../../lib/supabase';
import {
  BrandMark,
  Button,
  InlineAlert,
  ScreenContainer,
  Text,
  TextField,
  space,
  titleFocusProps,
} from '../../ui';
import { authErrorView, classifyAuthError, unwrapAuth } from './authErrors';

export type SignInScreenProps = {
  /** Kept when the user comes back via "Change email". */
  initialEmail?: string;
  /** Called once the code request succeeded. */
  onCodeSent: (email: string) => void;
  /** Why the user is here: 'signedOut' → S9, 'expired' → E8 (AC-15/16). */
  notice?: 'signedOut' | 'expired' | null;
};

/** Links the field to its error for screen readers (A11Y-2, AC-34). */
const ERROR_ID = 'sign-in-email-error';

const EMAIL_SHAPE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type Problem = { message: string; live: 'polite' | 'assertive'; retry: boolean };

/** Step 1 of sign-in: request an email OTP (FR-1, AC-1/2/7/8). */
export function SignInScreen({ initialEmail = '', onCodeSent, notice = null }: SignInScreenProps) {
  const [email, setEmail] = useState(initialEmail);
  const [sending, setSending] = useState(false);
  const [problem, setProblem] = useState<Problem | null>(null);
  const titleRef = useRef<TextInstance>(null);

  async function send() {
    if (sending) return;
    const address = email.trim();
    if (!EMAIL_SHAPE.test(address)) {
      setProblem({ message: copy.errors.invalidEmail, live: 'polite', retry: false });
      return;
    }
    setProblem(null);
    setSending(true);
    try {
      await withTimeout(
        unwrapAuth(
          supabase.auth.signInWithOtp({ email: address, options: { shouldCreateUser: true } }),
        ),
      );
    } catch (e) {
      setSending(false);
      setProblem(authErrorView(classifyAuthError(e), 'send'));
      return;
    }
    setSending(false);
    onCodeSent(address);
  }

  const retry = problem?.retry ?? false;

  return (
    <ScreenContainer titleRef={titleRef}>
      <BrandMark size={48} />
      <View style={styles.intro}>
        <Text ref={titleRef} variant="screenTitle" accessibilityRole="header" {...titleFocusProps}>
          {copy.signIn.title}
        </Text>
        {notice === 'signedOut' ? <InlineAlert variant="info" message={copy.signedOut} /> : null}
        {notice === 'expired' ? (
          <InlineAlert variant="error" message={copy.errors.sessionExpired} />
        ) : null}
        <Text variant="body">{copy.signIn.body}</Text>
      </View>
      <View style={styles.field}>
        <TextField
          label={copy.signIn.emailLabel}
          value={email}
          onChangeText={(text) => {
            setEmail(text);
            if (problem) setProblem(null);
          }}
          keyboardType="email-address"
          autoComplete="email"
          textContentType="emailAddress"
          autoCapitalize="none"
          autoCorrect={false}
          inputMode="email"
          returnKeyType="send"
          onSubmitEditing={() => void send()}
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
        label={sending ? copy.buttons.sending : retry ? copy.buttons.tryAgain : copy.buttons.sendCode}
        loading={sending}
        onPress={() => void send()}
      />
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  intro: { gap: space.sm },
  field: { gap: space.sm },
});
