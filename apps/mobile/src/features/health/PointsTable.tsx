import { HEALTH_METHOD, type Health } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { colors, space, Text } from '../../ui';
import { vitalName } from './healthText';

const text = copy.health;
const MAX_POINTS = HEALTH_METHOD.points.healthy;

/** "How this is worked out": each vital, its rating and points, the total, and how the total gives the score. */
export function PointsTable({ health }: { health: Health }) {
  const rated = health.vitals.filter((v) => v.rating !== null);
  const sum = rated.reduce((total, v) => total + (v.points ?? 0), 0);
  const max = rated.length * MAX_POINTS;
  const { score } = health;

  return (
    <View style={styles.table}>
      <View style={[styles.row, styles.head]}>
        <Text variant="secondary" color="muted" style={styles.name}>
          {text.tableVital}
        </Text>
        <Text variant="secondary" color="muted" style={styles.cell}>
          {text.tableRating}
        </Text>
        <Text variant="secondary" color="muted" style={styles.cell}>
          {text.tablePoints}
        </Text>
      </View>
      {health.vitals.map((v) => (
        <View key={v.key} style={styles.row}>
          <Text style={styles.name}>{vitalName(v.key)}</Text>
          <Text style={styles.cell}>{v.rating ? text.ratings[v.rating] : text.notRated}</Text>
          <Text style={styles.cell}>{v.points !== null && v.rating ? String(v.points) : text.leftOutCell}</Text>
        </View>
      ))}
      <View style={[styles.row, styles.total]}>
        <Text variant="cardTitle" style={styles.name}>
          {text.total}
        </Text>
        <Text variant="cardTitle" style={styles.wide}>
          {text.totalPoints(sum, max)}
        </Text>
      </View>
      {score && max !== 100 ? <Text>{text.scaled(sum, max, score.value)}</Text> : null}
      <Text variant="secondary">{text.rule}</Text>
      <Text variant="secondary" color="muted">
        {text.leftOut}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  table: { gap: space.sm },
  row: { flexDirection: 'row', flexWrap: 'wrap', columnGap: space.md, rowGap: space.xs },
  head: { borderBottomWidth: 1, borderBottomColor: colors.line, paddingBottom: space.xs },
  total: { borderTopWidth: 1, borderTopColor: colors.line, paddingTop: space.xs },
  name: { flexGrow: 2, flexShrink: 1, flexBasis: 96 },
  cell: { flexGrow: 1, flexShrink: 1, flexBasis: 64 },
  wide: { flexGrow: 2, flexShrink: 1, flexBasis: 128 },
});
