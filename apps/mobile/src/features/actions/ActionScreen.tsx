import { ACTION_TYPES, type Action, type ActionType } from '@aiba/shared';
import { router } from 'expo-router';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import {
  AccessibilityInfo,
  Platform,
  Pressable,
  StyleSheet,
  View,
  type HostInstance,
  type TextInstance,
} from 'react-native';

import { copy } from '../../copy';
import { mayAct, maySeeFigures } from '../../lib/roles';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, colors, focusRing, radii, space, TOUCH_TARGET } from '../../ui';
import { freshnessLine } from '../today/labels';
import { useTodayHeader } from '../today/useTodayHeader';
import { ResultLine } from './ActionCard';
import { amountLines, dueText, figuresToText, hiddenText, titleOf } from './actionText';
import { DismissSheet } from './DismissSheet';
import { Entries } from './Entries';
import { useActions, type DismissReason, type TapKind } from './useActions';
import { useWhy } from './useWhy';
import { WhyRows } from './WhyRows';

const text = copy.actions;

/** The card type of a page address ("supplier-bills"); null for any other address. */
function typeOf(slug: string): ActionType | null {
  if (!/^[a-z]+(-[a-z]+)*$/.test(slug)) return null;
  const type = slug.replace(/-/g, '_');
  return (ACTION_TYPES as readonly string[]).includes(type) ? (type as ActionType) : null;
}

function focus(el: HostInstance | TextInstance | null | undefined) {
  if (!el) return;
  if (Platform.OS === 'web') (el as unknown as { focus?: () => void }).focus?.();
  else AccessibilityInfo.sendAccessibilityEvent(el, 'focus');
}

/**
 * The "Why?" page of one card (06b): what makes up its amount, the Tally entries of each row, how the amount is worked
 * out, and the card's own Done and Dismiss. The address holds the card type only (AC-18). An unknown address, sales
 * staff, or a type without an open or held card goes back to Today; a card answered on this page stays, with its result
 * line. A held card (06c) says "Waiting for a place".
 */
export function ActionScreen({ slug }: { slug: string }) {
  const type = typeOf(slug);
  const today = useTodayHeader();
  const { header } = today;
  const role = today.state === 'ready' && header ? header.role : null;
  const mayRead = maySeeFigures(role);
  const canAct = mayAct(role);
  // The page never asks for Today's largest names.
  const cards = useActions(type && mayRead && header ? header.businessId : null, today.lastSuccessAt, { names: false });
  const goBack = useBackToToday();
  const titleRef = useRef<TextInstance>(null);
  /** Cards tapped on this page: once answered they stay here with their result line. */
  const [tapped, setTapped] = useState<ReadonlySet<string>>(() => new Set());
  const [opened, setOpened] = useState<{ cardId: string; subjectId: string } | null>(null);
  const [dismissing, setDismissing] = useState<Action | null>(null);
  const [howOpen, setHowOpen] = useState(false);
  const resultRef = useRef<TextInstance>(null);
  const doneRef = useRef<HostInstance>(null);
  const dismissRef = useRef<HostInstance>(null);
  const pending = useRef<TapKind | null>(null);
  const cancelled = useRef(false);

  const list = cards.actions;
  const card = type && list
    ? (list.open.find((a) => a.type === type) ??
      list.held.find((a) => a.type === type) ??
      list.answered.find((a) => a.type === type && tapped.has(a.id)) ??
      null)
    : null;
  // 06c: a card waiting for a place has a page too (All tasks opens it); the owner may still answer it.
  const held = !!card && !!list && list.held.includes(card);
  const shown = card?.status === 'ok' ? card : null;
  const why = useWhy(shown?.id ?? null, shown?.amount ?? null, shown?.amountSoon ?? null, today.lastSuccessAt, cards.reload);

  // A row that is no longer listed closes for good (it stays closed if it is listed again later).
  const listed = why.state === 'ok' && why.why ? why.why.rows : null;
  const vanished = !!opened && !!listed && !listed.some((r) => r.id === opened.subjectId);
  if (vanished) setOpened(null);

  const leave =
    !type ||
    today.state === 'none' ||
    today.state === 'denied' ||
    (today.state === 'ready' && !mayRead) ||
    (mayRead && list !== null && card === null);
  useEffect(() => {
    if (leave) router.replace('/');
  }, [leave]);

  // After a saved tap focus moves to its result (or back to Done after Undo); after a failed dismiss, to Dismiss.
  useEffect(() => {
    const kind = pending.current;
    if (!kind || cards.saving !== null) return;
    pending.current = null;
    if (cards.failed) {
      if (kind === 'dismiss') focus(dismissRef.current);
      return;
    }
    focus(kind === 'undo' ? doneRef.current : resultRef.current);
  }, [list, cards.saving, cards.failed]);

  // After Cancel, back to Dismiss: native once the sheet is closed; web in the sheet's `onClosed`, after the modal
  // has put focus back where it was when it opened.
  useEffect(() => {
    if (!cancelled.current || dismissing || Platform.OS === 'web') return;
    cancelled.current = false;
    focus(dismissRef.current);
  }, [dismissing]);
  const onSheetClosed = () => {
    if (!cancelled.current || Platform.OS !== 'web') return;
    cancelled.current = false;
    focus(dismissRef.current);
  };

  if (leave || !type) return null;

  const title = text.titles[type];
  const tap = (a: Action, kind: TapKind, reason?: DismissReason) => {
    pending.current = kind;
    setTapped((s) => new Set(s).add(a.id));
    void (reason ? cards.tap(a.id, kind, reason) : cards.tap(a.id, kind));
  };
  const cardsFailed = mayRead && !cards.loading && list === null;
  const failed = today.state === 'error' || today.couldntRefresh || cardsFailed || (shown !== null && why.state === 'error');
  const retry = () => {
    // Also when only Today's silent refresh had failed: the header is asked for again.
    if (today.state === 'error' || today.couldntRefresh) today.retry();
    if (cardsFailed) void cards.reload();
    if (why.state === 'error') why.retry();
  };
  const openId = card && opened?.cardId === card.id && !vanished ? opened.subjectId : null;
  const toggle = (subjectId: string) =>
    setOpened(card && openId !== subjectId ? { cardId: card.id, subjectId } : null);

  let body: ReactNode;
  if (failed) {
    body = (
      <>
        <InlineAlert variant="error" message={text.why.loadFailed} />
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
      </>
    );
  } else if (!card) {
    body = <Loading />;
  } else if (!shown) {
    body = (
      <View accessibilityLiveRegion="polite">
        <Text>{hiddenText(card) ?? ''}</Text>
        {held ? <Text>{copy.tasks.status.held}</Text> : null}
      </View>
    );
  } else {
    const answered = !!shown.answer;
    const failure = cards.failed?.id === shown.id ? cards.failed.why : null;
    body = (
      <>
        <Amount action={shown} />
        {held ? <Text>{copy.tasks.status.held}</Text> : null}
        {answered ? (
          <ResultLine
            action={shown}
            canAct={canAct}
            saving={cards.saving === shown.id}
            busy={cards.saving !== null}
            failure={failure}
            focusRef={resultRef}
            onUndo={() => tap(shown, 'undo')}
          />
        ) : canAct ? (
          <>
            <View style={styles.buttons}>
              <View style={styles.slot}>
                <Button
                  ref={doneRef}
                  variant="primary"
                  label={text.buttons.done}
                  accessibilityLabel={text.buttonFor(text.buttons.done, title)}
                  onPress={() => tap(shown, 'done')}
                  loading={cards.saving === shown.id}
                  disabled={cards.saving !== null}
                />
              </View>
              <View style={styles.slot}>
                <Button
                  ref={dismissRef}
                  variant="ghost"
                  label={text.buttons.dismiss}
                  accessibilityLabel={text.buttonFor(text.buttons.dismiss, title)}
                  onPress={() => setDismissing(shown)}
                  disabled={cards.saving !== null}
                />
              </View>
            </View>
            {failure ? <InlineAlert variant="error" message={failure === 'too_late' ? text.tooLate : text.couldntSave} /> : null}
          </>
        ) : null}

        <View style={styles.section}>
          <Text variant="cardTitle" accessibilityRole="header">
            {text.why.makesUp}
          </Text>
          {why.state === 'ok' && why.why ? (
            <WhyRows
              action={shown}
              why={why.why}
              openId={openId}
              onToggle={toggle}
              entries={
                openId ? <Entries cardId={shown.id} type={shown.type} subjectId={openId} refreshKey={why.version} /> : null
              }
            />
          ) : why.state === 'updating' ? (
            <View accessibilityLiveRegion="polite">
              <Text>{text.why.updating}</Text>
            </View>
          ) : (
            <Loading />
          )}
        </View>

        <How type={type} open={howOpen} onToggle={() => setHowOpen((o) => !o)} />
      </>
    );
  }

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader
        title={title}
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
      {body}
      <DismissSheet
        title={dismissing ? titleOf(dismissing) : null}
        onCancel={() => {
          cancelled.current = true;
          setDismissing(null);
        }}
        onClosed={onSheetClosed}
        onChoose={(reason) => {
          const a = dismissing;
          setDismissing(null);
          if (a) tap(a, 'dismiss', reason);
        }}
      />
    </ScreenContainer>
  );
}

function Loading() {
  return (
    <View accessibilityState={{ busy: true }} accessibilityLiveRegion="polite">
      <Text color="muted">{text.why.loading}</Text>
    </View>
  );
}

/** The card's amount as on Today, read out with exact rupees, with its due day and the date of the figures. */
function Amount({ action }: { action: Action }) {
  const amount = amountLines(action);
  if (!amount) return null;
  const due = dueText(action);
  const figuresTo = figuresToText(action);
  const spoken = [amount.big?.spoken, ...amount.lines.map((l) => l.spoken), amount.note, due, figuresTo]
    .filter((p): p is string => !!p)
    .map((p) => (/[.!?]$/.test(p) ? p : `${p}.`))
    .join(' ');
  return (
    <Card style={styles.amount}>
      <View accessible accessibilityLabel={spoken} style={styles.stack}>
        {amount.big ? <Text variant="hero">{amount.big.shown}</Text> : null}
        {amount.lines.map((l, i) => (
          <Text key={i} variant={amount.big ? 'body' : 'cardTitle'}>
            {l.shown}
          </Text>
        ))}
        <Text variant="secondary" color="muted">
          {amount.note}
        </Text>
        {due ? (
          <Text variant="secondary" color={action.overdue ? 'redInk' : 'ink'}>
            {due}
          </Text>
        ) : null}
        {figuresTo ? (
          <Text variant="secondary" color="muted">
            {figuresTo}
          </Text>
        ) : null}
      </View>
    </Card>
  );
}

/** "How this is worked out": closed at first; open, the rule in the accountant's words. */
function How({ type, open, onToggle }: { type: ActionType; open: boolean; onToggle: () => void }) {
  const [focused, setFocused] = useState(false);
  return (
    <View style={styles.section}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={text.why.how}
        accessibilityState={{ expanded: open }}
        aria-expanded={open}
        onPress={onToggle}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        style={[styles.how, focused && focusRing]}
      >
        <Text variant="cardTitle" color="blue" style={styles.howLabel}>
          {text.why.how}
        </Text>
        <Text variant="cardTitle" color="blue" aria-hidden importantForAccessibility="no">
          {open ? '−' : '+'}
        </Text>
      </Pressable>
      {open ? <Text>{text.why.rules[type]}</Text> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  section: { gap: space.md },
  amount: { gap: space.md },
  stack: { gap: space.xs },
  buttons: { flexDirection: 'row', flexWrap: 'wrap', gap: space.sm },
  slot: { flexGrow: 1, flexBasis: 96 },
  how: {
    minHeight: TOUCH_TARGET,
    flexDirection: 'row',
    alignItems: 'center',
    gap: space.md,
    paddingHorizontal: space.md,
    borderRadius: radii.control,
    borderWidth: 1,
    borderColor: colors.lineStrong,
    backgroundColor: colors.surface,
  },
  howLabel: { flex: 1 },
});
