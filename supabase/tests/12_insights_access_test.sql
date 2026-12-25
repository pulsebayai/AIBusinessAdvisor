-- 06c All insights, plan step 4 (PR-F database): who can read insights (plan-06c.md AC-8; spec-insights.md "Interfaces":
-- tables RLS on with one policy metrics_job_all, no API-role privilege, SELECT for metrics_job; judge_insights and
-- insight_answer without any grant; insights EXECUTE for authenticated only, rows only for owner or accountant with
-- open consent; figures without names or ids). The exact SQL is design/m3-insight_rules.sql.
--   Structure (also on hosted): the two tables, the three functions (owner, definer, search_path, grants), the foreign
--   key, and the API roles' errors (42501) on tables and internal functions without any row.
--   Rows (local): the 06a fixture (fixtures/actions/plan_seed.psql) plus the four figures only insights read. Owner and
--   accountant read the same rows; sales staff, a member of another business only, a user with no membership, anon and
--   service_role get no rows or 42501; withdrawn consent gives no rows at the next read; figures hold numbers, the
--   comparison basis and versions only (no names, ids or dates).
-- Users (Nexa fixture): owner a…01 (every case), accountant a…02 and sales_staff a…03 on case 1, a…04 owner of case 2 only.
-- Hosted dev (`app.test_target = 'hosted'`): the structure runs there; every case that writes rows skips.
begin;
select plan(22);
set local check_function_bodies = off;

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
create function pg_temp.privs(p_role text, p_rel text) returns text language sql stable as $$
  select case when to_regclass(p_rel) is null then 'missing' else
    coalesce((select string_agg(p, ',' order by o) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE',
                                                                      'REFERENCES', 'TRIGGER']) with ordinality u(p, o)
               where has_table_privilege(p_role, to_regclass(p_rel), p)), '-') end $$;
-- '<volatility>|<definer|invoker>|<sp ok|sp missing>|<owner>|<PUBLIC|no PUBLIC>|api <API roles with EXECUTE>|job <metrics_job
-- EXECUTE>|acl <EXECUTE grantees>'; 'missing' if absent.
create function pg_temp.fn(p_sig text) returns text language sql as $$
  select coalesce((select concat_ws('|', p.provolatile::text, case when p.prosecdef then 'definer' else 'invoker' end,
      case when 'search_path=""' = any (coalesce(p.proconfig, '{}')) then 'sp ok' else 'sp missing' end, p.proowner::regrole::text,
      case when exists (select from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0 and a.privilege_type = 'EXECUTE')
           then 'PUBLIC' else 'no PUBLIC' end,
      'api ' || coalesce((select string_agg(r, ',' order by r) from unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) r
                           where has_function_privilege(r, p.oid, 'EXECUTE')), 'none'),
      'job ' || has_function_privilege('metrics_job', p.oid, 'EXECUTE')::text,
      'acl ' || coalesce((select string_agg(distinct a.grantee::regrole::text, ',') from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                           where a.privilege_type = 'EXECUTE' and a.grantee <> 0), 'none'))
    from pg_proc p where p.oid = to_regprocedure(p_sig)), 'missing') $$;

-- ============================================================================================================
-- Structure and privileges (also on hosted)
-- ============================================================================================================
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select relrowsecurity::text from pg_class where oid = to_regclass('metrics.' || t)), 'missing'), ' ' order by t)
                       from unnest(array['insight_certification', 'insight_method']) t$$),
  'insight_certification:true insight_method:true', 'AC-8: the two insight tables exist with row level security on');
select is(pg_temp.q($$select string_agg(t || ':' || coalesce((select string_agg(format('%s %s %s %s %s', policyname, cmd, roles::text, qual, with_check), ';' order by policyname)
                                                               from pg_policies where schemaname = 'metrics' and tablename = t), 'none'), ' | ' order by t)
                       from unnest(array['insight_certification', 'insight_method']) t$$),
  'insight_certification:metrics_job_all ALL {metrics_job} true true | insight_method:metrics_job_all ALL {metrics_job} true true',
  'AC-8: each table has exactly one policy, metrics_job_all (ALL, to metrics_job): none for an API role');
select is(pg_temp.q($$select string_agg(t || ' ' || r || ':' || pg_temp.privs(r, 'metrics.' || t), ', ' order by t, o)
                       from unnest(array['insight_certification', 'insight_method']) t
                      cross join unnest(array['anon', 'authenticated', 'service_role', 'authenticator']) with ordinality u(r, o)$$),
  'insight_certification anon:-, insight_certification authenticated:-, insight_certification service_role:-, insight_certification authenticator:-, '
  'insight_method anon:-, insight_method authenticated:-, insight_method service_role:-, insight_method authenticator:-',
  'AC-8: anon, authenticated, service_role and authenticator hold no privilege on either table');
select is(pg_temp.q($$select string_agg(t || ':' || pg_temp.privs('metrics_job', 'metrics.' || t), ' ' order by t)
                       from unnest(array['insight_certification', 'insight_method']) t$$),
  'insight_certification:SELECT insight_method:SELECT', 'metrics_job reads the method and its certifications, and writes neither');
select is(pg_temp.q($$select string_agg(f || ' ' || pg_temp.fn(f), E'\n' order by f) from unnest(array[
    'metrics.judge_insights(jsonb,jsonb,jsonb,jsonb,jsonb)', 'metrics.insight_answer(uuid)', 'metrics.insights(uuid)']) f$$),
  'metrics.insight_answer(uuid) s|definer|sp ok|postgres|no PUBLIC|api none|job false|acl postgres' || E'\n'
  'metrics.insights(uuid) s|definer|sp ok|postgres|no PUBLIC|api authenticated|job false|acl authenticated,postgres' || E'\n'
  'metrics.judge_insights(jsonb,jsonb,jsonb,jsonb,jsonb) i|invoker|sp ok|postgres|no PUBLIC|api none|job false|acl postgres',
  'AC-8: judge_insights and insight_answer: no grant at all (no job uses them); insights: EXECUTE for authenticated only; owner postgres');
select is(pg_temp.q($$select string_agg(f, '; ' order by f collate "C") from (select format('%s(%s)>%s:%s', c.conrelid::regclass,
                       (select string_agg(a.attname, ',' order by k.o) from unnest(c.conkey) with ordinality k(n, o)
                          join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n), c.confrelid::regclass, c.confdeltype) f
                     from pg_constraint c join pg_class t on t.oid = c.conrelid
                    where t.relnamespace = 'metrics'::regnamespace and c.contype = 'f' and t.relname like 'insight%') s$$),
  'metrics.insight_certification(version)>metrics.insight_method:a', 'the only foreign key: a certification names its method');
select is(pg_temp.q($$select count(*)::text from pg_class c where c.relnamespace = 'metrics'::regnamespace and c.relkind in ('r', 'v', 'm', 'p')
                       and c.relname like 'insight%'$$),
  '2', 'nothing is stored: no table or view of insight rows, only the method and its certifications');
-- No rows needed: the API roles reach no table and no internal function.
select is(concat_ws(' ',
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.insight_method$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.insight_certification$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.insight_answer('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.judge_insights('{}', '{}', '{}', '{}', '{}')$$),
    pg_temp.as_user(null, $$select count(*)::text from metrics.insights('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_user(null, $$select count(*)::text from metrics.insight_method$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.insight_certification$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.insights('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('service_role', $$select count(*)::text from metrics.insight_answer('b0000000-0000-4000-8000-000000000001')$$),
    pg_temp.as_role('metrics_job', $$select count(*)::text from metrics.insight_answer('b0000000-0000-4000-8000-000000000001')$$)),
  'ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501 ERROR 42501',
  'AC-8: authenticated reads no table and calls no internal function; anon and service_role cannot call insights; nor can the job call insight_answer: 42501');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: no rows are written', 14);
\else
set local client_min_messages = warning;
\ir fixtures/actions/plan_seed.psql
insert into pg_temp.act_fig0 values ('top_supplier_share_pct', 72.9512, 58.04, 'prev_3m'), ('top3_customer_share_pct', 40, 41, 'prev_3m'),
  ('net_purchases_90d', 9000000, 9000000, 'prev_3m'), ('expenses_mtd', 100000, 100000, 'prev_3m');

-- 'rank code state' of the rows p_uid (null = anon) gets from metrics.insights for case p_n; 'no rows' if none.
create function pg_temp.ins(p_n int, p_uid uuid) returns text language sql as $$
  select coalesce(nullif(pg_temp.as_user(p_uid, format($f$select string_agg(x.rank || ' ' || x.code || ' ' || x.state || coalesce('/' || x.hidden_reason, ''), '; ' order by x.rank)
    from metrics.insights(%L) x$f$, pg_temp.ab(p_n))), 'NULL'), 'no rows') $$;
-- The full answer p_uid gets, as one JSON text (for comparing two readers).
create function pg_temp.ins_json(p_n int, p_uid uuid) returns text language sql as $$
  select pg_temp.as_user(p_uid, format($f$select jsonb_agg(to_jsonb(x) order by x.rank)::text from metrics.insights(%L) x$f$, pg_temp.ab(p_n))) $$;

select is(concat_ws(' ', pg_temp.act_seed(1) > 0, pg_temp.act_seed(2) > 0, pg_temp.act_seed(3, '{revoked}') > 0, pg_temp.act_seed(4) > 0,
                    pg_temp.q($f$insert into app.membership (business_id, user_id, role) values
                      (pg_temp.ab(1), 'a0000000-0000-4000-8000-000000000002', 'accountant'), (pg_temp.ab(1), 'a0000000-0000-4000-8000-000000000003', 'sales_staff'),
                      (pg_temp.ab(2), 'a0000000-0000-4000-8000-000000000004', 'owner') returning 'members'$f$)),
  't t t t members', 'setup: four fixture cases (3 with consent withdrawn); accountant and sales staff on case 1; a…04 owns case 2 only');

-- Case 1 (F1 of the spec): only supplier_share shows; the other eight are quiet and left out.
select is(pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000001'), '1 supplier_share shows', 'AC-8: the owner reads the business''s insights');
select is(pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000002'), '1 supplier_share shows', 'AC-8: the accountant reads them too');
select is(pg_temp.ins_json(1, 'a0000000-0000-4000-8000-000000000002') = pg_temp.ins_json(1, 'a0000000-0000-4000-8000-000000000001')
          and pg_temp.ins_json(1, 'a0000000-0000-4000-8000-000000000001') like '[{%', true,
  'AC-8: owner and accountant get exactly the same rows, figures included');
select is(pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000003'), 'no rows', 'AC-8: sales staff get no rows');
select is(pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000004') || ' | ' || pg_temp.ins(2, 'a0000000-0000-4000-8000-000000000004'),
  'no rows | 1 supplier_share shows', 'AC-8: the owner of another business gets no rows for this one, and reads their own');
select is(pg_temp.ins(2, 'a0000000-0000-4000-8000-000000000003') || ' | ' || pg_temp.ins(1, 'a0000000-0000-4000-8000-0000000000ff'),
  'no rows | no rows', 'AC-8: a user with no membership in the business, and an unknown user, get no rows');
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.insights('b9a00000-0000-4000-8000-0000000000ff')$$)
          || ' ' || pg_temp.as_user('a0000000-0000-4000-8000-000000000001', $$select count(*)::text from metrics.insights(null)$$),
  '0 0', 'a business that does not exist, or none: no rows, no error');
select is(pg_temp.as_user(null, format($f$select count(*)::text from metrics.insights(%L)$f$, pg_temp.ab(1)))
          || ' ' || pg_temp.as_role('service_role', format($f$select count(*)::text from metrics.insights(%L)$f$, pg_temp.ab(1))),
  'ERROR 42501 ERROR 42501', 'AC-8: anon and service_role cannot read a real business''s insights (42501)');
select is(pg_temp.ins(3, 'a0000000-0000-4000-8000-000000000001'), 'no rows', 'AC-8: consent withdrawn: the owner gets no rows');
select is(pg_temp.q(format($f$update app.source_consent set revoked_at = now() where business_id = %L and revoked_at is null returning 'withdrawn'$f$, pg_temp.ab(1)))
          || ' ' || pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000001') || ' | ' || pg_temp.ins(1, 'a0000000-0000-4000-8000-000000000002')
          || ' | ' || pg_temp.ins(2, 'a0000000-0000-4000-8000-000000000004'),
  'withdrawn no rows | no rows | 1 supplier_share shows', 'AC-8: consent withdrawn on case 1: owner and accountant get no rows at the next read; case 2 is unaffected');

-- Case 4: as many items showing as one business can have at once, to look at every kind of figures.
--   supplier 72.9512 % (shows); top 3 customers 61 % against 63 % (shows); purchases 1,30,00,000 against 1,00,00,000
--   (+30 %) and sales 1,15,00,000 against 1,00,00,000 (+15 %): gap 15; stock days 62.5 against 50 (+25 %): stock Watch,
--   buying_ahead shows; unsold 1,00,000 (2.5 %, under the card's 1 % x 1,15,00,000 = 1,15,000): unsold_stock shows;
--   sales +15 %: sales_up shows; margin 21 against 20 with margin Healthy: margin_up shows; debtor days 45 against 60
--   (-25 %) with overdue 10,00,000 of 50,00,000 (20 %): collections Healthy, collections_faster shows. Expenses flat.
select is(concat_ws(' ', pg_temp.fig(4, 'top3_customer_share_pct', 61, 63), pg_temp.fig(4, 'net_purchases_90d', 13000000, 10000000),
                    pg_temp.fig(4, 'net_sales_90d', 11500000, 10000000), pg_temp.fig(4, 'stock_days', 62.5, 50), pg_temp.fig(4, 'stock_unsold_90d', 100000),
                    pg_temp.fig(4, 'gross_margin_pct_90d', 21, 20), pg_temp.fig(4, 'debtor_days', 45, 60), pg_temp.fig(4, 'overdue_receivables', 1000000))
          || ' | ' || pg_temp.ins(4, 'a0000000-0000-4000-8000-000000000001'),
  'top3_customer_share_pct net_purchases_90d net_sales_90d stock_days stock_unsold_90d gross_margin_pct_90d debtor_days overdue_receivables | '
  || '1 supplier_share shows; 2 customer_share shows; 3 buying_ahead shows; 5 unsold_stock shows; 6 sales_up shows; 7 margin_up shows; 8 collections_faster shows',
  'case 4: seven items show at once (the premise of the next check)');
-- Every value inside figures is a number, null, the comparison basis or a nested object; the only keys are the item's
-- figure codes, shown, health_method, and value/cmp/basis/version inside a figure; no text is a name, an id or a date.
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format($f$
    select concat_ws(' ', count(distinct x.code),
      count(*) filter (where v.t = 'string' and v.s not in ('prev_3m', 'last_year', 'none')),
      count(*) filter (where v.t not in ('number', 'null', 'object', 'string')),
      (select count(*) from metrics.insights(%L) y, jsonb_each(y.figures) k
        where y.state = 'shows' and k.key not in ('shown', 'health_method')
          and (jsonb_typeof(k.value) <> 'object' or (select array_agg(z order by z) from jsonb_object_keys(k.value) z) <> array['basis', 'cmp', 'value', 'version']
               or not (k.key = any (array['top_supplier_share_pct', 'top3_customer_share_pct', 'net_purchases_90d', 'net_sales_90d', 'stock_days', 'expenses_mtd',
                                           'stock_unsold_90d', 'gross_margin_pct_90d', 'debtor_days'])))),
      bool_or(x.figures::text ~* '[0-9a-f]{8}-[0-9a-f]{4}-|\(test\)|nexa|@|[0-9]{4}-[0-9]{2}-[0-9]{2}'))
    from metrics.insights(%L) x cross join lateral (select jsonb_typeof(j) as t, j #>> '{}' as s from jsonb_path_query(x.figures, 'strict $.**') j) v
   where x.state = 'shows'$f$, pg_temp.ab(4), pg_temp.ab(4))),
  '7 0 0 0 f',
  'AC-8, privacy: the figures of all seven rows hold numbers, the basis and versions only: no name, id, e-mail or date');
select is(pg_temp.as_user('a0000000-0000-4000-8000-000000000001', format($f$select count(*) filter (where x.figures is not null)::text
    from metrics.insights(%L) x where x.state <> 'shows'$f$, pg_temp.ab(4))) || ' ' || pg_temp.as_user('a0000000-0000-4000-8000-000000000001',
    format($f$select count(*)::text from metrics.insights(%L) x where x.state = 'quiet'$f$, pg_temp.ab(4))),
  '0 0', 'no figures on a row that does not show, and no quiet rows are returned');
\endif

select * from finish();
rollback;
