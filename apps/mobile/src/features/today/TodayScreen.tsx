import { useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useSession } from '../../lib/session';
import {
  AppHeader,
  AppMenu,
  Button,
  EmptyState,
  InlineAlert,
  ScreenContainer,
  Text,
  space,
} from '../../ui';
import { NoBusinessScreen } from './NoBusinessScreen';
import { freshnessLine, sectorLabel } from './labels';
import { useTodayHeader } from './useTodayHeader';

/**
 * Today shell (FR-3–5). Header from `today_header` only; body S7 until advice exists.
 * Loading/E6/E7 keep the brand-only header (no business name, chip or freshness).
 */
export function TodayScreen() {
  const { signOut } = useSession();
  const { state, header, retry } = useTodayHeader();
  const [menuOpen, setMenuOpen] = useState(false);
  const [signingOut, setSigningOut] = useState(false);
  // A4: the header title (business name, or the brand on loading/E6/E7) gets focus on open.
  const titleRef = useRef<TextInstance>(null);

  if (state === 'none') return <NoBusinessScreen />;

  const ready = state === 'ready' && header ? header : undefined;

  const doSignOut = () => {
    setSigningOut(true);
    setMenuOpen(false);
    void signOut();
  };

  return (
    <ScreenContainer titleRef={titleRef}>
      <AppHeader
        titleRef={titleRef}
        businessName={ready?.businessName}
        sectorLabel={ready ? sectorLabel(ready.sector) : undefined}
        freshness={ready ? freshnessLine(ready.freshnessStatus) : undefined}
        onMenu={() => setMenuOpen(true)}
      />
      <View testID="today-body" style={styles.body}>
        {state === 'loading' ? (
          <View accessibilityState={{ busy: true }}>
            <Text variant="body" color="muted">
              {copy.loading.business}
            </Text>
          </View>
        ) : null}
        {ready ? (
          <EmptyState title={copy.today.emptyTitle} body={copy.today.emptyBody} />
        ) : null}
        {state === 'error' ? (
          <>
            <InlineAlert variant="error" message={copy.errors.loadFailed} />
            <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
          </>
        ) : null}
        {state === 'denied' ? (
          <>
            <InlineAlert variant="error" message={copy.errors.noAccess} />
            <Button
              variant="primary"
              label={copy.buttons.signOut}
              loading={signingOut}
              onPress={doSignOut}
            />
          </>
        ) : null}
      </View>
      <AppMenu
        open={menuOpen}
        onClose={() => setMenuOpen(false)}
        items={[
          {
            label: copy.buttons.signOut,
            helper: copy.menu.signOutHelper,
            onPress: doSignOut,
            disabled: signingOut,
          },
        ]}
      />
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  body: { gap: space.lg },
});
