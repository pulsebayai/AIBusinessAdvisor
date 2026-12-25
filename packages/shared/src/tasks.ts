/**
 * All tasks (06c): the cards of `toActions` grouped by day. Pure, no texts. Groups in order: Overdue · each day
 * Monday to Saturday of today's week that has a card · Waiting for a place · Earlier. Within a group: open, then
 * answered, then closed cards, each in the server's order. A card is never changed (a hidden one keeps its reason).
 */
import { weekDays, type Action, type Actions } from './actions';

/** One row of All tasks: the card itself. */
export type Task = Action;
export type TaskGroupKey = 'overdue' | 'waiting' | 'earlier' | string;
export type TaskGroup = { key: TaskGroupKey; items: Task[] };
export type Tasks = { groups: TaskGroup[] };

/** `today` is the IST day (YYYY-MM-DD), as given to `toActions`. */
export function toTasks(actions: Actions, today: string): Tasks {
  const days = weekDays(today);
  const overdue: Task[] = [];
  const byDay = new Map<string, Task[]>(days.map((d) => [d, []]));
  const earlier: Task[] = [];

  const place = (a: Action) => {
    const day = a.due ? byDay.get(a.due) : undefined;
    if (day) day.push(a);
    else earlier.push(a);
  };
  for (const a of actions.open) {
    if (a.overdue) overdue.push(a);
    else place(a);
  }
  actions.answered.forEach(place);
  actions.closed.forEach(place);

  const groups: TaskGroup[] = [];
  const add = (key: TaskGroupKey, items: Task[]) => {
    if (items.length > 0) groups.push({ key, items });
  };
  add('overdue', overdue);
  for (const d of days) add(d, byDay.get(d) ?? []);
  add('waiting', [...actions.held]);
  add('earlier', earlier);
  return { groups };
}
