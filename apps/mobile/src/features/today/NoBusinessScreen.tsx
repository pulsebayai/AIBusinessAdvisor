import { useRef } from 'react';
import type { TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useSession } from '../../lib/session';
import { BrandMark, EmptyState, ScreenContainer } from '../../ui';

/** S8: signed in with no membership — an honest dead end with Sign out (AC-10). */
export function NoBusinessScreen() {
  const { session, signOut } = useSession();
  const email = session?.user.email ?? '';
  // A4: the S8 title gets focus on open.
  const titleRef = useRef<TextInstance>(null);
  return (
    <ScreenContainer titleRef={titleRef}>
      <BrandMark size={48} />
      <EmptyState
        titleRef={titleRef}
        title={copy.noBusiness.title}
        body={copy.noBusiness.body(email)}
        action={{ label: copy.buttons.signOut, onPress: () => void signOut() }}
      />
    </ScreenContainer>
  );
}
