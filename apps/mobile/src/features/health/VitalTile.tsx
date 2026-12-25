import type { Vital, VitalRating } from '@aiba/shared';
import { router } from 'expo-router';
import { useState } from 'react';
import { Platform, Pressable, StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Card, Chip, Text, focusRing, space, type ChipVariant, type ColorToken } from '../../ui';
import { figureText, vitalName, whyText } from './healthText';

const text = copy.health;

/** Chip colour and a glyph per rating: the words carry the meaning, the shape repeats it (never colour alone). */
export const RATING_LOOK: Record<VitalRating, { chip: ChipVariant; glyph: string; color: ColorToken }> = {
  healthy: { chip: 'good', glyph: '✓', color: 'greenInk' },
  watch: { chip: 'watch', glyph: '!', color: 'amber' },
  act_now: { chip: 'act', glyph: '▲', color: 'red' },
};

export type VitalTileProps = {
  vital: Vital;
  /** Below this width the tiles go one per row; grows with the font scale. */
  minWidth: number;
  /** 06b D4: the vital has an open card on Today ("On your list, due Thu"). */
  listLine?: string;
};

/**
 * One vital on Today: name, rating chip, figure and the one-line reason, read out as one item. A button that opens the
 * vital's page, also when it is not rated (the page gives the reason).
 */
export function VitalTile({ vital, minWidth, listLine }: VitalTileProps) {
  const [focused, setFocused] = useState(false);
  const name = vitalName(vital.key);
  const reason = whyText(vital.why);
  const figure = figureText(vital.figure);
  const rating = vital.rating;
  const fromBooks = vital.key === 'cash' && figure ? text.fromBooks : null;
  const spoken = [`${name}: ${rating ? text.ratings[rating] : reason}`, figure?.spoken, fromBooks, rating ? reason : null, listLine]
    .filter(Boolean)
    .join('. ');
  // Android reads the exact rupee amount. On the web no label is set: the browser names the button by its visible words,
  // so voice control matches them.
  const label = Platform.OS === 'web' ? undefined : spoken;

  return (
    <Card style={[styles.tile, { minWidth }, focused && focusRing]}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={label}
        onPress={() => router.push(`/health/${vital.key}`)}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        style={styles.stack}
      >
        <Text variant="cardTitle">{name}</Text>
        {rating ? (
          <View style={styles.rating}>
            <Text
              variant="chip"
              color={RATING_LOOK[rating].color}
              aria-hidden
              importantForAccessibility="no"
              accessibilityElementsHidden
            >
              {RATING_LOOK[rating].glyph}
            </Text>
            <Chip variant={RATING_LOOK[rating].chip} label={text.ratings[rating]} />
          </View>
        ) : null}
        {figure ? <Text variant="hero">{figure.shown}</Text> : null}
        {fromBooks ? (
          <Text variant="secondary" color="muted">
            {fromBooks}
          </Text>
        ) : null}
        <Text variant="secondary">{reason}</Text>
        {listLine ? (
          <Text variant="secondary" color="blue">
            {listLine}
          </Text>
        ) : null}
      </Pressable>
    </Card>
  );
}

const styles = StyleSheet.create({
  tile: { flexGrow: 1, flexShrink: 1, flexBasis: '45%' },
  stack: { gap: space.xs },
  rating: { flexDirection: 'row', flexWrap: 'wrap', alignItems: 'center', gap: space.xs },
});
