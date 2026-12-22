/**
 * 02 step 3 — UX-AC-14 (not colour alone; contrast part). The freshness line's colour tokens
 * `greenInk` (F1 ✓), `amber` (F2–F4 ◷) and `muted` (S6 ○) on the header's `surface` each
 * measure ≥ 4.5:1 (WCAG 2.2 AA, 1.4.3, normal-size text: the line is `secondary`, 13 dp).
 * Contrast ratio per WCAG 2.x relative luminance (sRGB). Icons + words per state are checked in
 * FreshnessLine.test.tsx; axe on the web export in e2e/a11y-freshness.spec.ts.
 */
import { colors } from './tokens';

function channel(c: number): number {
  const s = c / 255;
  return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
}

function luminance(hex: string): number {
  const m = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex);
  if (!m) throw new Error(`not a #rrggbb colour: ${hex}`);
  const [r, g, b] = [m[1], m[2], m[3]].map((h) => channel(parseInt(h, 16)));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(a: string, b: string): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
}

describe('helper sanity (WCAG reference values)', () => {
  it('black on white is 21:1 and white on white is 1:1', () => {
    expect(contrast('#000000', '#ffffff')).toBeCloseTo(21, 5);
    expect(contrast('#ffffff', '#ffffff')).toBeCloseTo(1, 5);
  });

  it('#767676 on white is just above 4.5:1', () => {
    expect(contrast('#767676', '#ffffff')).toBeGreaterThanOrEqual(4.5);
    expect(contrast('#777777', '#ffffff')).toBeLessThan(4.5);
  });
});

describe('UX-AC-14 freshness tokens on surface ≥ 4.5:1', () => {
  it.each(['greenInk', 'amber', 'muted'] as const)('%s on surface', (token) => {
    expect(contrast(colors[token], colors.surface)).toBeGreaterThanOrEqual(4.5);
  });
});
