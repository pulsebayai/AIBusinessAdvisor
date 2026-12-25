/**
 * Rupees for the owner, in Indian units (07 AC-8). `short` is the figure to show large; `exact` is whole rupees with
 * Indian commas, for screen readers and for checking against Tally. No `Intl`: its `en-IN` output differs between
 * Hermes and web.
 */
const LAKH = 100_000;
const CRORE = 10_000_000;
const MINUS = '\u2212';

function indianCommas(whole: string): string {
  if (whole.length <= 3) return whole;
  return `${whole.slice(0, -3).replace(/\B(?=(\d{2})+$)/g, ',')},${whole.slice(-3)}`;
}

function shortAmount(rupees: number): string {
  // Each limit is tested on the rounded amount, so ₹99,99,999 reads ₹1.00Cr and never ₹100.0L.
  const lakhs = Math.round(rupees / (LAKH / 10)) / 10;
  if (lakhs >= 100) {
    const [whole, decimals] = (Math.round(rupees / (CRORE / 100)) / 100).toFixed(2).split('.');
    return `${indianCommas(whole)}.${decimals}Cr`;
  }
  return rupees >= LAKH ? `${lakhs.toFixed(1)}L` : indianCommas(String(rupees));
}

/** Throws a RangeError for a value that is not a finite number: the caller hides such a figure. */
export function formatRupees(value: number): { short: string; exact: string } {
  if (!Number.isFinite(value)) throw new RangeError('formatRupees: not a finite number');
  const rupees = Math.round(Math.abs(value));
  const sign = value < 0 && rupees > 0 ? MINUS : '';
  return {
    short: `${sign}₹${shortAmount(rupees)}`,
    exact: `${sign}₹${indianCommas(String(rupees))}`,
  };
}
