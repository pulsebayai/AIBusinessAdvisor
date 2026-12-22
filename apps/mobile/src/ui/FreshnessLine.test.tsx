/**
 * 02 step 3 — `FreshnessLine` (spec "Component changes" 1, plan Decisions O3). UX-AC-11, 12,
 * and the icon/colour part of UX-AC-14.
 *
 * Contract (plan step 3, literal):
 *   FreshnessLineProps = { state: 'synced'|'stale'|'never'|'checking'; text: string; spokenText?: string }
 *   - icon + words per state: synced ✓ greenInk · stale ◷ amber · checking ◷ amber · never ○ muted
 *   - accessible name = "Data status: " + (spokenText ?? text); icon hidden from screen readers;
 *     no button role, not focusable, not interactive (it becomes tappable in 04)
 *   - O3: an effect keyed on `state` (first render skipped) calls
 *     AccessibilityInfo.announceForAccessibility("Data status: " + (spokenText ?? text));
 *     never on a text-only change. The visible line itself is not a live region.
 * Jest runs the native (iOS) platform of jest-expo; the web `aria-live` node is covered by
 * e2e/a11y-freshness.spec.ts. Announcements are counted across `announceForAccessibility` and
 * `announceForAccessibilityWithOptions` (either API is acceptable; O3 names the first).
 */
import { render, screen } from '@testing-library/react-native';
import { AccessibilityInfo, StyleSheet } from 'react-native';

import { FreshnessLine, type FreshnessLineProps } from './FreshnessLine';
import { colors } from './tokens';

const a11y = AccessibilityInfo as unknown as {
  announceForAccessibility: jest.Mock;
  announceForAccessibilityWithOptions: jest.Mock;
};

/** Every announcement made so far, whichever API was used. */
function announcements(): string[] {
  return [
    ...a11y.announceForAccessibility.mock.calls.map((c) => String(c[0])),
    ...a11y.announceForAccessibilityWithOptions.mock.calls.map((c) => String(c[0])),
  ];
}

/** All text under a host element, hidden icons included. */
function textOf(node: unknown): string {
  if (node == null || typeof node === 'boolean') return '';
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  const children = (node as { children?: unknown[] }).children ?? [];
  return children.map(textOf).join(' ');
}

const F1 = 'Tally synced today, 8:42\u00a0AM';
const F1_SPOKEN = 'Tally synced today, 8:42 AM';
const F2 = 'Tally synced today, 8:42\u00a0AM · Update delayed on our side';
const F2_SPOKEN = 'Tally synced today, 8:42 AM. Update delayed on our side.';
const F3 = 'Tally data being checked';
const S6 = 'Not yet synced with Tally';

function line(p: FreshnessLineProps) {
  return <FreshnessLine {...p} />;
}

beforeEach(() => {
  a11y.announceForAccessibility.mockClear();
  a11y.announceForAccessibilityWithOptions.mockClear();
});

describe('icon + words per state (UX-AC-14: never colour alone)', () => {
  it.each([
    ['synced', F1, '✓', 'greenInk'],
    ['stale', F2, '◷', 'amber'],
    ['checking', F3, '◷', 'amber'],
    ['never', S6, '○', 'muted'],
  ] as const)('%s ("%s") → icon %s in %s', async (state, text, icon, token) => {
    await render(line({ state, text }));
    expect(screen.getByText(text)).toBeOnTheScreen();
    const glyph = screen.getByText(icon, { includeHiddenElements: true });
    expect(StyleSheet.flatten(glyph.props.style).color).toBe(colors[token]);
    expect(StyleSheet.flatten(screen.getByText(text).props.style).color).toBe(colors[token]);
  });
});

describe('UX-AC-11 accessible name', () => {
  it('is "Data status: " + spokenText when spokenText is given', async () => {
    // UX-AC-11 weekday example: visible "Sun 20 Dec", spoken "Sunday 20 December".
    const text = 'Tally synced Sun 20 Dec, 9:00\u00a0PM';
    const spokenText = 'Tally synced Sunday 20 December, 9:00 PM';
    await render(line({ state: 'synced', text, spokenText }));
    const el = screen.getByLabelText('Data status: Tally synced Sunday 20 December, 9:00 PM');
    expect(el.props.accessibilityLabel ?? el.props['aria-label']).toBe(`Data status: ${spokenText}`);
    expect(screen.queryByLabelText('Data status: Tally synced Sun 20 Dec, 9:00 PM')).not.toBeOnTheScreen();
    expect(screen.getByText(text)).toBeOnTheScreen();
  });

  it('falls back to "Data status: " + text without spokenText', async () => {
    await render(line({ state: 'never', text: S6 }));
    expect(screen.getByLabelText(`Data status: ${S6}`)).toBeOnTheScreen();
  });

  it('the icon is hidden from screen readers and the label holds no glyph', async () => {
    await render(line({ state: 'stale', text: F2, spokenText: F2_SPOKEN }));
    const glyph = screen.getByText('◷', { includeHiddenElements: true });
    expect(screen.queryByText('◷')).not.toBeOnTheScreen();
    expect(glyph.props['aria-hidden'] ?? glyph.props.accessibilityElementsHidden).toBe(true);
    const el = screen.getByLabelText(`Data status: ${F2_SPOKEN}`);
    expect(String(el.props.accessibilityLabel)).not.toMatch(/[✓◷○]/);
    // The visible line still carries the icon next to the words.
    expect(textOf(el)).toContain('◷');
  });

  it('is not a button, not focusable and not interactive', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    expect(screen.queryAllByRole('button')).toHaveLength(0);
    expect(screen.queryAllByRole('link')).toHaveLength(0);
    const el = screen.getByLabelText(`Data status: ${F1_SPOKEN}`);
    expect(el.props.accessibilityRole ?? el.props.role).not.toBe('button');
    expect(el.props.onPress).toBeUndefined();
    expect(el.props.focusable).not.toBe(true);
    expect(el.props.tabIndex ?? -1).toBeLessThan(0);
  });
});

describe('UX-AC-12 polite announcement on state change only (O3)', () => {
  it('announces nothing on the first render', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    expect(announcements()).toEqual([]);
  });

  it('the visible line is not itself a live region', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    const el = screen.getByLabelText(`Data status: ${F1_SPOKEN}`);
    expect(el.props.accessibilityLiveRegion ?? 'none').toBe('none');
    expect(el.props['aria-live'] ?? 'off').toBe('off');
  });

  it('synced → stale announces the new line once, with its spoken text', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    await screen.rerender(line({ state: 'stale', text: F2, spokenText: F2_SPOKEN }));
    expect(announcements()).toEqual([`Data status: ${F2_SPOKEN}`]);
    // A re-render with the same props announces nothing more.
    await screen.rerender(line({ state: 'stale', text: F2, spokenText: F2_SPOKEN }));
    expect(announcements()).toHaveLength(1);
  });

  it('synced → checking announces "Data status: Tally data being checked" once', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    await screen.rerender(line({ state: 'checking', text: F3 }));
    expect(announcements()).toEqual([`Data status: ${F3}`]);
  });

  it('a time-only change (same state, new text) announces nothing', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    await screen.rerender(
      line({
        state: 'synced',
        text: 'Tally synced today, 8:47\u00a0AM',
        spokenText: 'Tally synced today, 8:47 AM',
      }),
    );
    expect(screen.getByText('Tally synced today, 8:47\u00a0AM')).toBeOnTheScreen();
    expect(announcements()).toEqual([]);
  });

  it('each later state change announces once more', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    await screen.rerender(line({ state: 'stale', text: F2, spokenText: F2_SPOKEN }));
    await screen.rerender(line({ state: 'checking', text: F3 }));
    await screen.rerender(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    expect(announcements()).toEqual([
      `Data status: ${F2_SPOKEN}`,
      `Data status: ${F3}`,
      `Data status: ${F1_SPOKEN}`,
    ]);
  });
});
