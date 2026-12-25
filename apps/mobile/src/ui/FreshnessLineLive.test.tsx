/**
 * 03 A1-15 (spec §Clarifications, PR-2 review) — on web, the visually hidden `aria-live` node of
 * `FreshnessLine` is cleared 2 s after an announcement, so it never keeps an old claim.
 *
 * Contract (A1-15, literal): "On web, the hidden live-region text is cleared 2 s after an
 * announcement." Unchanged from 02/03: the node announces (gets the "Data status: …" words)
 * only when `state` changes, never on the first render or a text-only change; native uses
 * `AccessibilityInfo.announceForAccessibility` and has no hidden node.
 *
 * Jest runs the native (iOS) platform of jest-expo, so the web branch is reached by replacing
 * `Platform.OS` with 'web' for these tests only (restored after each). Fake timers only; no
 * real waits. The live node is found by its `aria-live="polite"` prop in the rendered tree.
 */
import { act, render, screen } from '@testing-library/react-native';
import { Platform } from 'react-native';

import { FreshnessLine, type FreshnessLineProps } from './FreshnessLine';

type Json = { type: string; props: Record<string, unknown>; children: (Json | string)[] | null };

function textOf(node: Json | string): string {
  if (typeof node === 'string') return node;
  return (node.children ?? []).map(textOf).join('');
}

/** Every rendered node with `aria-live`, as [politeness, text]. */
function liveNodes(): [string, string][] {
  const out: [string, string][] = [];
  const walk = (n: Json | Json[] | string | null) => {
    if (!n || typeof n === 'string') return;
    if (Array.isArray(n)) return n.forEach(walk);
    if (n.props['aria-live'] !== undefined) out.push([String(n.props['aria-live']), textOf(n)]);
    (n.children ?? []).forEach(walk);
  };
  walk(screen.toJSON() as unknown as Json | Json[] | null);
  return out;
}

/** Text of the single polite live node (fails if there is not exactly one). */
function live(): string {
  const nodes = liveNodes().filter(([p]) => p === 'polite');
  expect(nodes).toHaveLength(1);
  return nodes[0][1];
}

const F1 = 'Tally synced today, 8:42\u00a0AM';
const F1_SPOKEN = 'Tally synced today, 8:42 AM';
const F5 = 'Tally synced today, 8:42\u00a0AM · Stock figures being checked';
const F5_SPOKEN = 'Tally synced today, 8:42 AM. Stock figures being checked.';
const F5_TWO = 'Tally synced today, 8:42\u00a0AM · Bill and stock figures being checked';
const F5_TWO_SPOKEN = 'Tally synced today, 8:42 AM. Bill and stock figures being checked.';
const F6 = 'Tally synced today, 8:42\u00a0AM · Figures being checked';
const F6_SPOKEN = 'Tally synced today, 8:42 AM. Figures being checked.';

const SYNCED = { state: 'synced', text: F1, spokenText: F1_SPOKEN } as const;
const PARTIAL = { state: 'partial', text: F5, spokenText: F5_SPOKEN } as const;
const PARTIAL_TWO = { state: 'partial', text: F5_TWO, spokenText: F5_TWO_SPOKEN } as const;
const CHECKING = { state: 'checking', text: F6, spokenText: F6_SPOKEN } as const;

const line = (p: FreshnessLineProps) => <FreshnessLine {...p} />;

async function advance(ms: number) {
  await act(async () => {
    await jest.advanceTimersByTimeAsync(ms);
  });
}

describe('web: the hidden live region is cleared 2 s after an announcement (A1-15)', () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.replaceProperty(Platform, 'OS', 'web');
  });
  afterEach(() => {
    jest.restoreAllMocks();
    jest.useRealTimers();
  });

  it('guard: the web branch renders exactly one polite live node, empty on first render', async () => {
    await render(line(SYNCED));
    expect(live()).toBe('');
  });

  it('a state change fills the node with the new line, still there at 1999 ms, empty at 2000 ms', async () => {
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    expect(live()).toBe(`Data status: ${F5_SPOKEN}`);
    await advance(1999);
    expect(live()).toBe(`Data status: ${F5_SPOKEN}`);
    await advance(1);
    expect(live()).toBe('');
  });

  it('the visible line keeps its words and name after the live node is cleared', async () => {
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    await advance(2000);
    expect(screen.getByText(F5)).toBeOnTheScreen();
    expect(screen.getByLabelText(`Data status: ${F5_SPOKEN}`)).toBeOnTheScreen();
  });

  it('a text-only change after the clear does not refill the node (no new announcement)', async () => {
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    await advance(2000);
    await screen.rerender(line(PARTIAL_TWO));
    expect(screen.getByText(F5_TWO)).toBeOnTheScreen();
    expect(live()).toBe('');
    await advance(5000);
    expect(live()).toBe('');
  });

  it('a second state change inside the 2 s is kept a full 2 s after it was announced', async () => {
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    await advance(1000);
    await screen.rerender(line(CHECKING));
    expect(live()).toBe(`Data status: ${F6_SPOKEN}`);
    await advance(1500); // 2.5 s after the first, 1.5 s after the second
    expect(live()).toBe(`Data status: ${F6_SPOKEN}`);
    await advance(500); // 2 s after the second
    expect(live()).toBe('');
  });

  it('a later state change announces again and is cleared again 2 s after', async () => {
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    await advance(2000);
    expect(live()).toBe('');
    await screen.rerender(line(CHECKING));
    expect(live()).toBe(`Data status: ${F6_SPOKEN}`);
    await advance(2000);
    expect(live()).toBe('');
  });

  it('changing back to an earlier state announces that line again (then clears it)', async () => {
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    await advance(2000);
    await screen.rerender(line(SYNCED));
    expect(live()).toBe(`Data status: ${F1_SPOKEN}`);
    await advance(2000);
    expect(live()).toBe('');
  });

  // React and the test renderer keep timers of their own, so the timer count is not a usable
  // witness; an unmount before the clear must simply raise nothing when the 2 s pass.
  it('an unmount before the clear raises no error or warning when the 2 s pass', async () => {
    const errors = jest.spyOn(console, 'error').mockImplementation(() => {});
    const warns = jest.spyOn(console, 'warn').mockImplementation(() => {});
    await render(line(SYNCED));
    await screen.rerender(line(PARTIAL));
    await advance(1000);
    await screen.unmount();
    await advance(5000);
    expect(errors).not.toHaveBeenCalled();
    expect(warns).not.toHaveBeenCalled();
  });
});
