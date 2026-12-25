import { AxeBuilder } from '@axe-core/playwright';
import type { Locator, Page } from '@playwright/test';

import { expect, requestCode, test } from './helpers/test';
import { BUSINESS, FIXTURE, STATE, uniqueEmail } from './helpers/users';

// AC-33..39 on the Expo web build (step 10, tests first). Native a11y → 01b / manual (C10).
// The OTP screen is reached with a mocked /auth/v1/otp unless the test needs a real code,
// so a11y checks send no email and never meet the OTP rate limit.

const RPC = '**/rest/v1/rpc/today_header';
const E1 = 'Enter a valid email, like name@business.com.';
const C5 = 'Code is wrong or expired. Request a new one.';
const E6 = "We couldn't load your business. Try again.";
const S6 = 'Not yet synced with Tally';
const S8_TITLE = 'No business linked yet';
const BRAND = 'AI Business Advisor';
// Long, unbreakable-looking address to prove wrapping at 360 px / 200 % text (synthetic).
const LONG_EMAIL = 'a11y.check.with.a.rather.long.address@nexa.test';

// ---------------------------------------------------------------- helpers

async function openOtpMocked(page: Page, email = LONG_EMAIL) {
  await page.route('**/auth/v1/otp**', (route) => route.fulfill({ status: 200, json: {} }));
  await page.goto('/sign-in');
  await page.getByLabel('Email', { exact: true }).fill(email);
  await page.getByRole('button', { name: 'Send code', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeVisible();
}

async function openToday(page: Page) {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
}

async function openE6(page: Page) {
  await page.route(RPC, (route) => route.fulfill({ status: 500, json: { message: 'e2e: server error' } }));
  await page.goto('/');
  await expect(page.getByText(E6, { exact: true })).toBeVisible();
}

async function openNoBusiness(page: Page) {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: S8_TITLE, exact: true })).toBeVisible();
}

type Focused = { name: string; visible: boolean };

/** Tabs `count` times from the top of the document; returns each focused control's name and ring. */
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
        if (!el || el === document.body) return { name: '<body>', visible: false };
        const cs = getComputedStyle(el);
        const outline = cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) > 0;
        const shadow = cs.boxShadow !== 'none' && cs.boxShadow !== '';
        return {
          name: el.getAttribute('aria-label') ?? el.innerText?.trim() ?? el.tagName,
          visible: outline || shadow,
        };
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

type Box = { name: string; x: number; y: number; w: number; h: number };

/** Every visible tappable element (buttons, inputs, links, focusable roles). */
async function targets(page: Page): Promise<Box[]> {
  return page.evaluate(() => {
    const sel = 'button, input, textarea, select, a[href], [role="button"], [role="link"], [tabindex="0"]';
    const seen = new Set<Element>();
    const boxes: Box[] = [];
    for (const el of Array.from(document.querySelectorAll<HTMLElement>(sel))) {
      if (seen.has(el)) continue;
      seen.add(el);
      const r = el.getBoundingClientRect();
      const cs = getComputedStyle(el);
      if (r.width === 0 || r.height === 0 || cs.visibility === 'hidden' || cs.display === 'none') continue;
      boxes.push({
        name: el.getAttribute('aria-label') ?? el.innerText?.trim() ?? el.tagName,
        x: r.left,
        y: r.top,
        w: r.width,
        h: r.height,
      });
    }
    return boxes;
  });
}

function targetProblems(boxes: Box[]): string[] {
  const problems: string[] = [];
  for (const b of boxes) {
    if (b.w < 44 - 0.5 || b.h < 44 - 0.5) problems.push(`${b.name}: ${b.w.toFixed(0)}×${b.h.toFixed(0)} < 44×44`);
  }
  for (let i = 0; i < boxes.length; i += 1) {
    for (let j = i + 1; j < boxes.length; j += 1) {
      const a = boxes[i];
      const b = boxes[j];
      const contains = (p: Box, q: Box) => p.x <= q.x && p.y <= q.y && p.x + p.w >= q.x + q.w && p.y + p.h >= q.y + q.h;
      if (contains(a, b) || contains(b, a)) continue; // nested (e.g. a wrapper and its control)
      const dx = Math.max(0, Math.max(a.x, b.x) - Math.min(a.x + a.w, b.x + b.w));
      const dy = Math.max(0, Math.max(a.y, b.y) - Math.min(a.y + a.h, b.y + b.h));
      const gap = dx > 0 && dy > 0 ? Math.hypot(dx, dy) : Math.max(dx, dy);
      if (gap < 8 - 0.5) problems.push(`${a.name} ↔ ${b.name}: gap ${gap.toFixed(1)} px < 8`);
    }
  }
  return problems;
}

/** Elements that stick out of the viewport horizontally (would need a horizontal scroll). */
async function horizontalOverflow(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const vw = document.documentElement.clientWidth;
    const out: string[] = [];
    if (document.documentElement.scrollWidth > vw + 1) out.push(`document scrollWidth ${document.documentElement.scrollWidth} > ${vw}`);
    for (const el of Array.from(document.querySelectorAll<HTMLElement>('#root *'))) {
      const r = el.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) continue;
      if (r.right > vw + 1 || r.left < -1) {
        out.push(`${el.tagName}${el.getAttribute('aria-label') ? `[${el.getAttribute('aria-label')}]` : ''} ${r.left.toFixed(0)}..${r.right.toFixed(0)}`);
      }
    }
    return out.slice(0, 10);
  });
}

/** Doubles every text element's font size and line height (200 % text). */
async function scaleText(page: Page, factor = 2) {
  await page.evaluate((f) => {
    for (const el of Array.from(document.querySelectorAll<HTMLElement>('#root *'))) {
      const ownText = Array.from(el.childNodes).some((n) => n.nodeType === Node.TEXT_NODE && n.textContent?.trim());
      if (!ownText && el.tagName !== 'INPUT') continue;
      const cs = getComputedStyle(el);
      el.style.fontSize = `${parseFloat(cs.fontSize) * f}px`;
      if (cs.lineHeight.endsWith('px')) el.style.lineHeight = `${parseFloat(cs.lineHeight) * f}px`;
    }
  }, factor);
}

/** True when the element's text is fully shown: not cut by itself or by a horizontally clipping ancestor. */
async function notClipped(locator: Locator): Promise<string[]> {
  return locator.evaluate((el: HTMLElement) => {
    const out: string[] = [];
    if (el.scrollWidth > el.clientWidth + 1) out.push(`scrollWidth ${el.scrollWidth} > clientWidth ${el.clientWidth}`);
    if (el.scrollHeight > el.clientHeight + 1) out.push(`scrollHeight ${el.scrollHeight} > clientHeight ${el.clientHeight}`);
    const cs = getComputedStyle(el);
    if (cs.textOverflow === 'ellipsis') out.push('text-overflow: ellipsis');
    const r = el.getBoundingClientRect();
    if (r.right > document.documentElement.clientWidth + 1) out.push(`right edge ${r.right.toFixed(0)} beyond viewport`);
    for (let p = el.parentElement; p; p = p.parentElement) {
      const pc = getComputedStyle(p);
      if (pc.overflowX !== 'visible') {
        const pr = p.getBoundingClientRect();
        if (r.left < pr.left - 1 || r.right > pr.right + 1) out.push(`clipped by ancestor ${p.tagName}`);
      }
    }
    return out;
  });
}

async function describedByText(field: Locator): Promise<string> {
  return field.evaluate((el) => {
    const ids = (el.getAttribute('aria-describedby') ?? '').split(/\s+/).filter(Boolean);
    return ids.map((id) => document.getElementById(id)?.textContent ?? '').join(' ');
  });
}

async function hasIconAndWords(container: Locator, words: string): Promise<boolean> {
  return container.evaluate((el, w) => {
    const text = (el as HTMLElement).innerText;
    const icon = Array.from(el.querySelectorAll('[aria-hidden="true"]')).some((n) => n.textContent?.trim());
    return icon && text.includes(w);
  }, words);
}

// ---------------------------------------------------------------- signed out

test.describe('signed out', () => {
  test('AC-33: Sign-in tab order, visible focus, Enter submits', async ({ page }) => {
    const otpCalls: string[] = [];
    page.on('request', (r) => {
      if (r.url().includes('/auth/v1/otp')) otpCalls.push(r.url());
    });
    await page.goto('/sign-in');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    const seq = await tabFromTop(page, 2);
    expect(seq.map((f) => f.name)).toEqual(['Email', 'Send code']);
    for (const f of seq) expect.soft(f.visible, `focus ring visible on "${f.name}"`).toBe(true);

    await page.getByLabel('Email', { exact: true }).fill('not-an-email');
    await page.getByLabel('Email', { exact: true }).press('Enter');
    await expect(page.getByText(E1, { exact: true })).toBeVisible();
    expect(otpCalls).toEqual([]);
  });

  test('AC-33: OTP tab order is back → field → Verify (→ resend)', async ({ page }) => {
    await openOtpMocked(page);
    const seq = await tabFromTop(page, 4);
    const names = seq.map((f) => f.name);
    expect(names.slice(0, 3)).toEqual(['Change email', '6-digit code', 'Verify']);
    if (names[3] !== '<body>') expect(names[3]).toMatch(/^Send a new code/);
    for (const f of seq.slice(0, 3)) expect.soft(f.visible, `focus ring visible on "${f.name}"`).toBe(true);
  });

  test('AC-34: focus moves to the title on Sign-in and OTP', async ({ page }) => {
    await page.goto('/sign-in');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeFocused();
    await openOtpMocked(page);
    await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeFocused();
  });

  test('AC-34: E1 is in a polite live region and linked to the Email field', async ({ page }) => {
    await page.goto('/sign-in');
    const email = page.getByLabel('Email', { exact: true });
    await email.fill('not-an-email');
    await page.getByRole('button', { name: 'Send code', exact: true }).click();
    await expect(page.locator('[aria-live="polite"]').filter({ hasText: E1 })).toHaveCount(1);
    expect(await describedByText(email)).toContain(E1);
  });

  test('AC-34: the wrong/expired code message (C5) is assertive and linked to the code field', async ({ page }) => {
    await page.route('**/auth/v1/verify**', (route) =>
      route.fulfill({
        status: 403,
        json: { code: 403, error_code: 'otp_expired', msg: 'Token has expired or is invalid' },
      }),
    );
    await openOtpMocked(page);
    const field = page.getByLabel('6-digit code', { exact: true });
    await field.fill('123456');
    await expect(page.locator('[aria-live="assertive"]').filter({ hasText: C5 })).toHaveCount(1);
    expect(await describedByText(field)).toContain(C5);
    await expect(field).toBeFocused();
  });

  test('AC-35: Sign-in and OTP names, roles and one-time-code autofill', async ({ page }) => {
    await page.goto('/sign-in');
    await expect(page.getByRole('textbox', { name: 'Email', exact: true })).toHaveAttribute('autocomplete', 'email');
    await expect(page.getByRole('button', { name: 'Send code', exact: true })).toBeVisible();

    await openOtpMocked(page);
    await expect(page.getByRole('textbox', { name: '6-digit code', exact: true })).toHaveAttribute(
      'autocomplete',
      'one-time-code',
    );
    await expect(page.getByRole('button', { name: 'Verify', exact: true })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Change email', exact: true })).toBeVisible();
    await expect(
      page.getByRole('button', { name: /^Send a new code in \d:\d{2}$/ }),
    ).toBeVisible();
  });

  test.describe('real code', () => {
    test.use({ permissions: ['clipboard-read', 'clipboard-write'] });

    test('AC-35: the OTP field accepts a pasted code', async ({ page, secrets }) => {
      const email = uniqueEmail('paste');
      await page.goto('/sign-in');
      const code = await requestCode(page, email, secrets);
      await page.evaluate((c) => navigator.clipboard.writeText(c), code);
      const field = page.getByLabel('6-digit code', { exact: true });
      await field.focus();
      await page.keyboard.press('ControlOrMeta+V');
      // A pasted full code auto-submits; no membership → No business.
      await expect(page.getByRole('heading', { name: S8_TITLE, exact: true })).toBeVisible();
    });
  });

  test('AC-36: axe finds no serious/critical issues on Sign-in and OTP; errors carry icon + words', async ({
    page,
  }) => {
    await page.goto('/sign-in');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    expect.soft(await seriousAxe(page), 'Sign-in').toEqual([]);

    await page.getByLabel('Email', { exact: true }).fill('not-an-email');
    await page.getByRole('button', { name: 'Send code', exact: true }).click();
    const alert = page.locator('[aria-live]').filter({ hasText: E1 }).first();
    await expect(alert).toBeVisible();
    expect.soft(await hasIconAndWords(alert, E1), 'E1 has an icon plus words').toBe(true);
    expect.soft(await seriousAxe(page), 'Sign-in with E1').toEqual([]);

    await openOtpMocked(page);
    expect.soft(await seriousAxe(page), 'OTP').toEqual([]);
  });

  test('AC-37: Sign-in and OTP targets are ≥ 44×44 with ≥ 8 px between them', async ({ page }) => {
    await page.goto('/sign-in');
    await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
    expect.soft(targetProblems(await targets(page)), 'Sign-in').toEqual([]);
    await openOtpMocked(page);
    expect.soft(targetProblems(await targets(page)), 'OTP').toEqual([]);
  });

  test.describe('reduced motion', () => {
    test.use({ reducedMotion: 'reduce' });

    test('AC-38: sending a code shows static text and no spinner', async ({ page }) => {
      let release!: () => void;
      const held = new Promise<void>((r) => (release = r));
      await page.route('**/auth/v1/otp**', async (route) => {
        await held;
        await route.fulfill({ status: 200, json: {} });
      });
      await page.goto('/sign-in');
      await page.getByLabel('Email', { exact: true }).fill(LONG_EMAIL);
      await page.getByRole('button', { name: 'Send code', exact: true }).click();
      await expect(page.getByText(/^(Loading|Sending…)$/)).toBeVisible();
      await expect(page.getByRole('progressbar')).toHaveCount(0);
      expect(await page.evaluate(() => document.getAnimations().filter((a) => a.playState === 'running').length)).toBe(0);
      release();
      await expect(page.getByRole('heading', { name: 'Enter your code', exact: true })).toBeVisible();
    });
  });

  test.describe('360 px', () => {
    test.use({ viewport: { width: 360, height: 740 } });

    test('AC-39: Sign-in and OTP have no horizontal scroll; the email wraps at 200 % text', async ({ page }) => {
      await page.goto('/sign-in');
      await expect(page.getByRole('heading', { name: 'Sign in', exact: true })).toBeVisible();
      expect.soft(await horizontalOverflow(page), 'Sign-in').toEqual([]);

      await openOtpMocked(page);
      expect.soft(await horizontalOverflow(page), 'OTP').toEqual([]);
      await scaleText(page);
      const s2 = page.getByText(LONG_EMAIL, { exact: false });
      expect.soft(await notClipped(s2), 'S2 with the email at 200 %').toEqual([]);
      expect.soft(await horizontalOverflow(page), 'OTP at 200 %').toEqual([]);
    });
  });
});

// ---------------------------------------------------------------- Today (owner)

test.describe('Today', () => {
  test.use({ storageState: STATE.owner });

  test('AC-33: Today tab order, menu traps focus, Esc closes and returns focus to ☰', async ({ page }) => {
    await openToday(page);
    const seq = await tabFromTop(page, 1);
    expect(seq.map((f) => f.name)).toEqual(['Menu']);
    expect.soft(seq[0].visible, 'focus ring visible on ☰').toBe(true);

    await page.keyboard.press('Enter');
    const item = page.getByRole('button', { name: 'Sign out', exact: true });
    await expect(item).toBeVisible();
    for (let i = 0; i < 4; i += 1) {
      await page.keyboard.press('Tab');
      const inside = await page.evaluate(() => {
        const label = document.activeElement?.getAttribute('aria-label');
        return ['Classic dashboard', 'All insights', 'All tasks', 'Data connection', 'Sign out everywhere', 'Sign out', 'Close menu'].includes(label ?? '');
      });
      expect(inside, `focus stays in the open menu (Tab ${i + 1})`).toBe(true);
    }
    await page.keyboard.press('Escape');
    await expect(item).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Menu', exact: true })).toBeFocused();
  });

  test('AC-34: focus moves to the header title (business name)', async ({ page }) => {
    await openToday(page);
    await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeFocused();
  });

  test('AC-34: on E6 focus is on the brand title and E6 is in a polite live region', async ({ page }) => {
    await openE6(page);
    await expect(page.getByRole('heading', { name: BRAND, exact: true })).toBeFocused();
    await expect(page.locator('[aria-live="polite"]').filter({ hasText: E6 })).toHaveCount(1);
  });

  test('AC-35: Today names and roles', async ({ page }) => {
    await openToday(page);
    await expect(page.getByRole('button', { name: 'Menu', exact: true })).toBeVisible();
    await expect(page.getByLabel(`Data status: ${S6}`, { exact: true })).toBeVisible();
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    await expect(page.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
  });

  test('AC-36: axe finds no serious/critical issues on Today and E6; statuses carry icon + words', async ({
    page,
  }) => {
    await openToday(page);
    expect.soft(await seriousAxe(page), 'Today').toEqual([]);
    expect
      .soft(await hasIconAndWords(page.getByLabel(`Data status: ${S6}`, { exact: true }), S6), 'freshness icon + words')
      .toBe(true);

    await openE6(page);
    expect.soft(await seriousAxe(page), 'E6').toEqual([]);
    const alert = page.locator('[aria-live]').filter({ hasText: E6 }).first();
    expect.soft(await hasIconAndWords(alert, E6), 'E6 icon + words').toBe(true);
  });

  test('AC-37: Today targets (menu closed and open) are ≥ 44×44 with ≥ 8 px gaps', async ({ page }) => {
    await openToday(page);
    expect.soft(targetProblems(await targets(page)), 'Today').toEqual([]);
    await page.getByRole('button', { name: 'Menu', exact: true }).click();
    await expect(page.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
    expect.soft(targetProblems(await targets(page)), 'Today, menu open').toEqual([]);
  });

  test.describe('reduced motion', () => {
    test.use({ reducedMotion: 'reduce' });

    test('AC-38: loading Today shows static text and no spinner', async ({ page }) => {
      let release!: () => void;
      const held = new Promise<void>((r) => (release = r));
      await page.route(RPC, async (route) => {
        await held;
        await route.continue();
      });
      await page.goto('/');
      await expect(page.getByText(/^Loading( your business)?$/).first()).toBeVisible();
      await expect(page.getByRole('progressbar')).toHaveCount(0);
      expect(await page.evaluate(() => document.getAnimations().filter((a) => a.playState === 'running').length)).toBe(0);
      release();
      await expect(page.getByRole('heading', { name: BUSINESS.nexa, exact: true })).toBeVisible();
    });
  });

  test.describe('360 px', () => {
    test.use({ viewport: { width: 360, height: 740 } });

    test('AC-39: Today has no horizontal scroll; the business name wraps at 200 % text', async ({ page }) => {
      await openToday(page);
      expect.soft(await horizontalOverflow(page), 'Today').toEqual([]);
      await scaleText(page);
      const name = page.getByRole('heading', { name: BUSINESS.nexa, exact: true });
      expect.soft(await notClipped(name), 'business name at 200 %').toEqual([]);
      expect.soft(await horizontalOverflow(page), 'Today at 200 %').toEqual([]);
    });
  });
});

// ---------------------------------------------------------------- No business (nomember)

test.describe('No business', () => {
  test.use({ storageState: STATE.nomember });

  test('AC-33/34: focus on the S8 title; Sign out is the only tab stop', async ({ page }) => {
    await openNoBusiness(page);
    await expect(page.getByRole('heading', { name: S8_TITLE, exact: true })).toBeFocused();
    const seq = await tabFromTop(page, 1);
    expect(seq.map((f) => f.name)).toEqual(['Sign out']);
    expect.soft(seq[0].visible, 'focus ring visible on Sign out').toBe(true);
  });

  test('AC-36/37: axe and target sizes on No business', async ({ page }) => {
    await openNoBusiness(page);
    expect.soft(await seriousAxe(page), 'No business').toEqual([]);
    expect.soft(targetProblems(await targets(page)), 'No business').toEqual([]);
  });

  test.describe('360 px', () => {
    test.use({ viewport: { width: 360, height: 740 } });

    test('AC-39: No business has no horizontal scroll; the email wraps at 200 % text', async ({ page }) => {
      await openNoBusiness(page);
      expect.soft(await horizontalOverflow(page), 'No business').toEqual([]);
      await scaleText(page);
      const body = page.getByText(`${FIXTURE.nomember} isn't linked to a business.`, { exact: false });
      expect.soft(await notClipped(body), 'S8 body with the email at 200 %').toEqual([]);
      expect.soft(await horizontalOverflow(page), 'No business at 200 %').toEqual([]);
    });
  });
});
