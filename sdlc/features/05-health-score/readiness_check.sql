-- Health score readiness (feature 05): how many real Tally companies could show each vital?
-- Paste into the Supabase SQL editor of the Tally sync project and run. Raja only.
-- It is a single SELECT, so it changes nothing. One row per company: the first 8 characters of its id, counts,
-- percentages, dates and yes/no answers. No company, party or item names, and no amounts.
-- "blocked_by" is a forecast from simplified checks. The app's own checks are stricter and decide in the end.
with recursive
txt as (   -- plain text of the few Tally fields used; Tally sends either a value or an object with "#text"
  select m.id, m.company_id, m.master_type, m.name,
         coalesce(nullif(btrim(m.parent), ''), nullif(btrim(case jsonb_typeof(m.data -> 'PARENT') when 'object'
           then m.data -> 'PARENT' ->> '#text' else m.data ->> 'PARENT' end), '')) as parent,
         f.reserved, f.billwise, f.credit, f.opening, f.closing, f.costing
    from public.tally_masters m
    cross join lateral (select
      max(v) filter (where k = '@RESERVEDNAME') as reserved, max(v) filter (where k = 'ISBILLWISEON') as billwise,
      max(v) filter (where k = 'BILLCREDITPERIOD') as credit, max(v) filter (where k = 'OPENINGBALANCE') as opening,
      max(v) filter (where k = 'CLOSINGBALANCE') as closing, max(v) filter (where k = 'COSTINGMETHOD') as costing
      from (select k, nullif(btrim(case jsonb_typeof(m.data -> k) when 'object' then m.data -> k ->> '#text' else m.data ->> k end), '') as v
              from unnest(array['@RESERVEDNAME','ISBILLWISEON','BILLCREDITPERIOD','OPENINGBALANCE','CLOSINGBALANCE','COSTINGMETHOD']) k) x) f
   where not m.is_deleted and m.master_type in ('group', 'ledger', 'stock_item')),
walk as (   -- each group up to its nearest predefined Tally group
  select g.company_id, g.name as start, g.parent, g.reserved, 0 as depth from txt g where g.master_type = 'group'
  union all
  select w.company_id, w.start, p.parent, p.reserved, w.depth + 1
    from walk w join txt p on p.master_type = 'group' and p.company_id = w.company_id and p.name = w.parent
   where w.reserved is null and w.depth < 30),
grp as (select company_id, start, max(reserved) as reserved from walk group by 1, 2),
vch as (select v.id, v.company_id, v.date, v.voucher_type from public.tally_vouchers v
         where not v.is_deleted and not v.is_cancelled and not v.is_optional),
span as (select company_id, min(date) as first_date, max(date) as last_date, count(*) as vouchers from vch group by 1),
line as materialized (
  select v.company_id, v.id as voucher_id, v.date, e.id as line_id, e.ledger_name, e.amount, e.bill_allocations
    from vch v join public.tally_voucher_ledger_entries e on e.voucher_id = v.id),
moved as (select company_id, ledger_name, sum(amount) as amt from line group by 1, 2),
led as materialized (
  select t.company_id, t.name, g.reserved, lower(coalesce(t.billwise, '')) = 'yes' as billwise,
         t.credit ~* '^[0-9]{1,4}\s*(days?)?$' as has_credit,
         case when t.opening ~ '^-?[0-9]+(\.[0-9]+)?$' then t.opening::numeric when t.opening is null then 0 end as opening,
         case when t.closing ~ '^-?[0-9]+(\.[0-9]+)?$' then t.closing::numeric when t.closing is null then 0 end as closing, coalesce(mv.amt, 0) as moved
    from txt t left join grp g on g.company_id = t.company_id and g.start = t.parent
    left join moved mv on mv.company_id = t.company_id and mv.ledger_name = t.name
   where t.master_type = 'ledger'),
alloc as materialized (   -- bill entries on customers and suppliers that keep bills
  select l.company_id, l.voucher_id, l.date, d.reserved, d.has_credit, b.el,
         nullif(btrim(case jsonb_typeof(b.el -> 'BILLTYPE') when 'object' then b.el -> 'BILLTYPE' ->> '#text' else b.el ->> 'BILLTYPE' end), '') as kind,
         nullif(btrim(case jsonb_typeof(b.el -> 'NAME') when 'object' then b.el -> 'NAME' ->> '#text' else b.el ->> 'NAME' end), '') as bill,
         btrim(case jsonb_typeof(b.el -> 'BILLCREDITPERIOD') when 'object' then b.el -> 'BILLCREDITPERIOD' ->> '#text'
               else b.el ->> 'BILLCREDITPERIOD' end) ~* '^[0-9]{1,4}\s*(days?)?$' as own_credit
    from line l join led d on d.company_id = l.company_id and d.name = l.ledger_name and d.billwise
     and d.reserved in ('Sundry Debtors', 'Sundry Creditors')
    cross join lateral jsonb_array_elements(case jsonb_typeof(l.bill_allocations) when 'array' then l.bill_allocations
      when 'object' then jsonb_build_array(l.bill_allocations) else '[]'::jsonb end) b(el)
   where jsonb_typeof(b.el) = 'object'),
credit_sale as (   -- last 180 days: vouchers with a sales ledger and a bill-wise customer who owes for it
  select l.company_id, l.voucher_id,
         exists (select from alloc a where a.voucher_id = l.voucher_id and a.reserved = 'Sundry Debtors' and a.kind = 'New Ref')
         and not exists (select from alloc a where a.voucher_id = l.voucher_id and a.reserved = 'Sundry Debtors' and a.kind = 'New Ref'
                           and not coalesce(a.own_credit or a.has_credit, false)) as has_due_date
    from line l join span s on s.company_id = l.company_id and l.date > s.last_date - 180
    join led d on d.company_id = l.company_id and d.name = l.ledger_name and d.reserved = 'Sundry Debtors' and d.billwise
   where l.amount < 0 and exists (select from line x join led y on y.company_id = x.company_id and y.name = x.ledger_name
                                   where x.voucher_id = l.voucher_id and y.reserved = 'Sales Accounts' and x.amount > 0)
   group by 1, 2),
c_sale as (select company_id, count(*) as n, round(100.0 * count(*) filter (where has_due_date) / count(*), 1) as pct from credit_sale group by 1),
c_supp as (select a.company_id, count(*) as n,
                  round(100.0 * count(*) filter (where not coalesce(a.own_credit or a.has_credit, false)) / count(*), 1) as pct_without
             from alloc a join span s on s.company_id = a.company_id and a.date > s.last_date - 180
            where a.reserved = 'Sundry Creditors' and a.kind = 'New Ref' group by 1),
c_all as (select company_id, round(100.0 * count(*) filter (where bill is null) / count(*), 1) as pct_unnamed from alloc group by 1),
c_led as (
  select company_id,
         count(*) filter (where reserved is null) as ledgers_without_group,
         count(*) filter (where opening is null or closing is null or opening + moved <> closing) as ledgers_not_matching_tally,
         count(*) filter (where billwise and reserved in ('Sundry Debtors','Sundry Creditors') and opening is distinct from 0) as opening_party_balances,
         round(100.0 * sum(-(opening + moved)) filter (where reserved = 'Sundry Debtors' and opening + moved < 0 and not billwise)
               / nullif(sum(-(opening + moved)) filter (where reserved = 'Sundry Debtors' and opening + moved < 0), 0), 1) as pct_owed_by_untracked_customers,
         round(100.0 * sum(opening + moved) filter (where reserved = 'Sundry Creditors' and opening + moved > 0 and not billwise)
               / nullif(sum(opening + moved) filter (where reserved = 'Sundry Creditors' and opening + moved > 0), 0), 1) as pct_owed_to_untracked_suppliers
    from led group by 1),
c_miss as (select l.company_id, count(*) as n from line l
            where not exists (select from led d where d.company_id = l.company_id and d.name = l.ledger_name) group by 1),
used as (select distinct v.company_id, i.stock_item from vch v join public.tally_voucher_inventory_entries i on i.voucher_id = v.id),
c_item as (   -- only items with stock entries or opening stock count
  select t.company_id, count(*) as items, count(*) filter (where coalesce(t.costing, '') <> 'Avg. Cost') as not_average_cost
    from txt t left join used u on u.company_id = t.company_id and u.stock_item = t.name
   where t.master_type = 'stock_item' and (u.stock_item is not null or t.opening ~ '[1-9]') group by 1),
res as (
  select left(c.id::text, 8) as company, s.vouchers, s.first_date, s.last_date,
         s.first_date <= (s.last_date - interval '1 year')::date - 89 as has_last_year_to_compare,
         s.first_date <= (s.last_date - interval '3 months')::date - 89 as has_3_months_to_compare,
         coalesce(ms.n, 0) as entries_naming_missing_ledgers, cl.ledgers_without_group, cl.ledgers_not_matching_tally,
         cl.opening_party_balances, cs.n as credit_sales_180d, cs.pct as pct_credit_sales_with_due_date,
         coalesce(cl.pct_owed_by_untracked_customers, 0) as pct_owed_by_untracked_customers,
         cp.n as supplier_bills_180d, cp.pct_without as pct_supplier_bills_without_due_date,
         coalesce(cl.pct_owed_to_untracked_suppliers, 0) as pct_owed_to_untracked_suppliers,
         ca.pct_unnamed as pct_bill_entries_unnamed, coalesce(ci.items, 0) as stock_items, coalesce(ci.not_average_cost, 0) as items_not_average_cost
    from public.tally_companies c
    left join span s on s.company_id = c.id left join c_led cl on cl.company_id = c.id left join c_miss ms on ms.company_id = c.id
    left join c_sale cs on cs.company_id = c.id left join c_supp cp on cp.company_id = c.id
    left join c_all ca on ca.company_id = c.id left join c_item ci on ci.company_id = c.id)
select r.*,
  concat_ws(', ', case when r.vouchers is null then 'no vouchers' end,
    case when r.entries_naming_missing_ledgers > 0 then 'missing ledgers' end,
    case when r.ledgers_without_group > 0 then 'ledger groups' end,
    case when r.ledgers_not_matching_tally > 0 then 'balances differ from Tally' end) as all_vitals_blocked_by,
  concat_ws(', ', case when r.opening_party_balances > 0 then 'opening balances' end,
    case when coalesce(r.supplier_bills_180d, 0) = 0 then 'no supplier bills' end,
    case when r.pct_supplier_bills_without_due_date > 10 then 'due dates' end,
    case when r.pct_owed_to_untracked_suppliers > 10 then 'suppliers without bills' end) as cash_blocked_by,
  concat_ws(', ', case when r.opening_party_balances > 0 then 'opening balances' end,
    case when coalesce(r.credit_sales_180d, 0) = 0 then 'no credit sales' end,
    case when r.pct_credit_sales_with_due_date < 90 then 'due dates' end,
    case when r.pct_owed_by_untracked_customers > 10 then 'customers without bills' end) as collections_blocked_by,
  concat_ws(', ', case when r.stock_items = 0 then 'no stock items' end,
    case when r.items_not_average_cost > 0 then 'costing method' end) as stock_and_margin_blocked_by
  from res r order by r.vouchers desc nulls last;
