import { router, type Href } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { mayAct, maySeePeople } from '../../lib/roles';
import { useSession } from '../../lib/session';
import { MENU_PAGES, menuItems, PEOPLE_PAGE, PLATFORM_PAGE } from '../../navigation/menuItems';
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
import { ActionsSection } from '../actions/ActionsSection';
import { weekdayText } from '../actions/actionText';
import { useActions } from '../actions/useActions';
import { HealthSection } from '../health/HealthSection';
import { useHealth } from '../health/useHealth';
import { InvitationScreen, loadInvitation } from '../invitation/InvitationScreen';
import { isAdmin } from '../platform/api';
import { freshnessLine, sectorLabel } from './labels';
import { useTodayHeader } from './useTodayHeader';

/**
 * Today shell (FR-3–5). Header from `today_header` only; body S7 for `not_synced`, S7 title +
 * S7b for any other status (02), until advice exists.
 * Loading/E6/E7 keep the brand-only header (no business name, chip or freshness).
 */
export function TodayScreen() {
  const { signOut, signOutEverywhere } = useSession();
  const { state, header, checks, retry, couldntRefresh, lastSuccessAt } = useTodayHeader();
  const [menuOpen, setMenuOpen] = useState(false);
  const [admin, setAdmin] = useState(false);
  const [signingOut, setSigningOut] = useState(false);
  const [everywhereFailed, setEverywhereFailed] = useState(false);
  // A4: the header title (business name, or the brand on loading/E6/E7) gets focus on open.
  const titleRef = useRef<TextInstance>(null);

  const ready = state === 'ready' && header ? header : undefined;
  // 05b: the health section is asked for only while the figures can be shown (fresh or stale), and never for sales
  // staff (the server gives them no rows; as on the Classic dashboard, they are not asked).
  const asksHealth =
    (ready?.freshnessStatus === 'fresh' || ready?.freshnessStatus === 'stale') && ready.role !== 'sales_staff';
  const { health } = useHealth(asksHealth && ready ? ready.businessId : null, lastSuccessAt);
  // 06b: the action cards are asked for exactly when the health section is, after it.
  const cards = useActions(asksHealth && ready ? ready.businessId : null, lastSuccessAt);

  // 09: someone who lost a business may have been invited to another one.
  const [invited, setInvited] = useState(false);
  const denied = state === 'denied';
  useEffect(() => {
    if (!denied) return;
    let alive = true;
    void loadInvitation().then(
      (now) => alive && setInvited(now === 'ready' || now === 'waiting'),
      () => undefined,
    );
    return () => {
      alive = false;
    };
  }, [denied]);

  if (state === 'none' || (denied && invited)) return <InvitationScreen onBusiness={retry} />;

  const doSignOut = () => {
    setSigningOut(true);
    setMenuOpen(false);
    void signOut();
  };

  // 04b A1-2: the way to Data connection, from what Today already knows (no extra request).
  const connectionMissing =
    ready?.freshnessStatus === 'not_synced' ||
    checks?.reason === 'no_consent' ||
    checks?.reason === 'no_link';

  const doSignOutEverywhere = async () => {
    setSigningOut(true);
    setEverywhereFailed(false);
    setMenuOpen(false);
    if (!(await signOutEverywhere())) {
      setSigningOut(false);
      setEverywhereFailed(true);
    }
  };

  // 06b: with an open card the cards come first (D1); otherwise their lines follow the health section. The no-action
  // line needs the health section beside it (AC-3), so without health only open or answered cards are shown.
  const actions = ready ? cards.actions : null;
  const openCards = actions?.open ?? [];
  const showsActions = !!actions && (!!health || openCards.length > 0 || actions.answered.length > 0);
  const actionsSection =
    showsActions && actions ? (
      <ActionsSection
        actions={actions}
        largest={cards.largest}
        today={cards.today}
        canAct={mayAct(ready?.role)}
        onTap={(id, tap, reason) => void cards.tap(id, tap, reason)}
        saving={cards.saving}
        failed={cards.failed}
      />
    ) : null;
  const cardsFirst = showsActions && openCards.length > 0;
  // D4: a vital with an open card says so on its tile; an overdue card says "overdue" instead of the weekday.
  const listLines = Object.fromEntries(
    openCards
      .filter((a) => a.vital && a.due)
      .map((a) => [a.vital, a.overdue ? copy.actions.onListOverdue : copy.actions.onList(weekdayText(a.due as string))]),
  );

  const openPage = (href: Href) => {
    setMenuOpen(false);
    router.push(href);
  };

  return (
    <ScreenContainer titleRef={titleRef}>
      <AppHeader
        titleRef={titleRef}
        businessName={ready?.businessName}
        sectorLabel={ready ? sectorLabel(ready.sector) : undefined}
        freshness={
          ready
            ? freshnessLine({
                status: ready.freshnessStatus,
                asOf: ready.asOf,
                now: new Date(),
                couldntRefresh,
                checks,
              })
            : undefined
        }
        onMenu={() => {
          setMenuOpen(true);
          // 09: asked only when the menu opens, so Today makes no request for it.
          void isAdmin().then(setAdmin);
        }}
      />
      <View testID="today-body" style={styles.body}>
        {everywhereFailed ? (
          <InlineAlert variant="error" message={copy.errors.signOutEverywhereFailed} />
        ) : null}
        {state === 'loading' ? (
          <View accessibilityState={{ busy: true }}>
            <Text variant="body" color="muted">
              {copy.loading.business}
            </Text>
          </View>
        ) : null}
        {cardsFirst ? actionsSection : null}
        {ready && health ? <HealthSection health={health} listLines={listLines} /> : null}
        {!cardsFirst ? actionsSection : null}
        {ready && !health && !showsActions ? (
          <EmptyState
            title={copy.today.emptyTitle}
            body={
              ready.freshnessStatus === 'not_synced'
                ? copy.today.emptyBody
                : copy.today.emptyBodyIncoming
            }
          />
        ) : null}
        {ready ? (
          <Button
            variant={connectionMissing ? 'primary' : 'ghost'}
            label={copy.connection.checkConnection}
            onPress={() => openPage('/data-connection')}
          />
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
        items={menuItems(
          [...MENU_PAGES, ...(maySeePeople(ready?.role) ? [PEOPLE_PAGE] : []), ...(admin ? [PLATFORM_PAGE] : [])],
          openPage,
          {
            label: copy.buttons.signOutEverywhere,
            helper: copy.menu.signOutEverywhereHelper,
            onPress: () => void doSignOutEverywhere(),
            disabled: signingOut,
          },
          {
            label: copy.buttons.signOut,
            helper: copy.menu.signOutHelper,
            onPress: doSignOut,
            disabled: signingOut,
          },
        )}
      />
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  body: { gap: space.lg },
});
