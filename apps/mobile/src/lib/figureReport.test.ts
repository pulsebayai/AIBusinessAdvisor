/**
 * 06b D5, AC-18: `reportFigureLooksWrong(type)` (`./figureReport`) sends one Sentry message holding the card type only:
 * no business, action id, name or amount. A type it does not know is sent as `other`, so no free text can pass.
 */
import * as Sentry from '@sentry/react-native';

import { reportFigureLooksWrong } from './figureReport';

// Hoisted above the imports by babel-jest, as before; written here only to keep the imports first.
jest.mock('@sentry/react-native', () => ({ captureMessage: jest.fn() }), { virtual: true });

const sent = () => jest.mocked(Sentry.captureMessage).mock.calls;

beforeEach(() => jest.clearAllMocks());

test.each(['supplier_bills', 'overdue_collections', 'unsold_stock', 'margin_fall', 'sales_fall'])(
  '%s → one message with the card type and nothing else',
  (type) => {
    reportFigureLooksWrong(type);
    expect(sent()).toEqual([['Figure looks wrong', { level: 'warning', tags: { card: type } }]]);
  },
);

test('an unknown type is sent as "other"', () => {
  reportFigureLooksWrong('Asha Retail 1200');
  expect(sent()).toEqual([['Figure looks wrong', { level: 'warning', tags: { card: 'other' } }]]);
});

test('a failing Sentry never reaches the owner', () => {
  jest.mocked(Sentry.captureMessage).mockImplementationOnce(() => {
    throw new Error('no transport');
  });
  expect(() => reportFigureLooksWrong('supplier_bills')).not.toThrow();
});
