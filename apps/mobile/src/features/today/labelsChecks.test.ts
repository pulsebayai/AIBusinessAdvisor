/**
 * 03 step 2 — `freshnessLine` with the checks result (spec §UX flows & screens, "One line per
 * state", {Areas}, spoken name; §Clarifications A1-6). UX-AC-1, 2, 3, 4, 5 (unit part).
 *
 * Contract (plan step 2, literal):
 *   FreshnessLineInput gains `checks: TodayChecks | null`
 *     (TodayChecks = { businessId; checksStatus: string; reason: string | null;
 *                      areasChecking: string[]; asOf: string | null }, from @aiba/shared)
 *   freshnessLine applies the spec precedence, first matching row wins:
 *     1 not_synced                                       → never    ○ S6
 *     2 being_checked, unknown, or fresh/stale no as_of  → checking ◷ F3
 *     3 checks reason too_old                            → stale    ◷ F7 "Tally synced {when} · Waiting for Tally to sync again"
 *     4 couldntRefresh (02 rule)                         → stale    ◷ F4
 *     5 checks being_checked, or none + not_yet_mapped   → checking ◷ F6 "Tally synced {when} · Figures being checked"
 *     6 stale                                            → stale    ◷ F2
 *     7 checks partial                                   → partial  ◐ F5 "Tally synced {when} · {Areas} figures being checked"
 *     8 checks passed                                    → synced   ✓ F1+ "Tally synced {when} · Figures match Tally"
 *     9 fresh; checks null, none (other reason), unknown → synced   ✓ F1
 *   Checks are read only for fresh/stale.
 *   {Areas}: 1 area → its owner name; 2 → "First and second" in the fixed area order
 *   (sales, purchases, party_balances, bills, cash_bank, other, stock), "Some" if either name
 *   contains "and" (A1-6); 3+ or any unknown key → "Some".
 *   Spoken (accessible name minus "Data status: ") = text with {whenSpoken} and " · " read as
 *   ". ", ending "." (spec example "… 8:42 AM. Stock figures being checked.").
 *   copy.today gains syncedChecked, partial, checking, tooOld (+ …Spoken), areaNames (fixed order).
 * Expected strings are literals from the spec, not imported from copy.ts. Spoken strings are
 * compared with U+00A0 normalised to a space (as labels.test.ts). Outside the A1-8 block the
 * checks' own `asOf` equals the header's; the A1-8 block pins which one `{when}` reads:
 * rows 3, 7, 8 use the checks' `asOf` (header's if null); rows 2, 4, 5, 6, 9 use the header's.
 *
 * Device time zones (UTC, Asia/Kolkata): Jest gives each test file a copy of `process.env`,
 * so the zone block runs `freshnessLine` in a child Node process started with `TZ=<zone>`
 * (TS transpiled with the repo's `typescript`, as formatAsOf.test.ts does), with a guard that
 * the child really ran in that zone. Fixed `now` values only.
 */
import { toTodayChecks, type TodayChecks, type TodayChecksRow } from '@aiba/shared';

import { copy } from '../../copy';
import { freshnessLine } from './labels';

// Node APIs untyped (the app's tsconfig has no Node types).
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
const norm = (s: string) => s.replace(/\u00a0/g, ' ');

const NEXA_ID = 'b0000000-0000-4000-8000-000000000001';

// Device now 11:30 IST 22 Dec 2026; as_of 08:42 IST the same day (UX-AC-1).
const NOW = new Date('2026-12-22T06:00:00Z');
const AS_OF = '2026-12-22T03:12:00Z';
const WHEN = `today, 8:42${NBSP}AM`;
const WHEN_SPOKEN = 'today, 8:42 AM';

type Input = Parameters<typeof freshnessLine>[0] & { checks: TodayChecks | null };
type Line = { state: string; text: string; spokenText?: string };

function chk(
  checksStatus: string,
  reason: string | null,
  areasChecking: string[] = [],
  asOf: string | null = AS_OF,
): TodayChecks {
  return { businessId: NEXA_ID, checksStatus, reason, areasChecking, asOf };
}

const input = (over: Partial<Input> = {}): Input => ({
  status: 'fresh',
  asOf: AS_OF,
  now: NOW,
  couldntRefresh: false,
  checks: null,
  ...over,
});

const run = (over: Partial<Input> = {}): Line =>
  freshnessLine(input(over) as Parameters<typeof freshnessLine>[0]) as Line;

const spokenOf = (p: Line) => norm(p.spokenText ?? p.text);

// Expected lines (spec literals).
type Expected = { state: string; text: string; spoken: string };
const L = {
  S6: { state: 'never', text: 'Not yet synced with Tally', spoken: 'Not yet synced with Tally' },
  F3: { state: 'checking', text: 'Tally data being checked', spoken: 'Tally data being checked' },
  F7: {
    state: 'stale',
    text: `Tally synced ${WHEN} · Waiting for Tally to sync again`,
    spoken: `Tally synced ${WHEN_SPOKEN}. Waiting for Tally to sync again.`,
  },
  F4: {
    state: 'stale',
    text: `Tally synced ${WHEN} · Couldn't refresh`,
    spoken: `Tally synced ${WHEN_SPOKEN}. Couldn't refresh.`,
  },
  F6: {
    state: 'checking',
    text: `Tally synced ${WHEN} · Figures being checked`,
    spoken: `Tally synced ${WHEN_SPOKEN}. Figures being checked.`,
  },
  F2: {
    state: 'stale',
    text: `Tally synced ${WHEN} · Update delayed on our side`,
    spoken: `Tally synced ${WHEN_SPOKEN}. Update delayed on our side.`,
  },
  F5: {
    state: 'partial',
    text: `Tally synced ${WHEN} · Stock figures being checked`,
    spoken: `Tally synced ${WHEN_SPOKEN}. Stock figures being checked.`,
  },
  F1plus: {
    state: 'synced',
    text: `Tally synced ${WHEN} · Figures match Tally`,
    spoken: `Tally synced ${WHEN_SPOKEN}. Figures match Tally.`,
  },
  F1: { state: 'synced', text: `Tally synced ${WHEN}`, spoken: `Tally synced ${WHEN_SPOKEN}` },
} satisfies Record<string, Expected>;
type LineKey = keyof typeof L;

function expectLine(p: Line, e: Expected) {
  expect({ state: p.state, text: p.text, spoken: spokenOf(p) }).toEqual(e);
}

// Checks fixtures (reasons from spec §Area status).
const TOO_OLD = chk('being_checked', 'too_old');
const BEING = chk('being_checked', 'replica_untrusted');
const NOT_MAPPED = chk('none', 'not_yet_mapped');
const PARTIAL = chk('partial', 'not_built', ['stock']);
const PASSED = chk('passed', null);

describe('UX-AC-1..4 headline cases', () => {
  it('UX-AC-1 fresh + passed → synced ✓ "Tally synced today, 8:42 AM · Figures match Tally"', () => {
    expectLine(run({ checks: PASSED }), L.F1plus);
  });

  it('UX-AC-2 fresh + partial [stock] → partial ◐ "… · Stock figures being checked"', () => {
    expectLine(run({ checks: PARTIAL }), L.F5);
  });

  it('UX-AC-2 fresh + partial [bills, stock] → "… · Bill and stock figures being checked"', () => {
    const p = run({ checks: chk('partial', 'not_built', ['bills', 'stock']) });
    expect(p.state).toBe('partial');
    expect(p.text).toBe(`Tally synced ${WHEN} · Bill and stock figures being checked`);
  });

  it('UX-AC-3 fresh + being_checked → checking ◷ "… · Figures being checked"', () => {
    expectLine(run({ checks: BEING }), L.F6);
  });

  it('UX-AC-4 too_old → ◷ "Tally synced Sun 20 Dec, 9:00 PM · Waiting for Tally to sync again"', () => {
    const asOf = '2026-12-20T15:30:00Z';
    const p = run({
      asOf,
      now: new Date('2026-12-22T16:00:00Z'),
      checks: chk('being_checked', 'too_old', [], asOf),
    });
    expect(p.state).toBe('stale');
    expect(p.text).toBe(`Tally synced Sun 20 Dec, 9:00${NBSP}PM · Waiting for Tally to sync again`);
    expect(spokenOf(p)).toBe(
      'Tally synced Sunday 20 December, 9:00 PM. Waiting for Tally to sync again.',
    );
  });

  it('UX-AC-4 the F7 line never says "being checked" and tells the owner to do nothing', () => {
    const p = run({ checks: TOO_OLD });
    for (const s of [p.text, spokenOf(p)]) {
      expect(s).not.toMatch(/being checked/i);
      expect(s).not.toMatch(/\byou(r)?\b|\bcheck\b|\bPC\b|please|open|restart/i);
    }
  });
});

describe('each row alone (every witness of the row condition)', () => {
  const cases: [string, Partial<Input>, LineKey][] = [
    ['row 1 not_synced', { status: 'not_synced', asOf: null }, 'S6'],
    ['row 2 being_checked', { status: 'being_checked' }, 'F3'],
    ['row 2 unknown status "paused"', { status: 'paused' }, 'F3'],
    ['row 2 fresh with no as_of', { asOf: null }, 'F3'],
    ['row 2 stale with no as_of', { status: 'stale', asOf: null }, 'F3'],
    ['row 3 checks being_checked/too_old', { checks: TOO_OLD }, 'F7'],
    ['row 3 checks partial/too_old', { checks: chk('partial', 'too_old', ['stock']) }, 'F7'],
    ['row 4 couldntRefresh (fresh, no checks)', { couldntRefresh: true }, 'F4'],
    ['row 5 checks being_checked/replica_untrusted', { checks: BEING }, 'F6'],
    ['row 5 checks being_checked/check_failed', { checks: chk('being_checked', 'check_failed') }, 'F6'],
    ['row 5 checks none/not_yet_mapped', { checks: NOT_MAPPED }, 'F6'],
    ['row 6 stale, no checks', { status: 'stale' }, 'F2'],
    ['row 7 checks partial [stock]', { checks: PARTIAL }, 'F5'],
    ['row 8 checks passed', { checks: PASSED }, 'F1plus'],
    ['row 9 fresh, checks null (failed to load / missing)', { checks: null }, 'F1'],
    ['row 9 checks none/no_link', { checks: chk('none', 'no_link') }, 'F1'],
    ['row 9 checks none/no_consent', { checks: chk('none', 'no_consent') }, 'F1'],
    ['row 9 checks none/reason null', { checks: chk('none', null) }, 'F1'],
    ['row 9 checks unknown status "mystery"', { checks: chk('mystery', null) }, 'F1'],
    ['row 9 checks unknown status "PASSED"', { checks: chk('PASSED', null) }, 'F1'],
  ];
  it.each(cases)('%s → %s', (_name, over, expected) => {
    expectLine(run(over), L[expected]);
  });
});

describe('UX-AC-5 every pair of rows: the higher row wins', () => {
  // [pair "i×j", input meeting both row i and row j, expected line (row i's)]
  const pairs: [string, Partial<Input>, LineKey][] = [
    ['1×3', { status: 'not_synced', asOf: null, checks: TOO_OLD }, 'S6'],
    ['1×4', { status: 'not_synced', asOf: null, couldntRefresh: true }, 'S6'],
    ['1×5', { status: 'not_synced', asOf: null, checks: BEING }, 'S6'],
    ['1×7', { status: 'not_synced', asOf: null, checks: PARTIAL }, 'S6'],
    ['1×8', { status: 'not_synced', asOf: null, checks: PASSED }, 'S6'],
    ['2×3', { status: 'being_checked', checks: TOO_OLD }, 'F3'],
    ['2×3 (fresh, no as_of)', { asOf: null, checks: TOO_OLD }, 'F3'],
    ['2×4', { status: 'being_checked', couldntRefresh: true }, 'F3'],
    ['2×5', { status: 'being_checked', checks: BEING }, 'F3'],
    ['2×6', { status: 'stale', asOf: null }, 'F3'],
    ['2×7', { status: 'being_checked', checks: PARTIAL }, 'F3'],
    ['2×7 (unknown status)', { status: 'paused', checks: PARTIAL }, 'F3'],
    ['2×8 (spec: being_checked + passed → F3)', { status: 'being_checked', checks: PASSED }, 'F3'],
    ['2×9', { asOf: null, checks: null }, 'F3'],
    ['3×4 (spec: too_old + couldn\'t refresh → F7)', { checks: TOO_OLD, couldntRefresh: true }, 'F7'],
    ['3×5', { checks: TOO_OLD }, 'F7'],
    ['3×6', { status: 'stale', checks: TOO_OLD }, 'F7'],
    ['3×7', { checks: chk('partial', 'too_old', ['stock']) }, 'F7'],
    ['3×8', { checks: chk('passed', 'too_old') }, 'F7'],
    ['3×9', { checks: chk('mystery', 'too_old') }, 'F7'],
    ['4×5', { couldntRefresh: true, checks: BEING }, 'F4'],
    ['4×6', { status: 'stale', couldntRefresh: true }, 'F4'],
    ['4×7', { couldntRefresh: true, checks: PARTIAL }, 'F4'],
    ['4×8', { couldntRefresh: true, checks: PASSED }, 'F4'],
    ['4×9', { couldntRefresh: true, checks: null }, 'F4'],
    ['5×6 (spec: stale + being_checked checks → F6)', { status: 'stale', checks: BEING }, 'F6'],
    ['5×6 (none/not_yet_mapped)', { status: 'stale', checks: NOT_MAPPED }, 'F6'],
    ['6×7 (spec: stale + partial → F2)', { status: 'stale', checks: PARTIAL }, 'F2'],
    ['6×8', { status: 'stale', checks: PASSED }, 'F2'],
  ];
  // Pairs no input can meet: both rows fix the header status, or both fix the checks status.
  const impossible: Record<string, string> = {
    '1×2': 'not_synced vs being_checked/unknown/fresh/stale',
    '1×6': 'not_synced vs stale',
    '1×9': 'not_synced vs fresh',
    '5×7': 'checks being_checked/none vs partial',
    '5×8': 'checks being_checked/none vs passed',
    '5×9': 'checks being_checked or none+not_yet_mapped vs null/none-other/unknown',
    '6×9': 'stale vs fresh',
    '7×8': 'checks partial vs passed',
    '7×9': 'checks partial vs null/none/unknown',
    '8×9': 'checks passed vs null/none/unknown',
  };

  it.each(pairs)('%s → %s', (_pair, over, expected) => {
    expectLine(run(over), L[expected]);
  });

  it('guard: all 36 pairs are either tested or listed as impossible', () => {
    const covered = new Set([...pairs.map(([p]) => p.split(' ')[0]), ...Object.keys(impossible)]);
    const all: string[] = [];
    for (let i = 1; i <= 9; i++) for (let j = i + 1; j <= 9; j++) all.push(`${i}×${j}`);
    expect(all.filter((p) => !covered.has(p))).toEqual([]);
  });
});

describe('{Areas} (UX-AC-2, A1-6)', () => {
  const areasLine = (areas: string[]) => run({ checks: chk('partial', 'not_built', areas) });
  const expectAreas = (areas: string[], word: string) => {
    const p = areasLine(areas);
    expect(p.state).toBe('partial');
    expect(p.text).toBe(`Tally synced ${WHEN} · ${word} figures being checked`);
    expect(spokenOf(p)).toBe(`Tally synced ${WHEN_SPOKEN}. ${word} figures being checked.`);
  };

  it.each([
    ['sales', 'Sales'],
    ['purchases', 'Purchase'],
    ['party_balances', 'Customer and supplier'],
    ['bills', 'Bill'],
    ['cash_bank', 'Cash and bank'],
    ['other', 'Expense and income'],
    ['stock', 'Stock'],
  ])('1 area %s → "%s figures being checked"', (area, word) => {
    expectAreas([area], word);
  });

  // Every pair, in the fixed order. "Some" whenever either owner name contains "and" (A1-6).
  const PAIRS: [string, string, string][] = [
    ['sales', 'purchases', 'Sales and purchase'],
    ['sales', 'party_balances', 'Some'],
    ['sales', 'bills', 'Sales and bill'],
    ['sales', 'cash_bank', 'Some'],
    ['sales', 'other', 'Some'],
    ['sales', 'stock', 'Sales and stock'],
    ['purchases', 'party_balances', 'Some'],
    ['purchases', 'bills', 'Purchase and bill'],
    ['purchases', 'cash_bank', 'Some'],
    ['purchases', 'other', 'Some'],
    ['purchases', 'stock', 'Purchase and stock'],
    ['party_balances', 'bills', 'Some'],
    ['party_balances', 'cash_bank', 'Some'],
    ['party_balances', 'other', 'Some'],
    ['party_balances', 'stock', 'Some'],
    ['bills', 'cash_bank', 'Some'],
    ['bills', 'other', 'Some'],
    ['bills', 'stock', 'Bill and stock'],
    ['cash_bank', 'other', 'Some'],
    ['cash_bank', 'stock', 'Some'],
    ['other', 'stock', 'Some'],
  ];

  it('guard: the pair table holds all 21 pairs', () => {
    expect(new Set(PAIRS.map(([a, b]) => `${a}+${b}`)).size).toBe(21);
  });

  it.each(PAIRS)('2 areas [%s, %s] → "%s figures being checked"', (a, b, word) => {
    expectAreas([a, b], word);
  });

  it.each(PAIRS)('2 areas given in reverse [%s, %s] keep the fixed order → "%s"', (a, b, word) => {
    expectAreas([b, a], word);
  });

  it.each([
    [['sales', 'purchases', 'bills']],
    [['bills', 'stock', 'sales']],
    [['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'other', 'stock']],
  ])('3 or more areas %j → "Some"', (areas) => {
    expectAreas(areas, 'Some');
  });

  it.each([[['ledgers']], [['stock', 'ledgers']], [['STOCK']], [['bills', 'stock', 'ledgers']]])(
    'any unknown area key %j → "Some"',
    (areas) => {
      expectAreas(areas, 'Some');
    },
  );
});

describe('copy.today additions (plan step 2)', () => {
  it.each([
    'syncedChecked',
    'syncedCheckedSpoken',
    'partial',
    'partialSpoken',
    'checking',
    'checkingSpoken',
    'tooOld',
    'tooOldSpoken',
    'areaNames',
  ])('has %s', (key) => {
    expect(copy.today).toHaveProperty(key);
  });

  it('areaNames holds the 7 owner names in the fixed order', () => {
    const names = (copy.today as unknown as { areaNames: Record<string, string> | string[] }).areaNames;
    expect(Object.values(names)).toEqual([
      'Sales',
      'Purchase',
      'Customer and supplier',
      'Bill',
      'Cash and bank',
      'Expense and income',
      'Stock',
    ]);
  });
});

describe('A1-8 which time {when} shows (header and checks as_of differ)', () => {
  // Header as_of 08:42 IST today (AS_OF); the checked snapshot is older: 07:00 IST today.
  const CHK_AS_OF = '2026-12-22T01:30:00Z';
  const CWHEN = `today, 7:00${NBSP}AM`;
  const CWHEN_SPOKEN = 'today, 7:00 AM';
  // Older still, for too_old: Sun 20 Dec 9:00 PM IST.
  const OLD_AS_OF = '2026-12-20T15:30:00Z';

  it.each<[string, Partial<Input>, Expected]>([
    [
      'row 3 too_old → checks\' time (Sun 20 Dec, 9:00 PM)',
      { checks: chk('being_checked', 'too_old', [], OLD_AS_OF) },
      {
        state: 'stale',
        text: `Tally synced Sun 20 Dec, 9:00${NBSP}PM · Waiting for Tally to sync again`,
        spoken: 'Tally synced Sunday 20 December, 9:00 PM. Waiting for Tally to sync again.',
      },
    ],
    [
      'row 7 partial [stock] → checks\' time (7:00 AM)',
      { checks: chk('partial', 'not_built', ['stock'], CHK_AS_OF) },
      {
        state: 'partial',
        text: `Tally synced ${CWHEN} · Stock figures being checked`,
        spoken: `Tally synced ${CWHEN_SPOKEN}. Stock figures being checked.`,
      },
    ],
    [
      'row 8 passed → checks\' time (7:00 AM)',
      { checks: chk('passed', null, [], CHK_AS_OF) },
      {
        state: 'synced',
        text: `Tally synced ${CWHEN} · Figures match Tally`,
        spoken: `Tally synced ${CWHEN_SPOKEN}. Figures match Tally.`,
      },
    ],
  ])('%s', (_name, over, e) => {
    expectLine(run(over), e);
  });

  it.each<[string, Partial<Input>, LineKey]>([
    [
      'row 4 couldntRefresh + passed (checks 7:00) → header\'s time',
      { couldntRefresh: true, checks: chk('passed', null, [], CHK_AS_OF) },
      'F4',
    ],
    [
      'row 5 being_checked (checks 7:00) → header\'s time',
      { checks: chk('being_checked', 'replica_untrusted', [], CHK_AS_OF) },
      'F6',
    ],
    [
      'row 5 none/not_yet_mapped (checks 7:00) → header\'s time',
      { checks: chk('none', 'not_yet_mapped', [], CHK_AS_OF) },
      'F6',
    ],
    [
      'row 6 stale + partial (checks 7:00) → header\'s time',
      { status: 'stale', checks: chk('partial', 'not_built', ['stock'], CHK_AS_OF) },
      'F2',
    ],
    [
      'row 6 stale + passed (checks 7:00) → header\'s time',
      { status: 'stale', checks: chk('passed', null, [], CHK_AS_OF) },
      'F2',
    ],
    ['row 9 none/no_link (checks 7:00) → header\'s time', { checks: chk('none', 'no_link', [], CHK_AS_OF) }, 'F1'],
    ['row 9 unknown "mystery" (checks 7:00) → header\'s time', { checks: chk('mystery', null, [], CHK_AS_OF) }, 'F1'],
  ])('%s', (_name, over, expected) => {
    expectLine(run(over), L[expected]);
  });

  it('row 2 looks only at the header\'s as_of: fresh, header as_of null, checks passed with a time → F3', () => {
    expectLine(run({ asOf: null, checks: chk('passed', null, [], CHK_AS_OF) }), L.F3);
  });

  it.each<[string, TodayChecks, LineKey]>([
    ['row 3 too_old', chk('being_checked', 'too_old', [], null), 'F7'],
    ['row 7 partial [stock]', chk('partial', 'not_built', ['stock'], null), 'F5'],
    ['row 8 passed', chk('passed', null, [], null), 'F1plus'],
  ])('%s with checks as_of null → falls back to the header\'s time', (_name, checks, expected) => {
    expectLine(run({ checks }), L[expected]);
  });

  it('partial with an empty area list → "Some figures being checked"', () => {
    expectLine(run({ checks: chk('partial', 'not_built', []) }), {
      state: 'partial',
      text: `Tally synced ${WHEN} · Some figures being checked`,
      spoken: `Tally synced ${WHEN_SPOKEN}. Some figures being checked.`,
    });
  });
});

// ---- A1-15 Today line hardening (PR-2 review) -----------------------------------------------
// Spec §Clarifications A1-15: (1) an `areas_checking` that is not a list reads "Some";
// (2) repeated keys count once; (3) a checks `as_of` that is present but not a valid time makes
// the whole checks answer count as missing (row 9 when fresh, row 6 when stale); only a null
// falls back to the header's time (A1-8, pinned above).

describe('A1-15 {Areas}: an areas_checking that is not a list reads "Some"', () => {
  // Values the server should never send, cast past the type (a broken or changed API).
  const notLists: [string, unknown][] = [
    ['an object { 0: "stock" }', { 0: 'stock' }],
    ['an array-like { 0: "stock", length: 1 }', { 0: 'stock', length: 1 }],
    ['a 2-character string "st"', 'st'],
    ['a string "stock"', 'stock'],
    ['a Postgres array literal "{stock}"', '{stock}'],
    ['a number 7', 7],
    ['null (past the mapper)', null],
    ['undefined (past the mapper)', undefined],
    ['true', true],
  ];

  it.each(notLists)('freshnessLine: fresh + partial with areasChecking = %s → "Some figures being checked"', (_name, value) => {
    const checks = { ...chk('partial', 'not_built'), areasChecking: value } as unknown as TodayChecks;
    expectLine(run({ checks }), {
      state: 'partial',
      text: `Tally synced ${WHEN} · Some figures being checked`,
      spoken: `Tally synced ${WHEN_SPOKEN}. Some figures being checked.`,
    });
  });

  it.each(notLists)('row → toTodayChecks → freshnessLine: areas_checking = %s → "Some figures being checked"', (_name, value) => {
    const checks = toTodayChecks({
      business_id: NEXA_ID,
      checks_status: 'partial',
      reason: 'not_built',
      areas_checking: value,
      as_of: AS_OF,
    } as unknown as TodayChecksRow);
    expectLine(run({ checks }), {
      state: 'partial',
      text: `Tally synced ${WHEN} · Some figures being checked`,
      spoken: `Tally synced ${WHEN_SPOKEN}. Some figures being checked.`,
    });
  });
});

describe('A1-15 {Areas}: repeated keys count once', () => {
  const expectAreas = (areas: string[], word: string) => {
    const p = run({ checks: chk('partial', 'not_built', areas) });
    expect(p.state).toBe('partial');
    expect(p.text).toBe(`Tally synced ${WHEN} · ${word} figures being checked`);
    expect(spokenOf(p)).toBe(`Tally synced ${WHEN_SPOKEN}. ${word} figures being checked.`);
  };

  it.each<[string[], string]>([
    [['stock', 'stock'], 'Stock'],
    [['bills', 'bills', 'bills'], 'Bill'],
    [['party_balances', 'party_balances'], 'Customer and supplier'],
    [['cash_bank', 'cash_bank'], 'Cash and bank'],
    [['bills', 'stock', 'stock'], 'Bill and stock'],
    [['stock', 'bills', 'stock', 'bills'], 'Bill and stock'],
    [['sales', 'purchases', 'sales'], 'Sales and purchase'],
    [['sales', 'party_balances', 'party_balances'], 'Some'],
    [['sales', 'sales', 'purchases', 'bills'], 'Some'],
    [['stock', 'ledgers', 'ledgers'], 'Some'],
    [['ledgers', 'ledgers'], 'Some'],
  ])('%j → "%s figures being checked"', (areas, word) => {
    expectAreas(areas, word);
  });
});

describe('A1-15 a checks as_of that is present but not a valid time → checks count as missing', () => {
  const BAD: string[] = ['not a time', '', '2026-12-22T25:61:00Z', 'yesterday'];

  // Every checks answer that would otherwise claim something (rows 3, 5, 7, 8, 9).
  const ANSWERS: [string, (asOf: string) => TodayChecks][] = [
    ['passed', (a) => chk('passed', null, [], a)],
    ['partial [stock]', (a) => chk('partial', 'not_built', ['stock'], a)],
    ['being_checked/replica_untrusted', (a) => chk('being_checked', 'replica_untrusted', [], a)],
    ['being_checked/too_old', (a) => chk('being_checked', 'too_old', [], a)],
    ['partial/too_old', (a) => chk('partial', 'too_old', ['stock'], a)],
    ['none/not_yet_mapped', (a) => chk('none', 'not_yet_mapped', [], a)],
    ['none/no_link', (a) => chk('none', 'no_link', [], a)],
  ];

  const cases = BAD.flatMap((bad) => ANSWERS.map(([name, make]) => [name, bad, make(bad)] as const));

  it.each(cases)('fresh + %s with as_of %j → row 9 F1 (no claim about checks)', (_name, _bad, checks) => {
    expectLine(run({ checks }), L.F1);
  });

  it.each(cases)('stale + %s with as_of %j → row 6 F2 (no suffix of its own)', (_name, _bad, checks) => {
    expectLine(run({ status: 'stale', checks }), L.F2);
  });

  it.each(cases)('fresh + couldntRefresh + %s with as_of %j → row 4 F4', (_name, _bad, checks) => {
    expectLine(run({ couldntRefresh: true, checks }), L.F4);
  });

  it('the same answers with as_of null still fall back to the header\'s time (A1-8, unchanged)', () => {
    expectLine(run({ checks: chk('passed', null, [], null) }), L.F1plus);
    expectLine(run({ checks: chk('partial', 'not_built', ['stock'], null) }), L.F5);
    expectLine(run({ checks: chk('being_checked', 'too_old', [], null) }), L.F7);
    expectLine(run({ checks: chk('being_checked', 'replica_untrusted', [], null) }), L.F6);
  });

  it('row → toTodayChecks → freshnessLine: passed with as_of "not a time" → F1', () => {
    const checks = toTodayChecks({
      business_id: NEXA_ID,
      checks_status: 'passed',
      reason: null,
      areas_checking: [],
      as_of: 'not a time',
    });
    expectLine(run({ checks }), L.F1);
  });
});

// ---- Device time zones (UX-AC-4) ------------------------------------------------------------

type ZoneCase = { name: string; input: Omit<Input, 'now'> & { now: string }; e: Expected };

const ZONE_CASES: ZoneCase[] = [
  { name: 'UX-AC-1 F1+', input: { ...input({ checks: PASSED }), now: NOW.toISOString() }, e: L.F1plus },
  { name: 'UX-AC-2 F5', input: { ...input({ checks: PARTIAL }), now: NOW.toISOString() }, e: L.F5 },
  { name: 'UX-AC-3 F6', input: { ...input({ checks: BEING }), now: NOW.toISOString() }, e: L.F6 },
  {
    name: 'UX-AC-4 F7 (Sun 20 Dec, 9:00 PM)',
    input: {
      ...input({ asOf: '2026-12-20T15:30:00Z', checks: chk('being_checked', 'too_old', [], '2026-12-20T15:30:00Z') }),
      now: '2026-12-22T16:00:00Z',
    },
    e: {
      state: 'stale',
      text: `Tally synced Sun 20 Dec, 9:00${NBSP}PM · Waiting for Tally to sync again`,
      spoken: 'Tally synced Sunday 20 December, 9:00 PM. Waiting for Tally to sync again.',
    },
  },
  {
    name: 'F5 near IST midnight (23:58 IST "today")',
    input: {
      ...input({ asOf: '2026-12-22T15:30:00Z', checks: chk('partial', 'not_built', ['stock'], '2026-12-22T15:30:00Z') }),
      now: '2026-12-22T18:28:00Z',
    },
    e: {
      state: 'partial',
      text: `Tally synced today, 9:00${NBSP}PM · Stock figures being checked`,
      spoken: 'Tally synced today, 9:00 PM. Stock figures being checked.',
    },
  },
];

const ZONES: [string, number][] = [
  ['UTC', 0],
  ['Asia/Kolkata', -330],
];

/** Child script: register a .ts loader (typescript transpile), call freshnessLine per case. */
const CHILD = `
const fs = require('fs');
const ts = require('typescript');
require.extensions['.ts'] = (m, f) =>
  m._compile(ts.transpileModule(fs.readFileSync(f, 'utf8'), {
    fileName: f,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText, f);
const { freshnessLine } = require(process.argv[1]);
const cases = JSON.parse(process.argv[2]);
process.stdout.write(JSON.stringify({
  offset: new Date('2026-12-21T18:35:00Z').getTimezoneOffset(),
  results: cases.map((c) => freshnessLine({ ...c, now: new Date(c.now) })),
}));
`;

type ChildOut = { offset: number; results: Line[] };

function runInZone(zone: string): ChildOut {
  const testPath = expect.getState().testPath ?? '';
  const dir = testPath.replace(/[\\/][^\\/]+$/, '');
  const res = spawnSync(
    nodeProcess.execPath,
    ['-e', CHILD, `${dir}/labels.ts`, JSON.stringify(ZONE_CASES.map((c) => c.input))],
    { cwd: dir, env: { ...nodeProcess.env, TZ: zone }, encoding: 'utf8', timeout: 30_000 },
  );
  if (res.status !== 0) {
    throw new Error(`child (TZ=${zone}) exited ${res.status}: ${res.error?.message ?? ''}${res.stderr}`);
  }
  return JSON.parse(res.stdout) as ChildOut;
}

describe('in the test runner\'s own zone', () => {
  it.each(ZONE_CASES.map((c, i) => [c.name, i] as const))('%s', (_name, i) => {
    const c = ZONE_CASES[i];
    expectLine(run({ ...c.input, now: new Date(c.input.now) }), c.e);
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

  it.each(ZONE_CASES.map((c, i) => [c.name, i] as const))('%s', (_name, i) => {
    expectLine(out.results[i], ZONE_CASES[i].e);
  });
});
