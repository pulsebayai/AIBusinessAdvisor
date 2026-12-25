/**
 * 04b step 8: Data connection screen (AC-10, AC-12). Supabase, session and router are mocked; answers per function.
 * Order of calls: today_header (the business Today shows), data_connection, then only with consent and only for an
 * owner or accountant: business_metrics, data_checks, today_checks, data_problems.
 */
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router, useLocalSearchParams } from 'expo-router';

import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { DataConnectionScreen } from './DataConnectionScreen';
import { ROW_OF_METRIC } from './rows';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('expo-router', () => ({
  router: { replace: jest.fn(), push: jest.fn() },
  useLocalSearchParams: jest.fn(() => ({})),
}));

const rpc = supabase.rpc as unknown as jest.Mock;
const nav = router as unknown as { replace: jest.Mock; push: jest.Mock };
const ID = 'b0000000-0000-4000-8000-000000000001';
const NAME = 'Nexa Electronics (sample)';
const NOW = new Date('2026-12-25T12:00:00+05:30');

type Answer = { data: unknown; error: unknown } | Promise<never>;
const ok = (data: unknown): Answer => ({ data, error: null });
const fail: Answer = { data: null, error: { code: 'XX000', message: 'e' } };
const connection = (over: object = {}) => ({
  business_id: ID, linked: true, consent_state: 'given', agreed_at: '2026-12-25T07:46:34Z', withdrawn_at: null,
  deleted_at: null, can_manage: true, can_give: false, last_tally_sync: '2026-12-25T03:12:00Z', ...over,
});
const METRICS = [...Object.keys(ROW_OF_METRIC), 'possible_duplicates'].map((code) => ({ code, status: 'ok', reason: null, value: 0 }));
const GATES = [['G1', 'ok'], ['G3', 'ok'], ['G4', 'ok']].map(([gate, reason]) => ({ gate, state: 'pass', reason, measures: {}, is_current: true }));

let answers: Record<string, Answer>;
const header = (role = 'owner') => ok([{ business_id: ID, business_name: NAME, sector: 'electronics', role, as_of: null, freshness_status: 'fresh' }]);
const contact = process.env.EXPO_PUBLIC_SUPPORT_CONTACT;
beforeEach(() => {
  jest.useFakeTimers({ now: NOW });
  process.env.EXPO_PUBLIC_SUPPORT_CONTACT = 'help@advisor.test';
  jest.clearAllMocks();
  (useLocalSearchParams as jest.Mock).mockReturnValue({});
  (useSession as jest.Mock).mockReturnValue({ status: 'signedIn', session: { user: { id: 'u1' } } });
  answers = {
    today_header: header(),
    data_connection: ok([connection()]),
    business_metrics: ok(METRICS),
    data_checks: ok(GATES),
    today_checks: ok([{ business_id: ID, checks_status: 'passed', reason: null, areas_checking: [], as_of: '2026-12-25T03:12:00Z' }]),
    data_problems: ok([]),
  };
  rpc.mockImplementation((fn: string) => Promise.resolve(answers[fn] ?? fail));
});
afterEach(() => {
  jest.clearAllTimers();
  jest.useRealTimers();
  process.env.EXPO_PUBLIC_SUPPORT_CONTACT = contact ?? '';
});

const settle = () => act(async () => void (await jest.advanceTimersByTimeAsync(0)));
async function open() {
  await render(<DataConnectionScreen />);
  await settle();
}
const called = () => rpc.mock.calls.map((c) => c[0]);
const press = async (name: string) => {
  await fireEvent.press(screen.getByRole('button', { name }));
  await settle();
};

describe('with consent', () => {
  it('shows the Tally card, that nothing needs fixing, and seven rows', async () => {
    await open();
    expect(screen.getByRole('header', { name: 'Data connection' })).toBeOnTheScreen();
    expect(screen.getByText('We only read from Tally. We never change anything in it.')).toBeOnTheScreen();
    expect(screen.getByText(NAME)).toBeOnTheScreen();
    expect(screen.getByText('Last Tally sync: today, 8:42\u00a0AM')).toBeOnTheScreen();
    expect(screen.getByText('You agreed on 25 December 2026')).toBeOnTheScreen();
    expect(screen.getByText('Nothing needs fixing.')).toBeOnTheScreen();
    expect(screen.getAllByText('On')).toHaveLength(7);
    expect(screen.getByLabelText('Overdue money: On. Checked against Tally.')).toBeOnTheScreen();
  });

  it('lists what to fix with names and how many more', async () => {
    answers.data_problems = ok([
      { problem: 'no_credit_period', subject_name: 'Bharat Retail (M)', affected: 3, total: 12 },
      { problem: 'no_credit_period', subject_name: 'Deepa Traders (M)', affected: 1, total: 12 },
    ]);
    await open();
    expect(screen.getByRole('header', { name: '12 customers have no credit period' })).toBeOnTheScreen();
    expect(screen.getByText('You can fix this')).toBeOnTheScreen();
    expect(screen.getByText('Bharat Retail (M)')).toBeOnTheScreen();
    expect(screen.getByText('and 10 more')).toBeOnTheScreen();
    expect(screen.getByText('We check again after your next Tally sync.')).toBeOnTheScreen();
    expect(screen.queryByText('Nothing needs fixing.')).not.toBeOnTheScreen();
  });

  it('withdraw: owner only, one confirmation, "Keep my data" first and changes nothing', async () => {
    await open();
    await press('Withdraw consent');
    const names = screen.getAllByRole('button').map((b) => b.props.accessibilityLabel ?? '');
    expect(names.indexOf('Keep my data')).toBeLessThan(names.indexOf('Withdraw and delete'));
    await press('Keep my data');
    expect(called()).not.toContain('withdraw_consent');
    expect(screen.queryByRole('button', { name: 'Withdraw and delete' })).not.toBeOnTheScreen();

    await press('Withdraw consent');
    answers.withdraw_consent = ok('withdrawn_deleting');
    answers.data_connection = ok([connection({ consent_state: 'withdrawn_deleting', withdrawn_at: '2026-12-25T06:30:00Z', can_give: true })]);
    await press('Withdraw and delete');
    expect(rpc.mock.calls.filter((c) => c[0] === 'withdraw_consent')).toEqual([['withdraw_consent', { p_business_id: ID }]]);
    expect(screen.getByText('Deleting our copy')).toBeOnTheScreen();
    expect(screen.queryByText('Your figures')).not.toBeOnTheScreen();
  });

  it('a failed withdrawal says so and keeps the sheet open', async () => {
    await open();
    await press('Withdraw consent');
    answers.withdraw_consent = fail;
    await press('Withdraw and delete');
    expect(screen.getByText("We couldn't confirm that. Try again.")).toBeOnTheScreen();
    expect(screen.getByRole('button', { name: 'Withdraw and delete' })).toBeOnTheScreen();
  });

  it('accountant: everything except Withdraw; sales staff: only the Tally card, and nothing else is asked for', async () => {
    answers.today_header = header('accountant');
    answers.data_connection = ok([connection({ can_manage: false })]);
    await open();
    expect(screen.queryByRole('button', { name: 'Withdraw consent' })).not.toBeOnTheScreen();
    expect(screen.getAllByText('On')).toHaveLength(7);
    await act(async () => void screen.unmount());

    rpc.mockClear();
    answers.today_header = header('sales_staff');
    await open();
    expect(called()).toEqual(['today_header', 'data_connection']);
    expect(screen.getByText(`Ask the owner of ${NAME} for details.`)).toBeOnTheScreen();
    expect(screen.queryByText('Your figures')).not.toBeOnTheScreen();
  });

  it('thanks the owner right after agreeing', async () => {
    (useLocalSearchParams as jest.Mock).mockReturnValue({ agreed: '1' });
    await open();
    expect(screen.getByText('Thank you. The first copy usually takes a few minutes.')).toBeOnTheScreen();
  });
});

describe('without consent: no figure is asked for', () => {
  const show = async (over: object) => {
    answers.data_connection = ok([connection({ consent_state: 'not_given', agreed_at: null, last_tally_sync: null, ...over })]);
    await open();
    expect(called()).toEqual(['today_header', 'data_connection']);
    expect(screen.queryByText('Your figures')).not.toBeOnTheScreen();
  };
  it('owner may agree → "Read and decide" opens the consent page', async () => {
    await show({ can_give: true });
    expect(screen.getByRole('header', { name: 'Let us read your Tally data' })).toBeOnTheScreen();
    await press('Read and decide');
    expect(nav.push.mock.calls).toEqual([['/consent']]);
  });
  it('owner, but the wording is not reviewed yet', async () => {
    await show({ can_give: false });
    expect(screen.getByText('We are still preparing this step. We will contact you.')).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Read and decide' })).not.toBeOnTheScreen();
  });
  it('no contact address in this build: nobody is sent to a page where they cannot agree (A1-5)', async () => {
    process.env.EXPO_PUBLIC_SUPPORT_CONTACT = '';
    await show({ can_give: true });
    expect(screen.getByText('We are still preparing this step. We will contact you.')).toBeOnTheScreen();
    expect(screen.queryByRole('button', { name: 'Read and decide' })).not.toBeOnTheScreen();
  });
  it('not the owner', async () => {
    await show({ can_manage: false });
    expect(screen.getByText(`Ask the owner of ${NAME} to allow access.`)).toBeOnTheScreen();
  });
  it('no link', async () => {
    await show({ linked: false, last_tally_sync: null });
    expect(screen.getByRole('header', { name: 'Tally is not connected yet' })).toBeOnTheScreen();
    expect(screen.getByText('We will set this up with you.')).toBeOnTheScreen();
  });
  it('withdrawn and deleted → date, and "Give consent again"', async () => {
    await show({ consent_state: 'withdrawn_deleted', withdrawn_at: '2026-12-25T06:30:00Z', deleted_at: '2026-12-25T06:35:00Z', can_give: true });
    expect(screen.getByText('Our copy was deleted on 25 December 2026.')).toBeOnTheScreen();
    await press('Give consent again');
    expect(nav.push.mock.calls).toEqual([['/consent']]);
  });
});

describe('loading, failure, access', () => {
  it('loading shows the header and "Loading"', async () => {
    rpc.mockReturnValue(new Promise(() => {}));
    await open();
    expect(screen.getByRole('header', { name: 'Data connection' })).toBeOnTheScreen();
    expect(screen.getByText('Loading')).toBeOnTheScreen();
  });
  it.each(['today_header', 'data_connection', 'business_metrics', 'data_checks', 'today_checks', 'data_problems'])(
    '%s fails → error and "Try again", nothing half shown', async (fn) => {
      const good = answers[fn];
      answers[fn] = fail;
      await open();
      expect(screen.getByText("We couldn't load this. Try again.")).toBeOnTheScreen();
      expect(screen.queryByText(NAME)).not.toBeOnTheScreen();
      answers[fn] = good;
      await press('Try again');
      expect(screen.getByText(NAME)).toBeOnTheScreen();
    });
  it('no business, or access removed meanwhile → Today, which explains it', async () => {
    answers.today_header = ok([]);
    await open();
    expect(nav.replace.mock.calls).toEqual([['/']]);
    nav.replace.mockClear();
    await act(async () => void screen.unmount());
    answers.today_header = header();
    answers.data_connection = ok([]);
    await open();
    expect(nav.replace.mock.calls).toEqual([['/']]);
  });
  it('refreshes every 5 minutes; a failed refresh does not leave old figures on the page', async () => {
    await open();
    answers.data_connection = fail;
    await act(async () => void (await jest.advanceTimersByTimeAsync(300_000)));
    expect(screen.getByText("We couldn't load this. Try again.")).toBeOnTheScreen();
    expect(screen.queryByText(NAME)).not.toBeOnTheScreen();
  });
  it('back goes to Today', async () => {
    await open();
    await press('Back to Today');
    expect(nav.replace.mock.calls).toEqual([['/']]);
  });
  it('customer names never reach the log (AC-10)', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => jest.spyOn(console, m).mockImplementation(() => {}));
    answers.data_problems = ok([{ problem: 'no_credit_period', subject_name: 'Bharat Retail (M)', affected: 3, total: 1 }]);
    await open();
    expect(screen.getByText('Bharat Retail (M)')).toBeOnTheScreen();
    expect(JSON.stringify(spies.flatMap((s) => s.mock.calls))).not.toContain('Bharat');
    expect(JSON.stringify([nav.push.mock.calls, nav.replace.mock.calls])).not.toContain('Bharat');
    spies.forEach((s) => s.mockRestore());
  });
});
