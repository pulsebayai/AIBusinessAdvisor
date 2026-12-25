-- 07 M1 classic dashboard: one read-only function. No table, no calculation, no change to an existing object.
-- Applies after 05a's M1 and M2 (it reads the health score's two supplier-bill limits).
-- One call, so every figure, month and ageing group on the screen comes from the same moment.
--   part = 'figure': one row per code below, always, with 04a's status and reason (value only when status is 'ok').
--   part = 'month':  item 'YYYY-MM', net sales of the last 6 months, the as-of month first to date. Only while net_sales_mtd is 'ok'.
--   part = 'ageing': item = 04a's ageing group. Only while receivables_ageing is 'ok'.
-- Owner and accountant only; anyone else gets no rows.
create function metrics.classic_dashboard(p_business_id uuid)
returns table (part text, item text, status text, reason text, value numeric, comparison_value numeric, comparison_basis text,
               as_of_date date, source_as_of timestamptz)
language sql stable security definer set jit = off set search_path = '' as $$
  with ok as (select app.is_member(p_business_id, array['owner','accountant']::app.member_role[]) as yes),
  need(code, is_split) as (values
    ('net_sales_mtd', false), ('net_purchases_mtd', false), ('gross_profit_mtd', false), ('gross_margin_pct_mtd', false),
    ('money_in_mtd', false), ('money_out_mtd', false), ('cash_bank_balance', false), ('receivables', false), ('payables', false),
    ('receivables_ageing', false), ('payables_overdue', true), ('payables_due_7d', true), ('payables_no_due_date', true)),
  a as materialized (select m.* from metrics.metric_answer(p_business_id) m
                      where (select ok.yes from ok) and m.code in (select n.code from need n)),
  -- Are supplier due dates complete enough to split payables? Same limits and reasons as the health score's cash rating.
  -- A missing measure or limit counts as unknown, never as fine.
  sup as (select case
      when x.untracked is null or x.nodue is null or x.max_untracked is null or x.max_nodue is null then 'supplier_bills_unknown'
      when x.untracked > x.max_untracked then 'untracked_suppliers'
      when x.nodue > x.max_nodue then 'supplier_due_dates' end as reason
    from (select (select (g.measures ->> 'pct_untracked_suppliers')::numeric from metrics.data_gate_status g
                   where g.business_id = p_business_id and g.gate = 'G2') as untracked,
                 (select (g.measures ->> 'pct_without_due_date')::numeric from metrics.data_gate_status g
                   where g.business_id = p_business_id and g.gate = 'G2') as nodue,
                 (select (h.definition #>> '{limits,untracked_suppliers_max_pct}')::numeric from metrics.health_method h where h.is_current) as max_untracked,
                 (select (h.definition #>> '{limits,no_due_date_max_pct}')::numeric from metrics.health_method h where h.is_current) as max_nodue) x),
  f as (select n.code, a.version, a.value, a.comparison_value, a.comparison_basis, a.as_of_date, a.source_as_of,
               coalesce(n.is_split and a.status = 'ok' and sup.reason is not null, false) as cut,
               coalesce(a.status, 'not_certified') as status, a.reason, sup.reason as sup_reason   -- no current definition: not certified
          from need n cross join sup left join a on a.code = n.code where (select ok.yes from ok)),
  months as (select s.as_of_date as d, s.value from f join metrics.metric_snapshot s
                 on s.business_id = p_business_id and s.code = f.code and s.version = f.version and s.subject_kind = 'business'
              where f.code = 'net_sales_mtd' and f.status = 'ok' and s.value is not null and s.as_of_date <= f.as_of_date
                and s.as_of_date >= (date_trunc('month', f.as_of_date::timestamp) - interval '5 months')::date
                and (s.as_of_date = f.as_of_date or s.as_of_date < date_trunc('month', f.as_of_date::timestamp)::date)),
  ageing as (select s.subject_id as bucket, s.value, f.as_of_date, f.source_as_of from f join metrics.metric_snapshot s
                 on s.business_id = p_business_id and s.code = f.code and s.version = f.version and s.subject_kind = 'bucket'
                and s.as_of_date = f.as_of_date
              where f.code = 'receivables_ageing' and f.status = 'ok')
  select 'figure', f.code, case when f.cut then 'off' else f.status end, case when f.cut then f.sup_reason else f.reason end,
         case when not f.cut then f.value end, case when not f.cut then f.comparison_value end,
         case when not f.cut then f.comparison_basis end, case when not f.cut then f.as_of_date end, case when not f.cut then f.source_as_of end
    from f
  union all
  select 'month', to_char(m.d, 'YYYY-MM'), 'ok', null, m.value, null, null, m.d, null from months m
  union all
  select 'ageing', g.bucket, 'ok', null, g.value, null, null, g.as_of_date, g.source_as_of from ageing g
  order by 1, 2 $$;
revoke execute on function metrics.classic_dashboard(uuid) from public, anon, service_role;
grant execute on function metrics.classic_dashboard(uuid) to authenticated;
