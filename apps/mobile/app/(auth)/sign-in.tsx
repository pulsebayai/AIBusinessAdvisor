import { useState } from 'react';

import { OtpScreen } from '../../src/features/auth/OtpScreen';
import { SignInScreen } from '../../src/features/auth/SignInScreen';

/** Sign-in route: step 1 (email) → step 2 (OTP), email kept in local state (plan Decisions). */
export default function SignInRoute() {
  const [email, setEmail] = useState('');
  const [step, setStep] = useState<'email' | 'otp'>('email');

  if (step === 'otp') {
    return <OtpScreen email={email} onChangeEmail={() => setStep('email')} />;
  }
  return (
    <SignInScreen
      initialEmail={email}
      onCodeSent={(sentTo) => {
        setEmail(sentTo);
        setStep('otp');
      }}
    />
  );
}
