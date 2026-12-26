import { useRef } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { Button, ScreenContainer, Text, space, titleFocusProps } from '../../ui';
import { EmailCodeForm } from './EmailCodeForm';

export { RESEND_SECONDS } from './EmailCodeForm';

export type OtpScreenProps = {
  email: string;
  /** Back to step 1 with the email kept. */
  onChangeEmail: () => void;
};

/**
 * Step 2 of sign-in: enter the emailed code (FR-1, AC-4–8). On success the session
 * listener routes on (step 8); this screen only reports errors.
 */
export function OtpScreen({ email, onChangeEmail }: OtpScreenProps) {
  const titleRef = useRef<TextInstance>(null);

  return (
    <ScreenContainer titleRef={titleRef}>
      <View style={styles.back}>
        <Button variant="ghost" label={copy.buttons.changeEmail} onPress={onChangeEmail} />
      </View>
      <View style={styles.intro}>
        <Text ref={titleRef} variant="screenTitle" accessibilityRole="header" {...titleFocusProps}>
          {copy.otp.title}
        </Text>
        <Text variant="body">{copy.otp.sent(email)}</Text>
      </View>
      <EmailCodeForm email={email} submitLabel={copy.buttons.verify} autoSubmit createUser />
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  back: { alignSelf: 'flex-start' },
  intro: { gap: space.sm },
});
