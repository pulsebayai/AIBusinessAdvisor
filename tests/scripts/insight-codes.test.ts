/**
 * 06c PR-G step 5, AC-7 and AC-11 — every insight code, hidden reason and `figures.shown` key that the merged migration
 * (supabase/migrations/20261226000601_insight_rules.sql) can return has its meaning in the app: the code is listed in
 * its section with its vital link, its sentence can be written from exactly the keys SQL sends, and a hidden reason
 * reads as "being reviewed" or "being checked". A new code, key or certification reason in SQL without a meaning here
 * fails, and the failure names it. Plus the AC-7 wording scan of `copy.insights`.
 *
 * App contract used here (tester, 2026-12-25; see packages/shared/src/insights.test.ts I1 to I8):
 *   packages/shared: INSIGHT_CODES, toInsights(rows) → { watch, good, someHidden: { review, checking }, … }.
 *   apps/mobile/src/features/insights/insightText.ts: insightText(item: Insight) → the item's one sentence (texts in
 *   copy.insights; amounts as formatRupees(amount).exact; percentages printed as given, ".0" dropped).
 */
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';

import { copy } from '../../apps/mobile/src/copy';
import { insightText } from '../../apps/mobile/src/features/insights/insightText';
import { INSIGHT_CODES, formatRupees, toInsights } from '../../packages/shared/src/index';

const root = path.resolve(__dirname, '../..');
const dir = path.join(root, 'supabase/migrations');
const sql = readdirSync(dir)
  .filter((f) => f.endsWith('.sql'))
  .sort()
  .map((f) => readFileSync(path.join(dir, f), 'utf8'))
  .join('\n');

/** Body of the last definition of a function. */
function body(name: string): string {
  const at = Math.max(sql.lastIndexOf(`create function ${name}(`), sql.lastIndexOf(`create or replace function ${name}(`));
  if (at < 0) throw new Error(`${name} not found`);
  const rest = sql.slice(at);
  const tag = /\$\w*\$/.exec(rest)![0];
  const from = rest.indexOf(tag) + tag.length;
  return rest.slice(from, rest.indexOf(tag, from));
}
const matches = (text: string, re: RegExp) => [...new Set([...text.matchAll(re)].map((m) => m[1]))];
const unq = (s: string) => (s === 'null' ? null : s.replace(/'/g, ''));

// ---------------------------------------------------------------- what SQL can return

const judge = body('metrics.judge_insights');

/** The items in rank order: code, kind, figures it needs, vital, card rule. */
const ITEMS = [
  ...judge.matchAll(/\((\d+), '([a-z_]+)', '([a-z]+)', array\[([^\]]*)\], (null|'[a-z_]+'), (null|'[a-z_]+'), (null|'[a-z_]+')\)/g),
].map((m) => ({ rank: Number(m[1]), code: m[2], kind: m[3], needs: matches(m[4], /'([a-z0-9_]+)'/g), vital: unq(m[5]) }));

/** Keys under `figures.shown`, per code (an item missing from the case sends `{}`). */
const SHOWN = (() => {
  const from = judge.indexOf('jsonb_strip_nulls(case s.code');
  const to = judge.indexOf("else '{}'::jsonb end))", from);
  if (from < 0 || to < 0) throw new Error('figures.shown case not found');
  const out: Record<string, string[]> = {};
  for (const part of judge.slice(from, to).split("when '").slice(1)) {
    const code = /^([a-z_]+)'/.exec(part)![1];
    out[code] = matches(part, /'([a-z_]+)', round\(/g);
  }
  return out;
})();

/** Hidden reasons the insight functions name themselves that mean "an accountant has not reviewed something yet". */
const REVIEW_REASONS = matches(judge, /'([a-z_]+_not_certified|[a-z_]+_limit_missing)'/g);
/** Other reasons insight functions give themselves (not about review). */
const OWN_OTHER = matches(judge, /coalesce\(p_cards -> i\.card ->> 'reason', '([a-z_]+)'\)/g);
/** Reasons that reach an insight from the figures: metric statuses and area reasons. */
const FIGURE_REASONS = [
  ...matches(body('metrics.metric_answer'), /then '([a-z_]+)'/g).filter((s) => !['ok', 'no_value', 'not_certified'].includes(s)),
  ...matches(body('app.area_status'), /\(\s*\d+, '([a-z_]+)',/g).filter((r) => r !== 'ok'),
];

// ---------------------------------------------------------------- rows

/** What the app needs to print, per code (the keys of the sentence). */
const SHOWN_KEYS: Record<string, string[]> = {
  supplier_share: ['share_pct', 'cmp_pct', 'change_points'],
  customer_share: ['share_pct', 'cmp_pct', 'change_points'],
  buying_ahead: ['purchases_change_pct', 'sales_change_pct', 'stock_days_change_pct'],
  expenses_up: ['change_pct'],
  unsold_stock: [],
  sales_up: ['change_pct'],
  margin_up: ['margin_pct', 'change_points'],
  collections_faster: ['down_pct'],
  stock_faster: ['down_pct'],
};
/** A number for each key, chosen so the sentence shows it: 73.4 → "73.4%". */
const SAMPLE: Record<string, number> = {
  share_pct: 73.4, cmp_pct: 58.2, change_points: 15.2, purchases_change_pct: 16.1, sales_change_pct: 6.3, stock_days_change_pct: 25.7,
  change_pct: 25.5, margin_pct: 20.8, down_pct: 18.4,
};

const rowFor = (item: (typeof ITEMS)[number], over: Record<string, unknown> = {}) => ({
  rank: item.rank, code: item.code, kind: item.kind, state: 'shows', hidden_reason: null, method_version: 1, provisional: true,
  as_of_date: '2026-12-24', source_as_of: '2026-12-24T12:00:00+00:00',
  figures: {
    ...Object.fromEntries(item.needs.map((c, i) => [c, { value: 330000 + i, cmp: 300000, basis: 'last_year', version: 1 }])),
    shown: Object.fromEntries((SHOWN[item.code] ?? []).map((k) => [k, SAMPLE[k]])),
  },
  ...over,
});
const run = (rows: unknown[]) => toInsights(rows as Parameters<typeof toInsights>[0]);

// ---------------------------------------------------------------- tests

describe('06c insight codes from the merged migration (AC-11)', () => {
  it('the app knows exactly the nine codes, in rank order', () => {
    expect(ITEMS.map((i) => i.rank)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9]);
    expect([...INSIGHT_CODES]).toEqual(ITEMS.map((i) => i.code));
  });

  it('every shown key SQL sends is one the sentence uses, and the other way round (unknown ones named)', () => {
    expect(Object.keys(SHOWN).sort()).toEqual(ITEMS.map((i) => i.code).filter((c) => c !== 'unsold_stock').sort());
    const failures: string[] = [];
    for (const { code } of ITEMS) {
      const sent = [...(SHOWN[code] ?? [])].sort();
      const used = [...(SHOWN_KEYS[code] ?? ['?'])].sort();
      if (JSON.stringify(sent) !== JSON.stringify(used)) failures.push(`${code}: SQL ${sent.join(',')} / app ${used.join(',')}`);
    }
    expect(failures).toEqual([]);
  });

  it('every code is listed in its own section, with its vital link and one sentence', () => {
    const failures: string[] = [];
    for (const item of ITEMS) {
      const i = run([rowFor(item)]);
      const list = item.kind === 'watch' ? i?.watch : i?.good;
      const got = list?.find((x) => x.code === item.code);
      if (!got) {
        failures.push(`${item.code}: not listed under ${item.kind}`);
        continue;
      }
      if (got.vital !== item.vital) failures.push(`${item.code}: vital ${String(got.vital)} (SQL ${String(item.vital)})`);
      const text = insightText(got);
      if (typeof text !== 'string' || !/^[A-Z₹0-9].*\.$/.test(text) || /undefined|NaN|null|\{|\}|\.0%|\.0 /.test(text)) {
        failures.push(`${item.code}: "${String(text)}"`);
      }
      // a share's change_points only picks "up" or "down"; every other key is printed
      for (const k of SHOWN_KEYS[item.code].filter((x) => !(x === 'change_points' && item.code.endsWith('_share')))) {
        const n = String(Math.abs(SAMPLE[k]));
        if (!text.includes(n)) failures.push(`${item.code}: ${k} (${n}) not in "${text}"`);
      }
    }
    expect(failures).toEqual([]);
  });

  it('the two items with an amount quote the figure in exact rupees', () => {
    for (const code of ['unsold_stock', 'expenses_up']) {
      const item = ITEMS.find((i) => i.code === code)!;
      const got = [...(run([rowFor(item)])?.watch ?? [])][0];
      expect(insightText(got)).toContain(formatRupees(330000).exact);
    }
  });

  it('an unknown code is dropped', () => {
    const later = { ...rowFor(ITEMS[0]), code: 'cash_squeeze', rank: 10 };
    const i = run([later, rowFor(ITEMS[5])]);
    expect([...(i?.watch ?? []), ...(i?.good ?? [])].map((x) => x.code)).toEqual([ITEMS[5].code]);
  });

  it('every review reason SQL names reads "appear once an accountant has reviewed the rules" (unknown ones named)', () => {
    expect(REVIEW_REASONS.sort()).toEqual(['card_not_certified', 'figure_not_certified', 'rating_limit_missing', 'rating_not_certified']);
    const failures = REVIEW_REASONS.filter(
      (r) => JSON.stringify(run([{ ...rowFor(ITEMS[0]), state: 'unknown', hidden_reason: r, figures: null }])?.someHidden) !==
        JSON.stringify({ review: true, checking: false }),
    );
    expect(failures).toEqual([]);
  });

  it('every other reason reads "being checked"', () => {
    const reasons = [...OWN_OTHER, ...FIGURE_REASONS];
    expect(reasons).toEqual(expect.arrayContaining(['hidden', 'pending', 'off', 'no_consent', 'too_old']));
    const failures = reasons.filter(
      (r) => JSON.stringify(run([{ ...rowFor(ITEMS[0]), state: 'unknown', hidden_reason: r, figures: null }])?.someHidden) !==
        JSON.stringify({ review: false, checking: true }),
    );
    expect(failures).toEqual([]);
  });

  it("the method's own `not_certified` on every row: the whole page waits for the review", () => {
    expect(body('metrics.insight_answer')).toContain("else 'not_certified'");
    const rows = ITEMS.map((it) => ({ ...rowFor(it), state: 'unknown', hidden_reason: 'not_certified', figures: null }));
    expect(run(rows)).toMatchObject({ notCertified: true, watch: [], good: [] });
  });
});

// ---------------------------------------------------------------- AC-7: no promise in the copy

/** Every string in a copy block, and the source of every function (their template words). */
function leaves(v: unknown): string[] {
  if (typeof v === 'string') return [v];
  if (typeof v === 'function') return [v.toString()];
  if (v && typeof v === 'object') return Object.values(v).flatMap(leaves);
  return [];
}

describe('AC-7: no insight text promises a gain', () => {
  const insights = (copy as unknown as Record<string, unknown>).insights;

  it('copy.insights exists and holds the settled lines', () => {
    expect(insights).toBeDefined();
    const all = leaves(insights).join('\n');
    for (const s of [
      'All insights', 'On your list', 'Watch', 'Good news', "Rules awaiting an accountant's review",
      'Insights appear once an accountant has reviewed the rules.', 'Some insights appear once an accountant has reviewed the rules.',
      'Some figures are being checked, so this list may be incomplete.', 'Nothing to watch from the figures we could check.',
      'No good news to report from the figures we could check.', 'the same time last year', 'your average over the last 3 months',
    ]) {
      expect([s, all.includes(s)]).toEqual([s, true]);
    }
  });

  it('no gain, save, free or worth wording, and no rupee amount written into the copy', () => {
    const found = leaves(insights).filter((s) => /\b(gain(s|ed)?|sav(e|es|ed|ing|ings)|free(s|d)?|worth)\b/i.test(s));
    expect(found).toEqual([]);
    expect(leaves(insights).filter((s) => /₹\s?\d/.test(s))).toEqual([]);
  });

  it('every sentence the app can write is free of that wording too', () => {
    const texts = ITEMS.map((item) => {
      const i = run([rowFor(item)]);
      return insightText([...(i?.watch ?? []), ...(i?.good ?? [])][0]);
    });
    expect(texts.filter((t) => /\b(gain(s|ed)?|sav(e|es|ed|ing|ings)|free(s|d)?|worth)\b/i.test(t))).toEqual([]);
  });
});
