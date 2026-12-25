/**
 * 07 step 1 — `formatRupees` (AC-8). Under ₹1 lakh in full with Indian commas; from ₹1 lakh as lakhs with one
 * decimal; from ₹1 crore as crores with two. A value that would round up to the next unit moves to it.
 */
import { formatRupees } from './formatRupees';
import * as shared from './index';

describe('formatRupees', () => {
  it('is exported from the package', () => {
    expect(shared.formatRupees).toBe(formatRupees);
  });

  it.each([
    [0, '₹0', '₹0'],
    [0.4, '₹0', '₹0'],
    [-0.4, '₹0', '₹0'],
    [999, '₹999', '₹999'],
    [1000, '₹1,000', '₹1,000'],
    [75100.49, '₹75,100', '₹75,100'],
    [99999.49, '₹99,999', '₹99,999'],
    [99999.5, '₹1.0L', '₹1,00,000'],
    [100000, '₹1.0L', '₹1,00,000'],
    [4238008.32, '₹42.4L', '₹42,38,008'],
    [4773349.71, '₹47.7L', '₹47,73,350'],
    [9994999, '₹99.9L', '₹99,94,999'],
    [9995000, '₹1.00Cr', '₹99,95,000'],
    [9999999, '₹1.00Cr', '₹99,99,999'],
    [10000000, '₹1.00Cr', '₹1,00,00,000'],
    [11990427, '₹1.20Cr', '₹1,19,90,427'],
    [37100000, '₹3.71Cr', '₹3,71,00,000'],
    [12345678901, '₹1,234.57Cr', '₹12,34,56,78,901'],
    [-4238008.32, '−₹42.4L', '−₹42,38,008'],
    [-500, '−₹500', '−₹500'],
  ])('%p → %s, exact %s', (value, short, exact) => {
    expect(formatRupees(value)).toEqual({ short, exact });
  });

  it.each([NaN, Infinity, -Infinity])('refuses %p instead of showing it', (value) => {
    expect(() => formatRupees(value)).toThrow(RangeError);
  });
});
