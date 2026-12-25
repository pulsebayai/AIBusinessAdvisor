/**
 * 04b step 7, "What to do next" (AC-8, AC-9 display). problemCards({ checks, gates, problems, now }) → cards in order:
 * what the owner can fix, what to ask us about, what we look into. One card when the whole business is hidden.
 */
import { problemCards, type ProblemInput } from './problems';

const PASS = ['G1', 'G2', 'G3', 'G4'].map((gate) => ({ gate, state: 'pass', reason: 'ok', measures: {} as Record<string, unknown> }));
const input = (over: Partial<ProblemInput> = {}): ProblemInput => ({
  checks: { status: 'passed', reason: null, areas: [], asOf: '2026-12-25T10:00:00+05:30' },
  gates: PASS,
  problems: [],
  now: new Date('2026-12-25T12:00:00+05:30'),
  ...over,
});
const gate = (name: string, reason: string, measures: Record<string, unknown> = {}, state = 'fail') =>
  PASS.map((g) => (g.gate === name ? { gate: name, state, reason, measures } : g));
const keys = (i: ProblemInput) => problemCards(i).map((c) => [c.key, c.who]);

describe('problemCards', () => {
  it('nothing to fix → no card; G2 is never shown', () => {
    expect(problemCards(input())).toEqual([]);
    expect(problemCards(input({ gates: gate('G2', 'supplier_due_dates') }))).toEqual([]);
    expect(problemCards(input({ gates: gate('G2', 'needs_owner_confirmation', {}, 'needs_confirmation') }))).toEqual([]);
  });

  it('no credit period: total, the names, the Tally step and the warning', () => {
    const [card, ...rest] = problemCards(input({
      gates: gate('G1', 'too_few_due_dates'),
      problems: [
        { problem: 'no_credit_period', subjectName: 'Bharat Retail (M)', affected: 3, total: 12 },
        { problem: 'no_credit_period', subjectName: 'Deepa Traders (M)', affected: 1, total: 12 },
      ],
    }));
    expect(rest).toEqual([]);
    expect(card).toEqual({
      key: 'no_credit_period', who: 'owner', title: '12 customers have no credit period',
      body: 'Without one we cannot tell when their bills are due, so overdue figures are off.',
      step: 'In Tally, open the customer’s ledger, set Default Credit Period (for example 30 Days) and save. Their older bills without a due date will get one too, so overdue money can rise.',
      names: ['Bharat Retail (M)', 'Deepa Traders (M)'], more: 10,
    });
  });

  it('one customer reads as one', () => {
    const [card] = problemCards(input({ problems: [{ problem: 'no_credit_period', subjectName: 'Deepa Traders (M)', affected: 1, total: 1 }] }));
    expect(card.title).toBe('1 customer has no credit period');
    expect(card.more).toBe(0);
  });

  it('a failed gate without names still gets its card', () => {
    expect(keys(input({ gates: gate('G1', 'too_few_due_dates') }))).toEqual([['no_credit_period', 'owner']]);
    expect(problemCards(input({ gates: gate('G1', 'untracked_customers') }))[0].title).toBe('Some customers are not tracked bill by bill');
  });

  it('untracked customers: ask us first, never advice to switch it on', () => {
    const [card] = problemCards(input({ gates: gate('G1', 'untracked_customers'), problems: [{ problem: 'no_bill_tracking', subjectName: 'Eshan Shop (M)', affected: null, total: 1 }] }));
    expect(card.who).toBe('ask');
    expect(card.step).toBe('Ask us before you change this in Tally.');
  });

  it('negative stock and item cost carry their numbers; a share is never above 100 or below 0', () => {
    expect(problemCards(input({ gates: gate('G3', 'negative_stock', { negative_items: 3 }) }))[0].title).toBe('3 items show less than zero stock');
    expect(problemCards(input({ gates: gate('G4', 'cost_coverage_low', { pct_sales_covered: 61.94 }) }))[0].title).toBe('Only 61% of your sales are for items with a known cost');
    expect(problemCards(input({ gates: gate('G4', 'cost_coverage_low', { pct_sales_covered: 79.99 }) }))[0].title).toContain('79%');
    expect(problemCards(input({ gates: gate('G4', 'cost_coverage_low', { pct_sales_covered: -4 }) }))[0].title).toContain('0%');
    expect(problemCards(input({ gates: gate('G4', 'cost_coverage_low') }))[0].title).toBe('Many of your sales are for items without a known cost');
  });

  it('failed areas: explained ones by their cause, the rest in one card', () => {
    const cards = problemCards(input({
      checks: { status: 'partial', reason: 'check_failed', areas: ['sales', 'bills', 'stock', 'cash_bank'], asOf: null },
      gates: gate('G1', 'bills_not_usable'),
      problems: [{ problem: 'opening_bills', subjectName: null, affected: 4, total: 4 }],
    }));
    expect(cards.map((c) => [c.key, c.who])).toEqual([['opening_bills', 'us'], ['areas', 'us']]);
    expect(cards[1].title).toBe('We could not confirm some figures against Tally yet');
    expect(cards[1].body).toBe('Sales, cash and bank, and stock. We show them only once they match.');
  });

  it('owner cards come first, then ask, then ours', () => {
    expect(keys(input({
      checks: { status: 'partial', reason: 'check_failed', areas: ['stock'], asOf: null },
      gates: [{ gate: 'G1', state: 'fail', reason: 'untracked_customers', measures: {} }, { gate: 'G4', state: 'fail', reason: 'cost_coverage_low', measures: {} }],
      problems: [{ problem: 'stock_method', subjectName: null, affected: 1, total: 1 }, { problem: 'no_credit_period', subjectName: 'A', affected: 1, total: 1 }],
    }))).toEqual([['no_credit_period', 'owner'], ['cost_coverage_low', 'owner'], ['no_bill_tracking', 'ask'], ['stock_method', 'us']]);
  });

  it.each([
    ['too_old', 'owner', 'Tally last synced yesterday, 9:00\u00a0AM'],
    ['replica_untrusted', 'us', 'We could not copy your data safely'],
    ['replica_disconnected', 'us', 'We could not copy your data safely'],
    ['not_yet_pulled', 'wait', 'Your data is on its way'],
    ['not_yet_mapped', 'wait', 'Your data is on its way'],
    ['no_tally_sync', 'wait', 'Your data is on its way'],
  ])('whole business hidden by %s: one card only', (reason, who, title) => {
    const cards = problemCards(input({
      checks: { status: 'being_checked', reason, areas: [], asOf: '2026-12-24T09:00:00+05:30' },
      gates: gate('G3', 'negative_stock', { negative_items: 3 }),
    }));
    expect(cards.map((c) => [c.who, c.title])).toEqual([[who, title]]);
  });

  it('unknown codes and a missing checks answer: we are looking into it', () => {
    expect(keys(input({ gates: gate('G3', 'brand_new_reason') }))).toEqual([['unknown', 'us']]);
    expect(keys(input({ problems: [{ problem: 'brand_new', subjectName: null, affected: 1, total: 1 }] }))).toEqual([['unknown', 'us']]);
    expect(keys(input({ checks: { status: 'being_checked', reason: 'brand_new', areas: [], asOf: null } }))).toEqual([['unknown', 'us']]);
    expect(keys(input({ checks: null }))).toEqual([['unknown', 'us']]);
  });
});
