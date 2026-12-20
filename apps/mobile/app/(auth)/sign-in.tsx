import { useState } from 'react';

import { OtpScreen } from '../../src/features/auth/OtpScreen';
import { SignInScreen } from '../../src/features/auth/SignInScreen';
import { useSession } from '../../src/lib/session';

/** Sign-in route: step 1 (email) → step 2 (OTP), email kept in local state (plan Decisions). */
export default function SignInRoute() {
  const { notice } = useSession();
  const [email, setEmail] = useState('');
  const [step, setStep] = useState<'email' | 'otp'>('email');
  // S9/E8 explain why the user is here; once a code is sent they no longer apply.
  const [codeSent, setCodeSent] = useState(false);

  if (step === 'otp') {
    return <OtpScreen email={email} onChangeEmail={() => setStep('email')} />;
  }
  return (
    <SignInScreen
      initialEmail={email}
      notice={codeSent ? null : notice}
      onCodeSent={(sentTo) => {
        setEmail(sentTo);
        setCodeSent(true);
        setStep('otp');
      }}
    />
  );
}
