# UI reference (extracted from prototype v2 "actions")
Source: `ai_business_advisor_prototype_v2_actions.html` · Author: sdlc-designer · Status: draft (for review) · 2026-12-20
Reuse in every feature. Values that change from the prototype are marked **(a11y fix)**. The contrast ratios below were computed against WCAG 2.x.

## Colour tokens (`packages/ui/tokens.ts`, proposed)
| Token | Hex | Use | Contrast |
|---|---|---|---|
| ink | #14243a | primary text | 15.6:1 on white |
| muted | #5f6f84 | secondary text | 5.1 on white, 4.8 on bg, 4.5 on chip grey: **lowest allowed pairing** |
| bg / bg-phone | #f4f7fb / #f8fafd | screen background | — |
| surface | #ffffff | cards, header | — |
| line | #e3e9f1 | dividers and card borders only (decorative, 1.2:1) | — |
| line-strong **(a11y fix)** | #7d8a9e | input and control borders (needs ≥ 3:1) | 3.5 white, 3.3 bg |
| blue / blue-pale | #1d5fd0 / #eaf2ff | primary actions, links, focus, selected | 5.8 white; 5.2 on pale |
| green / green-pale / green-ink | #11804f / #e7f6ee / #0d5d3a | healthy, success | text on pale **must use green-ink** (7.1); #11804f on pale is 4.45 and fails |
| amber / amber-pale | #9a6200 / #fff4dc | watch, pending, "Demo data" | 4.7 on pale |
| red / red-pale / red-ink | #c23b3b / #fdeeee / #7d2222 | act now, errors | 4.7 on pale; red-ink 8.8 |
| chip-grey | #eef1f6 | neutral data chips | — |

Focus ring **(a11y fix)**: 2px solid `blue` with a 2px offset. The prototype's 30%-alpha ring is below 3:1.

## Type scale (Inter, falling back to the system font; sizes in dp, always scale with the OS font setting)
| Role | Size / weight | Prototype |
|---|---|---|
| screen title | 20 / 700 | 18–19 |
| card title | 16 / 700 | 15 |
| hero figure (₹) | 24 / 800, tabular numerals | 22 |
| body | 14 / 400, line height 1.5 | 12–13 |
| secondary / caption | 13 / 500 | 11 |
| chip / eyebrow | 12 / 700 (eyebrow uppercase, +0.08em letter spacing) | 9–11 |
**(a11y fix)** The prototype uses 9–11px text, sized for a desktop mock-up. The minimum in the app is 12dp, and fonts are never locked (`allowFontScaling` stays on).

## Spacing and shape
4-pt grid: 4, 8, 12, 16, 24, 32. Screen padding 16. Gap between cards 12. Radii: chip 20 (pill), button and input 12, card 16, hero 18. Card shadow `0 4 14 rgba(22,44,75,.05)`. Touch targets ≥ 44×44 (the prototype's 32px menu button becomes 44).

## Patterns
- **App header** (`AppHeader`): white surface with a bottom `line` border. Row 1 holds the brand mark (₹ in a blue gradient square) + business name (16/700, wraps, never truncated) on the left and the ☰ menu button on the right. Row 2 holds the sector chip. Row 3 holds the freshness line, which is tappable from feature 04 on (opens Data connection).
- **Freshness line** (`FreshnessLine`): icon + text, never a coloured dot alone. States: `synced` ("Tally synced today 8:42 AM · data checks passed", green-ink + ✓), `stale` (amber + clock icon, "Being checked"), `never` ("Not yet synced with Tally", muted + ○ icon).
- **Chip** (`Chip`): pill, 12/700. Variants: neutral (chip-grey/muted), info (blue-pale/blue), good (green-pale/green-ink), watch (amber-pale/amber), act (red-pale/red). The label always carries the meaning; colour only repeats it.
- **Card** (`Card`): surface, 1px `line`, radius 16, padding 14–16. The action card anatomy is in PRD §7.2 (owned by 06).
- **Empty state** (`EmptyState`): white box with a dashed `line` border, centred icon, title (16/700), body (14 muted), optional single action.
- **Inline alert** (`InlineAlert`): pale background + ink text + leading icon. Variants: error (red-pale/red-ink), success (green-pale/green-ink), info (blue-pale/ink). Announced as a live region.
- **Buttons** (`Button`): primary (blue on white text), ghost (white with a `line-strong` border). Height ≥ 48, radius 12, loading state = spinner + label kept + disabled.
- **Menu** (`AppMenu`): ☰ opens a sheet of items, each with a label + one-line helper. Order follows PRD §5.2. 01a adds only "Sign out".
- **Tabs**: bottom tab bar (Today, Cash, Ask AI, Impact, Alerts) from R2. R1 has Today only, so **no tab bar in R1**.

## Shared components (proposed owner: 01a, in `packages/ui` or `apps/mobile/src/ui`)
`tokens`, `Text` (type scale roles), `Button`, `TextField` (label above, helper/error below), `Chip`, `Card`, `EmptyState`, `InlineAlert`, `AppHeader`, `FreshnessLine`, `AppMenu`, `ScreenContainer` (safe area + scroll + 16 padding).
**Parallel-overlap note:** 05, 06 and 07 all render `AppHeader`, `Card` and `Chip`. Freeze these props in 01a. After that, a change to a shared component is a separate small PR, merged before the features that depend on it, and is never edited inside two parallel branches.
