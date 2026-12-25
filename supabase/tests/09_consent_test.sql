-- 04b plan step 3 (AC-1, AC-3 to AC-6): consent through the app functions and the three real jobs, on stub company F.
-- Not agreed: no source query, nothing copied. Agreed: the next pull copies it. Withdrawn: every answer is "no consent"
-- at once, and the next pull leaves nothing but the consent record. Agreeing again works, also before the deletion.
-- Hosted dev (`app.test_target = 'hosted'`): the functions exist; nothing is written.
begin;
select plan(27);

create function pg_temp.q(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, 'NULL');
exception when query_canceled or others then
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.app(p_user text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated', 'amr', json_build_array(json_build_object('method', 'otp', 'timestamp', floor(extract(epoch from clock_timestamp())))))::text, true);
  set local role authenticated;
  execute p_sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'NULL');
exception when query_canceled or others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;

select has_function('metrics', 'give_consent', array['uuid', 'text'], 'metrics.give_consent(uuid, text) exists');
select has_function('metrics', 'withdraw_consent', array['uuid'], 'metrics.withdraw_consent(uuid) exists');

select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 25);
\else

create function pg_temp.stub(p_sql text) returns text language plpgsql as $$
declare r text; dsn text := (select decrypted_secret from vault.decrypted_secrets where name = 'tally_source_admin_dsn_ci');
begin
  set local role replica_writer;
  select string_agg(t.x, ',') into r from replica_dblink.dblink(dsn, p_sql) t(x text);
  reset role;
  return r;
end $$;
create function pg_temp.pull() returns text language sql as $$
  select pg_temp.q($q$select src_tally.run_pull('test', 'tally_source_dsn_ci')$q$) $$;
create function pg_temp.jobs() returns text language sql as $$
  select concat_ws(' ', pg_temp.pull(), pg_temp.q($q$select cdm.run_mapping('test')$q$), pg_temp.q('select metrics.run_refresh()')) $$;
create function pg_temp.owner(p_sql text) returns text language sql as $$
  select pg_temp.app('a0000000-0000-4000-8000-000000000001', replace(p_sql, ':b', '''b9b00000-0000-4000-8000-000000000001''')) $$;
-- masters | cdm vouchers | runs | figures | gates | area results of the business
create function pg_temp.held() returns text language sql as $$
  select concat_ws('|',
    (select count(*) > 0 from src_tally.master where source_company_id = '5c000000-0000-4000-8000-000000000006'),
    (select count(*) > 0 from cdm.voucher where link_id = '19b00000-0000-4000-8000-000000000001'),
    (select count(*) > 0 from metrics.metric_run where business_id = 'b9b00000-0000-4000-8000-000000000001'),
    (select count(*) > 0 from metrics.metric_snapshot where business_id = 'b9b00000-0000-4000-8000-000000000001'),
    (select count(*) > 0 from metrics.data_gate_status where business_id = 'b9b00000-0000-4000-8000-000000000001'),
    (select count(*) > 0 from app.area_result where link_id = '19b00000-0000-4000-8000-000000000001')) $$;
create function pg_temp.queries() returns text language sql as $$
  select status || ' ' || coalesce(source_queries, 0) from src_tally.replica_company_run
   where link_id = '19b00000-0000-4000-8000-000000000001' order by run_id desc limit 1 $$;

-- No cron tick of the other jobs may run meanwhile.
select pg_advisory_lock(hashtextextended('aiba.cdm.run_mapping', 0)), pg_advisory_lock(hashtextextended('aiba.metrics.run_refresh', 0));
select is(pg_temp.stub($$select 'reset' from stub_admin.reset()$$) || pg_temp.stub($$select 'loaded' from stub_admin.load_f('base')$$), 'resetloaded', 'stub company F is loaded');
insert into app.business (id, name, sector, business_type, state_code, is_sample)
  values ('b9b00000-0000-4000-8000-000000000001', 'Consent F (test)', 'electronics', 'retailer', 'KA', true);
insert into app.membership (business_id, user_id, role)
  values ('b9b00000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'owner');

select is(pg_temp.owner($$select metrics.give_consent(:b, 'tally-v1')$$), 'ERROR AIB52 not_linked', 'agreeing without a link is refused');
insert into app.source_link (id, business_id, source_system, source_company_id, sector)
  values ('19b00000-0000-4000-8000-000000000001', 'b9b00000-0000-4000-8000-000000000001', 'tally', '5c000000-0000-4000-8000-000000000006', 'electronics');

-- AC-1: linked, not agreed
select is(pg_temp.jobs() ~ '^(ok|partial)', true, 'the jobs run while nobody has agreed');
select is(pg_temp.queries() || ' ' || pg_temp.held(), 'no_consent 0 f|f|f|f|f|f', 'AC-1: without consent no source query runs and nothing is held');
select is(pg_temp.owner($$select concat_ws('|', linked, consent_state, can_manage, can_give, last_tally_sync is null) from metrics.data_connection(:b)$$),
  't|not_given|t|t|t', 'data_connection: linked, not given, the owner may agree');

-- AC-3, AC-4
select is(pg_temp.owner($$select metrics.give_consent(:b, 'tally-v0')$$), 'ERROR AIB53 old_version', 'AC-3: a version that is not current is refused');
update app.business set is_sample = false where id = 'b9b00000-0000-4000-8000-000000000001';
select is(pg_temp.owner($$select metrics.give_consent(:b, 'tally-v1')$$), 'ERROR AIB54 text_not_reviewed', 'AC-4: a real business cannot agree to an unreviewed text');
select is(pg_temp.owner($$select can_give::text from metrics.data_connection(:b)$$), 'false', 'AC-4: and the app is told so');
select is((select count(*)::int from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001'), 0, 'refused attempts store nothing');
savepoint reviewed;
update app.consent_text set reviewed_by_ref = 'LEGAL-1', reviewed_on = '2026-12-31' where version = 'tally-v1';
select is(pg_temp.owner($$select metrics.give_consent(:b, 'tally-v1')$$), 'given', 'AC-4: once the text is reviewed, a real business can agree');
rollback to savepoint reviewed;
update app.business set is_sample = true where id = 'b9b00000-0000-4000-8000-000000000001';

select is(pg_temp.owner($$select metrics.give_consent(:b, 'tally-v1')$$) || ' ' || pg_temp.owner($$select metrics.give_consent(:b, 'tally-v1')$$), 'given given', 'the owner agrees; agreeing twice is safe');
select is((select string_agg(concat_ws('|', source_system, consent_text_version, granted_by, granted_at between now() and clock_timestamp(), revoked_at is null), ';')
             from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001'),
  'tally|tally-v1|a0000000-0000-4000-8000-000000000001|t|t', 'AC-3, AC-6: one record with version, person and server time');
select is(pg_temp.jobs() || ' ' || pg_temp.held(), 'ok ok ok t|t|t|t|t|t', 'AC-1: the next runs copy, map and calculate the company');
select is(pg_temp.owner($$select count(*) filter (where status = 'ok') > 0 from metrics.business_metrics(:b)$$), 'true', 'its figures show');

-- AC-5: at once, before any job runs
select is(pg_temp.owner($$select metrics.withdraw_consent(:b)$$) || ' ' || pg_temp.owner($$select metrics.withdraw_consent(:b)$$), 'withdrawn_deleting withdrawn_deleting', 'the owner withdraws; twice is safe');
select is(pg_temp.owner($$select string_agg(distinct concat_ws('|', status, reason, value), ',') from metrics.business_metrics(:b)$$) || ' '
       || pg_temp.owner($$select count(*) from metrics.data_checks(:b)$$) || ' ' || pg_temp.owner($$select count(*) from metrics.data_problems(:b)$$) || ' '
       || pg_temp.owner($$select concat_ws('|', consent_state, last_tally_sync is null) from metrics.data_connection(:b)$$),
  'no_data|no_consent 0 0 withdrawn_deleting|t', 'AC-5: every answer says no consent at once');
select is((select concat_ws('|', count(*), count(revoked_by)) from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001'), '1|1', 'the withdrawal is on the same record, with the person');

-- AC-6: agreeing again before the deletion: the old copy still goes first, then a full new copy
select is(pg_temp.owner($$select metrics.give_consent(:b, 'tally-v1')$$), 'given', 'agreeing again before the deletion works');
select is(pg_temp.pull() || ' ' || pg_temp.held(), 'ok f|f|f|f|f|f', 'AC-6: the next pull still deletes the withdrawn copy');
select is((select concat_ws('|', count(*), count(purged_at)) from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001'), '2|1', 'AC-6: and only the withdrawn consent is marked deleted');
select is(pg_temp.jobs() || ' ' || pg_temp.held(), 'ok ok ok t|t|t|t|t|t', 'AC-6: and the one after copies it again');

select is(pg_temp.owner($$select metrics.withdraw_consent(:b)$$) || ' ' || pg_temp.jobs() || ' ' || pg_temp.held(),
  'withdrawn_deleting ok idle idle f|f|f|f|f|f', 'AC-5: after a withdrawal the next pull leaves nothing');
select is(pg_temp.owner($$select concat_ws('|', consent_state, deleted_at >= withdrawn_at, can_give) from metrics.data_connection(:b)$$),
  'withdrawn_deleted|t|t', 'the owner sees that the copy is deleted, and may agree again');
select is((select concat_ws('|', count(*), count(purged_at)) from app.source_consent where business_id = 'b9b00000-0000-4000-8000-000000000001'), '2|2', 'AC-5: the consent records remain');

-- AC-6: two devices at once take turns: the lock is held elsewhere, so this session waits 5 s and gives up. On seeded
-- Nexa, because this transaction already holds the lock of the business above.
create function pg_temp.busy() returns text language plpgsql as $$
declare r text; dsn text := (select decrypted_secret from vault.decrypted_secrets where name = 'tally_advisor_dsn_ci');
begin
  set local role replica_writer;
  perform replica_dblink.dblink_connect('t09', dsn);
  perform t.x from replica_dblink.dblink('t09', $q$select pg_advisory_lock(hashtextextended('aiba.consent:b0000000-0000-4000-8000-000000000001', 0))::text$q$) t(x text);
  reset role;
  r := pg_temp.app('a0000000-0000-4000-8000-000000000001', $q$select metrics.give_consent('b0000000-0000-4000-8000-000000000001', 'tally-v1')$q$);
  set local role replica_writer;
  perform replica_dblink.dblink_disconnect('t09');
  reset role;
  return split_part(r, ' ', 1) || ' ' || split_part(r, ' ', 2);
end $$;
select is(pg_temp.busy(), 'ERROR 55P03', 'AC-6: give and withdraw of one business wait for each other');

select pg_temp.stub($$select 'reset' from stub_admin.reset()$$);
select pg_advisory_unlock(hashtextextended('aiba.cdm.run_mapping', 0)), pg_advisory_unlock(hashtextextended('aiba.metrics.run_refresh', 0));
\endif

select * from finish();
rollback;
