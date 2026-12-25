import { FEEDBACK_ANSWERS, type FeedbackAnswer, type VitalDetail } from '@aiba/shared';
import { useEffect, useRef, useState } from 'react';
import { Platform, Pressable, StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { InlineAlert, Text, colors, focusRing, radii, space, TOUCH_TARGET } from '../../ui';
import { vitalRpc } from './useVital';

const page = copy.health.page;
const RATING_CHANGED = 'AIB71';

export type FeedbackProps = { detail: VitalDetail; businessId: string; onChanged: () => Promise<void> };

/**
 * "Does this rating feel right?" (AC-13): three answers as one radio group, saved for the rating shown. One request at
 * a time. If the rating changed meanwhile (`AIB71`), the page loads the new one and says so; any other failure keeps
 * the choice open. Nothing is logged.
 */
export function Feedback({ detail, businessId, onChanged }: FeedbackProps) {
  /** This session's saved answer; undefined = the server's. */
  const [chosen, setChosen] = useState<FeedbackAnswer | undefined>(undefined);
  const [notice, setNotice] = useState<'failed' | 'changed' | null>(null);
  const [saving, setSaving] = useState(false);
  const sending = useRef(false);
  const alive = useRef(true);
  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
    };
  }, []);

  // A new rating or a new stored answer from the server replaces this session's answer.
  const serverKey = `${detail.vital.key}|${detail.vital.rating}|${detail.answer}`;
  const [prevKey, setPrevKey] = useState(serverKey);
  if (prevKey !== serverKey) {
    setPrevKey(serverKey);
    setChosen(undefined);
  }

  const rating = detail.vital.rating;
  if (!rating) return null;
  const checked = chosen ?? detail.answer;

  const choose = async (answer: FeedbackAnswer) => {
    if (sending.current) return;
    sending.current = true;
    setSaving(true);
    let next: typeof notice = 'failed';
    try {
      const { code } = await vitalRpc('save_health_feedback', {
        p_business_id: businessId,
        p_vital: detail.vital.key,
        p_rating: rating,
        p_answer: answer,
      });
      if (code === null) {
        next = null;
        if (alive.current) setChosen(answer);
      } else if (code === RATING_CHANGED) {
        next = 'changed';
        if (alive.current) setNotice(next);
        await onChanged();
      }
    } catch {
      next = 'failed';
    } finally {
      sending.current = false;
      if (alive.current) {
        setNotice(next);
        setSaving(false);
      }
    }
  };

  let message: string | null = null;
  if (notice === 'failed') message = page.saveFailed;
  else if (notice === 'changed') message = page.changed;
  else if (checked) message = page.thanks;

  return (
    <View style={styles.block}>
      <Text variant="cardTitle" accessibilityRole="header">
        {page.question}
      </Text>
      <View
        accessibilityRole="radiogroup"
        accessibilityLabel={page.question}
        accessibilityState={{ busy: saving }}
        aria-busy={saving}
        style={styles.group}
      >
        {FEEDBACK_ANSWERS.map((answer) => (
          <Radio
            key={answer}
            label={page.answers[answer]}
            checked={checked === answer}
            onSelect={() => void choose(answer)}
          />
        ))}
      </View>
      {message ? (
        <View accessibilityLiveRegion="polite">
          {notice === 'failed' ? <InlineAlert variant="error" message={message} /> : <Text>{message}</Text>}
        </View>
      ) : null}
    </View>
  );
}

/** A radio that works by touch, Enter and Space (react-native-web presses only buttons with Space). */
function Radio({ label, checked, onSelect }: { label: string; checked: boolean; onSelect: () => void }) {
  const [focused, setFocused] = useState(false);
  const webKeys: object =
    Platform.OS === 'web'
      ? {
          onKeyDown: (e: { key: string; preventDefault(): void }) => {
            if (e.key !== ' ' && e.key !== 'Spacebar') return;
            e.preventDefault();
            onSelect();
          },
        }
      : {};
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityLabel={label}
      accessibilityState={{ checked }}
      aria-checked={checked}
      onPress={onSelect}
      onFocus={() => setFocused(true)}
      onBlur={() => setFocused(false)}
      style={[styles.radio, checked && styles.radioOn, focused && focusRing]}
      {...webKeys}
    >
      <Text color="blue" aria-hidden importantForAccessibility="no" accessibilityElementsHidden>
        {checked ? '●' : '○'}
      </Text>
      <Text style={styles.label}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  block: { gap: space.md },
  group: { gap: space.sm },
  radio: {
    minHeight: TOUCH_TARGET,
    flexDirection: 'row',
    alignItems: 'center',
    gap: space.sm,
    paddingHorizontal: space.md,
    borderRadius: radii.control,
    borderWidth: 1,
    borderColor: colors.lineStrong,
    backgroundColor: colors.surface,
  },
  radioOn: { borderColor: colors.blue, backgroundColor: colors.bluePale },
  label: { flexShrink: 1 },
});
