/**
 * 05b AC-7 — every test name, vital status and reason that 05a's `metrics.health_vitals` can return has its own
 * meaning in `toHealth` (packages/shared/src/health.ts). The codes are read from the merged migrations, so a new code
 * in SQL without a mapping here fails, and the failure names it. The texts for each `why` code are tested beside the
 * section (apps/mobile/src/features/health/HealthSection.test.tsx).
 *
 * Where the codes come from:
 * - statuses: the `health_snapshot.status` check (the record keeps exactly what `vital_answer` returns);
 * - reasons: `app.area_status` (with the rank → status rule), `metric_answer`'s `unknown_area` and `not_checked`,
 *   `calc_gates` for the gates the needed metrics use (packages/metrics/r1-metrics.yaml), and `vital_answer`'s own;
 * - tests: `rate_vitals`, per vital, plus `none`.
 * Choices (tester, 2026-12-25): area reasons under status `no_data` read `not_enough` (only `being_checked` reads
 * "being checked"), `too_old` reads `waiting_for_tally` under any status, `supplier_bills_unknown` reads `not_enough`.
 */
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';

import { VITALS, toHealth } from '../../packages/shared/src/health';

const root = path.resolve(__dirname, '../..');
const dir = path.join(root, 'supabase/migrations');
const sql = readdirSync(dir)
  .filter((f) => f.endsWith('.sql'))
  .sort()
  .map((f) => readFileSync(path.join(dir, f), 'utf8'))
  .join('\n');

/** Body of the last definition of a function. */
function body(source: string, name: string): string {
  const at = Math.max(source.lastIndexOf(`create function ${name}(`), source.lastIndexOf(`create or replace function ${name}(`));
  if (at < 0) throw new Error(`${name} not found`);
  const rest = source.slice(at);
  const tag = /\$\w*\$/.exec(rest)![0];
  const from = rest.indexOf(tag) + tag.length;
  return rest.slice(from, rest.indexOf(tag, from));
}
const matches = (text: string, re: RegExp) => [...new Set([...text.matchAll(re)].map((m) => m[1]))];
const unmapped = (codes: string[], known: Record<string, unknown>) => codes.filter((c) => !Object.hasOwn(known, c));

// ---------------------------------------------------------------- what each code must read as

/** Statuses whose meaning does not depend on the reason. */
const STATUS_WHY: Record<string, string | null> = {
  rated: null,
  pending: 'updating',
  not_certified: 'not_enough',
  being_checked: 'being_checked',
  no_data: 'not_enough',
  not_applicable: 'cash_only',
  not_enough_data: null, // decided by the reason
};
/** Reasons, for a vital that is not rated under status `not_enough_data` / `not_applicable`. */
const REASON_WHY: Record<string, string> = {
  no_comparison: 'no_comparison',
  no_value: 'not_enough',
  supplier_due_dates: 'supplier_due_dates',
  untracked_suppliers: 'untracked_suppliers',
  supplier_bills_unknown: 'not_enough',
};
const GATE_WHY: Record<string, string> = { G1: 'customer_bills', G3: 'item_costs', G4: 'item_costs' };
/** Area reasons read as their status, except too_old. */
const AREA_SPECIAL: Record<string, string> = { too_old: 'waiting_for_tally' };
const TEST_WHY: Record<string, Record<string, string>> = {
  cash: { no_cash: 'no_cash', short_of_bills: 'short_of_bills', close_to_bills: 'close_to_bills', none: 'cash_ok' },
  margin: { no_margin: 'no_margin', margin_down: 'margin_down', none: 'margin_steady' },
  collections: { overdue_share: 'overdue_share', debtor_days_up: 'debtor_days_up', none: 'collections_ok' },
  stock: { unsold_share: 'unsold_share', stock_days_up: 'stock_days_up', none: 'stock_ok' },
};

// ---------------------------------------------------------------- rows

const D = '2026-12-24';
const f = (value: number, cmp: number | null = null, basis = 'none') => ({ value, cmp, basis, version: 1 });
const PTS: Record<string, number> = { healthy: 25, watch: 15, act_now: 5 };
/** Figures per vital and test, each consistent with the rule that fires (limits of method version 1). */
const FIGURES: Record<string, Record<string, Record<string, unknown>>> = {
  cash: {
    // cash, overdue, due in 7 days, unmatched
    no_cash: { cash_bank_balance: f(0), payables_overdue: f(100), payables_due_7d: f(0), payables_unmatched: f(0) },
    short_of_bills: { cash_bank_balance: f(100), payables_overdue: f(150), payables_due_7d: f(50), payables_unmatched: f(20) },
    close_to_bills: { cash_bank_balance: f(200), payables_overdue: f(150), payables_due_7d: f(50), payables_unmatched: f(20) },
    none: { cash_bank_balance: f(400), payables_overdue: f(150), payables_due_7d: f(50), payables_unmatched: f(0) },
  },
  margin: {
    no_margin: { gross_margin_pct_90d: f(-1, null, 'none') },
    margin_down: { gross_margin_pct_90d: f(8, 10, 'last_year') },
    none: { gross_margin_pct_90d: f(10, 10, 'last_year') },
  },
  collections: {
    overdue_share: { debtor_days: f(60, 60, 'prev_3m'), overdue_receivables: f(60), receivables_ageing: f(100) },
    debtor_days_up: { debtor_days: f(80, 60, 'prev_3m'), overdue_receivables: f(10), receivables_ageing: f(100) },
    none: { debtor_days: f(60, 60, 'prev_3m'), overdue_receivables: f(10), receivables_ageing: f(100) },
  },
  stock: {
    unsold_share: { stock_days: f(70, 70, 'prev_3m'), stock_unsold_90d: f(30), stock_value: f(100) },
    stock_days_up: { stock_days: f(100, 70, 'prev_3m'), stock_unsold_90d: f(5), stock_value: f(100) },
    none: { stock_days: f(70, 70, 'prev_3m'), stock_unsold_90d: f(5), stock_value: f(100) },
  },
};
const RATING: Record<string, string> = {
  no_cash: 'act_now', short_of_bills: 'act_now', close_to_bills: 'watch', no_margin: 'act_now', margin_down: 'act_now',
  overdue_share: 'act_now', debtor_days_up: 'act_now', unsold_share: 'act_now', stock_days_up: 'act_now', none: 'healthy',
};

const base = { method_version: 1, certification: 'provisional', source_as_of: '2026-12-24T12:00:00+00:00' };
const rated = (vital: string, test: string) => {
  const figures = FIGURES[vital][test];
  const main = Object.values(figures)[0] as { basis: string };
  const rating = RATING[test] ?? 'watch';
  return { ...base, vital, status: 'rated', reason: null, rating, points: PTS[rating], test, comparison_basis: vital === 'cash' ? 'none' : main.basis, figures, as_of_date: D };
};
const hidden = (vital: string, status: string, reason: string | null) => ({
  ...base, vital, status, reason, rating: null, points: null, test: null, comparison_basis: null, figures: {}, as_of_date: null, source_as_of: null,
});

/** `why.code` of `vital` when it has `row` and the other three are Healthy (score row consistent by hand). */
function whyCode(vital: string, row: Record<string, unknown>): string | undefined {
  const rows = VITALS.map((v) => (v === vital ? row : rated(v, 'none')));
  const ratedRows = rows.filter((r) => r.status === 'rated');
  const sum = ratedRows.reduce((s, r) => s + (r.points as number), 0);
  const score = Math.round((sum * 100) / (ratedRows.length * 25));
  const h = toHealth(
    rows as unknown as Parameters<typeof toHealth>[0],
    [{ score, band: 'fair', rated: ratedRows.length, needed: 3, method_version: 1, previous_score: null, previous_date: null }] as unknown as Parameters<typeof toHealth>[1],
  );
  return h?.vitals.find((v) => v.key === vital)?.why.code;
}

// ---------------------------------------------------------------- the codes in SQL

const vitalAnswer = body(sql, 'metrics.vital_answer');
const STATUSES = (() => {
  const check = /create table metrics\.health_snapshot[\s\S]*?status text not null check \(status in \(([^)]*)\)\)/.exec(sql);
  if (!check) throw new Error('health_snapshot status check not found');
  return matches(check[1], /'([a-z_]+)'/g);
})();
const NEED = (() => {
  const m = /need\(vital, code, is_main\) as \(values([\s\S]*?)\)\),\n/.exec(vitalAnswer);
  if (!m) throw new Error('vital_answer need list not found');
  const out: Record<string, string[]> = {};
  for (const [, vital, code] of m[1].matchAll(/\('([a-z]+)'(?:::metrics\.health_vital)?, '([a-z0-9_]+)'/g)) (out[vital] ??= []).push(code);
  return out;
})();
const AREA = (() => {
  const area = body(sql, 'app.area_status');
  const noData = /when r\.rank in \(([\d, ]+)\) then 'no_data'/.exec(area);
  if (!noData) throw new Error('area_status rank rule not found');
  const ranks = noData[1].split(',').map((n) => Number(n.trim()));
  const reasons = [...area.matchAll(/\(\s*(\d+), '([a-z_]+)',/g)]
    .filter((m) => m[2] !== 'ok')
    .map((m) => ({ reason: m[2], status: ranks.includes(Number(m[1])) ? 'no_data' : 'being_checked' }));
  const unknown = matches(body(sql, 'metrics.metric_answer'), /coalesce\(x\.reason, '([a-z_]+)'\)/g);
  return [...reasons, ...unknown.map((reason) => ({ reason, status: 'being_checked' }))];
})();
/** Gate reasons, `G<n>_<reason>`, with the vitals whose metrics use that gate. */
const GATES = (() => {
  const yaml = readFileSync(path.join(root, 'packages/metrics/r1-metrics.yaml'), 'utf8');
  const gatesOf = (code: string) => {
    const m = new RegExp(`- name: ${code}\\n[\\s\\S]*?"gates": \\[(.*?)\\]`).exec(yaml);
    if (!m) throw new Error(`no gates for ${code}`);
    return matches(m[1], /"(G\d)"/g);
  };
  const gates = body(sql, 'metrics.calc_gates');
  const notChecked = matches(body(sql, 'metrics.metric_answer'), /coalesce\(q\.reason, '([a-z_]+)'\)/g);
  const out: { reason: string; vital: string }[] = [];
  for (const [vital, codes] of Object.entries(NEED)) {
    for (const g of [...new Set(codes.flatMap(gatesOf))]) {
      const n = g.slice(1);
      for (const m of gates.matchAll(new RegExp(`s${n} := '(\\w+)'; r${n} := '(\\w+)'`, 'g'))) {
        if (!['pass', 'partial'].includes(m[1])) out.push({ reason: `${g}_${m[2]}`, vital });
      }
      for (const r of notChecked) out.push({ reason: `${g}_${r}`, vital });
    }
  }
  return out;
})();
const OWN_REASONS = [
  ...matches(vitalAnswer, /when o\.bad_st = 'no_value' then '([a-z_]+)'/g),
  ...matches(vitalAnswer, /, '([a-z_]+)'\) end,\n/g),
  ...matches(/sup as \(([\s\S]*?)\n  r as/.exec(vitalAnswer)?.[1] ?? '', /then '([a-z_]+)'/g),
];
const TESTS = (() => {
  const rules = body(sql, 'metrics.rate_vitals');
  const t = /\n  t as \(([\s\S]*?)\)\n  select/.exec(rules);
  if (!t) throw new Error('rate_vitals rules not found');
  const out: Record<string, string[]> = {};
  for (const part of t[1].split('union all')) {
    const vital = /select '([a-z]+)'/.exec(part)![1];
    out[vital] = [...matches(part, /then '([a-z_]+)'/g), ...matches(rules, /coalesce\(t\.act, t\.watch, '([a-z_]+)'\)/g)];
  }
  return out;
})();

// ---------------------------------------------------------------- tests

describe('05b health codes from the merged migrations', () => {
  it('the vitals are the enum, in its order', () => {
    const e = /create type metrics\.health_vital as enum \(([^)]*)\)/.exec(sql)!;
    expect([...VITALS]).toEqual(matches(e[1], /'([a-z]+)'/g));
    expect(Object.keys(NEED).sort()).toEqual([...VITALS].sort());
  });

  it('every status has a meaning (unknown ones named)', () => {
    expect(STATUSES).toEqual(expect.arrayContaining(['rated', 'pending', 'not_certified', 'not_enough_data', 'not_applicable']));
    expect(unmapped(STATUSES, STATUS_WHY)).toEqual([]);
    // The literal statuses vital_answer writes are among them.
    const literal = matches(vitalAnswer, /then '((?:not|rated)[a-z_]*)'/g);
    expect(literal.filter((s) => !STATUSES.includes(s))).toEqual([]);
  });

  it('every status that reads the same whatever the reason gives its why', () => {
    const failures: string[] = [];
    for (const status of ['pending', 'not_certified']) {
      for (const vital of VITALS) {
        const got = whyCode(vital, hidden(vital, status, null));
        if (got !== STATUS_WHY[status]) failures.push(`${vital} ${status}: ${got}`);
      }
    }
    expect(failures).toEqual([]);
  });

  it('every area reason has a meaning under the status the area gives it', () => {
    expect(AREA.length).toBeGreaterThanOrEqual(11);
    const failures: string[] = [];
    for (const { reason, status } of AREA) {
      const want = AREA_SPECIAL[reason] ?? STATUS_WHY[status];
      for (const vital of VITALS) {
        const got = whyCode(vital, hidden(vital, status, reason));
        if (got !== want) failures.push(`${vital} ${status} ${reason}: ${got} (want ${want})`);
      }
    }
    expect(failures).toEqual([]);
  });

  it('every gate reason of the metrics a vital needs has a meaning (unknown gates named)', () => {
    expect(GATES.length).toBeGreaterThanOrEqual(12);
    const gates = [...new Set(GATES.map((g) => g.reason.slice(0, 2)))];
    expect(unmapped(gates, GATE_WHY)).toEqual([]);
    const failures: string[] = [];
    for (const { reason, vital } of GATES) {
      const [status, want] = reason === 'G1_no_credit_sales' ? ['not_applicable', 'cash_only'] : ['not_enough_data', GATE_WHY[reason.slice(0, 2)]];
      const got = whyCode(vital, hidden(vital, status, reason));
      if (got !== want) failures.push(`${vital} ${status} ${reason}: ${got} (want ${want})`);
    }
    expect(failures).toEqual([]);
  });

  it("every reason vital_answer gives itself has a meaning (unknown ones named)", () => {
    expect(OWN_REASONS.sort()).toEqual(['no_comparison', 'no_value', 'supplier_bills_unknown', 'supplier_due_dates', 'untracked_suppliers']);
    expect(unmapped(OWN_REASONS, REASON_WHY)).toEqual([]);
    const failures: string[] = [];
    for (const reason of OWN_REASONS) {
      const vital = reason.includes('supplier') ? 'cash' : 'margin';
      const got = whyCode(vital, hidden(vital, 'not_enough_data', reason));
      if (got !== REASON_WHY[reason]) failures.push(`${vital} ${reason}: ${got}`);
    }
    expect(failures).toEqual([]);
  });

  it('every test of every vital has a meaning (unknown ones named)', () => {
    expect(Object.keys(TESTS).sort()).toEqual([...VITALS].sort());
    const failures: string[] = [];
    for (const vital of VITALS) {
      expect(TESTS[vital]).toContain('none');
      for (const test of unmapped(TESTS[vital], TEST_WHY[vital])) failures.push(`${vital}: no mapping for test ${test}`);
      for (const test of TESTS[vital].filter((x) => Object.hasOwn(TEST_WHY[vital], x))) {
        if (!FIGURES[vital][test]) {
          failures.push(`${vital}: no figures for test ${test}`);
          continue;
        }
        const got = whyCode(vital, rated(vital, test));
        if (got !== TEST_WHY[vital][test]) failures.push(`${vital} ${test}: ${got}`);
      }
    }
    expect(failures).toEqual([]);
  });

  it('the figures here are the ones vital_answer gives each vital', () => {
    for (const vital of VITALS) {
      for (const figures of Object.values(FIGURES[vital])) expect(Object.keys(figures).sort()).toEqual([...NEED[vital]].sort());
    }
  });
});
