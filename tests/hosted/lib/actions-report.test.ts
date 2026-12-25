/**
 * 06a plan step 7: the judging logic of `tests/hosted/actions.hosted.ts` on synthetic reports: each check passes on a
 * healthy report and fails, naming the fault, on each planted one; skip reasons fire exactly when they should.
 */
import {
  ACTIONS_CRON_JOBS,
  INSIGHT_ITEMS,
  LIMITS,
  type ActionsReport,
  cronFindings,
  insightsFindings,
  insightsSkipReason,
  liveSkipReason,
  parseActionsReport,
  plannedFindings,
  plannedSkipReason,
  rejudgeFindings,
  rejudgeSkipReason,
} from './actions-report';

function healthy(): ActionsReport {
  return {
    live_links: 1,
    is_sample: true,
    consent_open: true,
    too_old: false,
    is_current: true,
    run_age_s: 900,
    plan_state: 1,
    planned: true,
    methods_current: 1,
    answers: { fires: ['supplier_bills', 'overdue_collections'], quiet: ['unsold_stock', 'margin_fall', 'sales_fall'] },
    live_actions: { open: 2 },
    rejudge: { checked: 2, mismatched: 0, live_mismatched: 0 },
    cron: ACTIONS_CRON_JOBS.map(({ job, schedule }) => ({ job, present: true, active: true, schedule })),
  };
}
const line = (r: unknown) => `ACTIONS_JSON ${JSON.stringify(r)}\n`;

test('parse: reads the line; a missing line, bad JSON, a gap or an id-shaped value fails without echoing it', () => {
  expect(parseActionsReport(`SET\n${line(healthy())}`)).toEqual(healthy());
  expect(() => parseActionsReport('')).toThrow('no ACTIONS_JSON line');
  expect(() => parseActionsReport('ACTIONS_JSON {nope')).toThrow('not valid JSON');
  for (const k of ['live_links', 'plan_state', 'methods_current', 'answers', 'live_actions', 'rejudge', 'cron'] as const) {
    const gap: Partial<ActionsReport> = healthy();
    delete gap[k];
    expect(() => parseActionsReport(line(gap))).toThrow(`lacks "${k}"`);
  }
  const id = ['5c000000', '0000', '4000', '8000', '000000000001'].join('-');
  expect(() => parseActionsReport(line({ ...healthy(), answers: { fires: [id] } }))).toThrow(/^(?!.*5c000000).*id-shaped/);
});

test('skips: no live link, hidden as a whole, consent not open, no current run, a run younger than the limit; two links fail closed', () => {
  expect(liveSkipReason(healthy())).toBeNull();
  expect(plannedSkipReason(healthy())).toBeNull();
  expect(rejudgeSkipReason(healthy())).toBeNull();
  expect(liveSkipReason({ ...healthy(), live_links: 0 })).toContain('no active Tally link');
  expect(() => liveSkipReason({ ...healthy(), live_links: 2 })).toThrow('found 2');
  expect(() => plannedSkipReason({ ...healthy(), live_links: 2 })).toThrow('found 2');
  expect(plannedSkipReason({ ...healthy(), too_old: true })).toContain('hidden as a whole');
  expect(plannedSkipReason({ ...healthy(), consent_open: false })).toContain('consent');
  expect(plannedSkipReason({ ...healthy(), consent_open: null })).toContain('consent');
  expect(plannedSkipReason({ ...healthy(), is_current: false })).toContain('latest mapping');
  expect(plannedSkipReason({ ...healthy(), run_age_s: null })).toContain('no 04a calculation');
  expect(plannedSkipReason({ ...healthy(), run_age_s: LIMITS.planLagS })).toContain('finished 120 s ago');
  expect(plannedSkipReason({ ...healthy(), run_age_s: LIMITS.planLagS + 1 })).toBeNull();
  expect(rejudgeSkipReason({ ...healthy(), rejudge: { checked: 0, mismatched: 0, live_mismatched: 0 } })).toContain('nothing to judge');
  expect(rejudgeSkipReason({ ...healthy(), too_old: true })).toContain('hidden as a whole');
});

test('planned: healthy passes; an unplanned run, a missing answer, two methods and a missing plan state are each named', () => {
  expect(plannedFindings(healthy())).toEqual([]);
  expect(plannedFindings({ ...healthy(), planned: false })).toEqual(['the latest 04a run (900 s old) is not planned (limit 120 s)']);
  expect(plannedFindings({ ...healthy(), planned: null, plan_state: 0 })).toEqual([
    '0 plan states for the sample link, expected 1',
    'the latest 04a run (900 s old) is not planned (limit 120 s)',
  ]);
  expect(plannedFindings({ ...healthy(), methods_current: 2 })).toEqual(['2 current card methods, expected 1']);
  expect(plannedFindings({ ...healthy(), answers: { fires: ['supplier_bills'], quiet: ['unsold_stock'] } })).toEqual([
    'answers for 2 rules; missing: overdue_collections, margin_fall, sales_fall',
  ]);
  expect(plannedFindings({ ...healthy(), answers: { ...healthy().answers, unknown: ['sales_fall'] } })).toHaveLength(1);
});

test('rejudge: a stored record judged differently, and a live answer that differs, are each named', () => {
  expect(rejudgeFindings(healthy())).toEqual([]);
  expect(rejudgeFindings({ ...healthy(), rejudge: { checked: 2, mismatched: 1, live_mismatched: 0 } })).toEqual([
    '1 of 2 cards judged again differ from their stored record',
  ]);
  expect(rejudgeFindings({ ...healthy(), rejudge: { checked: 2, mismatched: 0, live_mismatched: 2 } })).toEqual([
    '2 of 2 live answers differ from the stored record of the same run',
  ]);
});

test('cron: a missing, an inactive and a rescheduled job', () => {
  expect(cronFindings(healthy())).toEqual([]);
  expect(cronFindings({ ...healthy(), cron: [] })).toEqual(['cron job aiba-action-plan missing']);
  const [a] = healthy().cron;
  expect(cronFindings({ ...healthy(), cron: [{ ...a, active: false, schedule: '*/5 * * * *' }] })).toEqual([
    'cron job aiba-action-plan inactive',
    'cron job aiba-action-plan schedule */5 * * * *, expected * * * * *',
  ]);
});

test('06c insights: healthy passes; no insights block, two methods, missing rows, not_certified rows and odd states are each named', () => {
  const ok: ActionsReport = { ...healthy(), insights: { methods_current: 1, rows: 9, not_certified: 0, states: { shows: 1, quiet: 8 } } };
  expect(INSIGHT_ITEMS).toBe(9);
  expect(insightsSkipReason(ok)).toBeNull();
  expect(insightsSkipReason({ ...ok, too_old: true })).toBeNull();
  expect(insightsSkipReason({ ...ok, live_links: 0 })).toContain('no active Tally link');
  expect(() => insightsSkipReason({ ...ok, live_links: 2 })).toThrow('found 2');
  expect(insightsFindings(ok)).toEqual([]);
  expect(insightsFindings({ ...ok, insights: { methods_current: 1, rows: 9, not_certified: 0, states: { unknown: 9 } } })).toEqual([]);
  expect(insightsFindings(healthy())).toEqual(['the report has no insights (06c checks missing from actions_checks.sql)']);
  expect(insightsFindings({ ...ok, insights: { ...ok.insights!, methods_current: 0, rows: 0, states: {} } })).toEqual([
    '0 current insight methods, expected 1',
    '0 insight rows for the sample, expected 9',
  ]);
  expect(insightsFindings({ ...ok, insights: { methods_current: 1, rows: 9, not_certified: 9, states: { unknown: 9 } } })).toEqual([
    '9 insight rows not_certified: the insight method is neither certified nor provisional for the sample',
  ]);
  expect(insightsFindings({ ...ok, insights: { methods_current: 1, rows: 9, not_certified: 0, states: { shows: 1, quiet: 7 } } })).toEqual([
    'insight states count 8 rows, expected 9',
  ]);
  expect(insightsFindings({ ...ok, insights: { methods_current: 1, rows: 9, not_certified: 0, states: { shows: 1, hidden: 8 } } })).toEqual([
    'unexpected insight states: hidden',
  ]);
  // A report from before 06c still parses (the block is optional), and an insights block with an id-shaped value is refused.
  expect(parseActionsReport(line(healthy()))).toEqual(healthy());
  const id = ['5c000000', '0000', '4000', '8000', '000000000001'].join('-');
  expect(() => parseActionsReport(line({ ...ok, insights: { ...ok.insights!, states: { [id]: 1 } } }))).toThrow('id-shaped');
});

test('06c insights skip, as the metrics and health checks do, when the live sample is not marked as a sample (the provisional method is not for it)', () => {
  const ok: ActionsReport = { ...healthy(), insights: { methods_current: 1, rows: 9, not_certified: 0, states: { shows: 1, quiet: 8 } } };
  const notSample: ActionsReport = { ...ok, is_sample: false, insights: { methods_current: 1, rows: 9, not_certified: 9, states: { unknown: 9 } } };
  expect(insightsSkipReason(notSample)).toContain('not marked as a sample');
  // No live link still wins, and more than one still fails closed.
  expect(insightsSkipReason({ ...notSample, live_links: 0 })).toContain('no active Tally link');
  expect(() => insightsSkipReason({ ...notSample, live_links: 2 })).toThrow('found 2');
  // Only an explicit false skips: an unknown flag is judged (fail closed), and a sample is judged as before.
  expect(insightsSkipReason({ ...ok, is_sample: null })).toBeNull();
  expect(insightsSkipReason(ok)).toBeNull();
});
