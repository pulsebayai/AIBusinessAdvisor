/**
 * 05b review (tester, 2026-12-25) — drift guard: the rating method's numbers that the app's texts rely on are the ones
 * in packages/metrics/r1-health.yaml, the file the accountant certifies and 05a's SQL is generated from.
 *
 * Contract (agreed after review): packages/shared/src/health.ts exports
 *   HEALTH_METHOD = { version: 1, points: { healthy: 25, watch: 15, act_now: 5 }, bands: { healthy: 75, fair: 50 },
 *                     marginWatchPoints: 0.5, debtorDaysWatchPct: 15, stockDaysWatchPct: 20 }
 * and toHealth uses it (steady margin, "faster" pace, points, held at Fair, the band rule). The version must be the one
 * published in packages/metrics/health.lock.json. The copy's points rule and the cash "1.5 times" sentence
 * (apps/mobile/src/copy.ts) must say the yaml's numbers.
 * HEALTH_METHOD is read through a namespace import, so before it exists the tests fail on the assertion, not on a
 * compile error.
 */
import { readFileSync } from 'node:fs';
import path from 'node:path';

import YAML from 'yaml';

import { copy } from '../../apps/mobile/src/copy';
import * as health from '../../packages/shared/src/health';

const root = path.resolve(__dirname, '../..');
type Method = {
  version: number;
  points: { healthy: number; watch: number; act_now: number };
  bands: { healthy: number; fair: number };
  limits: Record<string, number>;
};
const method = (YAML.parse(readFileSync(path.join(root, 'packages/metrics/r1-health.yaml'), 'utf8')) as { method: Method })
  .method;
const lock = JSON.parse(readFileSync(path.join(root, 'packages/metrics/health.lock.json'), 'utf8')) as Record<string, string>;

type HealthMethod = {
  version: number;
  points: { healthy: number; watch: number; act_now: number };
  bands: { healthy: number; fair: number };
  marginWatchPoints: number;
  debtorDaysWatchPct: number;
  stockDaysWatchPct: number;
};
const exported = () => (health as unknown as { HEALTH_METHOD?: HealthMethod }).HEALTH_METHOD;

describe('HEALTH_METHOD equals r1-health.yaml', () => {
  it('is exported from packages/shared/src/health.ts', () => {
    expect(exported()).toEqual(expect.objectContaining({ version: expect.any(Number) }));
  });

  it('has the version of the yaml, which is the latest published version in health.lock.json', () => {
    const published = Math.max(...Object.keys(lock).map(Number));
    expect(method.version).toBe(published);
    expect(exported()?.version).toBe(method.version);
  });

  it('has the points and bands of the yaml', () => {
    expect(exported()?.points).toEqual(method.points);
    expect(exported()?.bands).toEqual(method.bands);
  });

  it('has the Watch limits that decide "steady" and "faster"', () => {
    const m = exported();
    expect(m?.marginWatchPoints).toBe(method.limits.margin_watch_points);
    expect(m?.debtorDaysWatchPct).toBe(method.limits.debtor_days_watch_pct);
    expect(m?.stockDaysWatchPct).toBe(method.limits.stock_days_watch_pct);
  });

  it('is exactly the agreed shape (no other keys)', () => {
    expect(Object.keys(exported() ?? {}).sort()).toEqual(
      ['bands', 'debtorDaysWatchPct', 'marginWatchPoints', 'points', 'stockDaysWatchPct', 'version'].sort(),
    );
  });
});

describe('the copy says the yaml numbers', () => {
  it('the points rule gives the yaml points for Healthy, Watch and Act now', () => {
    const rule = copy.health.rule;
    const m = /(\d+) points when Healthy, (\d+) at Watch and (\d+) at Act now/.exec(rule);
    expect(m).not.toBeNull();
    expect({ healthy: Number(m![1]), watch: Number(m![2]), act_now: Number(m![3]) }).toEqual(method.points);
  });

  it('the cash Watch sentence says the yaml ratio ("1.5 times")', () => {
    const sentence = copy.health.why.closeToBills('₹X');
    const m = /Less than ([\d.]+) times/.exec(sentence);
    expect(m).not.toBeNull();
    expect(Number(m![1])).toBe(method.limits.cash_watch_ratio);
  });
});
