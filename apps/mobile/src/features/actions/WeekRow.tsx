import { weekDays, type Action } from '@aiba/shared';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Text, colors, radii, space } from '../../ui';
import { dayText, weekdayText } from './actionText';

const text = copy.actions;

export type WeekRowProps = { today: string; open: Action[] };

/**
 * Monday to Saturday of this week (D2: shows the week, does not filter). Today has a border and a day with a card due
 * a dot; both are also in each day's spoken label ("Thu 24 Dec, today, 1 due"), never by colour alone.
 */
export function WeekRow({ today, open }: WeekRowProps) {
  return (
    <View style={styles.row}>
      {weekDays(today).map((day) => {
        const due = open.filter((a) => a.due === day).length;
        const isToday = day === today;
        const label = [dayText(day), isToday ? text.today : null, due > 0 ? text.dueCount(due) : null]
          .filter(Boolean)
          .join(', ');
        return (
          <View key={day} accessible accessibilityLabel={label} style={[styles.day, isToday && styles.today]}>
            <Text variant="secondary" color={isToday ? 'ink' : 'muted'}>
              {weekdayText(day)}
            </Text>
            <Text variant="cardTitle">{String(Number(day.slice(8)))}</Text>
            <Text
              variant="chip"
              color="blue"
              aria-hidden
              importantForAccessibility="no"
              accessibilityElementsHidden
            >
              {due > 0 ? '●' : ' '}
            </Text>
          </View>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', flexWrap: 'wrap', gap: space.xs },
  day: {
    flexGrow: 1,
    minWidth: 40,
    alignItems: 'center',
    paddingVertical: space.xs,
    borderRadius: radii.control,
    borderWidth: 2,
    borderColor: 'transparent',
  },
  today: { borderColor: colors.blue, backgroundColor: colors.bluePale },
});
