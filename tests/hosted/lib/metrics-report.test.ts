/**
 * 04a plan step 10: the judging logic of `tests/hosted/metrics.hosted.ts` on synthetic reports: each check passes on a
 * healthy report and fails, naming the fault, on each planted one; skip reasons fire exactly when they should.
 */
import {
  LIMITS,
  METRICS_CRON_JOBS,
  SETTLE_S,
  type MetricsReport,
  auditFindings,
  cronFindings,
  currentFindings,
  currentSkipReason,
  lagFindings,
  lagSkipReason,
  liveSkipReason,
  parseMetricsReport,
} from './metrics-report';

function healthy(): MetricsReport {
  return {
    live_links: 1,
    is_sample: true,
    too_old: false,
    published_s_ago: 900,
    is_current: true,
    definitions: 3,
    answers: { ok: ['receivables', 'payables'], no_value: ['stock_days'] },
    audit: { supplier_share_pct: 72.1, supplier_share_audit_pct: 72.4, duplicate_groups: 1, overdue_matched: 7 },
    lag: { samples: 4, p95_s: 61.2 },
    cron: METRICS_CRON_JOBS.map(({ job, schedule }) => ({ job, present: true, active: true, schedule })),
  };
}
const line = (r: unknown) => `METRICS_JSON ${JSON.stringify(r)}\n`;

test('parse: reads the line; a missing line, bad JSON, a gap or an id-shaped value fails without echoing it', () => {
  expect(parseMetricsReport(`SET\n${line(healthy())}`)).toEqual(healthy());
  expect(() => parseMetricsReport('')).toThrow('no METRICS_JSON line');
  expect(() => parseMetricsReport('METRICS_JSON {nope')).toThrow('not valid JSON');
  const gap: Partial<MetricsReport> = healthy();
  delete gap.audit;
  expect(() => parseMetricsReport(line(gap))).toThrow('lacks "audit"');
  const id = ['5c000000', '0000', '4000', '8000', '000000000001'].join('-');
  expect(() => parseMetricsReport(line({ ...healthy(), answers: { ok: [id] } }))).toThrow(/^(?!.*5c000000).*id-shaped/);
});

test('skips: no live link, a company hidden as a whole, no lag sample; two links fail closed', () => {
  expect(liveSkipReason(healthy())).toBeNull();
  expect(currentSkipReason(healthy())).toBeNull();
  expect(lagSkipReason(healthy())).toBeNull();
  expect(liveSkipReason({ ...healthy(), live_links: 0 })).toContain('no active Tally link');
  expect(() => liveSkipReason({ ...healthy(), live_links: 2 })).toThrow('found 2');
  expect(currentSkipReason({ ...healthy(), too_old: true })).toContain('hidden as a whole');
  expect(currentSkipReason({ ...healthy(), published_s_ago: SETTLE_S - 1 })).toContain('published 179 s ago');
  expect(currentSkipReason({ ...healthy(), published_s_ago: SETTLE_S })).toBeNull();
  expect(lagSkipReason({ ...healthy(), lag: { samples: 0, p95_s: null } })).toContain('no new mapping');
});

test('current: healthy passes; a stale run, a missing answer and a stuck status are each named', () => {
  expect(currentFindings(healthy())).toEqual([]);
  expect(currentFindings({ ...healthy(), is_current: null })[0]).toContain('not for the latest mapping');
  expect(currentFindings({ ...healthy(), definitions: 4 })).toEqual(['3 answers for 4 definitions']);
  expect(currentFindings({ ...healthy(), definitions: 1, answers: { pending: ['receivables'] } })).toEqual(['pending: receivables']);
});

test('current: not_certified is a finding only once the company is marked as sample', () => {
  const r = { ...healthy(), definitions: 1, answers: { not_certified: ['receivables'] } };
  expect(currentFindings(r)).toEqual(['not_certified: receivables']);
  expect(currentFindings({ ...r, is_sample: false })).toEqual([]);
});

test('audit: each of the four figures is compared', () => {
  expect(auditFindings(healthy())).toEqual([]);
  expect(auditFindings({ ...healthy(), audit: { supplier_share_pct: 72.4, supplier_share_audit_pct: 72.1, duplicate_groups: 2, overdue_matched: 6 } })).toHaveLength(4);
  expect(auditFindings({ ...healthy(), audit: { supplier_share_pct: null, supplier_share_audit_pct: 72.4, duplicate_groups: 1, overdue_matched: 7 } })).toEqual([
    'supplier_share_pct is null, expected 72.1',
  ]);
});

test('lag and cron: the limit, a missing, an inactive and a rescheduled job', () => {
  expect(lagFindings(healthy())).toEqual([]);
  expect(lagFindings({ ...healthy(), lag: { samples: 2, p95_s: LIMITS.lagP95S + 0.1 } })).toHaveLength(1);
  expect(cronFindings(healthy())).toEqual([]);
  expect(cronFindings({ ...healthy(), cron: [] })).toHaveLength(2);
  const [a, b] = healthy().cron;
  expect(cronFindings({ ...healthy(), cron: [{ ...a, active: false }, { ...b, schedule: '0 0 * * *' }] })).toEqual([
    'cron job aiba-metrics-refresh inactive',
    'cron job aiba-metrics-maintain schedule 0 0 * * *, expected 47 20 * * *',
  ]);
});
