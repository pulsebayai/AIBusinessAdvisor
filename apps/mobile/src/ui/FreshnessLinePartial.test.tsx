/**
 * 03 step 2 — `FreshnessLine` state `partial` (spec §UX flows & screens, "Component change").
 * UX-AC-8 (accessible name, no button role, icon hidden), UX-AC-10 (◐ differs from ◷; token
 * contrast: `amber` ≥ 4.5:1 on `surface` is already measured by tokens.test.ts, so here the
 * line only has to use `amber`). The component part of UX-AC-9 (announce once per state
 * change, never for a text-only change) is checked for `partial` too.
 *
 * Contract (plan step 2, literal):
 *   FreshnessLineProps.state adds 'partial' → icon ◐ (U+25D0), token `amber`.
 *   Existing states and props unchanged (FreshnessLine.test.tsx).
 * Copy strings are spec literals. Jest runs the native (iOS) platform of jest-expo.
 */
import { render, screen } from '@testing-library/react-native';
import { AccessibilityInfo, StyleSheet } from 'react-native';

import { freshnessLine } from '../features/today/labels';
import { FreshnessLine, type FreshnessLineProps } from './FreshnessLine';
import { colors } from './tokens';

const a11y = AccessibilityInfo as unknown as {
  announceForAccessibility: jest.Mock;
  announceForAccessibilityWithOptions: jest.Mock;
};

function announcements(): string[] {
  return [
    ...a11y.announceForAccessibility.mock.calls.map((c) => String(c[0])),
    ...a11y.announceForAccessibilityWithOptions.mock.calls.map((c) => String(c[0])),
  ];
}

const HALF = '\u25D0'; // ◐
const CLOCK = '◷';

const F5 = 'Tally synced today, 8:42\u00a0AM · Stock figures being checked';
const F5_SPOKEN = 'Tally synced today, 8:42 AM. Stock figures being checked.';
const F5_TWO = 'Tally synced today, 8:42\u00a0AM · Bill and stock figures being checked';
const F5_TWO_SPOKEN = 'Tally synced today, 8:42 AM. Bill and stock figures being checked.';
const F1 = 'Tally synced today, 8:42\u00a0AM';
const F1_SPOKEN = 'Tally synced today, 8:42 AM';
const F6 = 'Tally synced today, 8:42\u00a0AM · Figures being checked';
const F6_SPOKEN = 'Tally synced today, 8:42 AM. Figures being checked.';

// `state` is cast: until step 2 lands, 'partial' is not in the union.
function line(p: { state: string; text: string; spokenText?: string }) {
  return <FreshnessLine {...(p as FreshnessLineProps)} />;
}

beforeEach(() => {
  a11y.announceForAccessibility.mockClear();
  a11y.announceForAccessibilityWithOptions.mockClear();
});

describe('UX-AC-10 partial: icon ◐ + words, amber; differs from ◷', () => {
  it('shows ◐ (U+25D0) and the words, both in amber', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    expect(screen.getByText(F5)).toBeOnTheScreen();
    const glyph = screen.getByText(HALF, { includeHiddenElements: true });
    expect(StyleSheet.flatten(glyph.props.style).color).toBe(colors.amber);
    expect(StyleSheet.flatten(screen.getByText(F5).props.style).color).toBe(colors.amber);
  });

  it('does not use the ◷ of checking/stale', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    expect(screen.queryByText(CLOCK, { includeHiddenElements: true })).toBeNull();
  });

  it.each(['checking', 'stale', 'synced', 'never'])(
    'its icon differs from the icon of state %s',
    async (other) => {
      const { unmount } = await render(line({ state: other, text: 'x' }));
      const otherGlyphs = screen
        .getAllByText(/^[^x]$/, { includeHiddenElements: true })
        .map((n) => String(n.props.children));
      await unmount();
      await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
      expect(screen.getByText(HALF, { includeHiddenElements: true })).toBeTruthy();
      expect(otherGlyphs).not.toContain(HALF);
    },
  );
});

describe('UX-AC-8 accessible name, icon hidden, not a button', () => {
  it('reads "Data status: Tally synced today, 8:42 AM. Stock figures being checked."', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    const el = screen.getByLabelText(`Data status: ${F5_SPOKEN}`);
    expect(el.props.accessibilityLabel ?? el.props['aria-label']).toBe(
      'Data status: Tally synced today, 8:42 AM. Stock figures being checked.',
    );
  });

  it('end to end from freshnessLine: fresh + partial [stock] gives that exact name', async () => {
    const props = freshnessLine({
      status: 'fresh',
      asOf: '2026-12-22T03:12:00Z',
      now: new Date('2026-12-22T06:00:00Z'),
      couldntRefresh: false,
      checks: {
        businessId: 'b0000000-0000-4000-8000-000000000001',
        checksStatus: 'partial',
        reason: 'not_built',
        areasChecking: ['stock'],
        asOf: '2026-12-22T03:12:00Z',
      },
    } as Parameters<typeof freshnessLine>[0]);
    await render(<FreshnessLine {...props} />);
    const el = screen.getByLabelText(/^Data status: /);
    expect(String(el.props.accessibilityLabel).replace(/\u00a0/g, ' ')).toBe(
      'Data status: Tally synced today, 8:42 AM. Stock figures being checked.',
    );
    expect(screen.getByText(HALF, { includeHiddenElements: true })).toBeTruthy();
  });

  it('the icon is not read and the label holds no glyph', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    const glyph = screen.getByText(HALF, { includeHiddenElements: true });
    expect(screen.queryByText(HALF)).not.toBeOnTheScreen();
    expect(glyph.props['aria-hidden'] ?? glyph.props.accessibilityElementsHidden).toBe(true);
    const el = screen.getByLabelText(`Data status: ${F5_SPOKEN}`);
    expect(String(el.props.accessibilityLabel)).not.toMatch(/[✓◷○◐]/);
  });

  it('is not a button, not focusable and not interactive', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    expect(screen.queryAllByRole('button')).toHaveLength(0);
    expect(screen.queryAllByRole('link')).toHaveLength(0);
    const el = screen.getByLabelText(`Data status: ${F5_SPOKEN}`);
    expect(el.props.accessibilityRole ?? el.props.role).not.toBe('button');
    expect(el.props.onPress).toBeUndefined();
    expect(el.props.focusable).not.toBe(true);
    expect(el.props.tabIndex ?? -1).toBeLessThan(0);
  });
});

describe('UX-AC-9 (component part): announce once per state change', () => {
  it('synced → partial announces the F5 spoken line once', async () => {
    await render(line({ state: 'synced', text: F1, spokenText: F1_SPOKEN }));
    await screen.rerender(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    expect(announcements()).toEqual([`Data status: ${F5_SPOKEN}`]);
  });

  it('partial → partial with other areas (text only) announces nothing', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    await screen.rerender(line({ state: 'partial', text: F5_TWO, spokenText: F5_TWO_SPOKEN }));
    expect(screen.getByText(F5_TWO)).toBeOnTheScreen();
    expect(announcements()).toEqual([]);
  });

  it('partial → checking (◐ → ◷) is a state change and announces once', async () => {
    await render(line({ state: 'partial', text: F5, spokenText: F5_SPOKEN }));
    await screen.rerender(line({ state: 'checking', text: F6, spokenText: F6_SPOKEN }));
    expect(announcements()).toEqual([`Data status: ${F6_SPOKEN}`]);
  });
});
