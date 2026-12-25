-- M2a (04a) `…_metrics_calc_ledger.sql`: start of books, ledger metrics and bill metrics (spec §Formulas, §Rules,
-- amendment A1, clarifications A2; plan §Interfaces). Reads `cdm` only; writes nothing.
-- Signs: ledger amounts keep Tally's sign (credit +, debit −); every returned value is positive in its plain meaning.
-- Windows (A1): 90d = date > D−90 and <= D; 30d likewise; mtd = 1st of D's month to D. A windowed metric is null with
-- reason `before_books` when its first day is before the start of the books (or there are no posting vouchers).
-- A null value always carries inputs.reason (`zero_divisor`, `before_books`). Rounding only on the returned value:
-- rupees 2 places, days and percent 4; inputs keep the unrounded operands.
-- Plans: the plpgsql calculations run with enable_nestloop = off (as 02's pull). They aggregate a whole link, so hash
-- joins always suit; a link not yet in the planner's statistics (a first mapping, or rows written in the same
-- transaction) is estimated at one row, and the nested loops chosen for that rescanned an index or CTE per row
-- (×20: minutes instead of about 0.2 s).
-- Owner metrics_job, security definer, search_path ''. Order (plan §Interfaces): CREATE on metrics granted → create
-- → revoke EXECUTE from API roles → owner → CREATE revoked.

grant create on schema metrics to metrics_job;

-- Start of books = the earliest posting voucher (cancelled and optional vouchers never post).
create function metrics.books_start(p_link_id uuid) returns date
language sql stable security definer set search_path = '' as $$
  select min(v.date) from cdm.voucher v where v.link_id = p_link_id and v.posts_ledgers $$;

-- Ledger metrics: every current code whose areas include neither `bills` nor `stock` (possible_duplicates included).
-- One scan of the link's voucher lines up to D (materialized); balances = opening + lines dated <= D.
create function metrics.calc_ledger(p_link_id uuid, p_at date)
returns table (code text, subject_kind text, subject_id text, value numeric, inputs jsonb)
language plpgsql stable security definer set search_path = '' set enable_nestloop = off as $$
#variable_conflict use_column
declare
  v_books date := metrics.books_start(p_link_id);
  v_mtd date := p_at - (extract(day from p_at)::int - 1);
  v_30 date := p_at - 29;
  v_90 date := p_at - 89;
  bb_mtd boolean; bb_30 boolean; bb_90 boolean;
  w_mtd jsonb; w_30 jsonb; w_90 jsonb;
  a record;
begin
  bb_mtd := v_books is null or v_mtd < v_books;
  bb_30 := v_books is null or v_30 < v_books;
  bb_90 := v_books is null or v_90 < v_books;
  w_mtd := jsonb_build_object('window_start', v_mtd, 'window_end', p_at);
  w_30 := jsonb_build_object('window_start', v_30, 'window_end', p_at);
  w_90 := jsonb_build_object('window_start', v_90, 'window_end', p_at);

  with l as materialized (
    select x.amount, x.date, x.line_class, x.is_own_transfer, x.ledger_id, x.voucher_id
      from cdm.voucher_line x where x.link_id = p_link_id and x.date <= p_at),
  t as (
    select coalesce(sum(l.amount) filter (where l.line_class in ('sales','sales_return') and l.date >= v_mtd), 0) as ns_mtd,
           coalesce(sum(l.amount) filter (where l.line_class in ('sales','sales_return') and l.date >= v_90), 0) as ns_90,
           coalesce(-sum(l.amount) filter (where l.line_class in ('purchase','purchase_return') and l.date >= v_mtd), 0) as np_mtd,
           coalesce(-sum(l.amount) filter (where l.line_class in ('purchase','purchase_return') and l.date >= v_90), 0) as np_90,
           coalesce(-sum(l.amount) filter (where l.line_class = 'bank_cash' and not l.is_own_transfer and l.amount < 0
                                             and l.date >= v_mtd), 0) as mi_mtd,
           coalesce(-sum(l.amount) filter (where l.line_class = 'bank_cash' and not l.is_own_transfer and l.amount < 0
                                             and l.date >= v_30), 0) as mi_30,
           coalesce(sum(l.amount) filter (where l.line_class = 'bank_cash' and not l.is_own_transfer and l.amount > 0
                                            and l.date >= v_mtd), 0) as mo_mtd,
           coalesce(sum(l.amount) filter (where l.line_class = 'bank_cash' and not l.is_own_transfer and l.amount > 0
                                            and l.date >= v_30), 0) as mo_30,
           coalesce(-sum(l.amount) filter (where l.line_class = 'indirect_expense' and l.date >= v_mtd), 0) as ex_mtd
      from l),
  bal as (
    select g.account_class as cls, g.opening_balance + coalesce(m.mv, 0) as b
      from cdm.ledger g
      left join (select l.ledger_id, sum(l.amount) as mv from l group by l.ledger_id) m on m.ledger_id = g.id
     where g.link_id = p_link_id and g.account_class in ('customer','supplier','cash','bank','bank_od')),
  bt as (
    select coalesce(-sum(bal.b) filter (where bal.cls = 'customer' and bal.b < 0), 0) as recv,
           coalesce(sum(bal.b) filter (where bal.cls = 'customer' and bal.b > 0), 0) as cust_adv,
           coalesce(sum(bal.b) filter (where bal.cls = 'supplier' and bal.b > 0), 0) as pay,
           coalesce(-sum(bal.b) filter (where bal.cls = 'supplier' and bal.b < 0), 0) as supp_adv,
           coalesce(-sum(bal.b) filter (where bal.cls in ('cash','bank','bank_od')), 0) as cash_bank
      from bal),
  ex as (
    select coalesce(jsonb_object_agg(s.ledger_id::text, s.amt), '{}'::jsonb) as ex_by
      from (select l.ledger_id, -sum(l.amount) as amt from l
             where l.line_class = 'indirect_expense' and l.date >= v_mtd and l.ledger_id is not null
             group by l.ledger_id having sum(l.amount) <> 0) s),
  -- 90-day lines per voucher party and base type: sales including GST, customer and supplier concentration.
  vp as (
    select v.party_ledger_id as pid, v.base_type as bt,
           sum(l.amount) filter (where l.line_class in ('sales','sales_return')) as ns,
           -sum(l.amount) filter (where l.line_class in ('purchase','purchase_return')) as np,
           -sum(l.amount) filter (where l.line_class in ('party','bank_cash')) as gross
      from l join cdm.voucher v on v.id = l.voucher_id and v.link_id = p_link_id
     where l.date >= v_90
     group by v.party_ledger_id, v.base_type),
  pt as (
    select vp.pid, g.account_class as cls, sum(vp.ns) as ns, sum(vp.np) as np
      from vp join cdm.ledger g on g.id = vp.pid and g.link_id = p_link_id
     where g.account_class in ('customer','supplier')
     group by vp.pid, g.account_class),
  c as (
    select coalesce(sum(vp.gross) filter (where vp.bt in ('Sales','Credit Note')), 0) as sales_gst from vp),
  tp as (
    select coalesce((select sum(z.ns) from (select pt.ns from pt where pt.cls = 'customer' and pt.ns is not null
                                               order by pt.ns desc limit 3) z), 0) as top3,
           coalesce((select max(pt.np) from pt where pt.cls = 'supplier'), 0) as top_s),
  dup as (
    select count(*) as n from (
      select 1 from cdm.voucher v
       where v.link_id = p_link_id and v.posts_ledgers and v.date <= p_at and v.amount is not null
       group by v.base_type, coalesce(v.party_ledger_id::text, v.party_ledger_name, ''), v.date, v.amount
      having count(*) > 1) z)
  select t.*, bt.*, ex.*, c.*, tp.*, dup.* into a from t, bt, ex, c, tp, dup;

  -- Business rows: (code, scale, raw value, reason, inputs). value = round(raw, scale) when there is no reason.
  return query
  select x.code, 'business'::text, ''::text,
         case when x.reason is null then round(x.raw, x.scale) end,
         x.inp || case when x.reason is null then '{}'::jsonb else jsonb_build_object('reason', x.reason) end
    from (values
      ('net_sales_mtd', 2, a.ns_mtd, case when bb_mtd then 'before_books' end, w_mtd),
      ('net_sales_90d', 2, a.ns_90, case when bb_90 then 'before_books' end, w_90),
      ('net_purchases_mtd', 2, a.np_mtd, case when bb_mtd then 'before_books' end, w_mtd),
      ('net_purchases_90d', 2, a.np_90, case when bb_90 then 'before_books' end, w_90),
      ('money_in_mtd', 2, a.mi_mtd, case when bb_mtd then 'before_books' end, w_mtd),
      ('money_in_30d', 2, a.mi_30, case when bb_30 then 'before_books' end, w_30),
      ('money_out_mtd', 2, a.mo_mtd, case when bb_mtd then 'before_books' end, w_mtd),
      ('money_out_30d', 2, a.mo_30, case when bb_30 then 'before_books' end, w_30),
      ('expenses_mtd', 2, a.ex_mtd, case when bb_mtd then 'before_books' end, w_mtd),
      ('cash_bank_balance', 2, a.cash_bank, null, '{}'::jsonb),
      ('receivables', 2, a.recv, null, '{}'::jsonb),
      ('customer_advances', 2, a.cust_adv, null, '{}'::jsonb),
      ('payables', 2, a.pay, null, '{}'::jsonb),
      ('supplier_advances', 2, a.supp_adv, null, '{}'::jsonb),
      ('possible_duplicates', 0, a.n::numeric, null, '{}'::jsonb)
    ) x(code, scale, raw, reason, inp)
  union all
  -- Ratios: numerator ÷ denominator × factor; a zero or negative divisor gives null with zero_divisor.
  select r.code, 'business'::text, ''::text,
         case when not r.bb and r.den > 0 then round(r.num / r.den * r.f, 4) end,
         r.w || case when r.bb then jsonb_build_object('reason', 'before_books')
                     when r.den > 0 then jsonb_build_object('numerator', r.num, 'denominator', r.den)
                     else jsonb_build_object('numerator', r.num, 'denominator', r.den, 'reason', 'zero_divisor') end
    from (values
      ('debtor_days', a.recv, a.sales_gst, 90::numeric, bb_90, w_90),
      ('top3_customer_share_pct', a.top3, a.ns_90, 100::numeric, bb_90, w_90),
      ('top_supplier_share_pct', a.top_s, a.np_90, 100::numeric, bb_90, w_90)
    ) r(code, num, den, f, bb, w)
  union all
  -- expenses_mtd per indirect expense ledger with a non-zero amount (A2).
  select 'expenses_mtd'::text, 'ledger'::text, e.key, round(e.value::text::numeric, 2), w_mtd
    from jsonb_each(a.ex_by) e
   where not bb_mtd;
end $$;

-- Bill metrics: every current code whose areas include `bills` (and not `stock`).
-- A bill is open at D by the sum of its allocations dated <= D, and only in the owed direction: customer bills
-- owed are negative (debit), supplier bills owed positive (credit), so an advance is never an open bill.
create function metrics.calc_bills(p_link_id uuid, p_at date)
returns table (code text, subject_kind text, subject_id text, value numeric, inputs jsonb)
language plpgsql stable security definer set search_path = '' set enable_nestloop = off as $$
#variable_conflict use_column
declare
  v_books date := metrics.books_start(p_link_id);
  v_90 date := p_at - 89;
  bb_90 boolean;
  w_90 jsonb;
begin
  bb_90 := v_books is null or v_90 < v_books;
  w_90 := jsonb_build_object('window_start', v_90, 'window_end', p_at);

  return query
  with al as materialized (
    select x.id, x.bill_id, x.party_ledger_id, x.kind, x.date, x.amount, x.alloc_no
      from cdm.bill_allocation x where x.link_id = p_link_id and x.date <= p_at),
  pc as materialized (   -- the link's customer and supplier ledgers
    select g.id, g.account_class as cls from cdm.ledger g
     where g.link_id = p_link_id and g.account_class in ('customer','supplier')),
  ob as materialized (   -- bills open at D in the owed direction
    select b.id, b.party_ledger_id as pid, pc.cls, b.bill_date, b.due_date, o.owed
      from (select al.bill_id, sum(al.amount) as s from al where al.bill_id is not null group by al.bill_id) s
      join cdm.bill b on b.id = s.bill_id and b.link_id = p_link_id
      join pc on pc.id = b.party_ledger_id
     cross join lateral (select case when pc.cls = 'customer' then -s.s else s.s end as owed) o
     where o.owed > 0),
  tot as (
    select coalesce(sum(ob.owed) filter (where ob.cls = 'customer'), 0) as recv_bills,
           coalesce(sum(ob.owed) filter (where ob.cls = 'customer' and ob.due_date < p_at), 0) as overdue,
           coalesce(sum(ob.owed) filter (where ob.cls = 'supplier' and ob.due_date < p_at), 0) as pay_overdue,
           coalesce(sum(ob.owed) filter (where ob.cls = 'supplier' and ob.due_date between p_at and p_at + 6), 0) as pay_7d,
           coalesce(sum(ob.owed) filter (where ob.cls = 'supplier' and ob.due_date is null), 0) as pay_nodue
      from ob),
  unm as (   -- supplier on-account amounts netted per supplier; only suppliers net paid ahead count (A1)
    select coalesce(sum(-z.s) filter (where z.s < 0), 0) as unmatched
      from (select al.party_ledger_id, sum(al.amount) as s from al
              join pc on pc.id = al.party_ledger_id and pc.cls = 'supplier'
             where al.kind = 'on_account' group by al.party_ledger_id) z),
  -- days_to_pay parts: (a) settlements in 90d on customer New Ref bills, (b) customer bills overdue at D.
  -- A settlement counts only as far as it reduces the bill (A3): what the bill was charged up to D, less the credits
  -- before it (by date, then allocation order). A receipt dated before its bill still counts, with 0 days.
  st as (
    select al.bill_id, al.kind, al.date, al.amount,
           sum(case when al.amount < 0 then -al.amount else 0 end) over (partition by al.bill_id) as charged,
           sum(case when al.amount > 0 then al.amount else 0 end)
             over (partition by al.bill_id order by al.date, al.alloc_no, al.id rows unbounded preceding) as credited
      from al where al.bill_id is not null),
  dp as (
    select b.party_ledger_id as pid, r.amt, greatest(st.date - b.bill_date, 0)::numeric as days
      from st join cdm.bill b on b.id = st.bill_id and b.link_id = p_link_id
      join pc on pc.id = b.party_ledger_id and pc.cls = 'customer'
     cross join lateral (select least(st.amount, st.charged - (st.credited - st.amount)) as amt) r
     where st.kind = 'agst_ref' and st.amount > 0 and r.amt > 0 and st.date >= v_90
       and b.origin = 'new_ref' and b.bill_date is not null
    union all
    select ob.pid, ob.owed, (p_at - ob.bill_date)::numeric
      from ob where ob.cls = 'customer' and ob.due_date < p_at and ob.bill_date is not null),
  dpp as (
    select dp.pid, sum(dp.amt * dp.days) as num, sum(dp.amt) as den from dp group by dp.pid),
  dpt as (
    select coalesce(sum(dpp.num), 0) as num, coalesce(sum(dpp.den), 0) as den from dpp),
  bk(bucket, ord) as (
    values ('not_due', 1), ('d1_30', 2), ('d31_60', 3), ('d61_90', 4), ('d90_plus', 5), ('no_due_date', 6)),
  ag as (
    select case when ob.due_date is null then 'no_due_date'
                when p_at - ob.due_date <= 0 then 'not_due'
                when p_at - ob.due_date <= 30 then 'd1_30'
                when p_at - ob.due_date <= 60 then 'd31_60'
                when p_at - ob.due_date <= 90 then 'd61_90'
                else 'd90_plus' end as bucket, sum(ob.owed) as amt
      from ob where ob.cls = 'customer' group by 1)
  select x.code, 'business'::text, ''::text, round(x.raw, 2), '{}'::jsonb
    from tot cross join unm
    cross join lateral (values
      ('overdue_receivables', tot.overdue),
      ('receivables_ageing', tot.recv_bills),
      ('payables_overdue', tot.pay_overdue),
      ('payables_due_7d', tot.pay_7d),
      ('payables_no_due_date', tot.pay_nodue),
      ('payables_unmatched', unm.unmatched)) x(code, raw)
  union all
  select 'receivables_ageing'::text, 'bucket'::text, bk.bucket, round(coalesce(ag.amt, 0), 2), '{}'::jsonb
    from bk left join ag on ag.bucket = bk.bucket
  union all
  select 'overdue_receivables'::text, 'party'::text, ob.pid::text, round(sum(ob.owed), 2), '{}'::jsonb
    from ob where ob.cls = 'customer' and ob.due_date < p_at group by ob.pid having sum(ob.owed) <> 0
  union all
  select 'payables_overdue'::text, 'party'::text, ob.pid::text, round(sum(ob.owed), 2), '{}'::jsonb
    from ob where ob.cls = 'supplier' and ob.due_date < p_at group by ob.pid having sum(ob.owed) <> 0
  union all
  select 'days_to_pay'::text, 'business'::text, ''::text,
         case when not bb_90 and dpt.den > 0 then round(dpt.num / dpt.den, 4) end,
         w_90 || case when bb_90 then jsonb_build_object('reason', 'before_books')
                      when dpt.den > 0 then jsonb_build_object('numerator', dpt.num, 'denominator', dpt.den)
                      else jsonb_build_object('numerator', dpt.num, 'denominator', dpt.den, 'reason', 'zero_divisor') end
    from dpt
  union all
  select 'days_to_pay'::text, 'party'::text, dpp.pid::text, round(dpp.num / dpp.den, 4),
         w_90 || jsonb_build_object('numerator', dpp.num, 'denominator', dpp.den)
    from dpp where not bb_90 and dpp.den > 0;
end $$;

revoke execute on function metrics.books_start(uuid), metrics.calc_ledger(uuid, date), metrics.calc_bills(uuid, date)
  from public, anon, authenticated, service_role;
alter function metrics.books_start(uuid) owner to metrics_job;
alter function metrics.calc_ledger(uuid, date) owner to metrics_job;
alter function metrics.calc_bills(uuid, date) owner to metrics_job;
revoke create on schema metrics from metrics_job;

-- Rollback: supabase/rollbacks/20261225000300_metrics_calc_ledger.down.sql, after M2b's.
