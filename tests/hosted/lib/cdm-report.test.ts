/**
 * 03 plan step 12: the judging logic of `tests/hosted/cdm.hosted.ts` (lib/cdm-report.ts) on synthetic reports.
 * Runs in `npm run test` (tests/hosted/lib is not excluded), so the hosted checks have a local proof: each check
 * passes on a healthy report and fails (with a finding naming the area, job or number) on each planted fault;
 * skip reasons fire exactly when they should (local dry-run, no live link, 0 lag samples); the mapping version
 * selects the expected area answers (P10). No real ids: the UUID-refusal case builds its id at run time.
 */
import {
  AREAS,
  CDM_CRON_JOBS,
  type CdmReport,
  LIMITS,
  VERSION_RUN_GRACE_H,
  areaFindings,
  cronFindings,
  dryRunSkipReason,
  expectedAreas,
  exposureFindings,
  lagFindings,
  lagSkipReason,
  liveSkipReason,
  parseCdmReport,
  versionRunFindings,
  versionRunSkipReason,
} from './cdm-report';

function areas03a() {
  return AREAS.map((area) =>
    area === 'stock' ? { area, status: 'being_checked', reason: 'not_built' } : { area, status: 'usable', reason: 'ok' },
  );
}

function healthy(): CdmReport {
  return {
    mapping_version: '03a.1',
    live_links: 1,
    published: true,
    areas: areas03a(),
    lag: { samples: 3, p95_s: 74.5 },
    cron: CDM_CRON_JOBS.map(({ job, schedule }) => ({ job, present: true, active: true, schedule })),
    api_usage: { anon: false, authenticated: false },
  };
}

const line = (r: unknown) => `CDM_JSON ${JSON.stringify(r)}\n`;

describe('parseCdmReport', () => {
  test('reads the CDM_JSON line (other psql output around it is ignored)', () => {
    expect(parseCdmReport(`SET\n${line(healthy())}`)).toEqual(healthy());
  });

  test('no line, bad JSON or a missing section fail', () => {
    expect(() => parseCdmReport('')).toThrow('no CDM_JSON line');
    expect(() => parseCdmReport('CDM_JSON {nope')).toThrow('not valid JSON');
    for (const k of ['mapping_version', 'live_links', 'areas', 'lag', 'cron', 'api_usage'] as const) {
      const r: Record<string, unknown> = { ...healthy() };
      delete r[k];
      expect(() => parseCdmReport(line(r))).toThrow(`lacks "${k}"`);
    }
  });

  test('an id-shaped value is refused and never echoed', () => {
    const id = ['5c000000', '0000', '4000', '8000', '000000000001'].join('-');
    let message = '';
    try {
      parseCdmReport(line({ ...healthy(), extra: id }));
    } catch (e) {
      message = (e as Error).message;
    }
    expect(message).toMatch(/id-shaped/);
    expect(message).not.toContain(id);
  });
});

describe('dryRunSkipReason', () => {
  test('skips only with no dev database named and outside GitHub Actions', () => {
    expect(dryRunSkipReason({})).toMatch(/no dev database URL/);
    expect(dryRunSkipReason({ GITHUB_ACTIONS: 'false' })).toMatch(/local dry-run/);
  });

  test('never skips when any dev variable is set (hostedEnv then fails closed) or in GitHub Actions', () => {
    expect(dryRunSkipReason({ SUPABASE_DB_URL: 'x' })).toBeNull();
    expect(dryRunSkipReason({ SUPABASE_REF: 'aaaaaaaaaaaaaaaaaaaa' })).toBeNull();
    expect(dryRunSkipReason({ GITHUB_ACTIONS: 'true' })).toBeNull();
  });

  test('the reason names variables, never a value', () => {
    expect(dryRunSkipReason({})).not.toMatch(/postgres|supabase\.co/);
  });
});

describe('liveSkipReason and lagSkipReason', () => {
  test('0 live links skip with the reason; 1 runs; more than 1 fails closed', () => {
    expect(liveSkipReason({ ...healthy(), live_links: 0 })).toMatch(/no active Tally link/);
    expect(liveSkipReason(healthy())).toBeNull();
    expect(() => liveSkipReason({ ...healthy(), live_links: 2 })).toThrow('found 2');
  });

  test('0 lag samples skip with the reason; 1 or more run', () => {
    expect(lagSkipReason({ ...healthy(), lag: { samples: 0, p95_s: null } })).toMatch(/no mapping lag sample/);
    expect(lagSkipReason({ ...healthy(), lag: { samples: 1, p95_s: 30 } })).toBeNull();
  });
});

describe('expectedAreas (P10)', () => {
  test('03a.*: six ledger areas usable, stock being_checked/not_built', () => {
    const e = expectedAreas('03a.1');
    expect(e && Object.values(e)).toEqual(areas03a());
  });

  test('03b.*: all 7 usable', () => {
    const e = expectedAreas('03b.2');
    expect(e && Object.values(e).map((r) => `${r.area}:${r.status}/${r.reason}`)).toEqual(AREAS.map((a) => `${a}:usable/ok`));
  });

  test('03c.*: all 7 usable (03c AC-10)', () => {
    const e = expectedAreas('03c.1');
    expect(e && Object.values(e).map((r) => `${r.area}:${r.status}/${r.reason}`)).toEqual(AREAS.map((a) => `${a}:usable/ok`));
  });

  test('any other version is unknown', () => {
    expect(expectedAreas('04a.1')).toBeNull();
    expect(expectedAreas('03d.1')).toBeNull();
    expect(expectedAreas('')).toBeNull();
  });
});

describe('areaFindings (AC-8)', () => {
  test('a healthy 03a report passes, also with the rows in another order', () => {
    expect(areaFindings(healthy())).toEqual([]);
    expect(areaFindings({ ...healthy(), areas: [...areas03a()].reverse() })).toEqual([]);
  });

  test('03b: all 7 usable passes; stock still not_built fails', () => {
    const all = AREAS.map((area) => ({ area, status: 'usable', reason: 'ok' }));
    expect(areaFindings({ ...healthy(), mapping_version: '03b.1', areas: all })).toEqual([]);
    expect(areaFindings({ ...healthy(), mapping_version: '03b.1' })).toEqual([
      'area stock is being_checked/not_built, expected usable/ok',
    ]);
  });

  test('03c: all 7 usable passes; a hidden bills area fails', () => {
    const all = AREAS.map((area) => ({ area, status: 'usable', reason: 'ok' }));
    expect(areaFindings({ ...healthy(), mapping_version: '03c.1', areas: all })).toEqual([]);
    const rows = all.map((r) => (r.area === 'bills' ? { ...r, status: 'being_checked', reason: 'check_failed' } : r));
    expect(areaFindings({ ...healthy(), mapping_version: '03c.1', areas: rows })).toEqual([
      'area bills is being_checked/check_failed, expected usable/ok',
    ]);
  });

  test('03a: stock usable fails (it must not be built yet)', () => {
    const all = AREAS.map((area) => ({ area, status: 'usable', reason: 'ok' }));
    expect(areaFindings({ ...healthy(), areas: all })).toEqual(['area stock is usable/ok, expected being_checked/not_built']);
  });

  test('a failing ledger area is named with its status and reason', () => {
    const rows = areas03a().map((r) => (r.area === 'bills' ? { ...r, status: 'being_checked', reason: 'check_failed' } : r));
    expect(areaFindings({ ...healthy(), areas: rows })).toEqual(['area bills is being_checked/check_failed, expected usable/ok']);
  });

  test('missing, duplicated and unexpected areas fail', () => {
    const rows = areas03a().filter((r) => r.area !== 'other');
    expect(areaFindings({ ...healthy(), areas: rows })).toEqual(['area other missing']);
    expect(areaFindings({ ...healthy(), areas: [...areas03a(), { area: 'sales', status: 'usable', reason: 'ok' }] })).toEqual([
      'area sales reported twice',
    ]);
    expect(areaFindings({ ...healthy(), areas: [...areas03a(), { area: 'tax', status: 'usable', reason: 'ok' }] })).toEqual([
      'unexpected area tax',
    ]);
    expect(areaFindings({ ...healthy(), areas: [] })).toEqual(AREAS.map((a) => `area ${a} missing`));
  });

  test('not published fails (null or false)', () => {
    expect(areaFindings({ ...healthy(), published: false })).toEqual(['live link has no published mapping']);
    expect(areaFindings({ ...healthy(), published: null })).toEqual(['live link has no published mapping']);
  });

  test('an unknown mapping version fails with one finding', () => {
    expect(areaFindings({ ...healthy(), mapping_version: '9z.1' })).toEqual([
      'unknown mapping version 9z.1 (cdm-report.ts knows 03a.*, 03b.*, 03c.*)',
    ]);
  });
});

describe('lagFindings (AC-1 hosted)', () => {
  test('p95 at the limit passes; above it or null fails with the number', () => {
    expect(lagFindings({ ...healthy(), lag: { samples: 5, p95_s: LIMITS.lagP95S } })).toEqual([]);
    expect(lagFindings({ ...healthy(), lag: { samples: 5, p95_s: 120.1 } })).toEqual([
      'mapping lag p95 120.1 s over 5 samples in 7 days (limit 120)',
    ]);
    expect(lagFindings({ ...healthy(), lag: { samples: 0, p95_s: null } })).toEqual([
      'mapping lag p95 null s over 0 samples in 7 days (limit 120)',
    ]);
  });
});

describe('cronFindings (AC-18)', () => {
  test('healthy passes', () => {
    expect(cronFindings(healthy())).toEqual([]);
  });

  test('missing, inactive and wrong schedule are each named', () => {
    const r = healthy();
    r.cron = [
      { job: 'aiba-cdm-map', present: true, active: false, schedule: '*/5 * * * *' },
      { job: 'aiba-cdm-maintain', present: false, active: false, schedule: null },
    ];
    expect(cronFindings(r)).toEqual([
      'cron job aiba-cdm-map inactive',
      'cron job aiba-cdm-map schedule */5 * * * *, expected * * * * *',
      'cron job aiba-cdm-maintain missing',
    ]);
    expect(cronFindings({ ...healthy(), cron: [] })).toEqual(['cron job aiba-cdm-map missing', 'cron job aiba-cdm-maintain missing']);
  });
});

describe('exposureFindings (AC-4)', () => {
  test('no USAGE passes; USAGE for anon or authenticated fails', () => {
    expect(exposureFindings(healthy())).toEqual([]);
    expect(exposureFindings({ ...healthy(), api_usage: { anon: true, authenticated: true } })).toEqual([
      'anon holds USAGE on schema cdm',
      'authenticated holds USAGE on schema cdm',
    ]);
  });
});

describe('versionRunSkipReason and versionRunFindings (03c AC-10 hosted)', () => {
  const at03c = (v: CdmReport['version_run']): CdmReport => ({
    ...healthy(),
    mapping_version: '03c.1',
    areas: AREAS.map((area) => ({ area, status: 'usable', reason: 'ok' })),
    version_run: v,
  });

  const aged = (h: number | null | undefined): CdmReport => ({ ...at03c(null), version_age_h: h });

  test('skips before 03c; runs once a version remap exists', () => {
    expect(versionRunSkipReason(healthy())).toBe('mapping version 03a.1 is not 03c.* (AC-10 checks the 03c upgrade)');
    expect(versionRunSkipReason({ ...healthy(), mapping_version: '03b.1' })).toBe(
      'mapping version 03b.1 is not 03c.* (AC-10 checks the 03c upgrade)',
    );
    expect(versionRunSkipReason(at03c({ rows_inserted: 0, rows_updated: 0, rows_deleted: 0 }))).toBeNull();
    expect(versionRunSkipReason({ ...aged(0.5), version_run: { rows_inserted: 0, rows_updated: 0, rows_deleted: 0 } })).toBeNull();
  });

  test('no version remap: skipped with the reason only within 24 h of the version first being mapped', () => {
    expect(VERSION_RUN_GRACE_H).toBe(24);
    expect(versionRunSkipReason(aged(0))).toBe(
      'the live link has no version remap at 03c.1 yet (first mapped under it 0 h ago, grace 24 h)',
    );
    expect(versionRunSkipReason(aged(23.9))).toBe(
      'the live link has no version remap at 03c.1 yet (first mapped under it 23.9 h ago, grace 24 h)',
    );
  });

  test('no version remap after 24 h, or with the time unknown, is not skipped and fails', () => {
    for (const h of [24, 24.1, 200]) {
      expect(versionRunSkipReason(aged(h))).toBeNull();
      expect(versionRunFindings(aged(h))).toEqual([
        `no version remap of the live link at 03c.1, ${h} h after it was first mapped under it (grace 24 h)`,
      ]);
    }
    for (const h of [null, undefined]) {
      expect(versionRunSkipReason(aged(h))).toBeNull();
      expect(versionRunFindings(aged(h))).toEqual([
        'no version remap of the live link at 03c.1, and the time it was first mapped under it is not in the report',
      ]);
    }
  });

  test('a version remap that wrote nothing passes', () => {
    expect(versionRunFindings(at03c({ rows_inserted: 0, rows_updated: 0, rows_deleted: 0 }))).toEqual([]);
  });

  test('any write fails, naming each count', () => {
    expect(versionRunFindings(at03c({ rows_inserted: 2, rows_updated: 0, rows_deleted: 1 }))).toEqual([
      'version remap at 03c.1: rows_inserted 2, expected 0',
      'version remap at 03c.1: rows_deleted 1, expected 0',
    ]);
    expect(versionRunFindings(at03c({ rows_inserted: 0, rows_updated: 99, rows_deleted: 0 }))).toEqual([
      'version remap at 03c.1: rows_updated 99, expected 0',
    ]);
  });

  test('no run fails when called (never a silent pass)', () => {
    expect(versionRunFindings(at03c(null))).toEqual([
      'no version remap of the live link at 03c.1, and the time it was first mapped under it is not in the report',
    ]);
  });

  test('parseCdmReport keeps version_run and version_age_h', () => {
    const r = at03c({ rows_inserted: 0, rows_updated: 0, rows_deleted: 0 });
    expect(parseCdmReport(line(r)).version_run).toEqual({ rows_inserted: 0, rows_updated: 0, rows_deleted: 0 });
    expect(parseCdmReport(line(aged(30.2))).version_age_h).toBe(30.2);
  });
});
