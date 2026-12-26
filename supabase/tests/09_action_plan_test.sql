-- 06a action-rules, plan step 4: the weekly plan (spec AC-8 to AC-13, AC-20; method v1 in packages/metrics/r1-actions.yaml).
-- metrics.plan_actions(link, run, day) is called with FIXED days (2027-2028); nothing here depends on today's date.
-- Figures are 04a snapshots seeded per case (fixtures/actions/plan_seed.psql); the default figures make all five rules
-- fire in the order collections (Act now), supplier bills (Act now), unsold stock, sales fall, margin fall (hand-worked
-- in the fixture header). Limits: 3 places a week (Mon-Sat), due today then +2 and +4 days, wait 14 days after done,
-- 30 after not relevant, reopen within 14 days, holidays 26 Jan, 15 Aug, 2 Oct, no Sundays.
-- Taps: metrics.tap_action and metrics.record_figure_check date themselves by the clock (IST today). The helpers here
-- move each tap to the simulated day afterwards (quiet_until and the tap's event day shift by simulated - tap day),
-- so the plan sees the tap as made on that day. This is test-side time travel, not a change of what the tap wrote.
-- State strings: per action of the case, ordered by rule then age: <rule>:<state>[(<close reason>)][:<due MM-DD>]:c<cycle>,
-- rules sup = supplier_bills, col = overdue_collections, uns = unsold_stock, mar = margin_fall, sal = sales_fall.
-- Event strings: <kind>@<day MM-DD>[><due MM-DD>][=<amount>][/<reason>]#<cycle>, in order.
-- Case 1 runs ten weeks (2027-01-04 to 2027-03-24); cases 2-7 are short: first run on a Friday, on a Saturday,
-- 26 January in the week (2028), a Monday on 2 October (2028), Sunday and 15 August (2028), and one rule over the waits.
-- Hosted dev (`app.test_target = 'hosted'`): every case writes rows (rolled back), so all skip.
begin;
select plan(91);

select coalesce(current_setting('app.test_target', true), '') = 'hosted' as hosted \gset
\if :hosted
select skip('hosted: the weekly plan writes rows (rolled back); runs only locally', 91);
\else
set local client_min_messages = warning;
\ir fixtures/actions/plan_seed.psql

create temp table obs (n int, day date, action_id uuid, rule text, state text, due_on date, week_start date) on commit drop;
create temp table kv (k text primary key, v bigint) on commit drop;

create function pg_temp.short(p_rule text) returns text language sql immutable as $$
  select case p_rule when 'supplier_bills' then 'sup' when 'overdue_collections' then 'col' when 'unsold_stock' then 'uns'
                     when 'margin_fall' then 'mar' when 'sales_fall' then 'sal' else p_rule end $$;
create function pg_temp.st(p_n int) returns text language sql volatile as $$
  select coalesce(string_agg(pg_temp.short(rule::text) || ':' || state || coalesce('(' || close_reason || ')', '')
                             || coalesce(':' || to_char(due_on, 'MM-DD'), '') || ':c' || cycle, ' ' order by rule, first_on, id), 'none')
    from metrics.action where link_id = pg_temp.al(p_n) $$;
create function pg_temp.ev(p_n int, p_rule text) returns text language sql volatile as $$
  select coalesce(string_agg(e.kind || '@' || to_char(e.on_day, 'MM-DD') || coalesce('>' || to_char(e.due_on, 'MM-DD'), '')
                             || coalesce('=' || trim_scale(e.amount)::text, '') || coalesce('/' || e.reason::text, '') || '#' || e.cycle,
                             ' ' order by e.id), 'none')
    from metrics.action_event e join metrics.action a on a.id = e.action_id where a.link_id = pg_temp.al(p_n) and a.rule::text = p_rule $$;
-- Plans case p_n on p_day with its current run, keeps what every action looked like, returns the state string.
create function pg_temp.plan(p_n int, p_day date) returns text language plpgsql as $$
begin
  perform metrics.plan_actions(pg_temp.al(p_n), pg_temp.arun(p_n), p_day);
  insert into pg_temp.obs select p_n, p_day, id, rule::text, state::text, due_on, week_start from metrics.action where link_id = pg_temp.al(p_n);
  return pg_temp.st(p_n);
exception when others then
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
-- The owner taps (as authenticated a…01), then the tap is moved to the simulated day p_day.
create function pg_temp.tap(p_n int, p_rule text, p_tap text, p_reason text, p_day date) returns text language plpgsql as $$
declare r text; a uuid := pg_temp.aid(p_n, p_rule); e bigint;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-4000-8000-000000000001', 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := metrics.tap_action(a, p_tap, p_reason);
  reset role;
  perform set_config('request.jwt.claims', '', true);
  select max(id) into e from metrics.action_event where action_id = a;
  update metrics.action z set quiet_until = z.quiet_until + (p_day - (select on_day from metrics.action_event where id = e)) where z.id = a;
  update metrics.action_event set on_day = p_day where id = e;
  return r;
exception when others then
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
-- The figure check, run by hand (as postgres), moved to p_day the same way.
create function pg_temp.checked(p_n int, p_rule text, p_right boolean, p_ref text, p_day date) returns text language plpgsql as $$
declare a uuid := pg_temp.aid(p_n, p_rule); e bigint;
begin
  perform metrics.record_figure_check(a, p_right, p_ref);
  select max(id) into e from metrics.action_event where action_id = a;
  update metrics.action z set quiet_until = z.quiet_until + (p_day - (select on_day from metrics.action_event where id = e)) where z.id = a;
  update metrics.action_event set on_day = p_day where id = e;
  return 'checked';
exception when others then
  return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.mark(p_k text) returns text language sql as $$
  insert into pg_temp.kv values (p_k, pg_temp.act_writes()) on conflict (k) do update set v = excluded.v returning p_k $$;
create function pg_temp.since(p_k text) returns bigint language sql volatile as $$
  select pg_temp.act_writes() - (select v from pg_temp.kv where k = p_k) $$;
create function pg_temp.areas(p_n int, p_areas text[], p_pass boolean) returns text language sql as $$
  update app.area_result set passed = p_pass where link_id = pg_temp.al(p_n) and area = any (p_areas) returning 'ok' $$;

select is((select count(pg_temp.act_seed(k)) from generate_series(1, 7) k), 7::bigint, 'setup: seven sample businesses with every rule firing');
select is((select string_agg(rule || ':' || state || ':' || rating || ':' || trim_scale(amount) || ':' || coalesce(trim_scale(amount_soon)::text, '-'), ' ' order by rule)
             from metrics.action_answer(pg_temp.ab(1))),
  'supplier_bills:fires:act_now:800000:200000 overdue_collections:fires:act_now:3000000:- unsold_stock:fires:watch:600000:- '
  'margin_fall:fires:watch:30000:- sales_fall:fires:watch:100000:-',
  'setup: the five rules fire with the hand-worked ratings and amounts (non-vacuity of the plan cases)');

-- ============================================================================================================
-- Case 1, week 1 (Mon 2027-01-04): five firing rules, three places
-- ============================================================================================================
do $$ begin perform pg_temp.mark('w1'); end $$;
select is(pg_temp.plan(1, '2027-01-04'),
  'sup:open:01-06:c1 col:open:01-04:c1 uns:open:01-08:c1 mar:held:c0 sal:held:c0',
  'AC-8/9: five rules fire on a Monday: the first three in rank order take the places, due Mon, Wed, Fri; the other two are held');
select is((select string_agg(pg_temp.short(rule::text) || '>' || to_char(week_start, 'MM-DD') || '/' || to_char(first_on, 'MM-DD'), ' ' order by rule)
             from metrics.action where link_id = pg_temp.al(1) and state = 'open'),
  'sup>01-04/01-04 col>01-04/01-04 uns>01-04/01-04', 'AC-8: the three hold a place in the week of 4 Jan; first found that day');
select is(concat_ws(' | ', pg_temp.ev(1, 'overdue_collections'), pg_temp.ev(1, 'supplier_bills'), pg_temp.ev(1, 'sales_fall'), pg_temp.ev(1, 'margin_fall')),
  'found@01-04=3000000#0 shown@01-04>01-04=3000000#1 | found@01-04=1000000#0 shown@01-04>01-06=1000000#1 | '
  'found@01-04=100000#0 held@01-04#0 | found@01-04=30000#0 held@01-04#0',
  'AC-20: each find, showing and hold is one event with its day; a showing has its due day and amount (bills: overdue + due soon)');
select cmp_ok(pg_temp.since('w1'), '>', 0::bigint, 'non-vacuity: the first pass wrote rows (the write counter sees plan_actions)');
do $$ begin perform pg_temp.mark('w1b'); end $$;
select is(pg_temp.plan(1, '2027-01-04') || ' writes=' || pg_temp.since('w1b'),
  'sup:open:01-06:c1 col:open:01-04:c1 uns:open:01-08:c1 mar:held:c0 sal:held:c0 writes=0',
  'AC-11: a second pass on the same run and day writes nothing to the seven action tables');

-- New figures (a later 04a run): collections 32,00,000.
select is(pg_temp.new_run(1) is not null and pg_temp.fig(1, 'overdue_receivables', 3200000) is not null, true, 'setup: a new run with collections at 32,00,000');
select is(pg_temp.plan(1, '2027-01-04'), 'sup:open:01-06:c1 col:open:01-04:c1 uns:open:01-08:c1 mar:held:c0 sal:held:c0',
  'AC-11: planned on the new run: the same five actions in the same states');
select is('actions=' || (select count(*) from metrics.action where link_id = pg_temp.al(1))
          || ' events=' || (select count(*) from metrics.action_event e join metrics.action a on a.id = e.action_id where a.link_id = pg_temp.al(1))
          || ' record=' || (select trim_scale(r.amount) || '@' || (r.run_id = pg_temp.arun(1)) from metrics.action_record r where r.action_id = pg_temp.aid(1, 'overdue_collections')),
  'actions=5 events=10 record=3200000@true',
  'AC-11: new figures update the open action''s record (new run, new amount) and create no second action and no event');
do $$ begin perform pg_temp.mark('w1c'); end $$;
select is(pg_temp.plan(1, '2027-01-04') || ' writes=' || pg_temp.since('w1c'),
  'sup:open:01-06:c1 col:open:01-04:c1 uns:open:01-08:c1 mar:held:c0 sal:held:c0 writes=0',
  'AC-11: and a second pass on that new run writes nothing');

-- Tue 01-05: collections done early.
select is(pg_temp.tap(1, 'overdue_collections', 'done', null, '2027-01-05'), 'done', 'setup: the owner marks collections done on Tue 5 Jan');
select is(pg_temp.plan(1, '2027-01-05'),
  'sup:open:01-06:c1 col:done:01-04:c1 uns:open:01-08:c1 mar:held:c0 sal:held:c0',
  'AC-8: finishing one early frees no place before the next week: sales fall and margin stay held');
select is((select quiet_until::text || ' ' || trim_scale(acted_amount) from metrics.action where id = pg_temp.aid(1, 'overdue_collections')),
  '2027-01-19 3200000', 'AC-13: done waits 14 days (from 19 Jan) and keeps the amount when it was marked');

-- ============================================================================================================
-- Week 2 (Mon 01-11): overdue stays overdue, a held one takes the free place
-- ============================================================================================================
select is(pg_temp.plan(1, '2027-01-11'),
  'sup:open:01-06:c1 col:done:01-04:c1 uns:open:01-08:c1 mar:held:c0 sal:open:01-11:c1',
  'AC-10: the next week chooses again in rank order: open ones keep their due day (sup 6 Jan stays overdue), the done one waits, sales fall takes the third place due Monday');

-- ============================================================================================================
-- Week 3 (Mon 01-18): margin becomes Act now and displaces sales fall
-- ============================================================================================================
select is(pg_temp.fig(1, 'gross_margin_pct_90d', 20, 25), 'gross_margin_pct_90d', 'setup: margin 20% against 25% (Act now, 1,50,000 a month)');
select is(pg_temp.plan(1, '2027-01-18'),
  'sup:open:01-06:c1 col:done:01-04:c1 uns:open:01-08:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-10: an Act now margin ranks above the Watch ones; sales fall loses its place and is held');
select is(pg_temp.ev(1, 'sales_fall'), 'found@01-04=100000#0 held@01-04#0 shown@01-11>01-11=100000#1 held@01-18>01-11#1',
  'AC-20: losing a place is a hold event with the day and the due day it had');
select is(pg_temp.plan(1, '2027-01-19'),
  'sup:open:01-06:c1 col:done:01-04:c1 uns:open:01-08:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-13/AC-8: 14 days after done collections may return, but the week''s three places are used: it waits for Monday');

-- ============================================================================================================
-- Week 4 (Mon 01-25, Tue 26 January holiday): the done card returns; close and reopen within 14 days
-- ============================================================================================================
select is(pg_temp.fig(1, 'overdue_receivables', 3400000), 'overdue_receivables', 'setup: collections now 34,00,000');
select is(pg_temp.plan(1, '2027-01-25'),
  'sup:open:01-06:c1 col:open:01-25:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-13/AC-10: done 14+ days ago and still firing, collections returns first (cycle 2, due Monday); unsold stock is displaced');
select is((select trim_scale(acted_amount)::text from metrics.action where id = pg_temp.aid(1, 'overdue_collections'))
          || ' ' || (select trim_scale(amount)::text from metrics.action_event where action_id = pg_temp.aid(1, 'overdue_collections') and kind = 'shown' and on_day = '2027-01-25'),
  '3200000 3400000', 'AC-13: the returned action keeps the amount when it was marked done (32,00,000); it is shown with today''s (34,00,000)');
select is(pg_temp.plan(1, '2027-01-26'), 'sup:open:01-06:c1 col:open:01-25:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-9: on 26 January the states do not change');
select is('shown=' || (select count(*) from metrics.action_event e join metrics.action a on a.id = e.action_id
                                                           where a.link_id = pg_temp.al(1) and e.on_day = '2027-01-26'),
  'shown=0',
  'AC-9: 26 January is not a working day: nothing is shown or held that day');
select is(pg_temp.fig(1, 'cash_bank_balance', 5000000), 'cash_bank_balance', 'setup: cash 50,00,000 on Wed 27 Jan (cash Healthy)');
select is(pg_temp.plan(1, '2027-01-27'),
  'sup:closed(cleared):01-06:c1 col:open:01-25:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-12/AC-8: supplier bills stops firing with readable figures: its open action closes as cleared; its place is not freed (unsold stays held)');
select is(pg_temp.fig(1, 'cash_bank_balance', 500000), 'cash_bank_balance', 'setup: cash back to 5,00,000 on Thu 28 Jan');
select is(pg_temp.plan(1, '2027-01-28'), 'sup:open:01-28:c2 col:open:01-25:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-8/C5: back within 14 days, supplier bills still holds this week''s place, so it is shown again, due that day');
select is('sup_rows=' || (select count(*) from metrics.action where link_id = pg_temp.al(1) and rule = 'supplier_bills')
          || ' first_on=' || (select first_on from metrics.action where id = pg_temp.aid(1, 'supplier_bills')),
  'sup_rows=1 first_on=2027-01-04',
  'AC-11/C5: back within 14 days it is the same action (same row, age from 4 Jan)');
select is(pg_temp.ev(1, 'supplier_bills'),
  'found@01-04=1000000#0 shown@01-04>01-06=1000000#1 cleared@01-27>01-06#1 found@01-28=1000000#1 shown@01-28>01-28=1000000#2',
  'AC-20: the closing is one event with its day and due day; the return is found and shown again');

-- ============================================================================================================
-- Week 5 (Mon 02-01): done, confirmed by Tally, problem back while the answer still applies; dismissals
-- ============================================================================================================
select is(pg_temp.plan(1, '2027-02-01'),
  'sup:open:01-28:c2 col:open:01-25:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-10: the three Act now actions keep their places and due days (collections and margin overdue)');
select is(pg_temp.tap(1, 'overdue_collections', 'done', null, '2027-02-02'), 'done', 'setup: collections done on Tue 2 Feb');
select is(pg_temp.fig(1, 'overdue_receivables', 1000000), 'overdue_receivables', 'setup: collections 10,00,000 on Wed 3 Feb (20%, Healthy)');
select is(pg_temp.plan(1, '2027-02-03'),
  'sup:open:01-28:c2 col:closed(confirmed):01-25:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-12: a done action whose rule stops firing closes as confirmed');
select is(pg_temp.fig(1, 'overdue_receivables', 3400000), 'overdue_receivables', 'setup: collections back to 34,00,000 on Thu 4 Feb');
select is(pg_temp.plan(1, '2027-02-04'),
  'sup:open:01-28:c2 col:done:c2 uns:held:c1 mar:open:01-18:c1 sal:held:c1',
  'AC-13: the problem comes back while the done answer still applies (to 16 Feb): the same action returns to done, not to Today');
select is(pg_temp.tap(1, 'margin_fall', 'dismiss', 'not_relevant', '2027-02-04') || ' ' || pg_temp.tap(1, 'supplier_bills', 'dismiss', 'figure_looks_wrong', '2027-02-05'),
  'dismissed dismissed', 'setup: margin dismissed as not relevant on Thu 4 Feb; supplier bills as a wrong figure on Fri 5 Feb');
select is(pg_temp.plan(1, '2027-02-05'),
  'sup:dismissed:01-28:c2 col:done:c2 uns:held:c1 mar:dismissed:01-18:c1 sal:held:c1',
  'AC-8: dismissing frees no place in the same week');
select is(pg_temp.ev(1, 'overdue_collections'),
  'found@01-04=3000000#0 shown@01-04>01-04=3000000#1 done@01-05>01-04=3200000#1 shown@01-25>01-25=3400000#2 '
  'done@02-02>01-25=3400000#2 confirmed@02-03>01-25#2 found@02-04=3400000#2',
  'AC-20: collections'' whole history: finds, showings, taps (with the amount at the tap) and the closing, each with its day and due day');

-- ============================================================================================================
-- Week 6 (Mon 02-08): only two eligible; a wrong-figure card returns after the check, mid-week, into the free place
-- ============================================================================================================
select is(pg_temp.plan(1, '2027-02-08'),
  'sup:dismissed:01-28:c2 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2',
  'AC-10/AC-13: done, wrong-figure and not-relevant cards stay away; the two held cards are shown, due Mon and Wed');
select is(pg_temp.checked(1, 'supplier_bills', false, 'CA-1', '2027-02-10') || ' ' || pg_temp.plan(1, '2027-02-10'),
  'checked sup:dismissed:01-28:c2 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2',
  'AC-13: a check that finds the figure wrong keeps the card away');
select is(pg_temp.checked(1, 'supplier_bills', true, 'CA-2', '2027-02-10') || ' ' || pg_temp.plan(1, '2027-02-10'),
  'checked sup:open:02-11:c3 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2',
  'AC-13/AC-9: after a check says the figure was right it returns into the never-used third place, due the next free day (10 Feb is taken)');
select is((select string_agg(e.kind || '/' || coalesce(e.check_ref, '-') || '/' || coalesce(e.reason::text, '-'), ' ' order by e.id) from metrics.action_event e
            where e.action_id = pg_temp.aid(1, 'supplier_bills') and e.kind in ('dismissed', 'checked_wrong', 'checked_right')),
  'dismissed/-/figure_looks_wrong checked_wrong/CA-1/figure_looks_wrong checked_right/CA-2/figure_looks_wrong',
  'AC-20: the wrong-figure dismissal and both checks are events (so "looks wrong" can be counted)');

-- ============================================================================================================
-- Week 7 (Mon 02-15) and week 8 (Mon 02-22 all hidden, Tue 02-23 readable)
-- ============================================================================================================
select is(pg_temp.plan(1, '2027-02-15') || ' / ' || pg_temp.plan(1, '2027-02-16'),
  'sup:open:02-11:c3 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2 / '
  'sup:open:02-11:c3 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2',
  'AC-13/AC-8: collections may return on 16 Feb, but the places were chosen on Monday: it waits');
select is(pg_temp.areas(1, array['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'stock', 'other'], false), 'ok', 'setup: every area fails its check on Mon 22 Feb');
select is((select string_agg(distinct state, ',') from metrics.action_answer(pg_temp.ab(1))), 'unknown', 'setup: every rule is hidden');
select is(pg_temp.plan(1, '2027-02-22'),
  'sup:open:02-11:c3 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2',
  'AC-6/AC-10: with every figure hidden nothing closes and nothing is chosen');
select is((select week_planned from metrics.action_plan_state where link_id = pg_temp.al(1)), '2027-02-15'::date,
  'AC-10: the hidden Monday does not count as the week''s planning day');
do $$ begin perform pg_temp.mark('hid'); end $$;
select is(pg_temp.plan(1, '2027-02-22') || ' writes=' || pg_temp.since('hid'),
  'sup:open:02-11:c3 col:done:c2 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:open:02-10:c2 writes=0',
  'AC-11: a second pass while figures are hidden writes nothing');
select is(pg_temp.areas(1, array['sales', 'purchases', 'party_balances', 'bills', 'cash_bank', 'stock', 'other'], true), 'ok', 'setup: readable again on Tue 23 Feb');
select is(pg_temp.plan(1, '2027-02-23'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:held:c2',
  'AC-10: the first working day with readable figures chooses again: collections returns (due Tue), sales fall loses its place');

-- ============================================================================================================
-- Week 9 (Mon 03-01): bills hidden on a Monday; week 10 (Mon 03-08): not relevant ends after 30 days
-- ============================================================================================================
select is(pg_temp.areas(1, array['bills'], false), 'ok', 'setup: the bills area fails on Mon 1 Mar (supplier bills and collections hidden)');
select is(pg_temp.plan(1, '2027-03-01'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:held:c2',
  'AC-6/AC-10: open actions whose figures are hidden are not closed and keep their places; the third place stays with unsold stock');
select is((select string_agg(pg_temp.short(rule::text) || '>' || to_char(week_start, 'MM-DD'), ' ' order by rule) from metrics.action where link_id = pg_temp.al(1) and state = 'open'),
  'sup>03-01 col>03-01 uns>03-01', 'AC-8: the two hidden open actions count as holding a place this week');
do $$ begin perform pg_temp.mark('part'); end $$;
select is(pg_temp.plan(1, '2027-03-01') || ' writes=' || pg_temp.since('part'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:held:c2 writes=0',
  'AC-11: a second pass while some figures are hidden writes nothing');
select is(pg_temp.areas(1, array['bills'], true), 'ok', 'setup: bills readable again');
select is(pg_temp.plan(1, '2027-03-05'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:open:02-08:c2 mar:dismissed:01-18:c1 sal:held:c2',
  'AC-13: 29 days after not relevant (4 Feb) margin stays away');
select is(pg_temp.plan(1, '2027-03-08'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:held:c2 mar:open:03-08:c2 sal:held:c2',
  'AC-13/AC-10: after 30 days the not-relevant margin card returns (Act now, due Monday) and displaces unsold stock');

-- ============================================================================================================
-- Weeks 10-13: closing a held card; reopen exactly 14 days later (same card) and 15 days later (a new one)
-- ============================================================================================================
select is(pg_temp.fig(1, 'net_sales_90d', 9000000, 9000000), 'net_sales_90d', 'setup: sales level with the comparison on Tue 9 Mar');
select is(pg_temp.plan(1, '2027-03-09'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:held:c2 mar:open:03-08:c2 sal:closed(cleared):c2',
  'AC-12: a held action whose rule stops firing closes as cleared');
select is(pg_temp.fig(1, 'stock_unsold_90d', 200000), 'stock_unsold_90d', 'setup: unsold stock 2,00,000 on Wed 10 Mar (5%, Healthy)');
select is(pg_temp.plan(1, '2027-03-10'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:closed(cleared):c2 mar:open:03-08:c2 sal:closed(cleared):c2',
  'AC-12: unsold stock closes as cleared');
select is(pg_temp.plan(1, '2027-03-15') || ' / ' || pg_temp.plan(1, '2027-03-22'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:closed(cleared):c2 mar:open:03-08:c2 sal:closed(cleared):c2 / '
  'sup:open:02-11:c3 col:open:02-23:c3 uns:closed(cleared):c2 mar:open:03-08:c2 sal:closed(cleared):c2',
  'setup: two quiet Mondays');
select is(pg_temp.fig(1, 'stock_unsold_90d', 600000) || ' ' || pg_temp.fig(1, 'net_sales_90d', 9000000, 10500000), 'stock_unsold_90d net_sales_90d',
  'setup: both problems back on Wed 24 Mar (14 days after unsold closed, 15 after sales fall)');
select is(pg_temp.plan(1, '2027-03-24'),
  'sup:open:02-11:c3 col:open:02-23:c3 uns:held:c2 mar:open:03-08:c2 sal:closed(cleared):c2 sal:held:c0',
  'AC-11/C5: unsold stock back after exactly 14 days is the same action; sales fall after 15 days is a new one; both wait (three places used)');
select is((select string_agg(to_char(first_on, 'MM-DD') || '/' || state, ' ' order by first_on, state) from metrics.action where link_id = pg_temp.al(1) and rule in ('unsold_stock', 'sales_fall')),
  '01-04/held 01-04/closed 03-24/held', 'AC-11: the reopened card keeps its age (4 Jan); the new card starts on 24 Mar');

-- ============================================================================================================
-- Case 2: first run on a Friday; case 3: first run on a Saturday
-- ============================================================================================================
select is(pg_temp.plan(2, '2027-01-08'),
  'sup:open:01-09:c1 col:open:01-08:c1 uns:held:c0 mar:held:c0 sal:held:c0',
  'AC-9: first run on a Friday: due Friday and Saturday; the third has no free working day this week and waits');
select is(pg_temp.plan(2, '2027-01-09'),
  'sup:open:01-09:c1 col:open:01-08:c1 uns:held:c0 mar:held:c0 sal:held:c0',
  'AC-9: on Saturday the third still has no free day (Saturday is taken)');
select is(pg_temp.plan(2, '2027-01-11'),
  'sup:open:01-09:c1 col:open:01-08:c1 uns:open:01-11:c1 mar:held:c0 sal:held:c0',
  'AC-10: Monday: both keep their (now overdue) due days, unsold stock takes the third place due Monday');
select is(pg_temp.plan(3, '2027-01-09'),
  'sup:held:c0 col:open:01-09:c1 uns:held:c0 mar:held:c0 sal:held:c0',
  'AC-9: first run on a Saturday: one card due that day, the rest wait for Monday');
select is(pg_temp.plan(3, '2027-01-11'),
  'sup:open:01-11:c1 col:open:01-09:c1 uns:open:01-13:c1 mar:held:c0 sal:held:c0',
  'AC-9/AC-10: Monday: collections keeps 9 Jan; the two new ones are due Monday and Wednesday');

-- ============================================================================================================
-- Case 4: 26 January 2028 is a Wednesday; case 5: Monday 2 October 2028; case 6: Sunday and 15 August 2028
-- ============================================================================================================
select is(pg_temp.plan(4, '2028-01-24'),
  'sup:open:01-27:c1 col:open:01-24:c1 uns:open:01-28:c1 mar:held:c0 sal:held:c0',
  'AC-9: due Monday, then 2 days later is 26 January: the next working day (Thu 27), then Fri 28');
select is(pg_temp.plan(5, '2028-10-02'),
  'sup:held:c0 col:held:c0 uns:held:c0 mar:held:c0 sal:held:c0',
  'AC-9: Monday 2 October is not a working day: everything is found and held');
select is(pg_temp.plan(5, '2028-10-03'),
  'sup:open:10-05:c1 col:open:10-03:c1 uns:open:10-07:c1 mar:held:c0 sal:held:c0',
  'AC-9/AC-10: Tuesday is the week''s first working day: due Tue, Thu, Sat');
select is(pg_temp.plan(6, '2028-08-13') || ' / ' || pg_temp.plan(6, '2028-08-15'),
  'sup:held:c0 col:held:c0 uns:held:c0 mar:held:c0 sal:held:c0 / sup:held:c0 col:held:c0 uns:held:c0 mar:held:c0 sal:held:c0',
  'AC-9: nothing is shown on a Sunday (13 Aug) or on 15 August');
select is(pg_temp.plan(6, '2028-08-16'), 'sup:open:08-18:c1 col:open:08-16:c1 uns:open:08-19:c1 mar:held:c0 sal:held:c0',
  'AC-9: from Wed 16 Aug: due Wed, Fri, then Sunday is not allowed, so the last working day of the week (Sat 19)');

-- ============================================================================================================
-- Case 7: one rule only; the 14-day wait to the day, mid-week return, 30 days, wrong figure across a closing
-- ============================================================================================================
select is(pg_temp.fig(7, 'cash_bank_balance', 5000000) || ' ' || pg_temp.fig(7, 'stock_unsold_90d', 0) || ' '
          || pg_temp.fig(7, 'gross_margin_pct_90d', 21, 21) || ' ' || pg_temp.fig(7, 'net_sales_90d', 9000000, 9000000),
  'cash_bank_balance stock_unsold_90d gross_margin_pct_90d net_sales_90d', 'setup: case 7 fires collections only');
select is(pg_temp.plan(7, '2027-01-04') || ' ' || pg_temp.tap(7, 'overdue_collections', 'done', null, '2027-01-06'),
  'col:open:01-04:c1 done', 'setup: collections shown Monday 4 Jan, done Wednesday 6 Jan');
select is(concat_ws(' / ', pg_temp.plan(7, '2027-01-11'), pg_temp.plan(7, '2027-01-18'), pg_temp.plan(7, '2027-01-19')),
  'col:done:01-04:c1 / col:done:01-04:c1 / col:done:01-04:c1', 'AC-13: 5, 12 and 13 days after done it stays away (even with free places)');
select is(pg_temp.plan(7, '2027-01-20'), 'col:open:01-20:c2',
  'AC-13: 14 days after done, still firing, it returns into a never-used place mid-week, due that day');
select is(pg_temp.tap(7, 'overdue_collections', 'dismiss', 'not_relevant', '2027-01-21')
          || ' ' || concat_ws(' / ', pg_temp.plan(7, '2027-02-15'), pg_temp.plan(7, '2027-02-19')),
  'dismissed col:dismissed:01-20:c2 / col:dismissed:01-20:c2', 'AC-13: not relevant on 21 Jan: still away 25 and 29 days later');
select is(pg_temp.plan(7, '2027-02-20'), 'col:open:02-20:c3', 'AC-13: 30 days after not relevant it returns (Sat 20 Feb, due that day)');
select is(pg_temp.tap(7, 'overdue_collections', 'dismiss', 'figure_looks_wrong', '2027-02-22') || ' '
          || pg_temp.fig(7, 'overdue_receivables', 1000000) || ' ' || pg_temp.plan(7, '2027-02-23'),
  'dismissed overdue_receivables col:closed(cleared):02-20:c3', 'AC-12: a wrong-figure card whose rule stops firing closes as cleared');
select is(pg_temp.fig(7, 'overdue_receivables', 3000000) || ' ' || concat_ws(' / ', pg_temp.plan(7, '2027-03-15'), pg_temp.plan(7, '2027-03-16')),
  'overdue_receivables col:dismissed:c3 / col:dismissed:c3',
  'AC-13: back 20 days after the closing, it is still the same card and stays away until a check');
select is(pg_temp.checked(7, 'overdue_collections', true, 'CA-3', '2027-03-17') || ' ' || pg_temp.plan(7, '2027-03-17'),
  'checked col:open:03-17:c4', 'AC-13: after the check says right it returns (same row, cycle 4)');

select is((select string_agg(to_char(d, 'MM-DD Dy') || ':' || metrics.is_working_day(m.definition, d), ' ' order by d)
             from metrics.action_method m cross join unnest(array['2028-01-24', '2028-01-26', '2028-08-13', '2028-08-15', '2028-08-19', '2028-10-02', '2028-10-03']::date[]) d
            where m.is_current),
  '01-24 Mon:true 01-26 Wed:false 08-13 Sun:false 08-15 Tue:false 08-19 Sat:true 10-02 Mon:false 10-03 Tue:true',
  'AC-9: working days: not Sundays, 26 January, 15 August or 2 October (the method''s holidays); Saturdays are');

-- ============================================================================================================
-- Invariants over every plan above
-- ============================================================================================================
select is((select coalesce(string_agg(format('case %s week %s: %s', n, wk, c), '; '), 'none') from (
             select n, week_start as wk, count(distinct action_id) c from pg_temp.obs
              where state = 'open' and week_start = date_trunc('week', day)::date group by n, week_start having count(distinct action_id) > 3) x),
  'none', 'AC-8: in no case and no week do more than 3 distinct actions hold a place');
select is((select coalesce(string_agg(format('case %s %s', x.n, x.due_on), '; '), 'none') from (
             select a.link_id as n, e.due_on from metrics.action_event e join metrics.action a on a.id = e.action_id
              where a.business_id in (select pg_temp.ab(k) from generate_series(1, 7) k) and e.kind = 'shown'
              group by a.link_id, e.due_on having count(*) > 1) x),
  'none', 'AC-9: no two actions are newly due on the same day');
select is((select count(*) || ' shown; bad: ' || coalesce(string_agg(to_char(e.due_on, 'YYYY-MM-DD Dy'), ', '), 'none')
             from metrics.action_event e join metrics.action a on a.id = e.action_id
            where a.business_id in (select pg_temp.ab(k) from generate_series(1, 7) k) and e.kind = 'shown'
              and (extract(isodow from e.due_on) = 7 or to_char(e.due_on, 'MM-DD') in ('01-26', '08-15', '10-02')
                   or e.due_on < e.on_day or date_trunc('week', e.due_on) <> date_trunc('week', e.on_day))),
  '0 shown; bad: none', 'AC-9 (guard): no showing in the bad set');
select cmp_ok((select count(*) from metrics.action_event e join metrics.action a on a.id = e.action_id
                where a.business_id in (select pg_temp.ab(k) from generate_series(1, 7) k) and e.kind = 'shown'), '>=', 30::bigint,
  'AC-9: non-vacuity: at least 30 showings were checked: none due on a Sunday, 26 Jan, 15 Aug or 2 Oct, before the day shown or outside its week');
select is((select coalesce(string_agg(format('%s %s', e.kind, e.id), ', '), 'none') from metrics.action_event e join metrics.action a on a.id = e.action_id
            where a.business_id in (select pg_temp.ab(k) from generate_series(1, 7) k)
              and (e.on_day is null or (e.kind in ('found', 'shown', 'done', 'dismissed') and e.amount is null)
                   or (e.kind = 'shown' and e.due_on is null))),
  'none', 'AC-20: every event has its day; every find, showing, done and dismissal has an amount; every showing has a due day');
\endif

select * from finish();
rollback;
