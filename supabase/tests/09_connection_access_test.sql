-- 04b plan step 2 (AC-2, AC-3, AC-10): who may do what, and that a published wording cannot change.
-- Everything here runs in a rolled-back transaction; on hosted dev only the structure checks run.
begin;
select plan(18);

create function pg_temp.as(p_role text, p_user text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', case when p_user is null then '' else json_build_object('sub', p_user, 'role', p_role, 'amr', json_build_array(json_build_object('method', 'otp', 'timestamp', floor(extract(epoch from clock_timestamp())))))::text end, true);
  execute format('set local role %I', p_role);
  execute p_sql into r;
  reset role;
  return coalesce(r, 'none');
exception when others then
  reset role;
  return 'ERROR ' || sqlstate || case when sqlstate like 'AIB%' then ' ' || sqlerrm else '' end;
end $$;

-- ---- Structure -------------------------------------------------------------------------------------------------------
select is((select string_agg(format('%s %s %s', p.oid::regprocedure, r.rolname,
              (select coalesce(string_agg(x, ',' order by x), 'none') from unnest(array['anon', 'authenticated', 'service_role']) x
                where has_function_privilege(x, p.oid, 'EXECUTE'))), ' ; ' order by p.proname)
             from pg_proc p join pg_roles r on r.oid = p.proowner
            where p.pronamespace = 'metrics'::regnamespace and p.prosecdef and p.proconfig::text like '%search_path=%'
              and p.proname in ('consent_text', 'data_connection', 'data_problems', 'give_consent', 'withdraw_consent')),
  'metrics.consent_text() postgres authenticated ; metrics.data_connection(uuid) postgres authenticated ; '
  || 'metrics.data_problems(uuid) postgres authenticated ; metrics.give_consent(uuid,text) consent_writer authenticated ; '
  || 'metrics.withdraw_consent(uuid) consent_writer authenticated',
  'AC-2: five definer functions, for signed-in users only; the two writes belong to consent_writer');
select is((select concat_ws('|', rolcanlogin, rolsuper, rolbypassrls, rolcreaterole) from pg_roles where rolname = 'consent_writer'), 'f|f|f|f',
  'consent_writer cannot log in and bypasses nothing');
select is((select string_agg(format('%s:%s', n.nspname || '.' || c.relname, a.privilege_type), ' ' order by n.nspname, c.relname, a.privilege_type)
             from pg_class c join pg_namespace n on n.oid = c.relnamespace cross join lateral aclexplode(c.relacl) a
            where a.grantee = 'consent_writer'::regrole),
  'app.business:SELECT app.consent_text:SELECT app.source_consent:SELECT app.source_link:SELECT', 'consent_writer only reads whole tables');
select is((select string_agg(att.attname || ':' || a.privilege_type, ' ' order by a.privilege_type, att.attname)
             from pg_attribute att cross join lateral aclexplode(att.attacl) a
            where a.grantee = 'consent_writer'::regrole),
  'business_id:INSERT consent_text_version:INSERT granted_at:INSERT granted_by:INSERT source_system:INSERT revoked_at:UPDATE revoked_by:UPDATE',
  'and writes only what giving and withdrawing need');
select is((select string_agg(x || ':' || has_schema_privilege('consent_writer', x, 'USAGE')::text, ' ' order by x)
             from unnest(array['app', 'auth', 'cdm', 'metrics', 'src_tally', 'replica_dblink']) x),
  'app:true auth:false cdm:false metrics:true replica_dblink:false src_tally:false', 'it reaches no copied data');
select is(has_schema_privilege('consent_writer', 'metrics', 'CREATE'), false, 'it cannot create anything');
select is((select string_agg(x || ':' || has_table_privilege(x, 'app.consent_text', 'SELECT, INSERT, UPDATE, DELETE')::text, ' ' order by x)
             from unnest(array['anon', 'authenticated', 'service_role', 'metrics_job', 'cdm_mapper', 'replica_writer']) x),
  'anon:false authenticated:false cdm_mapper:false metrics_job:false replica_writer:false service_role:false', 'nobody else touches the wording table');

select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 11);
\else

-- ---- Rows: business 1 with an owner, an accountant and staff; user 5 owns another business -----------------------------------
insert into auth.users (id, email) select ('a9b00000-0000-4000-8000-00000000000' || n)::uuid, 't09-' || n || '@nexa.test' from generate_series(1, 5) n;
insert into app.business (id, name, sector, business_type, state_code, is_sample) values
  ('b9b00000-0000-4000-8000-000000000001', 'Access One (test)', 'electronics', 'retailer', 'KA', true),
  ('b9b00000-0000-4000-8000-000000000002', 'Access Two (test)', 'electronics', 'retailer', 'KA', true);
insert into app.membership (business_id, user_id, role) values
  ('b9b00000-0000-4000-8000-000000000001', 'a9b00000-0000-4000-8000-000000000001', 'owner'),
  ('b9b00000-0000-4000-8000-000000000001', 'a9b00000-0000-4000-8000-000000000002', 'accountant'),
  ('b9b00000-0000-4000-8000-000000000001', 'a9b00000-0000-4000-8000-000000000003', 'sales_staff'),
  ('b9b00000-0000-4000-8000-000000000002', 'a9b00000-0000-4000-8000-000000000005', 'owner');
insert into app.source_link (business_id, source_system, source_company_id, sector) values
  ('b9b00000-0000-4000-8000-000000000001', 'tally', 'c9b00000-0000-4000-8000-000000000001', 'electronics');

create function pg_temp.everyone(p_sql text) returns text language sql as $$
  select string_agg(x.who || ': ' || pg_temp.as(x.r, x.u, p_sql), ' ; ' order by x.o)
    from (values (1, 'accountant', 'authenticated', 'a9b00000-0000-4000-8000-000000000002'), (2, 'staff', 'authenticated', 'a9b00000-0000-4000-8000-000000000003'),
                 (3, 'no member', 'authenticated', 'a9b00000-0000-4000-8000-000000000004'), (4, 'other owner', 'authenticated', 'a9b00000-0000-4000-8000-000000000005'),
                 (5, 'no user', 'authenticated', null), (6, 'anon', 'anon', null), (7, 'service', 'service_role', null)) x(o, who, r, u) $$;
create function pg_temp.owner(p_sql text) returns text language sql as $$ select pg_temp.as('authenticated', 'a9b00000-0000-4000-8000-000000000001', p_sql) $$;

select is(pg_temp.everyone($$select metrics.give_consent('b9b00000-0000-4000-8000-000000000001', 'tally-v1')$$),
  'accountant: ERROR AIB51 not_allowed ; staff: ERROR AIB51 not_allowed ; no member: ERROR AIB51 not_allowed ; other owner: ERROR AIB51 not_allowed ; '
  || 'no user: ERROR AIB51 not_allowed ; anon: ERROR 42501 ; service: ERROR 42501', 'AC-2: only the owner gives consent');
select is((select count(*)::int from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001'), 0, 'AC-2: and nothing was stored');
select is(pg_temp.owner($$select metrics.give_consent('b9b00000-0000-4000-8000-000000000001', 'tally-v1')$$), 'given', 'the owner can');
select is(pg_temp.everyone($$select metrics.withdraw_consent('b9b00000-0000-4000-8000-000000000001')$$),
  'accountant: ERROR AIB51 not_allowed ; staff: ERROR AIB51 not_allowed ; no member: ERROR AIB51 not_allowed ; other owner: ERROR AIB51 not_allowed ; '
  || 'no user: ERROR AIB51 not_allowed ; anon: ERROR 42501 ; service: ERROR 42501', 'AC-2: only the owner withdraws');
select is((select count(*)::int from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001' and revoked_at is null), 1, 'AC-2: and the consent stands');
select is(pg_temp.everyone($$select concat_ws('|', consent_state, can_manage, can_give) from metrics.data_connection('b9b00000-0000-4000-8000-000000000001')$$),
  'accountant: given|f|f ; staff: given|f|f ; no member: none ; other owner: none ; no user: none ; anon: ERROR 42501 ; service: ERROR 42501',
  'data_connection: members only, and only an owner can manage');
select is(pg_temp.as('authenticated', 'a9b00000-0000-4000-8000-000000000001', $$select count(*) from app.source_consent$$) || ' '
       || pg_temp.as('authenticated', 'a9b00000-0000-4000-8000-000000000001', $$select count(*) from app.consent_text$$), 'ERROR 42501 ERROR 42501',
  'the owner reaches neither table directly');

-- ---- The wording (AC-3) --------------------------------------------------------------------------------------------------------
select is(pg_temp.owner($$select concat_ws('|', version, reviewed, body->>'title', jsonb_array_length(body->'sections') > 5) from metrics.consent_text()$$),
  'tally-v1|f|Let AI Business Advisor read your Tally data|t', 'the current wording, marked as not reviewed');
select throws_ok($$update app.consent_text set body = '{"title": "x"}' where version = 'tally-v1'$$, 'AIB55', null, 'AC-3: a published text cannot change');
select throws_ok($$delete from app.consent_text where version = 'tally-v1'$$, 'AIB55', null, 'AC-3: or be deleted');
select throws_ok($$insert into app.consent_text (version, source_system, body, is_current) values ('tally-v2', 'tally', '{}', true)$$, '23505', null, 'only one text is current');
\endif

select * from finish();
rollback;
