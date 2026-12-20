/** Design tokens from sdlc/product/references/ui-reference.md (a11y-fixed values). */
export const colors = {
  ink: '#14243a',
  muted: '#5f6f84',
  bg: '#f4f7fb',
  bgPhone: '#f8fafd',
  surface: '#ffffff',
  line: '#e3e9f1',
  lineStrong: '#7d8a9e',
  blue: '#1d5fd0',
  bluePale: '#eaf2ff',
  green: '#11804f',
  greenPale: '#e7f6ee',
  greenInk: '#0d5d3a',
  amber: '#9a6200',
  amberPale: '#fff4dc',
  red: '#c23b3b',
  redPale: '#fdeeee',
  redInk: '#7d2222',
  chipGrey: '#eef1f6',
} as const;

export type ColorToken = keyof typeof colors;

/** 4-pt grid. */
export const space = { xs: 4, sm: 8, md: 12, lg: 16, xl: 24, xxl: 32 } as const;

export const radii = { chip: 20, control: 12, card: 16, hero: 18 } as const;

/** Type scale (dp). Fonts always scale with the OS setting; minimum 12. */
export const type = {
  screenTitle: { fontSize: 20, fontWeight: '700', lineHeight: 26 },
  cardTitle: { fontSize: 16, fontWeight: '700', lineHeight: 22 },
  hero: { fontSize: 24, fontWeight: '800', lineHeight: 30, fontVariant: ['tabular-nums'] },
  body: { fontSize: 14, fontWeight: '400', lineHeight: 21 },
  secondary: { fontSize: 13, fontWeight: '500', lineHeight: 18 },
  chip: { fontSize: 12, fontWeight: '700', lineHeight: 16 },
  eyebrow: {
    fontSize: 12,
    fontWeight: '700',
    lineHeight: 16,
    textTransform: 'uppercase',
    letterSpacing: 0.96,
  },
} as const;

export type TypeRole = keyof typeof type;

/** Minimum touch target (A11Y-6). */
export const TOUCH_TARGET = 44;

/** Focus ring (a11y fix): 2px solid blue, 2px offset. */
export const focusRing = {
  outlineColor: colors.blue,
  outlineStyle: 'solid',
  outlineWidth: 2,
  outlineOffset: 2,
} as const;

export const cardShadow = {
  boxShadow: '0px 4px 14px rgba(22, 44, 75, 0.05)',
} as const;

export const fontFamily = 'Inter, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif';
