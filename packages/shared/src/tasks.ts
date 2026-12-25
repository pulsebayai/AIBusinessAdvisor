/**
 * All tasks (06c): the cards of `toActions` grouped by day. Pure, no texts. Groups in order: Overdue · each day that
 * has a card, in date order (Monday to Saturday of today's week, plus the due day of an open card outside it) ·
 * Waiting for a place · Earlier. Within a group: open, then answered, then closed cards, each in the server's order;
 * in Earlier: this week's answers, then earlier weeks' answers, then closed cards. A card is never changed (a hidden
 * one keeps its reason).
 */
import { weekDays, type Action, type Actions } from './actions';

/** One row of All tasks: the card itself. */
export type Task = Action;
export type TaskGroupKey = 'overdue' | 'waiting' | 'earlier' | string;
export type TaskGroup = { key: TaskGroupKey; items: Task[] };
export type Tasks = { groups: TaskGroup[] };

/** `today` is the IST day (YYYY-MM-DD), as given to `toActions`. */
export function toTasks(actions: Actions, today: string): Tasks {
  const week = new Set(weekDays(today));
  const overdue: Task[] = [];
  const byDay = new Map<string, Task[]>();
  const earlier: Task[] = [];

  const onDay = (day: string, a: Action) => {
    const list = byDay.get(day);
    if (list) list.push(a);
    else byDay.set(day, [a]);
  };
  // An answered or closed card: its due day in this week; with no due day, the day it was answered or closed when
  // that is Monday to Saturday of this week; else Earlier.
  const place = (a: Action, done: string | null) => {
    const day = a.due ?? done;
    if (day !== null && week.has(day)) onDay(day, a);
    else earlier.push(a);
  };
  for (const a of actions.open) {
    if (a.overdue) overdue.push(a);
    else if (a.due !== null) onDay(a.due, a);
    else earlier.push(a);
  }
  for (const a of actions.answered) place(a, a.answer?.on ?? null);
  earlier.push(...actions.earlier);
  for (const a of actions.closed) place(a, a.closed?.on ?? null);

  const groups: TaskGroup[] = [];
  const add = (key: TaskGroupKey, items: Task[]) => {
    if (items.length > 0) groups.push({ key, items });
  };
  add('overdue', overdue);
  for (const d of [...byDay.keys()].sort()) add(d, byDay.get(d) ?? []);
  add('waiting', [...actions.held]);
  add('earlier', earlier);
  return { groups };
}
