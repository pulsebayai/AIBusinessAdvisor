/**
 * 02 step 3 — `freshnessLine` maps the header state to FreshnessLine props.
 * UX-AC-1, 5, 6, 7 (+ F4 mapping used by UX-AC-8, O4; the day label of UX-AC-10).
 *
 * Contract (plan step 3 + Decisions O2/O4, literal):
 *   freshnessLine(i: { status: string; asOf: string | null; now: Date; couldntRefresh: boolean })
 *     : FreshnessLineProps   ({ state: 'synced'|'stale'|'never'|'checking'; text; spokenText? })
 *   not_synced                      → never    ○  S6 "Not yet synced with Tally"
 *   fresh + asOf                    → synced   ✓  F1 "Tally synced {when}"
 *   stale + asOf                    → stale    ◷  F2 "Tally synced {when} · Update delayed on our side"
 *   being_checked (any asOf)        → checking ◷  F3 "Tally data being checked"
 *   unknown status; fresh/stale with null asOf → F3 (UX-AC-7)
 *   couldntRefresh + fresh/stale + asOf → ◷ F4 "Tally synced {when} · Couldn't refresh"
 *   couldntRefresh + not_synced/being_checked → the line unchanged (O4)
 * Spoken (accessible name minus "Data status: ") = spokenText ?? text:
 *   F1 "Tally synced {whenSpoken}"; F2 "Tally synced {whenSpoken}. Update delayed on our side.";
 *   F3 / S6 as their text; F4 "Tally synced {whenSpoken}. Couldn't refresh."
 * {when}/{whenSpoken} come from `formatAsOf` (step 2); `text` keeps its no-break space before
 * AM/PM; spoken strings are compared with U+00A0 normalised to a space (spec is silent).
 * F4's `state` is not fixed by the spec beyond "◷ · amber", so 'stale' or 'checking' is accepted.
 * Copy strings verbatim from spec "Freshness line: one line per state" (not imported from copy.ts).
 */
import { freshnessLine, sectorLabel } from './labels';

const NBSP = '\u00a0';
const norm = (s: string) => s.replace(/\u00a0/g, ' ');

const S6 = 'Not yet synced with Tally';
const F3 = 'Tally data being checked';

// Device now 11:30 IST 22 Dec 2026; as_of 08:42 IST the same day (UX-AC-2).
const NOW = new Date('2026-12-22T06:00:00Z');
const AS_OF = '2026-12-22T03:12:00Z';
const WHEN = `today, 8:42${NBSP}AM`;
const WHEN_SPOKEN = 'today, 8:42 AM';

type Input = Parameters<typeof freshnessLine>[0];
const input = (over: Partial<Input> = {}): Input => ({
  status: 'fresh',
  asOf: AS_OF,
  now: NOW,
  couldntRefresh: false,
  ...over,
});

const spokenOf = (p: { text: string; spokenText?: string }) => norm(p.spokenText ?? p.text);

describe('UX-AC-1 not_synced → S6', () => {
  it('state never, "Not yet synced with Tally", spoken the same', () => {
    const p = freshnessLine(input({ status: 'not_synced', asOf: null }));
    expect(p).toEqual(expect.objectContaining({ state: 'never', text: S6 }));
    expect(spokenOf(p)).toBe(S6);
  });
});

describe('fresh → F1', () => {
  it('UX-AC-2: synced ✓ "Tally synced today, 8:42 AM"', () => {
    const p = freshnessLine(input());
    expect(p.state).toBe('synced');
    expect(p.text).toBe(`Tally synced ${WHEN}`);
    expect(spokenOf(p)).toBe(`Tally synced ${WHEN_SPOKEN}`);
  });

  it('UX-AC-11: an older date speaks the weekday and month in full', () => {
    const p = freshnessLine(input({ asOf: '2026-12-20T15:30:00Z' }));
    expect(p.text).toBe(`Tally synced Sun 20 Dec, 9:00${NBSP}PM`);
    expect(spokenOf(p)).toBe('Tally synced Sunday 20 December, 9:00 PM');
  });

  it('an old as_of is not stale: plain date, synced state (M-2)', () => {
    const p = freshnessLine(input({ asOf: '2026-12-15T15:30:00Z' }));
    expect(p.state).toBe('synced');
    expect(p.text).toBe(`Tally synced Tue 15 Dec, 9:00${NBSP}PM`);
  });

  it('UX-AC-10: the day label follows `now` (23:58 IST "today" → 00:03 IST "yesterday")', () => {
    const asOf = '2026-12-22T15:30:00Z'; // 21:00 IST 22 Dec
    expect(freshnessLine(input({ asOf, now: new Date('2026-12-22T18:28:00Z') })).text).toBe(
      `Tally synced today, 9:00${NBSP}PM`,
    );
    expect(freshnessLine(input({ asOf, now: new Date('2026-12-22T18:33:00Z') })).text).toBe(
      `Tally synced yesterday, 9:00${NBSP}PM`,
    );
  });
});

describe('UX-AC-5 stale → F2', () => {
  it('stale ◷ "Tally synced {when} · Update delayed on our side"', () => {
    const p = freshnessLine(input({ status: 'stale' }));
    expect(p.state).toBe('stale');
    expect(p.text).toBe(`Tally synced ${WHEN} · Update delayed on our side`);
    expect(spokenOf(p)).toBe(`Tally synced ${WHEN_SPOKEN}. Update delayed on our side.`);
  });

  it('names and instructs no one (no "you", "your", "check", "PC", "please")', () => {
    const p = freshnessLine(input({ status: 'stale' }));
    for (const s of [p.text, spokenOf(p)]) {
      expect(s).not.toMatch(/\byou(r)?\b|\bcheck\b|\bPC\b|please/i);
    }
  });
});

describe('UX-AC-6 being_checked → F3, never a time', () => {
  it.each([AS_OF, null])('as_of %s → checking ◷ "Tally data being checked", no digit', (asOf) => {
    const p = freshnessLine(input({ status: 'being_checked', asOf }));
    expect(p.state).toBe('checking');
    expect(p.text).toBe(F3);
    expect(spokenOf(p)).toBe(F3);
    expect(`${p.text} ${p.spokenText ?? ''}`).not.toMatch(/\d/);
  });
});

describe('UX-AC-7 unknown status or missing as_of → F3, no crash', () => {
  it.each([
    ['paused', AS_OF],
    ['', AS_OF],
    ['FRESH', AS_OF],
    ['fresh', null],
    ['stale', null],
  ])('status "%s", as_of %s → F3', (status, asOf) => {
    const p = freshnessLine(input({ status, asOf }));
    expect(p.state).toBe('checking');
    expect(p.text).toBe(F3);
    expect(spokenOf(p)).toBe(F3);
  });
});

describe('F4 couldn\'t refresh (UX-AC-8 mapping, O4)', () => {
  it.each(['fresh', 'stale'])('%s + couldntRefresh → ◷ "Tally synced {when} · Couldn\'t refresh"', (status) => {
    const p = freshnessLine(input({ status, couldntRefresh: true }));
    expect(['stale', 'checking']).toContain(p.state);
    expect(p.text).toBe(`Tally synced ${WHEN} · Couldn't refresh`);
    expect(spokenOf(p)).toBe(`Tally synced ${WHEN_SPOKEN}. Couldn't refresh.`);
  });

  it('not_synced + couldntRefresh → S6 unchanged', () => {
    const p = freshnessLine(input({ status: 'not_synced', asOf: null, couldntRefresh: true }));
    expect(p).toEqual(expect.objectContaining({ state: 'never', text: S6 }));
  });

  it('being_checked + couldntRefresh → F3 unchanged', () => {
    const p = freshnessLine(input({ status: 'being_checked', couldntRefresh: true }));
    expect(p).toEqual(expect.objectContaining({ state: 'checking', text: F3 }));
  });

  it('fresh with null as_of + couldntRefresh → F3 (no time to show)', () => {
    const p = freshnessLine(input({ asOf: null, couldntRefresh: true }));
    expect(p.text).toBe(F3);
  });
});

describe('sectorLabel (01a, unchanged)', () => {
  it('still maps electronics and hides unknown sectors', () => {
    expect(sectorLabel('electronics')).toBe('Electronics');
    expect(sectorLabel('bakery')).toBeUndefined();
  });
});
