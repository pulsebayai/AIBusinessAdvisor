-- R1 certification (04a spec "Certification"): the accountant approved version 1 of the 35 figures, the health ratings, the
-- action cards and the insights (CA-1, 28 Dec 2026). The migration stops unless the stored text is the reviewed text;
-- tests/scripts/certification.test.ts checks its hashes against the lock files.
--   Rows (also on hosted): exactly 38 certified rows, all CA-1 on that date, unrevoked; the provisional rows stay.
--   Effect (local, rolled back): a business that is not a sample reads figures, ratings, cards and insights; a revoked
--   certification hides them again at the next read. Fixture: fixtures/actions/plan_seed.psql, case 8, not a sample.
begin;
select plan(9);
set local check_function_bodies = off;

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;
create function pg_temp.certs(p_table text, p_level text) returns text language plpgsql as $$
declare r text;
begin
  execute format($f$select count(*) || ' ' || coalesce(string_agg(distinct concat_ws(' ', 'v' || c.version, c.approved_by_ref, c.approved_on,
      coalesce('revoked ' || c.revoked_on, 'open')), ', '), '-') from metrics.%I c where c.level = %L$f$, p_table, p_level) into r;
  return r;
end $$;

select is(pg_temp.certs('metric_certification', 'certified'), '35 v1 CA-1 2026-12-28 open', '35 figures certified, version 1, CA-1 on 28 Dec 2026');
select is(pg_temp.certs('health_certification', 'certified') || ' | ' || pg_temp.certs('action_certification', 'certified') || ' | '
          || pg_temp.certs('insight_certification', 'certified'),
  '1 v1 CA-1 2026-12-28 open | 1 v1 CA-1 2026-12-28 open | 1 v1 CA-1 2026-12-28 open',
  'health ratings, action cards and insights certified, version 1, CA-1 on 28 Dec 2026');
select is((select count(*)::int from metrics.metric_definition d where d.version = 1 and d.code not like 't\_%'
             and not exists (select from metrics.metric_certification c where c.code = d.code and c.version = 1 and c.level = 'certified')),
  0, 'no version 1 figure is left without a certification');
select is(concat_ws(' | ', pg_temp.certs('metric_certification', 'provisional'), pg_temp.certs('health_certification', 'provisional'),
                    pg_temp.certs('action_certification', 'provisional'), pg_temp.certs('insight_certification', 'provisional')),
  '35 v1 OWNER-1 2026-12-24 open | 1 v1 OWNER-1 2026-12-25 open | 1 v1 OWNER-1 2026-12-25 open | 1 v1 OWNER-1 2026-12-25 open',
  'the provisional rows are unchanged');

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: the effect on a business is tested with written rows (rolled back) on the local database', 5);
\else
set local client_min_messages = warning;
\ir fixtures/actions/plan_seed.psql
insert into pg_temp.act_fig0 values ('top_supplier_share_pct', 72.9512, 58.04, 'prev_3m'), ('top3_customer_share_pct', 40, 41, 'prev_3m'),
  ('net_purchases_90d', 9000000, 9000000, 'prev_3m'), ('expenses_mtd', 100000, 100000, 'prev_3m');
-- What case 8 may read: figures ok, vitals rated, cards firing, insight items judged; and how many of each say not_certified.
create function pg_temp.seen() returns text language sql volatile as $$
  select concat_ws(' ', (select 'figures ' || count(*) filter (where m.status = 'ok') || '/' || count(*) filter (where m.status = 'not_certified')
                           from metrics.metric_answer(pg_temp.ab(8)) m where m.code in (select f.code from pg_temp.act_fig0 f)),
    (select 'ratings ' || count(*) filter (where v.status = 'rated') || '/' || count(*) filter (where v.status = 'not_certified') from metrics.vital_answer(pg_temp.ab(8)) v),
    (select 'cards ' || count(*) filter (where a.state = 'fires') || '/' || count(*) filter (where a.hidden_reason = 'not_certified') from metrics.action_answer(pg_temp.ab(8)) a),
    (select 'insights ' || count(*) filter (where i.state in ('shows', 'quiet')) || '/' || count(*) filter (where i.hidden_reason = 'not_certified') from metrics.insight_answer(pg_temp.ab(8)) i)) $$;
-- volatile: sees the row act_seed has just written in the same statement
create function pg_temp.sample8() returns text language sql volatile as $$
  select b.is_sample::text from app.business b where b.id = pg_temp.ab(8) $$;
create function pg_temp.revoke(p_table text) returns void language plpgsql as $$
begin
  execute format('update metrics.%I set revoked_on = approved_on where level = ''certified''', p_table);
end $$;

select is(concat_ws(' ', pg_temp.act_seed(8, '{not_sample}') > 0, pg_temp.sample8()), 't false', 'setup: case 8 is seeded and is not a sample');
select is(pg_temp.seen(), 'figures ' || (select count(*) from pg_temp.act_fig0) || '/0 ratings 4/0 cards 5/0 insights 9/0',
  'a business that is not a sample reads its figures, ratings, cards and insights; nothing says not_certified');
select pg_temp.revoke('insight_certification');
select is(pg_temp.seen(), 'figures ' || (select count(*) from pg_temp.act_fig0) || '/0 ratings 4/0 cards 5/0 insights 0/9',
  'insight certification revoked: only the insights are hidden, at the next read');
select pg_temp.revoke('action_certification');
select is(pg_temp.seen(), 'figures ' || (select count(*) from pg_temp.act_fig0) || '/0 ratings 4/0 cards 0/5 insights 0/9',
  'card certification revoked as well: no card fires');
select pg_temp.revoke('metric_certification');
select is(pg_temp.seen(), 'figures 0/' || (select count(*) from pg_temp.act_fig0) || ' ratings 0/4 cards 0/5 insights 0/9',
  'figure certifications revoked: no figure, rating, card or insight is left');
\endif

select * from finish();
rollback;
