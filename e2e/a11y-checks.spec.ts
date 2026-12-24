import { AxeBuilder } from '@axe-core/playwright';
import type { Page } from '@playwright/test';

import {
  CLOCK,
  HALF,
  NBSP,
  POLL_MS,
  RING,
  TICK,
  line,
  routeToday,
  type Checks,
  type Header,
  type TodayRoutes,
} from './helpers/today-checks';
import { expect, test } from './helpers/test';
import { BUSINESS, STATE } from './helpers/users';

// 03 step 15 (tests first): UX-AC-10–13 for the Today line's 03 states on the web build.
// Rows of spec §UX flows & screens: 3 = F7 (too_old), 5 = F6 (checks being_checked),
// 7 = F5 (partial), 8 = F1+ (passed). "◐ differs from ◷" (UX-AC-10): F5 must show ◐, F6/F7 ◷. Both RPCs fulfilled by page.route; page.clock fixes "now"
// (9:30 PM IST 22 Dec, so the line shows "Sun 20 Dec, 9:00 PM") and drives the polls.
// Measurement helpers follow a11y-freshness.spec.ts (02), which stays unchanged.

const NOW = new Date('2026-12-22T16:00:00Z'); // 21:30 IST, 22 Dec
const AS_OF_9PM = '2026-12-20T15:30:00Z'; // "Sun 20 Dec, 9:00 PM"
const WHEN = 'Tally synced Sun 20 Dec, 9:00 PM';
const WHEN_SPOKEN = 'Tally synced Sunday 20 December, 9:00 PM';
const S6 = 'Not yet synced with Tally';

type Shown = 'S6' | 'F7' | 'F6' | 'F5' | 'F5two' | 'F1plus';

const STATES: Record<Shown, { header: Header; checks: Checks; words: string; spoken: string; icon: string }> = {
  S6: { header: { status: 'not_synced', asOf: null }, checks: { status: 'passed' }, words: S6, spoken: S6, icon: RING },
  F7: {
    header: { status: 'fresh', asOf: AS_OF_9PM },
    checks: { status: 'being_checked', reason: 'too_old', areas: [] },
    words: `${WHEN} · Waiting for Tally to sync again`,
    spoken: `${WHEN_SPOKEN}. Waiting for Tally to sync again.`,
    icon: CLOCK,
  },
  F6: {
    header: { status: 'fresh', asOf: AS_OF_9PM },
    checks: { status: 'being_checked', reason: 'checks_failed', areas: [] },
    words: `${WHEN} · Figures being checked`,
    spoken: `${WHEN_SPOKEN}. Figures being checked.`,
    icon: CLOCK,
  },
  F5: {
    header: { status: 'fresh', asOf: AS_OF_9PM },
    checks: { status: 'partial', areas: ['stock'] },
    words: `${WHEN} · Stock figures being checked`,
    spoken: `${WHEN_SPOKEN}. Stock figures being checked.`,
    icon: HALF,
  },
  F5two: {
    header: { status: 'fresh', asOf: AS_OF_9PM },
    checks: { status: 'partial', areas: ['bills', 'stock'] },
    words: `${WHEN} · Bill and stock figures being checked`,
    spoken: `${WHEN_SPOKEN}. Bill and stock figures being checked.`,
    icon: HALF,
  },
  F1plus: {
    header: { status: 'fresh', asOf: AS_OF_9PM },
    checks: { status: 'passed' },
    words: `${WHEN} · Figures match Tally`,
    spoken: `${WHEN_SPOKEN}. Figures match Tally.`,
    icon: TICK,
  },
};

/** The four 03 rows axe and Tab order are checked on (UX-AC-10, 11). */
const ROWS: Shown[] = ['F7', 'F6', 'F5', 'F1plus'];

async function openWith(page: Page, shown: Shown): Promise<TodayRoutes> {
  await page.clock.install({ time: NOW });
  const ctl = await routeToday(page, STATES[shown].header, STATES[shown].checks);
  await page.goto('/');
  await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
  await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${STATES[shown].spoken}`);
  return ctl;
}

// ---------------------------------------------------------------- measurement helpers

type Focused = { name: string; dataStatus: boolean };

/** Tabs `count` times from the top of the document; returns each focused element's name. */
async function tabFromTop(page: Page, count: number): Promise<Focused[]> {
  await page.evaluate(() => {
    const body = document.body;
    body.setAttribute('tabindex', '-1');
    body.focus();
    body.removeAttribute('tabindex');
  });
  const out: Focused[] = [];
  for (let i = 0; i < count; i += 1) {
    await page.keyboard.press('Tab');
    out.push(
      await page.evaluate(() => {
        const el = document.activeElement as HTMLElement | null;
        if (!el || el === document.body) return { name: '<body>', dataStatus: false };
        const name = el.getAttribute('aria-label') ?? el.innerText?.trim() ?? el.tagName;
        const inLine =
          !!el.closest('[aria-label^="Data status: "]') || !!el.querySelector('[aria-label^="Data status: "]');
        return { name, dataStatus: name.startsWith('Data status') || inLine };
      }),
    );
  }
  return out;
}

async function seriousAxe(page: Page): Promise<string[]> {
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  return results.violations
    .filter((v) => v.impact === 'serious' || v.impact === 'critical')
    .map((v) => `${v.id} (${v.impact}): ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`);
}

/** Icon glyph (aria-hidden) and visible words of the line (NBSP read as a space). */
async function iconAndWords(page: Page): Promise<{ icon: string; words: string }> {
  return line(page).evaluate((el) => {
    const icon = el.querySelector('[aria-hidden="true"]')?.textContent?.trim() ?? '';
    const words = Array.from(el.querySelectorAll('*'))
      .filter((n) => !n.closest('[aria-hidden="true"]'))
      .filter((n) => Array.from(n.childNodes).some((c) => c.nodeType === Node.TEXT_NODE))
      .map((n) => n.textContent ?? '')
      .join('')
      .replace(/\u00a0/g, ' ');
    return { icon, words };
  });
}

/** Contrast of each text node of the line (icon included) against its nearest opaque background. */
async function lineContrast(page: Page): Promise<number[]> {
  return line(page).evaluate((el) => {
    const parse = (c: string) => {
      const m = c.match(/rgba?\(([^)]+)\)/);
      if (!m) return null;
      const [r, g, b, a = '1'] = m[1].split(',').map((x) => x.trim());
      return { r: +r, g: +g, b: +b, a: +a };
    };
    const lum = ({ r, g, b }: { r: number; g: number; b: number }) => {
      const f = (v: number) => {
        const s = v / 255;
        return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
      };
      return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
    };
    const bgOf = (n: Element | null) => {
      for (let p = n; p; p = p.parentElement) {
        const c = parse(getComputedStyle(p).backgroundColor);
        if (c && c.a === 1) return c;
      }
      return { r: 255, g: 255, b: 255, a: 1 };
    };
    return Array.from(el.querySelectorAll('*'))
      .filter((n) => Array.from(n.childNodes).some((c) => c.nodeType === Node.TEXT_NODE && c.textContent?.trim()))
      .map((n) => {
        const fg = parse(getComputedStyle(n).color)!;
        const l1 = lum(fg);
        const l2 = lum(bgOf(n));
        return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
      });
  });
}

/** Doubles every text element's font size and line height (200 % text), as in a11y.spec.ts. */
async function scaleText(page: Page, factor = 2) {
  await page.evaluate((f) => {
    for (const el of Array.from(document.querySelectorAll<HTMLElement>('#root *'))) {
      const ownText = Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent?.trim());
      if (!ownText) continue;
      const cs = getComputedStyle(el);
      el.style.fontSize = `${parseFloat(cs.fontSize) * f}px`;
      if (cs.lineHeight.endsWith('px')) el.style.lineHeight = `${parseFloat(cs.lineHeight) * f}px`;
    }
  }, factor);
}

async function horizontalOverflow(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const vw = document.documentElement.clientWidth;
    const out: string[] = [];
    if (document.documentElement.scrollWidth > vw + 1) {
      out.push(`document scrollWidth ${document.documentElement.scrollWidth} > ${vw}`);
    }
    for (const el of Array.from(document.querySelectorAll<HTMLElement>('#root *'))) {
      const r = el.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) continue;
      // The visually hidden live node is 1×1 at -1 px margin by design.
      if (r.width <= 1 && r.height <= 1) continue;
      if (r.right > vw + 1 || r.left < -1) out.push(`${el.tagName} ${r.left.toFixed(0)}..${r.right.toFixed(0)}`);
    }
    return out.slice(0, 10);
  });
}

/** Text of the line fully shown: no ellipsis, clamp or clipping, inside the viewport. */
async function lineNotClipped(page: Page): Promise<string[]> {
  return line(page).evaluate((root) => {
    const out: string[] = [];
    const texts = Array.from(root.querySelectorAll<HTMLElement>('*')).filter((n) =>
      Array.from(n.childNodes).some((c) => c.nodeType === Node.TEXT_NODE && c.textContent?.trim()),
    );
    for (const el of texts) {
      const cs = getComputedStyle(el);
      if (el.scrollWidth > el.clientWidth + 1) out.push(`scrollWidth ${el.scrollWidth} > ${el.clientWidth}`);
      if (el.scrollHeight > el.clientHeight + 1) out.push(`scrollHeight ${el.scrollHeight} > ${el.clientHeight}`);
      if (cs.textOverflow === 'ellipsis') out.push('text-overflow: ellipsis');
      const clamp = cs.getPropertyValue('-webkit-line-clamp');
      if (clamp && clamp !== 'none') out.push(`line-clamp ${clamp}`);
      const r = el.getBoundingClientRect();
      if (r.right > document.documentElement.clientWidth + 1) out.push(`right edge ${r.right.toFixed(0)} beyond viewport`);
      for (let p = el.parentElement; p; p = p.parentElement) {
        const pc = getComputedStyle(p);
        if (pc.overflowX !== 'visible' || pc.overflowY !== 'visible') {
          const pr = p.getBoundingClientRect();
          if (r.left < pr.left - 1 || r.right > pr.right + 1 || r.bottom > pr.bottom + 1 || r.top < pr.top - 1) {
            out.push(`clipped by ancestor ${p.tagName}`);
          }
        }
      }
    }
    return out;
  });
}

/** Line boxes occupied by "9:00 PM" (NBSP) in the line's text: 1 = kept on one line. */
async function timeLineBoxes(page: Page): Promise<number> {
  return line(page).evaluate((root) => {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const t = n.textContent ?? '';
      const i = t.indexOf('9:00\u00a0PM');
      if (i < 0) continue;
      const range = document.createRange();
      range.setStart(n, i);
      range.setEnd(n, i + '9:00\u00a0PM'.length);
      const tops = new Set(
        Array.from(range.getClientRects())
          .filter((r) => r.width > 0)
          .map((r) => Math.round(r.top)),
      );
      return tops.size;
    }
    return -1; // not found (no NBSP or no time)
  });
}

/** Line count of the line's words (by distinct line-box tops of its text). */
async function wordLines(page: Page): Promise<number> {
  return line(page).evaluate((root) => {
    const range = document.createRange();
    const tops = new Set<number>();
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      if (n.parentElement?.closest('[aria-hidden="true"]')) continue;
      range.selectNodeContents(n);
      for (const r of Array.from(range.getClientRects())) if (r.width > 0) tops.add(Math.round(r.top));
    }
    return tops.size;
  });
}

/** Icon top-aligned with the first line of words: |icon top − words top| in px. */
async function iconTopDelta(page: Page): Promise<number> {
  return line(page).evaluate((root) => {
    const icon = root.querySelector('[aria-hidden="true"]') as HTMLElement;
    const words = Array.from(root.querySelectorAll<HTMLElement>('*')).find(
      (n) =>
        !n.closest('[aria-hidden="true"]') &&
        Array.from(n.childNodes).some((c) => c.nodeType === Node.TEXT_NODE && c.textContent?.trim()),
    ) as HTMLElement;
    const ir = icon.getBoundingClientRect();
    const range = document.createRange();
    range.selectNodeContents(words);
    const rects = Array.from(range.getClientRects()).filter((r) => r.width > 0);
    const wordsTop = Math.min(...rects.map((r) => r.top));
    return Math.abs(ir.top - wordsTop);
  });
}

/** Positions of the line and its ancestors: none fixed or sticky (the header scrolls with content). */
async function pinnedAncestors(page: Page): Promise<string[]> {
  return line(page).evaluate((el) => {
    const out: string[] = [];
    for (let p: Element | null = el; p; p = p.parentElement) {
      const pos = getComputedStyle(p).position;
      if (pos === 'fixed' || pos === 'sticky') out.push(`${p.tagName} position: ${pos}`);
    }
    return out;
  });
}

// ---------------------------------------------------------------- tests

test.describe('Today checks line a11y', () => {
  test.use({ storageState: STATE.owner });

  for (const shown of ROWS) {
    test(`UX-AC-10: ${shown} has its icon and words, line text ≥ 4.5:1, axe 0 serious/critical`, async ({ page }) => {
      await openWith(page, shown);
      const { icon, words } = await iconAndWords(page);
      expect(icon, 'icon glyph beside the words').toBe(STATES[shown].icon);
      expect(words).toBe(STATES[shown].words);
      const ratios = await lineContrast(page);
      expect(ratios.length, 'icon and words measured').toBeGreaterThanOrEqual(2);
      for (const ratio of ratios) expect.soft(ratio).toBeGreaterThanOrEqual(4.5);
      expect(await seriousAxe(page)).toEqual([]);
    });
  }

  test('UX-AC-11: Tab order is unchanged from S6 in rows 3, 5, 7, 8; the line is never a Tab stop', async ({ page }) => {
    await openWith(page, 'S6');
    const baseline = await tabFromTop(page, 4);
    expect(baseline[0].name, '01a: ☰ is the first stop').toBe('Menu');
    expect(baseline.some((f) => f.dataStatus)).toBe(false);

    for (const shown of ROWS) {
      const p = await page.context().newPage(); // a fresh page per state (one clock install each)
      await openWith(p, shown);
      const seq = await tabFromTop(p, 4);
      expect.soft(seq.map((f) => f.name), `${shown}: same order as S6`).toEqual(baseline.map((f) => f.name));
      expect.soft(seq.some((f) => f.dataStatus), `${shown}: line never focused`).toBe(false);
      const attrs = await line(p).evaluate((el) => ({
        role: el.getAttribute('role'),
        tabindex: el.getAttribute('tabindex'),
        nestedFocusable: el.querySelectorAll('[tabindex]:not([tabindex="-1"]), button, a[href]').length,
      }));
      expect.soft(attrs.role, `${shown}: no button role`).not.toBe('button');
      expect.soft(attrs.tabindex === null || Number(attrs.tabindex) < 0, `${shown}: not tabbable`).toBe(true);
      expect.soft(attrs.nestedFocusable, `${shown}: nothing focusable inside`).toBe(0);
      await p.close();
    }
  });

  test.describe('320 px', () => {
    test.use({ viewport: { width: 320, height: 700 } });

    for (const shown of ['F7', 'F5two'] as const) {
      test(`UX-AC-12: ${shown} at 200 % text wraps under the top-aligned icon, no truncation or horizontal scroll, "9:00 PM" on one line, header scrolls`, async ({
        page,
      }) => {
        await openWith(page, shown);
        expect(STATES[shown].words).toContain('9:00 PM');
        expect.soft(await horizontalOverflow(page), 'before scaling').toEqual([]);
        await scaleText(page);
        expect(await wordLines(page), 'the line wraps (more than one line at 200 %)').toBeGreaterThan(1);
        expect.soft(await iconTopDelta(page), 'icon top-aligned with the first line of words (px)').toBeLessThanOrEqual(4);
        expect.soft(await lineNotClipped(page), 'no truncation or clipping').toEqual([]);
        expect.soft(await horizontalOverflow(page), 'no horizontal scroll at 200 %').toEqual([]);
        expect.soft(await timeLineBoxes(page), `"9:00${NBSP}PM" in one line box`).toBe(1);
        expect.soft(await pinnedAncestors(page), 'header not fixed or sticky').toEqual([]);
      });
    }
  });

  for (const reducedMotion of ['reduce', 'no-preference'] as const) {
    test.describe(`reduced motion: ${reducedMotion}`, () => {
      test.use({ reducedMotion });

      test('UX-AC-13: the line swaps F1+ → F5 → F6 with no animation or transition', async ({ page }) => {
        const ctl = await openWith(page, 'F1plus');
        await page.evaluate(() => {
          const w = window as unknown as { __anim: number[] };
          w.__anim = [];
          new MutationObserver(() => {
            w.__anim.push(document.getAnimations().filter((a) => a.playState === 'running').length);
          }).observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true });
        });
        ctl.checks = STATES.F5.checks;
        await page.clock.runFor(POLL_MS);
        await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${STATES.F5.spoken}`);
        ctl.checks = STATES.F6.checks;
        await page.clock.runFor(POLL_MS);
        await expect(line(page)).toHaveAttribute('aria-label', `Data status: ${STATES.F6.spoken}`);

        const samples = await page.evaluate(() => (window as unknown as { __anim: number[] }).__anim);
        expect(samples.length, 'mutations were observed').toBeGreaterThan(0);
        expect(Math.max(...samples), 'running animations during the swaps').toBe(0);
        expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
        const styles = await line(page).evaluate((el) =>
          [el, ...Array.from(el.querySelectorAll('*'))].map((n) => {
            const cs = getComputedStyle(n);
            return `${cs.transitionDuration}|${cs.animationName}`;
          }),
        );
        for (const s of styles) expect.soft(s).toMatch(/^0s(, 0s)*\|none$/);
      });
    });
  }
});
