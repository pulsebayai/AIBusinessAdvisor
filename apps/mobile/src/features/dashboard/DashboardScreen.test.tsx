/**
 * 07 step 5 — the classic dashboard screen (AC-3, 5, 11, 12, 13 unit part). Mocked Supabase client, session and store;
 * fake timers. Copy is written out here, not imported. Both Today calls answer as in today_header / today_checks.
 */
import { DASHBOARD_CODES, type DashboardRow } from '@aiba/shared';
import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { router } from 'expo-router';

import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { supabase } from '../../lib/supabase';
import { MENU_PAGES } from '../../navigation/menuItems';
import { DashboardScreen } from './DashboardScreen';

jest.mock('../../lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
jest.mock('../../lib/session', () => ({ useSession: jest.fn() }));
jest.mock('../../lib/lastBusiness', () => ({ lastBusiness: { get: jest.fn(), set: jest.fn(), clear: jest.fn() } }));
jest.mock('expo-router', () => ({ router: { push: jest.fn(), replace: jest.fn() } }));

const rpc = supabase.rpc as unknown as jest.Mock;
const store = lastBusiness as unknown as { get: jest.Mock; set: jest.Mock };
const replace = router.replace as jest.Mock;

const NEXA = '10000000-0000-4000-a000-000000000001';
const AS_OF = '2026-12-24T12:00:00+00:00';
const POLL = 300_000;

const VALUES: Record<string, number> = {
  net_sales_mtd: 4238008.32,
  net_purchases_mtd: 3155450.69,
  gross_profit_mtd: 382083.94,
  gross_margin_pct_mtd: 9.0156,
  money_in_mtd: 3574883.8,
  money_out_mtd: 2633739.21,
  cash_bank_balance: 4773349.71,
  receivables: 11990427,
  payables: 8756544.92,
  receivables_ageing: 21,
  payables_overdue: 4709245,
  payables_due_7d: 790396,
  payables_no_due_date: 0,
};
const row = (part: string, item: string, value: number | null, over: Partial<DashboardRow> = {}): DashboardRow => ({
  part, item, status: 'ok', reason: null, value, comparison_value: null, comparison_basis: 'none',
  as_of_date: '2026-12-24', source_as_of: AS_OF, ...over,
});
const off = (item: string, status: string, reason: string | null) =>
  row('figure', item, null, { status, reason, as_of_date: null, comparison_basis: null });
const figures = (change: Record<string, DashboardRow> = {}) =>
  DASHBOARD_CODES.map((c) => change[c] ?? row('figure', c, VALUES[c]));
const months = [['2026-10', 4963665.8], ['2026-11', 4341018.55], ['2026-12', 4238008.32]].map(([m, v]) => row('month', m as string, v as number));
const ages = ['not_due', 'd1_30', 'd31_60', 'd61_90', 'd90_plus', 'no_due_date'].map((g, i) => row('ageing', g, i + 1));
const full = () => [...figures(), ...months, ...ages];

type Answer = { data: unknown; error: unknown };
let role: string;
let headerAnswer: () => Answer;
let dashboardAnswer: () => Promise<Answer>;
const calls = () => rpc.mock.calls.filter(([name]) => name === 'classic_dashboard');

beforeEach(() => {
  jest.useFakeTimers({ now: new Date('2026-12-24T13:00:00Z') });
  jest.clearAllMocks();
  (useSession as jest.Mock).mockReturnValue({ session: { user: { id: 'u1', email: 'owner@nexa.test' } }, status: 'signedIn', signOut: jest.fn() });
  store.get.mockResolvedValue(null);
  store.set.mockResolvedValue(undefined);
  role = 'owner';
  headerAnswer = () => ({
    data: [{ business_id: NEXA, business_name: 'Nexa Electronics (sample)', sector: 'electronics', role, as_of: AS_OF, freshness_status: 'fresh' }],
    error: null,
  });
  dashboardAnswer = async () => ({ data: full(), error: null });
  rpc.mockImplementation((name: string) => {
    if (name === 'today_header') return Promise.resolve(headerAnswer());
    if (name === 'today_checks')
      return Promise.resolve({ data: [{ business_id: NEXA, checks_status: 'passed', reason: null, areas_checking: [], as_of: AS_OF }], error: null });
    return dashboardAnswer();
  });
});
afterEach(() => jest.useRealTimers());

const settle = () => act(async () => { await jest.advanceTimersByTimeAsync(0); });
async function open() {
  await render(<DashboardScreen />);
  await settle();
}
const AVERAGE = '3-month average: figures up to the same day in each of the last 3 months.';
const ERROR = "We couldn't load your figures. Try again.";

describe('DashboardScreen', () => {
  it('is the first page in the menu', () => {
    expect(MENU_PAGES[0]).toEqual({
      key: 'dashboard',
      label: 'Classic dashboard',
      helper: 'Sales, balances and bills, as in your books',
      href: '/dashboard',
    });
  });

  it('shows figures in short and exact rupees, with date, freshness and section headings', async () => {
    await open();
    expect(rpc).toHaveBeenCalledWith('classic_dashboard', { p_business_id: NEXA });
    expect(screen.getByText('Figures to 24 Dec 2026, from your Tally books.')).toBeOnTheScreen();
    expect(screen.getByLabelText(/^Data status: Tally synced today/)).toBeOnTheScreen();
    for (const name of ['Classic dashboard', 'December so far', 'Balances', 'Monthly sales', 'Customer bills by age', 'Supplier bills due']) {
      expect(screen.getByRole('header', { name })).toBeOnTheScreen();
    }
    expect(screen.getByLabelText('Sales: ₹42,38,008. No comparison yet')).toBeOnTheScreen();
    expect(screen.getByText('₹1.20Cr')).toBeOnTheScreen();
    expect(screen.getByText('₹1,19,90,427')).toBeOnTheScreen();
    expect(screen.getByText('9.0% margin. No comparison yet')).toBeOnTheScreen();
    expect(screen.getByText('Sales less the cost of the goods you sold, not all purchases.')).toBeOnTheScreen();
  });

  it('names what a figure is compared with', async () => {
    const sales = row('figure', 'net_sales_mtd', 113, { comparison_value: 100, comparison_basis: 'prev_3m' });
    dashboardAnswer = async () => ({ data: figures({ net_sales_mtd: sales }), error: null });
    await open();
    expect(screen.getByText('Up 13% vs 3-month average')).toBeOnTheScreen();
    expect(screen.getByText(AVERAGE)).toBeOnTheScreen();
  });

  it('explains the 3-month average only where it is used', async () => {
    await open();
    expect(screen.queryByText(AVERAGE)).toBeNull();
  });

  it('lists the months as text, with the current one marked so far and nothing projected', async () => {
    await open();
    expect(screen.getByLabelText('Oct: ₹49,63,666')).toBeOnTheScreen();
    expect(screen.getByLabelText('Dec so far: ₹42,38,008')).toBeOnTheScreen();
    expect(screen.queryByText(/project/i)).toBeNull();
  });

  it('shows a "No due date" row only when it is not 0', async () => {
    await open();
    expect(screen.getAllByLabelText(/^No due date: /)).toHaveLength(1); // customers 6, suppliers 0
    expect(screen.getByLabelText('Total open bills: ₹21')).toBeOnTheScreen();
    expect(screen.getByLabelText('Overdue: ₹47,09,245')).toBeOnTheScreen();
  });

  it('hides a figure with its reason, never as 0, and keeps the others', async () => {
    const why = 'supplier_due_dates';
    dashboardAnswer = async () => ({
      data: figures({
        net_sales_mtd: off('net_sales_mtd', 'being_checked', 'check_failed'),
        receivables_ageing: off('receivables_ageing', 'off', 'G1_too_few_due_dates'),
        payables_overdue: off('payables_overdue', 'off', why),
        payables_due_7d: off('payables_due_7d', 'off', why),
        payables_no_due_date: off('payables_no_due_date', 'off', why),
      }),
      error: null,
    });
    await open();
    expect(screen.getByLabelText('Sales: Being checked against Tally')).toBeOnTheScreen();
    expect(screen.getAllByText('Being checked against Tally')).toHaveLength(2); // the tile and the months
    expect(screen.getByText('Too few customer bills have a due date')).toBeOnTheScreen();
    expect(screen.getAllByText('Too many supplier bills have no due date')).toHaveLength(1);
    expect(screen.getByLabelText(/^You owe suppliers: ₹87,56,545/)).toBeOnTheScreen();
    expect(screen.queryByText('₹0')).toBeNull();
  });

  it('gives one message when everything is hidden for one reason', async () => {
    dashboardAnswer = async () => ({ data: DASHBOARD_CODES.map((c) => off(c, 'being_checked', 'too_old')), error: null });
    await open();
    expect(screen.getAllByText('Waiting for Tally to sync again')).toHaveLength(1);
    expect(screen.queryByRole('header', { name: 'Balances' })).toBeNull();
  });

  it('shows loading, then an error with Try again, which loads again', async () => {
    let fail!: (e: Error) => void;
    dashboardAnswer = () => new Promise((_, reject) => { fail = reject; });
    await open();
    expect(screen.getByText('Loading your figures')).toBeOnTheScreen();
    await act(async () => fail(new Error('x')));
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    dashboardAnswer = async () => ({ data: full(), error: null });
    await fireEvent.press(screen.getByRole('button', { name: 'Try again' }));
    await settle();
    expect(screen.getByRole('header', { name: 'Balances' })).toBeOnTheScreen();
    expect(screen.queryByText(ERROR)).toBeNull();
  });

  it('gives up after 10 seconds without an answer', async () => {
    dashboardAnswer = () => new Promise(() => undefined);
    await open();
    await act(async () => { await jest.advanceTimersByTimeAsync(10_000); });
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
  });

  it('shows the error when Today itself cannot load, and Try again recovers', async () => {
    const good = headerAnswer;
    headerAnswer = () => ({ data: null, error: { message: 'x' } });
    await open();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    headerAnswer = good;
    await fireEvent.press(screen.getByRole('button', { name: 'Try again' }));
    await settle();
    expect(screen.getByRole('header', { name: 'Balances' })).toBeOnTheScreen();
  });

  it('refreshes with Today every 5 minutes; keeps figures under 10 minutes of failures, then removes them', async () => {
    await open();
    expect(calls()).toHaveLength(1);
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL); });
    expect(calls()).toHaveLength(2);
    dashboardAnswer = async () => ({ data: null, error: { message: 'x' } });
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL); });
    expect(screen.getByRole('header', { name: 'Balances' })).toBeOnTheScreen();
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL); });
    expect(screen.queryByRole('header', { name: 'Balances' })).toBeNull();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
    dashboardAnswer = async () => ({ data: full(), error: null });
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL); });
    expect(screen.getByRole('header', { name: 'Balances' })).toBeOnTheScreen();
  });

  it('removes the figures when Today has not refreshed for 10 minutes', async () => {
    await open();
    headerAnswer = () => ({ data: null, error: { message: 'x' } });
    await act(async () => { await jest.advanceTimersByTimeAsync(2 * POLL); });
    expect(screen.queryByRole('header', { name: 'Balances' })).toBeNull();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
  });

  it('removes kept figures after 10 minutes even when the refresh lands a moment early', async () => {
    await open();
    const good = headerAnswer;
    headerAnswer = (async () => { await new Promise((r) => { setTimeout(r, 50); }); return good(); }) as never;
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL + 60); }); // asked for 50 ms after the poll
    headerAnswer = good;
    dashboardAnswer = async () => ({ data: null, error: { message: 'x' } });
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL - 60); });
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL); }); // 60 ms short of 10 minutes
    expect(screen.getByRole('header', { name: 'Balances' })).toBeOnTheScreen();
    await act(async () => { await jest.advanceTimersByTimeAsync(100); });
    expect(screen.queryByRole('header', { name: 'Balances' })).toBeNull();
    expect(screen.getByText(ERROR)).toBeOnTheScreen();
  });

  it('shows a negative margin with a minus sign', async () => {
    dashboardAnswer = async () => ({
      data: full().map((r) => (r.item === 'gross_margin_pct_mtd' ? { ...r, value: -3 } : r)), error: null,
    });
    await open();
    expect(screen.getByLabelText(/−3\.0% margin/)).toBeOnTheScreen();
  });

  it('removes the figures and goes to Today when access is gone', async () => {
    await open();
    dashboardAnswer = async () => ({ data: [], error: null });
    await act(async () => { await jest.advanceTimersByTimeAsync(POLL); });
    expect(screen.queryByRole('header', { name: 'Balances' })).toBeNull();
    expect(router.replace).toHaveBeenCalledWith('/');
  });

  it('asks sales staff to see the owner, without asking for figures', async () => {
    role = 'sales_staff';
    await open();
    expect(screen.getByText('Ask the owner for these figures.')).toBeOnTheScreen();
    expect(calls()).toHaveLength(0);
  });

  it.each([['no business', null], ['access removed', NEXA]])('goes to Today with %s', async (_, stored) => {
    store.get.mockResolvedValue(stored);
    headerAnswer = () => ({ data: [], error: null });
    await open();
    expect(replace).toHaveBeenCalledWith('/');
    expect(calls()).toHaveLength(0);
  });

  it('goes back to Today', async () => {
    await open();
    await fireEvent.press(screen.getByRole('button', { name: 'Back to Today' }));
    expect(replace).toHaveBeenCalledWith('/');
  });
});
