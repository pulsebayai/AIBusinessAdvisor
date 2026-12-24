/**
 * 02 plan step 10: the judging logic of `tests/hosted/replica.hosted.ts` (lib/replica-report.ts) on synthetic
 * reports. Runs in `npm run test` (tests/hosted/lib is not excluded), so the hosted checks have a local proof:
 * each check passes on a healthy report and fails (with a finding naming the number) on each planted fault;
 * skip reasons fire exactly when the spec says (no live link; no lag sample, M-6; young link for AC-6).
 * No real ids: the UUID-refusal case builds its id at run time.
 */
import {
  LIMITS,
  REPLICA_CRON_JOBS,
  type ReplicaReport,
  cronFindings,
  lagFindings,
  lagSkipReason,
  leakFindings,
  liveSkipReason,
  parseReplicaReport,
  runRatioFindings,
  runRatioSkipReason,
  sourceMsFindings,
  sourceMsSkipReason,
  trustedFindings,
} from './replica-report';

function healthy(): ReplicaReport {
  return {
    cron: REPLICA_CRON_JOBS.map((job) => ({ job, present: true, active: true })),
    live_links: 1,
    state: { status: 'trusted', trusted_age_s: 240 },
    runs: { window_min: 1440, scheduled: 288, ok_runs: 286 },
    lag: { samples: 1, p95_s: 212 },
    source_ms: { samples: 280, p95_ms: 140 },
    cron_details: { rows: 600, leaks: 0 },
  };
}

const line = (r: unknown) => `REPLICA_JSON ${JSON.stringify(r)}\n`;

describe('parseReplicaReport', () => {
  test('reads the REPLICA_JSON line (other psql output around it is ignored)', () => {
    expect(parseReplicaReport(`SET\n${line(healthy())}`)).toEqual(healthy());
  });

  test('no line, bad JSON or a missing section fail', () => {
    expect(() => parseReplicaReport('')).toThrow('no REPLICA_JSON line');
    expect(() => parseReplicaReport('REPLICA_JSON {nope')).toThrow('not valid JSON');
    const { lag: _lag, ...rest } = healthy();
    expect(() => parseReplicaReport(line(rest))).toThrow('lacks "lag"');
  });

  test('an id-shaped value is refused and never echoed', () => {
    const id = ['5c000000', '0000', '4000', '8000', '000000000001'].join('-');
    const bad = { ...healthy(), extra: id };
    let message = '';
    try {
      parseReplicaReport(line(bad));
    } catch (e) {
      message = (e as Error).message;
    }
    expect(message).toMatch(/id-shaped/);
    expect(message).not.toContain(id);
  });
});

describe('skip reasons', () => {
  test('no live link: skip with the reason; exactly one: run; more than one: fail closed', () => {
    expect(liveSkipReason({ ...healthy(), live_links: 0 })).toMatch(/no active Tally link for "Nexa live sample"/);
    expect(liveSkipReason(healthy())).toBeNull();
    expect(() => liveSkipReason({ ...healthy(), live_links: 2 })).toThrow('at most 1');
  });

  test('run ratio skips only before the first full 5-min slot', () => {
    expect(runRatioSkipReason({ ...healthy(), runs: { window_min: 4, scheduled: 0, ok_runs: 1 } })).toMatch(/less than one/);
    expect(runRatioSkipReason({ ...healthy(), runs: { window_min: 5, scheduled: 1, ok_runs: 1 } })).toBeNull();
  });

  test('AC-1 (M-6): lag skips with no sample in 7 days, runs with one', () => {
    expect(lagSkipReason({ ...healthy(), lag: { samples: 0, p95_s: null } })).toMatch(/no lag sample/);
    expect(lagSkipReason(healthy())).toBeNull();
  });

  test('AC-6: no unchanged run skips only while the link is younger than 60 min', () => {
    const none = { samples: 0, p95_ms: null };
    expect(sourceMsSkipReason({ ...healthy(), source_ms: none, runs: { window_min: 12, scheduled: 2, ok_runs: 2 } })).toMatch(/younger/);
    expect(sourceMsSkipReason({ ...healthy(), source_ms: none, runs: { window_min: 60, scheduled: 12, ok_runs: 12 } })).toBeNull();
    expect(sourceMsFindings({ ...healthy(), source_ms: none })).toEqual(['no unchanged run in the last 24 h']);
  });
});

describe('checks pass on a healthy report', () => {
  test.each([
    ['cron', cronFindings],
    ['trusted', trustedFindings],
    ['run ratio', runRatioFindings],
    ['lag', lagFindings],
    ['source_ms', sourceMsFindings],
    ['leaks', leakFindings],
  ])('%s', (_n, f) => {
    expect(f(healthy())).toEqual([]);
  });
});

describe('each planted fault is found', () => {
  test('cron job missing or inactive', () => {
    const r = healthy();
    r.cron = [{ job: REPLICA_CRON_JOBS[0], present: true, active: false }, { job: REPLICA_CRON_JOBS[1], present: true, active: true }];
    expect(cronFindings(r)).toEqual([`cron job ${REPLICA_CRON_JOBS[0]} inactive`, `cron job ${REPLICA_CRON_JOBS[2]} missing`]);
  });

  test('not trusted, never trusted, or trusted 20 min ago or more (edge exactly 20 min fails)', () => {
    expect(trustedFindings({ ...healthy(), state: { status: 'untrusted', trusted_age_s: 100 } })).toHaveLength(1);
    expect(trustedFindings({ ...healthy(), state: { status: 'trusted', trusted_age_s: null } })).toEqual(['live link was never trusted']);
    expect(trustedFindings({ ...healthy(), state: { status: 'trusted', trusted_age_s: LIMITS.trustedMaxAgeS } })).toHaveLength(1);
    expect(trustedFindings({ ...healthy(), state: { status: 'trusted', trusted_age_s: LIMITS.trustedMaxAgeS - 1 } })).toEqual([]);
    expect(trustedFindings({ ...healthy(), state: null })).toEqual(['live link has no replica_state row']);
  });

  test('run ratio below 90 % (edge 90 % passes)', () => {
    expect(runRatioFindings({ ...healthy(), runs: { window_min: 1440, scheduled: 288, ok_runs: 259 } })).toHaveLength(1);
    expect(runRatioFindings({ ...healthy(), runs: { window_min: 50, scheduled: 10, ok_runs: 9 } })).toEqual([]);
  });

  test('lag p95 above 600 s (edge 600 passes)', () => {
    expect(lagFindings({ ...healthy(), lag: { samples: 3, p95_s: 600.1 } })).toHaveLength(1);
    expect(lagFindings({ ...healthy(), lag: { samples: 3, p95_s: 600 } })).toEqual([]);
  });

  test('source_ms p95 above 2000 (edge 2000 passes; spec Amendment A5)', () => {
    expect(sourceMsFindings({ ...healthy(), source_ms: { samples: 20, p95_ms: 2001 } })).toHaveLength(1);
    expect(sourceMsFindings({ ...healthy(), source_ms: { samples: 20, p95_ms: 2000 } })).toEqual([]);
  });

  test('a leaking return message, or no cron history to scan', () => {
    expect(leakFindings({ ...healthy(), cron_details: { rows: 10, leaks: 1 } })).toHaveLength(1);
    expect(leakFindings({ ...healthy(), cron_details: { rows: 0, leaks: 0 } })).toHaveLength(1);
  });
});
