import type { Action, Actions } from '@aiba/shared';
import { router } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { AccessibilityInfo, Platform, StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { InlineAlert, Text, space } from '../../ui';
import { OpenCard, ResultLine } from './ActionCard';
import { titleOf } from './actionText';
import { DismissSheet } from './DismissSheet';
import type { DismissReason, Largest, TapFailure, TapKind } from './useActions';
import { WeekRow } from './WeekRow';

const text = copy.actions;

export type ActionsSectionProps = {
  actions: Actions;
  largest: Largest;
  /** IST day, YYYY-MM-DD. */
  today: string;
  /** The owner: Done, Dismiss and Undo. */
  canAct: boolean;
  onTap: (id: string, tap: TapKind, reason?: DismissReason) => void;
  saving: string | null;
  failed: TapFailure | null;
};

/** The card's own page; the address holds the card type only (AC-18). */
const pageOf = (a: Action) => `/action/${a.type.replace(/_/g, '-')}`;

function focus(el: TextInstance | undefined) {
  if (!el) return;
  if (Platform.OS === 'web') (el as unknown as { focus?: () => void }).focus?.();
  else AccessibilityInfo.sendAccessibilityEvent(el, 'focus');
}

/**
 * "To do this week" on Today (06b): the week row, the open cards in 06a's order, the cards answered or closed this
 * week as one line each, and how many wait for a place. With no card open or answered, one line that claims nothing.
 * Taps go to Today (`onTap`); after a saved tap focus moves to the card's result (AC-17).
 */
export function ActionsSection({ actions, largest, today, canAct, onTap, saving, failed }: ActionsSectionProps) {
  const [dismissing, setDismissing] = useState<Action | null>(null);
  const targets = useRef(new Map<string, TextInstance>());
  const pending = useRef<string | null>(null);
  const { open, answered, closed, waiting } = actions;

  useEffect(() => {
    const id = pending.current;
    if (!id || saving !== null) return;
    pending.current = null;
    if (failed?.id === id) return;
    focus(targets.current.get(id));
  }, [actions, saving, failed]);

  const refFor = (id: string) => (el: TextInstance | null) => {
    if (el) targets.current.set(id, el);
    else targets.current.delete(id);
  };
  const tap = (id: string, kind: TapKind, reason?: DismissReason) => {
    pending.current = id;
    if (reason) onTap(id, kind, reason);
    else onTap(id, kind);
  };
  const failureOf = (id: string) => (failed?.id === id ? failed.why : null);
  const all = [...open, ...answered, ...closed];
  const stray = failed && !all.some((a) => a.id === failed.id) ? failed.why : null;
  const anyCard = all.length > 0;
  const noAction = open.length === 0 && answered.length === 0;

  return (
    <View style={styles.section}>
      {anyCard ? (
        <>
          <Text variant="eyebrow" color="muted" accessibilityRole="header">
            {text.heading}
          </Text>
          <WeekRow today={today} open={open} />
        </>
      ) : null}
      {open.map((a) => (
        <OpenCard
          key={a.id}
          action={a}
          largest={largest[a.id]}
          canAct={canAct}
          saving={saving === a.id}
          busy={saving !== null}
          failure={failureOf(a.id)}
          focusRef={refFor(a.id)}
          onWhy={() => router.push(pageOf(a) as never)}
          onDone={() => tap(a.id, 'done')}
          onDismiss={() => setDismissing(a)}
        />
      ))}
      {[...answered, ...closed].map((a) => (
        <ResultLine
          key={a.id}
          action={a}
          canAct={canAct}
          saving={saving === a.id}
          busy={saving !== null}
          failure={failureOf(a.id)}
          focusRef={refFor(a.id)}
          onUndo={() => tap(a.id, 'undo')}
        />
      ))}
      {stray ? <InlineAlert variant="error" message={stray === 'too_late' ? text.tooLate : text.couldntSave} /> : null}
      {noAction ? <Text>{text.noAction}</Text> : null}
      {waiting > 0 ? (
        <Text variant="secondary" color="muted">
          {text.waiting(waiting)}
        </Text>
      ) : null}
      <DismissSheet
        title={dismissing ? titleOf(dismissing) : null}
        onCancel={() => setDismissing(null)}
        onChoose={(reason) => {
          const a = dismissing;
          setDismissing(null);
          if (a) tap(a.id, 'dismiss', reason);
        }}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  section: { gap: space.md },
});
