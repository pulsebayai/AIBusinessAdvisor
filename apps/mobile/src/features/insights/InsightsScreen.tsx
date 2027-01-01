import { formatFigureDate, type Action, type Insight, type Insights } from '@aiba/shared';
import { router } from 'expo-router';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Pressable, StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { maySeeFigures } from '../../lib/roles';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, InlineAlert, PageHeader, ScreenContainer, Text, colors, focusRing, radii, space, TOUCH_TARGET } from '../../ui';
import { titleOf } from '../actions/actionText';
import { useActions } from '../actions/useActions';
import { freshnessLine } from '../today/labels';
import { useTodayHeader } from '../today/useTodayHeader';
import { insightText } from './insightText';
import { useInsights } from './useInsights';

const text = copy.insights;

/** A card's own page; the address holds the card type only. */
const actionPage = (a: Action) => `/action/${a.type.replace(/_/g, '-')}`;

/**
 * All insights (06c): the open and waiting cards ("On your list"), then what to watch and the good news, each item
 * one sentence printed from the server's figures. Read-only; an item with a vital opens that vital's page.
 */
export function InsightsScreen() {
  const today = useTodayHeader();
  const { header } = today;
  const role = today.state === 'ready' && header ? header.role : null;
  const mayRead = maySeeFigures(role);
  const businessId = mayRead && header ? header.businessId : null;
  const cards = useActions(businessId, today.lastSuccessAt, { names: false });
  const found = useInsights(businessId, today.lastSuccessAt);
  const goBack = useBackToToday();
  const titleRef = useRef<TextInstance>(null);

  // No business, or access removed: Today explains both.
  const leave = today.state === 'none' || today.state === 'denied';
  useEffect(() => {
    if (leave) router.replace('/');
  }, [leave]);
  if (leave) return null;

  const todayFailed = today.state === 'error' || today.couldntRefresh;
  const cardsFailed = mayRead && !cards.loading && cards.actions === null;
  const insightsFailed = mayRead && found.state === 'error';
  const cardsPending = mayRead && cards.loading && cards.actions === null;
  const insightsPending = mayRead && found.state === 'loading';

  let body: ReactNode;
  // The provisional line belongs to listed insights only: never beside the loading line or a page error.
  let listing = false;
  if (todayFailed || (cardsFailed && insightsFailed)) {
    const retry = () => {
      if (todayFailed) today.retry();
      if (insightsFailed) found.retry();
      if (cardsFailed) void cards.reload();
    };
    body = (
      <>
        <InlineAlert variant="error" message={text.loadFailed} />
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
      </>
    );
  } else if (today.state === 'ready' && !mayRead) {
    body = <Sections insights={null} />;
  } else if (today.state !== 'ready' || cardsPending || insightsPending) {
    body = (
      <View accessibilityState={{ busy: true }} accessibilityLiveRegion="polite">
        <Text color="muted">{text.loading}</Text>
      </View>
    );
  } else {
    listing = true;
    const listed = cards.actions ? [...cards.actions.open, ...cards.actions.held] : [];
    const held = new Set(cards.actions?.held.map((a) => a.id) ?? []);
    body = (
      <>
        {cardsFailed ? (
          <PartFailed message={text.actionsFailed} onRetry={() => void cards.reload()} />
        ) : listed.length > 0 ? (
          <View style={styles.section}>
            <Text variant="cardTitle" accessibilityRole="header">
              {text.onYourList}
            </Text>
            {listed.map((a) => (
              <CardLink key={a.id} action={a} held={held.has(a.id)} />
            ))}
          </View>
        ) : null}
        {insightsFailed || !found.insights ? (
          <PartFailed message={text.insightsFailed} onRetry={found.retry} />
        ) : (
          <Sections insights={found.insights} />
        )}
      </>
    );
  }

  const provisional = listing && mayRead && found.insights?.provisional === true && !found.insights.notCertified;

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader
        title={text.title}
        titleRef={titleRef}
        onBack={goBack}
        freshness={
          today.state === 'ready' && header
            ? freshnessLine({
                status: header.freshnessStatus,
                asOf: header.asOf,
                now: new Date(),
                couldntRefresh: today.couldntRefresh,
                checks: today.checks,
              })
            : undefined
        }
      />
      {provisional ? <Text color="muted">{text.provisional}</Text> : null}
      {body}
    </ScreenContainer>
  );
}

/** One part could not be loaded: its message and a Try again for that part only. */
function PartFailed({ message, onRetry }: { message: string; onRetry: () => void }) {
  return (
    <View style={styles.section}>
      <InlineAlert variant="error" message={message} />
      <Button variant="primary" label={copy.buttons.tryAgain} onPress={onRetry} />
    </View>
  );
}

/** Watch and Good news, then what is hidden; `null` (sales staff) gives the two empty lines. */
function Sections({ insights }: { insights: Insights | null }) {
  if (insights?.notCertified) {
    return (
      <View accessibilityLiveRegion="polite">
        <Text>{text.notCertified}</Text>
      </View>
    );
  }
  const day = insights?.asOf ? formatFigureDate(insights.asOf)?.day ?? null : null;
  return (
    <>
      <Section heading={text.watch} items={insights?.watch ?? []} empty={text.emptyWatch} day={day} />
      <Section heading={text.good} items={insights?.good ?? []} empty={text.emptyGood} day={day} />
      {insights?.someHidden.review ? <Polite muted>{text.someReview}</Polite> : null}
      {insights?.someHidden.checking ? <Polite muted>{text.someChecking}</Polite> : null}
    </>
  );
}

function Section({ heading, items, empty, day }: { heading: string; items: Insight[]; empty: string; day: string | null }) {
  return (
    <View style={styles.section}>
      <Text variant="cardTitle" accessibilityRole="header">
        {heading}
      </Text>
      {items.length === 0 ? (
        <Polite>{empty}</Polite>
      ) : (
        <>
          {day ? (
            <Text variant="secondary" color="muted">
              {text.figuresTo(day)}
            </Text>
          ) : null}
          {items.map((item) => (
            <Item key={item.code} item={item} />
          ))}
        </>
      )}
    </View>
  );
}

/** A line that replaces or qualifies the list, read out when it appears (as TasksScreen's Message). */
const Polite = ({ children, muted = false }: { children: string; muted?: boolean }) => (
  <View accessibilityLiveRegion="polite">
    <Text color={muted ? 'muted' : undefined}>{children}</Text>
  </View>
);

/** A link row: its spoken name is exactly its visible words; the arrow is not read. */
function LinkRow({ label, onPress, children }: { label: string; onPress: () => void; children: ReactNode }) {
  const [focused, setFocused] = useState(false);
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={label}
      onPress={onPress}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
      style={[styles.row, focused && focusRing]}
    >
      <View style={styles.texts}>{children}</View>
      <Text variant="cardTitle" color="blue" aria-hidden importantForAccessibility="no">
        ›
      </Text>
    </Pressable>
  );
}

function Item({ item }: { item: Insight }) {
  const sentence = insightText(item);
  const vital = item.vital;
  if (!vital) {
    return (
      <View style={[styles.row, styles.rowStill]}>
        <Text style={styles.texts}>{sentence}</Text>
      </View>
    );
  }
  return (
    <LinkRow label={sentence} onPress={() => router.push(`/health/${vital}` as never)}>
      <Text color="blue">{sentence}</Text>
    </LinkRow>
  );
}

function CardLink({ action, held }: { action: Action; held: boolean }) {
  const title = titleOf(action);
  const label = held ? `${title}. ${text.waiting}` : `${title}.`;
  // The space keeps the two parts apart as words on web, so the visible text and the spoken name agree.
  return (
    <LinkRow label={label} onPress={() => router.push(actionPage(action) as never)}>
      <Text variant="cardTitle" color="blue">
        {title}
        {held ? '. ' : '.'}
        {held ? text.waiting : null}
      </Text>
    </LinkRow>
  );
}

const styles = StyleSheet.create({
  section: { gap: space.sm },
  row: {
    minHeight: TOUCH_TARGET,
    flexDirection: 'row',
    alignItems: 'center',
    gap: space.md,
    padding: space.md,
    borderRadius: radii.control,
    borderWidth: 1,
    borderColor: colors.lineStrong,
    backgroundColor: colors.surface,
  },
  rowStill: { borderColor: colors.line },
  texts: { flex: 1, minWidth: 0 },
});
