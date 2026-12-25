import { toTasks, type Action, type TaskGroup } from '@aiba/shared';
import { router } from 'expo-router';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Platform, Pressable, StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, InlineAlert, PageHeader, ScreenContainer, Text, colors, focusRing, radii, space, TOUCH_TARGET } from '../../ui';
import { amountLines, dayText, hiddenText, resultText, titleOf, weekdayText } from '../actions/actionText';
import { useActions } from '../actions/useActions';
import { freshnessLine } from '../today/labels';
import { useTodayHeader } from '../today/useTodayHeader';

const text = copy.tasks;

/** Ends each part with a full stop, so a screen reader pauses between them. */
const spoken = (parts: (string | null | undefined)[]) =>
  parts
    .filter((p): p is string => !!p)
    .map((p) => (/[.!?]$/.test(p) ? p : `${p}.`))
    .join(' ');

/** "Thursday 24 December"; '' for a date that cannot be read. */
function dayHeading(date: string): string {
  const ms = Date.parse(`${date}T00:00:00Z`);
  if (!Number.isFinite(ms)) return '';
  const d = new Date(ms);
  return text.dayHeading(text.weekdays[d.getUTCDay()], d.getUTCDate(), text.months[d.getUTCMonth()]);
}

function headingOf(key: string): string {
  if (key === 'overdue' || key === 'waiting' || key === 'earlier') return text.groups[key];
  return dayHeading(key);
}

type Tone = 'open' | 'overdue' | 'done' | 'dismissed' | 'closed' | 'held';

/** The status in words, and its tone (which picks the icon; the words alone carry the meaning). */
function statusOf(a: Action, held: boolean, today: string): { words: string; tone: Tone } {
  if (a.closed) return { words: resultText(a) ?? copy.actions.closed.cleared, tone: 'closed' };
  if (a.answer) {
    const how = a.answer.how;
    if (how === 'done') {
      const returns = a.answer.returnsOn ? dayText(a.answer.returnsOn) : '';
      return { words: returns ? text.status.done(returns) : text.status.doneNoDate, tone: 'done' };
    }
    return { words: text.status.dismissed[how] ?? text.status.dismissed.other, tone: 'dismissed' };
  }
  if (held || !a.due) return { words: text.status.held, tone: 'held' };
  if (a.overdue) return { words: text.status.overdue(dayText(a.due)), tone: 'overdue' };
  if (a.due === today) return { words: text.status.dueToday, tone: 'open' };
  return { words: text.status.due(weekdayText(a.due)), tone: 'open' };
}

const ICONS: Record<Tone, string> = { open: '○', overdue: '!', done: '✓', dismissed: '×', closed: '✓', held: '…' };

/** The card's amount as on Today (shown) and read out with exact rupees; null when it has none to show. */
function amountOf(a: Action): { shown: string; spoken: string } | null {
  if (a.closed) return null;
  const lines = amountLines(a);
  if (!lines) return null;
  return lines.big ?? lines.lines[0] ?? null;
}

/** The card's own page; the address holds the card type only. */
const pageOf = (a: Action) => `/action/${a.type.replace(/_/g, '-')}`;

/**
 * All tasks (06c): every action of this week, grouped by day, each row one line that opens its "Why?" page while
 * the card is open or waiting for a place. Read-only: the taps stay on the card and its page.
 */
export function TasksScreen() {
  const today = useTodayHeader();
  const { header } = today;
  const role = today.state === 'ready' && header ? header.role : null;
  const mayRead = role === 'owner' || role === 'accountant';
  const cards = useActions(mayRead && header ? header.businessId : null, today.lastSuccessAt, { names: false });
  const goBack = useBackToToday();
  const titleRef = useRef<TextInstance>(null);

  // No business, or access removed: Today explains both.
  const leave = today.state === 'none' || today.state === 'denied';
  useEffect(() => {
    if (leave) router.replace('/');
  }, [leave]);
  if (leave) return null;

  const cardsFailed = mayRead && !cards.loading && cards.actions === null;
  const failed = today.state === 'error' || today.couldntRefresh || cardsFailed;
  const retry = () => {
    if (today.state === 'error' || today.couldntRefresh) today.retry();
    if (cardsFailed) void cards.reload();
  };

  let body: ReactNode;
  if (failed) {
    body = (
      <>
        <InlineAlert variant="error" message={text.loadFailed} />
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
      </>
    );
  } else if (today.state === 'ready' && !mayRead) {
    body = <Message>{text.empty}</Message>;
  } else if (cards.actions) {
    // A refresh keeps the rows on screen until its answer comes.
    const { groups } = toTasks(cards.actions, cards.today);
    body =
      groups.length === 0 ? (
        <Message>{text.empty}</Message>
      ) : (
        groups.map((g) => <Group key={g.key} group={g} today={cards.today} />)
      );
  } else {
    body = (
      <View accessibilityState={{ busy: true }} accessibilityLiveRegion="polite">
        <Text color="muted">{text.loading}</Text>
      </View>
    );
  }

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
      <Text color="muted">{text.period}</Text>
      {body}
    </ScreenContainer>
  );
}

/** The whole page's message, read out when it replaces the loading text. */
const Message = ({ children }: { children: string }) => (
  <View accessibilityLiveRegion="polite">
    <Text>{children}</Text>
  </View>
);

function Group({ group, today }: { group: TaskGroup; today: string }) {
  const heading = headingOf(group.key);
  // A day's (or Overdue's) heading starts each row's spoken label; Waiting and Earlier are said by the status.
  const prefix = group.key === 'waiting' || group.key === 'earlier' ? null : heading;
  return (
    <View style={styles.group}>
      <Text variant="cardTitle" accessibilityRole="header">
        {heading}
      </Text>
      {group.items.map((a) => (
        <Row key={a.id} action={a} prefix={prefix} held={group.key === 'waiting'} today={today} />
      ))}
    </View>
  );
}

/** Web only: the lines after the title are already in the button's name, so they are not read twice. */
const webHidden = Platform.OS === 'web' ? ({ 'aria-hidden': true } as const) : {};

function Row({ action, prefix, held, today }: { action: Action; prefix: string | null; held: boolean; today: string }) {
  const [focused, setFocused] = useState(false);
  const title = titleOf(action);
  const amount = amountOf(action);
  const hidden = action.closed || amount ? null : hiddenText(action);
  const status = statusOf(action, held, today);
  const label = spoken([prefix, title, amount?.spoken ?? hidden, status.words]);
  const tappable = held || (!action.answer && !action.closed);
  const statusColor = status.tone === 'overdue' ? 'redInk' : status.tone === 'open' || status.tone === 'held' ? 'ink' : 'muted';

  // The spaces keep the lines apart as words on web.
  const content = (
    <View style={styles.texts}>
      <Text variant="cardTitle" color={tappable ? 'blue' : 'ink'}>
        {title}{' '}
      </Text>
      <View style={styles.texts} {...(tappable ? webHidden : {})}>
        {amount ? <Text>{amount.shown} </Text> : null}
        {hidden ? <Text>{hidden} </Text> : null}
        <View style={styles.status}>
          <Text variant="secondary" color={statusColor} aria-hidden importantForAccessibility="no">
            {ICONS[status.tone]}
          </Text>
          <Text variant="secondary" color={statusColor} style={styles.statusWords}>
            {status.words}{' '}
          </Text>
        </View>
      </View>
    </View>
  );

  if (!tappable) {
    return (
      <View accessible accessibilityLabel={label} style={[styles.row, styles.rowStill]}>
        {content}
      </View>
    );
  }
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={label}
      onPress={() => router.push(pageOf(action) as never)}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
      style={[styles.row, focused && focusRing]}
    >
      {content}
      <Text variant="cardTitle" color="blue" aria-hidden importantForAccessibility="no">
        ›
      </Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  group: { gap: space.sm },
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
  texts: { flex: 1, minWidth: 0, gap: space.xs },
  status: { flexDirection: 'row', alignItems: 'flex-start', gap: space.xs },
  statusWords: { flex: 1, minWidth: 0 },
});
