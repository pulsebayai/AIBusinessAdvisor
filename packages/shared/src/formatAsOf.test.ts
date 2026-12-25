/**
 * 02 step 2 — `formatAsOf` (spec "UX flows & screens" › `{when}` format). UX-AC-2, 3, 4, 10.
 *
 * Contract (plan step 2, literal):
 *   export function formatAsOf(asOf: string, now: Date): { text: string; spoken: string }
 *   exported from './formatAsOf' and re-exported from './index'.
 * - Always Asia/Kolkata (UTC+05:30, fixed, no DST) whatever the device zone; no `Intl`.
 * - 12-hour clock, uppercase AM/PM, a NO-BREAK SPACE (U+00A0) before AM/PM in `text`
 *   ("8:42 AM", "12:05 AM", "12:00 PM"). No other no-break space.
 * - Day label from IST calendar dates of `asOf` vs `now`: same day → "today, …";
 *   previous day → "yesterday, …"; other date in the same IST year → "Sun 20 Dec, …";
 *   another year → "20 Dec 2025, …". `asOf` in the future (on a later IST day) → the
 *   absolute date, never "tomorrow".
 * - `spoken` uses full words: "today, 8:42 AM", "Sunday 20 December, 9:00 PM".
 *   The spec does not say whether `spoken` keeps the no-break space, so spoken strings are
 *   compared with U+00A0 normalised to a plain space (either is accepted).
 *
 * Device time zones (UTC, America/New_York, Asia/Kolkata): Jest gives each test file a copy of
 * `process.env`, so assigning `TZ` inside a test does not change the zone `Date` uses. The
 * zone block therefore runs `formatAsOf` in a child Node process started with `TZ=<zone>`
 * (the TS source is transpiled in the child with the repo's `typescript`), and a guard per
 * zone proves the child really ran in that zone. Fixed `now` values only; no real clock.
 */
import * as shared from './index';
import { formatAsOf, formatDay } from './formatAsOf';

// packages/shared has no Node types (lib es2022, types jest): reach Node APIs untyped.
type SpawnSync = (
  cmd: string,
  args: string[],
  opts: { cwd: string; env: Record<string, string | undefined>; encoding: 'utf8'; timeout: number },
) => { status: number | null; stdout: string; stderr: string; error?: Error };
const nodeProcess = (
  globalThis as unknown as {
    process: { execPath: string; env: Record<string, string | undefined> };
  }
).process;
const { spawnSync } = jest.requireActual<{ spawnSync: SpawnSync }>('child_process');

const NBSP = '\u00a0';
const spoken = (s: string) => s.replace(/\u00a0/g, ' ');

type Case = {
  name: string;
  asOf: string;
  now: string;
  text: string;
  spoken: string;
};

// All instants are UTC; IST = UTC + 05:30. 2026-12-20 is a Sunday, 2026-12-23 a Wednesday,
// 2026-01-05 a Monday.
const CASES: Case[] = [
  {
    name: 'UX-AC-2 same IST day → "today, 8:42 AM"',
    asOf: '2026-12-22T03:12:00Z', // 08:42 IST 22 Dec
    now: '2026-12-22T06:00:00Z', // 11:30 IST 22 Dec
    text: `today, 8:42${NBSP}AM`,
    spoken: 'today, 8:42 AM',
  },
  {
    name: 'UX-AC-3 previous IST day → "yesterday, 9:00 PM"',
    asOf: '2026-12-21T15:30:00Z', // 21:00 IST 21 Dec
    now: '2026-12-22T06:00:00Z',
    text: `yesterday, 9:00${NBSP}PM`,
    spoken: 'yesterday, 9:00 PM',
  },
  {
    name: 'UX-AC-3 other date, same IST year → "Sun 20 Dec, 9:00 PM"',
    asOf: '2026-12-20T15:30:00Z', // 21:00 IST Sun 20 Dec
    now: '2026-12-22T06:00:00Z',
    text: `Sun 20 Dec, 9:00${NBSP}PM`,
    spoken: 'Sunday 20 December, 9:00 PM',
  },
  {
    name: 'single-digit day is not zero-padded → "Mon 5 Jan, 10:15 AM"',
    asOf: '2026-01-05T04:45:00Z', // 10:15 IST Mon 5 Jan 2026
    now: '2026-12-22T06:00:00Z',
    text: `Mon 5 Jan, 10:15${NBSP}AM`,
    spoken: 'Monday 5 January, 10:15 AM',
  },
  {
    name: 'UX-AC-3 another year → "20 Dec 2025, 9:00 PM"',
    asOf: '2025-12-20T15:30:00Z', // 21:00 IST 20 Dec 2025
    now: '2026-12-22T06:00:00Z',
    text: `20 Dec 2025, 9:00${NBSP}PM`,
    spoken: '20 December 2025, 9:00 PM',
  },
  {
    name: 'UX-AC-3 future (1 h ahead, next IST day) → absolute date, never "tomorrow"',
    asOf: '2026-12-22T19:00:00Z', // 00:30 IST Wed 23 Dec
    now: '2026-12-22T18:00:00Z', // 23:30 IST Tue 22 Dec
    text: `Wed 23 Dec, 12:30${NBSP}AM`,
    spoken: 'Wednesday 23 December, 12:30 AM',
  },
  {
    name: 'UX-AC-4 IST date differs from the UTC date → "today, 12:05 AM"',
    asOf: '2026-12-21T18:35:00Z', // 00:05 IST 22 Dec
    now: '2026-12-22T06:00:00Z', // 11:30 IST 22 Dec
    text: `today, 12:05${NBSP}AM`,
    spoken: 'today, 12:05 AM',
  },
  {
    name: 'noon → "12:00 PM"',
    asOf: '2026-12-22T06:30:00Z', // 12:00 IST 22 Dec
    now: '2026-12-22T07:00:00Z',
    text: `today, 12:00${NBSP}PM`,
    spoken: 'today, 12:00 PM',
  },
  {
    name: 'UX-AC-10 23:58 IST → still "today"',
    asOf: '2026-12-22T15:30:00Z', // 21:00 IST 22 Dec
    now: '2026-12-22T18:28:00Z', // 23:58 IST 22 Dec
    text: `today, 9:00${NBSP}PM`,
    spoken: 'today, 9:00 PM',
  },
  {
    name: 'UX-AC-10 00:03 IST next day → "yesterday"',
    asOf: '2026-12-22T15:30:00Z',
    now: '2026-12-22T18:33:00Z', // 00:03 IST 23 Dec
    text: `yesterday, 9:00${NBSP}PM`,
    spoken: 'yesterday, 9:00 PM',
  },
  {
    name: 'previous day across the IST year boundary → "yesterday"',
    asOf: '2026-12-31T15:30:00Z', // 21:00 IST 31 Dec 2026
    now: '2027-01-01T06:00:00Z', // 11:30 IST 1 Jan 2027
    text: `yesterday, 9:00${NBSP}PM`,
    spoken: 'yesterday, 9:00 PM',
  },
  {
    name: 'two days back across the IST year boundary → date with year',
    asOf: '2026-12-30T15:30:00Z', // 21:00 IST 30 Dec 2026
    now: '2027-01-01T06:00:00Z',
    text: `30 Dec 2026, 9:00${NBSP}PM`,
    spoken: '30 December 2026, 9:00 PM',
  },
];

// Expected getTimezoneOffset() (minutes, UTC − local) on 2026-12-21T18:35Z per zone.
const ZONES: [string, number][] = [
  ['UTC', 0],
  ['America/New_York', 300],
  ['Asia/Kolkata', -330],
];

/** Child script: register a .ts loader (typescript transpile), call formatAsOf on every case. */
const CHILD = `
const fs = require('fs');
const ts = require('typescript');
require.extensions['.ts'] = (m, f) =>
  m._compile(ts.transpileModule(fs.readFileSync(f, 'utf8'), {
    fileName: f,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText, f);
const { formatAsOf } = require(process.argv[1]);
const cases = JSON.parse(process.argv[2]);
process.stdout.write(JSON.stringify({
  offset: new Date('2026-12-21T18:35:00Z').getTimezoneOffset(),
  results: cases.map((c) => formatAsOf(c.asOf, new Date(c.now))),
}));
`;

type ChildOut = { offset: number; results: { text: string; spoken: string }[] };

function runInZone(zone: string): ChildOut {
  const testPath = expect.getState().testPath ?? '';
  const dir = testPath.replace(/[\\/][^\\/]+$/, '');
  const res = spawnSync(
    nodeProcess.execPath,
    ['-e', CHILD, `${dir}/formatAsOf`, JSON.stringify(CASES)],
    { cwd: dir, env: { ...nodeProcess.env, TZ: zone }, encoding: 'utf8', timeout: 30_000 },
  );
  if (res.status !== 0) {
    throw new Error(`child (TZ=${zone}) exited ${res.status}: ${res.error?.message ?? ''}${res.stderr}`);
  }
  return JSON.parse(res.stdout) as ChildOut;
}

describe('in the test runner\'s own zone', () => {
  it.each(CASES)('$name', (c) => {
    const out = formatAsOf(c.asOf, new Date(c.now));
    expect(out.text).toBe(c.text);
    expect(spoken(out.spoken)).toBe(c.spoken);
  });

  it('never says "tomorrow", even for an as_of a few minutes ahead of the device clock', () => {
    // 00:05 IST 23 Dec vs device now 23:55 IST 22 Dec.
    const out = formatAsOf('2026-12-22T18:35:00Z', new Date('2026-12-22T18:25:00Z'));
    expect(out.text.toLowerCase()).not.toContain('tomorrow');
    expect(out.spoken.toLowerCase()).not.toContain('tomorrow');
    expect(out.text).toBe(`Wed 23 Dec, 12:05${NBSP}AM`);
  });

  it('uses exactly one no-break space, right before AM/PM, so "9:00 PM" never splits', () => {
    const { text } = formatAsOf('2026-12-20T15:30:00Z', new Date('2026-12-22T06:00:00Z'));
    expect(text.match(/\u00a0/g)).toHaveLength(1);
    expect(text).toMatch(/\d\u00a0(AM|PM)$/);
  });
});

describe.each(ZONES)('UX-AC-4 device time zone %s (child process)', (zone, offset) => {
  let out: ChildOut;
  beforeAll(() => {
    out = runInZone(zone);
  });

  it('guard: the child really ran in that zone', () => {
    expect(out.offset).toBe(offset);
  });

  it.each(CASES.map((c, i) => [c.name, i] as const))('%s', (_name, i) => {
    const c = CASES[i];
    expect(out.results[i].text).toBe(c.text);
    expect(spoken(out.results[i].spoken)).toBe(c.spoken);
  });
});

describe('export', () => {
  it('is re-exported from the package index', () => {
    expect(shared.formatAsOf).toBe(formatAsOf);
  });
});

/*
 * Review finding (02, UX-AC-3): any `as_of` later than `now` shows the absolute date, also on
 * the same IST day (spec: "An `as_of` in the future (device clock behind) shows the absolute
 * date"). Added by the tester 2026-12-22; the cases above are unchanged.
 */
describe('UX-AC-3 review: future on the same IST day → absolute date, never "today"', () => {
  // 2026-12-22 is a Tuesday.
  const FUTURE_SAME_DAY: Case[] = [
    {
      name: '10 min ahead (11:40 vs 11:30 IST 22 Dec)',
      asOf: '2026-12-22T06:10:00Z',
      now: '2026-12-22T06:00:00Z',
      text: `Tue 22 Dec, 11:40${NBSP}AM`,
      spoken: 'Tuesday 22 December, 11:40 AM',
    },
    {
      name: '1 s ahead (11:30:01 vs 11:30:00 IST 22 Dec)',
      asOf: '2026-12-22T06:00:01Z',
      now: '2026-12-22T06:00:00Z',
      text: `Tue 22 Dec, 11:30${NBSP}AM`,
      spoken: 'Tuesday 22 December, 11:30 AM',
    },
    {
      name: 'just after IST midnight, as_of late the same day (23:00 vs 00:05 IST 22 Dec)',
      asOf: '2026-12-22T17:30:00Z', // 23:00 IST 22 Dec
      now: '2026-12-21T18:35:00Z', // 00:05 IST 22 Dec
      text: `Tue 22 Dec, 11:00${NBSP}PM`,
      spoken: 'Tuesday 22 December, 11:00 PM',
    },
  ];

  it.each(FUTURE_SAME_DAY)('$name', (c) => {
    const out = formatAsOf(c.asOf, new Date(c.now));
    expect(out.text).toBe(c.text);
    expect(spoken(out.spoken)).toBe(c.spoken);
  });

  it('as_of equal to now is still "today" (guard: only later than now is future)', () => {
    const out = formatAsOf('2026-12-22T06:00:00Z', new Date('2026-12-22T06:00:00Z'));
    expect(out.text).toBe(`today, 11:30${NBSP}AM`);
  });
});

describe('formatDay (04b): the day in words, always Indian time', () => {
  it.each([
    ['2026-12-25T07:46:34Z', '25 December 2026'],
    ['2026-12-25T18:30:00Z', '26 December 2026'], // midnight IST
    ['2027-01-01T00:00:00+05:30', '1 January 2027'],
  ])('%s → %s', (iso, want) => expect(formatDay(iso)).toBe(want));
  it('throws for an invalid time, like formatAsOf', () => {
    expect(() => formatDay('never')).toThrow(RangeError);
  });
});
