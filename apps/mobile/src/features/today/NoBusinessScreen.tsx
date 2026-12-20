import { copy } from '../../copy';
import { useSession } from '../../lib/session';
import { BrandMark, EmptyState, ScreenContainer } from '../../ui';

/** S8: signed in with no membership — an honest dead end with Sign out (AC-10). */
export function NoBusinessScreen() {
  const { session, signOut } = useSession();
  const email = session?.user.email ?? '';
  return (
    <ScreenContainer>
      <BrandMark size={48} />
      <EmptyState
        title={copy.noBusiness.title}
        body={copy.noBusiness.body(email)}
        action={{ label: copy.buttons.signOut, onPress: () => void signOut() }}
      />
    </ScreenContainer>
  );
}
