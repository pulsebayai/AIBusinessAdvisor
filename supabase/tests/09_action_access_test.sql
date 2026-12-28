-- 06a action-rules, plan step 5: reading, tapping and hiding (spec AC-6, AC-7, AC-14, AC-18, AC-19; exact SQL in
-- design/m1-action_rules.sql). Figures are 04a snapshots seeded per case (fixtures/actions/plan_seed.psql: all five rules
-- fire); the plan runs on a FIXED day (Mon 2027-01-04). Reads go through metrics.actions / action_why / action_entries
-- as the app would (role authenticated with a JWT sub), taps through metrics.tap_action.
--   Structure (also on hosted): the seven tables (RLS, one policy, no API-role privilege), the 13 functions (owner,
--   definer, search_path, EXECUTE), enums, foreign keys (the purge path), the cron job.
--   AC-6  each needed figure hidden in turn (value null), a failed area, a Tally sync over 48 h, missing supplier checks,
--         an uncertified rating method: the card keeps its state, has no amount, rating or figures, gives the reason,
--         and "Why?" and entries return nothing; the other cards are unaffected; planning again closes nothing.
--   AC-7  action method revoked / restored at the next read; provisional only for a sample business; certified for all.
--   AC-14 every tap from every state (each in its own subtransaction), repeats, refused inputs, other roles, someone
--         else's and a missing action (same error), undo after the week, and a tap while a second session holds the
--         business lock (55P03 after 3 s, then it works).
--   AC-18 owner and accountant read their own business only; sales staff, non-members, anon and service_role get no
--         rows or 42501.
--   AC-19 consent withdrawn: nothing readable at the next read, no tap; step 3's purge (cdm.purge_link) removes the
--         actions, their events, records, drivers and plan state; the other business keeps its rows.
-- Users (Nexa fixture): owner a…01 (cases 1, 8), accountant a…02 and sales_staff a…03 on case 1, a…04 owns case 2 only.
-- Second session: dblink with the `tally_advisor_dsn_ci` Vault secret, as 07_cdm_concurrency_test.sql; where that
-- secret is absent (a bare local database) the local socket of this server is used, as the superuser.
-- Helpers return text or 'ERROR <sqlstate>', so a missing object fails its own named assertion.
-- Hosted dev (`app.test_target = 'hosted'`): the structure runs there; every case that writes rows skips.
begin;
\ir fixtures/provisional_only.psql
select plan(63);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;
create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.as_role(p_role text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
-- As a signed-in user (p_uid) or anon (p_uid null). Returns the first column or 'ERROR <sqlstate>'.
create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', case when p_uid is null then '{"role": "anon"}' else json_build_object('sub', p_uid, 'role', 'authenticated')::text end, true);
  execute format('set local role %I', case when p_uid is null then 'anon' else 'authenticated' end);
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;
-- Privileges a role holds on a relation, ','-joined; '-' if none; 'missing' if absent.
create function pg_temp.privs(p_role text, p_rel text) returns text language sql stable as $$
  select case when to_regclass(p_rel) is null then 'missing' else
    coalesce((select string_agg(p, ',' order by o) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                                                      'REFERENCES', 'TRIGGER']) with ordinality u(p, o)
               where has_table_privilege(p_role, to_regclass(p_rel), p)), '-') end $$;
-- One function: '<volatility>|<definer|invoker>|<sp ok|sp missing>|<owner>|<PUBLIC|no PUBLIC>|api <API roles with
-- effective EXECUTE, or none>|acl <EXECUTE grantees>'; 'missing' if absent.
create function pg_temp.fn(p_sig text) returns text language sql as $$
  select coalesce((select concat_ws('|', p.provolatile::text, case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end, p.proowner::regrole::text,
      case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0 and a.privilege_type = 'EXECUTE')
           then 'PUBLIC' else 'no PUBLIC' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'),
      'acl ' || coalesce((select string_agg(distinct a.grantee::regrole::text, ',') from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                           where a.privilege_type = 'EXECUTE' and a.grantee <> 0), 'none'))
    from pg_proc p where p.oid = to_regprocedure(p_sig)), 'missing') $$;

-- ============================================================================================================
-- Structure and privileges (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select relrowsecurity::text from pg_class where oid = to_regclass('metrics.' || t)), 'missing'), ' ' order by t)
                       from unnest(array['action', 'action_certification', 'action_driver', 'action_event', 'action_method', 'action_plan_state', 'action_record']) t$$),
  'action:true action_certification:true action_driver:true action_event:true action_method:true action_plan_state:true action_record:true',
  'AC-18: the seven action tables exist with row level security on');
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select string_agg(format('%s %s %s %s %s', policyname, cmd, roles::text, qual, with_check), ';' order by policyname)
                                                               from pg_policies where schemaname = 'metrics' and tablename = t), 'none'), ' | ' order by t)
                       from unnest(array['action', 'action_certification', 'action_driver', 'action_event', 'action_method', 'action_plan_state', 'action_record']) t$$),
  (select string_agg(t || ':metrics_job_all ALL {metrics_job} true true', ' | ' order by t)
     from unnest(array['action', 'action_certification', 'action_driver', 'action_event', 'action_method', 'action_plan_state', 'action_record']) t),
  'AC-18: each of the seven tables has exactly one policy, metrics_job_all (ALL, to metrics_job): none for an API role');
select is(pg_temp.q($$select string_agg(t || ' ' || r || ':' || pg_temp.privs(r, 'metrics.' || t), ', ' order by t, o)
                       from unnest(array['action', 'action_certification', 'action_driver', 'action_event', 'action_method', 'action_plan_state', 'action_record']) t
                      cross join unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) with ordinality u(r, o)$$),
  (select string_agg(t || ' ' || r || ':-', ', ' order by t, o)
     from unnest(array['action', 'action_certification', 'action_driver', 'action_event', 'action_method', 'action_plan_state', 'action_record']) t
    cross join unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) with ordinality u(r, o)),
  'AC-18: anon, authenticated, service_role and authenticator hold no privilege on any of the seven tables');
select is(pg_temp.q($$select string_agg(t || ':' || pg_temp.privs('metrics_job', 'metrics.' || t), ' ' order by t)
                       from unnest(array['action', 'action_certification', 'action_driver', 'action_event', 'action_method', 'action_plan_state', 'action_record']) t$$),
  'action:SELECT,INSERT,UPDATE,DELETE action_certification:SELECT action_driver:SELECT,INSERT,UPDATE,DELETE action_event:SELECT,INSERT,UPDATE,DELETE '
  'action_method:SELECT action_plan_state:SELECT,INSERT,UPDATE,DELETE action_record:SELECT,INSERT,UPDATE,DELETE',
  'the job reads the method and its certifications and writes the other five (no TRUNCATE)');
select is(pg_temp.q($$select string_agg(f || ' ' || pg_temp.fn(f), E'\n' order by f) from unnest(array[
    'metrics.judge_actions(jsonb,jsonb,jsonb)', 'metrics.action_answer(uuid)', 'metrics.calc_drivers(uuid,date,metrics.action_rule,jsonb)',
    'metrics.is_working_day(jsonb,date)', 'metrics.states_seen(text[])', 'metrics.plan_actions(uuid,bigint,date)', 'metrics.run_actions()',
    'metrics.readable_action(uuid)', 'metrics.record_figure_check(uuid,boolean,text)']) f$$),
  'metrics.action_answer(uuid) s|definer|sp ok|postgres|no PUBLIC|api none|acl metrics_job,postgres' || E'\n'
  'metrics.calc_drivers(uuid,date,metrics.action_rule,jsonb) s|definer|sp ok|metrics_job|no PUBLIC|api none|acl metrics_job' || E'\n'
  'metrics.is_working_day(jsonb,date) i|invoker|sp ok|postgres|no PUBLIC|api none|acl metrics_job,postgres' || E'\n'
  'metrics.judge_actions(jsonb,jsonb,jsonb) i|invoker|sp ok|postgres|no PUBLIC|api none|acl postgres' || E'\n'
  'metrics.plan_actions(uuid,bigint,date) v|definer|sp ok|metrics_job|no PUBLIC|api none|acl metrics_job' || E'\n'
  'metrics.readable_action(uuid) s|definer|sp ok|postgres|no PUBLIC|api none|acl postgres' || E'\n'
  'metrics.record_figure_check(uuid,boolean,text) v|definer|sp ok|postgres|no PUBLIC|api none|acl postgres' || E'\n'
  'metrics.run_actions() v|definer|sp ok|metrics_job|no PUBLIC|api none|acl metrics_job,postgres' || E'\n'
  'metrics.states_seen(text[]) i|invoker|sp ok|postgres|no PUBLIC|api none|acl metrics_job,postgres',
  'AC-18: the nine internal functions: empty search_path, no PUBLIC, no API role; the plan and the job run as metrics_job');
select is(pg_temp.q($$select string_agg(f || ' ' || pg_temp.fn(f), E'\n' order by f) from unnest(array[
    'metrics.actions(uuid)', 'metrics.action_why(uuid,integer)', 'metrics.action_entries(uuid,uuid,integer,integer)', 'metrics.tap_action(uuid,text,text)']) f$$),
  'metrics.action_entries(uuid,uuid,integer,integer) s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres' || E'\n'
  'metrics.action_why(uuid,integer) s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres' || E'\n'
  'metrics.actions(uuid) s|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres' || E'\n'
  'metrics.tap_action(uuid,text,text) v|definer|sp ok|postgres|no PUBLIC|api authenticated|acl authenticated,postgres',
  'AC-18: the four app functions: EXECUTE for authenticated only (not anon, service_role); tap_action is the only writer');
select is(pg_temp.q($$select has_schema_privilege('metrics_job', 'metrics', 'CREATE')::text$$), 'false', 'metrics_job has no CREATE on schema metrics after M1');
select is(pg_temp.q($$select concat_ws(' ', 'action_rule {' || array_to_string(enum_range(null::metrics.action_rule)::text[], ',') || '}',
                       'action_state {' || array_to_string(enum_range(null::metrics.action_state)::text[], ',') || '}',
                       'dismiss_reason {' || array_to_string(enum_range(null::metrics.dismiss_reason)::text[], ',') || '}')$$),
  'action_rule {supplier_bills,overdue_collections,unsold_stock,margin_fall,sales_fall} action_state {open,held,done,dismissed,closed} '
  'dismiss_reason {already_handled,figure_looks_wrong,not_relevant}', 'enum labels as M1');
select is(pg_temp.q($$select string_agg(f, '; ' order by f collate "C") from (select format('%s(%s)>%s:%s', c.conrelid::regclass,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n), c.confrelid::regclass, c.confdeltype) f
                     from pg_constraint c join pg_class t on t.oid = c.conrelid
                    where t.relnamespace = 'metrics'::regnamespace and c.contype = 'f' and t.relname like 'action%') s$$),
  'metrics.action(business_id)>app.business:c; metrics.action(link_id)>app.mapping_state:c; metrics.action(method_version)>metrics.action_method:a; '
  'metrics.action_certification(version)>metrics.action_method:a; metrics.action_driver(action_id)>metrics.action:c; '
  'metrics.action_event(action_id)>metrics.action:c; metrics.action_event(actor)>auth.users:n; metrics.action_plan_state(link_id)>app.mapping_state:c; '
  'metrics.action_record(action_id)>metrics.action:c; metrics.action_record(method_version)>metrics.action_method:a',
  'AC-19: actions and plan state cascade from app.mapping_state (step 3''s purge) and app.business; events, records and drivers from the action');
select is(pg_temp.q($$select string_agg(concat_ws('|', jobname, schedule, command, coalesce(to_jsonb(j) ->> 'active', 'no active column')), ' ; ')
                       from cron.job j where jobname like 'aiba-action%'$$),
  (select 'aiba-action-plan|* * * * *|select metrics.run_actions()|' || case when exists (select from information_schema.columns
     where table_schema = 'cron' and table_name = 'job' and column_name = 'active') then 'true' else 'no active column' end),
  'cron: exactly one aiba-action* job, aiba-action-plan, every minute, select metrics.run_actions(), active');
-- No rows needed: the API roles reach no table and no internal function.
select is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.action$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.action_answer('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select metrics.record_figure_check(gen_random_uuid(), true, 'CA-1')::text$$),
    pg_temp.as_user(null, $$select count(*)::text from metrics.actions('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user(null, $$select metrics.tap_action(gen_random_uuid(), 'done')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.action_event$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.actions('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select metrics.tap_action(gen_random_uuid(), 'done')$$),
    pg_temp.as_role('service_role', $$select metrics.run_actions()::text$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-18: authenticated cannot read a table or call internal functions; anon and service_role cannot call the app functions or the job: 42501');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 52);
\else
set local client_min_messages = warning;
\ir fixtures/actions/plan_seed.psql

create function pg_temp.item(p_n int) returns uuid language sql immutable as $$
  select ('17e90000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid $$;
-- Case p_n's unsold stock is one item (6,00,000) with one purchase 200 days before the figures' date: one "Why?" row,
-- one entry. Rows as step 3 and 04a would leave them (cdm item, voucher, stock movement; item-level snapshot).
create function pg_temp.stock_item(p_n int) returns text language plpgsql as $$
declare b uuid := pg_temp.ab(p_n); l uuid := pg_temp.al(p_n); d date; v uuid := ('7c990000-0000-4000-8000-' || lpad(p_n::text, 12, '0'))::uuid;
begin
  select as_of_date into d from metrics.metric_run where id = pg_temp.arun(p_n);
  insert into cdm.item (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, name, base_unit, costing_method, costing_supported)
    values (pg_temp.item(p_n), b, l, 'tally', 'itm-' || p_n, now(), now(), 'Slow Item (test)', 'Nos', 'Avg. Cost', true);
  insert into cdm.voucher (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, voucher_type, base_type,
                           voucher_number, date, amount, is_cancelled, is_optional, posts_ledgers, moves_stock)
    values (v, b, l, 'tally', 'vch-' || p_n, now(), now(), 'Purchase', 'Purchase', 'P-' || p_n, d - 200, 600000, false, false, true, true);
  insert into cdm.stock_movement (id, business_id, link_id, source_system, source_record_id, ingested_at, source_updated_at, voucher_id, line_no,
                                  date, item_name, item_id, movement_kind, quantity, value)
    values (gen_random_uuid(), b, l, 'tally', 'mov-' || p_n, now(), now(), v, 1, d - 200, 'Slow Item (test)', pg_temp.item(p_n), 'purchase', 10, 600000);
  insert into metrics.metric_snapshot (business_id, code, version, as_of_date, subject_kind, subject_id, value, comparison_basis, inputs, sources, source_as_of, run_id)
    select b, s.code, s.version, s.as_of_date, 'item', pg_temp.item(p_n)::text, 600000, 'none', '{}', s.sources, s.source_as_of, s.run_id
      from metrics.metric_snapshot s where s.business_id = b and s.code = 'stock_unsold_90d' and s.subject_kind = 'business';
  return 'ok';
end $$;

-- What the owner (or p_uid) sees through the app functions, one entry per card in rule order:
-- <rule>:<state>:<figure_status>[(<hidden_reason>)]:<amount, or '-' when amount, amount_soon, rating, figures and both
-- dates are all null, or 'LEAK'>:w<"Why?" rows>[:e<entries of the item>, unsold stock only]. 'no rows' if none.
create function pg_temp.view(p_n int, p_uid uuid default 'a0000000-0000-4000-8000-000000000001') returns text language plpgsql as $$
declare j jsonb; b uuid := pg_temp.ab(p_n); i uuid := pg_temp.item(p_n);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select jsonb_agg(to_jsonb(x) || jsonb_build_object('why', (select count(*) from metrics.action_why(x.id)),
                                                     'entries', (select count(*) from metrics.action_entries(x.id, i))))
    into j from metrics.actions(b) x;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce((select string_agg(pg_temp.short(e ->> 'rule') || ':' || (e ->> 'state') || ':' || (e ->> 'figure_status')
                                     || coalesce('(' || (e ->> 'hidden_reason') || ')', '') || ':'
                                     || case when e ->> 'figure_status' = 'ok' then trim_scale((e ->> 'amount')::numeric)::text
                                             when e -> 'amount' = 'null' and e -> 'amount_soon' = 'null' and e -> 'rating' = 'null' and e -> 'figures' = 'null'
                                              and e -> 'as_of_date' = 'null' and e -> 'source_as_of' = 'null' then '-' else 'LEAK' end
                                     || ':w' || (e ->> 'why') || case when e ->> 'rule' = 'unsold_stock' then ':e' || (e ->> 'entries') else '' end,
                                     ' ' order by (e ->> 'rule')::metrics.action_rule)
                     from jsonb_array_elements(j) e), 'no rows');
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.short(p_rule text) returns text language sql immutable as $$
  select case p_rule when 'supplier_bills' then 'sup' when 'overdue_collections' then 'col' when 'unsold_stock' then 'uns'
                     when 'margin_fall' then 'mar' when 'sales_fall' then 'sal' else p_rule end $$;
create function pg_temp.states(p_n int) returns text language sql volatile as $$
  select coalesce(string_agg(pg_temp.short(rule::text) || ':' || state, ' ' order by rule), 'none') from metrics.action where link_id = pg_temp.al(p_n) $$;
create function pg_temp.plan(p_n int, p_day date) returns text language plpgsql as $$
begin
  perform metrics.plan_actions(pg_temp.al(p_n), pg_temp.arun(p_n), p_day);
  return pg_temp.states(p_n);
exception when others then
  return 'ERROR ' || sqlstate;
end $$;
-- A tap by p_uid (default the owner a…01): the new state, or 'ERROR <sqlstate> <message>'.
create function pg_temp.tap(p_id uuid, p_tap text, p_reason text default null, p_uid uuid default 'a0000000-0000-4000-8000-000000000001')
returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := metrics.tap_action(p_id, p_tap, p_reason);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
-- Hides one figure of case p_n (value null: status no_value), reads, plans again on Tue 5 Jan, restores, reads again.
-- Returns '<view while hidden> => <states after planning> => <view restored>'.
create function pg_temp.hide_one(p_n int, p_code text) returns text language plpgsql as $$
declare r text; f record;
begin
  select * into f from pg_temp.act_fig0 where code = p_code;
  perform pg_temp.fig(p_n, p_code, null, null);
  r := pg_temp.view(p_n) || ' => ' || pg_temp.plan(p_n, '2027-01-05');
  perform pg_temp.fig(p_n, p_code, f.value, f.cmp);
  return r || ' => ' || pg_temp.view(p_n);
exception when others then
  return 'ERROR ' || sqlstate;
end $$;

select is(pg_temp.act_seed(1) > 0 and pg_temp.act_seed(2) > 0 and pg_temp.act_seed(8, '{not_sample}') > 0
          and pg_temp.stock_item(1) = 'ok' and pg_temp.stock_item(2) = 'ok', true, 'setup: sample cases 1 and 2, normal case 8; one unsold item each in 1 and 2');
select is(pg_temp.q($$
    update app.membership set user_id = 'a0000000-0000-4000-8000-000000000004' where business_id = 'b9a00000-0000-4000-8000-000000000002';
    insert into app.membership (business_id, user_id, role) values
      ('b9a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'accountant'),
      ('b9a00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003', 'sales_staff')
    returning 'ok'$$), 'ok', 'setup: case 1 has accountant a…02 and sales_staff a…03; case 2 is owned by a…04 only');
select is(pg_temp.plan(1, '2027-01-04') || ' / ' || pg_temp.plan(2, '2027-01-04') || ' / ' || pg_temp.plan(8, '2027-01-04'),
  'sup:open col:open uns:open mar:held sal:held / sup:open col:open uns:open mar:held sal:held / none',
  'setup: cases 1 and 2 planned on Mon 4 Jan 2027; case 8 (provisional method, not a sample) gets no action');

-- ============================================================================================================
-- AC-18: who reads what
-- ============================================================================================================
select is(pg_temp.view(1), 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-18: the owner reads all five cards with amounts; "Why?" has rows (unsold stock: the item) and the item has its entry');
select is(pg_temp.view(1, 'a0000000-0000-4000-8000-000000000002'),
  'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-18: the accountant reads the same');
select is(concat_ws(' | ', pg_temp.view(1, 'a0000000-0000-4000-8000-000000000003'), pg_temp.view(1, 'a0000000-0000-4000-8000-000000000004'),
                    pg_temp.view(2, 'a0000000-0000-4000-8000-000000000001'), pg_temp.view(2, 'a0000000-0000-4000-8000-000000000002')),
  'no rows | no rows | no rows | no rows',
  'AC-18: sales staff, a non-member, and the owner and accountant of case 1 reading case 2 get no cards');
select is(pg_temp.view(2, 'a0000000-0000-4000-8000-000000000004'),
  'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-18: case 2''s own owner reads case 2 (non-vacuity of the row above)');
select is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000003', format('select count(*)::text from metrics.action_why(%L)', pg_temp.aid(1, 'unsold_stock'))),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000003', format('select count(*)::text from metrics.action_entries(%L, %L)', pg_temp.aid(1, 'unsold_stock'), pg_temp.item(1))),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000004', format('select count(*)::text from metrics.action_why(%L)', pg_temp.aid(1, 'unsold_stock'))),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000004', format('select count(*)::text from metrics.action_entries(%L, %L)', pg_temp.aid(1, 'unsold_stock'), pg_temp.item(1))),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format('select count(*)::text from metrics.action_why(%L)', pg_temp.aid(2, 'unsold_stock'))),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format('select count(*)::text from metrics.action_entries(%L, %L)', pg_temp.aid(2, 'unsold_stock'), pg_temp.item(2))),
    pg_temp.as_user(null, format('select count(*)::text from metrics.action_why(%L)', pg_temp.aid(1, 'unsold_stock'))),
    pg_temp.as_user(null, format('select count(*)::text from metrics.action_entries(%L, %L)', pg_temp.aid(1, 'unsold_stock'), pg_temp.item(1))),
    pg_temp.as_role('service_role', format('select count(*)::text from metrics.action_why(%L)', pg_temp.aid(1, 'unsold_stock')))),
  '0 0 0 0 0 0 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-18: "Why?" and entries: sales staff, a non-member and the owner of another business get no rows; anon and service_role 42501');
select is(concat_ws(' ', pg_temp.as_user(null, $$select count(*)::text from metrics.actions('b9a00000-0000-4000-8000-000000000001')$$),
                         pg_temp.as_role('service_role', $$select count(*)::text from metrics.actions('b9a00000-0000-4000-8000-000000000001')$$),
                         pg_temp.as_role('authenticator', $$select count(*)::text from metrics.actions('b9a00000-0000-4000-8000-000000000001')$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501', 'AC-18: anon, service_role and authenticator cannot read the cards of a business that has them');

-- ============================================================================================================
-- AC-6: each needed figure hidden in turn (status no_value); the reading is live, the action stays
-- ============================================================================================================
select is(pg_temp.hide_one(1, h.code),
  h.hidden || ' => sup:open col:open uns:open mar:held sal:held => '
  || 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  format('AC-6: %s hidden: %s; planning again closes nothing; restored, all five read again', h.code, h.what))
  from (values
    (1, 'cash_bank_balance', 'sup:open:hidden(no_value):-:w0 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'supplier bills (cash rating) hidden'),
    (2, 'payables_overdue', 'sup:open:hidden(no_value):-:w0 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'supplier bills hidden'),
    (3, 'payables_due_7d', 'sup:open:hidden(no_value):-:w0 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'supplier bills hidden'),
    (4, 'payables_unmatched', 'sup:open:hidden(no_value):-:w0 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'supplier bills (cash rating) hidden'),
    (5, 'overdue_receivables', 'sup:open:ok:800000:w1 col:open:hidden(no_value):-:w0 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'collections hidden'),
    (6, 'receivables_ageing', 'sup:open:ok:800000:w1 col:open:hidden(no_value):-:w0 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'collections (rating) hidden'),
    (7, 'debtor_days', 'sup:open:ok:800000:w1 col:open:hidden(no_value):-:w0 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'collections (rating) hidden'),
    (8, 'stock_unsold_90d', 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:hidden(no_value):-:w0:e0 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'unsold stock hidden, no entries'),
    (9, 'stock_value', 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:hidden(no_value):-:w0:e0 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'unsold stock (rating) hidden, no entries'),
    (10, 'stock_days', 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:hidden(no_value):-:w0:e0 mar:held:ok:30000:w1 sal:held:ok:100000:w1', 'unsold stock (rating) hidden, no entries'),
    (11, 'gross_margin_pct_90d', 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:hidden(no_value):-:w0 sal:held:hidden(no_value):-:w0', 'margin fall and sales fall hidden'),
    (12, 'net_sales_90d', 'sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:hidden(no_value):-:w0 sal:held:hidden(no_value):-:w0', 'margin fall and sales fall hidden; the bills and stock cards keep firing (the 1% test is left out)'))
    h(o, code, hidden, what)
 order by h.o;

-- Hidden by step 3, by the supplier checks, and by an uncertified rating method.
select is(pg_temp.q($$update app.area_result set passed = false where link_id = 'd9a00000-0000-4000-8000-000000000001' and area = 'bills' returning 'x'$$)
          || ' ' || pg_temp.view(1),
  'x sup:open:hidden(check_failed):-:w0 col:open:hidden(check_failed):-:w0 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-6: the bills area fails its check: supplier bills and collections hidden with the reason; the others read');
select is(pg_temp.plan(1, '2027-01-05') || ' ' || pg_temp.q($$update app.area_result set passed = true where link_id = 'd9a00000-0000-4000-8000-000000000001' returning 'x'$$),
  'sup:open col:open uns:open mar:held sal:held x', 'AC-6: planning while bills are hidden closes nothing (restored after)');
select is(pg_temp.q($$update app.mapping_state set mapped_as_of = now() - interval '49 hours' where link_id = 'd9a00000-0000-4000-8000-000000000001' returning 'x'$$)
          || ' ' || pg_temp.view(1),
  'x sup:open:hidden(too_old):-:w0 col:open:hidden(too_old):-:w0 uns:open:hidden(too_old):-:w0:e0 mar:held:hidden(too_old):-:w0 sal:held:hidden(too_old):-:w0',
  'AC-6: Tally sync over 48 h old: every card hidden at the next read (too_old), no "Why?", no entries');
select is(pg_temp.plan(1, '2027-01-05') || ' ' || pg_temp.q($$update app.mapping_state m set mapped_as_of = r.source_as_of from metrics.metric_run r
                                                                 where m.link_id = 'd9a00000-0000-4000-8000-000000000001' and r.link_id = m.link_id returning 'x'$$)
          || ' ' || pg_temp.view(1),
  'sup:open col:open uns:open mar:held sal:held x sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-6: planning while all is hidden closes nothing; fresh again, all five read');
select is(pg_temp.q($$update metrics.data_gate_status set measures = '{}' where business_id = 'b9a00000-0000-4000-8000-000000000001' and gate = 'G2' returning 'x'$$)
          || ' ' || pg_temp.view(1),
  'x sup:open:hidden(supplier_bills_unknown):-:w0 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-6: supplier checks missing (cash cannot be rated): supplier bills hidden with the rating''s reason, though its figures are readable');
select is(pg_temp.q($$update metrics.data_gate_status set measures = '{"pct_untracked_suppliers": 0, "pct_without_due_date": 0}'
                      where business_id = 'b9a00000-0000-4000-8000-000000000001' and gate = 'G2' returning 'x'$$)
          || ' ' || pg_temp.q($$update metrics.health_certification set revoked_on = approved_on returning 'x'$$) || ' ' || pg_temp.view(1),
  'x x sup:open:hidden(not_certified):-:w0 col:open:hidden(not_certified):-:w0 uns:open:hidden(not_certified):-:w0:e0 mar:held:hidden(not_certified):-:w0 sal:held:ok:100000:w1',
  'AC-6: the rating method revoked: the four cards that follow a rating are hidden; sales fall (no rating) still reads');
select is(pg_temp.q($$update metrics.health_certification set revoked_on = null returning 'x'$$) || ' ' || pg_temp.view(1),
  'x sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-6: rating method restored: all five read');

-- ============================================================================================================
-- AC-7: certification of the card method
-- ============================================================================================================
select is(pg_temp.q($$update metrics.action_certification set revoked_on = approved_on where version = 1 returning 'x'$$) || ' ' || pg_temp.view(1),
  'x sup:open:hidden(not_certified):-:w0 col:open:hidden(not_certified):-:w0 uns:open:hidden(not_certified):-:w0:e0 mar:held:hidden(not_certified):-:w0 sal:held:hidden(not_certified):-:w0',
  'AC-7: the card method revoked: at the next read every card has no amount, rating or figures (not_certified), no "Why?", no entries');
select is(pg_temp.q($$select string_agg(vital::text || ':' || status, ' ' order by vital) from metrics.vital_answer('b9a00000-0000-4000-8000-000000000001')$$),
  'cash:rated margin:rated collections:rated stock:rated', 'AC-7: the ratings themselves are unaffected (only the cards are uncertified)');
select is(pg_temp.plan(1, '2027-01-05') || ' ' || pg_temp.q($$update metrics.action_certification set revoked_on = null where version = 1 returning 'x'$$) || ' ' || pg_temp.view(1),
  'sup:open col:open uns:open mar:held sal:held x sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e1 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-7: planning while uncertified closes nothing; restored, the cards read again at the next read');
-- Case 8 is not a sample: certify its figures and ratings so only the card method's level decides.
select is(pg_temp.q($$
    insert into metrics.metric_certification (code, version, level, approved_by_ref, approved_on)
      select code, version, 'certified', 'CA-1', date '2026-12-25' from metrics.metric_definition where is_current
      on conflict do nothing;
    insert into metrics.health_certification (version, level, approved_by_ref, approved_on) select version, 'certified', 'CA-1', date '2026-12-25'
      from metrics.health_method where is_current on conflict do nothing;
    select string_agg(distinct status, ',') from metrics.vital_answer('b9a00000-0000-4000-8000-000000000008')$$)
          || ' ' || pg_temp.q($$select string_agg(distinct state || '/' || coalesce(hidden_reason, '-'), ',') from metrics.action_answer('b9a00000-0000-4000-8000-000000000008')$$),
  'rated unknown/not_certified', 'AC-7: a normal business with certified figures and ratings: a provisional card method gives no card (not_certified)');
select is(pg_temp.q($$insert into metrics.action_certification (version, level, approved_by_ref, approved_on) values (1, 'certified', 'CA-1', date '2026-12-25') returning 'x'$$)
          || ' ' || pg_temp.plan(8, '2027-01-04') || ' ' || pg_temp.view(8),
  'x sup:open col:open uns:open mar:held sal:held sup:open:ok:800000:w1 col:open:ok:3000000:w1 uns:open:ok:600000:w1:e0 mar:held:ok:30000:w1 sal:held:ok:100000:w1',
  'AC-7: once the method is certified, the normal business is planned and reads its cards (no item rows in case 8: one "other" row, no entries)');

-- ============================================================================================================
-- AC-14: taps. Every state x every tap, each in a subtransaction that is rolled back.
-- ============================================================================================================
-- Puts case 1's unsold stock action into p_state in the current IST week (due today), taps as the owner, and returns
-- '<result>|<state after>|+<events>|<quiet_until - tap day or ->', then rolls the whole thing back.
create function pg_temp.try_tap(p_state text, p_tap text, p_reason text) returns text language plpgsql as $$
declare a uuid := pg_temp.aid(1, 'unsold_stock'); today date := (clock_timestamp() at time zone 'Asia/Kolkata')::date; n0 bigint; r text;
begin
  begin
    update metrics.action set state = p_state::metrics.action_state, week_start = date_trunc('week', today)::date,
           due_on = case when p_state = 'held' then null else today end,
           acted_at = case when p_state in ('done', 'dismissed') then now() end,
           acted_amount = case when p_state in ('done', 'dismissed') then 600000 end,
           dismiss_reason = case when p_state = 'dismissed' then 'not_relevant'::metrics.dismiss_reason end,
           quiet_until = case p_state when 'done' then today + 14 when 'dismissed' then today + 30 end,
           closed_on = case when p_state = 'closed' then today end, close_reason = case when p_state = 'closed' then 'cleared' end
     where id = a;
    select count(*) into n0 from metrics.action_event where action_id = a;
    r := pg_temp.tap(a, p_tap, p_reason);
    r := split_part(r, ' action:', 1) || '|' || (select state::text || coalesce('/' || dismiss_reason::text, '') from metrics.action where id = a)
         || '|+' || ((select count(*) from metrics.action_event where action_id = a) - n0)
         || '|' || coalesce((select (quiet_until - today)::text from metrics.action where id = a), '-');
    raise exception using errcode = 'P0001', message = 'ROLLBACK:' || r;
  exception when others then
    if sqlerrm like 'ROLLBACK:%' then return substr(sqlerrm, 10); end if;
    return 'ERROR ' || sqlstate;
  end;
end $$;
select is(concat_ws(' ; ', pg_temp.try_tap(s.st, 'done', null), pg_temp.try_tap(s.st, 'dismiss', 'already_handled'),
                    pg_temp.try_tap(s.st, 'dismiss', 'not_relevant'), pg_temp.try_tap(s.st, 'dismiss', 'figure_looks_wrong'), pg_temp.try_tap(s.st, 'undo', null)),
  s.want, format('AC-14: from %s: done ; dismiss already handled ; not relevant ; figure looks wrong ; undo', s.st))
  from (values
    (1, 'open', 'done|done|+1|14 ; dismissed|dismissed/already_handled|+1|14 ; dismissed|dismissed/not_relevant|+1|30 ; dismissed|dismissed/figure_looks_wrong|+1|- ; open|open|+0|-'),
    (2, 'held', 'done|done|+1|14 ; dismissed|dismissed/already_handled|+1|14 ; dismissed|dismissed/not_relevant|+1|30 ; dismissed|dismissed/figure_looks_wrong|+1|- ; held|held|+0|-'),
    (3, 'done', 'done|done|+0|14 ; ERROR AIB62|done|+0|14 ; ERROR AIB62|done|+0|14 ; ERROR AIB62|done|+0|14 ; open|open|+1|-'),
    (4, 'dismissed', 'ERROR AIB62|dismissed/not_relevant|+0|30 ; ERROR AIB62|dismissed/not_relevant|+0|30 ; dismissed|dismissed/not_relevant|+0|30 ; ERROR AIB62|dismissed/not_relevant|+0|30 ; open|open|+1|-'),
    (5, 'closed', 'ERROR AIB62|closed|+0|- ; ERROR AIB62|closed|+0|- ; ERROR AIB62|closed|+0|- ; ERROR AIB62|closed|+0|- ; ERROR AIB61|closed|+0|-'))
    s(o, st, want)
 order by s.o;
-- Refused input and refused callers (case 1's collections, open), then a real tap and its repeat.
select is(concat_ws(' ; ', pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'snooze'), pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'dismiss'),
                    pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'done', 'not_relevant'), pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'dismiss', 'bogus'),
                    pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), null), pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'DONE')),
  'ERROR 22023 action: unknown tap ; ERROR 22023 action: unknown tap ; ERROR 22023 action: unknown tap ; ERROR 22023 action: unknown tap ; '
  'ERROR 22023 action: unknown tap ; ERROR 22023 action: unknown tap',
  'AC-14: an unknown tap, a dismiss without a reason, a reason on done, an unknown reason, no tap, a wrong-case tap: refused (22023)');
select is(concat_ws(' ; ', pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'done', null, 'a0000000-0000-4000-8000-000000000002'),
                    pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'done', null, 'a0000000-0000-4000-8000-000000000003'),
                    pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'done', null, 'a0000000-0000-4000-8000-000000000004'),
                    pg_temp.tap(pg_temp.aid(2, 'overdue_collections'), 'done', null, 'a0000000-0000-4000-8000-000000000001'),
                    pg_temp.tap('00000000-0000-4000-8000-0000000000ff', 'done', null, 'a0000000-0000-4000-8000-000000000001'),
                    pg_temp.tap(pg_temp.aid(2, 'overdue_collections'), 'snooze', null, 'a0000000-0000-4000-8000-000000000001')),
  'ERROR 42501 action: not allowed ; ERROR 42501 action: not allowed ; ERROR 42501 action: not allowed ; ERROR 42501 action: not allowed ; '
  'ERROR 42501 action: not allowed ; ERROR 42501 action: not allowed',
  'AC-14: only the owner taps: the accountant, sales staff, a non-member, the owner on someone else''s action, a missing action, and a bad tap on someone else''s action all get the same error');
select is(pg_temp.as_user(null, format('select metrics.tap_action(%L, %L)', pg_temp.aid(1, 'overdue_collections'), 'done'))
          || ' ' || pg_temp.as_role('service_role', format('select metrics.tap_action(%L, %L)', pg_temp.aid(1, 'overdue_collections'), 'done'))
          || ' ' || pg_temp.states(1) || ' events=' || pg_temp.q($$select count(*)::text from metrics.action_event where kind in ('done', 'dismissed', 'undone')$$),
  'ERROR 42501 ERROR 42501 sup:open col:open uns:open mar:held sal:held events=0',
  'AC-14: anon and service_role cannot tap; after every refusal nothing changed and no tap event exists');
select is(pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'done') || ' ' || pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'done') || ' '
          || pg_temp.q($$select string_agg(concat_ws('/', e.kind, trim_scale(e.amount), e.actor, e.due_on, e.on_day = (clock_timestamp() at time zone 'Asia/Kolkata')::date), ' ')
                       from metrics.action_event e join metrics.action a on a.id = e.action_id
                      where a.link_id = 'd9a00000-0000-4000-8000-000000000001' and a.rule = 'overdue_collections' and e.kind = 'done'$$),
  'done done done/3000000/a0000000-0000-4000-8000-000000000001/2027-01-04/t',
  'AC-14/AC-20: the owner''s done, then the same tap again: one event, with the amount, the owner, the due day and today');
select is(pg_temp.tap(pg_temp.aid(1, 'overdue_collections'), 'undo'),
  'ERROR AIB61 action: too late to undo', 'C4: undo of a card that held a place in an earlier week (4 Jan 2027) is too late');
select is(pg_temp.tap(pg_temp.aid(1, 'margin_fall'), 'dismiss', 'not_relevant') || ' ' || pg_temp.tap(pg_temp.aid(1, 'margin_fall'), 'undo')
          || ' ' || pg_temp.q($$select concat_ws('/', state, acted_at, acted_amount, dismiss_reason, quiet_until) from metrics.action
                               where link_id = 'd9a00000-0000-4000-8000-000000000001' and rule = 'margin_fall'$$),
  'dismissed held held', 'C4: a held card (no due day) can be undone: back to held, with no answer left');
select is(pg_temp.q($$select metrics.record_figure_check(id, true, 'CA-1')::text from metrics.action where link_id = 'd9a00000-0000-4000-8000-000000000001' and rule = 'supplier_bills'$$)
          || ' ' || pg_temp.q($$select metrics.record_figure_check(id, true, 'not a ref')::text from metrics.action where link_id = 'd9a00000-0000-4000-8000-000000000001' and rule = 'margin_fall'$$),
  'ERROR 22023 ERROR 22023', 'AC-13/C6: a figure check is refused for a card not dismissed as a wrong figure, and without a valid reference');

-- A tap while another session holds the business (as the planning job does): it gives up after 3 s with 55P03, and
-- works once the lock is released. Case 9's action is inserted directly, so this session holds no lock on case 9.
create function pg_temp.s2(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  if current_setting('t09.as_writer', true) = 'on' then set local role replica_writer; end if;
  select string_agg(t.x, E'\n') into r from replica_dblink.dblink('t09_s2', p_sql) as t(x text);
  reset role;
  return coalesce(r, 'NULL');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.s2_open() returns text language plpgsql as $$
declare dsn text := (select decrypted_secret from vault.decrypted_secrets where name = 'tally_advisor_dsn_ci');
begin
  perform set_config('t09.as_writer', case when dsn is null then 'off' else 'on' end, true);
  dsn := coalesce(dsn, format('host=%s port=%s dbname=%s user=postgres', split_part(current_setting('unix_socket_directories'), ',', 1),
                              current_setting('port'), current_database()));
  if current_setting('t09.as_writer') = 'on' then set local role replica_writer; end if;
  perform replica_dblink.dblink_connect('t09_s2', dsn);
  reset role;
  return 'open';
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
create function pg_temp.s2_close() returns text language plpgsql as $$
begin
  if current_setting('t09.as_writer', true) = 'on' then set local role replica_writer; end if;
  if 't09_s2' = any (coalesce(replica_dblink.dblink_get_connections(), '{}')) then perform replica_dblink.dblink_disconnect('t09_s2'); end if;
  reset role;
  return 'closed';
exception when others then
  reset role;
  return 'ERROR ' || sqlstate;
end $$;
select is(pg_temp.act_seed(9) > 0 and pg_temp.q($$insert into metrics.action (business_id, link_id, rule, state, method_version, first_on, week_start, due_on, cycle)
                                                  values ('b9a00000-0000-4000-8000-000000000009', 'd9a00000-0000-4000-8000-000000000009', 'overdue_collections', 'open', 1,
                                                          (clock_timestamp() at time zone 'Asia/Kolkata')::date, date_trunc('week', clock_timestamp() at time zone 'Asia/Kolkata')::date,
                                                          (clock_timestamp() at time zone 'Asia/Kolkata')::date, 1) returning 'x'$$) = 'x', true,
  'setup: case 9 with one open collections action, inserted without taking its lock');
select is(pg_temp.s2_open() || '|' || pg_temp.s2($$select pg_try_advisory_lock(hashtextextended('aiba.action.b9a00000-0000-4000-8000-000000000009', 0))::text$$),
  'open|true', 'a second session holds case 9''s business lock (the lock plan_actions takes)');
select is(pg_temp.tap(pg_temp.aid(9, 'overdue_collections'), 'done') || '|' || pg_temp.states(9),
  'ERROR 55P03 canceling statement due to lock timeout|col:open',
  'AC-14: a tap while the business is being planned gives up with 55P03 (lock_timeout 3 s) and changes nothing');
select is(pg_temp.s2($$select pg_advisory_unlock(hashtextextended('aiba.action.b9a00000-0000-4000-8000-000000000009', 0))::text$$) || '|' || pg_temp.s2_close()
          || '|' || pg_temp.tap(pg_temp.aid(9, 'overdue_collections'), 'done'),
  'true|closed|done', 'AC-14: once the second session lets go, the same tap works');

-- ============================================================================================================
-- AC-19: consent withdrawn, then step 3's purge
-- ============================================================================================================
select is(pg_temp.q($$update app.source_consent set revoked_at = now() where business_id = 'b9a00000-0000-4000-8000-000000000001' returning 'x'$$)
          || ' ' || pg_temp.view(1) || ' ' || pg_temp.view(1, 'a0000000-0000-4000-8000-000000000002')
          || ' ' || pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format('select count(*)::text from metrics.action_why(%L)', pg_temp.aid(1, 'unsold_stock')))
          || ' ' || pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format('select count(*)::text from metrics.action_entries(%L, %L)', pg_temp.aid(1, 'unsold_stock'), pg_temp.item(1)))
          || ' ' || pg_temp.tap(pg_temp.aid(1, 'unsold_stock'), 'done'),
  'x no rows no rows 0 0 ERROR 42501 action: not allowed',
  'AC-19: consent withdrawn: at the next read owner and accountant get no cards, no "Why?", no entries, and the owner cannot tap');
create function pg_temp.rows_of(p_n int) returns text language sql volatile as $$
  select concat_ws('|', (select count(*) from metrics.action where business_id = pg_temp.ab(p_n)),
    (select count(*) from metrics.action_event e join metrics.action a on a.id = e.action_id where a.business_id = pg_temp.ab(p_n)),
    (select count(*) from metrics.action_record r join metrics.action a on a.id = r.action_id where a.business_id = pg_temp.ab(p_n)),
    (select count(*) from metrics.action_driver d join metrics.action a on a.id = d.action_id where a.business_id = pg_temp.ab(p_n)),
    (select count(*) from metrics.action_plan_state where link_id = pg_temp.al(p_n))) $$;
select is(pg_temp.rows_of(1) || ' ' || pg_temp.rows_of(2), '5|13|5|1|1 5|10|5|1|1',
  'non-vacuity: before the purge case 1 holds 5 actions, 13 events (10 from the plan, 3 taps), 5 records, 1 driver and a plan state; case 2 the same with 10 events');
select is(pg_temp.as_role('replica_writer', $$select cdm.purge_link('d9a00000-0000-4000-8000-000000000001')::text$$) || ' '
          || pg_temp.rows_of(1) || ' ' || pg_temp.rows_of(2),
  '2 0|0|0|0|0 5|10|5|1|1',
  'AC-19: step 3''s purge (as replica_writer) removes case 1''s actions, events, records, drivers and plan state; case 2 keeps all of its own');
\endif

select * from finish();
rollback;
