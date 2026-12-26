import type { Health, HealthBand, VitalKey } from '@aiba/shared';
import { useState } from 'react';
import { Pressable, StyleSheet, View, useWindowDimensions } from 'react-native';

import { copy } from '../../copy';
import { Card, Chip, Text, colors, focusRing, radii, space, TOUCH_TARGET, type ChipVariant } from '../../ui';
import { scoreLine } from './healthText';
import { PointsTable } from './PointsTable';
import { VitalTile } from './VitalTile';

const text = copy.health;

const BAND_CHIP: Record<HealthBand, ChipVariant> = { healthy: 'good', fair: 'watch', needs_attention: 'act' };
/** Narrowest tile at 100% text; two tiles fit side by side on a 360 dp phone, one at 320 or with large text. */
const TILE_MIN_WIDTH = 140;

export type HealthSectionProps = {
  health: Health;
  /** 06b D4: a line for each vital with an open card ("On your list, due Thu"). */
  listLines?: Partial<Record<VitalKey, string>>;
};

/** The health section on Today (05b): the score or why there is none, four vitals, and how the score is worked out. */
export function HealthSection({ health, listLines }: HealthSectionProps) {
  const [open, setOpen] = useState(false);
  const [focused, setFocused] = useState(false);
  const { fontScale } = useWindowDimensions();
  const { score } = health;
  const line = scoreLine(health);

  return (
    <View style={styles.section}>
      <Card>
        <View style={styles.stack} accessibilityLiveRegion="polite">
          <Text variant="eyebrow" color="muted" accessibilityRole="header">
            {text.eyebrow}
          </Text>
          {score ? (
            <>
              <View style={styles.scoreRow}>
                <Text variant="hero">{text.scoreOf(score.value)}</Text>
                <Chip variant={BAND_CHIP[score.band]} label={text.bands[score.band]} />
              </View>
              <ScoreBar value={score.value} />
            </>
          ) : health.mismatch ? (
            <Text>{text.mismatch}</Text>
          ) : (
            <>
              <Text variant="cardTitle">{text.noScore}</Text>
              <Text variant="secondary">{text.ratedSoFar(health.rated, health.needed)}</Text>
            </>
          )}
          {line ? <Text>{line}</Text> : null}
          {health.provisional ? (
            <Text variant="secondary" color="muted">
              {text.provisional}
            </Text>
          ) : null}
        </View>
      </Card>

      <View style={styles.tiles}>
        {health.vitals.map((v) => (
          <VitalTile
            key={v.key}
            vital={v}
            minWidth={TILE_MIN_WIDTH * Math.max(1, fontScale)}
            listLine={listLines?.[v.key]}
          />
        ))}
      </View>

      <Pressable
        accessibilityRole="button"
        accessibilityLabel={text.how}
        accessibilityState={{ expanded: open }}
        aria-expanded={open}
        onPress={() => setOpen((o) => !o)}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        style={[styles.how, focused && focusRing]}
      >
        <Text variant="cardTitle" color="blue" style={styles.howLabel}>
          {text.how}
        </Text>
        <Text variant="cardTitle" color="blue" aria-hidden importantForAccessibility="no" accessibilityElementsHidden>
          {open ? '▴' : '▾'}
        </Text>
      </Pressable>
      {open ? (
        <Card>
          <PointsTable health={health} />
        </Card>
      ) : null}
    </View>
  );
}

/** The score as a plain bar; the words above carry it, so screen readers skip the bar. */
function ScoreBar({ value }: { value: number }) {
  const width = `${Math.min(100, Math.max(0, value))}%` as const;
  return (
    <View
      style={styles.track}
      aria-hidden
      accessibilityElementsHidden
      importantForAccessibility="no-hide-descendants"
    >
      <View style={[styles.fill, { width }]} />
    </View>
  );
}

const styles = StyleSheet.create({
  section: { gap: space.md },
  stack: { gap: space.sm },
  scoreRow: { flexDirection: 'row', flexWrap: 'wrap', alignItems: 'center', columnGap: space.md, rowGap: space.xs },
  track: { height: 8, borderRadius: radii.chip, backgroundColor: colors.line, overflow: 'hidden' },
  fill: { height: '100%', backgroundColor: colors.blue },
  tiles: { flexDirection: 'row', flexWrap: 'wrap', gap: space.md },
  how: {
    minHeight: TOUCH_TARGET,
    flexDirection: 'row',
    alignItems: 'center',
    gap: space.sm,
    alignSelf: 'flex-start',
    paddingHorizontal: space.xs,
    borderRadius: radii.control,
  },
  howLabel: { flexShrink: 1 },
});
