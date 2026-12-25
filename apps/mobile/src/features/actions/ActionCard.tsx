import type { Action } from '@aiba/shared';
import type { ReactNode, Ref } from 'react';
import { StyleSheet, View, type HostInstance, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { Button, Card, InlineAlert, Text, space, titleFocusProps } from '../../ui';
import {
  amountLines,
  comparisonText,
  dueText,
  figuresToText,
  hiddenText,
  largestText,
  resultText,
  sinceText,
  titleOf,
} from './actionText';
import type { Largest, TapFailure } from './useActions';

const text = copy.actions;

/** Ends each part with a full stop, so a screen reader pauses between them. */
const spokenOf = (parts: (string | null | undefined)[]) =>
  parts
    .filter((p): p is string => !!p)
    .map((p) => (/[.!?]$/.test(p) ? p : `${p}.`))
    .join(' ');

function Failure({ why }: { why: TapFailure['why'] | null }) {
  if (!why) return null;
  return <InlineAlert variant="error" message={why === 'too_late' ? text.tooLate : text.couldntSave} />;
}

function Buttons({ children }: { children: ReactNode }) {
  return <View style={styles.buttons}>{children}</View>;
}

function Slot({ children }: { children: ReactNode }) {
  return <View style={styles.slot}>{children}</View>;
}

export type OpenCardProps = {
  action: Action;
  largest: Largest[string] | undefined;
  canAct: boolean;
  saving: boolean;
  busy: boolean;
  failure: TapFailure['why'] | null;
  focusRef: Ref<TextInstance>;
  /** The Dismiss button, where focus returns after Cancel or a failed dismiss (AC-17). */
  dismissRef: Ref<HostInstance>;
  onWhy: () => void;
  onDone: () => void;
  onDismiss: () => void;
};

/** An open card (AC-1, 4 to 6): title, amount, what kind of money, one comparison, names, due day and date. */
export function OpenCard({ action, largest, canAct, saving, busy, failure, focusRef, dismissRef, onWhy, onDone, onDismiss }: OpenCardProps) {
  const title = titleOf(action);
  const amount = amountLines(action);
  const comparison = amount ? comparisonText(action.comparison) : null;
  const names = amount ? largestText(largest, action.estimate) : null;
  const hidden = hiddenText(action);
  const due = dueText(action);
  const since = sinceText(action);
  const figuresTo = amount ? figuresToText(action) : null;
  const shown = action.status === 'ok';
  const spoken = spokenOf([
    title,
    amount?.big?.spoken,
    ...(amount?.lines.map((l) => l.spoken) ?? []),
    amount?.note,
    comparison,
    names,
    hidden,
    due,
    since,
    figuresTo,
  ]);

  return (
    <Card style={styles.card}>
      <View accessible accessibilityLabel={spoken} style={styles.stack}>
        <Text variant="cardTitle" ref={focusRef} {...titleFocusProps}>
          {title}
        </Text>
        {amount?.big ? <Text variant="hero">{amount.big.shown}</Text> : null}
        {amount?.lines.map((l, i) => (
          <Text key={i} variant={amount.big ? 'body' : 'cardTitle'}>
            {l.shown}
          </Text>
        ))}
        {amount ? (
          <Text variant="secondary" color="muted">
            {amount.note}
          </Text>
        ) : null}
        {comparison ? <Text>{comparison}</Text> : null}
        {names ? <Text>{names}</Text> : null}
        {hidden ? <Text>{hidden}</Text> : null}
        {due ? (
          <Text variant="secondary" color={action.overdue ? 'redInk' : 'ink'}>
            {due}
          </Text>
        ) : null}
        {since ? <Text variant="secondary">{since}</Text> : null}
        {figuresTo ? (
          <Text variant="secondary" color="muted">
            {figuresTo}
          </Text>
        ) : null}
      </View>
      <Buttons>
        {shown ? (
          <Slot>
            <Button variant="ghost" label={text.buttons.why} accessibilityLabel={text.buttonFor(text.buttons.why, title)} onPress={onWhy} />
          </Slot>
        ) : null}
        {shown && canAct ? (
          <Slot>
            <Button
              variant="primary"
              label={text.buttons.done}
              accessibilityLabel={text.buttonFor(text.buttons.done, title)}
              onPress={onDone}
              loading={saving}
              disabled={busy}
            />
          </Slot>
        ) : null}
        {canAct ? (
          <Slot>
            <Button
              ref={dismissRef}
              variant="ghost"
              label={text.buttons.dismiss}
              accessibilityLabel={text.buttonFor(text.buttons.dismiss, title)}
              onPress={onDismiss}
              disabled={busy}
            />
          </Slot>
        ) : null}
      </Buttons>
      <Failure why={failure} />
    </Card>
  );
}

export type ResultLineProps = {
  action: Action;
  canAct: boolean;
  saving: boolean;
  busy: boolean;
  failure: TapFailure['why'] | null;
  focusRef: Ref<TextInstance>;
  onUndo: () => void;
};

/** A card answered this week or closed in the last 7 days: one line, with Undo for an answer (AC-7 to 9, 14). */
export function ResultLine({ action, canAct, saving, busy, failure, focusRef, onUndo }: ResultLineProps) {
  const title = titleOf(action);
  const undo = canAct && !action.closed && action.answer?.canUndo;
  return (
    <Card style={styles.card}>
      <View style={styles.stack}>
        <Text variant="cardTitle">{title}</Text>
        <Text ref={focusRef} {...titleFocusProps}>
          {resultText(action)}
        </Text>
      </View>
      {undo ? (
        <Buttons>
          <Slot>
            <Button
              variant="ghost"
              label={text.buttons.undo}
              accessibilityLabel={text.buttonFor(text.buttons.undo, title)}
              onPress={onUndo}
              loading={saving}
              disabled={busy}
            />
          </Slot>
        </Buttons>
      ) : null}
      <Failure why={failure} />
    </Card>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.md },
  stack: { gap: space.xs },
  buttons: { flexDirection: 'row', flexWrap: 'wrap', gap: space.sm },
  slot: { flexGrow: 1, flexBasis: 96 },
});
