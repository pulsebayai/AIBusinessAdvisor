import { formatRupees, type Insight } from '@aiba/shared';

import { copy } from '../../copy';

const text = copy.insights;

/** A number as the server rounded it, without its sign; "73.0" reads "73". */
const pct = (v: unknown) => String(Math.abs(Number(v)));
const num = (v: unknown) => Number(v);
const comparisonOf = (item: Insight) => (item.basis ? text.basis[item.basis] : '');

function shareRest(item: Insight): string {
  const change = item.shown.change_points;
  const before = item.shown.cmp_pct;
  if (typeof change !== 'number' || typeof before !== 'number' || change === 0) return '';
  // Equal printed numbers would read "73% … up from 73%": leave the comparison out.
  if (pct(before) === pct(item.shown.share_pct)) return '';
  return change > 0 ? text.shareUp(pct(before)) : text.shareDown(pct(before));
}

function buyingAhead(item: Insight): string {
  const c = comparisonOf(item);
  const p = num(item.shown.purchases_change_pct);
  const s = num(item.shown.sales_change_pct);
  const purchases = p > 0 ? text.purchasesUp(pct(p), c) : p < 0 ? text.purchasesDown(pct(p), c) : text.purchasesLevel(c);
  let sales: string;
  if (s > 0) sales = p > 0 ? text.salesAlsoUp(pct(s)) : text.salesUpBy(pct(s));
  else if (s < 0) sales = text.salesDownBy(pct(s));
  else sales = text.salesLevel;
  return text.buyingAhead(purchases, sales, pct(item.shown.stock_days_change_pct));
}

/**
 * The one sentence of a listed item (06c, "PR-G texts settled"), printed from `shown` as the server sent it; amounts
 * in exact rupees, so the visible and the spoken text agree. toInsights only lists an item whose sentence can be
 * written.
 */
export function insightText(item: Insight): string {
  const c = comparisonOf(item);
  const s = item.shown;
  switch (item.code) {
    case 'supplier_share':
      return text.supplierShare(pct(s.share_pct), shareRest(item));
    case 'customer_share':
      return text.customerShare(pct(s.share_pct), shareRest(item));
    case 'buying_ahead':
      return buyingAhead(item);
    case 'expenses_up':
      return text.expensesUp(formatRupees(item.amount ?? 0).exact, pct(s.change_pct), c);
    case 'unsold_stock':
      return text.unsoldStock(formatRupees(item.amount ?? 0).exact);
    case 'sales_up':
      return text.salesUp(pct(s.change_pct), c);
    case 'margin_up':
      return text.marginUp(String(num(s.margin_pct)), pct(s.change_points), Math.abs(num(s.change_points)) === 1, c);
    case 'collections_faster':
      return text.collectionsFaster(pct(s.down_pct), c);
    case 'stock_faster':
      return text.stockFaster(pct(s.down_pct), c);
  }
}
