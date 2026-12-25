-- M2b (04a) `…_metrics_calc_stock.sql`: stock, cost of goods sold, margin and stock days; calc_values (every current
-- definition); data gates G1-G4 (spec §Formulas, §Gates, amendment A1, clarifications A2; plan §Interfaces).
-- Stock is valued only by cdm.item_valuation(link, date) (step 3, the one valuation); nothing here computes a cost.
-- Stock without a cost (A1): an item with quantity 0 counts as 0; any other item without a value makes the figure
-- null with reason `no_cost_basis`, at every date used. A null part keeps its reason (A2).
-- Owner metrics_job, security definer, search_path '', enable_nestloop off (see M2a). Same order as M2a.

grant create on schema metrics to metrics_job;

-- Stock and margin metrics: every current code whose areas include `stock`.
-- item_valuation is called once per date needed: D, the day before the 90-day window, the day before the month.
create function metrics.calc_stock(p_link_id uuid, p_at date)
returns table (code text, subject_kind text, subject_id text, value numeric, inputs jsonb)
language plpgsql stable security definer set search_path = '' set enable_nestloop = off as $$
#variable_conflict use_column
declare
  v_books date := metrics.books_start(p_link_id);
  v_mtd date := p_at - (extract(day from p_at)::int - 1);
  v_90 date := p_at - 89;
  bb_mtd boolean; bb_90 boolean;
  w_mtd jsonb; w_90 jsonb;
  o_90 numeric;    -- stock value on the day before the 90-day window (null = no cost basis)
  o_mtd numeric;   -- stock value on the day before the month
begin
  bb_mtd := v_books is null or v_mtd < v_books;
  bb_90 := v_books is null or v_90 < v_books;
  w_mtd := jsonb_build_object('window_start', v_mtd, 'window_end', p_at);
  w_90 := jsonb_build_object('window_start', v_90, 'window_end', p_at);

  if not bb_90 then
    select case when bool_or(coalesce(iv.qty, 1) <> 0 and iv.value is null) then null
                else coalesce(sum(case when iv.qty = 0 then 0 else iv.value end), 0) end
      into o_90 from cdm.item_valuation(p_link_id, v_90 - 1) iv;
  end if;
  if not bb_mtd then
    select case when bool_or(coalesce(iv.qty, 1) <> 0 and iv.value is null) then null
                else coalesce(sum(case when iv.qty = 0 then 0 else iv.value end), 0) end
      into o_mtd from cdm.item_valuation(p_link_id, v_mtd - 1) iv;
  end if;

  return query
  with iv as materialized (
    select z.item_id, z.qty, z.unit_cost, case when z.qty = 0 then 0 else z.value end as val
      from cdm.item_valuation(p_link_id, p_at) z),
  mv as (   -- movements in the 90-day window per item
    select m.item_id,
           coalesce(sum(m.quantity) filter (where m.movement_kind in ('purchase','receipt_note','rejection_in')), 0) as recent_in,
           coalesce(bool_or(m.movement_kind in ('sales','delivery_note')), false) as sold
      from cdm.stock_movement m
     where m.link_id = p_link_id and m.date >= v_90 and m.date <= p_at and m.item_id is not null
     group by m.item_id),
  it as materialized (
    select iv.item_id, iv.qty, iv.unit_cost, iv.val, q.aged_q,
           case when q.aged_q = 0 then 0 else q.aged_q * iv.unit_cost end as aged_amt,
           coalesce(iv.qty > 0 and not coalesce(mv.sold, false), false) as unsold
      from iv left join mv on mv.item_id = iv.item_id
     cross join lateral (select greatest(iv.qty - coalesce(mv.recent_in, 0), 0) as aged_q) q),
  s as (
    select case when bool_or(it.val is null) then null else coalesce(sum(it.val), 0) end as s_d,
           count(*) filter (where it.val is null) as n_nocost,
           -- any item with stock but no cost blanks both, even one that is not itself aged or unsold (A1, A3)
           case when bool_or(it.val is null) then null else coalesce(sum(it.aged_amt), 0) end as aged,
           case when bool_or(it.val is null) then null
                else coalesce(sum(it.val) filter (where it.unsold), 0) end as unsold
      from it),
  ln as (
    select coalesce(sum(x.amount) filter (where x.line_class in ('sales','sales_return') and x.date >= v_mtd), 0) as ns_mtd,
           coalesce(sum(x.amount) filter (where x.line_class in ('sales','sales_return')), 0) as ns_90,
           coalesce(-sum(x.amount) filter (where x.line_class in ('purchase','purchase_return') and x.date >= v_mtd), 0) as np_mtd,
           coalesce(-sum(x.amount) filter (where x.line_class in ('purchase','purchase_return')), 0) as np_90,
           coalesce(-sum(x.amount) filter (where x.line_class = 'direct_expense' and x.date >= v_mtd), 0) as dx_mtd,
           coalesce(-sum(x.amount) filter (where x.line_class = 'direct_expense'), 0) as dx_90,
           coalesce(sum(x.amount) filter (where x.line_class = 'direct_income' and x.date >= v_mtd), 0) as di_mtd,
           coalesce(sum(x.amount) filter (where x.line_class = 'direct_income'), 0) as di_90
      from cdm.voucher_line x
     where x.link_id = p_link_id and x.date >= v_90 and x.date <= p_at
       and x.line_class in ('sales','sales_return','purchase','purchase_return','direct_expense','direct_income')),
  k as (
    select s.*, ln.*,
           o_90 + ln.np_90 + ln.dx_90 - ln.di_90 - s.s_d as c90,
           case when bb_90 then 'before_books' when o_90 is null or s.s_d is null then 'no_cost_basis' end as r90,
           o_mtd + ln.np_mtd + ln.dx_mtd - ln.di_mtd - s.s_d as cmtd,
           case when bb_mtd then 'before_books' when o_mtd is null or s.s_d is null then 'no_cost_basis' end as rmtd
      from s, ln)
  select x.code, 'business'::text, ''::text,
         case when x.reason is null then round(x.raw, x.scale) end,
         x.inp || case when x.reason is null then '{}'::jsonb else jsonb_build_object('reason', x.reason) end
    from k cross join lateral (values
      ('stock_value', 2, k.s_d, case when k.s_d is null then 'no_cost_basis' end,
       case when k.s_d is null then jsonb_build_object('items_without_cost', k.n_nocost) else '{}'::jsonb end),
      ('cogs_90d', 2, k.c90, k.r90,
       w_90 || case when bb_90 then '{}'::jsonb else jsonb_build_object('opening_stock', o_90, 'net_purchases', k.np_90,
         'direct_expense', k.dx_90, 'direct_income', k.di_90, 'closing_stock', k.s_d) end),
      ('cogs_mtd', 2, k.cmtd, k.rmtd,
       w_mtd || case when bb_mtd then '{}'::jsonb else jsonb_build_object('opening_stock', o_mtd, 'net_purchases', k.np_mtd,
         'direct_expense', k.dx_mtd, 'direct_income', k.di_mtd, 'closing_stock', k.s_d) end),
      ('gross_profit_90d', 2, k.ns_90 - k.c90, k.r90,
       w_90 || case when bb_90 then '{}'::jsonb else jsonb_build_object('net_sales', k.ns_90, 'cogs', k.c90) end),
      ('gross_profit_mtd', 2, k.ns_mtd - k.cmtd, k.rmtd,
       w_mtd || case when bb_mtd then '{}'::jsonb else jsonb_build_object('net_sales', k.ns_mtd, 'cogs', k.cmtd) end),
      ('gross_margin_pct_90d', 4, (k.ns_90 - k.c90) / nullif(k.ns_90, 0) * 100,
       coalesce(k.r90, case when k.ns_90 <= 0 then 'zero_divisor' end),
       w_90 || case when bb_90 then '{}'::jsonb else jsonb_build_object('numerator', k.ns_90 - k.c90, 'denominator', k.ns_90) end),
      ('gross_margin_pct_mtd', 4, (k.ns_mtd - k.cmtd) / nullif(k.ns_mtd, 0) * 100,
       coalesce(k.rmtd, case when k.ns_mtd <= 0 then 'zero_divisor' end),
       w_mtd || case when bb_mtd then '{}'::jsonb else jsonb_build_object('numerator', k.ns_mtd - k.cmtd, 'denominator', k.ns_mtd) end),
      ('stock_days', 4, k.s_d / nullif(k.c90, 0) * 90,
       coalesce(k.r90, case when k.c90 <= 0 then 'zero_divisor' end),
       w_90 || case when bb_90 then '{}'::jsonb else jsonb_build_object('numerator', k.s_d, 'denominator', k.c90) end),
      ('stock_over_90d', 2, k.aged,
       case when bb_90 then 'before_books' when k.aged is null then 'no_cost_basis' end, w_90),
      ('stock_unsold_90d', 2, k.unsold,
       case when bb_90 then 'before_books' when k.unsold is null then 'no_cost_basis' end, w_90)
    ) x(code, scale, raw, reason, inp)
  union all
  -- Per item (A2): only a non-zero amount or one without a cost; none while the window is before the books.
  select 'stock_over_90d'::text, 'item'::text, it.item_id::text, round(it.aged_amt, 2),
         jsonb_build_object('quantity', it.aged_q, 'unit_cost', it.unit_cost)
           || case when it.aged_amt is null then jsonb_build_object('reason', 'no_cost_basis') else '{}'::jsonb end
    from it where not bb_90 and (it.aged_amt is null or it.aged_amt <> 0)
  union all
  select 'stock_unsold_90d'::text, 'item'::text, it.item_id::text, round(it.val, 2),
         jsonb_build_object('quantity', it.qty, 'unit_cost', it.unit_cost)
           || case when it.val is null then jsonb_build_object('reason', 'no_cost_basis') else '{}'::jsonb end
    from it where not bb_90 and it.unsold and (it.val is null or it.val <> 0);
end $$;

-- Every metric with a current definition: the union of the three parts, nothing else.
create function metrics.calc_values(p_link_id uuid, p_at date)
returns table (code text, subject_kind text, subject_id text, value numeric, inputs jsonb)
language sql stable security definer set search_path = '' as $$
  select r.code, r.subject_kind, r.subject_id, r.value, r.inputs
    from (select * from metrics.calc_ledger(p_link_id, p_at)
          union all
          select * from metrics.calc_bills(p_link_id, p_at)
          union all
          select * from metrics.calc_stock(p_link_id, p_at)) r
   where exists (select from metrics.metric_definition d where d.code = r.code and d.is_current) $$;

-- Data gates G1-G4 (spec §Gates, A1, A2; reasons in plan order, first match wins). Usability comes only from
-- app.area_status(business, mapped_as_of): age is judged when a figure is read, so a gate never records "too old".
-- Measures are counts and percentages (4 places) only, filled even when a gate does not apply.
create function metrics.calc_gates(p_link_id uuid, p_at date)
returns table (gate metrics.gate, state metrics.gate_state, reason text, measures jsonb)
language plpgsql stable security definer set search_path = '' set enable_nestloop = off as $$
#variable_conflict use_column
declare
  v_business uuid;
  v_as_of timestamptz;
  u_bills boolean; u_cash boolean; u_stock boolean;
  n_credit bigint; n_dated bigint; v_recv numeric; v_untracked numeric;
  n_supp bigint; n_supp_nodue bigint; v_pay numeric; v_pay_untracked numeric;
  n_items bigint; n_neg bigint; v_stock numeric; v_still numeric;
  n_sold bigint; n_sold_cost bigint; v_covered numeric; v_ns numeric;
  s1 metrics.gate_state; r1 text; s2 metrics.gate_state; r2 text;
  s3 metrics.gate_state; r3 text; s4 metrics.gate_state; r4 text;
begin
  select l.business_id into v_business from app.source_link l where l.id = p_link_id;
  select m.mapped_as_of into v_as_of from app.mapping_state m where m.link_id = p_link_id;
  select coalesce(bool_or(a.area = 'bills' and a.status = 'usable'), false),
         coalesce(bool_or(a.area = 'cash_bank' and a.status = 'usable'), false),
         coalesce(bool_or(a.area = 'stock' and a.status = 'usable'), false)
    into u_bills, u_cash, u_stock
    from app.area_status(v_business, v_as_of) a;

  -- G1: credit-sale bills = posting Sales vouchers in the 180 days to D whose party is a bill-wise customer; dated
  -- when at least one New Ref allocation exists and every one of them has a due date.
  select count(*), count(*) filter (where a.n > 0 and a.nodue = 0)
    into n_credit, n_dated
    from cdm.voucher v
    join cdm.ledger g on g.id = v.party_ledger_id and g.link_id = p_link_id
    left join (select x.voucher_id, count(*) as n, count(*) filter (where b.due_date is null) as nodue
                 from cdm.bill_allocation x join cdm.bill b on b.id = x.bill_id and b.link_id = p_link_id
                where x.link_id = p_link_id and x.kind = 'new_ref' and x.date > p_at - 180 and x.date <= p_at
                group by x.voucher_id) a on a.voucher_id = v.id
   where v.link_id = p_link_id and v.posts_ledgers and v.base_type = 'Sales'
     and v.date > p_at - 180 and v.date <= p_at
     and g.account_class = 'customer' and g.is_bill_wise;

  -- Balances at D owed by customers (receivables) and to suppliers (payables), and the part of each without bill-wise
  -- tracking. A balance that could not be read makes the untracked part unknown (null), never 0 (A3).
  select coalesce(-sum(z.b) filter (where z.cls = 'customer' and z.b < 0), 0),
         case when not coalesce(bool_or(z.cls = 'customer' and z.b is null), false)
              then coalesce(-sum(z.b) filter (where z.cls = 'customer' and z.b < 0 and not z.bw), 0) end,
         coalesce(sum(z.b) filter (where z.cls = 'supplier' and z.b > 0), 0),
         case when not coalesce(bool_or(z.cls = 'supplier' and z.b is null), false)
              then coalesce(sum(z.b) filter (where z.cls = 'supplier' and z.b > 0 and not z.bw), 0) end
    into v_recv, v_untracked, v_pay, v_pay_untracked
    from (select g.account_class as cls, g.is_bill_wise as bw, g.opening_balance + coalesce(m.mv, 0) as b
            from cdm.ledger g
            left join (select x.ledger_id, sum(x.amount) as mv from cdm.voucher_line x
                        where x.link_id = p_link_id and x.line_class = 'party' and x.date <= p_at
                        group by x.ledger_id) m on m.ledger_id = g.id
           where g.link_id = p_link_id and g.account_class in ('customer','supplier')) z;

  -- G2: supplier bills = New Ref bills of suppliers dated in the 180 days to D.
  select count(*), count(*) filter (where b.due_date is null)
    into n_supp, n_supp_nodue
    from cdm.bill b join cdm.ledger g on g.id = b.party_ledger_id and g.link_id = p_link_id
   where b.link_id = p_link_id and b.origin = 'new_ref' and g.account_class = 'supplier'
     and b.bill_date > p_at - 180 and b.bill_date <= p_at;

  -- G3 and G4 from one valuation at D. No movement = no stock movement of any kind in the 90 days to D (A2).
  with iv as materialized (select z.item_id, z.qty, z.unit_cost, z.value from cdm.item_valuation(p_link_id, p_at) z),
  moved as (select distinct m.item_id from cdm.stock_movement m
             where m.link_id = p_link_id and m.date > p_at - 90 and m.date <= p_at and m.item_id is not null),
  sold as (select m.item_id, -sum(m.value) as sv from cdm.stock_movement m
            where m.link_id = p_link_id and m.movement_kind = 'sales' and m.date > p_at - 90 and m.date <= p_at
              and m.item_id is not null
            group by m.item_id)
  select (select count(*) from iv),
         (select count(*) from iv where iv.qty < 0),
         (select case when bool_or(coalesce(iv.qty, 1) <> 0 and iv.value is null) then null
                      else coalesce(sum(case when iv.qty = 0 then 0 else iv.value end), 0) end from iv),
         (select coalesce(sum(iv.value), 0) from iv where iv.qty > 0
             and not exists (select from moved where moved.item_id = iv.item_id)),
         (select count(*) from sold),
         (select count(*) from sold join iv on iv.item_id = sold.item_id where iv.unit_cost is not null),
         (select coalesce(sum(sold.sv), 0) from sold join iv on iv.item_id = sold.item_id where iv.unit_cost is not null)
    into n_items, n_neg, v_stock, v_still, n_sold, n_sold_cost, v_covered;

  select coalesce(sum(x.amount), 0) into v_ns
    from cdm.voucher_line x
   where x.link_id = p_link_id and x.line_class in ('sales','sales_return') and x.date > p_at - 90 and x.date <= p_at;

  if n_credit = 0 then s1 := 'not_applicable'; r1 := 'no_credit_sales';
  elsif not u_bills then s1 := 'fail'; r1 := 'bills_not_usable';
  elsif v_untracked is null or v_untracked * 10 > v_recv then s1 := 'fail'; r1 := 'untracked_customers';
  elsif n_dated * 10 < n_credit * 9 then s1 := 'fail'; r1 := 'too_few_due_dates';
  else s1 := 'pass'; r1 := 'ok';
  end if;

  if not u_cash then s2 := 'fail'; r2 := 'cash_bank_not_usable';
  elsif s1 = 'fail' then s2 := 'fail'; r2 := 'bill_check_failed';
  elsif n_supp_nodue * 10 > n_supp then s2 := 'fail'; r2 := 'supplier_due_dates';
  else s2 := 'needs_confirmation'; r2 := 'needs_owner_confirmation';
  end if;

  if n_items = 0 then s3 := 'not_applicable'; r3 := 'no_stock_items';
  elsif not u_stock then s3 := 'fail'; r3 := 'stock_not_usable';
  elsif n_neg > 0 then s3 := 'fail'; r3 := 'negative_stock';
  else s3 := 'pass'; r3 := 'ok';
  end if;

  if n_items = 0 then s4 := 'not_applicable'; r4 := 'no_stock_items';
  elsif v_ns <= 0 then s4 := 'not_applicable'; r4 := 'no_recent_sales';
  elsif v_covered * 5 < v_ns * 4 then s4 := 'fail'; r4 := 'cost_coverage_low';
  else s4 := 'pass'; r4 := 'ok';
  end if;

  return query values
    ('G1'::metrics.gate, s1, r1, jsonb_build_object(
       'credit_sales', n_credit, 'with_due_date', n_dated,
       'pct_with_due_date', case when n_credit > 0 then round(n_dated * 100.0 / n_credit, 4) end,
       'pct_untracked', case when v_untracked is null then null
                             when v_recv > 0 then round(v_untracked * 100 / v_recv, 4) else 0 end)),
    ('G2'::metrics.gate, s2, r2, jsonb_build_object(
       'supplier_bills', n_supp, 'without_due_date', n_supp_nodue,
       'pct_without_due_date', case when n_supp > 0 then round(n_supp_nodue * 100.0 / n_supp, 4) else 0 end,
       'g1_state', s1::text,
       'pct_untracked_suppliers', case when v_pay_untracked is null then null   -- a measure only (05's cash rating)
                                       when v_pay > 0 then round(v_pay_untracked * 100 / v_pay, 4) else 0 end)),
    ('G3'::metrics.gate, s3, r3, jsonb_build_object(
       'items', n_items, 'negative_items', n_neg,
       'pct_no_movement', case when v_stock > 0 then round(v_still * 100 / v_stock, 4) end)),
    ('G4'::metrics.gate, s4, r4, jsonb_build_object(
       'items_sold', n_sold, 'items_with_cost', n_sold_cost,
       'pct_sales_covered', case when v_ns > 0 then round(v_covered * 100 / v_ns, 4) end));
end $$;

revoke execute on function metrics.calc_stock(uuid, date), metrics.calc_values(uuid, date), metrics.calc_gates(uuid, date)
  from public, anon, authenticated, service_role;
alter function metrics.calc_stock(uuid, date) owner to metrics_job;
alter function metrics.calc_values(uuid, date) owner to metrics_job;
alter function metrics.calc_gates(uuid, date) owner to metrics_job;
revoke create on schema metrics from metrics_job;

-- Rollback: supabase/rollbacks/20261225000400_metrics_calc_stock.down.sql, before M2a's.
