/**
 * 05a plan step 6: the judging logic of `tests/hosted/health.hosted.ts` on synthetic reports: each check passes on a
 * healthy report and fails, naming the fault, on each planted one; skip reasons fire exactly when they should.
 */
import {
  HEALTH_CRON_JOB,
  LIMITS,
  SETTLE_S,
  type HealthReport,
  cronFindings,
  lagFindings,
  lagSkipReason,
  liveSkipReason,
  methodFindings,
  parseHealthReport,
  recordFindings,
  recordSkipReason,
  rerateFindings,
  rerateSkipReason,
} from './health-report';

function healthy(): HealthReport {
  return {
    live_links: 1,
    is_sample: true,
    method: { current: 1, version: 1 },
    current: { has_run: true, is_current: true, run_s_ago: 600, recorded: ['cash', 'margin', 'collections', 'stock'] },
    rerate: { checked: 12, mismatches: 0, first: [] },
    lag: { samples: 2, p95_s: 87.5, max_s: 90 },
    cron: [{ ...HEALTH_CRON_JOB, present: true, active: true }],
  };
}
const line = (r: unknown) => `HEALTH_JSON ${JSON.stringify(r)}\n`;

test('parse: reads the line as psql prints it; a missing line, bad JSON, a gap or an id-shaped value fails without echoing it', () => {
  expect(parseHealthReport(`SET\n${line(healthy())}`)).toEqual(healthy());
  // The scratch-database output (spaced JSON from json_build_object) parses too.
  const printed =
    'HEALTH_JSON {"live_links" : 0, "is_sample" : null, "method" : {"current" : 1, "version" : 1}, "current" : {"has_run" : false, ' +
    '"is_current" : null, "run_s_ago" : null, "recorded" : []}, "rerate" : {"checked" : 0, "mismatches" : 0, "first" : []}, ' +
    '"lag" : {"samples" : 0, "p95_s" : null, "max_s" : null}, "cron" : [{"job" : "aiba-health-record", "present" : true, ' +
    '"active" : true, "schedule" : "* * * * *", "command" : "select metrics.record_health()"}]}';
  const empty = parseHealthReport(printed);
  expect(cronFindings(empty)).toEqual([]);
  expect(liveSkipReason(empty)).toContain('no active Tally link');
  expect(() => parseHealthReport('')).toThrow('no HEALTH_JSON line');
  expect(() => parseHealthReport('METRICS_JSON {}')).toThrow('no HEALTH_JSON line');
  expect(() => parseHealthReport('HEALTH_JSON {nope')).toThrow('not valid JSON');
  for (const k of ['live_links', 'method', 'current', 'rerate', 'lag', 'cron'] as const) {
    const gap: Partial<HealthReport> = healthy();
    delete gap[k];
    expect(() => parseHealthReport(line(gap))).toThrow(`lacks "${k}"`);
  }
  const id = ['5c000000', '0000', '4000', '8000', '000000000001'].join('-');
  expect(() => parseHealthReport(line({ ...healthy(), current: { ...healthy().current, recorded: [id] } }))).toThrow(/^(?!.*5c000000).*id-shaped/);
});

test('skips: no live link skips every live check; two links fail closed', () => {
  expect(liveSkipReason(healthy())).toBeNull();
  expect(recordSkipReason(healthy())).toBeNull();
  expect(rerateSkipReason(healthy())).toBeNull();
  expect(lagSkipReason(healthy())).toBeNull();
  const none = { ...healthy(), live_links: 0 };
  for (const f of [liveSkipReason, recordSkipReason, rerateSkipReason, lagSkipReason]) expect(f(none)).toContain('no active Tally link');
  for (const f of [liveSkipReason, recordSkipReason, rerateSkipReason, lagSkipReason]) {
    expect(() => f({ ...healthy(), live_links: 2 })).toThrow('found 2');
  }
});

test('record skips: no calculation, one that is not current, one under 2 minutes old; an unknown age fails closed', () => {
  const cur = healthy().current;
  expect(recordSkipReason({ ...healthy(), current: { ...cur, has_run: false, is_current: null, run_s_ago: null } })).toContain('no metrics calculation');
  expect(recordSkipReason({ ...healthy(), current: { ...cur, is_current: false } })).toContain('not for the latest mapping');
  expect(recordSkipReason({ ...healthy(), current: { ...cur, is_current: null } })).toContain('not for the latest mapping');
  expect(recordSkipReason({ ...healthy(), current: { ...cur, run_s_ago: SETTLE_S - 1 } })).toContain('finished 119 s ago');
  expect(recordSkipReason({ ...healthy(), current: { ...cur, run_s_ago: SETTLE_S } })).toBeNull();
  expect(() => recordSkipReason({ ...healthy(), current: { ...cur, run_s_ago: null } })).toThrow('age of the current metrics calculation is unknown');
});

test('re-rate and lag skips: nothing rated yet (naming a non-sample business), no judged run', () => {
  const none = { ...healthy(), rerate: { checked: 0, mismatches: 0, first: [] } };
  expect(rerateSkipReason(none)).toBe('no rated vital recorded for the sample company yet');
  expect(rerateSkipReason({ ...none, is_sample: false })).toContain('not marked as a sample');
  expect(lagSkipReason({ ...healthy(), lag: { samples: 0, p95_s: null, max_s: null } })).toContain('after the first health recording');
});

test('method: exactly one current method', () => {
  expect(methodFindings(healthy())).toEqual([]);
  expect(methodFindings({ ...healthy(), method: { current: 0, version: null } })).toEqual(['0 current health methods, expected 1']);
  expect(methodFindings({ ...healthy(), method: { current: 2, version: 2 } })).toEqual(['2 current health methods, expected 1']);
});

test('record: all 4 vitals in any order pass; a missing, an extra or a duplicated vital is named', () => {
  const cur = healthy().current;
  expect(recordFindings(healthy())).toEqual([]);
  expect(recordFindings({ ...healthy(), current: { ...cur, recorded: ['stock', 'margin', 'collections', 'cash'] } })).toEqual([]);
  expect(recordFindings({ ...healthy(), current: { ...cur, recorded: ['cash', 'margin', 'collections'] } })).toEqual([
    'the current metrics calculation is recorded for [cash, collections, margin] under method 1, expected [cash, collections, margin, stock]',
  ]);
  expect(recordFindings({ ...healthy(), current: { ...cur, recorded: [] } })).toHaveLength(1);
  expect(recordFindings({ ...healthy(), current: { ...cur, recorded: [...cur.recorded, 'cash'] } })).toHaveLength(1);
  expect(recordFindings({ ...healthy(), current: { ...cur, recorded: ['cash', 'margin', 'collections', 'profit'] } })).toHaveLength(1);
});

test('re-rate: each differing rating, test or points is named with date and vital', () => {
  expect(rerateFindings(healthy())).toEqual([]);
  const bad: HealthReport = {
    ...healthy(),
    rerate: {
      checked: 11,
      mismatches: 3,
      first: [
        { as_of_date: '2026-12-24', vital: 'collections', rating: 'watch', test: 'debtor_days_up', points: 15, re_rating: 'watch', re_test: 'overdue_share', re_points: 15 },
        { as_of_date: '2026-12-22', vital: 'cash', rating: 'healthy', test: 'none', points: 25, re_rating: 'watch', re_test: 'close_to_bills', re_points: 15 },
        { as_of_date: '2026-12-21', vital: 'margin', rating: 'healthy', test: 'none', points: 20, re_rating: null, re_test: null, re_points: null },
      ],
    },
  };
  expect(rerateFindings(bad)).toEqual([
    '3 of 11 recorded ratings differ when re-rated',
    '2026-12-24 collections: stored watch/debtor_days_up/15, re-rated watch/overdue_share/15',
    '2026-12-22 cash: stored healthy/none/25, re-rated watch/close_to_bills/15',
    '2026-12-21 margin: stored healthy/none/20, re-rated null/null/null',
  ]);
  // A count without details (more than the 10 listed) still fails.
  expect(rerateFindings({ ...healthy(), rerate: { checked: 40, mismatches: 12, first: [] } })).toEqual(['12 of 40 recorded ratings differ when re-rated']);
});

test('lag: on the limit passes, just past it or null fails', () => {
  expect(lagFindings(healthy())).toEqual([]);
  expect(lagFindings({ ...healthy(), lag: { samples: 3, p95_s: LIMITS.recordLagP95S, max_s: 130 } })).toEqual([]);
  expect(lagFindings({ ...healthy(), lag: { samples: 2, p95_s: 372.5, max_s: 390 } })).toEqual([
    'health record lag p95 372.5 s (max 390 s) over 2 runs in 7 days (limit 120)',
  ]);
  expect(lagFindings({ ...healthy(), lag: { samples: 2, p95_s: LIMITS.recordLagP95S + 0.1, max_s: 121 } })).toHaveLength(1);
  expect(lagFindings({ ...healthy(), lag: { samples: 1, p95_s: null, max_s: null } })).toHaveLength(1);
});

test('cron: a missing, an inactive, a rescheduled and a changed-command job', () => {
  const [j] = healthy().cron;
  expect(cronFindings(healthy())).toEqual([]);
  expect(cronFindings({ ...healthy(), cron: [] })).toEqual(['cron job aiba-health-record missing']);
  expect(cronFindings({ ...healthy(), cron: [{ ...j, present: false, active: false, schedule: null, command: null }] })).toEqual([
    'cron job aiba-health-record missing',
  ]);
  expect(cronFindings({ ...healthy(), cron: [{ ...j, active: false, schedule: '*/5 * * * *', command: 'select metrics.record_health(); select 1' }] })).toEqual([
    'cron job aiba-health-record inactive',
    'cron job aiba-health-record schedule */5 * * * *, expected * * * * *',
    'cron job aiba-health-record command differs, expected select metrics.record_health()',
  ]);
  expect(cronFindings({ ...healthy(), cron: [{ ...j, command: 'select metrics.record_health() ' }] })).toHaveLength(1);
});
