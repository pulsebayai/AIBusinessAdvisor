import { useEffect, useRef, useState } from 'react';
import { AccessibilityInfo, Platform, StyleSheet, View } from 'react-native';

import { Text } from './Text';
import { space, type ColorToken } from './tokens';

export type FreshnessLineProps = {
  state: 'synced' | 'stale' | 'never' | 'checking' | 'partial';
  text: string;
  /** Screen-reader wording when it differs from the visible text (full day and month names). */
  spokenText?: string;
};

/** On web, the hidden live-region text is cleared this long after an announcement (03 A1-15). */
const LIVE_CLEAR_MS = 2000;

const look: Record<FreshnessLineProps['state'], { icon: string; color: ColorToken }> = {
  synced: { icon: '✓', color: 'greenInk' },
  stale: { icon: '◷', color: 'amber' },
  checking: { icon: '◷', color: 'amber' },
  /** Some figures being checked (03): ◐ U+25D0, distinct from the ◷ of checking/stale. */
  partial: { icon: '\u25D0', color: 'amber' },
  never: { icon: '○', color: 'muted' },
};

/**
 * Icon + text, never a coloured dot alone. Read as "Data status: {spokenText ?? text}".
 * Not interactive (no role, not a Tab stop). When `state` changes (never on first render or a
 * time-only change) the new line is announced politely once: native via
 * `AccessibilityInfo.announceForAccessibility`, web via a visually hidden `aria-live` node,
 * whose text is cleared 2 s after each announcement so it never keeps an old claim (03 A1-15).
 * The visible line itself is not a live region.
 */
export function FreshnessLine({ state, text, spokenText }: FreshnessLineProps) {
  const { icon, color } = look[state];
  const name = `Data status: ${spokenText ?? text}`;
  // Web: the hidden live node's words change only when `state` changes (adjusted during
  // render, React's pattern for state derived from a prop change).
  const [webAnnouncement, setWebAnnouncement] = useState({ state, text: '' });
  if (Platform.OS === 'web' && webAnnouncement.state !== state) {
    setWebAnnouncement({ state, text: name });
  }

  // Web: clear the hidden text 2 s after each announcement; a new announcement restarts the
  // wait, and an unmount cancels it.
  useEffect(() => {
    if (webAnnouncement.text === '') return;
    const timer = setTimeout(() => {
      setWebAnnouncement((a) => (a.text === '' ? a : { state: a.state, text: '' }));
    }, LIVE_CLEAR_MS);
    return () => clearTimeout(timer);
  }, [webAnnouncement]);

  // Native: announce once per state change, never on the first render.
  const prevState = useRef(state);
  useEffect(() => {
    if (prevState.current === state) return;
    prevState.current = state;
    if (Platform.OS !== 'web') AccessibilityInfo.announceForAccessibility(name);
    // `name` is a dependency only so the announcement uses the current words; a text-only
    // change returns early above.
  }, [state, name]);

  return (
    <>
      <View accessible accessibilityLabel={name} style={styles.row}>
        <Text variant="secondary" color={color} aria-hidden importantForAccessibility="no">
          {icon}
        </Text>
        <Text variant="secondary" color={color} style={styles.text}>
          {text}
        </Text>
      </View>
      {Platform.OS === 'web' ? (
        <View aria-live="polite" style={styles.visuallyHidden}>
          <Text variant="secondary">{webAnnouncement.text}</Text>
        </View>
      ) : null}
    </>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'flex-start', gap: space.xs },
  text: { flex: 1 },
  visuallyHidden: {
    position: 'absolute',
    width: 1,
    height: 1,
    margin: -1,
    padding: 0,
    overflow: 'hidden',
  },
});
