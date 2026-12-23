-- 01b AC-17 / D5 perf dataset "D5-v1": 1,000 businesses / 5,000 users / 1 user with 20 memberships.
-- Tester-owned (fixtures/**). Synthetic only: `.test` emails, generated names, no GSTIN/PAN/phone.
-- NEVER run on its own: it is included (`\ir`) by tests/hosted/perf/today_header_p95.sql inside
-- one transaction that ends in `rollback`, so nothing persists on dev. The guard below refuses
-- to run outside that transaction (marker `perf.in_txn`).
-- Shape:
--   businesses  b1000000-0000-4000-8000-<12-digit n>, n = 1..1000, "Perf Business <n> (test)"
--   users       c1000000-0000-4000-8000-<12-digit n>, n = 1..5000, perf-<n>@nexa.test
--   memberships user n → business ceil(n / 5) (5 members per business; owner for n % 5 = 1,
--               else accountant/sales_staff), plus perf-multi@nexa.test
--               (c1000000-0000-4000-8000-999999999999) → businesses 1..20 as owner.
-- The Nexa fixture (owner@nexa.test → Nexa only) is untouched, so owner@ stays a 1-business user.
-- 02 D4 (spec "Decisions for Raja", additive): every scaled business also gets one active Tally link
--   (e1000000-0000-4000-8000-<n>, synthetic source company f1000000-0000-4000-8000-<n>) and, for n % 10 <> 0, a
--   replica_state row whose status cycles by n % 4: 0 trusted < 20 min (fresh), 1 trusted 1 h ago (stale),
--   2 untrusted (being_checked), 3 failed after an old trusted pull (stale); n % 10 = 0 has no state
--   (not_synced). So today_header's link/state lookup has rows to read for both timed users.

-- Guard: the caller sets the transaction-local marker `perf.in_txn = on` right after `begin`.
-- Outside that transaction (autocommit, or this file run alone) the marker is unset → refuse.
do $$
begin
  if coalesce(current_setting('perf.in_txn', true), '') <> 'on' then
    raise exception 'scale.sql: run only inside the rolled-back transaction of today_header_p95.sql';
  end if;
end $$;

insert into app.business (id, name, sector, business_type, state_code, created_at, updated_at)
select ('b1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       'Perf Business ' || lpad(n::text, 4, '0') || ' (test)',
       'electronics', (array['distributor', 'retailer', 'distributor_retailer'])[1 + n % 3]::app.business_type,
       (array['KA', 'MH', 'TN', 'DL', 'GJ'])[1 + n % 5],
       '2026-03-01 10:00:00+05:30'::timestamptz + make_interval(mins => n),
       '2026-03-01 10:00:00+05:30'::timestamptz + make_interval(mins => n)
from generate_series(1, 1000) as n;

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  confirmation_token, recovery_token, email_change_token_new, email_change,
  email_change_token_current, phone_change, phone_change_token, reauthentication_token,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
select '00000000-0000-0000-0000-000000000000'::uuid, u.id, 'authenticated', 'authenticated',
       u.email, '', '2026-03-01 09:00:00+05:30'::timestamptz,
       '', '', '', '', '', '', '', '',
       '{"provider": "email", "providers": ["email"]}'::jsonb, '{}'::jsonb,
       '2026-03-01 09:00:00+05:30'::timestamptz, '2026-03-01 09:00:00+05:30'::timestamptz
from (
  select ('c1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid as id,
         'perf-' || n || '@nexa.test' as email
  from generate_series(1, 5000) as n
  union all
  select 'c1000000-0000-4000-8000-999999999999'::uuid, 'perf-multi@nexa.test'
) as u;

insert into app.membership (business_id, user_id, role, created_at)
select ('b1000000-0000-4000-8000-' || lpad(((n + 4) / 5)::text, 12, '0'))::uuid,
       ('c1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       (case when n % 5 = 1 then 'owner' when n % 2 = 0 then 'accountant' else 'sales_staff' end)::app.member_role,
       '2026-03-01 10:30:00+05:30'::timestamptz
from generate_series(1, 5000) as n;

insert into app.membership (business_id, user_id, role, created_at)
select ('b1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       'c1000000-0000-4000-8000-999999999999'::uuid, 'owner', '2026-03-01 11:00:00+05:30'::timestamptz
from generate_series(1, 20) as n;

-- 02 D4: links + replica state for the scaled businesses (see the header).
insert into app.source_link (id, business_id, source_system, source_company_id, sector, linked_at)
select ('e1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('b1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'tally',
       ('f1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'electronics',
       '2026-03-01 12:00:00+05:30'::timestamptz
from generate_series(1, 1000) as n;

insert into app.replica_state (link_id, business_id, last_run_id, last_attempt_at, last_status, source_last_sync_at,
                               last_trusted_at, trusted_as_of)
select ('e1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
       ('b1000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, n,
       now() - interval '2 minutes',
       (case n % 4 when 2 then 'untrusted' when 3 then 'failed' else 'trusted' end)::app.replica_status,
       now() - interval '1 day',
       case n % 4 when 0 then now() - interval '2 minutes' when 1 then now() - interval '1 hour'
                  else now() - interval '3 hours' end,
       now() - interval '1 day'
from generate_series(1, 1000) as n
where n % 10 <> 0;
