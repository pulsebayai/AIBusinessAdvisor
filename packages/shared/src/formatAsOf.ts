/**
 * Formats an "as of" instant for the owner (02 spec, UX › `{when}` format).
 * Always Asia/Kolkata (UTC+05:30, fixed, no DST), whatever the device zone. No `Intl`:
 * its `en-IN` output differs between Hermes and web. Pure; loads standalone.
 */

const IST_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;
const NBSP = '\u00a0';

const WEEKDAYS_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const WEEKDAYS_LONG = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];
const MONTHS_SHORT = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const MONTHS_LONG = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

type IstParts = {
  /** Days since 1970-01-01 on the IST calendar. */
  dayNumber: number;
  year: number;
  month: number;
  day: number;
  weekday: number;
  hours: number;
  minutes: number;
};

function istParts(ms: number): IstParts {
  // Shift to IST, then read the UTC fields of the shifted instant (device zone ignored).
  const shifted = new Date(ms + IST_OFFSET_MS);
  return {
    dayNumber: Math.floor((ms + IST_OFFSET_MS) / DAY_MS),
    year: shifted.getUTCFullYear(),
    month: shifted.getUTCMonth(),
    day: shifted.getUTCDate(),
    weekday: shifted.getUTCDay(),
    hours: shifted.getUTCHours(),
    minutes: shifted.getUTCMinutes(),
  };
}

function clock(p: IstParts, space: string): string {
  const h12 = p.hours % 12 === 0 ? 12 : p.hours % 12;
  const mm = p.minutes < 10 ? `0${p.minutes}` : String(p.minutes);
  return `${h12}:${mm}${space}${p.hours < 12 ? 'AM' : 'PM'}`;
}

/**
 * Throws a RangeError for an unparseable `asOf` or an invalid `now` (never returns NaN text);
 * callers guard first. An `asOf` strictly later than `now` (device clock behind) always shows
 * the absolute date, never "today"/"yesterday"/"tomorrow".
 */
export function formatAsOf(asOf: string, now: Date): { text: string; spoken: string } {
  const asOfMs = Date.parse(asOf);
  const nowMs = now.getTime();
  if (!Number.isFinite(asOfMs)) throw new RangeError('formatAsOf: invalid asOf');
  if (!Number.isFinite(nowMs)) throw new RangeError('formatAsOf: invalid now');
  const a = istParts(asOfMs);
  const n = istParts(nowMs);
  const textTime = clock(a, NBSP);
  const spokenTime = clock(a, ' ');
  const future = asOfMs > nowMs;

  if (!future && a.dayNumber === n.dayNumber) {
    return { text: `today, ${textTime}`, spoken: `today, ${spokenTime}` };
  }
  if (!future && a.dayNumber === n.dayNumber - 1) {
    return {
      text: `yesterday, ${textTime}`,
      spoken: `yesterday, ${spokenTime}`,
    };
  }
  if (a.year === n.year) {
    return {
      text: `${WEEKDAYS_SHORT[a.weekday]} ${a.day} ${MONTHS_SHORT[a.month]}, ${textTime}`,
      spoken: `${WEEKDAYS_LONG[a.weekday]} ${a.day} ${MONTHS_LONG[a.month]}, ${spokenTime}`,
    };
  }
  return {
    text: `${a.day} ${MONTHS_SHORT[a.month]} ${a.year}, ${textTime}`,
    spoken: `${a.day} ${MONTHS_LONG[a.month]} ${a.year}, ${spokenTime}`,
  };
}

/** The day of an instant in Indian time, in words: "25 December 2026". Throws a RangeError if invalid. */
export function formatDay(at: string): string {
  const ms = Date.parse(at);
  if (!Number.isFinite(ms)) throw new RangeError('formatDay: invalid time');
  const p = istParts(ms);
  return `${p.day} ${MONTHS_LONG[p.month]} ${p.year}`;
}
