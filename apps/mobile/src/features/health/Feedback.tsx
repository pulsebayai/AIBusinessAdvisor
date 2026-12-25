import { FEEDBACK_ANSWERS, type FeedbackAnswer, type VitalDetail } from '@aiba/shared';
import { useEffect, useRef, useState, type ComponentRef, type Ref } from 'react';
import { Platform, Pressable, StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, InlineAlert, Text, colors, focusRing, radii, space, TOUCH_TARGET } from '../../ui';
import { supabase } from '../../lib/supabase';
import { settle } from './useVital';

const page = copy.health.page;
const RATING_CHANGED = 'AIB71';

export type FeedbackProps = { detail: VitalDetail; businessId: string; onChanged: () => Promise<boolean> };

type Notice = 'failed' | 'changed' | 'loadFailed' | null;

/**
 * "Does this rating feel right?" (AC-13): three answers as one radio group, saved for the rating shown. One request at
 * a time. If the rating changed meanwhile (`AIB71`), the page loads the new one and says so; the old choices stay
 * disabled until it has arrived (if that load fails: say so, with "Try again"). Any other failure keeps the choice
 * open. A save that ends after the rating shown has changed answers nothing on screen. Nothing is logged.
 */
export function Feedback({ detail, businessId, onChanged }: FeedbackProps) {
  /** This session's saved answer; undefined = the server's. */
  const [chosen, setChosen] = useState<FeedbackAnswer | undefined>(undefined);
  const [notice, setNotice] = useState<Notice>(null);
  const [saving, setSaving] = useState(false);
  /** After AIB71: the old choices wait for the new rating. */
  const [locked, setLocked] = useState(false);
  const [loading, setLoading] = useState(false);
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
  /** The rating on screen now, read when a save ends (fix C). */
  const ratingKey = `${detail.vital.key}|${detail.vital.rating}`;
  const shownRating = useRef(ratingKey);
  useEffect(() => {
    shownRating.current = ratingKey;
  }, [ratingKey]);

  const rating = detail.vital.rating;
  if (!rating) return null;
  const checked = chosen ?? detail.answer;

  /** Loads the new rating after AIB71; the choices open again only once it has arrived. */
  const loadNew = async () => {
    setLoading(true);
    const good = await onChanged();
    if (!alive.current) return;
    setLoading(false);
    if (good) {
      setLocked(false);
      setNotice('changed');
    } else {
      setNotice('loadFailed');
    }
  };

  const choose = async (answer: FeedbackAnswer) => {
    if (sending.current || locked) return;
    sending.current = true;
    setSaving(true);
    const savedFor = shownRating.current;
    let next: Notice = 'failed';
    let changed = false;
    try {
      const { code } = await settle(
        supabase.rpc('save_health_feedback', {
          p_business_id: businessId,
          p_vital: detail.vital.key,
          p_rating: rating,
          p_answer: answer,
        }),
      );
      if (code === null) {
        next = null;
        // Saved for the rating that was shown; a newer rating on screen is not answered by it.
        if (alive.current && shownRating.current === savedFor) setChosen(answer);
      } else if (code === RATING_CHANGED) {
        next = 'changed';
        changed = true;
      }
    } catch {
      next = 'failed';
    } finally {
      sending.current = false;
      if (alive.current) {
        setNotice(next);
        setSaving(false);
        if (changed) setLocked(true);
      }
    }
    if (changed && alive.current) await loadNew();
  };

  let message: string | null = null;
  if (notice === 'failed') message = page.saveFailed;
  else if (notice === 'loadFailed') message = page.loadFailed;
  else if (notice === 'changed') message = page.changed;
  else if (checked) message = page.thanks;

  return (
    <View style={styles.block}>
      <Text variant="cardTitle" accessibilityRole="header" nativeID={QUESTION_ID}>
        {page.question}
      </Text>
      <RadioGroup
        value={checked ?? null}
        disabled={locked}
        busy={saving || loading}
        onSelect={(answer) => void choose(answer)}
      />
      <View accessibilityLiveRegion="polite" aria-live="polite">
        {message ? (
          notice === 'failed' || notice === 'loadFailed' ? (
            <InlineAlert variant="error" message={message} />
          ) : (
            <Text>{message}</Text>
          )
        ) : null}
      </View>
      {notice === 'loadFailed' ? (
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={() => void loadNew()} loading={loading} />
      ) : null}
    </View>
  );
}

const QUESTION_ID = 'health-feedback-question';
type RadioHandle = ComponentRef<typeof Pressable>;
const ARROWS: Record<string, 1 | -1> = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 };

type RadioGroupProps = {
  value: FeedbackAnswer | null;
  disabled: boolean;
  busy: boolean;
  onSelect: (answer: FeedbackAnswer) => void;
};

/**
 * The three answers. Named by the question's heading (not a second copy of its text). On the web one tab stop (the
 * checked answer, else the one last focused, else the first), and arrow keys move focus without choosing or sending.
 */
function RadioGroup({ value, disabled, busy, onSelect }: RadioGroupProps) {
  const web = Platform.OS === 'web';
  const refs = useRef<(RadioHandle | null)[]>([]);
  const [focusAt, setFocusAt] = useState<number | null>(null);
  const checkedAt = value ? FEEDBACK_ANSWERS.indexOf(value) : -1;
  const stop = focusAt ?? (checkedAt >= 0 ? checkedAt : 0);
  const move = (from: number, by: 1 | -1) => {
    const to = (from + by + FEEDBACK_ANSWERS.length) % FEEDBACK_ANSWERS.length;
    setFocusAt(to);
    refs.current[to]?.focus();
  };
  const groupProps: object = web ? { 'aria-labelledby': QUESTION_ID } : { accessibilityLabelledBy: QUESTION_ID };
  return (
    <View
      accessibilityRole="radiogroup"
      accessibilityState={{ busy }}
      aria-busy={busy}
      style={styles.group}
      {...groupProps}
    >
      {FEEDBACK_ANSWERS.map((answer, i) => (
        <Radio
          key={answer}
          ref={(el) => {
            refs.current[i] = el;
          }}
          label={page.answers[answer]}
          checked={value === answer}
          disabled={disabled}
          tabStop={i === stop}
          onSelect={() => onSelect(answer)}
          onFocus={() => setFocusAt(i)}
          onArrow={(by) => move(i, by)}
        />
      ))}
    </View>
  );
}

type RadioProps = {
  ref: Ref<RadioHandle>;
  label: string;
  checked: boolean;
  disabled: boolean;
  tabStop: boolean;
  onSelect: () => void;
  onFocus: () => void;
  onArrow: (by: 1 | -1) => void;
};

/** A radio that works by touch, Enter and Space (react-native-web presses only buttons with Space), arrows on the web. */
function Radio({ ref, label, checked, disabled, tabStop, onSelect, onFocus, onArrow }: RadioProps) {
  const [focused, setFocused] = useState(false);
  const webProps: object =
    Platform.OS === 'web'
      ? {
          tabIndex: tabStop ? 0 : -1,
          onKeyDown: (e: { key: string; preventDefault(): void }) => {
            const by = ARROWS[e.key];
            if (by) {
              e.preventDefault();
              onArrow(by);
              return;
            }
            if (e.key !== ' ' && e.key !== 'Spacebar') return;
            e.preventDefault();
            if (!disabled) onSelect();
          },
        }
      : {};
  return (
    <Pressable
      ref={ref}
      accessibilityRole="radio"
      accessibilityLabel={label}
      accessibilityState={{ checked, disabled }}
      aria-checked={checked}
      aria-disabled={disabled}
      disabled={disabled}
      onPress={onSelect}
      onFocus={() => {
        setFocused(true);
        onFocus();
      }}
      onBlur={() => setFocused(false)}
      style={[styles.radio, checked && styles.radioOn, disabled && styles.radioOff, focused && focusRing]}
      {...webProps}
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
  radioOff: { opacity: 0.6 },
  label: { flexShrink: 1 },
});
