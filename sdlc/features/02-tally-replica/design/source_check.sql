-- Read-only check of the Tally sync database (feature 02, before the spec).
-- Paste into the Supabase SQL editor of the Tally sync project and run.
-- It is a single SELECT, so it changes nothing, and returns one row: counts, dates, field, index and function names,
-- and the first 8 characters of company ids. No company, party or item names, and no amounts.
with
ledgers as (
  select m.company_id, m.name, m.synced_at,
         m.data ? 'CLOSINGBALANCE' as has_closing,
         case jsonb_typeof(m.data -> 'CLOSINGBALANCE') when 'object' then m.data -> 'CLOSINGBALANCE' ->> '#text'
              else m.data ->> 'CLOSINGBALANCE' end as closing_txt,
         case jsonb_typeof(m.data -> 'OPENINGBALANCE') when 'object' then m.data -> 'OPENINGBALANCE' ->> '#text'
              else m.data ->> 'OPENINGBALANCE' end as opening_txt
  from public.tally_masters m
  where m.master_type = 'ledger' and not m.is_deleted
),
movement as (
  select e.company_id, e.ledger_name, sum(e.amount) as moved
  from public.tally_voucher_ledger_entries e
  join public.tally_vouchers v on v.id = e.voucher_id
  where not v.is_deleted and not v.is_cancelled and not v.is_optional
  group by 1, 2
),
closing as (
  select l.company_id,
         count(*) as ledgers,
         count(*) filter (where l.has_closing) as with_closing,
         count(*) filter (where l.closing_txt ~ '^-?[0-9]+(\.[0-9]+)?$') as closing_numeric,
         count(*) filter (where case when l.closing_txt ~ '^-?[0-9]+(\.[0-9]+)?$'
             and coalesce(nullif(l.opening_txt, ''), '0') ~ '^-?[0-9]+(\.[0-9]+)?$'
           then abs(coalesce(nullif(l.opening_txt, ''), '0')::numeric + coalesce(mv.moved, 0) - l.closing_txt::numeric) < 0.01
           else false end) as closing_equals_opening_plus_vouchers,
         max(l.synced_at) as newest_ledger_sync
  from ledgers l
  left join movement mv on mv.company_id = l.company_id and mv.ledger_name = l.name
  group by 1
),
deletes as (
  select v.company_id,
         count(*) as deleted_vouchers,
         count(*) filter (where d.detected_at is null) as without_delete_event,
         count(*) filter (where v.synced_at < d.detected_at - interval '1 second') as synced_at_not_bumped
  from public.tally_vouchers v
  left join lateral (select max(ev.detected_at) as detected_at from public.tally_voucher_events ev
                     where ev.voucher_id = v.id and ev.event = 'deleted') d on true
  where v.is_deleted
  group by 1
),
runs as (
  select r.*, r.started_at - lag(r.started_at) over (partition by r.company_id order by r.started_at) as gap
  from public.sync_runs r
  where r.started_at > now() - interval '30 days'
),
sync as (
  select company_id,
         count(*) as runs_30d,
         count(*) filter (where status = 'failed') as failed,
         count(*) filter (where status = 'running' and started_at < now() - interval '1 hour') as stuck,
         round((percentile_cont(0.5) within group (order by extract(epoch from gap)) / 60)::numeric, 1) as median_gap_min,
         round((percentile_cont(0.95) within group (order by extract(epoch from finished_at - started_at)))::numeric, 1) as p95_duration_s,
         max(finished_at) filter (where status = 'success') as last_success
  from runs group by 1
),
bill_keys as (
  select k.key, count(*) as uses
  from public.tally_voucher_ledger_entries e
  cross join lateral jsonb_array_elements(case jsonb_typeof(e.bill_allocations)
    when 'array' then e.bill_allocations when 'object' then jsonb_build_array(e.bill_allocations) else '[]'::jsonb end) b(v)
  cross join lateral jsonb_object_keys(case when jsonb_typeof(b.v) = 'object' then b.v else '{}'::jsonb end) k(key)
  group by 1
)
select jsonb_pretty(jsonb_build_object(
  'duplicate_ledger_line_numbers', (select count(*) from (select 1 from public.tally_voucher_ledger_entries
      group by voucher_id, line_no having count(*) > 1) x),
  'duplicate_inventory_line_numbers', (select count(*) from (select 1 from public.tally_voucher_inventory_entries
      group by voucher_id, line_no having count(*) > 1) x),
  'bill_allocation_keys', (select jsonb_object_agg(key, uses) from bill_keys),
  'line_table_indexes', (select jsonb_agg(indexdef order by indexname) from pg_indexes where schemaname = 'public'
      and tablename in ('tally_voucher_ledger_entries', 'tally_voucher_inventory_entries')),
  'functions_any_login_can_run_with_owner_rights', (select jsonb_agg(p.proname order by p.proname) from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.prosecdef and p.prorettype <> 'trigger'::regtype
      and exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                  where a.grantee = 0 and a.privilege_type = 'EXECUTE')),
  'companies', (select jsonb_agg(jsonb_build_object(
         'company', left(c.id::text, 8),
         'closing', to_jsonb(cl) - 'company_id',
         'deletes', to_jsonb(d) - 'company_id',
         'sync', to_jsonb(s) - 'company_id',
         'newest_voucher_sync', (select max(synced_at) from public.tally_vouchers v where v.company_id = c.id)
       ) order by c.id)
from public.tally_companies c
left join closing cl on cl.company_id = c.id
left join deletes d on d.company_id = c.id
left join sync s on s.company_id = c.id)
)) as result;
